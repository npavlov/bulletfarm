package service

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"os/exec"
	"strings"
	"time"
)

// Result is how a service manager command ended.
type Result struct {
	ExitCode int
	Stdout   string
	Stderr   string
}

// Runner runs one launchctl or systemctl command. A command that ran and
// exited non-zero is a Result with that ExitCode, not an error; the error
// is for a command that could not be started at all.
type Runner interface {
	Run(ctx context.Context, argv []string) (Result, error)
}

// Exec runs real commands.
type Exec struct {
	// Timeout bounds one command. Zero means 30 seconds.
	Timeout time.Duration
}

// Run implements Runner.
func (e Exec) Run(ctx context.Context, argv []string) (Result, error) {
	if len(argv) == 0 {
		return Result{}, errors.New("empty command")
	}
	timeout := e.Timeout
	if timeout <= 0 {
		timeout = 30 * time.Second
	}
	ctx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	cmd := exec.CommandContext(ctx, argv[0], argv[1:]...)
	var stdout, stderr bytes.Buffer
	cmd.Stdout, cmd.Stderr = &stdout, &stderr
	err := cmd.Run()
	res := Result{Stdout: stdout.String(), Stderr: stderr.String()}
	var exitErr *exec.ExitError
	switch {
	case err == nil:
		return res, nil
	case errors.As(err, &exitErr) && ctx.Err() == nil:
		res.ExitCode = exitErr.ExitCode()
		return res, nil
	case errors.Is(err, exec.ErrNotFound):
		return res, cannotRun("%s is not installed or not on PATH", argv[0])
	default:
		return res, fmt.Errorf("%s: %w", strings.Join(argv, " "), err)
	}
}
