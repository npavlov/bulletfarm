package server

import (
	"context"
	"errors"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
)

type databaseMaintenance interface {
	BackupPrivate(context.Context) (string, error)
	ResetDerived(context.Context) error
}

type worktreeMaintenance interface {
	ListStaleWorktrees(context.Context) ([]apigen.StaleWorktree, error)
	CleanStaleWorktrees(context.Context) error
}

// The API returns only a basename. Snapshots contain device registrations
// and remain outside the web server's embedded asset filesystem.
func (a *api) BackUpDatabase(ctx context.Context, _ apigen.BackUpDatabaseRequestObject) (apigen.BackUpDatabaseResponseObject, error) {
	db, ok := a.store.(databaseMaintenance)
	if !ok {
		return nil, errors.New("database maintenance unavailable")
	}
	name, err := db.BackupPrivate(ctx)
	if err != nil {
		return nil, err
	}
	return apigen.BackUpDatabase201JSONResponse{Filename: name}, nil
}

func (a *api) ResetDerivedHistory(ctx context.Context, _ apigen.ResetDerivedHistoryRequestObject) (apigen.ResetDerivedHistoryResponseObject, error) {
	db, ok := a.store.(databaseMaintenance)
	if !ok {
		return nil, errors.New("database maintenance unavailable")
	}
	return apigen.ResetDerivedHistory204Response{}, db.ResetDerived(ctx)
}

func (a *api) ListStaleWorktrees(ctx context.Context, _ apigen.ListStaleWorktreesRequestObject) (apigen.ListStaleWorktreesResponseObject, error) {
	trees, ok := a.source.(worktreeMaintenance)
	if !ok {
		return nil, errors.New("worktree maintenance unavailable")
	}
	rows, err := trees.ListStaleWorktrees(ctx)
	if up, ok := upstream(err); ok {
		return apigen.ListStaleWorktrees502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(up)}, nil
	}
	return apigen.ListStaleWorktrees200JSONResponse{Worktrees: rows}, err
}

func (a *api) CleanStaleWorktrees(ctx context.Context, _ apigen.CleanStaleWorktreesRequestObject) (apigen.CleanStaleWorktreesResponseObject, error) {
	trees, ok := a.source.(worktreeMaintenance)
	if !ok {
		return nil, errors.New("worktree maintenance unavailable")
	}
	err := trees.CleanStaleWorktrees(ctx)
	if errors.Is(err, livestate.ErrWorktreesKept) {
		return apigen.CleanStaleWorktrees409JSONResponse(actionProblem("worktrees_kept", err)), nil
	}
	if up, ok := upstream(err); ok {
		return apigen.CleanStaleWorktrees502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(up)}, nil
	}
	return apigen.CleanStaleWorktrees204Response{}, err
}
