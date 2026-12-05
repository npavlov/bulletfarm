package store

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"sort"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

const (
	storageSampleInterval  = time.Hour
	storageSampleRetention = 30 * 24 * time.Hour
	storageSampleLimit     = 2048
)

type storageSample struct {
	at       time.Time
	database int64
	runtime  int64
	sessions int64
	log      int64
	backups  int64
}

type artifactMeasurement struct {
	bytes      int64
	files      int64
	lastChange time.Time
}

// StorageHealth reads local storage without treating gc or beads data as
// SQLite state. Hourly samples are derived observations; unavailable reads are
// never recorded as zero-sized artifacts.
func (s *Store) StorageHealth(ctx context.Context, cityDir, logPath string) apigen.StorageHealth {
	now := time.Now().UTC()
	h := apigen.StorageHealth{
		Status:    apigen.StorageOK,
		CheckedAt: now,
		Database: apigen.DatabaseStorage{
			Status:        apigen.StorageOK,
			ObjectsStatus: apigen.ObjectsOK,
			Objects:       []apigen.DatabaseObject{},
		},
		Artifacts: apigen.ArtifactStorage{Status: apigen.StorageOK, Groups: []apigen.ArtifactGroup{}},
		Maintenance: apigen.MaintenanceState{
			HistoryRetention: "Derived history is retained until an operator resets it.",
			SampleRetention:  "Hourly storage samples are retained for 30 days.",
			LogRotation:      "Not configured; the service log is truncated manually.",
		},
	}

	s.readDatabaseStorage(ctx, &h)
	h.Artifacts.Groups = []apigen.ArtifactGroup{
		measureArtifact(ctx, "runtime", "Runtime artifacts", ".gc/bulletfarm", filepath.Join(cityDir, ".gc", "bulletfarm")),
		measureArtifact(ctx, "sessions", "Session artifacts", ".gc/sessions", filepath.Join(cityDir, ".gc", "sessions")),
		measureArtifact(ctx, "service-log", "Service log", filepath.Base(logPath), logPath),
		measureArtifact(ctx, "backups", "Database backups", "backups", filepath.Join(filepath.Dir(s.Path), "backups")),
	}
	for _, group := range h.Artifacts.Groups {
		if group.Status == apigen.ArtifactUnavailable {
			h.Artifacts.Status = apigen.StorageDegraded
		}
		if group.Id == "backups" && group.Status == apigen.ArtifactOK {
			h.Maintenance.BackupCount = group.Files
			h.Maintenance.BackupsBytes = group.SizeBytes
			if measurement, err := measureArtifactPath(ctx, filepath.Join(filepath.Dir(s.Path), "backups")); err == nil && !measurement.lastChange.IsZero() {
				lastBackup := measurement.lastChange.UTC()
				h.Maintenance.LastBackupAt = &lastBackup
			}
		}
	}

	samples, samplingDetail := s.recordStorageSample(ctx, now, &h)
	h.Database.Growth = growthFor(samples, len(samples), samplingDetail, func(sample storageSample) int64 { return sample.database })
	for i := range h.Artifacts.Groups {
		group := &h.Artifacts.Groups[i]
		group.Growth = growthFor(samples, len(samples), samplingDetail, func(sample storageSample) int64 {
			switch group.Id {
			case "runtime":
				return sample.runtime
			case "sessions":
				return sample.sessions
			case "service-log":
				return sample.log
			default:
				return sample.backups
			}
		})
	}
	if samplingDetail != "" && h.Database.Growth.Available == false && len(samples) > 0 {
		h.Database.Growth.Detail = samplingDetail
	}

	if h.Database.Status == apigen.StorageUnavailable && h.Artifacts.Status == apigen.StorageDegraded {
		h.Status = apigen.StorageUnavailable
	} else if h.Database.Status != apigen.StorageOK || h.Artifacts.Status != apigen.StorageOK || samplingDetail != "" {
		h.Status = apigen.StorageDegraded
	}
	return h
}

func (s *Store) readDatabaseStorage(ctx context.Context, h *apigen.StorageHealth) {
	main, err := fileSize(s.Path, false)
	if err != nil {
		h.Database.Status = apigen.StorageUnavailable
		h.Database.Detail = "Database file size is unavailable: " + err.Error()
		return
	}
	wal, err := fileSize(s.Path+"-wal", true)
	if err != nil {
		h.Database.Status = apigen.StorageDegraded
		h.Database.Detail = "Database WAL size is unavailable: " + err.Error()
	}
	h.Database.MainBytes = main
	h.Database.WalBytes = wal
	h.Database.SizeBytes = main + wal

	if err := s.DB.QueryRowContext(ctx, "PRAGMA journal_mode").Scan(&h.Database.JournalMode); err != nil {
		h.Database.Status = apigen.StorageUnavailable
		h.Database.Detail = "Database metadata is unavailable: " + err.Error()
		return
	}
	version, err := SchemaVersion(ctx, s.DB)
	if err != nil {
		h.Database.Status = apigen.StorageUnavailable
		h.Database.Detail = "Database schema version is unavailable: " + err.Error()
		return
	}
	h.Database.SchemaVersion = version

	kinds := map[string]string{}
	rows, err := s.DB.QueryContext(ctx, "SELECT name, type FROM sqlite_master WHERE type IN ('table', 'index')")
	if err != nil {
		h.Database.ObjectsStatus = apigen.ObjectsUnavailable
		h.Database.ObjectsDetail = "Table and index names are unavailable: " + err.Error()
	} else {
		for rows.Next() {
			var name, kind string
			if err := rows.Scan(&name, &kind); err != nil {
				h.Database.ObjectsStatus = apigen.ObjectsUnavailable
				h.Database.ObjectsDetail = "Table and index names are unreadable: " + err.Error()
				break
			}
			kinds[name] = kind
		}
		if err := rows.Close(); err != nil && h.Database.ObjectsDetail == "" {
			h.Database.ObjectsStatus = apigen.ObjectsUnavailable
			h.Database.ObjectsDetail = "Table and index names are unreadable: " + err.Error()
		}
	}

	objects, err := s.databaseObjects(ctx, kinds)
	if err != nil {
		h.Database.ObjectsStatus = apigen.ObjectsUnavailable
		h.Database.ObjectsDetail = "SQLite dbstat is unavailable for this database: " + err.Error()
	} else {
		h.Database.Objects = objects
	}
	if h.Database.ObjectsStatus == apigen.ObjectsUnavailable && h.Database.Status == apigen.StorageOK {
		h.Database.Status = apigen.StorageDegraded
	}
}

func (s *Store) databaseObjects(ctx context.Context, kinds map[string]string) ([]apigen.DatabaseObject, error) {
	rows, err := s.DB.QueryContext(ctx, "SELECT name, sum(pgsize) FROM dbstat WHERE aggregate = TRUE GROUP BY name")
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	objects := []apigen.DatabaseObject{}
	for rows.Next() {
		var object apigen.DatabaseObject
		if err := rows.Scan(&object.Name, &object.SizeBytes); err != nil {
			return nil, err
		}
		object.Kind = apigen.DatabaseObjectKind(kinds[object.Name])
		if object.Kind == "" {
			object.Kind = apigen.DatabaseOther
		}
		objects = append(objects, object)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	sort.Slice(objects, func(i, j int) bool {
		if objects[i].SizeBytes == objects[j].SizeBytes {
			return objects[i].Name < objects[j].Name
		}
		return objects[i].SizeBytes > objects[j].SizeBytes
	})
	return objects, nil
}

func measureArtifact(ctx context.Context, id, label, location, path string) apigen.ArtifactGroup {
	group := apigen.ArtifactGroup{Id: apigen.ArtifactGroupId(id), Label: label, Location: location, Status: apigen.ArtifactOK}
	if path == "" || path == "." {
		group.Status = apigen.ArtifactUnavailable
		group.Detail = "The host path is not configured for this run."
		return group
	}
	measurement, err := measureArtifactPath(ctx, path)
	if err != nil {
		group.Status = apigen.ArtifactUnavailable
		group.Detail = err.Error()
		return group
	}
	group.SizeBytes = measurement.bytes
	group.Files = measurement.files
	return group
}

func measureArtifactPath(ctx context.Context, path string) (artifactMeasurement, error) {
	var measurement artifactMeasurement
	if err := ctx.Err(); err != nil {
		return measurement, err
	}
	info, err := os.Lstat(path)
	if errors.Is(err, fs.ErrNotExist) {
		return measurement, nil
	}
	if err != nil {
		return measurement, err
	}
	if info.Mode()&os.ModeSymlink != 0 {
		return measurement, errors.New("symbolic-link storage roots are not measured")
	}
	if info.Mode().IsRegular() {
		measurement.bytes = info.Size()
		measurement.files = 1
		measurement.lastChange = info.ModTime()
		return measurement, nil
	}
	if !info.IsDir() {
		return measurement, errors.New("storage root is not a regular file or directory")
	}
	err = filepath.WalkDir(path, func(_ string, entry fs.DirEntry, walkErr error) error {
		if err := ctx.Err(); err != nil {
			return err
		}
		if walkErr != nil {
			return walkErr
		}
		if entry.Type()&os.ModeSymlink != 0 {
			if entry.IsDir() {
				return filepath.SkipDir
			}
			return nil
		}
		if !entry.Type().IsRegular() {
			return nil
		}
		info, err := entry.Info()
		if err != nil {
			return err
		}
		measurement.bytes += info.Size()
		measurement.files++
		if info.ModTime().After(measurement.lastChange) {
			measurement.lastChange = info.ModTime()
		}
		return nil
	})
	return measurement, err
}

func fileSize(path string, missingOK bool) (int64, error) {
	info, err := os.Stat(path)
	if missingOK && errors.Is(err, fs.ErrNotExist) {
		return 0, nil
	}
	if err != nil {
		return 0, err
	}
	if !info.Mode().IsRegular() {
		return 0, fmt.Errorf("%s is not a regular file", path)
	}
	return info.Size(), nil
}

func (s *Store) recordStorageSample(ctx context.Context, now time.Time, h *apigen.StorageHealth) ([]storageSample, string) {
	if h.Database.Status == apigen.StorageUnavailable || h.Artifacts.Status != apigen.StorageOK {
		samples, err := s.readStorageSamples(ctx)
		if err != nil {
			return nil, "Storage growth samples are unavailable: " + err.Error()
		}
		return samples, "The current partial read was not recorded as a storage sample."
	}

	tx, err := s.DB.BeginTx(ctx, nil)
	if err != nil {
		return nil, "Storage growth sampling is unavailable: " + err.Error()
	}
	defer tx.Rollback()
	var latestText string
	err = tx.QueryRowContext(ctx, "SELECT sampled_at FROM storage_samples ORDER BY sampled_at DESC LIMIT 1").Scan(&latestText)
	if err != nil && !errors.Is(err, sql.ErrNoRows) {
		return nil, "Storage growth sampling is unavailable: " + err.Error()
	}
	latest, parseErr := time.Parse(time.RFC3339, latestText)
	if latestText != "" && parseErr != nil {
		return nil, "Storage growth contains an unreadable sample timestamp."
	}
	if errors.Is(err, sql.ErrNoRows) || now.Sub(latest) >= storageSampleInterval {
		values := map[string]int64{}
		for _, group := range h.Artifacts.Groups {
			values[string(group.Id)] = group.SizeBytes
		}
		if _, err := tx.ExecContext(ctx, `INSERT OR REPLACE INTO storage_samples
			(sampled_at, database_bytes, runtime_bytes, session_bytes, log_bytes, backup_bytes)
			VALUES (?, ?, ?, ?, ?, ?)`, now.Format(time.RFC3339), h.Database.SizeBytes,
			values["runtime"], values["sessions"], values["service-log"], values["backups"]); err != nil {
			return nil, "Storage growth sampling is unavailable: " + err.Error()
		}
		cutoff := now.Add(-storageSampleRetention).Format(time.RFC3339)
		if _, err := tx.ExecContext(ctx, "DELETE FROM storage_samples WHERE sampled_at < ?", cutoff); err != nil {
			return nil, "Storage sample retention failed: " + err.Error()
		}
		if _, err := tx.ExecContext(ctx, `DELETE FROM storage_samples WHERE sampled_at NOT IN
			(SELECT sampled_at FROM storage_samples ORDER BY sampled_at DESC LIMIT ?)`, storageSampleLimit); err != nil {
			return nil, "Storage sample retention failed: " + err.Error()
		}
		if err := tx.Commit(); err != nil {
			return nil, "Storage growth sampling is unavailable: " + err.Error()
		}
	} else {
		_ = tx.Rollback()
	}

	rows, err := s.readStorageSamples(ctx)
	if err != nil {
		return nil, "Storage growth samples are unavailable: " + err.Error()
	}
	return rows, ""
}

func (s *Store) readStorageSamples(ctx context.Context) ([]storageSample, error) {
	rows, err := s.DB.QueryContext(ctx, `SELECT sampled_at, database_bytes, runtime_bytes,
		session_bytes, log_bytes, backup_bytes FROM storage_samples ORDER BY sampled_at`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	samples := []storageSample{}
	for rows.Next() {
		var sample storageSample
		var timestamp string
		if err := rows.Scan(&timestamp, &sample.database, &sample.runtime, &sample.sessions, &sample.log, &sample.backups); err != nil {
			return nil, err
		}
		sample.at, err = time.Parse(time.RFC3339, timestamp)
		if err != nil {
			return nil, err
		}
		samples = append(samples, sample)
	}
	return samples, rows.Err()
}

func growthFor(samples []storageSample, count int, samplingDetail string, value func(storageSample) int64) apigen.StorageGrowth {
	growth := apigen.StorageGrowth{Samples: count}
	if len(samples) < 2 {
		if samplingDetail != "" {
			growth.Detail = samplingDetail
		} else if len(samples) == 1 {
			growth.Detail = "One hourly sample is recorded; growth appears after the next sample."
		} else {
			growth.Detail = "No storage samples are available yet."
		}
		return growth
	}
	first, last := samples[0], samples[len(samples)-1]
	if !last.at.After(first.at) {
		growth.Detail = "Growth needs samples at two different times."
		return growth
	}
	delta := value(last) - value(first)
	growth.Available = true
	from, to := first.at, last.at
	growth.From = &from
	growth.To = &to
	growth.DeltaBytes = &delta
	growth.Detail = "Measured between the oldest retained sample and the latest sample."
	return growth
}
