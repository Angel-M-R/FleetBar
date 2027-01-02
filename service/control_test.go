package main

import (
	"bufio"
	"context"
	"errors"
	"os"
	"os/exec"
	"syscall"
	"testing"
	"time"
)

// startProcess runs a shell that reports when its signal handler is ready.
func startProcess(t *testing.T, script string) *exec.Cmd {
	t.Helper()
	if os.Geteuid() == 0 {
		t.Skip("an agent running as root ends nothing")
	}
	cmd := exec.Command("/bin/sh", "-c", script+"; echo ready; while :; do sleep 0.1; done")
	output, err := cmd.StdoutPipe()
	if err != nil {
		t.Fatal(err)
	}
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { cmd.Process.Kill(); cmd.Wait() })
	if _, err := bufio.NewReader(output).ReadString('\n'); err != nil {
		t.Fatal(err)
	}
	return cmd
}

func row(c *processControl, pid int) proc {
	id, _ := identify(pid)
	return c.label(rankings{CPU: []proc{{PID: pid, start: id.start}}}).CPU[0]
}

func endedBy(t *testing.T, cmd *exec.Cmd) syscall.Signal {
	t.Helper()
	timer := time.AfterFunc(5*time.Second, func() { cmd.Process.Kill() })
	defer timer.Stop()
	var exit *exec.ExitError
	if !errors.As(cmd.Wait(), &exit) {
		t.Fatal("expected a signal")
	}
	return exit.Sys().(syscall.WaitStatus).Signal()
}

func TestEndProcess(t *testing.T) {
	cmd := startProcess(t, ":")
	c := &processControl{}
	p := row(c, cmd.Process.Pid)
	if p.Token == "" || p.Asked {
		t.Fatalf("own process must be offered: %+v", p)
	}
	if _, err := c.end(p.PID, (&processControl{}).token(p.PID, identity{}), false); err != changed {
		t.Fatal("another session's token", err)
	}
	if _, err := c.end(p.PID, p.Token, true); err != notRequested {
		t.Fatal("forced without asking first", err)
	}
	if sent, err := c.end(p.PID, p.Token, false); err != nil || !sent.Sent {
		t.Fatal(err)
	}
	if got := endedBy(t, cmd); got != syscall.SIGTERM {
		t.Fatal(got)
	}
	if _, err := c.end(p.PID, p.Token, true); err != changed {
		t.Fatal("the process is gone", err)
	}
	if row(c, p.PID).Token != "" || len(c.asked) != 0 {
		t.Fatal("ended process remains")
	}
}

func TestForceStubbornProcess(t *testing.T) {
	cmd := startProcess(t, `trap "" TERM`)
	c := &processControl{}
	p := row(c, cmd.Process.Pid)
	if _, err := c.end(p.PID, p.Token, false); err != nil {
		t.Fatal(err)
	}
	time.Sleep(200 * time.Millisecond)
	again := row(c, p.PID)
	if !again.Asked || again.Token != p.Token {
		t.Fatalf("must offer to force it: %+v", again)
	}
	if _, err := c.end(p.PID, p.Token, true); err != nil {
		t.Fatal(err)
	}
	if got := endedBy(t, cmd); got != syscall.SIGKILL {
		t.Fatal(got)
	}
}

func TestReusedPIDNeverMatches(t *testing.T) {
	c := &processControl{}
	first := c.token(40, identity{501, "100", "worker"})
	for _, other := range []string{
		c.token(41, identity{501, "100", "worker"}), c.token(40, identity{501, "101", "worker"}),
		c.token(40, identity{501, "100", "other"}),
	} {
		if first == other {
			t.Fatal("identity not sealed")
		}
	}
}

func TestProtectedProcesses(t *testing.T) {
	c := &processControl{}
	for _, pid := range []int{1, os.Getpid(), os.Getppid()} {
		if row(c, pid).Token != "" {
			t.Fatal("offered", pid)
		}
		id, ok := identify(pid)
		if !ok {
			t.Fatal("cannot identify", pid)
		}
		if _, err := c.end(pid, c.token(pid, id), false); err != protected {
			t.Fatal(pid, err)
		}
	}
	if eligible(4242, identity{uid: 0}) || eligible(4242, identity{uid: os.Geteuid() + 1}) {
		t.Fatal("only the current user's processes")
	}
}

// Every eligible row must carry a token, and only for the process measured.
func TestListedProcessesKeepTheirIdentity(t *testing.T) {
	cmd := startProcess(t, ":")
	lists, err := processes(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	for _, p := range (&processControl{}).label(lists).Memory {
		id, ok := identify(p.PID)
		if ok && id.start == p.start && eligible(p.PID, id) != (p.Token != "") {
			t.Fatalf("wrong token: %+v", p)
		}
		if p.start == "" {
			t.Fatalf("missing start time: %+v", p)
		}
	}
	reused := rankings{CPU: []proc{{PID: cmd.Process.Pid, start: "1"}, {PID: cmd.Process.Pid}}}
	for _, p := range (&processControl{}).label(reused).CPU {
		if p.Token != "" {
			t.Fatal("the PID belongs to another process now")
		}
	}
}
