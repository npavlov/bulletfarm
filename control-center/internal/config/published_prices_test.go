package config

import (
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

func TestPublishedPricesNameTheirSource(t *testing.T) {
	list, err := published()
	if err != nil || len(list.Prices) == 0 {
		t.Fatalf("%+v %v", list, err)
	}
	seen := map[string]bool{}
	for _, price := range list.Prices {
		if err := validatePrice(price); err != nil || !strings.HasPrefix(price.Source, "https://") || price.AsOf == "" || seen[price.Model] {
			t.Errorf("%+v: %v", price, err)
		}
		seen[price.Model] = true
	}
}

// Every model of a new city's tiers is offered, or named as unpriced.
func TestPublishedPricesAreOfferedAndConfirmed(t *testing.T) {
	template, err := os.ReadFile(filepath.Join("..", "..", "..", "city", "providers.toml"))
	if err != nil {
		t.Fatal(err)
	}
	c := Config{CityDir: t.TempDir()}
	if err := os.WriteFile(filepath.Join(c.CityDir, "providers.toml"), template, 0600); err != nil {
		t.Fatal(err)
	}
	configured, err := c.configuredModels()
	if err != nil || len(configured) == 0 {
		t.Fatalf("models of the city template: %v %v", configured, err)
	}
	offer, err := c.OfferPublishedPrices([]string{"example/unknown", "claude-haiku-5-5"})
	if err != nil || len(offer.Models) == 0 || len(offer.WithoutPrice) != 2 || offer.WithoutPrice[0].Reason == offer.WithoutPrice[1].Reason {
		t.Fatalf("offer: %+v %v", offer, err)
	}
	for _, item := range offer.Models {
		if item.PriceState != apigen.PriceMissing {
			t.Errorf("%s: %s", item.Price.Model, item.PriceState)
		}
	}
	// Offering saves nothing, and neither does a request with an unknown model.
	model := offer.Models[0].Price.Model
	if _, err := c.SavePublishedPrices([]string{model, "example/unknown"}); !errors.Is(err, ErrPrice) {
		t.Fatalf("unknown model: %v", err)
	}
	if saved, err := c.Prices(); err != nil || len(saved) != 0 {
		t.Fatalf("saved without confirmation: %+v %v", saved, err)
	}
	if _, err := c.SavePublishedPrices([]string{model}); err != nil {
		t.Fatal(err)
	}
	saved, err := c.Prices()
	if err != nil || len(saved) != 1 || saved[0].Source == "" || saved[0].AsOf == "" {
		t.Fatalf("saved: %+v %v", saved, err)
	}
	state := func() apigen.PublishedPricePriceState {
		offer, err := c.OfferPublishedPrices(nil)
		if err != nil {
			t.Fatal(err)
		}
		return offer.Models[0].PriceState
	}
	if got := state(); got != apigen.PriceSaved {
		t.Fatalf("after confirming: %s", got)
	}
	own := saved[0]
	own.Input = "1.5"
	if err := c.SavePrice(own); err != nil {
		t.Fatal(err)
	}
	if got := state(); got != apigen.PriceDifferent {
		t.Fatalf("with rates of the city's own: %s", got)
	}
}
