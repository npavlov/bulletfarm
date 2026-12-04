package store

import (
	"context"
	"database/sql"
	"errors"
	"time"
)

// UseDevice checks revocation and updates the last seen time in one statement.
func (s *Store) UseDevice(ctx context.Context, digest []byte) (string, error) {
	var id string
	err := s.DB.QueryRowContext(ctx, `UPDATE devices
		SET last_seen_at = strftime('%Y-%m-%dT%H:%M:%fZ','now')
		WHERE token_hash = ? AND revoked_at IS NULL RETURNING id`, digest).Scan(&id)
	if errors.Is(err, sql.ErrNoRows) {
		return "", nil
	}
	return id, err
}

func (s *Store) RegisterDevice(ctx context.Context, id, name string, digest []byte, paired time.Time) error {
	_, err := s.DB.ExecContext(ctx, `INSERT INTO devices(id,name,token_hash,paired_at) VALUES(?,?,?,?)`,
		id, name, digest, paired.UTC().Format(time.RFC3339Nano))
	return err
}

// PairedDevice contains the public fields of a device registration.
type PairedDevice struct {
	ID       string
	Name     string
	PairedAt string
	LastSeen string
}

func (s *Store) Devices(ctx context.Context) ([]PairedDevice, error) {
	rows, err := s.DB.QueryContext(ctx, `SELECT id,name,paired_at,coalesce(last_seen_at,'') FROM devices
		WHERE revoked_at IS NULL ORDER BY paired_at DESC,id`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []PairedDevice
	for rows.Next() {
		var d PairedDevice
		if err := rows.Scan(&d.ID, &d.Name, &d.PairedAt, &d.LastSeen); err != nil {
			return nil, err
		}
		out = append(out, d)
	}
	return out, rows.Err()
}

// RevokeDevice persists revocation before returning the digest used to cancel
// the device's open requests. A repeated revocation returns the same digest.
func (s *Store) RevokeDevice(ctx context.Context, id string) ([]byte, error) {
	var digest []byte
	err := s.DB.QueryRowContext(ctx, `UPDATE devices SET revoked_at =
		coalesce(revoked_at,strftime('%Y-%m-%dT%H:%M:%fZ','now'))
		WHERE id=? RETURNING token_hash`, id).Scan(&digest)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil
	}
	return digest, err
}
