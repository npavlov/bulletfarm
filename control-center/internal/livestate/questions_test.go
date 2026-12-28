package livestate

import (
	"context"
	"errors"
	"os"
	"slices"
	"strings"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

// specRunner records the call of a verb and the texts it was handed in files.
type specRunner struct {
	args  []string
	files []string
	texts []string
	err   error
}

func (r *specRunner) Run(_ context.Context, args ...string) ([]byte, error) {
	r.args = slices.Clone(args)
	for i, arg := range args {
		if i > 0 && args[i-1] == "--spec" {
			_, file, _ := strings.Cut(arg, "=")
			text, err := os.ReadFile(file)
			if err != nil {
				return nil, err
			}
			r.files, r.texts = append(r.files, file), append(r.texts, string(text))
		}
	}
	return []byte(`{"run_id":"demo-run","phase":"planning","flow":"full","mode":"ask","state":"answered","questions":[]}`), r.err
}

func TestCorrectRunHandsTheVerbItsInput(t *testing.T) {
	runner := &specRunner{}
	client := &Client{Runner: runner}
	_, err := client.CorrectRun(context.Background(), "demo-run", apigen.RunCorrection{
		Answers: map[string]string{"q2": "Yes", "q1": " Tab ", "q3": "  "}, Note: "Rows are capped.",
		SpecFiles: []apigen.SpecFileEdit{{Path: "../a.md", Content: "first"}, {Path: "notes/b.md", Content: "second"}},
	}, "a tester")
	if err != nil {
		t.Fatal(err)
	}
	line := strings.Join(runner.args, " ")
	if !strings.Contains(line, "bulletfarm correct demo-run --answer q1=Tab --answer q2=Yes --note Rows are capped. --spec ../a.md=") ||
		!strings.HasSuffix(line, "--by a tester --json") {
		t.Fatalf("unexpected call: %s", line)
	}
	if !slices.Equal(runner.texts, []string{"first", "second"}) {
		t.Fatalf("texts = %q", runner.texts)
	}
	for _, file := range runner.files {
		// The path of the request names nothing here; the verb judges it.
		if strings.Contains(file, "a.md") || strings.Contains(file, "b.md") {
			t.Errorf("the request chose a file name: %s", file)
		}
		if _, err := os.Stat(file); !errors.Is(err, os.ErrNotExist) {
			t.Errorf("%s was left behind", file)
		}
	}
}

func TestQuestionInputIsRefusedBeforeTheVerb(t *testing.T) {
	edit := func(paths ...string) []apigen.SpecFileEdit {
		var out []apigen.SpecFileEdit
		for _, path := range paths {
			out = append(out, apigen.SpecFileEdit{Path: path, Content: "text"})
		}
		return out
	}
	for name, correction := range map[string]apigen.RunCorrection{
		"nothing to record":    {Note: "  "},
		"unknown question":     {Answers: map[string]string{"q9": "Yes"}},
		"path without a name":  {SpecFiles: edit("")},
		"path the verb splits": {SpecFiles: edit("a=b.md")},
		"path with a NUL byte": {SpecFiles: edit("a\x00.md")},
		"the same file twice":  {SpecFiles: edit("a.md", "a.md")},
	} {
		t.Run(name, func(t *testing.T) {
			runner := &specRunner{}
			if _, err := (&Client{Runner: runner}).CorrectRun(context.Background(), "demo-run", correction, "a tester"); !errors.Is(err, ErrDesignAction) {
				t.Fatalf("err = %v", err)
			}
			if runner.args != nil {
				t.Fatalf("the verb ran: %v", runner.args)
			}
		})
	}
	runner := &specRunner{}
	if _, err := (&Client{Runner: runner}).RunQuestions(context.Background(), "demo-run",
		&apigen.QuestionAnswers{SpecFiles: edit("a.md")}, "a tester"); !errors.Is(err, ErrDesignAction) {
		t.Fatalf("a spec change without answers: %v", err)
	}
}

func TestCorrectRunRepeatsTheVerbsRefusal(t *testing.T) {
	runner := &specRunner{err: &gcexec.ExitError{ExitCode: 1, Stderr: "design: Solo already works from the earlier answers"}}
	_, err := (&Client{Runner: runner}).CorrectRun(context.Background(), "demo-run", apigen.RunCorrection{Note: "Late"}, "a tester")
	if !errors.Is(err, ErrDesignAction) || !strings.Contains(err.Error(), "Solo already works") {
		t.Fatalf("err = %v", err)
	}
}
