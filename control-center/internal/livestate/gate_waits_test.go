package livestate

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

func writeGateWait(t *testing.T, city, attempt, run, service string, since time.Time) {
	t.Helper()
	dir := filepath.Join(city, ".gc", "bulletfarm", "gate-waits")
	if err := os.MkdirAll(dir, 0o700); err != nil {
		t.Fatal(err)
	}
	stamp := func(at time.Time) string { return at.UTC().Format(time.RFC3339) }
	raw := `{"run":"` + run + `","step":"test","unit":"search-index","tries":3,"waiting":{"for":"` + service + `","reason":"HTTP 502 on GET x","since":"` + stamp(since) + `","until":"` + stamp(since.Add(10*time.Minute)) + `"}}`
	if err := os.WriteFile(filepath.Join(dir, attempt+".json"), []byte(raw), 0o600); err != nil {
		t.Fatal(err)
	}
}

// A gate that waits out an outage says so on the run, the same in the list and
// the detail, while it waits and no longer.
func TestRunNamesTheOutageItsGateWaitsFor(t *testing.T) {
	now := time.Now()
	tests := []struct {
		name, run, service string
		since              time.Time
		want               string
	}{
		{"the forge", "demo-run", "forge", now.Add(-time.Minute), "The forge: the test gate for unit search-index tries again until "},
		{"the bead store", "demo-run", "store", now.Add(-time.Minute), "The bead store: the test gate for unit search-index tries again until "},
		{"another run's gate", "demo-other", "forge", now.Add(-time.Minute), ""},
		{"left by a gate that was killed", "demo-run", "forge", now.Add(-time.Hour), ""},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			city := t.TempDir()
			writeGateWait(t, city, "it-1", test.run, test.service, test.since)
			// Files another program left there explain nothing.
			if err := os.WriteFile(filepath.Join(city, ".gc", "bulletfarm", "gate-waits", "broken.json"), []byte("{"), 0o600); err != nil {
				t.Fatal(err)
			}
			client := &Client{Runner: pendingGateFake(testIteration("closed", "3", ""), "", ""), CityDir: city}
			detail, err := client.GetRunProgress(context.Background(), "demo-run")
			if err != nil {
				t.Fatal(err)
			}
			runs := []apigen.Run{detail.Run}
			runs[0].NextAction = apigen.RunNextAction{State: "active"}
			client.applyGateOutages(runs)
			for where, next := range map[string]apigen.RunNextAction{"detail": detail.NextAction, "list": runs[0].NextAction} {
				if test.want == "" {
					if next.Outage != nil {
						t.Errorf("%s: outage %+v", where, next.Outage)
					}
					continue
				}
				if next.Outage == nil || !strings.HasPrefix(next.WaitingFor, test.want) || !strings.HasSuffix(next.WaitingFor, " UTC. HTTP 502 on GET x") ||
					next.State != "active" || !strings.HasPrefix(test.want, next.AdvanceBy) {
					t.Errorf("%s = %+v", where, next)
				}
			}
		})
	}
	// An agent at work on another unit is the more useful answer.
	city := t.TempDir()
	writeGateWait(t, city, "it-1", "demo-run", "forge", now)
	held := []apigen.Run{{Id: "demo-run", Kind: "feature", Status: "open", NextAction: apigen.RunNextAction{State: "active", Holder: "demo--backend-1"}}}
	if (&Client{CityDir: city}).applyGateOutages(held); held[0].NextAction.Outage != nil {
		t.Errorf("held step = %+v", held[0].NextAction)
	}
}
