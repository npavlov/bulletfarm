package server

import (
	"context"
	"fmt"
	"slices"
	"strings"

	"github.com/npavlov/bulletfarm/control-center/internal/store"
)

// The words a browser's User-Agent is read for, most specific first: Edge and
// Opera also claim Chrome, Chrome claims Safari, and Android claims Linux. Only
// these words reach a device's name, never the header's own text.
var (
	browserMarks = [][2]string{{"Edg", "Edge"}, {"OPR/", "Opera"}, {"SamsungBrowser/", "Samsung Internet"},
		{"Firefox/", "Firefox"}, {"FxiOS/", "Firefox"}, {"CriOS/", "Chrome"}, {"Chrome/", "Chrome"}, {"Safari/", "Safari"}}
	systemMarks = [][2]string{{"iPhone", "iPhone"}, {"iPad", "iPad"}, {"Android", "Android"},
		{"CrOS", "ChromeOS"}, {"Windows", "Windows"}, {"Macintosh", "Mac"}, {"Linux", "Linux"}}
)

func marked(agent string, marks [][2]string) string {
	for _, mark := range marks {
		if strings.Contains(agent, mark[0]) {
			return mark[1]
		}
	}
	return ""
}

// browserDeviceName names a device that gave no name itself: "Safari on
// iPhone", or "Paired device" when the header says neither.
func browserDeviceName(agent string) string {
	browser, system := marked(agent, browserMarks), marked(agent, systemMarks)
	switch {
	case browser != "" && system != "":
		return browser + " on " + system
	case browser != "" || system != "":
		return browser + system
	}
	return "Paired device"
}

// unusedDeviceName numbers a derived name another paired device has, so the
// operator can tell the rows apart when revoking one.
func unusedDeviceName(name string, paired []store.PairedDevice) string {
	taken := func(candidate string) bool {
		return slices.ContainsFunc(paired, func(d store.PairedDevice) bool { return d.Name == candidate })
	}
	candidate := name
	for n := 2; taken(candidate); n++ {
		candidate = fmt.Sprintf("%s (%d)", name, n)
	}
	return candidate
}

func (a *api) derivedDeviceName(ctx context.Context, agent string) string {
	name := browserDeviceName(agent)
	if a.devices == nil {
		return name
	}
	paired, err := a.devices.Devices(ctx)
	if err != nil {
		return name // the name is a convenience: pairing goes on without it
	}
	return unusedDeviceName(name, paired)
}
