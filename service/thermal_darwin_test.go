//go:build darwin && cgo

package main

import (
	"context"
	"testing"
)

// Virtual machines have no sensors. Any reading must be a plausible one, and
// repeated calls reuse the sensors found by the first.
func TestMacCPUTemperature(t *testing.T) {
	for range 3 {
		if v := cpuTemperature(context.Background()); v != nil && (*v < 15 || *v > 130) {
			t.Fatalf("implausible temperature: %v", *v)
		}
	}
}
