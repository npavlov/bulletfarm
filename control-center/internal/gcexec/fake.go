package gcexec

import (
	"context"
	"fmt"
	"strings"
	"sync"
)

// Response is what a Fake returns for one command line.
type Response struct {
	Stdout []byte
	Err    error
}

// Fake is an in-memory Runner for tests. Responses are keyed by the
// space-joined argument list, e.g. "convoy list --json".
type Fake struct {
	mu        sync.Mutex
	responses map[string]Response
	calls     []string
}

// NewFake returns an empty Fake; unknown commands fail.
func NewFake() *Fake {
	return &Fake{responses: map[string]Response{}}
}

// Set registers stdout for a command line.
func (f *Fake) Set(cmdline, stdout string) {
	f.SetResponse(cmdline, Response{Stdout: []byte(stdout)})
}

// SetResponse registers a full response, including an error.
func (f *Fake) SetResponse(cmdline string, r Response) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.responses[cmdline] = r
}

// Calls returns the command lines run so far.
func (f *Fake) Calls() []string {
	f.mu.Lock()
	defer f.mu.Unlock()
	return append([]string(nil), f.calls...)
}

// Run implements Runner.
func (f *Fake) Run(ctx context.Context, args ...string) ([]byte, error) {
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	key := strings.Join(args, " ")
	f.mu.Lock()
	defer f.mu.Unlock()
	f.calls = append(f.calls, key)
	r, ok := f.responses[key]
	if !ok {
		return nil, fmt.Errorf("gcexec fake: no response for %q", key)
	}
	return r.Stdout, r.Err
}
