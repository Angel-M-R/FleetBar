package main

import (
	"math"
	"sort"
	"strings"
	"unicode"
)

type proc struct {
	PID  int     `json:"pid"`
	Name string  `json:"name"`
	CPU  float64 `json:"cpuPercent"`
	RSS  int64   `json:"rssBytes"`
	// Present only for a process that this agent can end.
	Token string `json:"token,omitempty"`
	Asked bool   `json:"endRequested,omitempty"`
	start string
}

type rankings struct {
	CPU    []proc `json:"byCpu"`
	Memory []proc `json:"byMemory"`
}

func displayName(name string) string {
	clean := strings.Map(func(r rune) rune {
		if unicode.IsControl(r) || unicode.Is(unicode.Cf, r) || unicode.Is(unicode.Zl, r) || unicode.Is(unicode.Zp, r) {
			return ' '
		}
		return r
	}, name)
	runes := []rune(strings.TrimSpace(clean))
	return string(runes[:min(128, len(runes))])
}

// Sort both rankings from one observation. Never send process arguments.
func leaders(rows []proc) rankings {
	rank := func(cpu bool) []proc {
		sort.Slice(rows, func(i, j int) bool {
			a, b := rows[i], rows[j]
			if cpu && a.CPU != b.CPU {
				return a.CPU > b.CPU
			}
			if !cpu && a.RSS != b.RSS {
				return a.RSS > b.RSS
			}
			return a.PID < b.PID
		})
		result := make([]proc, min(10, len(rows)))
		copy(result, rows)
		for i := range result {
			result[i].Name = displayName(result[i].Name)
			result[i].CPU = math.Round(result[i].CPU*100) / 100
		}
		return result
	}
	return rankings{rank(true), rank(false)}
}
