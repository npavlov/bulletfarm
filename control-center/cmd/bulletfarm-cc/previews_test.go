package main

import (
	"os"
	"path/filepath"
	"testing"
)

func TestEachRestartNotifiesExistingPreviewSupervisors(t *testing.T) {
	city := t.TempDir()
	dir := filepath.Join(city, ".gc", "bulletfarm", "environments")
	if err := markPreviewRestart(city); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(dir, 0700); err != nil {
		t.Fatal(err)
	}
	previous := ""
	for range 2 {
		if err := markPreviewRestart(city); err != nil {
			t.Fatal(err)
		}
		current, err := os.ReadFile(filepath.Join(dir, ".service-boot"))
		if err != nil || len(current) == 0 || string(current) == previous {
			t.Fatalf("missing or repeated service instance: %v", err)
		}
		previous = string(current)
	}
}
