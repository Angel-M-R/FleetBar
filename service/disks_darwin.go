package main

import (
	"bytes"
	"context"
	"encoding/json"
	"os/exec"
	"path/filepath"
	"regexp"
	"strings"
	"syscall"
)

type appleDisk struct {
	DeviceIdentifier        string
	Size                    uint64
	MountPoint, VolumeName  string
	Partitions, APFSVolumes []appleDisk
	APFSPhysicalStores      []struct{ DeviceIdentifier string }
}

type appleList struct {
	AllDisksAndPartitions []appleDisk
	WholeDisks            []string
}

func diskList(ctx context.Context, physical bool) (appleList, error) {
	args := []string{"list", "-plist"}
	if physical {
		args = append(args, "physical")
	}
	data, err := exec.CommandContext(ctx, "/usr/sbin/diskutil", args...).Output()
	if err != nil {
		return appleList{}, err
	}
	convert := exec.CommandContext(ctx, "/usr/bin/plutil", "-convert", "json", "-o", "-", "-")
	convert.Stdin = bytes.NewReader(data)
	raw, err := convert.Output()
	if err != nil {
		return appleList{}, err
	}
	var items appleList
	err = json.Unmarshal(raw, &items)
	return items, err
}

var (
	partitionSuffix = regexp.MustCompile(`s[0-9]+$`)
	dataMount       = regexp.MustCompile(`^/Volumes/[^/]+$`)
	systemMount     = regexp.MustCompile(`^/Volumes/(Recovery|Preboot|VM|Update)$`)
)

// Resolve APFS containers back to physical stores. The sealed system,
// Data, virtual memory and recovery volumes all share that free space.
func macMounts(all []appleDisk, physical []string) ([]mount, []idleDisk) {
	devices, mounted := map[string]bool{}, map[string]bool{}
	for _, id := range physical {
		devices[id] = true
	}
	var mounts []mount
	for _, d := range all {
		parts := append([]appleDisk{d}, d.Partitions...)
		stores := []string{d.DeviceIdentifier}
		apfs := d.APFSVolumes != nil
		if apfs {
			parts = d.APFSVolumes
			stores = nil
			for _, store := range d.APFSPhysicalStores {
				stores = append(stores, partitionSuffix.ReplaceAllString(store.DeviceIdentifier, ""))
			}
		}
		valid := len(stores) > 0
		for _, id := range stores {
			valid = valid && devices[id]
		}
		if !valid {
			continue
		}
		for _, part := range parts {
			dir := part.MountPoint
			if dir != "/" && (!dataMount.MatchString(dir) || systemMount.MatchString(dir)) {
				continue
			}
			for _, id := range stores {
				mounted[id] = true
			}
			parent := ""
			if len(stores) == 1 {
				parent = stores[0]
			}
			key := part.DeviceIdentifier
			if apfs {
				key = d.DeviceIdentifier
			}
			mounts = append(mounts, mount{id: key, disk: parent, dir: dir, label: part.VolumeName})
		}
	}
	var idle []idleDisk
	for _, d := range all {
		if devices[d.DeviceIdentifier] && !mounted[d.DeviceIdentifier] && d.Size > 0 {
			idle = append(idle, idleDisk{d.DeviceIdentifier, d.Size})
		}
	}
	return mounts, idle
}

func primaryPath(root string, mounts []mount) string {
	if strings.HasPrefix(root, "/Volumes/") {
		for _, m := range mounts {
			if m.dir != "/" && matchesPath(root, m.dir) {
				return m.dir
			}
		}
		return ""
	}
	return root
}

func stillMounted(m mount) bool {
	if m.dir == "/" {
		return true
	}
	var here, parent syscall.Stat_t
	return syscall.Lstat(m.dir, &here) == nil && here.Mode&syscall.S_IFMT == syscall.S_IFDIR &&
		syscall.Stat(filepath.Dir(m.dir), &parent) == nil && here.Dev != parent.Dev
}

func localMounts(ctx context.Context) ([]mount, []idleDisk, error) {
	all, err := diskList(ctx, false)
	if err != nil {
		return nil, nil, err
	}
	physical, err := diskList(ctx, true)
	if err != nil {
		return nil, nil, err
	}
	mounts, idle := macMounts(all.AllDisksAndPartitions, physical.WholeDisks)
	return mounts, idle, nil
}
