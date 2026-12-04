// Package discovery advertises a LAN listener through the host's mDNS service.
package discovery

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net"
	"net/netip"
	"os/exec"
	"runtime"
)

const Name = "bulletfarm.local"

// ReachableAddress replaces wildcard listeners with an address on the host.
// Prefer a private IPv4 address and keep explicit addresses as configured.
func ReachableAddress(listen string) (string, error) {
	host, port, err := net.SplitHostPort(listen)
	if err != nil {
		return "", err
	}
	ip, err := netip.ParseAddr(host)
	if host != "" && (err != nil || !ip.IsUnspecified()) {
		return listen, nil
	}
	addrs, err := net.InterfaceAddrs()
	if err != nil {
		return "", err
	}
	var fallback net.IP
	for _, a := range addrs {
		n, ok := a.(*net.IPNet)
		if !ok || !n.IP.IsGlobalUnicast() {
			continue
		}
		if n.IP.To4() != nil && n.IP.IsPrivate() {
			fallback = n.IP
			break
		}
		if fallback == nil {
			fallback = n.IP
		}
	}
	if fallback == nil {
		return "", errors.New("no LAN address available")
	}
	return net.JoinHostPort(fallback.String(), port), nil
}

func command(goos, listen string) ([]string, error) {
	address, err := ReachableAddress(listen)
	if err != nil {
		return nil, err
	}
	host, port, err := net.SplitHostPort(address)
	if err != nil {
		return nil, err
	}
	ip, err := netip.ParseAddr(host)
	if err != nil || !ip.IsGlobalUnicast() {
		return nil, errors.New("LAN advertisement needs a non-loopback interface address")
	}
	switch goos {
	case "darwin":
		return []string{"dns-sd", "-P", "Bullet Farm", "_http._tcp", "local.", port, Name + ".", host}, nil
	case "linux":
		return []string{"avahi-publish-address", "--no-reverse", Name, host}, nil
	default:
		return nil, fmt.Errorf("no mDNS publisher for %s", goos)
	}
}

// Advertise is best-effort: an unavailable or conflicting mDNS name never
// prevents IP-based access. The process owns the registration until stopped.
func Advertise(ctx context.Context, addr net.Addr, log *slog.Logger) func() {
	args, err := command(runtime.GOOS, addr.String())
	if err != nil {
		log.Warn("local discovery unavailable", "err", err)
		return func() {}
	}
	pubCtx, cancel := context.WithCancel(ctx)
	cmd := exec.CommandContext(pubCtx, args[0], args[1:]...)
	if err := cmd.Start(); err != nil {
		cancel()
		log.Warn("local discovery unavailable", "err", err)
		return func() {}
	}
	done := make(chan struct{})
	go func() {
		defer close(done)
		if err := cmd.Wait(); pubCtx.Err() == nil {
			log.Warn("local discovery publisher stopped", "name", Name, "err", err)
		}
	}()
	log.Info("starting local discovery", "name", Name, "address", addr.String())
	return func() { cancel(); <-done }
}
