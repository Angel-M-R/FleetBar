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
	start := info.Proc.P_starttime
	return identity{
		int(info.Eproc.Ucred.Uid), fmt.Sprintf("%d.%06d", start.Sec, start.Usec),
		unix.ByteSliceToString(info.Proc.P_comm[:]),
	}, true
}
