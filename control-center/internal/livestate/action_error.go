package livestate

import (
	"fmt"
	"regexp"
	"strings"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

// ActionError is an operator action that was refused, by this package's own
// checks or by the pack verb that carries it out. Message is one sentence for
// a person; Detail is the verb's command and standard error, for the
// collapsed "Technical details". Errors.Is matches Kind, the sentinel that
// picks the HTTP status (ErrDesignAction, ErrRework, ...).
// workflowTimeout bounds an action that cooks gc workflows or asks the forge.
// Approval cooks one workflow per unit, tens of seconds each on a slow store.
// Cut off at the default limit, the verb keeps working in the background
// while the operator reads that the action failed.
const workflowTimeout = 10 * time.Minute

type ActionError struct {
	Kind    error
	Message string
	Detail  string
	// RunID is a run the action left behind: dispatch recorded it but could
	// not start it. The operator can resume or abort it.
	RunID string
}

func (e *ActionError) Error() string { return e.Message }

func (e *ActionError) Unwrap() error { return e.Kind }

// rejected is a request refused before any verb ran: reason is a fragment
// such as "invalid run ID".
func rejected(kind error, reason string) error {
	return &ActionError{Kind: kind, Message: sentence(reason)}
}

// rejectedf is rejected with a formatted reason.
func rejectedf(kind error, format string, args ...any) error {
	return rejected(kind, fmt.Sprintf(format, args...))
}

// refused turns a pack verb's failure into an ActionError: lead names the
// action ("Could not start the feature"), the reason comes from the verb's
// own refusal line, and the whole standard error goes to Detail.
func refused(kind error, lead, op string, exit *gcexec.ExitError) error {
	stderr := gcexec.CleanStderr(exit.Stderr)
	reason, run := refusalReason(stderr)
	message := lead + ": " + reason
	if run != "" {
		message = "Run " + run + " was recorded but did not start: " + reason
	}
	detail := fmt.Sprintf("%s: exit status %d", op, exit.ExitCode)
	if stderr != "" {
		detail += "\n" + stderr
	}
	return &ActionError{Kind: kind, Message: sentence(message), Detail: detail, RunID: run}
}

var (
	// "dispatch: ", "bulletfarm: ", "bulletfarm: env: ": the prefixes the
	// pack's verbs and lib/common.sh's bf_err put before a refusal.
	verbPrefix = regexp.MustCompile(`^(bulletfarm|gate action|[a-z][a-z-]*):\s+`)
	// dispatch's last line when it recorded a run that did not start.
	unstarted = regexp.MustCompile(`run ([a-z0-9][a-z0-9-]*) did not start`)
)

// packRefusal reports whether a verb's standard error holds the pack's own
// refusal ("env: ..." or lib/common.sh's "bulletfarm: ..."), as opposed to
// gc or a store failing underneath it.
func packRefusal(stderr, verb string) bool {
	for _, line := range strings.Split(gcexec.CleanStderr(stderr), "\n") {
		line = strings.TrimSpace(line)
		if strings.HasPrefix(line, "bulletfarm: ") || strings.HasPrefix(line, verb+": ") {
			return true
		}
	}
	return false
}

// refusalReason is the first line of a verb's standard error that states a
// reason, without its verb and "bulletfarm:" prefixes, and the run named by a
// dispatch that recorded one.
func refusalReason(stderr string) (reason, run string) {
	for _, line := range strings.Split(stderr, "\n") {
		line = strings.TrimSpace(line)
		if m := unstarted.FindStringSubmatch(line); m != nil {
			run = m[1]
			continue
		}
		if reason != "" || line == "" {
			continue
		}
		for verbPrefix.MatchString(line) {
			line = verbPrefix.ReplaceAllString(line, "")
		}
		reason = line
	}
	if reason == "" {
		reason = "the command failed without saying why"
	}
	return reason, run
}

// sentence ends text with one full stop and starts it with a capital.
func sentence(text string) string {
	text = strings.TrimRight(strings.TrimSpace(text), ". ")
	if text == "" {
		return text
	}
	return strings.ToUpper(text[:1]) + text[1:] + "."
}
