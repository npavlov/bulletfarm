package store

import (
	"context"
	"fmt"
	"path/filepath"
	"strings"
	"testing"
	"testing/fstest"
)

func openTemp(t *testing.T) *Store {
	t.Helper()
	s, err := Open(context.Background(), filepath.Join(t.TempDir(), "city", DefaultRelPath))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = s.Close() })
	return s
}

func TestOpenAppliesSchemaInWAL(t *testing.T) {
	ctx := context.Background()
	s := openTemp(t)
	mode, err := s.JournalMode(ctx)
	if err != nil || mode != "wal" {
		t.Fatalf("journal mode %q, %v", mode, err)
	}
	for _, table := range []string{"runs", "units", "token_usage", "reviews", "devices"} {
		var n int
		if err := s.DB.QueryRowContext(ctx, `SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name=?`, table).Scan(&n); err != nil || n != 1 {
			t.Errorf("table %s missing (n=%d, err=%v)", table, n, err)
		}
	}
	v, err := SchemaVersion(ctx, s.DB)
	migrations, loadErr := LoadMigrations(migrationFS)
	want := migrations[len(migrations)-1].Version
	if err != nil || loadErr != nil || v != want {
		t.Fatalf("schema version %d, want %d: %v %v", v, want, err, loadErr)
	}
}

func TestReopenIsIdempotent(t *testing.T) {
	ctx := context.Background()
	path := filepath.Join(t.TempDir(), "cc.db")
	s, err := Open(ctx, path)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := s.DB.ExecContext(ctx, `INSERT INTO runs(id, title) VALUES ('bf-1', 'kept')`); err != nil {
		t.Fatal(err)
	}
	_ = s.Close()
	s, err = Open(ctx, path)
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	var title string
	if err := s.DB.QueryRowContext(ctx, `SELECT title FROM runs WHERE id='bf-1'`).Scan(&title); err != nil || title != "kept" {
		t.Fatalf("title %q, %v", title, err)
	}
	var applied int
	_ = s.DB.QueryRowContext(ctx, `SELECT COUNT(*) FROM schema_migrations`).Scan(&applied)
	migrations, err := LoadMigrations(migrationFS)
	if err != nil || applied != len(migrations) {
		t.Fatalf("migrations recorded %d times, want %d: %v", applied, len(migrations), err)
	}
}

func TestForeignKeysEnforced(t *testing.T) {
	s := openTemp(t)
	_, err := s.DB.ExecContext(context.Background(), `INSERT INTO units(id, run_id) VALUES ('u1', 'missing-run')`)
	if err == nil {
		t.Fatal("unit without run accepted; foreign keys are off")
	}
}

func TestTokenUsageDeduplicatesBySource(t *testing.T) {
	ctx := context.Background()
	s := openTemp(t)
	ins := `INSERT INTO token_usage(session_id, source_ref, model, input_tokens, occurred_at)
	        VALUES ('sess-1', 'msg-1', 'strong', 10, '2026-01-01T00:00:00Z')`
	if _, err := s.DB.ExecContext(ctx, ins); err != nil {
		t.Fatal(err)
	}
	if _, err := s.DB.ExecContext(ctx, ins); err == nil {
		t.Fatal("duplicate usage record accepted")
	}
}

func TestFailedMigrationRollsBack(t *testing.T) {
	ctx := context.Background()
	s := openTemp(t)
	current, err := SchemaVersion(ctx, s.DB)
	if err != nil {
		t.Fatal(err)
	}
	name := fmt.Sprintf("%04d_half", current+1)
	bad := fstest.MapFS{
		"migrations/0001_initial.sql":  {Data: []byte("SELECT 1;")},
		"migrations/0002_existing.sql": {Data: []byte("SELECT 1;")},
		"migrations/" + name + ".sql":  {Data: []byte("CREATE TABLE half_done(x); THIS IS NOT SQL;")},
	}
	if err := Migrate(ctx, s.DB, bad); err == nil || !strings.Contains(err.Error(), name) {
		t.Fatalf("want error naming %s, got %v", name, err)
	}
	var n int
	_ = s.DB.QueryRowContext(ctx, `SELECT COUNT(*) FROM sqlite_master WHERE name='half_done'`).Scan(&n)
	if n != 0 {
		t.Fatal("partial migration left a table behind")
	}
	if v, _ := SchemaVersion(ctx, s.DB); v != current {
		t.Fatalf("schema version moved to %d", v)
	}
}

func TestNewerDatabaseRefused(t *testing.T) {
	ctx := context.Background()
	s := openTemp(t)
	if _, err := s.DB.ExecContext(ctx, `INSERT INTO schema_migrations(version, name) VALUES (99, 'future')`); err != nil {
		t.Fatal(err)
	}
	if err := Migrate(ctx, s.DB, migrationFS); err == nil || !strings.Contains(err.Error(), "newer") {
		t.Fatalf("want refusal, got %v", err)
	}
}

func TestLoadMigrationsValidatesNames(t *testing.T) {
	for name, fsys := range map[string]fstest.MapFS{
		"no number": {"migrations/initial.sql": {Data: []byte("")}},
		"duplicate": {
			"migrations/0001_a.sql": {Data: []byte("")},
			"migrations/1_b.sql":    {Data: []byte("")},
		},
	} {
		if _, err := LoadMigrations(fsys); err == nil {
			t.Errorf("%s: accepted", name)
		}
	}
	migs, err := LoadMigrations(fstest.MapFS{
		"migrations/0002_b.sql": {Data: []byte("")},
		"migrations/0001_a.sql": {Data: []byte("")},
		"migrations/README.txt": {Data: []byte("")},
	})
	if err != nil || len(migs) != 2 || migs[0].Version != 1 || migs[1].Name != "b" {
		t.Fatalf("migs=%+v err=%v", migs, err)
	}
}
