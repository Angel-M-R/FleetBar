//go:build darwin && cgo

package main

import (
	"context"

	"github.com/caseymrm/go-smc"
)

func cpuTemperature(_ context.Context) *float64 {
	v := smc.ReadTemperature()
	if v > 0 && v <= 130 {
		return &v
	}
	return nil
}
