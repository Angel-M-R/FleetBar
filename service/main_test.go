package main

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"testing"
	"time"
)

func TestStrictFrames(t *testing.T) {
	for _, bad := range []string{`{}`, `{"v":1,"id":1,"op":"sample","target":"file"}`, `{"v":2,"id":1,"op":"sample"}`, `{"v":1,"id":0,"op":"processes"}`, `{"v":1,"id":1,"op":"sample"}{}`, `{"v":1,"id":1,"op":"disks","path":"/"}`,
		`{"v":1,"id":1,"op":"endProcess"}`, `{"v":1,"id":1,"op":"endProcess","pid":7}`, `{"v":1,"id":1,"op":"endProcess","pid":-7,"token":"a"}`,
		`{"v":1,"id":1,"op":"endProcess","pid":7,"token":"a","signal":9}`, `{"v":1,"id":1,"op":"sample","pid":7}`, `{"v":1,"id":1,"op":"processes","force":true}`} {
		if _, err := parseRequest([]byte(bad)); err == nil {
			t.Fatal("unexpected frame", bad)
		}
	}
	c := collector{}
	if c.respond(context.Background(), request{Version: 1, ID: 1, Op: "other"}).Error != "unsupported" {
		t.Fatal("unrecognized operation")
	}
	if c.respond(context.Background(), request{Version: 1, ID: 2, Op: "speedTest"}).Error != "disabled" {
		t.Fatal("opt-in required")
	}
}

func TestDuplexStream(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 6*time.Second)
	defer cancel()
	reader, requests := io.Pipe()
	replies, writer := io.Pipe()
	defer requests.Close()
	defer replies.Close()
	c := collector{cfg: config{Volume: t.TempDir()}}
	done := make(chan error, 1)
	go func() { done <- serve(ctx, c.respond, reader, writer); writer.Close() }()
	responseStream := json.NewDecoder(replies)
	go func() {
		for i, op := range []string{"sample", "speedTest", "unknown", "disks"} {
			if err := json.NewEncoder(requests).Encode(request{Version: 1, ID: uint32(i + 1), Op: op}); err != nil {
				return
			}
		}
	}()
	got := map[uint32]response{}
	for range 4 {
		var res response
		if err := responseStream.Decode(&res); err != nil {
			t.Fatal(err)
		}
		if res.Version != 1 {
			t.Fatal("bad protocol version")
		}
		got[res.ID] = res
	}
	requests.Close()
	if err := <-done; err != nil {
		t.Fatal(err)
	}
	if got[2].Error != "disabled" || got[3].Error != "unsupported" {
		t.Fatal("request correlation")
	}
	payload, ok := got[1].Result.(map[string]any)
	if !ok || payload["cpu"] == nil || payload["memory"] == nil || payload["network"] == nil || payload["disk"] == nil {
		t.Fatal("missing metrics")
	}
	net := payload["network"].(map[string]any)
	inventory, ok := got[4].Result.(map[string]any)
	if !ok || payload["disksSupported"] != true || inventory["volumes"] == nil || inventory["unmounted"] == nil || inventory["partial"] == nil {
		t.Fatal("missing disk inventory")
	}
	if net["speedTestSupported"] != false || net["probedAt"] != nil {
		t.Fatal("unexpected network probe")
	}
}

func TestRejectOversizedCommand(t *testing.T) {
	input := bytes.NewReader(bytes.Repeat([]byte{'a'}, 8192))
	if serve(context.Background(), (&collector{}).respond, input, io.Discard) == nil {
		t.Fatal("accepted oversized input")
	}
}

func TestCancelDiskScanByIDAndReopen(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 4*time.Second)
	defer cancel()
	reader, requests := io.Pipe()
	replies, writer := io.Pipe()
	defer requests.Close()
	defer replies.Close()
	started := make(chan struct{})
	respond := func(work context.Context, r request) response {
		if r.ID == 1 {
			close(started)
			<-work.Done()
			return response{Version: 1, ID: r.ID, Error: "unavailable"}
		}
		return response{Version: 1, ID: r.ID, Result: r.Op}
	}
	done := make(chan error, 1)
	go func() { done <- serve(ctx, respond, reader, writer); writer.Close() }()
	send := func(id uint32, op string) {
		t.Helper()
		if err := json.NewEncoder(requests).Encode(request{Version: 1, ID: id, Op: op}); err != nil {
			t.Fatal(err)
		}
	}
	buf := json.NewDecoder(replies)
	next := func() response {
		t.Helper()
		var reply response
		if err := buf.Decode(&reply); err != nil {
			t.Fatal(err)
		}
		return reply
	}
	send(1, "disks")
	select {
	case <-started:
	case <-ctx.Done():
		t.Fatal("scan did not start")
	}
	send(42, "cancelDisks")
	send(2, "disks")
	if r := next(); r.ID != 2 || r.Error != "busy" {
		t.Fatalf("unrelated ID canceled scan: %+v", r)
	}
	send(3, "sample")
	if r := next(); r.ID != 3 || r.Result != "sample" {
		t.Fatal("another operation was blocked")
	}
	send(1, "cancelDisks")
	send(4, "disks")
	a, b := next(), next()
	if a.ID == 4 {
		a, b = b, a
	}
	if a.ID != 1 || a.Error != "unavailable" || b.ID != 4 || b.Result != "disks" || ctx.Err() != nil {
		t.Fatalf("scan cancellation or reopen failed: %+v %+v", a, b)
	}
	requests.Close()
	if err := <-done; err != nil {
		t.Fatal(err)
	}
}
