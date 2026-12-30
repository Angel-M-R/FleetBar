//go:build linux || (darwin && !cgo)

package main

import (
	"context"
	"strings"

	"github.com/shirou/gopsutil/v4/sensors"
)

func cpuTemperature(ctx context.Context) *float64 {
	temps, _ := sensors.TemperaturesWithContext(ctx)
	return hottestCPU(temps)
}

func hottestCPU(list []sensors.TemperatureStat) *float64 {
	var hottest float64
	for _, s := range list {
		k := strings.ToLower(s.SensorKey)
		if !strings.Contains(k, "cpu") && !strings.Contains(k, "coretemp") && !strings.Contains(k, "k10temp") &&
			!strings.Contains(k, "soc_thermal") && !strings.Contains(k, "package id") {
			continue
		}
		if s.Temperature > hottest && s.Temperature <= 130 {
			hottest = s.Temperature
		}
	}
	if hottest == 0 {
		return nil
	}
	return &hottest
}
