package main

import (
	"fmt"

	"golang.org/x/sys/unix"
)

func identify(pid int) (identity, bool) {
	info, err := unix.SysctlKinfoProc("kern.proc.pid", pid)
	if err != nil || int(info.Proc.P_pid) != pid {
		return identity{}, false
	}
	return identity{int(info.Eproc.Ucred.Uid), startTime(info), unix.ByteSliceToString(info.Proc.P_comm[:])}, true
}

func startTime(info *unix.KinfoProc) string {
	start := info.Proc.P_starttime
	return fmt.Sprintf("%d.%06d", start.Sec, start.Usec)
}

// startTimes runs before ps. A process that still has the same start time
// when it is labeled is the one that ps measured.
func startTimes() map[int]string {
	list, _ := unix.SysctlKinfoProcSlice("kern.proc.all")
	starts := make(map[int]string, len(list))
	for i := range list {
		starts[int(list[i].Proc.P_pid)] = startTime(&list[i])
	}
	return starts
}
