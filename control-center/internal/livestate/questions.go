package livestate

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

var questionID = regexp.MustCompile(`^q[1-5]$`)

// RunQuestions reads the clarifying questions of a run, or answers them when
// answers is not nil. Both go through the pack's questions and answer verbs,
// which own the run state; by names the surface that answered.
func (c *Client) RunQuestions(ctx context.Context, id string, answers *apigen.QuestionAnswers, by string) (apigen.RunQuestions, error) {
	if !runName.MatchString(id) {
		return apigen.RunQuestions{}, rejected(ErrDesignAction, "invalid run ID")
	}
	if answers == nil {
		return c.questionsVerb(ctx, "questions", "Could not read the questions", id)
	}
	if len(answers.Answers) == 0 && !answers.Defaults {
		return apigen.RunQuestions{}, rejected(ErrDesignAction, "give at least one answer or accept the defaults")
	}
	args, err := answerArgs(answers.Answers)
	if err != nil {
		return apigen.RunQuestions{}, err
	}
	if answers.Defaults {
		args = append(args, "--defaults")
	}
	spec, clean, err := specArgs(answers.SpecFiles)
	defer clean()
	if err != nil {
		return apigen.RunQuestions{}, err
	}
	args = append(append(args, spec...), "--by", by)
	return c.questionsVerb(gcexec.WithTimeout(ctx, workflowTimeout), "answer", "Could not record the answers", id, args...)
}

// CorrectRun changes an answer, a fact or the spec of a run through the pack's
// correct verb, which decides whether the run still takes a correction.
func (c *Client) CorrectRun(ctx context.Context, id string, correction apigen.RunCorrection, by string) (apigen.RunQuestions, error) {
	if !runName.MatchString(id) {
		return apigen.RunQuestions{}, rejected(ErrDesignAction, "invalid run ID")
	}
	args, err := answerArgs(correction.Answers)
	if err != nil {
		return apigen.RunQuestions{}, err
	}
	if strings.TrimSpace(correction.Note) != "" {
		args = append(args, "--note", correction.Note)
	}
	spec, clean, err := specArgs(correction.SpecFiles)
	defer clean()
	if err != nil {
		return apigen.RunQuestions{}, err
	}
	args = append(args, spec...)
	if len(args) == 0 {
		return apigen.RunQuestions{}, rejected(ErrDesignAction, "give a corrected answer, a note or a spec file")
	}
	args = append(args, "--by", by)
	return c.questionsVerb(gcexec.WithTimeout(ctx, workflowTimeout), "correct", "Could not record the correction", id, args...)
}

// questionsVerb runs one of the verbs that answer with a run's questions.
func (c *Client) questionsVerb(ctx context.Context, verb, lead, id string, args ...string) (apigen.RunQuestions, error) {
	var out apigen.RunQuestions
	label := "gc bulletfarm " + verb
	err := c.runJSON(ctx, label, &out, append(append(c.rigArgs("bulletfarm", verb, id), args...), "--json")...)
	if verb == "questions" && missingRun(err, id) {
		return out, ErrNotFound
	}
	var exit *gcexec.ExitError
	if errors.As(err, &exit) && (exit.ExitCode == 1 || exit.ExitCode == 2) &&
		(strings.Contains(exit.Stderr, "design:") || strings.Contains(exit.Stderr, verb+":")) {
		return out, refused(ErrDesignAction, lead, label, exit)
	}
	if err == nil && out.RunId != id {
		return out, asUpstream("questions", errors.New("unexpected questions state"))
	}
	return out, err
}

// answerArgs passes the answers that say something, in the order of their ids.
func answerArgs(answers map[string]string) ([]string, error) {
	ids := make([]string, 0, len(answers))
	for key := range answers {
		if !questionID.MatchString(key) {
			return nil, rejectedf(ErrDesignAction, "unknown question %q", key)
		}
		ids = append(ids, key)
	}
	sort.Strings(ids)
	var args []string
	for _, key := range ids {
		if text := strings.TrimSpace(answers[key]); text != "" {
			args = append(args, "--answer", key+"="+text)
		}
	}
	return args, nil
}

// specArgs writes each new text to a file of its own for the verb, which
// checks the paths against the run's spec folder. The names here are ours: a
// path of the request never becomes a path on this side. clean is never nil.
func specArgs(edits []apigen.SpecFileEdit) (args []string, clean func(), err error) {
	clean = func() {}
	if len(edits) == 0 {
		return nil, clean, nil
	}
	dir, err := os.MkdirTemp("", "bulletfarm-spec-*")
	if err != nil {
		return nil, clean, err
	}
	clean = func() { _ = os.RemoveAll(dir) }
	seen := map[string]bool{}
	for i, edit := range edits {
		// The verb reads PATH=FILE up to the first "=".
		if edit.Path == "" || strings.ContainsAny(edit.Path, "=\x00\n") || seen[edit.Path] {
			return nil, clean, rejectedf(ErrDesignAction, "cannot change the spec file %q: expected distinct paths of the run's spec folder without \"=\"", edit.Path)
		}
		seen[edit.Path] = true
		file := filepath.Join(dir, strconv.Itoa(i))
		if err := os.WriteFile(file, []byte(edit.Content), 0o600); err != nil {
			return nil, clean, err
		}
		args = append(args, "--spec", edit.Path+"="+file)
	}
	return args, clean, nil
}
