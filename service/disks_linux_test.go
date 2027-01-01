package main

import (
	"strings"
	"testing"
)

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
