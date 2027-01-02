package main

import (
	"context"
	"os"
	"strconv"
	"strings"
	"time"

	"github.com/shirou/gopsutil/v4/cpu"
)

type procCounter struct {
	name         string
	start, ticks uint64
	rss          int64
}

// Field 2 in /proc/PID/stat can contain spaces and closing parentheses.
// Start time (field 22) distinguishes two processes that reused a PID.
func parseStat(text string) (procCounter, bool) {
	start, end := strings.IndexByte(text, '('), strings.LastIndexByte(text, ')')
	if start < 0 || end <= start {
		return procCounter{}, false
	}
	fields := strings.Fields(text[end+1:])
	if len(fields) < 22 {
		return procCounter{}, false
	}
	user, e1 := strconv.ParseUint(fields[11], 10, 64)
	sys, e2 := strconv.ParseUint(fields[12], 10, 64)
	birth, e3 := strconv.ParseUint(fields[19], 10, 64)
	pages, e4 := strconv.ParseInt(fields[21], 10, 64)
	if e1 != nil || e2 != nil || e3 != nil || e4 != nil || pages < 0 {
		return procCounter{}, false
	}
	return procCounter{text[start+1 : end], birth, user + sys, pages * int64(os.Getpagesize())}, true
}

func readProcs(ctx context.Context) (map[int]procCounter, error) {
	dirs, err := os.ReadDir("/proc")
	if err != nil {
		return nil, err
	}
	rows := map[int]procCounter{}
	for _, entry := range dirs {
		if ctx.Err() != nil {
			return nil, ctx.Err()
		}
		pid, err := strconv.Atoi(entry.Name())
		if err != nil || pid < 1 {
			continue
		}
		data, err := os.ReadFile("/proc/" + entry.Name() + "/stat")
		if err != nil {
			continue
		}
		if p, ok := parseStat(string(data)); ok {
			rows[pid] = p
		}
	}
	return rows, nil
}

func processes(ctx context.Context) (rankings, error) {
	a, err := readProcs(ctx)
	if err != nil {
		return rankings{}, err
	}
	start := time.Now()
	select {
	case <-ctx.Done():
		return rankings{}, ctx.Err()
	case <-time.After(time.Second):
	}
	b, err := readProcs(ctx)
	if err != nil {
		return rankings{}, err
	}
	ticks := time.Since(start).Seconds() * cpu.ClocksPerSec
	rows := make([]proc, 0, len(b))
	for pid, p := range b {
		prev, ok := a[pid]
		if !ok || p.start != prev.start || p.ticks < prev.ticks {
			continue
		}
		rows = append(rows, proc{
			PID: pid, Name: p.name, CPU: 100 * float64(p.ticks-prev.ticks) / ticks, RSS: p.rss,
			start: strconv.FormatUint(p.start, 10),
		})
	}
	return leaders(rows), nil
}
