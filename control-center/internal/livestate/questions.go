package livestate

import (
	"context"
	"errors"
	"regexp"
	"sort"
	"strings"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

var questionID = regexp.MustCompile(`^q[1-5]$`)

// RunQuestions reads the clarifying questions of a run, or answers them when
// answers is not nil. Both go through the pack's questions and answer verbs,
// which own the run state; by names the surface that answered.
func (c *Client) RunQuestions(ctx context.Context, id string, answers *apigen.QuestionAnswers, by string) (apigen.RunQuestions, error) {
	var out apigen.RunQuestions
	if !runName.MatchString(id) {
		return out, rejected(ErrDesignAction, "invalid run ID")
	}
	args := c.rigArgs("bulletfarm", "questions", id)
	label, lead := "gc bulletfarm questions", "Could not read the questions"
	if answers != nil {
		if len(answers.Answers) == 0 && !answers.Defaults {
			return out, rejected(ErrDesignAction, "give at least one answer or accept the defaults")
		}
		args = c.rigArgs("bulletfarm", "answer", id)
		ids := make([]string, 0, len(answers.Answers))
		for key := range answers.Answers {
			if !questionID.MatchString(key) {
				return out, rejectedf(ErrDesignAction, "unknown question %q", key)
			}
			ids = append(ids, key)
		}
		sort.Strings(ids)
		for _, key := range ids {
			if text := strings.TrimSpace(answers.Answers[key]); text != "" {
				args = append(args, "--answer", key+"="+text)
			}
		}
		if answers.Defaults {
			args = append(args, "--defaults")
		}
		args = append(args, "--by", by)
		label, lead = "gc bulletfarm answer", "Could not record the answers"
		ctx = gcexec.WithTimeout(ctx, workflowTimeout)
	}
	err := c.runJSON(ctx, label, &out, append(args, "--json")...)
	if answers == nil && missingRun(err, id) {
		return out, ErrNotFound
	}
	var exit *gcexec.ExitError
	if errors.As(err, &exit) && (exit.ExitCode == 1 || exit.ExitCode == 2) &&
		(strings.Contains(exit.Stderr, "design:") || strings.Contains(exit.Stderr, "answer:")) {
		return out, refused(ErrDesignAction, lead, label, exit)
	}
	if err == nil && out.RunId != id {
		return out, asUpstream("questions", errors.New("unexpected questions state"))
	}
	return out, err
}
