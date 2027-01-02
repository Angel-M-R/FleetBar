package main

import "testing"

func TestActivityMonitorMemory(t *testing.T) {
	text := `Mach Virtual Memory Statistics: (page size of 16384 bytes)
Pages free:                               10000.
Pages inactive:                          300000.
Pages wired down:                        150000.
Pages purgeable:                          20000.
"Translation faults":                 999999999.
Anonymous pages:                         400000.
Pages stored in compressor:              900000.
Pages occupied by compressor:             70000.
`
	if used, ok := parseVMStat(text); !ok || used != 600000*16384 {
		t.Fatal(used, ok)
	}
	if _, ok := parseVMStat("Pages free: 1."); ok {
		t.Fatal("incomplete report")
	}
}

func TestDefaultRoute(t *testing.T) {
	if got := parseRoute("   route to: default\n    gateway: 192.0.2.1\n  interface: en7\n      flags: <UP>\n"); got != "en7" {
		t.Fatal(got)
	}
	if parseRoute("route: writing to routing socket: not in table") != "" || parseRoute("  interface: lo0\n") != "" {
		t.Fatal("no usable route")
	}
}
