package config

import (
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"unicode"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

var ErrPrice = errors.New("invalid model price")
var decimalRate = regexp.MustCompile(`^(0|[1-9][0-9]{0,5})(\.[0-9]{1,6})?$`)

func validatePrice(p apigen.ModelPrice) error {
	if p.Model == "" || len(p.Model) > 256 || strings.TrimSpace(p.Model) != p.Model || strings.IndexFunc(p.Model, unicode.IsControl) >= 0 {
		return fmt.Errorf("%w: enter a model identifier of up to 256 bytes", ErrPrice)
	}
	for _, rate := range []string{p.Input, p.Output, p.CacheRead, p.CacheWrite} {
		if !decimalRate.MatchString(rate) {
			return fmt.Errorf("%w: each rate must be a nonnegative USD amount below 1000000 with up to six decimal places", ErrPrice)
		}
	}
	return nil
}

func priceFile(model string) string { return fmt.Sprintf("%x.json", sha256.Sum256([]byte(model))) }

func (c Config) priceDir() string { return filepath.Join(c.CityDir, ".gc", "bulletfarm", "prices") }

// Each model has its own atomic update so concurrent changes to different models survive.
func (c Config) SavePrice(p apigen.ModelPrice) error {
	if err := validatePrice(p); err != nil {
		return err
	}
	if c.CityDir == "" {
		return ErrNoCity
	}
	return writeJSONSetting(filepath.Join(c.priceDir(), priceFile(p.Model)), p)
}

func writeJSONSetting(path string, value any) error {
	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, 0700); err != nil {
		return err
	}
	f, err := os.CreateTemp(dir, ".pending-*")
	if err != nil {
		return err
	}
	defer os.Remove(f.Name())
	err = json.NewEncoder(f).Encode(value)
	closeErr := f.Close()
	if err != nil {
		return err
	}
	if closeErr != nil {
		return closeErr
	}
	return os.Rename(f.Name(), path)
}

func (c Config) Prices() ([]apigen.ModelPrice, error) {
	prices := []apigen.ModelPrice{}
	if c.CityDir == "" {
		return prices, nil
	}
	entries, err := os.ReadDir(c.priceDir())
	if errors.Is(err, os.ErrNotExist) {
		return prices, nil
	}
	if err != nil {
		return nil, err
	}
	for _, entry := range entries {
		if !strings.HasSuffix(entry.Name(), ".json") {
			continue
		}
		b, err := os.ReadFile(filepath.Join(c.priceDir(), entry.Name()))
		if err != nil {
			return nil, err
		}
		var p apigen.ModelPrice
		if err := json.Unmarshal(b, &p); err != nil {
			return nil, err
		}
		if err := validatePrice(p); err != nil {
			return nil, err
		}
		if entry.Name() != priceFile(p.Model) {
			return nil, fmt.Errorf("model price filename does not match %q", p.Model)
		}
		prices = append(prices, p)
	}
	sort.Slice(prices, func(i, j int) bool { return prices[i].Model < prices[j].Model })
	return prices, nil
}
