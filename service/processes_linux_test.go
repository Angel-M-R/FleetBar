package main

import (
	"os"
	"testing"
)

func TestLinuxProcessNamesAndStartTime(t *testing.T) {
	data := "8 (a ) b) S 1 1 1 0 0 0 0 0 0 0 30 25 0 0 0 0 1 0 345 0 77 0"
	got, ok := parseStat(data)
	if !ok || got.name != "a ) b" || got.ticks != 55 || got.start != 345 || got.rss != int64(77*os.Getpagesize()) {
		t.Fatal(got)
	}
	if _, ok := parseStat("1 (gone) S"); ok {
		t.Fatal("truncated stat")
	}
}
