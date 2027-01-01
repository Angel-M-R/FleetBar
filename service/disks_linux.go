package main

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"regexp"
	"strings"

	"golang.org/x/sys/unix"
)

// Only topology and whether a device is mounted are needed. Do not fetch
// hardware IDs, labels, serial numbers, or filesystem contents.
type linuxBlock struct {
	Name     string       `json:"kname"`
	Type     string       `json:"type"`
	Size     json.Number  `json:"size"`
	Key      string       `json:"maj:min"`
	Mount    string       `json:"mountpoint"`
	Children []linuxBlock `json:"children"`
}

var (
	deviceName      = regexp.MustCompile(`^[A-Za-z0-9._+-]{1,64}$`)
	syntheticDevice = regexp.MustCompile(`^(loop|zram|ram|sr|fd)[0-9]`)
	ignoredFS       = regexp.MustCompile(`^(squashfs|tmpfs|devtmpfs|fuse(\..*)?|nfs4?|smb3|cifs)$`)
	systemMount     = regexp.MustCompile(`^/(boot|efi|snap|var/lib/(docker|kubelet|containers))(/|$)`)
	mountKey        = regexp.MustCompile(`^[0-9]+:[0-9]+$`)
	mountEscapes    = strings.NewReplacer(`\040`, " ", `\011`, "\t", `\012`, "\n", `\134`, `\`)
)

func linuxMounts(table string, blocks []linuxBlock) ([]mount, []idleDisk) {
	parents := make(map[string]string)
	var idle []idleDisk
	for _, root := range blocks {
		if root.Type != "disk" || !deviceName.MatchString(root.Name) || syntheticDevice.MatchString(root.Name) {
			continue
		}
		mounted := false
		var visit func(linuxBlock)
		visit = func(b linuxBlock) {
			if b.Mount != "" {
				mounted = true
			}
			if prev, ok := parents[b.Key]; ok && prev != root.Name {
				parents[b.Key] = "" // RAID and other multi-device layouts.
			} else {
				parents[b.Key] = root.Name
			}
			for _, child := range b.Children {
				visit(child)
			}
		}
		visit(root)
		if size, err := root.Size.Int64(); !mounted && err == nil && size > 0 && size < 1<<53 {
			idle = append(idle, idleDisk{root.Name, uint64(size)})
		}
	}
	var mounts []mount
	for _, line := range strings.Split(table, "\n") {
		left, right, ok := strings.Cut(line, " - ")
		if !ok {
			continue
		}
		fields, fs := strings.Fields(left), strings.Fields(right)
		if len(fields) < 5 || len(fs) < 2 || !mountKey.MatchString(fields[2]) {
			continue
		}
		key, dir := fields[2], mountEscapes.Replace(fields[4])
		device, local := strings.CutPrefix(fs[1], "/dev/")
		if !strings.HasPrefix(dir, "/") || systemMount.MatchString(dir) || ignoredFS.MatchString(fs[0]) || syntheticDevice.MatchString(device) {
			continue
		}
		if !local && !(dir == "/" && fs[0] == "overlay") {
			continue
		}
		mounts = append(mounts, mount{id: key, disk: parents[key], dir: dir, bind: fields[3] != "/"})
	}
	return mounts, idle
}

func deviceKey(dir string) string {
	var s unix.Stat_t
	if unix.Lstat(dir, &s) != nil || s.Mode&unix.S_IFMT != unix.S_IFDIR {
		return ""
	}
	return fmt.Sprintf("%d:%d", unix.Major(s.Dev), unix.Minor(s.Dev))
}

func stillMounted(m mount) bool {
	return m.id == deviceKey(m.dir)
}

// A configured path may live on a network or virtual filesystem that we omit.
func primaryPath(root string, mounts []mount) string {
	key := deviceKey(root)
	for _, m := range mounts {
		if key == m.id && matchesPath(root, m.dir) {
			return m.dir
		}
	}
	return ""
}

func localMounts(ctx context.Context) ([]mount, []idleDisk, error) {
	table, err := os.ReadFile("/proc/self/mountinfo")
	if err != nil {
		return nil, nil, err
	}
	var tree struct {
		Blocks []linuxBlock `json:"blockdevices"`
	}
	// procfs alone is sufficient on minimal systems without util-linux.
	cmd := exec.CommandContext(ctx, "/usr/bin/lsblk", "-J", "-b", "--tree", "-o", "KNAME,TYPE,SIZE,MAJ:MIN,MOUNTPOINT", "-e", "7,1,11")
	cmd.Env = []string{"LC_ALL=C"}
	if raw, err := cmd.Output(); err == nil && len(raw) < 2<<20 {
		if json.Unmarshal(raw, &tree) != nil {
			tree.Blocks = nil
		}
	}
	mounts, idle := linuxMounts(string(table), tree.Blocks)
	// Container sysfs sometimes shows hardware outside our device namespace.
	visible := make([]idleDisk, 0, min(len(idle), maxDiskRows))
	seen := make(map[string]bool)
	for _, m := range mounts {
		seen[m.disk] = true
	}
	for _, d := range idle {
		if seen[d.Disk] {
			continue
		}
		if info, err := os.Stat("/dev/" + d.Disk); err == nil && info.Mode()&(os.ModeDevice|os.ModeCharDevice) == os.ModeDevice {
			visible = append(visible, d)
			if len(visible) > maxDiskRows {
				break
			}
		}
	}
	return mounts, visible, nil
}
