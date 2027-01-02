package main

import (
	"os"
	"path/filepath"
	"testing"
)

func TestProcessorSensors(t *testing.T) {
	for name, c := range map[string]struct {
		files map[string]string
		want  float64
	}{
		"hottest Intel core": {map[string]string{
			"hwmon/hwmon0/name": "nvme", "hwmon/hwmon0/temp1_input": "88000",
			"hwmon/hwmon1/name": "coretemp", "hwmon/hwmon1/temp1_input": "61000", "hwmon/hwmon1/temp2_input": "64500",
			"thermal/thermal_zone0/type": "x86_pkg_temp", "thermal/thermal_zone0/temp": "90000",
		}, 64.5},
		"AMD die instead of Tctl": {map[string]string{
			"hwmon/hwmon0/name": "k10temp", "hwmon/hwmon0/temp1_label": "Tctl", "hwmon/hwmon0/temp1_input": "95000",
			"hwmon/hwmon0/temp3_label": "Tccd1", "hwmon/hwmon0/temp3_input": "68250",
		}, 68.25},
		"older AMD": {map[string]string{"hwmon/hwmon0/name": "k10temp", "hwmon/hwmon0/temp1_input": "47000"}, 47},
		"ARM board": {map[string]string{
			"thermal/thermal_zone0/type": "gpu-thermal", "thermal/thermal_zone0/temp": "70000",
			"thermal/thermal_zone1/type": "cpu-thermal", "thermal/thermal_zone1/temp": "52123",
		}, 52.123},
		"no processor sensor": {map[string]string{
			"hwmon/hwmon0/name": "acpitz", "hwmon/hwmon0/temp1_input": "27800",
			"thermal/thermal_zone0/type": "acpitz", "thermal/thermal_zone0/temp": "27800",
		}, 0},
		"implausible": {map[string]string{"hwmon/hwmon0/name": "coretemp", "hwmon/hwmon0/temp1_input": "-5000", "hwmon/hwmon0/temp2_input": "255000"}, 0},
	} {
		root := t.TempDir()
		for file, text := range c.files {
			path := filepath.Join(root, file)
			if err := os.MkdirAll(filepath.Dir(path), 0700); err != nil {
				t.Fatal(err)
			}
			if err := os.WriteFile(path, []byte(text+"\n"), 0600); err != nil {
				t.Fatal(err)
			}
		}
		got := readTemperature(root)
		if (got == nil) != (c.want == 0) || (got != nil && *got != c.want) {
			t.Error(name, got)
		}
	}
}

func TestDefaultRoute(t *testing.T) {
	routes := `Iface	Destination	Gateway 	Flags	RefCnt	Use	Metric	Mask		MTU	Window	IRTT
wlan0	00000000	010200C0	0003	0	0	600	00000000	0	0	0
eth9	00000000	010200C0	0002	0	0	1	00000000	0	0	0
eth0	00000000	010200C0	0003	0	0	100	00000000	0	0	0
eth0	000200C0	00000000	0001	0	0	0	00FFFFFF	0	0	0
`
	if got := parseRoutes(routes); got != "eth0" {
		t.Fatal(got)
	}
	if parseRoutes("") != "" {
		t.Fatal("no route")
	}
}
