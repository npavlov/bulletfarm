package livestate

import (
	"context"
	"errors"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

func TestVerifyQaOrder(t *testing.T) {
	f := gcexec.NewFake()
	f.Set("bulletfarm qa-order verify qa-widgets --json", `{"order":"qa-widgets","enabled":true,"forge":"github","host":"github.com",
		"repository":"example/widgets","rig":"demo","firstCheck":false,"message":"Would start AI Manual QA for 1 of the 2 open pull requests.",
		"changes":[{"number":7,"title":"Add export","url":"https://example.org/7","headSha":"abc","draft":false,"decision":"start","cause":"ready_after_draft","detail":"Became ready.","sourceRunId":"demo-1"},
		{"number":8,"title":"Draft","url":"https://example.org/8","headSha":"def","draft":true,"decision":"skip","cause":"draft","detail":"Still a draft."}]}`)
	f.Set(`bulletfarm qa-order verify qa-new --settings {"forge":"gitlab","repository":"example/widgets","rig":"demo"} --json`,
		`{"order":"qa-new","enabled":false,"forge":"gitlab","host":"gitlab.com","repository":"example/widgets","rig":"demo","firstCheck":true,"message":"No open merge requests.","changes":[]}`)
	f.SetResponse("bulletfarm qa-order verify qa-elsewhere --json", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 2,
		Stderr: "qa-order: no rig named elsewhere is bound in this city"}})
	f.SetResponse("bulletfarm qa-order verify qa-slow --json", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 1,
		Stderr: "qa-order: bash forge.sh exited 1: rate limited"}})
	f.SetResponse("bulletfarm qa-order verify qa-crash --json", gcexec.Response{Err: &gcexec.ExitError{ExitCode: 1,
		Stderr: "gc: store unavailable"}})
	f.Set("bulletfarm qa-order verify qa-odd --json", `{"order":"qa-odd","changes":[{"number":1,"decision":"maybe","cause":"draft"}]}`)
	c := &Client{Runner: f}
	ctx := context.Background()

	got, err := c.VerifyQaOrder(ctx, "qa-widgets", nil)
	if err != nil || len(got.Changes) != 2 || got.Changes[0].Decision != apigen.QaVerifyChangeDecisionStart ||
		got.Changes[0].SourceRunId != "demo-1" || got.Changes[1].Cause != apigen.Draft {
		t.Fatalf("saved automation: %+v %v", got, err)
	}
	got, err = c.VerifyQaOrder(ctx, "qa-new", &apigen.QaOrderSettings{Forge: "gitlab", Repository: "example/widgets", Rig: "demo"})
	if err != nil || !got.FirstCheck || got.Enabled || len(got.Changes) != 0 {
		t.Fatalf("unsaved settings: %+v %v", got, err)
	}
	for _, bad := range []struct {
		name     string
		settings *apigen.QaOrderSettings
	}{{"--help", nil}, {"review-widgets", nil}, {"qa-new", &apigen.QaOrderSettings{Forge: "github"}}, {"qa-new", &apigen.QaOrderSettings{Repository: "example/widgets"}}} {
		if _, err := c.VerifyQaOrder(ctx, bad.name, bad.settings); !errors.Is(err, ErrInvalidQaOrder) {
			t.Errorf("%s %+v: %v", bad.name, bad.settings, err)
		}
	}
	var action *ActionError
	if _, err := c.VerifyQaOrder(ctx, "qa-elsewhere", nil); !errors.Is(err, ErrInvalidQaOrder) || !errors.As(err, &action) ||
		action.Message != "Could not verify the automation: no rig named elsewhere is bound in this city." {
		t.Fatalf("setting to fix: %v", err)
	}
	if _, err := c.VerifyQaOrder(ctx, "qa-slow", nil); !errors.Is(err, ErrQaVerifyFailed) {
		t.Fatalf("forge failure: %v", err)
	}
	var up *UpstreamError
	if _, err := c.VerifyQaOrder(ctx, "qa-crash", nil); !errors.As(err, &up) {
		t.Fatalf("a failure under the verb must be upstream: %v", err)
	}
	if _, err := c.VerifyQaOrder(ctx, "qa-odd", nil); !errors.As(err, &up) {
		t.Fatalf("unknown decision must be upstream: %v", err)
	}
}
