package main

import (
	"bytes"
	"encoding/json"
	"strings"
	"testing"
)

func TestVersion(t *testing.T) {
	var out, errb bytes.Buffer
	if code := run([]string{"version"}, &out, &errb); code != 0 || !strings.HasPrefix(out.String(), "bulletfarm-cc ") {
		t.Fatalf("code %d out %q err %q", code, out.String(), errb.String())
	}
	out.Reset()
	if code := run([]string{"version", "-json"}, &out, &errb); code != 0 {
		t.Fatalf("code %d", code)
	}
	var v map[string]string
	if err := json.Unmarshal(out.Bytes(), &v); err != nil || v["version"] == "" || v["goVersion"] == "" {
		t.Fatalf("json %q: %v", out.String(), err)
	}
}

func TestUnknownCommand(t *testing.T) {
	var out, errb bytes.Buffer
	if code := run([]string{"frobnicate"}, &out, &errb); code != 2 || !strings.Contains(errb.String(), "unknown command") {
		t.Fatalf("code %d err %q", code, errb.String())
	}
}

func TestServeBadFlag(t *testing.T) {
	var out, errb bytes.Buffer
	if code := run([]string{"-log-format", "xml", "-city", t.TempDir()}, &out, &errb); code != 2 {
		t.Fatalf("code %d err %q", code, errb.String())
	}
}
