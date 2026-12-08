package store

import (
	"context"
	"os"
	"path/filepath"
	"testing"
)

func TestBackupAndResetPreserveDeviceRegistrations(t *testing.T) {
	ctx := context.Background()
	s := openTemp(t)
	for _, stmt := range []string{
		"INSERT INTO runs(id) VALUES('run')",
		"INSERT INTO units(id,run_id) VALUES('unit','run')",
		"INSERT INTO devices(id,token_hash,paired_at) VALUES('device',x'1234','2026-01-01')",
		"INSERT INTO reviews(id) VALUES('review')",
		"INSERT INTO token_usage(session_id,source_ref,occurred_at) VALUES('s','m','2026-01-01')",
		"INSERT INTO usage_transcripts(session_id,path,size,modified_at,final,imported_at) VALUES('s','/t.jsonl',1,'2026-01-01',1,'2026-01-01')",
	} {
		if _, err := s.DB.Exec(stmt); err != nil {
			t.Fatal(err)
		}
	}
	dest := filepath.Join(t.TempDir(), "backup.db")
	if err := s.Backup(ctx, dest); err != nil {
		t.Fatal(err)
	}
	if err := s.Backup(ctx, dest); !os.IsExist(err) {
		t.Fatalf("overwriting backup: %v", err)
	}
	if info, err := os.Stat(dest); err != nil || info.Mode().Perm() != 0600 {
		t.Fatalf("backup permissions: %v %v", info, err)
	}
	if err := s.ResetDerived(ctx); err != nil {
		t.Fatal(err)
	}
	copy, err := Open(ctx, dest)
	if err != nil {
		t.Fatal(err)
	}
	defer copy.Close()
	for _, table := range []string{"runs", "units", "devices", "reviews", "token_usage", "usage_transcripts"} {
		for _, st := range []*Store{s, copy} {
			want := 0
			if st == copy || table == "devices" {
				want = 1
			}
			var n int
			if err := st.DB.QueryRow("SELECT count(*) FROM " + table).Scan(&n); err != nil || n != want {
				t.Errorf("%s in %s = %d, want %d: %v", table, st.Path, n, want, err)
			}
		}
	}
}

func TestPrivateBackupRejectsDirectorySymlink(t *testing.T) {
	s := openTemp(t)
	elsewhere := t.TempDir()
	if err := os.Symlink(elsewhere, filepath.Join(filepath.Dir(s.Path), "backups")); err != nil {
		t.Fatal(err)
	}
	if _, err := s.BackupPrivate(context.Background()); err == nil {
		t.Fatal("accepted a redirected backup directory")
	}
	files, err := os.ReadDir(elsewhere)
	if err != nil || len(files) != 0 {
		t.Fatalf("unexpected external files: %v %v", files, err)
	}
}
