package main

import (
	"context"
	"os"
	"strconv"
	"strings"
)

func defaultDevice(_ context.Context) string {
	data, err := os.ReadFile("/proc/net/route")
	if err != nil {
		return ""
	}
	return parseRoutes(string(data))
}

// The lowest metric wins, as in the kernel.
func parseRoutes(text string) string {
	var best string
	var cost uint64
	for _, line := range strings.Split(text, "\n") {
		f := strings.Fields(line)
		if len(f) < 8 || f[0] == "lo" || f[1] != "00000000" || f[7] != "00000000" {
			continue
		}
		flags, e1 := strconv.ParseUint(f[3], 16, 32)
		metric, e2 := strconv.ParseUint(f[6], 10, 32)
		if e1 != nil || e2 != nil || flags&1 == 0 || (best != "" && metric >= cost) {
			continue
		}
		best, cost = f[0], metric
	}
	return best
}
