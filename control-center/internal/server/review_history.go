package server

import (
	"context"
	"errors"
	"fmt"
	"net/url"
	"regexp"
	"strings"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/store"
)

type ReviewHistoryReader interface {
	ReviewHistory(context.Context, string, int, int, ...apigen.ModelPrice) ([]store.ReviewHistoryEntry, error)
}

var reviewOrderName = regexp.MustCompile(`^review-[a-z0-9]([a-z0-9-]{0,55}[a-z0-9])?$`)

var reviewHost = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9.-]*(:[0-9]+)?$`)

func changeLink(r store.ReviewHistoryEntry) string {
	host := r.Host
	var path string
	switch r.Forge {
	case "github":
		path = "pull"
	case "gitlab":
		path = "-/merge_requests"
	default:
		return ""
	}
	if host == "" {
		host = r.Forge + ".com"
	}
	if !reviewHost.MatchString(host) || r.ChangeNumber < 1 || r.Repository == "" {
		return ""
	}
	for _, part := range strings.Split(r.Repository, "/") {
		if part == "" || part == "." || part == ".." {
			return ""
		}
	}
	u := url.URL{Scheme: "https", Host: host, Path: fmt.Sprintf("/%s/%s/%d", r.Repository, path, r.ChangeNumber)}
	return u.String()
}

func (a *api) ListReviewHistory(ctx context.Context, req apigen.ListReviewHistoryRequestObject) (apigen.ListReviewHistoryResponseObject, error) {
	limit := 50
	if req.Params.Limit != nil {
		limit = *req.Params.Limit
	}
	offset := 0
	if req.Params.Offset != nil {
		offset = *req.Params.Offset
	}
	if limit < 1 || limit > 100 || offset < 0 {
		return apigen.ListReviewHistory400JSONResponse{Error: "bad_request", Message: "Use a limit from 1 to 100 and a nonnegative offset."}, nil
	}
	if req.Params.Order != "" && !reviewOrderName.MatchString(req.Params.Order) {
		return apigen.ListReviewHistory400JSONResponse{Error: "bad_request", Message: "Name a Code Review automation such as review-widgets."}, nil
	}
	history, ok := a.store.(ReviewHistoryReader)
	if !ok {
		return nil, errors.New("review history unavailable")
	}
	rates, err := a.network.Prices()
	if err != nil {
		return nil, err
	}
	rows, err := history.ReviewHistory(ctx, req.Params.Order, limit+1, offset, rates...)
	if err != nil {
		return nil, err
	}
	more := len(rows) > limit
	if more {
		rows = rows[:limit]
	}
	reviews := make([]apigen.ReviewHistoryEntry, 0, len(rows))
	for _, r := range rows {
		reviews = append(reviews, apigen.ReviewHistoryEntry{Id: r.ID, OrderName: r.OrderName, Forge: r.Forge, Repository: r.Repository, ChangeNumber: r.ChangeNumber, Url: changeLink(r),
			ReviewedAt: r.ReviewedAt, Verdict: r.Verdict, FindingsCount: r.FindingsCount, Posted: r.Posted, Lanes: r.Lanes, Tokens: r.Tokens, CostMicrousd: r.CostMicrousd})
	}
	return apigen.ListReviewHistory200JSONResponse{Reviews: reviews, HasMore: more}, nil
}
