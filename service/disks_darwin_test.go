package main

import (
	"encoding/json"
	"testing"
)

func TestSharedAPFSAndPhysicalStores(t *testing.T) {
	var input appleList
	err := json.Unmarshal([]byte(`{
	  "WholeDisks":["disk0","disk1","disk4"],
	  "AllDisksAndPartitions":[
	    {"DeviceIdentifier":"disk0","Size":1000},
	    {"DeviceIdentifier":"disk1","Size":500},
	    {"DeviceIdentifier":"disk3","APFSPhysicalStores":[{"DeviceIdentifier":"disk0s2"}],"APFSVolumes":[
	      {"DeviceIdentifier":"disk3s1","MountPoint":"/System/Volumes/Data"},
	      {"DeviceIdentifier":"disk3s2","MountPoint":"/Volumes/Recovery"},
	      {"DeviceIdentifier":"disk3s3","MountPoint":"/Volumes/Shared"},
	      {"DeviceIdentifier":"disk3s4","MountPoint":"/","VolumeName":"Macintosh HD"}]},
	    {"DeviceIdentifier":"disk4","Size":2000,"Partitions":[
	      {"DeviceIdentifier":"disk4s1","MountPoint":"/Volumes/Media","VolumeName":"Media"}]},
	    {"DeviceIdentifier":"disk5","MountPoint":"/Volumes/Installer"}
	  ]
	}`), &input)
	if err != nil {
		t.Fatal(err)
	}
	mounts, idle := macMounts(input.AllDisksAndPartitions, input.WholeDisks)
	got := collectDisks(mounts, idle, "/Users/test", constantSpace)
	if got.Partial || len(got.Volumes) != 2 || len(idle) != 1 || idle[0] != (idleDisk{"disk1", 500}) {
		t.Fatalf("wrong list: %+v", got)
	}
	if got.Volumes[0].Name != "Macintosh HD" || got.Volumes[0].Disk != "disk0" || got.Volumes[0].ID != "disk3" || got.Volumes[1].Name != "Media" {
		t.Fatalf("duplicate APFS or image: %+v", got)
	}
}
