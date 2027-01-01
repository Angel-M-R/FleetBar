package main

import (
	"context"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"syscall"
	"time"
)

const maxDiskRows = 32

type diskSpace struct {
	Total     uint64 `json:"totalBytes"`
	Available uint64 `json:"availableBytes"`
	Reserved  uint64 `json:"reservedBytes"`
}

type mountedVolume struct {
	ID      string `json:"id"`
	Disk    string `json:"disk,omitempty"`
	Name    string `json:"name"`
	Primary bool   `json:"primary"`
	diskSpace
}

type idleDisk struct {
	Disk  string `json:"disk"`
	Total uint64 `json:"totalBytes"`
}

type diskInventory struct {
	Volumes   []mountedVolume `json:"volumes"`
	Unmounted []idleDisk      `json:"unmounted"`
	Partial   bool            `json:"partial"`
}

type mount struct {
	id, disk, dir, label string
	bind                 bool
}

// Use filesystem-level counters for both the summary and the detail.
// On APFS, other volumes in the same container also occupy space.
func readSpace(dir string) (diskSpace, bool) {
	var v syscall.Statfs_t
	if syscall.Statfs(dir, &v) != nil || v.Bsize <= 0 {
		return diskSpace{}, false
	}
	return spaceFromBlocks(v.Blocks, v.Bfree, v.Bavail, uint64(v.Bsize))
}

func spaceFromBlocks(blocks, free, available, size uint64) (diskSpace, bool) {
	if size == 0 || blocks == 0 || free > blocks || available > free || free-available >= blocks || blocks > (1<<53-1)/size {
		return diskSpace{}, false
	}
	return diskSpace{blocks * size, available * size, (free - available) * size}, true
}

func (m mount) name() string {
	name := m.label
	if name == "" {
		switch m.dir {
		case "/", "/home", "/var", "/srv", "/opt", "/usr", "/tmp":
			name = m.dir
		default:
			name = filepath.Base(m.dir)
		}
	}
	// Only the label leaves the agent. Omit private paths and control characters.
	r := []rune(displayName(name))
	if len(r) == 0 {
		return m.id
	}
	return string(r[:min(len(r), 64)])
}

func mountedSpace(m mount) (diskSpace, bool) {
	space, ok := readSpace(m.dir)
	// A detached drive may leave an ordinary directory behind. Its parent's
	// free space must not be attributed to the old mount.
	return space, ok && stillMounted(m)
}

func collectDisks(mounts []mount, idle []idleDisk, root string, read func(mount) (diskSpace, bool)) diskInventory {
	best := make(map[string]mount)
	primary, longest := "", 0
	for _, m := range mounts {
		if matchesPath(root, m.dir) && len(m.dir) > longest {
			primary, longest = m.id, len(m.dir)
		}
		old, ok := best[m.id]
		if !ok || (old.bind && !m.bind) || (old.bind == m.bind && len(m.dir) < len(old.dir)) {
			best[m.id] = m
		}
	}
	items := make([]mount, 0, len(best))
	for _, m := range best {
		items = append(items, m)
	}
	sort.Slice(items, func(i, j int) bool {
		a, b := items[i], items[j]
		if (a.id == primary) != (b.id == primary) {
			return a.id == primary
		}
		if a.dir == b.dir {
			return a.id < b.id
		}
		return a.dir < b.dir
	})
	out := diskInventory{
		Volumes: []mountedVolume{}, Unmounted: []idleDisk{},
		Partial: len(items) > maxDiskRows || len(idle) > maxDiskRows,
	}
	for _, unit := range idle[:min(len(idle), maxDiskRows)] {
		if unit.Total == 0 || unit.Total >= 1<<53 {
			out.Partial = true
			continue
		}
		out.Unmounted = append(out.Unmounted, unit)
	}
	for _, m := range items[:min(len(items), maxDiskRows)] {
		space, ok := read(m)
		if !ok {
			out.Partial = true
			continue
		}
		out.Volumes = append(out.Volumes, mountedVolume{m.id, m.disk, m.name(), m.id == primary, space})
	}
	return out
}

func listDisks(ctx context.Context, root string) (diskInventory, error) {
	ctx, cancel := context.WithTimeout(ctx, 4*time.Second)
	defer cancel()
	if err := ctx.Err(); err != nil {
		return diskInventory{}, err
	}
	if root == "" {
		root, _ = os.UserHomeDir()
	}
	root, _ = filepath.EvalSymlinks(root)
	mounts, idle, err := localMounts(ctx)
	if err != nil {
		return diskInventory{}, err
	}
	if err := ctx.Err(); err != nil {
		return diskInventory{}, err
	}
	result := collectDisks(mounts, idle, primaryPath(root, mounts), func(m mount) (diskSpace, bool) {
		if ctx.Err() != nil {
			return diskSpace{}, false
		}
		return mountedSpace(m)
	})
	return result, ctx.Err()
}

func matchesPath(root, dir string) bool {
	return root == dir || strings.HasPrefix(root, strings.TrimSuffix(dir, "/")+"/")
}
