package main

import (
	"github.com/shirou/gopsutil/v4/cpu"
	gnet "github.com/shirou/gopsutil/v4/net"
	"strings"
	"testing"
	"time"
)

func TestSamplesMeasureProcessorTime(t *testing.T) {
	before := []cpu.TimesStat{{CPU: "0", User: 5, Idle: 1}, {CPU: "1", System: 2, Idle: 1}}
	after := []cpu.TimesStat{{CPU: "0", User: 6, Idle: 4}, {CPU: "1", System: 8, Idle: 3}}
	got := usage(before, after)
	if *got.Usage != 58.3 || *got.Logical[0] != 25 || *got.Logical[1] != 75 {
		t.Fatal(got)
	}
	if usage(before, after[:1]).Logical != nil {
		t.Fatal("different CPU count must clear the baseline")
	}
	after[0].User = 2
	got = usage(before, after)
	if got.Logical[0] != nil || *got.Logical[1] != 75 {
		t.Fatal("reset counter moved an index")
	}
	if usage(before, before).Usage != nil {
		t.Fatal("zero interval")
	}
	if usage(nil, nil) != nil {
		t.Fatal("empty readings")
	}
}

func TestNetworkChangesAreGaps(t *testing.T) {
	nics := []gnet.IOCountersStat{{Name: "lo0", BytesRecv: 100000}, {Name: "en1", BytesRecv: 10}, {Name: "en0", BytesRecv: 100, BytesSent: 30}}
	before := counters{at: time.Now(), device: selectDevice(nics, "")}
	after := counters{at: before.at.Add(2 * time.Second), device: &gnet.IOCountersStat{Name: "en0", BytesRecv: 200, BytesSent: 130}}
	rx, tx := traffic(before, after)
	if *rx != 50 || *tx != 50 {
		t.Fatal("incorrect rates")
	}
	after.device = selectDevice(nics, "en1")
	if rx, tx := traffic(before, after); rx != nil || tx != nil {
		t.Fatal("mixed interfaces")
	}
	after.device = &gnet.IOCountersStat{Name: "en0", BytesRecv: 5, BytesSent: 30}
	if rx, tx := traffic(before, after); rx != nil || tx == nil || *tx != 0 {
		t.Fatal("reset versus zero")
	}
	if selectDevice(nics, "missing") != nil {
		t.Fatal("configured interface must never silently change")
	}
}

func TestLeadersAreBoundedStableAndIndependent(t *testing.T) {
	var rows []proc
	for i := 1; i <= 27; i++ {
		rows = append(rows, proc{PID: i, Name: "name", CPU: float64(27 - i), RSS: int64(i)})
	}
	rows[0].Name = "live\napp\u202e"
	rows[1].CPU = rows[0].CPU
	best := leaders(rows)
	if len(best.CPU) != 10 || len(best.Memory) != 10 || best.CPU[0].PID != 1 || best.Memory[0].PID != 27 || best.CPU[0].Name != "live app" {
		t.Fatal("wrong leaders")
	}
	if len([]rune(displayName(strings.Repeat("x", 130)))) != 128 {
		t.Fatal("name limit")
	}
}

func TestParseProbe(t *testing.T) {
	now := time.Now()
	p := parsePing([]byte("time=1.1 ms\ntime=2.1 ms\n33.3% packet loss\n"), now)
	if *p.Latency != 1.6 || *p.Loss != 33.3 || *p.At != now {
		t.Fatal(p)
	}
	p = parsePing([]byte("100% packet loss"), now)
	if *p.Loss != 100 || p.Latency != nil {
		t.Fatal(p)
	}
	if parsePing(nil, now).At != nil {
		t.Fatal("missing tool")
	}
}

func TestOptInOnly(t *testing.T) {
	cfg, err := readConfig(t.TempDir())
	if err != nil || cfg.SpeedURL != "" || cfg.Ping != "" {
		t.Fatal("external probes must be off by default")
	}
	for _, bad := range []string{
		`{"speedTestURL":"http://example.test/"}`, `{"speedTestURL":"https://user@example.test/"}`,
		`{"speedTestURL":"https://example.test/?x"}`, `{"ping":"-f"}`, `{"volume":"relative"}`,
		`{"unknown":true}`, `{} {}`,
	} {
		if _, err := decodeConfig([]byte(bad)); err == nil {
			t.Fatalf("accepted %s", bad)
		}
	}
	good, err := decodeConfig([]byte(`{"interface":"en0","volume":"/","ping":"192.0.2.1","speedTestURL":"https://speed.example.com/backend"}`))
	if err != nil || good.SpeedURL != "https://speed.example.com/backend/" {
		t.Fatal(err)
	}
}
