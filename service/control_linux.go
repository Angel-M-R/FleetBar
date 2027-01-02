package main

import (
	"os"
	"strconv"
	"syscall"
)

func identify(pid int) (identity, bool) {
	dir := "/proc/" + strconv.Itoa(pid)
	info, err := os.Stat(dir)
	if err != nil {
		return identity{}, false
	}
	owner, ok := info.Sys().(*syscall.Stat_t)
	if !ok {
		return identity{}, false
	}
	data, err := os.ReadFile(dir + "/stat")
	if err != nil {
		return identity{}, false
	}
	p, ok := parseStat(string(data))
	return identity{int(owner.Uid), strconv.FormatUint(p.start, 10), p.name}, ok
}
