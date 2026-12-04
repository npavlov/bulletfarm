// Package budget evaluates token limits against recorded usage.
package budget

import (
	"context"
	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/config"
	"time"
)

type Usage interface {
	BudgetUsage(context.Context, string, time.Time) (int64, int64, int64, error)
}

func Meters(ctx context.Context, usage Usage, cfg config.Config, run string) ([]apigen.BudgetMeter, error) {
	r, d, w, err := usage.BudgetUsage(ctx, run, time.Now())
	if err != nil {
		return nil, err
	}
	meters := []apigen.BudgetMeter{{Scope: "run", Run: run, Used: r}, {Scope: "day", Used: d}, {Scope: "witness", Used: w}}
	for i := range meters {
		m := &meters[i]
		m.Limit, m.Override, err = cfg.BudgetLimit(string(m.Scope), m.Run)
		if err != nil {
			return nil, err
		}
		switch {
		case m.Limit == 0:
			m.Status = "unlimited"
		case m.Used >= m.Limit:
			m.Status = "exhausted"
		case m.Used >= m.Limit-m.Limit/5:
			m.Status = "warning"
		default:
			m.Status = "ok"
		}
	}
	return meters, nil
}
