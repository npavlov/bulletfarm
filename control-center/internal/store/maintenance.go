package store

import (
	"context"
	"crypto/rand"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"time"
)

// Backup publishes a consistent snapshot, including committed WAL pages.
// Linking the completed private file prevents concurrent backups from
// overwriting each other or exposing a partially written destination.
func (s *Store) Backup(ctx context.Context, destination string) error {
	f, err := os.CreateTemp(filepath.Dir(destination), ".bulletfarm-backup-*")
	if err != nil {
		return err
	}
	defer os.Remove(f.Name())
	if err := f.Close(); err != nil {
		return err
	}
	if _, err := s.DB.ExecContext(ctx, "VACUUM INTO ?", f.Name()); err != nil {
		return fmt.Errorf("snapshot: %w", err)
	}
	return os.Link(f.Name(), destination)
}

// BackupPrivate chooses a unique filename for an API-requested snapshot.
// Return only the basename so the host operator can locate it in backups/.
func (s *Store) BackupPrivate(ctx context.Context) (string, error) {
	dir := filepath.Join(filepath.Dir(s.Path), "backups")
	if err := os.Mkdir(dir, 0700); err != nil && !errors.Is(err, fs.ErrExist) {
		return "", err
	}
	info, err := os.Lstat(dir)
	if err != nil {
		return "", err
	}
	if !info.IsDir() || info.Mode().Perm()&0077 != 0 {
		return "", errors.New("backup directory must be a private directory on the host")
	}
	name := "control-center-" + time.Now().UTC().Format("20060102T150405Z") + "-" + rand.Text() + ".db"
	if err := s.Backup(ctx, filepath.Join(dir, name)); err != nil {
		return "", err
	}
	return name, nil
}

// ResetDerived clears rebuildable tables in a single transaction. Devices
// and migration metadata are authoritative and survive a reset.
func (s *Store) ResetDerived(ctx context.Context) error {
	tx, err := s.DB.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	for _, table := range []string{"reviews", "token_usage", "usage_attempts", "usage_transcripts", "units", "runs", "run_timings"} {
		if _, err := tx.ExecContext(ctx, "DELETE FROM "+table); err != nil {
			return err
		}
	}
	return tx.Commit()
}
