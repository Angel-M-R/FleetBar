package main

import (
	"context"
	"os/exec"
	"regexp"
	"time"
)

var routeInterface = regexp.MustCompile(`(?m)^\s*interface:\s+(\S+)\s*$`)

func defaultDevice(ctx context.Context) string {
	ctx, cancel := context.WithTimeout(ctx, time.Second)
	defer cancel()
	command := exec.CommandContext(ctx, "/sbin/route", "-n", "get", "default")
	command.Env = []string{"LC_ALL=C"}
	output, err := command.Output()
	if err != nil {
		return ""
	}
	return parseRoute(string(output))
}

func parseRoute(text string) string {
	m := routeInterface.FindStringSubmatch(text)
	if m == nil || m[1] == "lo0" {
		return ""
	}
	return m[1]
}
