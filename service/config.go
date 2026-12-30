package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"io"
	"net/netip"
	"net/url"
	"os"
	"path/filepath"
	"strings"
)

type config struct {
	Volume    string `json:"volume"`
	Interface string `json:"interface"`
	Ping      string `json:"ping"`
	SpeedURL  string `json:"speedTestURL"`
}

func readConfig(home string) (config, error) {
	var c config
	file, err := os.Open(filepath.Join(home, ".config", "fleetbar", "agent.json"))
	if errors.Is(err, os.ErrNotExist) {
		return c, nil
	}
	if err != nil {
		return c, err
	}
	defer file.Close()
	data, err := io.ReadAll(io.LimitReader(file, 16385))
	if err != nil || len(data) > 16384 {
		return c, errors.New("cannot read agent.json (max 16 KiB)")
	}
	return decodeConfig(data)
}

func decodeConfig(data []byte) (config, error) {
	var c config
	dec := json.NewDecoder(bytes.NewReader(data))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&c); err != nil || dec.Decode(new(any)) != io.EOF {
		return config{}, errors.New("invalid agent.json")
	}
	if c.Volume != "" && !filepath.IsAbs(c.Volume) {
		return config{}, errors.New("volume must be an absolute path")
	}
	if c.Ping != "" {
		host, err := netip.ParseAddr(c.Ping)
		if err != nil || !host.Is4() || host.IsMulticast() || host.IsUnspecified() {
			return config{}, errors.New("ping must be an IPv4 address")
		}
	}
	if c.SpeedURL != "" {
		u, err := url.Parse(c.SpeedURL)
		if err != nil || u.Scheme != "https" || u.Hostname() == "" || u.User != nil || u.RawQuery != "" || u.ForceQuery || u.Fragment != "" {
			return config{}, errors.New("speedTestURL must be an HTTPS directory without credentials or query parameters")
		}
		c.SpeedURL = strings.TrimRight(c.SpeedURL, "/") + "/"
	}
	return c, nil
}
