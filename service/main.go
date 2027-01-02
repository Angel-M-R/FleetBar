// Command fleetbar-agent serves a single local pipe or SSH session.
// It does not open a listening socket or accept shell commands.
package main

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"sync"
)

const version = "0.1.0-beta.4"
const protocolVersion = 1

type request struct {
	Version int    `json:"v"`
	ID      uint32 `json:"id"`
	Op      string `json:"op"`
	// Only for endProcess. The token comes from the last process list.
	PID   int    `json:"pid,omitempty"`
	Token string `json:"token,omitempty"`
	Force bool   `json:"force,omitempty"`
}

type response struct {
	Version int    `json:"v"`
	ID      uint32 `json:"id"`
	Result  any    `json:"result,omitempty"`
	Error   string `json:"error,omitempty"`
}

func parseRequest(line []byte) (request, error) {
	var r request
	dec := json.NewDecoder(bytes.NewReader(line))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&r); err != nil || dec.Decode(new(any)) != io.EOF || r.Version != protocolVersion || r.ID == 0 {
		return request{}, errors.New("invalid request")
	}
	if r.Op == "endProcess" {
		if r.PID < 1 || r.Token == "" {
			return request{}, errors.New("invalid request")
		}
	} else if r.PID != 0 || r.Token != "" || r.Force {
		return request{}, errors.New("invalid request")
	}
	return r, nil
}

func (c *collector) respond(ctx context.Context, r request) response {
	reply := response{Version: protocolVersion, ID: r.ID}
	var err error
	switch r.Op {
	case "sample":
		reply.Result, err = c.sample(ctx)
	case "processes":
		var lists rankings
		if lists, err = processes(ctx); err == nil {
			reply.Result = c.control.label(lists)
		}
	case "endProcess":
		reply.Result, err = c.control.end(r.PID, r.Token, r.Force)
	case "disks":
		reply.Result, err = listDisks(ctx, c.cfg.Volume)
	case "speedTest":
		reply.Result, err = c.speed.run(ctx, c.cfg.SpeedURL)
	default:
		reply.Error = "unsupported"
	}
	if err != nil {
		reply.Result = nil
		reply.Error = "unavailable"
		for _, known := range []error{denied, limited, storage, tooLarge, downloadFailed, uploadFailed, timedOut, changed, protected, notRequested} {
			if errors.Is(err, known) {
				reply.Error = known.Error()
				break
			}
		}
	}
	return reply
}

// A slow transfer must not stall normal readings. Only one request per
// operation can be in flight, and the caller correlates replies by ID.
func serve(ctx context.Context, respond func(context.Context, request) response, r io.Reader, w io.Writer) error {
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	reader := bufio.NewScanner(r)
	reader.Buffer(make([]byte, 1024), 4096)
	encoder := json.NewEncoder(w)
	var output sync.Mutex
	send := func(reply response) {
		output.Lock()
		defer output.Unlock()
		if encoder.Encode(reply) != nil {
			cancel()
		}
	}
	var running sync.WaitGroup
	slots := map[string]chan struct{}{
		"sample": make(chan struct{}, 1), "processes": make(chan struct{}, 1),
		"speedTest": make(chan struct{}, 1), "endProcess": make(chan struct{}, 1),
	}
	// A scan may be reopened while the previous subprocess is exiting.
	var scanID uint32
	var scan context.Context
	var cancelScan context.CancelFunc
	scanSlot := make(chan struct{}, 1)
	for reader.Scan() {
		if ctx.Err() != nil {
			break
		}
		req, err := parseRequest(reader.Bytes())
		if err != nil {
			cancel()
			running.Wait()
			return err
		}
		switch req.Op {
		case "cancelDisks":
			// A one-way signal for the original ID, never a second reply.
			if scanID == req.ID && cancelScan != nil {
				cancelScan()
			}
			continue
		case "disks":
			if scan != nil && scan.Err() == nil {
				send(response{Version: protocolVersion, ID: req.ID, Error: "busy"})
				continue
			}
			work, stop := context.WithCancel(ctx)
			scanID, scan, cancelScan = req.ID, work, stop
			running.Go(func() {
				select {
				case scanSlot <- struct{}{}:
					result := respond(work, req)
					<-scanSlot
					stop()
					send(result)
				case <-work.Done():
					stop()
					send(response{Version: protocolVersion, ID: req.ID, Error: "unavailable"})
				}
			})
			continue
		}
		slot, ok := slots[req.Op]
		if !ok {
			send(response{Version: protocolVersion, ID: req.ID, Error: "unsupported"})
			continue
		}
		select {
		case slot <- struct{}{}:
			running.Go(func() {
				result := respond(ctx, req)
				<-slot
				send(result)
			})
		default:
			send(response{Version: protocolVersion, ID: req.ID, Error: "busy"})
		}
	}
	cancel()
	running.Wait()
	return reader.Err()
}

func run(args []string) error {
	if len(args) != 1 {
		return errors.New("usage: fleetbar-agent sample | stdio | version")
	}
	if args[0] == "version" {
		fmt.Println(version)
		return nil
	}
	home, err := os.UserHomeDir()
	if err != nil {
		return errors.New("no home directory")
	}
	cfg, err := readConfig(home)
	if err != nil {
		return err
	}
	c := collector{cfg: cfg, speed: speedTests{dir: filepath.Join(home, ".local", "state", "fleetbar"), measure: measureSpeed}}
	ctx := context.Background()
	switch args[0] {
	case "sample":
		m, err := c.sample(ctx)
		if err != nil {
			return err
		}
		return json.NewEncoder(os.Stdout).Encode(m)
	case "stdio":
		return serve(ctx, c.respond, os.Stdin, os.Stdout)
	default:
		return errors.New("usage: fleetbar-agent sample | stdio | version")
	}
}

func main() {
	if err := run(os.Args[1:]); err != nil {
		fmt.Fprintln(os.Stderr, "fleetbar-agent:", err)
		os.Exit(1)
	}
}
