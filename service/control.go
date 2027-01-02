package main

import (
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"errors"
	"fmt"
	"os"
	"sync"
	"syscall"
)

var (
	changed      = errors.New("changed")
	protected    = errors.New("protected")
	notRequested = errors.New("notRequested")
)

// identity tells a process apart from a later one with the same PID.
type identity struct {
	uid         int
	start, name string
}

// processControl signals only what this session has listed. A token seals the
// PID with its start time and name, so a confirmation can take as long as the
// person needs and still never reach a process that reused the PID.
type processControl struct {
	mu    sync.Mutex
	key   []byte
	asked map[int]string
}

func (c *processControl) token(pid int, id identity) string {
	if c.key == nil {
		c.key = make([]byte, 32)
		rand.Read(c.key)
	}
	mac := hmac.New(sha256.New, c.key)
	fmt.Fprintf(mac, "%d\x00%s\x00%s", pid, id.start, id.name)
	return base64.RawURLEncoding.EncodeToString(mac.Sum(nil)[:18])
}

// An agent running as root could end anything on the host. It offers nothing.
func eligible(pid int, id identity) bool {
	return pid > 1 && pid != os.Getpid() && pid != os.Getppid() && id.uid != 0 && id.uid == os.Geteuid()
}

// label adds tokens to the processes that the current user can end.
func (c *processControl) label(lists rankings) rankings {
	c.mu.Lock()
	defer c.mu.Unlock()
	for pid, token := range c.asked {
		if id, ok := identify(pid); !ok || c.token(pid, id) != token {
			delete(c.asked, pid)
		}
	}
	for _, rows := range [][]proc{lists.CPU, lists.Memory} {
		for i := range rows {
			id, ok := identify(rows[i].PID)
			if !ok || !eligible(rows[i].PID, id) || rows[i].start != id.start {
				continue
			}
			rows[i].Token = c.token(rows[i].PID, id)
			rows[i].Asked = c.asked[rows[i].PID] == rows[i].Token
		}
	}
	return lists
}

type signalSent struct {
	Sent bool `json:"sent"`
}

// end asks the process to quit. Forcing it is only possible after asking.
func (c *processControl) end(pid int, token string, force bool) (signalSent, error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	// On Linux, Go opens a pidfd here, which stays tied to the process that has
	// the PID now. Open it before the check, so the PID cannot change hands in
	// between. macOS has no such handle: the check runs right before the signal.
	target, err := os.FindProcess(pid)
	if err != nil {
		return signalSent{}, changed
	}
	defer target.Release()
	id, ok := identify(pid)
	if !ok || !hmac.Equal([]byte(c.token(pid, id)), []byte(token)) {
		return signalSent{}, changed
	}
	if !eligible(pid, id) {
		return signalSent{}, protected
	}
	signal := syscall.SIGTERM
	if force {
		if c.asked[pid] != token {
			return signalSent{}, notRequested
		}
		signal = syscall.SIGKILL
	}
	switch err := target.Signal(signal); {
	case errors.Is(err, os.ErrProcessDone):
		return signalSent{}, changed
	case errors.Is(err, os.ErrPermission):
		return signalSent{}, protected
	case err != nil:
		return signalSent{}, err
	}
	if c.asked == nil {
		c.asked = map[int]string{}
	}
	c.asked[pid] = token
	return signalSent{true}, nil
}
