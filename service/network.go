package main

import (
	"context"
	"os/exec"
	"regexp"
	"runtime"
	"strconv"
	"sync"
	"time"
)

type network struct {
	RX *float64 `json:"rxBytesPerSecond"`
	TX *float64 `json:"txBytesPerSecond"`
	Probe
	Speed
}

type Probe struct {
	Latency *float64   `json:"latencyMs"`
	Loss    *float64   `json:"packetLossPercent"`
	At      *time.Time `json:"probedAt"`
}

type pingProbe struct {
	mu    sync.Mutex
	last  time.Time
	value Probe
}

var pingTime = regexp.MustCompile(`time[=<]([0-9]+(?:\.[0-9]+)?)\s*ms`)
var lossPercent = regexp.MustCompile(`([0-9]+(?:\.[0-9]+)?)%\s*packet loss`)

func parsePing(data []byte, now time.Time) Probe {
	loss := lossPercent.FindSubmatch(data)
	if len(loss) < 2 {
		return Probe{}
	}
	n, err := strconv.ParseFloat(string(loss[1]), 64)
	if err != nil || n < 0 || n > 100 {
		return Probe{}
	}
	out := Probe{Loss: &n, At: &now}
	var sum float64
	matches := pingTime.FindAllSubmatch(data, 3)
	for _, m := range matches {
		ms, err := strconv.ParseFloat(string(m[1]), 64)
		if err != nil {
			return Probe{}
		}
		sum += ms
	}
	if len(matches) > 0 {
		avg := sum / float64(len(matches))
		out.Latency = &avg
	}
	return out
}

// No probe runs unless the machine owner has explicitly chosen an address.
func (p *pingProbe) read(ctx context.Context, address string) Probe {
	if address == "" {
		return Probe{}
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	if time.Since(p.last) >= 30*time.Second {
		p.last = time.Now()
		go func() {
			ctx, cancel := context.WithTimeout(ctx, 6*time.Second)
			defer cancel()
			// Bound the wait for each reply. Without it, ping outlives the
			// deadline when every packet is lost and reports nothing.
			path, wait := "/bin/ping", "1"
			if runtime.GOOS == "darwin" {
				path, wait = "/sbin/ping", "1000"
			}
			cmd := exec.CommandContext(ctx, path, "-n", "-c", "3", "-W", wait, address)
			cmd.Env = []string{"LC_ALL=C"}
			data, _ := cmd.Output()
			result := parsePing(data, time.Now().UTC())
			p.mu.Lock()
			p.value = result
			p.mu.Unlock()
		}()
	}
	return p.value
}
