package main

import (
	"context"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
)

var dieLabel = regexp.MustCompile(`(?i)^(Tdie|Tccd\d+)$`)
var cpuZone = regexp.MustCompile(`(?i)^(x86_pkg_temp|cpu\d*[-_]thermal|cpu[-_]temp|soc[-_]thermal)$`)

func cpuTemperature(_ context.Context) *float64 { return readTemperature("/sys/class") }

// Only known processor sensors count. An arbitrary zone could be the board,
// the graphics card or a disk.
func readTemperature(root string) *float64 {
	var hottest float64
	monitors, _ := filepath.Glob(filepath.Join(root, "hwmon", "hwmon*"))
	for _, dir := range monitors {
		hottest = max(hottest, monitorTemperature(dir))
	}
	if hottest == 0 {
		zones, _ := filepath.Glob(filepath.Join(root, "thermal", "thermal_zone*"))
		for _, dir := range zones {
			if cpuZone.MatchString(sensorText(dir, "type")) {
				hottest = max(hottest, degrees(dir, "temp"))
			}
		}
	}
	if hottest == 0 {
		return nil
	}
	return &hottest
}

func monitorTemperature(dir string) float64 {
	var hottest float64
	switch driver := sensorText(dir, "name"); driver {
	case "coretemp":
		// A core can be hotter than the package.
		inputs, _ := filepath.Glob(filepath.Join(dir, "temp*_input"))
		for _, file := range inputs {
			hottest = max(hottest, degrees(dir, filepath.Base(file)))
		}
	case "k10temp", "zenpower":
		// Tctl can include an offset for the fans. Prefer the die readings.
		labels, _ := filepath.Glob(filepath.Join(dir, "temp*_label"))
		for _, file := range labels {
			name := filepath.Base(file)
			if dieLabel.MatchString(sensorText(dir, name)) {
				hottest = max(hottest, degrees(dir, strings.Replace(name, "_label", "_input", 1)))
			}
		}
		if hottest == 0 && driver == "k10temp" {
			hottest = degrees(dir, "temp1_input")
		}
	}
	return hottest
}

func sensorText(dir, file string) string {
	data, _ := os.ReadFile(filepath.Join(dir, file))
	return strings.TrimSpace(string(data))
}

// Returns zero for a missing or implausible reading.
func degrees(dir, file string) float64 {
	n, err := strconv.ParseUint(sensorText(dir, file), 10, 32)
	if err != nil || n < 50 || n > 130_000 {
		return 0
	}
	return float64(n) / 1000
}
