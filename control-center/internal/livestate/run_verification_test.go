package livestate

import (
	"reflect"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

func TestRunVerificationReadsTheFinalGateRecord(t *testing.T) {
	raw := `{"head":"0123456789abcdef0123456789abcdef01234567","recorded_at":"2026-01-02T03:04:05Z",
		"commands":[
			{"name":"test","command":"./scripts/check","final":false,"advisory":false,"result":"passed","exit_code":0},
			{"name":"final_checks.integration","command":"./scripts/integration","final":true,"advisory":false,
			 "verifies":"Database migrations","result":"failed","exit_code":3},
			{"name":"final_checks.contract","command":"./scripts/contract","final":true,"advisory":true,
			 "verifies":"The API contract","result":"skipped","reason":"prerequisite ./ready failed (exit 1)"},
			{"name":"bogus","command":"x","result":"maybe"}
		],
		"manual_qa":[{"criterion":"Export opens in a browser","reason":"needs a browser"},{"criterion":""}]}`
	got := runVerification(raw)
	zero, three := 0, 3
	want := &apigen.RunVerificationRecord{
		Head:       "0123456789abcdef0123456789abcdef01234567",
		RecordedAt: "2026-01-02T03:04:05Z",
		Commands: []apigen.RunVerifiedCommand{
			{Name: "test", Command: "./scripts/check", CheckResult: apigen.Passed, ExitCode: &zero},
			{Name: "final_checks.integration", Command: "./scripts/integration", Final: true, Verifies: "Database migrations",
				CheckResult: apigen.Failed, ExitCode: &three},
			{Name: "final_checks.contract", Command: "./scripts/contract", Final: true, Advisory: true, Verifies: "The API contract",
				CheckResult: apigen.Skipped, Reason: "prerequisite ./ready failed (exit 1)"},
		},
		ManualQa: []apigen.RunManualQaItem{{Criterion: "Export opens in a browser", Reason: "needs a browser"}},
	}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("verification = %+v, want %+v", got, want)
	}
	for _, bad := range []string{"", "{", `{"commands":[]}`} {
		if got := runVerification(bad); got != nil {
			t.Fatalf("runVerification(%q) = %+v, want nil", bad, got)
		}
	}
}
