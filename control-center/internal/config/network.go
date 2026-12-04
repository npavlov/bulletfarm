package config

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

const LANListen = "0.0.0.0:7788"

var ErrListenOverride = errors.New("an explicit listen address overrides the city setting")

func (c Config) networkPath() string {
	return filepath.Join(c.CityDir, ".gc", "bulletfarm", "network")
}

// NextListen resolves the address a restart with the same startup options will use.
func (c Config) NextListen() (string, error) {
	if c.ListenOverride {
		return c.Listen, nil
	}
	if c.CityDir == "" {
		return "", ErrNoCity
	}
	data, err := os.ReadFile(c.networkPath())
	if errors.Is(err, os.ErrNotExist) {
		return DefaultListen, nil
	}
	if err != nil {
		return "", err
	}
	switch strings.TrimSpace(string(data)) {
	case "local":
		return DefaultListen, nil
	case "lan":
		return LANListen, nil
	default:
		return "", fmt.Errorf("invalid network setting in %s", c.networkPath())
	}
}

// SaveNetwork atomically changes the city-local setting used at the next start.
func (c Config) SaveNetwork(lan bool) (string, error) {
	if c.ListenOverride {
		return "", ErrListenOverride
	}
	if c.CityDir == "" {
		return "", ErrNoCity
	}
	path := c.networkPath()
	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, 0700); err != nil {
		return "", err
	}
	f, err := os.CreateTemp(dir, ".network-*")
	if err != nil {
		return "", err
	}
	defer os.Remove(f.Name())
	mode, address := "local", DefaultListen
	if lan {
		mode, address = "lan", LANListen
	}
	_, err = f.WriteString(mode + "\n")
	closeErr := f.Close()
	if err != nil {
		return "", err
	}
	if closeErr != nil {
		return "", closeErr
	}
	return address, os.Rename(f.Name(), path)
}
