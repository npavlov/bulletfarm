// Package version reports the build's identity. The values are stamped at
// link time by the Makefile (-ldflags -X), which reads the version from the
// pack's pack.toml; a plain `go build` leaves the defaults and falls back to
// the module build info.
package version

import (
	"fmt"
	"runtime"
	"runtime/debug"
)

var (
	// Version is the product version, e.g. 0.1.0; "+dirty" marks a build of
	// a checkout with uncommitted changes.
	Version = "dev"
	// Commit is the git commit the binary was built from.
	Commit = ""
	// Date is the build time in RFC 3339.
	Date = ""
)

// Info is the build identity.
type Info struct {
	Version   string `json:"version"`
	Commit    string `json:"commit,omitempty"`
	Date      string `json:"date,omitempty"`
	GoVersion string `json:"goVersion"`
}

// Get returns the build identity, filling the commit from the VCS stamp
// the Go toolchain embeds when it was not set at link time.
func Get() Info {
	info := Info{Version: Version, Commit: Commit, Date: Date, GoVersion: runtime.Version()}
	if info.Commit == "" {
		if bi, ok := debug.ReadBuildInfo(); ok {
			for _, s := range bi.Settings {
				switch s.Key {
				case "vcs.revision":
					info.Commit = s.Value
				case "vcs.time":
					if info.Date == "" {
						info.Date = s.Value
					}
				}
			}
		}
	}
	return info
}

// String renders the identity on one line.
func (i Info) String() string {
	s := "bulletfarm-cc " + i.Version
	if i.Commit != "" {
		c := i.Commit
		if len(c) > 12 {
			c = c[:12]
		}
		s += " (" + c + ")"
	}
	if i.Date != "" {
		s += " built " + i.Date
	}
	return fmt.Sprintf("%s %s", s, i.GoVersion)
}
