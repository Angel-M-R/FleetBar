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
	for _, bad := range []string{`{}`, `{"v":1,"id":1,"op":"sample","target":"file"}`, `{"v":2,"id":1,"op":"sample"}`, `{"v":1,"id":0,"op":"processes"}`, `{"v":1,"id":1,"op":"sample"}{}`, `{"v":1,"id":1,"op":"disks","path":"/"}`} {
		if _, err := parseRequest([]byte(bad)); err == nil {
			t.Fatal("unexpected frame", bad)
		}
	}
	c := collector{}
	if c.respond(context.Background(), request{1, 1, "other"}).Error != "unsupported" {
		t.Fatal("unrecognized operation")
	}
	if c.respond(context.Background(), request{1, 2, "speedTest"}).Error != "disabled" {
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
	go func() { done <- serve(ctx, &c, reader, writer); writer.Close() }()
	responseStream := json.NewDecoder(replies)
	go func() {
		for i, op := range []string{"sample", "speedTest", "unknown", "disks"} {
			if err := json.NewEncoder(requests).Encode(request{1, uint32(i + 1), op}); err != nil {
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
	if serve(context.Background(), &collector{}, input, io.Discard) == nil {
		t.Fatal("accepted oversized input")
	}
}
