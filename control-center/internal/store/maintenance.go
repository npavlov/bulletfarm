package store

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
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

// ResetDerived clears rebuildable tables in a single transaction. Devices
// and migration metadata are authoritative and survive a reset.
func (s *Store) ResetDerived(ctx context.Context) error {
	tx, err := s.DB.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	for _, table := range []string{"reviews", "token_usage", "units", "runs"} {
		if _, err := tx.ExecContext(ctx, "DELETE FROM "+table); err != nil {
			return err
		}
	}
	return tx.Commit()
}
