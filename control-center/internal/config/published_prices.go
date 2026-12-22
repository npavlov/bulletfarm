package config

import (
	_ "embed"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"slices"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

// published_prices.json holds prices copied from the vendor's own price list,
// with its address and the day it was read. A model whose price could not be
// confirmed there is left out: no price is ever made up. Rates are for the
// standard speed on the vendor's own API, without discounts.
//
//go:embed published_prices.json
var publishedPricesJSON []byte

type publishedPrices struct {
	Source       string              `json:"source"`
	AsOf         string              `json:"asOf"`
	Prices       []apigen.ModelPrice `json:"prices"`
	WithoutPrice map[string]string   `json:"withoutPrice"`
}

func published() (publishedPrices, error) {
	var list publishedPrices
	if err := json.Unmarshal(publishedPricesJSON, &list); err != nil {
		return list, fmt.Errorf("published prices: %w", err)
	}
	for i := range list.Prices {
		list.Prices[i].Source, list.Prices[i].AsOf = list.Source, list.AsOf
	}
	return list, nil
}

var modelFlag = regexp.MustCompile(`(?m)^[^#\n]*"--model"\s*,\s*"([^"]+)"`)

// configuredModels are the models the city's tiers name (providers.toml).
func (c Config) configuredModels() ([]string, error) {
	if c.CityDir == "" {
		return nil, nil
	}
	raw, err := os.ReadFile(filepath.Join(c.CityDir, "providers.toml"))
	if errors.Is(err, os.ErrNotExist) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	var models []string
	for _, match := range modelFlag.FindAllSubmatch(raw, -1) {
		models = append(models, string(match[1]))
	}
	return models, nil
}

// OfferPublishedPrices lists the published prices of the models the city
// configures or has used, and the used models that stay without a price.
func (c Config) OfferPublishedPrices(used []string) (apigen.PublishedPrices, error) {
	offer := apigen.PublishedPrices{Models: []apigen.PublishedPrice{}, WithoutPrice: []apigen.ModelWithoutPrice{}}
	list, err := published()
	if err != nil {
		return offer, err
	}
	models, err := c.configuredModels()
	if err != nil {
		return offer, err
	}
	prices, err := c.Prices()
	if err != nil {
		return offer, err
	}
	saved := map[string]apigen.ModelPrice{}
	for _, price := range prices {
		saved[price.Model] = price
	}
	known := map[string]bool{}
	for _, price := range list.Prices {
		known[price.Model] = true
		if !slices.Contains(models, price.Model) && !slices.Contains(used, price.Model) {
			continue
		}
		state := apigen.PriceMissing
		if own, ok := saved[price.Model]; ok {
			state = apigen.PriceDifferent
			if own.Input == price.Input && own.Output == price.Output && own.CacheRead == price.CacheRead &&
				own.CacheWrite == price.CacheWrite && own.CacheWrite1h == price.CacheWrite1h {
				state = apigen.PriceSaved
			}
		}
		offer.Models = append(offer.Models, apigen.PublishedPrice{Price: price, PriceState: state})
	}
	for _, model := range used {
		if _, ok := saved[model]; ok || known[model] {
			continue
		}
		reason := list.WithoutPrice[model]
		if reason == "" {
			reason = "This version of Bullet Farm has no published price for it."
		}
		offer.WithoutPrice = append(offer.WithoutPrice, apigen.ModelWithoutPrice{Model: model, Reason: reason})
	}
	return offer, nil
}

// SavePublishedPrices makes the published prices of the named models the
// city's own. It saves nothing when one of them has none.
func (c Config) SavePublishedPrices(models []string) ([]apigen.ModelPrice, error) {
	list, err := published()
	if err != nil {
		return nil, err
	}
	prices := make([]apigen.ModelPrice, 0, len(models))
	for _, model := range models {
		i := slices.IndexFunc(list.Prices, func(p apigen.ModelPrice) bool { return p.Model == model })
		if i < 0 {
			return nil, fmt.Errorf("%w: there is no published price for %q; set its rates by hand", ErrPrice, model)
		}
		prices = append(prices, list.Prices[i])
	}
	for _, price := range prices {
		if err := c.SavePrice(price); err != nil {
			return nil, err
		}
	}
	return prices, nil
}
