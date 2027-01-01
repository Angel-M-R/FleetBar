package main

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestBlockToolLookupAndFallback(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("PATH", dir)
	if got := readBlockTree(context.Background()); got != nil {
		t.Errorf("unexpected tree without lsblk: %+v", got)
	}
	// Link to an existing executable, so this also runs with a noexec temp dir.
	tool := filepath.Join(dir, "lsblk")
	exe, err := os.Executable()
	if err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(exe, tool); err != nil {
		t.Fatal(err)
	}
	cmd := blockCommand(context.Background())
	if cmd == nil || cmd.Path != tool {
		t.Fatal("did not find lsblk outside /usr/bin")
	}
	for _, arg := range cmd.Args {
		if arg == "-e" || arg == "--exclude" {
			t.Fatal("loop ancestry must be available")
		}
	}
}

func TestLinuxBlockHierarchy(t *testing.T) {
	table := strings.Join([]string{
		"1 0 252:0 / / rw - ext4 /dev/mapper/root rw",
		"2 1 8:1 / /boot/efi rw - vfat /dev/sda1 rw",
		"3 1 7:0 / /snap/pkg ro - squashfs /dev/loop0 ro",
		"4 1 0:1 / /run rw - tmpfs tmpfs rw",
		"5 1 0:2 / /mnt/share rw - nfs server:/share rw",
		"6 1 252:1 /data /home/user/work rw - xfs /dev/mapper/data rw",
		"7 1 252:1 / /home rw - xfs /dev/mapper/data rw",
		`8 1 8:33 / /media/user/Back\040ups rw - exfat /dev/sdc1 rw`,
		"9 1 0:45 / /var/lib/docker/merged rw - overlay overlay rw",
		"10 1 0:46 / /mnt/remote rw - fuse.sshfs /dev/fuse rw",
		"11 1 8:34 / /media/user/Back\\040ups/boot rw - ext4 /dev/sdc2 rw",
		"12 1 8:35 / /media/user/Back\\040ups/boot/efi rw - vfat /dev/sdc3 rw",
		"malformed",
	}, "\n")
	blocks := []linuxBlock{
		{Name: "sda", Type: "disk", Size: "10000", Key: "8:0", Children: []linuxBlock{
			{Key: "252:0", Mount: "/"}, {Key: "252:1", Mount: "/home"},
		}},
		{Name: "sdb", Type: "disk", Size: "5000", Key: "8:16"},
		{Name: "sdc", Type: "disk", Size: "5000", Key: "8:33", Mount: "/media/user/Back ups"},
		{Name: "zram0", Type: "disk", Size: "5000", Key: "253:0"},
	}
	mounts, idle := linuxMounts(table, blocks)
	got := collectDisks(mounts, idle, "/home/user", constantSpace)
	if got.Partial || len(got.Volumes) != 3 || len(got.Unmounted) != 1 || got.Unmounted[0] != (idleDisk{"sdb", 5000}) {
		t.Fatalf("wrong list: %+v", got)
	}
	if got.Volumes[0].Name != "/home" || got.Volumes[0].Disk != "sda" || got.Volumes[1].Disk != "sda" || got.Volumes[2].Name != "Back ups" {
		t.Fatalf("mount aliases or physical parents: %+v", got)
	}
	without, _ := linuxMounts(table, nil)
	if len(without) != len(mounts) || without[0].disk != "" {
		t.Fatal("must report volumes without lsblk")
	}
	blocks[1].Children = []linuxBlock{{Key: "252:1", Mount: "/home"}}
	mounts, idle = linuxMounts(table, blocks)
	multi := collectDisks(mounts, idle, "/home/user", constantSpace)
	if len(idle) != 0 || multi.Volumes[0].Disk != "" {
		t.Error("must not guess one parent for a multi-device volume")
	}
}

func TestLoopBackedDeviceMapperAndSharedChild(t *testing.T) {
	table := "1 0 8:1 / / rw - ext4 /dev/sda1 rw\n2 1 252:2 / /mnt/x rw - ext4 /dev/mapper/image rw"
	image := linuxBlock{Name: "dm-2", Type: "crypt", Key: "252:2", Mount: "/mnt/x"}
	blocks := []linuxBlock{
		{Name: "sda", Type: "disk", Key: "8:0", Children: []linuxBlock{{Key: "8:1", Mount: "/"}, image}},
		{Name: "loop0", Type: "loop", Key: "7:0", Children: []linuxBlock{{Key: "259:7", Children: []linuxBlock{image}}}},
	}
	mounts, idle := linuxMounts(table, blocks)
	if len(mounts) != 1 || mounts[0].dir != "/" || len(idle) != 0 {
		t.Fatal("indirect image leaked into inventory", mounts, idle)
	}
}
