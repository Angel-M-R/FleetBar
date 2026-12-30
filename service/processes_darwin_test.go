package main

import "testing"

func TestDarwinNamesAndRss(t *testing.T) {
	rows := parsePS("42 112.3 500 /Applications/Build Worker\n0 9 10 omitted\n27 NaN 300 invalid")
	if len(rows) != 1 || rows[0].Name != "Build Worker" || rows[0].RSS != 512000 || rows[0].CPU != 112.3 {
		t.Fatal(rows)
	}
}
