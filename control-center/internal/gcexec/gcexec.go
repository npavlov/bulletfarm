// Package gcexec runs the Gas City CLI. It is the only place the control
// center starts a `gc` process; everything above it talks to the Runner
// interface so tests can substitute a Fake.
package gcexec

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"log/slog"
	"os"
	"os/exec"
	"regexp"
	"strings"
	"time"
)

// Runner runs one gc command and returns its standard output.
//
// args never include the binary name or the city selection; the Runner adds
// those. Standard error is not part of the result: gc prints config warnings
// there even on success, and they must not corrupt the JSON on stdout.
type Runner interface {
	Run(ctx context.Context, args ...string) ([]byte, error)
}

// ExitError is returned when gc ran and exited non-zero. Stdout is kept
// because gc's --json commands write a failure envelope there.
type ExitError struct {
	Args     []string
	ExitCode int
	Stdout   []byte
	Stderr   string
}

func (e *ExitError) Error() string {
	msg := CleanStderr(e.Stderr)
	if len(msg) > 500 {
		msg = msg[len(msg)-500:]
	}
	return fmt.Sprintf("gc %s: exit status %d: %s", strings.Join(e.Args, " "), e.ExitCode, msg)
}

// Exec runs the real gc binary.
// rolloutWarning is gc's notice for a pack command that declares no JSON
// schema. The pack's verbs declare one, but an older pack can still emit it.
var rolloutWarning = regexp.MustCompile(`(?m)^gc: warning: command .* does not declare JSON support.*\n?`)

// storeNotice is gc's notice of which bead store answered. A pack verb that
// repeats gc's output puts its own prefix before it ("abort: gc bd: answering
// from ..."), so the notice goes and the prefix stays with the line after it.
var storeNotice = regexp.MustCompile(`gc bd: answering from [^\n]*\n?`)

// CleanStderr drops gc's own notices from a command's standard error,
// leaving what the command itself printed.
func CleanStderr(stderr string) string {
	stderr = rolloutWarning.ReplaceAllString(stderr, "")
	return strings.TrimSpace(storeNotice.ReplaceAllString(stderr, ""))
}

// CleanOutput drops gc's store notices from output a gate recorded: every gc
// command the gate ran prints one, and none says anything about the check.
func CleanOutput(output string) string {
	if !storeNotice.MatchString(output) {
		return output
	}
	return strings.TrimSpace(storeNotice.ReplaceAllString(output, ""))
}

type Exec struct {
	// Binary is the gc executable; "gc" resolves through PATH.
	Binary string
	// CityDir is passed as --city so results do not depend on the working
	// directory of the control center.
	CityDir string
	// Env is added to this process's environment.
	Env []string
	// Timeout bounds one invocation. Zero means 30 seconds.
	Timeout time.Duration
	// Logger, when set, records every invocation at debug level with its
	// duration, so slow reads can be traced to the gc command behind them.
	Logger *slog.Logger
}

type timeoutKey struct{}

// WithTimeout sets an operation-specific time limit for a gc invocation.
// Context cancellation still ends it earlier.
func WithTimeout(ctx context.Context, timeout time.Duration) context.Context {
	return context.WithValue(ctx, timeoutKey{}, timeout)
}

// TimeLimit is the operation's own time limit, if WithTimeout set one.
func TimeLimit(ctx context.Context) (time.Duration, bool) {
	timeout, ok := ctx.Value(timeoutKey{}).(time.Duration)
	return timeout, ok
}

// Run implements Runner.
func (e Exec) Run(ctx context.Context, args ...string) ([]byte, error) {
	timeout := e.Timeout
	if specific, ok := TimeLimit(ctx); ok {
		timeout = specific
	}
	if timeout <= 0 {
		timeout = 30 * time.Second
	}
	ctx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()

	bin := e.Binary
	if bin == "" {
		bin = "gc"
	}
	full := args
	if e.CityDir != "" {
		full = append([]string{"--city", e.CityDir}, args...)
	}
	cmd := exec.CommandContext(ctx, bin, full...)
	if len(e.Env) > 0 {
		cmd.Env = append(os.Environ(), e.Env...)
	}
	if e.CityDir != "" {
		cmd.Dir = e.CityDir
	}
	var stdout, stderr bytes.Buffer
	cmd.Stdout = &stdout
	cmd.Stderr = &stderr
	start := time.Now()
	err := cmd.Run()
	if e.Logger != nil {
		e.Logger.LogAttrs(ctx, slog.LevelDebug, "gc", slog.String("args", strings.Join(args, " ")),
			slog.Duration("duration", time.Since(start)), slog.Int("exit", cmd.ProcessState.ExitCode()))
	}
	if err == nil {
		return stdout.Bytes(), nil
	}
	var exitErr *exec.ExitError
	if errors.As(err, &exitErr) {
		return stdout.Bytes(), &ExitError{
			Args:     args,
			ExitCode: exitErr.ExitCode(),
			Stdout:   stdout.Bytes(),
			Stderr:   stderr.String(),
		}
	}
	if ctx.Err() != nil {
		return nil, fmt.Errorf("gc %s: %w", strings.Join(args, " "), ctx.Err())
	}
	return nil, fmt.Errorf("gc %s: %w", strings.Join(args, " "), err)
}
