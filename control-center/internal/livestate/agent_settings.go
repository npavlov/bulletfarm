package livestate

import (
	"context"
	"encoding/json"
	"slices"
	"strings"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/store"
)

// SessionSettingsReader reads the model and reasoning effort each session's
// responses were recorded with (the usage import, store.Store).
type SessionSettingsReader interface {
	RecordedSessionSettings(ctx context.Context, sessions []string) (map[string]store.SessionSettings, error)
}

// launchSettings reads the model and reasoning effort from the command gc
// launched a session with (the session bead's "command"). The last value of
// a flag wins, as it does for both CLIs: a role's effort override follows its
// tier's effort. Claude Code takes --model and --effort; Codex takes --model
// or -m, and -c model_reasoning_effort=<level> (also -c model=<id>).
func launchSettings(command string) store.SessionSettings {
	var settings store.SessionSettings
	args := commandWords(command)
	for i := 0; i < len(args); i++ {
		flag, value, joined := strings.Cut(args[i], "=")
		if !joined && i+1 < len(args) {
			value = args[i+1]
		}
		switch flag {
		case "--model", "-m":
			settings.Model = value
		case "--effort":
			settings.Effort = strings.ToLower(value)
		case "-c", "--config":
			key, setting, ok := strings.Cut(value, "=")
			setting = strings.Trim(strings.TrimSpace(setting), `"'`)
			switch strings.TrimSpace(key) {
			case "model_reasoning_effort":
				if ok {
					settings.Effort = strings.ToLower(setting)
				}
			case "model":
				if ok {
					settings.Model = setting
				}
			}
		default:
			continue
		}
		if !joined {
			i++
		}
	}
	if !store.EffortLevel(settings.Effort) {
		settings.Effort = ""
	}
	return settings
}

// commandWords splits a launch command as a POSIX shell would split plain
// words: whitespace separates them, single quotes keep everything literal,
// double quotes and backslashes escape. Expansions are not performed.
func commandWords(command string) []string {
	var words []string
	var word strings.Builder
	inWord, quote, escaped := false, rune(0), false
	for _, r := range command {
		switch {
		case escaped:
			word.WriteRune(r)
			escaped = false
		case quote == '\'':
			if r == '\'' {
				quote = 0
			} else {
				word.WriteRune(r)
			}
		case r == '\\':
			escaped, inWord = true, true
		case quote == '"':
			if r == '"' {
				quote = 0
			} else {
				word.WriteRune(r)
			}
		case r == '\'' || r == '"':
			quote, inWord = r, true
		case r == ' ' || r == '\t' || r == '\n':
			if inWord {
				words = append(words, word.String())
				word.Reset()
				inWord = false
			}
		default:
			word.WriteRune(r)
			inWord = true
		}
	}
	if inWord {
		words = append(words, word.String())
	}
	return words
}

// applySettings fills each session's model and effort: the value its
// recorded responses carry when the usage import has one, else the value of
// its launch command, and says which.
func applySettings(agents []apigen.AgentSession, launched map[string]store.SessionSettings, recorded map[string]store.SessionSettings) {
	for i := range agents {
		a := &agents[i]
		rec, cfg := recorded[a.Id], launched[a.Id]
		a.Model, a.ModelSource = setting(rec.Model, cfg.Model)
		a.Effort, a.EffortSource = setting(rec.Effort, cfg.Effort)
	}
}

func setting(recorded, configured string) (string, apigen.SettingSource) {
	switch {
	case recorded != "":
		return recorded, apigen.SettingRecorded
	case configured != "":
		return configured, apigen.SettingConfigured
	}
	return "", ""
}

// sessionLaunches reads the launch command and provider of the listed
// sessions from their session beads, which live in the city store (no --rig).
func (c *Client) sessionLaunches(ctx context.Context, agents []apigen.AgentSession) (map[string]nativeAgent, error) {
	ids := make([]string, 0, len(agents))
	for _, a := range agents {
		ids = append(ids, a.Id)
	}
	slices.Sort(ids)
	ids = slices.Compact(ids)
	found := make(map[string]nativeAgent, len(ids))
	for len(ids) > 0 {
		n := min(len(ids), 100)
		var rows []struct {
			ID       string
			Metadata nativeAgent
		}
		out, err := c.run(ctx, "gc bd list sessions", "bd", "list", "--all", "--include-ephemeral", "--limit", "0",
			"--type", "session", "--id", strings.Join(ids[:n], ","), "--json")
		if err != nil {
			return nil, err
		}
		if err := json.Unmarshal(out, &rows); err != nil {
			return nil, asUpstream("gc bd list sessions", err)
		}
		for _, row := range rows {
			found[row.ID] = row.Metadata
		}
		ids = ids[n:]
	}
	return found, nil
}

// agentSettings fills the model and effort of the given sessions. launched
// holds the session beads already read; the others are read here.
func (c *Client) agentSettings(ctx context.Context, agents []apigen.AgentSession, launched map[string]nativeAgent) error {
	if len(agents) == 0 {
		return nil
	}
	var missing []apigen.AgentSession
	for _, a := range agents {
		if _, ok := launched[a.Id]; !ok {
			missing = append(missing, a)
		}
	}
	if len(missing) > 0 {
		read, err := c.sessionLaunches(ctx, missing)
		if err != nil {
			return err
		}
		if launched == nil {
			launched = read
		} else {
			for id, bead := range read {
				launched[id] = bead
			}
		}
	}
	configured := make(map[string]store.SessionSettings, len(launched))
	for i := range agents {
		bead := launched[agents[i].Id]
		configured[agents[i].Id] = launchSettings(bead.Command)
		if agents[i].Provider == "" {
			agents[i].Provider = bead.Provider
		}
	}
	var recorded map[string]store.SessionSettings
	if c.Settings != nil {
		ids := make([]string, 0, len(agents))
		for _, a := range agents {
			ids = append(ids, a.Id)
		}
		var err error
		if recorded, err = c.Settings.RecordedSessionSettings(ctx, ids); err != nil {
			return err
		}
	}
	applySettings(agents, configured, recorded)
	return nil
}
