package config

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"regexp"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

var ErrBudget = errors.New("invalid budget setting")
var budgetRunID = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9_.-]{0,255}$`)

func validBudgetRun(run string) bool { return run == "" || budgetRunID.MatchString(run) }

func (c Config) budgetPath(scope, run string) string {
	dir := filepath.Join(c.CityDir, ".gc", "bulletfarm", "budgets")
	if run != "" {
		return filepath.Join(dir, "runs", run+".json")
	}
	return filepath.Join(dir, scope+".json")
}

func (c Config) SaveBudget(change apigen.BudgetChange) error {
	if !change.Scope.Valid() || !validBudgetRun(change.Run) || (change.Run != "" && change.Scope != "run") {
		return fmt.Errorf("%w: choose run, day or witness, with a valid run identifier only for run scope", ErrBudget)
	}
	if c.CityDir == "" {
		return ErrNoCity
	}
	path := c.budgetPath(string(change.Scope), change.Run)
	if change.Inherit {
		if change.Run == "" || change.Limit != nil {
			return fmt.Errorf("%w: inherit requires a named run and no limit", ErrBudget)
		}
		if err := os.Remove(path); !errors.Is(err, os.ErrNotExist) {
			return err
		}
		return nil
	}
	// All operator surfaces, including JS, must be able to round-trip the value exactly.
	if change.Limit == nil || *change.Limit < 0 || *change.Limit > 9_007_199_254_740_991 {
		return fmt.Errorf("%w: supply a nonnegative, safely representable integer token limit", ErrBudget)
	}
	if err := c.SaveBudgetDatabase(); err != nil {
		return err
	}
	return writeJSONSetting(path, *change.Limit)
}

func (c Config) BudgetLimit(scope, run string) (int64, bool, error) {
	if !validBudgetRun(run) {
		return 0, false, fmt.Errorf("%w: invalid run identifier", ErrBudget)
	}
	if c.CityDir == "" {
		return 0, false, nil
	}
	path := c.budgetPath(scope, run)
	data, err := os.ReadFile(path)
	if errors.Is(err, os.ErrNotExist) {
		if run != "" {
			return c.BudgetLimit(scope, "")
		}
		return 0, false, nil
	}
	if err != nil {
		return 0, false, err
	}
	var limit *int64
	if err := json.Unmarshal(data, &limit); err != nil || limit == nil || *limit < 0 || *limit > 9_007_199_254_740_991 {
		return 0, false, fmt.Errorf("invalid token limit in %s", path)
	}
	return *limit, run != "", nil
}

// BudgetDatabase records the service's chosen database so the worker's local
// completion helper can share it even when -db overrides the city default.
func (c Config) BudgetDatabase() (string, error) {
	path := filepath.Join(c.CityDir, ".gc", "bulletfarm", "budgets", "database.json")
	data, err := os.ReadFile(path)
	if errors.Is(err, os.ErrNotExist) {
		if c.DBPath != "" {
			return c.DBPath, nil
		}
		return c.DefaultDBPath(), nil
	}
	if err != nil {
		return "", err
	}
	var db string
	if err := json.Unmarshal(data, &db); err != nil || !filepath.IsAbs(db) {
		return "", errors.New("invalid budget database path")
	}
	return db, nil
}

func (c Config) SaveBudgetDatabase() error {
	if c.DBPath == "" {
		return nil
	}
	path, err := filepath.Abs(c.DBPath)
	if err != nil {
		return err
	}
	return writeJSONSetting(filepath.Join(c.CityDir, ".gc", "bulletfarm", "budgets", "database.json"), path)
}

func (c Config) HasBudgets() bool {
	_, err := os.Stat(filepath.Join(c.CityDir, ".gc", "bulletfarm", "budgets"))
	return !errors.Is(err, os.ErrNotExist)
}
