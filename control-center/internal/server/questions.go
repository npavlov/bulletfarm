package server

import (
	"context"
	"errors"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/livestate"
)

type questionSource interface {
	RunQuestions(context.Context, string, *apigen.QuestionAnswers, string) (apigen.RunQuestions, error)
	CorrectRun(context.Context, string, apigen.RunCorrection, string) (apigen.RunQuestions, error)
}

// operatorName is who the run records for an answer or a correction from here.
const operatorName = "the operator (panel or MCP)"

func (a *api) questions(ctx context.Context, run string, answers *apigen.QuestionAnswers) (apigen.RunQuestions, error) {
	source, ok := a.source.(questionSource)
	if !ok {
		return apigen.RunQuestions{}, errors.New("questions service unavailable")
	}
	return source.RunQuestions(ctx, run, answers, operatorName)
}

func (a *api) GetRunQuestions(ctx context.Context, req apigen.GetRunQuestionsRequestObject) (apigen.GetRunQuestionsResponseObject, error) {
	out, err := a.questions(ctx, req.RunId, nil)
	if errors.Is(err, livestate.ErrDesignAction) {
		return apigen.GetRunQuestions400JSONResponse(actionProblem("questions_rejected", err)), nil
	}
	if errors.Is(err, livestate.ErrNotFound) {
		return apigen.GetRunQuestions404JSONResponse(noSuchRun(req.RunId)), nil
	}
	if up, ok := upstream(err); ok {
		return apigen.GetRunQuestions502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(up)}, nil
	}
	return apigen.GetRunQuestions200JSONResponse(out), err
}

func (a *api) AnswerRunQuestions(ctx context.Context, req apigen.AnswerRunQuestionsRequestObject) (apigen.AnswerRunQuestionsResponseObject, error) {
	if req.Body == nil {
		return apigen.AnswerRunQuestions400JSONResponse{Error: "bad_request", Message: "Answers are required."}, nil
	}
	out, err := a.questions(ctx, req.RunId, (*apigen.QuestionAnswers)(req.Body))
	if errors.Is(err, livestate.ErrDesignAction) {
		return apigen.AnswerRunQuestions400JSONResponse(actionProblem("questions_rejected", err)), nil
	}
	if up, ok := upstream(err); ok {
		return apigen.AnswerRunQuestions502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(up)}, nil
	}
	return apigen.AnswerRunQuestions200JSONResponse(out), err
}

func (a *api) CorrectRun(ctx context.Context, req apigen.CorrectRunRequestObject) (apigen.CorrectRunResponseObject, error) {
	if req.Body == nil {
		return apigen.CorrectRun400JSONResponse{Error: "bad_request", Message: "A correction is required."}, nil
	}
	source, ok := a.source.(questionSource)
	if !ok {
		return nil, errors.New("questions service unavailable")
	}
	out, err := source.CorrectRun(ctx, req.RunId, *req.Body, operatorName)
	if errors.Is(err, livestate.ErrDesignAction) {
		return apigen.CorrectRun400JSONResponse(actionProblem("correction_rejected", err)), nil
	}
	if up, ok := upstream(err); ok {
		return apigen.CorrectRun502JSONResponse{UpstreamErrorJSONResponse: apigen.UpstreamErrorJSONResponse(up)}, nil
	}
	return apigen.CorrectRun200JSONResponse(out), err
}
