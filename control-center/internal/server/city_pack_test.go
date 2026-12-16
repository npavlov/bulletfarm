package server

import (
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/events"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
)

const missingPack = `{"city":"/srv/city","packState":"missing","source":"/opt/Cellar/bulletfarm/0.1.0/pack","version":"",
	"installed":"/opt/bulletfarm/current","installedVersion":"0.2.0","activeRuns":[]`

// The city's pack is read and moved through the installed CLI, because a city
// whose pack is gone has no `gc bulletfarm` verbs left (bf-1rk.4.4).
func TestCityPack(t *testing.T) {
	cli := gcexec.NewFake()
	b := events.NewBroker(0)
	srv := httptest.NewServer(Handler(Options{Source: &livestate.Client{Runner: newFake(), Installed: cli}, Store: pinger{}, Broker: b}))
	t.Cleanup(func() { b.Close(); srv.Close() })
	url := srv.URL + "/api/v1/city/pack"

	// --check exits 1 when the city needs the move, and still prints it.
	cli.SetResponse("upgrade-city --check --json", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 1, Stdout: []byte(missingPack + "}")}})
	var pack apigen.CityPack
	if code := getJSON(t, url, &pack); code != 200 || pack.PackState != apigen.CityPackMissing || pack.InstalledVersion != "0.2.0" {
		t.Fatalf("code %d, pack %+v", code, pack)
	}

	// A run in flight: the refusal is the operator's to decide.
	cli.SetResponse("upgrade-city --json", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 1, Stderr: "bulletfarm: upgrade-city: runs in flight: demo-run. Let them finish"}})
	code, problem := send(t, http.MethodPost, url, `{}`)
	if code != http.StatusConflict || !strings.Contains(problem.Message, "runs in flight: demo-run") {
		t.Fatalf("code %d, problem %+v", code, problem)
	}

	// Forced: it moved, and a failed preflight is a result, not an error.
	cli.SetResponse("upgrade-city --force --json", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 1, Stdout: []byte(missingPack +
		`,"changes":["pack.toml names /opt/bulletfarm/current"],"next":["start the city"],"ready":false,"checks":[{"name":"forge","ok":false,"detail":"not logged in","fix":"log in"}]}`)}})
	resp, err := http.Post(url, "application/json", strings.NewReader(`{"force":true}`))
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	var moved apigen.CityUpgrade
	if err := json.NewDecoder(resp.Body).Decode(&moved); err != nil || resp.StatusCode != 200 {
		t.Fatalf("code %d: %v", resp.StatusCode, err)
	}
	if moved.Ready || len(moved.Checks) != 1 || moved.Checks[0].Name != "forge" || moved.Pack.Source == "" || len(moved.Next) != 1 {
		t.Fatalf("result %+v", moved)
	}

	// The CLI itself cannot run.
	cli.SetResponse("upgrade-city --check --json", gcexec.Response{Err: errors.New("bulletfarm: executable not found")})
	if code := getJSON(t, url, &struct{}{}); code != http.StatusBadGateway {
		t.Fatalf("code %d", code)
	}
}
