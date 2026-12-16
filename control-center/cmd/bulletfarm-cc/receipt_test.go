package main

import (
	"bytes"
	"os"
	"path/filepath"
	"testing"
)

func TestCheckReceipt(t *testing.T) {
	roles, err := filepath.Glob("../../../agents/*/receipt.schema.json")
	if err != nil || len(roles) == 0 {
		t.Fatal("cannot locate role schemas", err)
	}
	file := filepath.Join(t.TempDir(), "receipt.json")
	var output bytes.Buffer
	for _, schema := range roles {
		if rc := checkReceipt([]string{schema, file}, &output); rc != 1 {
			t.Fatalf("%s did not resolve or accept missing receipt as repairable: %d %s", schema, rc, &output)
		}
		output.Reset()
	}
	schema := "../../../agents/implementer/receipt.schema.json"
	for _, tc := range []struct {
		body string
		code int
	}{
		{`{"role":"implementer"}`, 1},
		{`{} {}`, 1},
		{`{"receipt":"bulletfarm/implementer/v1","role":"implementer","run_id":"r","bead_id":"a","attempt":1,"status":"blocked","unit_id":"one","branch":"unit","worktree":"/tree","summary":"Missing input","blocked_reason":"Need a confirmed acceptance criterion."}`, 3},
	} {
		if err := os.WriteFile(file, []byte(tc.body), 0600); err != nil {
			t.Fatal(err)
		}
		if rc := checkReceipt([]string{schema, file}, &output); rc != tc.code {
			t.Fatalf("got %d, want %d: %s", rc, tc.code, &output)
		}
	}
}

// Receipts written before criteria named the commands that verified them
// stay valid, and the mapping the prompts ask for is valid too.
func TestCheckReceiptCriterionMapping(t *testing.T) {
	const sha = "4b825dc642cb6eb9a060e54bf8d69288fbee4904"
	envelope := func(role, extra string) string {
		return `{"receipt":"bulletfarm/` + role + `/v1","role":"` + role + `","run_id":"r","bead_id":"a","attempt":1,"status":"done",
			"summary":"Done.","worktree":"/tree","branch":"b","commands":[{"name":"test","command":"./check","exit_code":0}],` + extra + `}`
	}
	work := `"commits":[{"sha":"` + sha + `","subject":"s"}],"files":[{"path":"a","status":"added"}],`
	for _, tc := range []struct {
		name, role, body string
		code             int
	}{
		{"solo before the mapping", "solo", work + `"acceptance":[{"criterion":"c","met":true,"evidence":"e"}]`, 0},
		{"solo mapped", "solo", work + `"acceptance":[{"criterion":"c","met":true,"evidence":"e","commands":["test","final_checks.db"],"test_ids":["T"]}]`, 0},
		{"solo without a covering command", "solo", work + `"acceptance":[{"criterion":"c","met":true,"evidence":"e","commands":[]}]`, 0},
		{"hand mapped", "implementer", work + `"unit_id":"u","outside_surface":[],"acceptance":[{"criterion":"c","met":true,"evidence":"e","commands":["test"]}]`, 0},
		{"tester before the mapping", "tester", `"head_sha":"` + sha + `","acceptance":[{"criterion":"c","test_ids":["T"],"result":"pass","evidence":"e"}]`, 0},
		{"tester mapped", "tester", `"head_sha":"` + sha + `","acceptance":[{"criterion":"c","test_ids":["T"],"result":"pass","evidence":"e","commands":["test"]}],
			"manual_qa":[{"criterion":"d","reason":"r","final_checks":["final_checks.db"]}]`, 0},
		{"tester names no command", "tester", `"head_sha":"` + sha + `","acceptance":[{"criterion":"c","test_ids":["T"],"result":"pass","evidence":"e","commands":[]}]`, 1},
		{"tester reserves with a regular command", "tester", `"head_sha":"` + sha + `","acceptance":[{"criterion":"c","test_ids":["T"],"result":"pass","evidence":"e"}],
			"manual_qa":[{"criterion":"d","reason":"r","final_checks":["test"]}]`, 1},
	} {
		t.Run(tc.name, func(t *testing.T) {
			file := filepath.Join(t.TempDir(), "receipt.json")
			if err := os.WriteFile(file, []byte(envelope(tc.role, tc.body)), 0600); err != nil {
				t.Fatal(err)
			}
			var output bytes.Buffer
			if rc := checkReceipt([]string{"../../../agents/" + tc.role + "/receipt.schema.json", file}, &output); rc != tc.code {
				t.Fatalf("got %d, want %d: %s", rc, tc.code, &output)
			}
		})
	}
}
