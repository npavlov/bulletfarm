package store

import (
	"context"
	"database/sql"
	"errors"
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
