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
