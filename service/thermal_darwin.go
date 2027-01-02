//go:build darwin && cgo

package main

/*
#cgo CFLAGS: -Wno-four-char-constants -Wno-multichar
#cgo LDFLAGS: -framework IOKit -framework CoreFoundation
#include "smc_darwin.h"
*/
import "C"

import "context"

// Only the sample operation calls it, which never overlaps.
func cpuTemperature(_ context.Context) *float64 {
	if v := float64(C.hottest_cpu()); v > 0 {
		return &v
	}
	return nil
}
