package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/url"
	"os"
	"path/filepath"

	"github.com/google/jsonschema-go/jsonschema"
)

// Offline helper for pack gates. Exit 1 describes a repairable receipt,
// 3 a valid blocked receipt, and 75 a validator that could not run.
func checkReceipt(args []string, stderr io.Writer) int {
	if len(args) != 2 {
		fmt.Fprintln(stderr, "expected check-receipt SCHEMA RECEIPT")
		return 75
	}
	schemaBytes, err := os.ReadFile(args[0])
	if err != nil {
		fmt.Fprintln(stderr, "read receipt schema:", err)
		return 75
	}
	var schema jsonschema.Schema
	if err := json.Unmarshal(schemaBytes, &schema); err != nil {
		fmt.Fprintln(stderr, "decode receipt schema:", err)
		return 75
	}
	schemaPath, err := filepath.Abs(args[0])
	if err != nil {
		fmt.Fprintln(stderr, "locate receipt schema:", err)
		return 75
	}
	base := url.URL{Scheme: "file", Path: schemaPath}
	resolved, err := schema.Resolve(&jsonschema.ResolveOptions{BaseURI: base.String()})
	if err != nil {
		fmt.Fprintln(stderr, "resolve receipt schema:", err)
		return 75
	}
	data, err := os.ReadFile(args[1])
	if err != nil {
		fmt.Fprintln(stderr, "read receipt:", err)
		if errors.Is(err, os.ErrNotExist) {
			return 1
		}
		return 75
	}
	var receipt map[string]any
	if err := json.Unmarshal(data, &receipt); err != nil {
		fmt.Fprintln(stderr, "invalid receipt JSON:", err)
		return 1
	}
	if err := resolved.Validate(receipt); err != nil {
		fmt.Fprintln(stderr, "receipt fails its role schema:", err)
		return 1
	}
	if receipt["status"] == "blocked" {
		fmt.Fprintln(stderr, "receipt requires a person:", receipt["blocked_reason"])
		return 3
	}
	return 0
}
