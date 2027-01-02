package main

import (
	"context"
	"math"
	"os"
	"runtime"
	"strings"
	"time"

	"github.com/shirou/gopsutil/v4/cpu"
	"github.com/shirou/gopsutil/v4/load"
	"github.com/shirou/gopsutil/v4/mem"
	gnet "github.com/shirou/gopsutil/v4/net"
)

type metrics struct {
	OS                 string     `json:"os"`
	CPU                *processor `json:"cpu"`
	Memory             *memory    `json:"memory"`
	Disk               *volume    `json:"disk"`
	Network            network    `json:"network"`
	ProcessesSupported bool       `json:"processesSupported"`
	DisksSupported     bool       `json:"disksSupported"`
}

type processor struct {
	Count       int        `json:"cores"`
	Usage       *float64   `json:"usedPercent"`
	Logical     []*float64 `json:"logicalPercent,omitempty"`
	Load        *float64   `json:"load1m"`
	Temperature *float64   `json:"temperatureC"`
}

type memory struct {
	Total     float64 `json:"totalGiB"`
	Available float64 `json:"availableGiB"`
	Used      float64 `json:"usedPercent"`
}

type volume struct {
	Total     float64 `json:"totalGiB"`
	Available float64 `json:"availableGiB"`
	Reserved  float64 `json:"reservedGiB"`
}

type counters struct {
	at     time.Time
	cpus   []cpu.TimesStat
	device *gnet.IOCountersStat
}

const gib = 1 << 30

func readCounters(ctx context.Context, device string) counters {
	times, _ := cpu.Times(true)
	nics, _ := gnet.IOCounters(true)
	at := time.Now()
	if device != "" {
		return counters{at, times, selectDevice(nics, device)}
	}
	// The default route is the host's own traffic. Without one, take the
	// busiest device.
	selected := selectDevice(nics, "")
	if name := defaultDevice(ctx); name != "" {
		if nic := selectDevice(nics, name); nic != nil {
			selected = nic
		}
	}
	return counters{at, times, selected}
}

// Keep the selected device stable. Summing bridge, tunnel and physical
// counters can count the same bytes more than once.
func selectDevice(nics []gnet.IOCountersStat, name string) *gnet.IOCountersStat {
	var best *gnet.IOCountersStat
	for i := range nics {
		nic := &nics[i]
		if name != "" {
			if nic.Name == name {
				return nic
			}
			continue
		}
		if nic.Name == "lo" || nic.Name == "lo0" || strings.HasPrefix(nic.Name, "veth") ||
			strings.HasPrefix(nic.Name, "docker") || strings.HasPrefix(nic.Name, "br-") {
			continue
		}
		if best == nil || nic.BytesRecv+nic.BytesSent > best.BytesRecv+best.BytesSent {
			best = nic
		}
	}
	return best
}

func traffic(before, after counters) (rx, tx *float64) {
	a, b := before.device, after.device
	interval := after.at.Sub(before.at).Seconds()
	if interval <= 0 || a == nil || b == nil || a.Name != b.Name {
		return
	}
	rate := func(prev, next uint64) *float64 {
		if next < prev {
			return nil
		}
		v := float64(next-prev) / interval
		return &v
	}
	return rate(a.BytesRecv, b.BytesRecv), rate(a.BytesSent, b.BytesSent)
}

func active(t cpu.TimesStat) float64 {
	// Guest time is already present in Linux user and nice time.
	return t.User + t.System + t.Nice + t.Irq + t.Softirq + t.Steal
}

func percent(busy, elapsed float64) *float64 {
	if elapsed <= 0 || busy < 0 || busy > elapsed {
		return nil
	}
	v := math.Round(1000*busy/elapsed) / 10
	return &v
}

func usage(before, after []cpu.TimesStat) *processor {
	if len(after) == 0 {
		return nil
	}
	result := &processor{Count: len(after)}
	if len(after) > 1024 || len(before) != len(after) {
		return result
	}
	result.Logical = make([]*float64, len(after))
	var sum, ticks float64
	for i, b := range after {
		a := before[i]
		if a.CPU != b.CPU {
			continue
		}
		busy := active(b) - active(a)
		idle := b.Idle - a.Idle + b.Iowait - a.Iowait
		elapsed := busy + idle
		p := percent(busy, elapsed)
		if p == nil {
			continue
		}
		result.Logical[i] = p
		sum += busy
		ticks += elapsed
	}
	result.Usage = percent(sum, ticks)
	return result
}

type collector struct {
	cfg      config
	previous counters
	probe    pingProbe
	speed    speedTests
	control  processControl
}

func (c *collector) sample(ctx context.Context) (metrics, error) {
	if c.previous.at.IsZero() {
		c.previous = readCounters(ctx, c.cfg.Interface)
		select {
		case <-ctx.Done():
			return metrics{}, ctx.Err()
		case <-time.After(350 * time.Millisecond):
		}
	}
	next := readCounters(ctx, c.cfg.Interface)
	m := metrics{OS: runtime.GOOS, CPU: usage(c.previous.cpus, next.cpus), ProcessesSupported: true, DisksSupported: true}
	m.Network.RX, m.Network.TX = traffic(c.previous, next)
	c.previous = next
	if m.CPU != nil {
		if avg, err := load.Avg(); err == nil {
			m.CPU.Load = &avg.Load1
		}

		m.CPU.Temperature = cpuTemperature(ctx)
	}
	if v, err := mem.VirtualMemory(); err == nil && v.Total > 0 && v.Available <= v.Total {
		free := availableMemory(ctx, v)
		m.Memory = &memory{float64(v.Total) / gib, float64(free) / gib, 100 * float64(v.Total-free) / float64(v.Total)}
	}
	root := c.cfg.Volume
	if root == "" {
		root, _ = os.UserHomeDir()
	}
	if v, ok := readSpace(root); ok {
		m.Disk = &volume{float64(v.Total) / gib, float64(v.Available) / gib, float64(v.Reserved) / gib}
	}
	m.Network.Probe = c.probe.read(ctx, c.cfg.Ping)
	m.Network.Speed = c.speed.status(c.cfg.SpeedURL)
	return m, nil
}
