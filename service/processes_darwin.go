package main

import (
	"context"
	"math"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"time"
)

func processes(ctx context.Context) (rankings, error) {
	ctx, cancel := context.WithTimeout(ctx, 4*time.Second)
	defer cancel()
	starts := startTimes()
	// -c asks macOS for the executable name only.
	command := exec.CommandContext(ctx, "/bin/ps", "-Aco", "pid=,pcpu=,rss=,comm=")
	command.Env = []string{"LC_ALL=C"}
	output, err := command.Output()
	if err != nil {
		return rankings{}, err
	}
	rows := parsePS(string(output))
	for i := range rows {
		rows[i].start = starts[rows[i].PID]
	}
	return leaders(rows), nil
}

func parsePS(text string) []proc {
	var rows []proc
	for _, line := range strings.Split(text, "\n") {
		f := strings.Fields(line)
		if len(f) < 4 {
			continue
		}
		pid, e1 := strconv.Atoi(f[0])
		usage, e2 := strconv.ParseFloat(f[1], 64)
		rss, e3 := strconv.ParseInt(f[2], 10, 52)
		if e1 != nil || e2 != nil || e3 != nil || pid <= 0 || usage < 0 || math.IsNaN(usage) || math.IsInf(usage, 0) || rss < 0 {
			continue
		}
		rows = append(rows, proc{PID: pid, Name: filepath.Base(strings.Join(f[3:], " ")), CPU: usage, RSS: rss * 1024})
	}
	return rows
}
