package main

import (
	"crypto/rand"
	"errors"
	"io/fs"
	"os"
	"path/filepath"
)

// Publish the new service instance after its socket is bound. Existing pack
// supervisors see the change and execute their normal bounded shutdown.
func markPreviewRestart(city string) error {
	dir := filepath.Join(city, ".gc", "bulletfarm", "environments")
	file, err := os.CreateTemp(dir, ".boot-*")
	if errors.Is(err, fs.ErrNotExist) {
		return nil // This city has never started a preview.
	}
	if err != nil {
		return err
	}
	defer os.Remove(file.Name())
	if _, err := file.WriteString(rand.Text()); err != nil {
		file.Close()
		return err
	}
	if err := file.Close(); err != nil {
		return err
	}
	return os.Rename(file.Name(), filepath.Join(dir, ".service-boot"))
}
