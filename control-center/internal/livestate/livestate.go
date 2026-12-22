// Package livestate reads live state — runs, units and orders — from Gas
// City by running `gc` with JSON output. Nothing here is stored: gc and
// beads are the authority, and every call asks them again. The one
// exception is whether the city and rig are running (CityHalt), which is
// reused for a few seconds.
//
// The shapes decoded below come from the JSON Schemas gc 1.5.1 publishes
// with `--json-schema=result` (fixtures in testdata/). Where gc's behaviour could not be
// confirmed against a live city, the assumption is written next to the code
// that relies on it.
package livestate

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"sort"
	"strings"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

// ErrNotFound is returned when the requested item does not exist.
var ErrNotFound = errors.New("not found")

// MinGCVersion is the oldest gc whose JSON output this package was written
// against.
const MinGCVersion = "1.5.1"

// Source exposes the live state used by the HTTP API.
type Source interface {
	GCVersion(ctx context.Context) (string, error)
	ListRuns(ctx context.Context) ([]apigen.Run, error)
	ListFeatures(ctx context.Context, includeCompleted ...bool) ([]apigen.Run, error)
	ListFinishedRuns(ctx context.Context) ([]apigen.Run, error)
	GetRun(ctx context.Context, id string) (apigen.RunDetail, error)
	GetRunProgress(ctx context.Context, id string) (apigen.RunDetail, error)
	GetRunChanges(ctx context.Context, id, path, lines string) (apigen.RunChanges, error)
	ListOrders(ctx context.Context) ([]apigen.Order, error)
	ListReviewOrders(ctx context.Context, pausedOnly bool) ([]apigen.ReviewOrder, error)
	ChangeReviewOrder(ctx context.Context, action, name string, settings *apigen.ReviewOrderSettings) error
	ListQaOrders(ctx context.Context) ([]apigen.QaOrder, error)
	ChangeQaOrder(ctx context.Context, action, name string, settings *apigen.QaOrderSettings) error
	ListRigs(ctx context.Context) (RigListing, error)
	AddRig(ctx context.Context, setup apigen.RigSetup) (string, error)
	RemoveRig(ctx context.Context, name string) error
}

// Client implements Source on top of a gcexec.Runner.
type Client struct {
	Runner gcexec.Runner
	// CityDir locates generated review artifacts when the host has them.
	CityDir string
	// Rig, when set, is passed as --rig to commands that read a rig's bead
	// store (convoys and their beads). Empty lets gc discover it.
	Rig string
	// Settings, when set, supplies the model and effort each agent session's
	// responses were recorded with; without it sessions show the values of
	// their launch command only.
	Settings SessionSettingsReader
	// Attempts, when set, supplies the finished steps of a run that gc no
	// longer keeps; without it RunAgents lists only gc's own records.
	Attempts RunAttemptReader

	// Installed runs the installed pack's own CLI (InstalledCLI): the verbs
	// that must work when the pack the city names does not.
	Installed gcexec.Runner

	// halt keeps the last gc status answer for a few seconds (see CityHalt).
	halt cityHaltCache
}

var _ Source = (*Client)(nil)

// UpstreamError says gc could not be run or answered with something this
// package cannot read.
type UpstreamError struct {
	Op   string
	Code string
	// Detail is gc's failure message and standard error, for diagnosis.
	Detail string
	Err    error
}

func (e *UpstreamError) Error() string {
	if e.Code != "" {
		return fmt.Sprintf("%s: %s: %v", e.Op, e.Code, e.Err)
	}
	return fmt.Sprintf("%s: %v", e.Op, e.Err)
}

func (e *UpstreamError) Unwrap() error { return e.Err }

// envelope is the frame every gc --json result and failure shares.
type envelope struct {
	OK    *bool `json:"ok"`
	Error *struct {
		Code     string `json:"code"`
		Message  string `json:"message"`
		ExitCode int    `json:"exit_code"`
	} `json:"error"`
}

// GCVersion returns gc's version string, from `gc version --json`
// ({"version":"1.5.1","ok":true,...}; verified against gc 1.5.1).
func (c *Client) GCVersion(ctx context.Context) (string, error) {
	var out struct {
		Version string `json:"version"`
	}
	if err := c.runJSON(ctx, "gc version", &out, "version", "--json"); err != nil {
		return "", err
	}
	if out.Version == "" {
		return "", &UpstreamError{Op: "gc version", Err: errors.New("no version in output")}
	}
	return out.Version, nil
}

// convoyJSON is one convoy in `gc convoy list --json` and the `convoy`
// object of `gc convoy status --json`.
type convoyJSON struct {
	ID       string `json:"id"`
	Title    string `json:"title"`
	Status   string `json:"status"`
	Owned    bool   `json:"owned"`
	Progress *struct {
		Closed int `json:"closed"`
		Total  int `json:"total"`
	} `json:"progress"`
	Fields struct {
		Owner  string `json:"owner"`
		Target string `json:"target"`
	} `json:"fields"`
	ChildIDs []string `json:"child_ids"`
}

func (c convoyJSON) toRun() apigen.Run {
	r := apigen.Run{
		Id:     c.ID,
		Title:  c.Title,
		Status: c.Status,
		Owned:  c.Owned,
		Owner:  c.Fields.Owner,
		Target: c.Fields.Target,
	}
	if c.Progress != nil {
		r.Progress = apigen.Progress{Closed: c.Progress.Closed, Total: c.Progress.Total}
	}
	if len(c.ChildIDs) > 0 {
		r.UnitIds = append([]string(nil), c.ChildIDs...)
	}
	return r
}

func (c *Client) rigArgs(args ...string) []string {
	if c.Rig != "" {
		args = append(args, "--rig", c.Rig)
	}
	return args
}

// ListRuns returns the open convoys, sorted by id.
//
// Assumption (gc 1.5.1): `gc convoy list --help` says "emit JSONL result"
// while its result schema is one object {"convoys": [...]}. Both are
// accepted: every JSON value on stdout is read, and a value with a
// "convoys" array contributes its items while any other object is taken to
// be one convoy.
//
// With a rig selected, runs are read from its bead store instead (see
// rigRuns): `gc convoy list` computes progress with per-convoy queries and
// takes seconds per dozen runs.
func (c *Client) ListRuns(ctx context.Context) ([]apigen.Run, error) {
	if c.Rig != "" {
		runs, shown, err := c.rigRuns(ctx)
		if err != nil {
			return nil, err
		}
		runs = finishRuns(runs)
		// At most three more queries, whatever the number of runs: the records
		// the run detail derives stages from and the steps sessions hold, for
		// every listed run at once.
		listed := make(map[string]bool, len(runs))
		for _, run := range runs {
			listed[run.Id] = run.Kind != "legacy"
		}
		var rows []featureConvoy
		for _, row := range shown {
			if listed[row.ID] {
				rows = append(rows, row)
			}
		}
		related, held, err := c.listRecords(ctx, runs, rows)
		if err != nil {
			return nil, err
		}
		addListStages(runs, shown, related)
		addListActivity(runs, related, held)
		c.applyGateOutages(runs)
		c.applyListHalt(ctx, runs)
		return runs, nil
	}
	const op = "gc convoy list"
	out, err := c.run(ctx, op, c.rigArgs("convoy", "list", "--json")...)
	if err != nil {
		return nil, err
	}
	runs := []apigen.Run{}
	err = eachValue(out, func(raw json.RawMessage) error {
		var probe struct {
			envelope
			Convoys *[]convoyJSON `json:"convoys"`
		}
		if err := json.Unmarshal(raw, &probe); err != nil {
			return err
		}
		if err := probe.failure(op); err != nil {
			return err
		}
		if probe.Convoys != nil {
			for _, cv := range *probe.Convoys {
				runs = append(runs, cv.toRun())
			}
			return nil
		}
		var cv convoyJSON
		if err := json.Unmarshal(raw, &cv); err != nil {
			return err
		}
		if cv.ID == "" {
			return nil // a summary line, not a convoy
		}
		runs = append(runs, cv.toRun())
		return nil
	})
	if err != nil {
		return nil, asUpstream(op, err)
	}
	return finishRuns(runs), nil
}

func finishRuns(runs []apigen.Run) []apigen.Run {
	for i := range runs {
		if runs[i].Kind == "" {
			runs[i].Kind = "legacy"
		}
	}
	sort.Slice(runs, func(i, j int) bool { return runs[i].Id < runs[j].Id })
	return runs
}

// GetRun returns one convoy and its children as units, from
// `gc convoy status <id> --json`.
//
// Assumption: gc 1.5.1's failure envelope for an unknown convoy uses the
// generic code "command_failed", so "not found" is recognised from a
// "not_found" code or from the words "not found" in the message or on
// stderr. Anything else is reported as an upstream error, never as 404.
//
// Assumption: the convoy's children are its units (the step beads of the
// run). A formula run whose step beads are not tracked by the convoy would
// need a bead query on gc.root_bead_id instead.
func (c *Client) GetRun(ctx context.Context, id string) (apigen.RunDetail, error) {
	return c.withCityHalt(ctx)(c.getRun(ctx, id, runWithDesign))
}

// GetRunProgress supplies the progress view without opening the design document.
func (c *Client) GetRunProgress(ctx context.Context, id string) (apigen.RunDetail, error) {
	return c.withCityHalt(ctx)(c.getRun(ctx, id, runProgress))
}

// withCityHalt reports a stopped city or suspended rig on a run detail that
// waits for Gas City or an agent, as the runs list does.
func (c *Client) withCityHalt(ctx context.Context) func(apigen.RunDetail, error) (apigen.RunDetail, error) {
	return func(detail apigen.RunDetail, err error) (apigen.RunDetail, error) {
		if err != nil {
			return detail, err
		}
		runs := []apigen.Run{detail.Run}
		runs[0].NextAction = detail.NextAction
		c.applyGateOutages(runs)
		c.applyListHalt(ctx, runs)
		detail.NextAction = runs[0].NextAction
		detail.Run.NextAction = detail.NextAction
		return detail, nil
	}
}

// GetRunUnits returns the unit records used by the event stream.
func (c *Client) GetRunUnits(ctx context.Context, id string) ([]apigen.Unit, error) {
	detail, err := c.getRun(ctx, id, runUnitsOnly)
	return detail.Units, err
}

type runProjection int

const (
	runWithDesign runProjection = iota
	runProgress
	runUnitsOnly
)

func (c *Client) getRun(ctx context.Context, id string, projection runProjection) (apigen.RunDetail, error) {
	const op = "gc convoy status"
	if id == "" || strings.HasPrefix(id, "-") {
		return apigen.RunDetail{}, ErrNotFound
	}
	if c.Rig != "" {
		return c.getRigRun(ctx, id, projection)
	}
	out, err := c.run(ctx, op, c.rigArgs("convoy", "status", id, "--json")...)
	if err != nil {
		// A review dispatched by `bulletfarm review` is a task bead, not a
		// convoy: gc 1.5.1 answers "bead <id> is not a convoy" for it.
		if notConvoy(err) || (errors.Is(notFoundOr(err), ErrNotFound) && projection != runUnitsOnly) {
			return c.getReviewRun(ctx, id, projection)
		}
		return apigen.RunDetail{}, notFoundOr(err)
	}
	var res struct {
		envelope
		Convoy   convoyJSON `json:"convoy"`
		Progress struct {
			Closed int `json:"closed"`
			Total  int `json:"total"`
		} `json:"progress"`
		Children []struct {
			ID       string `json:"id"`
			Title    string `json:"title"`
			Status   string `json:"status"`
			Type     string `json:"type"`
			Assignee string `json:"assignee"`
		} `json:"children"`
	}
	if err := json.Unmarshal(bytes.TrimSpace(out), &res); err != nil {
		return apigen.RunDetail{}, asUpstream(op, err)
	}
	if err := res.failure(op); err != nil {
		return apigen.RunDetail{}, notFoundOr(err)
	}
	if res.Convoy.ID == "" {
		return apigen.RunDetail{}, ErrNotFound
	}
	run := res.Convoy.toRun()
	run.Progress = apigen.Progress{Closed: res.Progress.Closed, Total: res.Progress.Total}
	units := make([]apigen.Unit, 0, len(res.Children))
	ids := make([]string, 0, len(res.Children))
	for _, ch := range res.Children {
		units = append(units, apigen.Unit{
			Id:       ch.ID,
			RunId:    run.Id,
			Title:    ch.Title,
			Status:   ch.Status,
			Type:     ch.Type,
			Assignee: ch.Assignee,
		})
		ids = append(ids, ch.ID)
	}
	if len(ids) > 0 {
		run.UnitIds = ids
	}
	detail := apigen.RunDetail{Run: run, Units: units}
	if err := c.enrichRun(ctx, &detail, projection); err != nil {
		return apigen.RunDetail{}, err
	}
	return detail, nil
}

// ListOrders returns the city's orders, sorted by scoped name, from
// `gc order list --json` (shape verified against gc 1.5.1 on a live city).
func (c *Client) ListOrders(ctx context.Context) ([]apigen.Order, error) {
	const op = "gc order list"
	var res struct {
		envelope
		Orders []struct {
			Name        string `json:"name"`
			ScopedName  string `json:"scoped_name"`
			Rig         string `json:"rig"`
			Description string `json:"description"`
			Type        string `json:"type"`
			Formula     string `json:"formula"`
			Trigger     string `json:"trigger"`
			Interval    string `json:"interval"`
			Schedule    string `json:"schedule"`
			On          string `json:"on"`
			Target      string `json:"target"`
			Enabled     bool   `json:"enabled"`
		} `json:"orders"`
	}
	if err := c.runJSON(ctx, op, &res, "order", "list", "--json"); err != nil {
		return nil, err
	}
	orders := make([]apigen.Order, 0, len(res.Orders))
	for _, o := range res.Orders {
		scoped := o.ScopedName
		if scoped == "" {
			scoped = o.Name
		}
		orders = append(orders, apigen.Order{
			Name:        o.Name,
			ScopedName:  scoped,
			Rig:         o.Rig,
			Description: o.Description,
			Type:        apigen.OrderType(o.Type),
			Formula:     o.Formula,
			Trigger:     o.Trigger,
			Interval:    o.Interval,
			Schedule:    o.Schedule,
			On:          o.On,
			Target:      o.Target,
			Enabled:     o.Enabled,
		})
	}
	sort.Slice(orders, func(i, j int) bool { return orders[i].ScopedName < orders[j].ScopedName })
	return orders, nil
}

// run executes gc and turns a non-zero exit into an UpstreamError,
// reading gc's failure envelope from stdout when there is one.
func (c *Client) run(ctx context.Context, op string, args ...string) ([]byte, error) {
	out, err := c.Runner.Run(ctx, args...)
	if err == nil {
		return out, nil
	}
	if ctx.Err() != nil {
		return nil, ctx.Err()
	}
	var exitErr *gcexec.ExitError
	if errors.As(err, &exitErr) {
		stderr := gcexec.CleanStderr(exitErr.Stderr)
		up := &UpstreamError{Op: op, Detail: stderr, Err: err}
		var env envelope
		if json.Unmarshal(bytes.TrimSpace(exitErr.Stdout), &env) == nil && env.Error != nil {
			up.Code = env.Error.Code
			// gc's envelope for a pack verb only points at standard error.
			if !strings.Contains(env.Error.Message, "see stderr") {
				up.Detail = strings.TrimSpace(env.Error.Message + "\n" + stderr)
			}
		}
		return nil, up
	}
	return nil, &UpstreamError{Op: op, Err: err}
}

func (c *Client) runJSON(ctx context.Context, op string, dst any, args ...string) error {
	out, err := c.run(ctx, op, args...)
	if err != nil {
		return err
	}
	out = bytes.TrimSpace(out)
	var env envelope
	if err := json.Unmarshal(out, &env); err != nil {
		return asUpstream(op, err)
	}
	if err := env.failure(op); err != nil {
		return err
	}
	if err := json.Unmarshal(out, dst); err != nil {
		return asUpstream(op, err)
	}
	return nil
}

// failure reports an {"ok": false} envelope that arrived with exit status 0.
func (e envelope) failure(op string) error {
	if e.OK != nil && !*e.OK {
		code, msg := "", "gc reported failure"
		if e.Error != nil {
			code, msg = e.Error.Code, e.Error.Message
		}
		return &UpstreamError{Op: op, Code: code, Detail: msg, Err: errors.New(msg)}
	}
	return nil
}

// notFoundOr turns an upstream failure that reads as "no such item" into
// ErrNotFound and returns any other error unchanged.
func notFoundOr(err error) error {
	var up *UpstreamError
	if errors.As(err, &up) && isNotFound(up.Code, up.Detail) {
		return ErrNotFound
	}
	return err
}

// missingRun reports a pack verb that failed because no bead has the run's id:
// gc bd show answers "Issue ID not found", and the verb repeats it. The text of
// a verb that misses something else does not count.
func missingRun(err error, id string) bool {
	var exit *gcexec.ExitError
	return errors.As(err, &exit) && strings.Contains(exit.Stderr, "Issue "+id+" not found")
}

// runExists returns ErrNotFound when the rig has no bead with this id. A read
// whose answer for an unknown run would look like an ordinary empty one asks.
func (c *Client) runExists(ctx context.Context, id string) error {
	if c.Rig == "" {
		return nil // runs of several rigs: no one store can say
	}
	_, err := c.showBeads(ctx, []string{id})
	return notFoundOr(err)
}

// notConvoy reports gc refusing a convoy read because the bead exists but is
// of another type.
func notConvoy(err error) bool {
	var up *UpstreamError
	if !errors.As(err, &up) {
		return false
	}
	text := up.Detail
	if up.Err != nil {
		text += " " + up.Err.Error()
	}
	return strings.Contains(strings.ToLower(text), "is not a convoy")
}

func isNotFound(code, text string) bool {
	return code == "not_found" || strings.Contains(strings.ToLower(text), "not found")
}

func asUpstream(op string, err error) error {
	var up *UpstreamError
	if errors.As(err, &up) {
		return err
	}
	return &UpstreamError{Op: op, Code: "bad_output", Err: err}
}

// eachValue calls fn for every top-level JSON value in data, so a single
// document and JSON Lines are read the same way.
func eachValue(data []byte, fn func(json.RawMessage) error) error {
	dec := json.NewDecoder(bytes.NewReader(data))
	for {
		var raw json.RawMessage
		err := dec.Decode(&raw)
		if errors.Is(err, io.EOF) {
			return nil
		}
		if err != nil {
			return err
		}
		if err := fn(raw); err != nil {
			return err
		}
	}
}
