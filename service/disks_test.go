package main

import (
	"fmt"
	"path/filepath"
	"strings"
	"testing"
)

func TestSpaceAndDetachedMounts(t *testing.T) {
	space, ok := spaceFromBlocks(100, 5, 0, 1024)
	if !ok || space != (diskSpace{102400, 0, 5120}) {
		t.Fatalf("zero free bytes is a valid sample: %+v", space)
	}
	for _, values := range [][4]uint64{{0, 0, 0, 1}, {5, 6, 0, 1}, {5, 2, 3, 1}, {5, 5, 0, 1}, {1 << 52, 0, 0, 4}, {1, 0, 0, 0}} {
		if _, ok := spaceFromBlocks(values[0], values[1], values[2], values[3]); ok {
			t.Errorf("accepted invalid counters %v", values)
		}
	}
	dir := t.TempDir()
	if _, ok := readSpace(dir); !ok {
		t.Fatal("temporary directory should be readable")
	}
	if _, ok := mountedSpace(mount{dir: dir, id: "999999:1"}); ok {
		t.Fatal("regular directory treated as a mounted drive")
	}
	// A missing or excluded volume should not select the root filesystem.
	mounts := []mount{{id: "8:1", dir: "/"}}
	root := primaryPath(filepath.Join("/Volumes", dir, "excluded"), mounts)
	if got := collectDisks(mounts, nil, root, constantSpace); got.Volumes[0].Primary {
		t.Fatal("marked root as primary when configured on an excluded share")
	}
}

func constantSpace(mount) (diskSpace, bool) {
	return diskSpace{100000, 1000, 0}, true
}

func TestIndependentCapacities(t *testing.T) {
	all := []mount{
		{id: "8:1", disk: "sda", dir: "/"},
		{id: "8:2", disk: "sda", dir: "/home"},
		{id: "8:3", disk: "sda", dir: "/media/private/Back\nups"},
		{id: "8:2", disk: "sda", dir: "/d", bind: true},
		{id: "8:4", dir: "/gone"},
	}
	spaces := map[string]diskSpace{
		"8:1": {100000, 1000, 0},
		"8:2": {200000, 8500, 500},
		"8:3": {300000, 0, 1200},
	}
	reads := 0
	result := collectDisks(all, nil, "/home/user/cloud", func(m mount) (diskSpace, bool) {
		reads++
		space, ok := spaces[m.id]
		return space, ok
	})
	if !result.Partial || len(result.Volumes) != 3 || reads != 4 || result.Unmounted == nil {
		t.Fatalf("wrong volume count or status: %+v", result)
	}
	if !result.Volumes[0].Primary || result.Volumes[0].Name != "/home" || result.Volumes[1].Name != "/" || result.Volumes[2].Name != "Back ups" {
		t.Fatalf("exposed path, duplicated mount or wrong primary: %+v", result)
	}
	for _, v := range result.Volumes {
		if v.diskSpace != spaces[v.ID] {
			t.Errorf("wrong counters for %s: %+v", v.ID, v.diskSpace)
		}
	}
	result = collectDisks(all[:2], nil, "/homework", constantSpace)
	if result.Volumes[0].Name != "/" || !result.Volumes[0].Primary {
		t.Error("matched a partial path component")
	}
	if got := (mount{label: strings.Repeat("á", 88)}).name(); len([]rune(got)) != 64 {
		t.Error("label must be bounded")
	}
}

func TestBoundedInventoryRetainsPrimary(t *testing.T) {
	var mounts []mount
	var idle []idleDisk
	for i := 0; i < 60; i++ {
		mounts = append(mounts, mount{id: fmt.Sprintf("8:%d", i), dir: fmt.Sprintf("/data/%d", i)})
		idle = append(idle, idleDisk{fmt.Sprintf("sd%d", i), 1000})
	}
	reads := 0
	got := collectDisks(mounts, idle, "/data/59/user", func(m mount) (diskSpace, bool) {
		reads++
		return constantSpace(m)
	})
	if !got.Partial || reads != maxDiskRows || len(got.Volumes) != maxDiskRows || len(got.Unmounted) != maxDiskRows || got.Volumes[0].ID != "8:59" || !got.Volumes[0].Primary {
		t.Fatalf("missing bounds or primary: %+v", got)
	}
}
