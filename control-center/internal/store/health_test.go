package store

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

func TestStorageHealthMeasuresSyntheticGrowthAndObjects(t *testing.T) {
	ctx := context.Background()
	s := openTemp(t)
	city := filepath.Dir(filepath.Dir(s.Path))
	writeSizedFile(t, filepath.Join(city, ".gc", "bulletfarm", "run.log"), 128)
	writeSizedFile(t, filepath.Join(city, ".gc", "sessions", "session.jsonl"), 64)
	logPath := filepath.Join(t.TempDir(), "bulletfarm-cc.log")
	writeSizedFile(t, logPath, 32)
	backupPath := filepath.Join(filepath.Dir(s.Path), "backups", "snapshot.db")
	writeSizedFile(t, backupPath, 16)
	backupTime := time.Date(2026, 1, 2, 3, 4, 5, 0, time.UTC)
	if err := os.Chtimes(backupPath, backupTime, backupTime); err != nil {
		t.Fatal(err)
	}
	old := time.Now().UTC().Add(-2 * time.Hour).Format(time.RFC3339)
	if _, err := s.DB.ExecContext(ctx, `INSERT INTO storage_samples
		(sampled_at, database_bytes, runtime_bytes, session_bytes, log_bytes, backup_bytes)
		VALUES (?, 1, 28, 14, 12, 4)`, old); err != nil {
		t.Fatal(err)
	}
	if _, err := s.DB.ExecContext(ctx, `INSERT INTO storage_samples
		(sampled_at, database_bytes, runtime_bytes, session_bytes, log_bytes, backup_bytes)
		VALUES ('2020-01-01T00:00:00Z', 0, 0, 0, 0, 0)`); err != nil {
		t.Fatal(err)
	}

	h := s.StorageHealth(ctx, city, logPath)
	schemaVersion, err := SchemaVersion(ctx, s.DB)
	if err != nil {
		t.Fatal(err)
	}
	if h.Status != apigen.StorageOK || h.Database.Status != apigen.StorageOK || h.Artifacts.Status != apigen.StorageOK {
		t.Fatalf("healthy synthetic storage was degraded: %+v", h)
	}
	if h.Database.SizeBytes <= 0 || h.Database.MainBytes <= 0 || h.Database.JournalMode != "wal" || h.Database.SchemaVersion != schemaVersion {
		t.Fatalf("database point read: %+v", h.Database)
	}
	if h.Database.ObjectsStatus != apigen.ObjectsOK {
		t.Fatalf("dbstat unavailable: %s", h.Database.ObjectsDetail)
	}
	objects := map[string]apigen.DatabaseObject{}
	for _, object := range h.Database.Objects {
		objects[object.Name] = object
	}
	if objects["runs"].Kind != apigen.DatabaseTable || objects["runs"].SizeBytes <= 0 || objects["units_run_id"].Kind != apigen.DatabaseIndex {
		t.Fatalf("table/index breakdown: %+v", h.Database.Objects)
	}
	if !h.Database.Growth.Available || h.Database.Growth.DeltaBytes == nil || *h.Database.Growth.DeltaBytes <= 0 {
		t.Fatalf("database growth: %+v", h.Database.Growth)
	}
	groups := map[string]apigen.ArtifactGroup{}
	for _, group := range h.Artifacts.Groups {
		groups[string(group.Id)] = group
	}
	for id, size := range map[string]int64{"runtime": 128, "sessions": 64, "service-log": 32, "backups": 16} {
		group := groups[id]
		if group.Status != apigen.ArtifactOK || group.SizeBytes != size || group.Files != 1 || !group.Growth.Available {
			t.Errorf("%s group: %+v", id, group)
		}
	}
	if delta := groups["runtime"].Growth.DeltaBytes; delta == nil || *delta != 100 {
		t.Errorf("runtime growth delta: %+v", groups["runtime"].Growth)
	}
	if h.Maintenance.BackupCount != 1 || h.Maintenance.BackupsBytes != 16 || h.Maintenance.LastBackupAt == nil || !h.Maintenance.LastBackupAt.Equal(backupTime) {
		t.Errorf("backup maintenance state: %+v", h.Maintenance)
	}
	var expired int
	if err := s.DB.QueryRowContext(ctx, "SELECT count(*) FROM storage_samples WHERE sampled_at = '2020-01-01T00:00:00Z'").Scan(&expired); err != nil || expired != 0 {
		t.Fatalf("expired sample retained: %d, %v", expired, err)
	}
	if err := s.ResetDerived(ctx); err != nil {
		t.Fatal(err)
	}
	var samples int
	if err := s.DB.QueryRowContext(ctx, "SELECT count(*) FROM storage_samples").Scan(&samples); err != nil || samples != 2 {
		t.Fatalf("history reset removed storage samples: %d, %v", samples, err)
	}
}

func TestStorageHealthKeepsPartialReadUnavailable(t *testing.T) {
	ctx := context.Background()
	s := openTemp(t)
	city := filepath.Dir(filepath.Dir(s.Path))
	outside := t.TempDir()
	if err := os.MkdirAll(filepath.Join(city, ".gc"), 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(outside, filepath.Join(city, ".gc", "sessions")); err != nil {
		t.Fatal(err)
	}
	logPath := filepath.Join(t.TempDir(), "service.log")
	writeSizedFile(t, logPath, 10)

	h := s.StorageHealth(ctx, city, logPath)
	if h.Status != apigen.StorageDegraded || h.Artifacts.Status != apigen.StorageDegraded {
		t.Fatalf("partial read was not degraded: %+v", h)
	}
	for _, group := range h.Artifacts.Groups {
		if group.Id == apigen.ArtifactSessions {
			if group.Status != apigen.ArtifactUnavailable || group.Detail == "" || group.Growth.Available {
				t.Fatalf("redirected session root looked healthy: %+v", group)
			}
		}
	}
	var samples int
	if err := s.DB.QueryRowContext(ctx, "SELECT count(*) FROM storage_samples").Scan(&samples); err != nil || samples != 0 {
		t.Fatalf("partial read recorded as zeroes: %d, %v", samples, err)
	}
}

func TestMeasureArtifactPathHonorsCancellation(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	_, err := measureArtifactPath(ctx, t.TempDir())
	if !errors.Is(err, context.Canceled) {
		t.Fatalf("canceled artifact read: %v", err)
	}
}

func writeSizedFile(t *testing.T, path string, size int) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, make([]byte, size), 0o600); err != nil {
		t.Fatal(err)
	}
}
