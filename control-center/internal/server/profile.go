package server

import (
	"context"
	"errors"
	"strings"
	"unicode"
	"unicode/utf8"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
)

type profileSource interface {
	ProjectProfile(ctx context.Context, action, content, digest string) (apigen.ProjectProfile, error)
}

// profileAction runs one profile verb and sorts its failure: a refusal by
// the pack (invalid, stale, unverified, already running) is the operator's
// to fix; anything else is Gas City failing.
func (a *api) profileAction(ctx context.Context, action, content, digest string) (apigen.ProjectProfile, *apigen.Error, error) {
	source, ok := a.source.(profileSource)
	if !ok {
		return apigen.ProjectProfile{}, nil, errors.New("project profile service unavailable")
	}
	state, err := source.ProjectProfile(ctx, action, content, digest)
	if errors.Is(err, livestate.ErrProfileAction) {
		return state, &apigen.Error{Error: "profile_rejected", Message: refusalSentence(err)}, nil
	}
	if up, ok := upstream(err); ok {
		return state, &up, nil
	}
	return state, nil, err
}

// refusalSentence turns "profile action rejected: rig revision changed since
// verification" into "Rig revision changed since verification."
func refusalSentence(err error) string {
	text := strings.TrimPrefix(err.Error(), livestate.ErrProfileAction.Error()+": ")
	first, size := utf8.DecodeRuneInString(text)
	text = string(unicode.ToUpper(first)) + text[size:]
	if !strings.HasSuffix(text, ".") {
		text += "."
	}
	return text
}

func (a *api) GetProjectProfile(ctx context.Context, _ apigen.GetProjectProfileRequestObject) (apigen.GetProjectProfileResponseObject, error) {
	state, problem, err := a.profileAction(ctx, "show", "", "")
	if problem != nil {
		return apigen.GetProjectProfile502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(*problem)}, nil
	}
	return apigen.GetProjectProfile200JSONResponse(state), err
}

func (a *api) EditProjectProfile(ctx context.Context, req apigen.EditProjectProfileRequestObject) (apigen.EditProjectProfileResponseObject, error) {
	if req.Body == nil {
		return apigen.EditProjectProfile400JSONResponse{Error: "bad_request", Message: "Request body is required."}, nil
	}
	state, problem, err := a.profileAction(ctx, "edit", req.Body.Content, req.Body.Sha256)
	if problem != nil && problem.Error == "profile_rejected" {
		return apigen.EditProjectProfile400JSONResponse(*problem), nil
	}
	if problem != nil {
		return apigen.EditProjectProfile502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(*problem)}, nil
	}
	return apigen.EditProjectProfile200JSONResponse(state), err
}

func (a *api) VerifyProjectProfile(ctx context.Context, _ apigen.VerifyProjectProfileRequestObject) (apigen.VerifyProjectProfileResponseObject, error) {
	state, problem, err := a.profileAction(ctx, "verify", "", "")
	if problem != nil && problem.Error == "profile_rejected" {
		return apigen.VerifyProjectProfile400JSONResponse(*problem), nil
	}
	if problem != nil {
		return apigen.VerifyProjectProfile502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(*problem)}, nil
	}
	return apigen.VerifyProjectProfile202JSONResponse(state), err
}

func (a *api) ApproveProjectProfile(ctx context.Context, req apigen.ApproveProjectProfileRequestObject) (apigen.ApproveProjectProfileResponseObject, error) {
	if req.Body == nil {
		return apigen.ApproveProjectProfile400JSONResponse{Error: "bad_request", Message: "Request body is required."}, nil
	}
	state, problem, err := a.profileAction(ctx, "approve", "", req.Body.Sha256)
	if problem != nil && problem.Error == "profile_rejected" {
		return apigen.ApproveProjectProfile400JSONResponse(*problem), nil
	}
	if problem != nil {
		return apigen.ApproveProjectProfile502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(*problem)}, nil
	}
	return apigen.ApproveProjectProfile200JSONResponse(state), err
}

func (a *api) DiscoverProjectProfile(ctx context.Context, _ apigen.DiscoverProjectProfileRequestObject) (apigen.DiscoverProjectProfileResponseObject, error) {
	state, problem, err := a.profileAction(ctx, "discover", "", "")
	if problem != nil && problem.Error == "profile_rejected" {
		return apigen.DiscoverProjectProfile400JSONResponse(*problem), nil
	}
	if problem != nil {
		return apigen.DiscoverProjectProfile502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(*problem)}, nil
	}
	return apigen.DiscoverProjectProfile202JSONResponse(state), err
}
