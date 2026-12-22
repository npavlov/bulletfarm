package gcexec

import (
	"context"
	"encoding/json"
	"fmt"
	"maps"
	"regexp"
	"sort"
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
		r, ok = f.wholeStore(key)
	}
	if !ok {
		return nil, fmt.Errorf("gcexec fake: no response for %q", key)
	}
	return r.Stdout, r.Err
}

const (
	beadListVerb = "bd list "
	// wholeStoreRead is how a read of a store's beads starts that filters on
	// nothing but their dates.
	wholeStoreRead = beadListVerb + "--all --include-ephemeral --include-gates --limit 0 --json --brief --skip-labels"
)

// wholeStore answers an unfiltered `bd list` with every bead the fake knows
// from the filtered lists registered for the same store, as one store would:
// a row counts once, with the fields of all its answers, and carries the
// metadata its filter asked for. A registered failure of a full list fails it.
func (f *Fake) wholeStore(key string) (Response, bool) {
	prefix, rest, ok := strings.Cut(key, beadListVerb)
	if !ok || !strings.HasPrefix(beadListVerb+rest, wholeStoreRead) || strings.Contains(rest, "metadata") {
		return Response{}, false
	}
	lists := make([]string, 0, len(f.responses))
	for list := range f.responses {
		if strings.HasPrefix(list, prefix+beadListVerb) {
			lists = append(lists, list)
		}
	}
	sort.Strings(lists)
	byID := map[string]map[string]any{}
	rows := []map[string]any{}
	for _, list := range lists {
		r := f.responses[list]
		if r.Err != nil {
			if strings.HasPrefix(list, prefix+beadListVerb+"--all") {
				return r, true
			}
			continue
		}
		var page struct {
			Issues []map[string]any `json:"issues"`
		}
		if json.Unmarshal(r.Stdout, &page.Issues) != nil && json.Unmarshal(r.Stdout, &page) != nil {
			continue
		}
		for _, row := range page.Issues {
			id, _ := row["id"].(string)
			known := byID[id]
			if known == nil {
				known = map[string]any{"metadata": map[string]any{}}
				byID[id] = known
				rows = append(rows, known)
			}
			meta := known["metadata"].(map[string]any)
			for _, match := range metadataFilter.FindAllStringSubmatch(list, -1) {
				meta[match[1]] = match[2]
			}
			for field, value := range row {
				if fields, ok := value.(map[string]any); ok && field == "metadata" {
					maps.Copy(meta, fields)
				} else if field != "metadata" {
					known[field] = value
				}
			}
		}
	}
	if len(lists) == 0 {
		return Response{}, false
	}
	out, err := json.Marshal(map[string]any{"issues": rows})
	return Response{Stdout: out, Err: err}, true
}

var metadataFilter = regexp.MustCompile(`--metadata-field ([^ =]+)=([^ ]+)`)
