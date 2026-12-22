// Package usage imports accounting fields from transcripts of Bullet Farm
// sessions identified by gc. Conversation text is never stored.
package usage

import (
	"bufio"
	"cmp"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path"
	"sort"
	"strings"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
	"github.com/npavlov/bulletfarm/control-center/internal/store"
)

type claim struct {
	Status   string `json:"status"`
	ID       string `json:"id"`
	Metadata map[string]json.RawMessage
	Closed   string `json:"closed_at"`
}

func (c claim) value(key string) string {
	var s string
	_ = json.Unmarshal(c.Metadata[key], &s)
	return s
}

// CurrentAssignment identifies the work a live session is holding.
type CurrentAssignment struct{ Bead, Run, Unit string }

// work is the run and unit a claim worked for. A Code Review step names its
// review bead in bf.review_id: that bead is the run the panel, CLI and MCP
// show, while the step's bf.run_id is the convoy gc cooked the review
// workflow from. Its unit is the lane or phase (triage, final, publish).
func (c claim) work(member claim) CurrentAssignment {
	if review := c.value("bf.review_id"); review != "" {
		return CurrentAssignment{c.ID, review, c.value("bf.unit_id")}
	}
	run, unit := c.value("bf.run_id"), c.value("bf.unit_id")
	if (run == "" || run == member.value("bf.run_id")) && (unit == "" || unit == member.value("bf.unit_id")) {
		run = cmp.Or(run, member.value("bf.run_id"))
		unit = cmp.Or(unit, member.value("bf.unit_id"))
	}
	return CurrentAssignment{c.ID, run, unit}
}

// CurrentAssignments follows the same rig-native iteration and drain member
// identities used for historical token attribution. A session with multiple
// concurrent claims has no single current assignment to display.
func CurrentAssignments(ctx context.Context, r gcexec.Runner, rig, sessionID string) (map[string]CurrentAssignment, error) {
	filter := []string{"--has-metadata-key", "gc.session_id"}
	if sessionID != "" {
		filter = []string{"--metadata-field", "gc.session_id=" + sessionID}
	}
	claims, err := readClaimRows(ctx, r, rig, append([]string{"--status", "in_progress"}, filter...)...)
	if err != nil {
		return nil, err
	}
	members, err := drainMembers(ctx, r, rig, claims)
	if err != nil {
		return nil, err
	}
	current := make(map[string]CurrentAssignment)
	for _, c := range claims {
		id := c.value("gc.session_id")
		if id == "" || c.Status != "in_progress" {
			continue
		}
		if _, exists := current[id]; exists {
			current[id] = CurrentAssignment{}
		} else {
			current[id] = c.work(members[c.value("gc.root_bead_id")])
		}
	}
	return current, nil
}

type assignment struct {
	id                       string
	since, until             time.Time
	run, unit, tier, formula string
}

func readClaimRows(ctx context.Context, r gcexec.Runner, rig string, filter ...string) ([]claim, error) {
	var args []string
	if rig != "" {
		args = append(args, "--rig", rig)
	}
	// A checked step is a gc iteration and may live on the ephemeral plane.
	args = append(args, "bd", "list", "--all", "--include-ephemeral", "--limit", "0")
	args = append(args, filter...)
	out, err := r.Run(ctx, append(args, "--json")...)
	if err != nil {
		return nil, err
	}
	var rows []claim
	err = json.Unmarshal(out, &rows)
	return rows, err
}

// Fetch referenced rows from the same rig. Bound argv size when importing a
// long-lived city, and avoid one gc process per claimed attempt.
func referencedClaims(ctx context.Context, r gcexec.Runner, rig string, ids map[string]bool) (map[string]claim, error) {
	keys := make([]string, 0, len(ids))
	for id := range ids {
		keys = append(keys, id)
	}
	sort.Strings(keys)
	found := make(map[string]claim, len(ids))
	for len(keys) > 0 {
		n := min(len(keys), 100)
		rows, err := readClaimRows(ctx, r, rig, "--id", strings.Join(keys[:n], ","))
		if err != nil {
			return found, err
		}
		for _, row := range rows {
			found[row.ID] = row
		}
		keys = keys[n:]
	}
	return found, nil
}

// drainRoot reports whether a claim is a drained step whose run or unit
// lives on the drain member rather than on the claim itself.
func drainRoot(c claim) bool {
	step := c.value("gc.step_id")
	return c.value("gc.root_bead_id") != "" && (step == "implement" || step == "test") &&
		(c.value("bf.run_id") == "" || c.value("bf.unit_id") == "")
}

// gc copies the run target onto each iteration. The unit and run of a
// drained assignment live on the member referenced by the workflow root.
func drainMembers(ctx context.Context, r gcexec.Runner, rig string, claims []claim) (map[string]claim, error) {
	rootIDs := map[string]bool{}
	for _, c := range claims {
		if drainRoot(c) {
			rootIDs[c.value("gc.root_bead_id")] = true
		}
	}
	roots, err := referencedClaims(ctx, r, rig, rootIDs)
	if err != nil {
		return nil, err
	}
	return membersOf(ctx, r, rig, roots)
}

// membersOf reads the drain members the given workflow roots reference.
func membersOf(ctx context.Context, r gcexec.Runner, rig string, roots map[string]claim) (map[string]claim, error) {
	memberIDs := map[string]bool{}
	for _, root := range roots {
		if id := root.value("gc.drain_member_id"); id != "" {
			memberIDs[id] = true
		}
	}
	members, err := referencedClaims(ctx, r, rig, memberIDs)
	resolved := map[string]claim{}
	for id, root := range roots {
		m := members[root.value("gc.drain_member_id")]
		if m.value("bf.run_id") != "" && m.value("bf.unit_id") != "" {
			resolved[id] = m
		}
	}
	return resolved, err
}

// loadClaims reads every claimed iteration of the rig with its run, unit and
// the formula of the workflow it belongs to: the gc.formula_name of its root
// (a drained unit's own workflow, a plan, design review or integration).
func loadClaims(ctx context.Context, r gcexec.Runner, rig string) (map[string][]assignment, error) {
	claims, err := readClaimRows(ctx, r, rig, "--has-metadata-key", "gc.session_id")
	if err != nil {
		return nil, err
	}
	rootIDs := map[string]bool{}
	for _, c := range claims {
		if root := c.value("gc.root_bead_id"); root != "" {
			rootIDs[root] = true
		}
	}
	roots, err := referencedClaims(ctx, r, rig, rootIDs)
	if err != nil {
		return nil, err
	}
	drained := map[string]claim{}
	for _, c := range claims {
		if root, ok := roots[c.value("gc.root_bead_id")]; ok && drainRoot(c) {
			drained[root.ID] = root
		}
	}
	members, err := membersOf(ctx, r, rig, drained)
	bySession := make(map[string][]assignment)
	for _, c := range claims {
		start, parseErr := time.Parse(time.RFC3339Nano, c.value("gc.claimed_at"))
		if parseErr != nil {
			continue
		}
		end := time.Time{}
		if c.Closed != "" {
			end, parseErr = time.Parse(time.RFC3339Nano, c.Closed)
			if parseErr != nil {
				continue
			}
		}
		id := c.value("gc.session_id")
		work := c.work(members[c.value("gc.root_bead_id")])
		formula := roots[c.value("gc.root_bead_id")].value("gc.formula_name")
		bySession[id] = append(bySession[id], assignment{id: c.ID, since: start, until: end, run: work.Run, unit: work.Unit,
			tier: c.value("bf.tier"), formula: formula})
	}
	return bySession, err
}

// Import refreshes both supported harnesses from gc-owned sessions.
func Import(ctx context.Context, r gcexec.Runner, rig string, st *store.Store) error {
	return importProviders(ctx, r, rig, st, map[string]bool{"claude": true, "codex": true})
}

// ImportClaude is retained for budget checks compiled against the original
// Claude-only collector. The service uses Import so both harnesses stay fresh.
func ImportClaude(ctx context.Context, r gcexec.Runner, rig string, st *store.Store) error {
	return importProviders(ctx, r, rig, st, map[string]bool{"claude": true})
}

// importProviders resolves transcripts of gc sessions, open and closed, not
// the user's global list of personal chats: those of the rig's Bullet Farm
// agents and of the city's own agents. Each session is independently
// committed so a missing archived transcript cannot starve newer sessions.
func importProviders(ctx context.Context, r gcexec.Runner, rig string, st *store.Store, providers map[string]bool) error {
	sessions, err := listSessions(ctx, r)
	if sessions == nil && err != nil {
		return err
	}
	var failures []error
	if err != nil {
		failures = append(failures, err)
	}
	var owned []session
	for _, s := range sessions {
		rigAgent := strings.HasPrefix(path.Base(s.Template), "bulletfarm.") && (rig == "" || s.Rig == rig)
		if providers[s.Provider] && (rigAgent || s.cityAgent()) {
			owned = append(owned, s)
		}
	}
	// Claims are rig-scoped; a city can contain several independent stores.
	claimsByRig := map[string]rigClaims{}
	rigClaimsOf := func(rig string) rigClaims {
		claims, known := claimsByRig[rig]
		if !known {
			bySession, err := loadClaims(ctx, r, rig)
			if err != nil {
				failures = append(failures, fmt.Errorf("claims for rig %s: %w", rig, err))
			}
			claims = rigClaims{bySession, err == nil}
			claimsByRig[rig] = claims
		}
		return claims
	}
	// Attempts recorded before formulas were, or before a review's steps were
	// attributed to its review bead: their claims give the formula and run
	// even though the transcript need not be read again.
	awaiting, err := st.SessionsAwaitingClaims(ctx)
	if err != nil {
		failures = append(failures, err)
	}
	for _, s := range owned {
		if err := ctx.Err(); err != nil {
			return err
		}
		if s.Closed {
			done, err := finalImportCurrent(ctx, st, s.ID)
			if err != nil {
				failures = append(failures, fmt.Errorf("session %s: %w", s.ID, err))
				continue
			}
			if done {
				if awaiting[s.ID] {
					if err := backfillClaims(ctx, st, s, rigClaimsOf(s.Rig)); err != nil {
						failures = append(failures, fmt.Errorf("session %s: %w", s.ID, err))
					}
				}
				continue
			}
		}
		claims := rigClaimsOf(s.Rig)
		if err := importSession(ctx, r, s, claims.bySession[s.ID], claims.complete, st); err != nil {
			failures = append(failures, fmt.Errorf("session %s: %w", s.ID, err))
		}
	}
	// An ended session that claimed one step in its life spent its responses
	// outside that claim (startup, the closing turn) on that step's run: they
	// become the run and role's session overhead. Decided over every ended
	// session at once, so usage recorded as unattributed earlier moves too.
	if _, err := st.AttributeSessionOverhead(ctx); err != nil {
		failures = append(failures, fmt.Errorf("session overhead: %w", err))
	}
	return errors.Join(failures...)
}

// rigClaims are one rig's claims by session, and whether all could be read.
type rigClaims struct {
	bySession map[string][]assignment
	complete  bool
}

// backfillClaims gives a finished session's attempts the formula of their
// workflow and the run they worked for from the claims gc still holds;
// recording an attempt moves its recorded usage to that run. Once the rig's
// claims were read completely, attempts whose claim is gone keep what they
// have and are not looked up again.
func backfillClaims(ctx context.Context, st *store.Store, s session, claims rigClaims) error {
	if err := st.RecordAttempts(ctx, sessionAttempts(s, claims.bySession[s.ID])); err != nil {
		return err
	}
	if !claims.complete {
		return nil
	}
	return st.ClaimsResolved(ctx, s.ID)
}

// finalImportCurrent reports whether a closed session's transcript was
// already imported after it closed and has not changed since. A transcript
// removed after its final import keeps the usage already recorded.
func finalImportCurrent(ctx context.Context, st *store.Store, sessionID string) (bool, error) {
	prev, ok, err := st.TranscriptImported(ctx, sessionID)
	if err != nil || !ok || !prev.Final {
		return false, err
	}
	info, err := os.Stat(prev.Path)
	if errors.Is(err, os.ErrNotExist) {
		return true, nil
	}
	return err == nil && info.Size() == prev.Size && info.ModTime().Equal(prev.ModifiedAt), nil
}

// sessionAttempts are the claimed iterations of one session as stored.
func sessionAttempts(s session, claims []assignment) []store.UsageAttempt {
	role := s.role()
	attempts := make([]store.UsageAttempt, 0, len(claims))
	for _, a := range claims {
		if a.id == "" {
			continue
		}
		attempts = append(attempts, store.UsageAttempt{ID: a.id, SessionID: s.ID, RunID: a.run, UnitID: a.unit,
			Role: role, Tier: a.tier, Formula: a.formula, ClaimedAt: a.since, ClosedAt: a.until})
	}
	return attempts
}

func importSession(ctx context.Context, r gcexec.Runner, s session, claims []assignment, claimsComplete bool, st *store.Store) error {
	attempts := sessionAttempts(s, claims)
	if err := st.RecordAttempts(ctx, attempts); err != nil {
		return err
	}
	if claimsComplete {
		if err := st.ClaimsResolved(ctx, s.ID); err != nil {
			return err
		}
	}
	transcript, err := locateTranscript(ctx, r, s)
	if err != nil && s.Closed && claimsComplete && len(attempts) == 0 {
		// An ended session that claimed no work and left no transcript, such
		// as one that failed to start, has nothing to import now or later.
		return st.RecordTranscriptImport(ctx, store.TranscriptImport{SessionID: s.ID, Final: true})
	}
	if errors.Is(err, errNoTranscript) && !s.Closed {
		return nil // It has not written one yet.
	}
	if err != nil && s.cityAgent() {
		// A city agent may run a plain command instead of a harness, which
		// its session does not say. It has no transcript to miss.
		return nil
	}
	if err != nil {
		return err
	}
	f, err := os.Open(transcript)
	if err != nil {
		return err
	}
	defer f.Close()
	info, err := f.Stat()
	if err != nil {
		return err
	}
	if !info.Mode().IsRegular() {
		return errors.New("expected a regular transcript file")
	}
	reader := io.LimitReader(f, info.Size())
	var records []store.UsageRecord
	if s.Provider == "codex" {
		records, err = readCodex(ctx, reader, s, claims)
	} else {
		records, err = readClaude(ctx, reader, s, claims)
	}
	if err != nil {
		return err
	}
	if err = st.RecordUsage(ctx, records); err != nil {
		return err
	}
	// The size read is recorded, so a line appended meanwhile changes the
	// file state and the transcript is read again next time.
	return st.RecordTranscriptImport(ctx, store.TranscriptImport{SessionID: s.ID, Path: transcript,
		Size: info.Size(), ModifiedAt: info.ModTime(), Final: s.Closed && claimsComplete})
}

func readClaude(ctx context.Context, src io.Reader, s session, claims []assignment) ([]store.UsageRecord, error) {
	reader := bufio.NewReader(src)
	var records []store.UsageRecord
	role := s.role()
	// Claude Code records the effort it sent on each assistant record; the
	// request record before a response carries it as output_config.effort.
	requested := ""
	for line := 1; ; line++ {
		if err := ctx.Err(); err != nil {
			return nil, err
		}
		b, err := reader.ReadBytes('\n')
		atEnd := err == io.EOF
		if err != nil && !atEnd {
			return nil, err
		}
		if len(b) == 0 && atEnd {
			break
		}
		var event struct {
			Type, Timestamp string
			Effort          string
			Params          struct {
				OutputConfig struct{ Effort string } `json:"output_config"`
			}
			Message struct {
				ID, Model string
				Usage     *struct {
					Input  int64 `json:"input_tokens"`
					Output int64 `json:"output_tokens"`
					Read   int64 `json:"cache_read_input_tokens"`
					Write  int64 `json:"cache_creation_input_tokens"`
					Kept   *struct {
						Hour int64 `json:"ephemeral_1h_input_tokens"`
					} `json:"cache_creation"`
				}
			}
		}
		if err = json.Unmarshal(b, &event); err != nil {
			// An active writer may be midway through its final record.
			if atEnd && !json.Valid(b) {
				break
			}
			return nil, fmt.Errorf("invalid transcript JSON on line %d", line)
		}
		if event.Type == "api-request" {
			requested = effortLevel(event.Params.OutputConfig.Effort)
		}
		if u := event.Message.Usage; event.Type == "assistant" && u != nil && event.Message.Model != "<synthetic>" {
			at, err := time.Parse(time.RFC3339Nano, event.Timestamp)
			if err != nil {
				return nil, fmt.Errorf("invalid timestamp on line %d", line)
			}
			record := store.UsageRecord{SessionID: s.ID, SourceRef: event.Message.ID, Role: role, Harness: "claude", Provider: s.Provider, Model: event.Message.Model,
				Effort: cmp.Or(effortLevel(event.Effort), requested), Input: u.Input, Output: u.Output, CacheRead: u.Read, CacheWrite: u.Write, OccurredAt: at}
			if u.Kept != nil && u.Kept.Hour >= 0 && u.Kept.Hour <= u.Write {
				record.CacheWrite1h = &u.Kept.Hour
			}
			attribute(&record, claims)
			records = append(records, record)
		}
		if atEnd {
			break
		}
	}
	return records, nil
}

// attribute assigns only a uniquely matching claim. Overlapping claims stay
// unattributed instead of guessing and potentially double counting a retry.
// A response outside every claim stays unattributed here; once the session
// has ended, Store.AttributeSessionOverhead decides it.
// effortLevel is a recorded reasoning effort as Guzzoline keeps it: a level
// name such as low, medium, high, xhigh or max. Anything else is not
// recorded.
func effortLevel(raw string) string {
	level := strings.ToLower(strings.TrimSpace(raw))
	if !store.EffortLevel(level) {
		return ""
	}
	return level
}

func attribute(record *store.UsageRecord, claims []assignment) {
	var active *assignment
	for i := range claims {
		a := &claims[i]
		if record.OccurredAt.Before(a.since) || (!a.until.IsZero() && record.OccurredAt.After(a.until)) {
			continue
		}
		if active != nil {
			return
		}
		active = a
	}
	if active == nil {
		return
	}
	record.AttemptID = active.id
	record.RunID, record.UnitID, record.Tier = active.run, active.unit, active.tier
	// Legacy unit recipes predate explicit tier metadata. These fixed role
	// defaults apply only to an identified unit.
	if active.run != "" && active.unit != "" && record.Tier == "" {
		switch record.Role {
		case "architect":
			record.Tier = "strong"
		case "implementer", "backend", "frontend", "fullstack", "security", "integrator":
			record.Tier = "cheap"
		case "solo", "tester":
			record.Tier = "standard"
		}
	}
}
