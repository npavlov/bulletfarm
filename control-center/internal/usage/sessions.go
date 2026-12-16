package usage

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path"
	"path/filepath"
	"strings"

	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

// session is one gc session. Key is the provider's own session id (Claude
// names its transcript <key>.jsonl) and WorkDir the directory it started in;
// both come from the session bead.
type session struct {
	ID       string `json:"id"`
	Template string `json:"template"`
	Provider string `json:"provider"`
	Rig      string `json:"rig"`
	WorkDir  string `json:"work_dir"`
	Key      string `json:"-"`
	Closed   bool   `json:"-"`
}

// cityAgent reports whether the session runs an agent a pack defines for the
// city, such as "bd.dog", which gc's bd pack starts for its own maintenance.
// Its template names the pack and no rig. A session opened on a plain
// provider ("claude") is a person's own and is not read. Neither is gc's
// control dispatcher, a gc process and not a harness.
func (s session) cityAgent() bool {
	_, agent, packed := strings.Cut(s.Template, ".")
	return packed && s.Rig == "" && !strings.Contains(s.Template, "/") && agent != "control-dispatcher"
}

// role is the name Guzzoline groups the session's usage under: a Bullet Farm
// role, or a city agent's whole template ("bd.dog"). Only city agents' roles
// have a dot (store.CityAgentsTrack).
func (s session) role() string {
	return strings.TrimPrefix(path.Base(s.Template), "bulletfarm.")
}

// listSessions combines gc's session list with the session beads. gc lists
// only open sessions, but a pooled agent's session closes when its work is
// done, often before the next import; the closed session bead still records
// its provider, session key and work directory. Either source alone is
// enough to continue, so one failing is reported without stopping the import.
func listSessions(ctx context.Context, r gcexec.Runner) ([]session, error) {
	var failures []error
	listed, listErr := listedSessions(ctx, r)
	if listErr != nil {
		failures = append(failures, fmt.Errorf("session list: %w", listErr))
	}
	beads, beadErr := sessionBeads(ctx, r)
	if beadErr != nil {
		failures = append(failures, fmt.Errorf("session beads: %w", beadErr))
	}
	if listErr != nil && beadErr != nil {
		return nil, errors.Join(failures...)
	}
	byID := make(map[string]int, len(listed)+len(beads))
	sessions := make([]session, 0, len(listed)+len(beads))
	for _, s := range listed {
		if _, seen := byID[s.ID]; s.ID == "" || seen {
			continue
		}
		byID[s.ID] = len(sessions)
		sessions = append(sessions, s)
	}
	for _, b := range beads {
		i, known := byID[b.ID]
		if !known {
			byID[b.ID] = len(sessions)
			sessions = append(sessions, b)
			continue
		}
		s := &sessions[i]
		s.Template = firstNonEmpty(s.Template, b.Template)
		s.Provider = firstNonEmpty(s.Provider, b.Provider)
		s.Rig = firstNonEmpty(s.Rig, b.Rig)
		s.WorkDir = firstNonEmpty(s.WorkDir, b.WorkDir)
		s.Key, s.Closed = b.Key, b.Closed
	}
	return sessions, errors.Join(failures...)
}

func firstNonEmpty(values ...string) string {
	for _, v := range values {
		if v != "" {
			return v
		}
	}
	return ""
}

// listedSessions reads `gc session list --json`. gc 1.5.1 answers
// {"_cache_age_s":0,"sessions":[...]} with no "ok" field, so only an explicit
// {"ok":false} or an answer without a sessions list is a failure. A listed
// session names neither provider nor rig: the rig comes from its qualified
// template, the provider from its session bead.
func listedSessions(ctx context.Context, r gcexec.Runner) ([]session, error) {
	out, err := r.Run(ctx, "session", "list", "--state", "all", "--json")
	if err != nil {
		return nil, err
	}
	var list struct {
		OK    *bool `json:"ok"`
		Error *struct {
			Code    string `json:"code"`
			Message string `json:"message"`
		} `json:"error"`
		Sessions *[]struct {
			session
			State string `json:"state"`
		} `json:"sessions"`
	}
	if err = json.Unmarshal(out, &list); err != nil {
		return nil, err
	}
	if list.OK != nil && !*list.OK {
		if list.Error != nil && list.Error.Message != "" {
			return nil, fmt.Errorf("gc reported failure: %s", list.Error.Message)
		}
		return nil, errors.New("gc reported failure")
	}
	if list.Sessions == nil {
		return nil, errors.New("no sessions in gc's answer")
	}
	sessions := make([]session, 0, len(*list.Sessions))
	for _, l := range *list.Sessions {
		s := l.session
		s.Closed = l.State == "closed"
		if rig, _, qualified := strings.Cut(s.Template, "/"); qualified && s.Rig == "" {
			s.Rig = rig
		}
		sessions = append(sessions, s)
	}
	return sessions, nil
}

// Session beads live in the city store, so no --rig is given. A rig-scoped
// agent's template is qualified by its rig: "<rig>/<pack>.<role>".
func sessionBeads(ctx context.Context, r gcexec.Runner) ([]session, error) {
	out, err := r.Run(ctx, "bd", "list", "--all", "--include-ephemeral", "--limit", "0", "--type", "session", "--json")
	if err != nil {
		return nil, err
	}
	var rows []claim
	if err = json.Unmarshal(out, &rows); err != nil {
		return nil, err
	}
	sessions := make([]session, 0, len(rows))
	for _, b := range rows {
		s := session{ID: b.ID, Template: b.value("template"), Provider: b.value("provider"),
			WorkDir: b.value("work_dir"), Key: b.value("session_key"), Closed: b.Status == "closed"}
		if rig, _, qualified := strings.Cut(s.Template, "/"); qualified {
			s.Rig = rig
		}
		if s.ID != "" {
			sessions = append(sessions, s)
		}
	}
	return sessions, nil
}

// errNoTranscript means a session's own transcript was not found.
var errNoTranscript = errors.New("gc did not identify the transcript")

// locateTranscript finds a session's transcript. A Claude session with a
// known session key is looked up exactly as <key>.jsonl in Claude's project
// directories; otherwise, or when that misses, gc resolves it.
func locateTranscript(ctx context.Context, r gcexec.Runner, s session) (string, error) {
	if s.Provider == "claude" {
		if path := findClaudeTranscript(s.WorkDir, s.Key); path != "" {
			return path, nil
		}
	}
	out, err := r.Run(ctx, "session", "logs", s.ID, "--tail", "1", "--json")
	if err != nil {
		return "", err
	}
	var log struct {
		OK   bool   `json:"ok"`
		Path string `json:"transcript_path"`
	}
	if err = json.Unmarshal(out, &log); err != nil {
		return "", err
	}
	if !log.OK || !filepath.IsAbs(log.Path) {
		return "", errNoTranscript
	}
	// Agents share the rig's directory, and for a session whose own file is not
	// there gc answers with the newest one in it: another agent's.
	if key := strings.TrimSpace(s.Key); s.Provider == "claude" && key != "" && filepath.Base(log.Path) != key+".jsonl" {
		return "", errNoTranscript
	}
	return log.Path, nil
}

// claudeProjectRoots are the directories Claude Code keeps transcripts in,
// one subdirectory per working directory. gc searches ~/.claude/projects.
func claudeProjectRoots() []string {
	var roots []string
	if dir := strings.TrimSpace(os.Getenv("CLAUDE_CONFIG_DIR")); dir != "" {
		roots = append(roots, filepath.Join(dir, "projects"))
	}
	if home, err := os.UserHomeDir(); err == nil {
		if root := filepath.Join(home, ".claude", "projects"); len(roots) == 0 || roots[0] != root {
			roots = append(roots, root)
		}
	}
	return roots
}

// claudeProjectDir is Claude Code's name for a working directory's project
// directory: every character other than an ASCII letter or digit becomes
// "-". gc 1.5.1 replaces only "/" and ".", so it cannot find the transcripts
// of a rig whose path contains a space or other punctuation.
func claudeProjectDir(workDir string) string {
	return strings.Map(func(c rune) rune {
		if c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= '0' && c <= '9' {
			return c
		}
		return '-'
	}, workDir)
}

// findClaudeTranscript returns <root>/<project>/<key>.jsonl. The key is the
// UUID gc gave Claude for the session, so the file name alone identifies the
// session: when the work directory's project name does not match (a symlink
// resolved by Claude, or a long path Claude shortened), a unique file of that
// name in another project directory is accepted.
func findClaudeTranscript(workDir, key string) string {
	key = strings.TrimSpace(key)
	if key == "" || key != filepath.Base(key) || strings.Contains(key, "..") || strings.ContainsAny(key, `/\`) {
		return ""
	}
	name := key + ".jsonl"
	var dirs []string
	if workDir = strings.TrimSpace(workDir); workDir != "" {
		candidates := []string{workDir}
		if resolved, err := filepath.EvalSymlinks(workDir); err == nil {
			candidates = append(candidates, resolved)
		}
		for _, c := range candidates {
			c = filepath.Clean(c)
			dirs = append(dirs, claudeProjectDir(c), strings.NewReplacer("/", "-", ".", "-").Replace(c))
		}
	}
	for _, root := range claudeProjectRoots() {
		for _, dir := range dirs {
			if p := filepath.Join(root, dir, name); isRegular(p) {
				return p
			}
		}
	}
	var found []string
	for _, root := range claudeProjectRoots() {
		entries, err := os.ReadDir(root)
		if err != nil {
			continue
		}
		for _, e := range entries {
			if p := filepath.Join(root, e.Name(), name); e.IsDir() && isRegular(p) {
				found = append(found, p)
			}
		}
	}
	if len(found) == 1 {
		return found[0]
	}
	return ""
}

func isRegular(p string) bool {
	info, err := os.Stat(p)
	return err == nil && info.Mode().IsRegular()
}
