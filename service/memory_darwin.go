package main

import (
	"context"
	"os/exec"
	"regexp"
	"strconv"
	"time"

	"github.com/shirou/gopsutil/v4/mem"
)

var vmPageSize = regexp.MustCompile(`page size of (\d+) bytes`)
var vmPages = regexp.MustCompile(`(?m)^([^:\n]+):\s+(\d+)\.`)

// Count memory the way Activity Monitor does: app, wired and compressed.
// Inactive pages can hold app data, so they are not all available.
func availableMemory(ctx context.Context, v *mem.VirtualMemoryStat) uint64 {
	ctx, cancel := context.WithTimeout(ctx, 2*time.Second)
	defer cancel()
	command := exec.CommandContext(ctx, "/usr/bin/vm_stat")
	command.Env = []string{"LC_ALL=C"}
	output, err := command.Output()
	if err != nil {
		return v.Available
	}
	used, ok := parseVMStat(string(output))
	if !ok {
		return v.Available
	}
	return v.Total - min(used, v.Total)
}

func parseVMStat(text string) (uint64, bool) {
	size := vmPageSize.FindStringSubmatch(text)
	if size == nil {
		return 0, false
	}
	page, err := strconv.ParseUint(size[1], 10, 32)
	if err != nil {
		return 0, false
	}
	pages := map[string]uint64{}
	for _, m := range vmPages.FindAllStringSubmatch(text, -1) {
		if n, err := strconv.ParseUint(m[2], 10, 48); err == nil {
			pages[m[1]] = n
		}
	}
	for _, key := range []string{"Anonymous pages", "Pages purgeable", "Pages wired down", "Pages occupied by compressor"} {
		if _, ok := pages[key]; !ok {
			return 0, false
		}
	}
	app := pages["Anonymous pages"] - min(pages["Pages purgeable"], pages["Anonymous pages"])
	return (app + pages["Pages wired down"] + pages["Pages occupied by compressor"]) * page, true
}
