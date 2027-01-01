package main

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"slices"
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
	excluded := make(map[string]bool)
	var exclude func(linuxBlock)
	exclude = func(b linuxBlock) {
		excluded[b.Key] = true
		for _, child := range b.Children {
			exclude(child)
		}
	}
	var idle []idleDisk
	for _, root := range blocks {
		// The source seen in mountinfo may be /dev/mapper/... even when
		// an image, rather than a physical disk, backs that mapping.
		if root.Type == "loop" || syntheticDevice.MatchString(root.Name) {
			exclude(root)
			continue
		}
		if root.Type != "disk" || !deviceName.MatchString(root.Name) {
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
	bootDirs := make(map[string]bool)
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
		if excluded[key] || !strings.HasPrefix(dir, "/") || systemMount.MatchString(dir) || ignoredFS.MatchString(fs[0]) || syntheticDevice.MatchString(device) {
			continue
		}
		if !local && !(dir == "/" && fs[0] == "overlay") {
			continue
		}
		// A second OS mounted under /mnt can have its own boot + EFI pair.
		if strings.HasSuffix(dir, "/boot/efi") {
			bootDirs[filepath.Dir(dir)] = true
			continue
		}
		mounts = append(mounts, mount{id: key, disk: parents[key], dir: dir, bind: fields[3] != "/"})
	}
	return slices.DeleteFunc(mounts, func(m mount) bool { return bootDirs[m.dir] }), idle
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

func blockCommand(ctx context.Context) *exec.Cmd {
	path, err := exec.LookPath("lsblk")
	if err != nil || !filepath.IsAbs(path) {
		return nil
	}
	// Keep loop ancestry in the tree to exclude its mapped children too.
	cmd := exec.CommandContext(ctx, path, "-J", "-b", "--tree", "-o", "KNAME,TYPE,SIZE,MAJ:MIN,MOUNTPOINT")
	cmd.Env = []string{"LC_ALL=C"}
	return cmd
}

func readBlockTree(ctx context.Context) []linuxBlock {
	cmd := blockCommand(ctx)
	if cmd == nil {
		return nil
	}
	var tree struct {
		Blocks []linuxBlock `json:"blockdevices"`
	}
	raw, err := cmd.Output()
	if err != nil || len(raw) > 2<<20 || json.Unmarshal(raw, &tree) != nil {
		return nil
	}
	return tree.Blocks
}

func localMounts(ctx context.Context) ([]mount, []idleDisk, error) {
	table, err := os.ReadFile("/proc/self/mountinfo")
	if err != nil {
		return nil, nil, err
	}
	// procfs alone is sufficient on minimal systems without util-linux.
	mounts, idle := linuxMounts(string(table), readBlockTree(ctx))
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
