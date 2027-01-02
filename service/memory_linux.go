package main

import (
	"context"

	"github.com/shirou/gopsutil/v4/mem"
)

func availableMemory(_ context.Context, v *mem.VirtualMemoryStat) uint64 { return v.Available }
