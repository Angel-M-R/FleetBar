package main

import (
	"context"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"strconv"
	"sync/atomic"
	"testing"
	"time"
)

func TestManualBudgetAndCooldown(t *testing.T) {
	var download, upload atomic.Int64
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/backend/garbage.php":
			n, err := strconv.Atoi(r.URL.Query().Get("ckSize"))
			if err != nil || n < 1 || n > 8 {
				w.WriteHeader(400)
				return
			}
			download.Add(int64(n * mib))
			_, _ = w.Write(make([]byte, n*mib))
		case "/backend/empty.php":
			if r.Method != "POST" || r.ContentLength > 2*mib {
				w.WriteHeader(413)
				return
			}
			n, _ := io.Copy(io.Discard, r.Body)
			upload.Add(n)
		default:
			w.WriteHeader(404)
		}
	}))
	defer server.Close()
	dir := t.TempDir()
	tests := speedTests{dir: dir, measure: func(ctx context.Context, base string) (*speedResult, error) {
		return measure(ctx, base, server.Client(), 10*mib)
	}}
	base := server.URL + "/backend/"
	if tests.status(base).Result != nil || upload.Load() != 0 || download.Load() != 0 {
		t.Fatal("auto test")
	}
	result, err := tests.run(context.Background(), base)
	if err != nil {
		t.Fatal(err)
	}
	if result.Download <= 0 || result.Upload <= 0 || download.Load() != 10*mib || upload.Load() != 10*mib || result.Transfer.Bytes != 20*mib {
		t.Fatal("byte budget or rates")
	}
	another := speedTests{dir: dir}
	if _, err := another.run(context.Background(), base); !errors.Is(err, limited) {
		t.Fatal("lost cooldown")
	}
	status := another.status(base)
	if status.Result == nil || status.Cooldown <= 0 || status.Running {
		t.Fatal("lost last measurement")
	}
}

func TestSlowRequestDoesNotBlockMetrics(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	started := make(chan struct{})
	release := make(chan struct{})
	c := collector{cfg: config{Volume: t.TempDir(), SpeedURL: "https://speed.example.com/"}, speed: speedTests{
		dir: t.TempDir(), measure: func(ctx context.Context, _ string) (*speedResult, error) {
			close(started)
			select {
			case <-release:
			case <-ctx.Done():
			}
			return nil, tooLarge
		},
	}}
	result := make(chan response, 1)
	go func() { result <- c.respond(ctx, request{Version: 1, ID: 3, Op: "speedTest"}) }()
	select {
	case <-started:
	case <-ctx.Done():
		t.Fatal("never started")
	}
	if c.respond(ctx, request{Version: 1, ID: 4, Op: "speedTest"}).Error != "cooldown" {
		t.Fatal("concurrent test")
	}
	m, err := c.sample(ctx)
	if err != nil || !m.Network.Running || m.CPU == nil {
		t.Fatal("telemetry stopped during manual test")
	}
	close(release)
	if (<-result).Error != "uploadTooLarge" {
		t.Fatal("wrong error")
	}
}

func TestServerUploadLimitReported(t *testing.T) {
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { w.WriteHeader(413) }))
	defer server.Close()
	err := transferChunk(context.Background(), server.URL+"/", server.Client(), []byte("test"), 4)
	if !errors.Is(err, tooLarge) {
		t.Fatal(err)
	}
}
