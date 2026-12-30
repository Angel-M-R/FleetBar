package main

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math"
	"net/http"
	"os"
	"path/filepath"
	"sync"
	"syscall"
	"time"
)

// A test can only target the LibreSpeed directory in this host's own config.
// The wire protocol has no URL, size, file, command or header parameters.
const mib = 1 << 20

type transfer struct {
	Bytes    int64 `json:"bytes"`
	Duration int64 `json:"durationMs"`
}

type speedResult struct {
	Time     time.Time `json:"measuredAt"`
	Download float64   `json:"downloadMbps"`
	Upload   float64   `json:"uploadMbps"`
	Transfer transfer  `json:"transfer"`
}

type Speed struct {
	Enabled  bool         `json:"speedTestSupported"`
	Running  bool         `json:"speedTestRunning"`
	Cooldown int          `json:"speedTestCooldownSeconds"`
	Result   *speedResult `json:"lastSpeedTest"`
}

type speedHistory struct {
	Started time.Time    `json:"started"`
	Result  *speedResult `json:"last"`
}

type speedTests struct {
	dir     string
	measure func(context.Context, string) (*speedResult, error)
	mu      sync.Mutex
	running bool
}

var (
	denied         = errors.New("disabled")
	limited        = errors.New("cooldown")
	storage        = errors.New("storage")
	tooLarge       = errors.New("uploadTooLarge")
	downloadFailed = errors.New("download")
	uploadFailed   = errors.New("upload")
	timedOut       = errors.New("timeout")
)

func (s *speedTests) read() (speedHistory, error) {
	var state speedHistory
	data, err := os.ReadFile(filepath.Join(s.dir, "speed.json"))
	if errors.Is(err, os.ErrNotExist) {
		return state, nil
	}
	if err != nil || json.Unmarshal(data, &state) != nil {
		return speedHistory{}, storage
	}
	return state, nil
}

func (s *speedTests) save(state speedHistory) error {
	f, err := os.CreateTemp(s.dir, ".speed-*")
	if err != nil {
		return storage
	}
	defer os.Remove(f.Name())
	err = json.NewEncoder(f).Encode(state)
	if f.Close() != nil || err != nil || os.Rename(f.Name(), filepath.Join(s.dir, "speed.json")) != nil {
		return storage
	}
	return nil
}

func (s *speedTests) status(base string) Speed {
	if base == "" {
		return Speed{}
	}
	state, err := s.read()
	if err != nil {
		return Speed{}
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	return Speed{Enabled: true, Running: s.running, Result: state.Result,
		Cooldown: max(0, int(math.Ceil((time.Minute - time.Since(state.Started)).Seconds())))}
}

func (s *speedTests) run(ctx context.Context, base string) (*speedResult, error) {
	if base == "" {
		return nil, denied
	}
	if os.MkdirAll(s.dir, 0700) != nil {
		return nil, storage
	}
	lock, err := os.OpenFile(filepath.Join(s.dir, "speed.lock"), os.O_CREATE|os.O_RDWR, 0600)
	if err != nil {
		return nil, storage
	}
	defer lock.Close()
	if syscall.Flock(int(lock.Fd()), syscall.LOCK_EX|syscall.LOCK_NB) != nil {
		return nil, limited
	}
	state, err := s.read()
	if err != nil {
		return nil, err
	}
	if time.Since(state.Started) < time.Minute {
		return nil, limited
	}
	state.Started = time.Now().UTC()
	if err := s.save(state); err != nil {
		return nil, err
	}
	s.mu.Lock()
	s.running = true
	s.mu.Unlock()
	defer func() { s.mu.Lock(); s.running = false; s.mu.Unlock() }()
	result, err := s.measure(ctx, base)
	if err != nil {
		return nil, err
	}
	state.Result = result
	if err := s.save(state); err != nil {
		return nil, err
	}
	return result, nil
}

func measureSpeed(ctx context.Context, base string) (*speedResult, error) {
	client := &http.Client{CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	defer client.CloseIdleConnections()
	return measure(ctx, base, client, 512*mib)
}

func measure(ctx context.Context, base string, client *http.Client, limit int64) (*speedResult, error) {
	start := time.Now()
	down, rx, err := direction(ctx, base, client, limit, nil)
	if err != nil {
		return nil, err
	}
	payload := make([]byte, 2*mib)
	rand.Read(payload)
	up, tx, err := direction(ctx, base, client, limit, payload)
	if err != nil {
		return nil, err
	}
	return &speedResult{Time: time.Now().UTC(), Download: down, Upload: up, Transfer: transfer{
		Bytes: rx + tx, Duration: max(1, time.Since(start).Milliseconds()),
	}}, nil
}

// Warm up once, then use up to four streams. Reserve each body against
// the limit before starting it, including warm-up and unfinished requests.
func direction(ctx context.Context, base string, client *http.Client, limit int64, payload []byte) (float64, int64, error) {
	ctx, cancel := context.WithTimeout(ctx, 10*time.Second)
	defer cancel()
	chunk := int64(8 * mib)
	if payload != nil {
		chunk = int64(len(payload))
	}
	start := time.Now()
	if err := transferChunk(ctx, base, client, payload, mib); err != nil {
		return 0, 0, err
	}
	bytesDone := int64(mib)
	reserved := bytesDone
	measured := time.Now()
	if time.Since(start) > time.Second {
		chunk = mib
	}
	type outcome struct {
		bytes int64
		err   error
	}
	results := make(chan outcome, 4)
	active := 0
	for {
		for active < 4 && reserved < limit && time.Since(start) < 8*time.Second && ctx.Err() == nil {
			n := min(chunk, limit-reserved)
			reserved += n
			active++
			go func() { results <- outcome{n, transferChunk(ctx, base, client, payload, n)} }()
		}
		if active == 0 {
			break
		}
		r := <-results
		active--
		if r.err != nil {
			if errors.Is(ctx.Err(), context.DeadlineExceeded) && bytesDone > mib {
				continue
			}
			return 0, 0, r.err
		}
		bytesDone += r.bytes
	}
	if bytesDone <= mib {
		return 0, 0, timedOut
	}
	return float64(bytesDone-mib) * 8 / time.Since(measured).Seconds() / 1e6, bytesDone, nil
}

func transferChunk(ctx context.Context, base string, client *http.Client, payload []byte, n int64) error {
	method, target, failure := http.MethodGet, fmt.Sprintf("garbage.php?ckSize=%d&r=%d", n/mib, time.Now().UnixNano()), downloadFailed
	var body io.Reader
	if payload != nil {
		method, target, failure = http.MethodPost, "empty.php", uploadFailed
		body = bytes.NewReader(payload[:n])
	}
	req, err := http.NewRequestWithContext(ctx, method, base+target, body)
	if err != nil {
		return failure
	}
	req.Header.Set("Cache-Control", "no-store")
	req.Header.Set("Accept-Encoding", "identity")
	if payload != nil {
		req.Header.Set("Content-Type", "application/octet-stream")
	}
	res, err := client.Do(req)
	if err != nil {
		if ctx.Err() != nil {
			return timedOut
		}
		return failure
	}
	defer res.Body.Close()
	if res.StatusCode == http.StatusRequestEntityTooLarge && payload != nil {
		return tooLarge
	}
	if res.StatusCode < 200 || res.StatusCode >= 300 {
		return failure
	}
	if payload != nil {
		_, err = io.Copy(io.Discard, io.LimitReader(res.Body, 4096))
	} else {
		_, err = io.CopyN(io.Discard, res.Body, n)
	}
	if err != nil {
		return failure
	}
	return nil
}
