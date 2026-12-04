package discovery

import (
	"context"
	"io"
	"log/slog"
	"net"
	"os"
	"path/filepath"
	"reflect"
	"runtime"
	"testing"
	"time"
)

func TestPublishCommands(t *testing.T) {
	for _, tc := range []struct {
		os   string
		args []string
	}{
		{"darwin", []string{"dns-sd", "-P", "Bullet Farm", "_http._tcp", "local.", "8088", "bulletfarm.local.", "192.0.2.8"}},
		{"linux", []string{"avahi-publish-address", "--no-reverse", "bulletfarm.local", "192.0.2.8"}},
	} {
		got, err := command(tc.os, "192.0.2.8:8088")
		if err != nil || !reflect.DeepEqual(got, tc.args) {
			t.Fatalf("%s: %v, %v", tc.os, got, err)
		}
		if _, err := command(tc.os, "127.0.0.1:7788"); err == nil {
			t.Fatal("would advertise loopback")
		}
	}
}

func TestPublisherLifetime(t *testing.T) {
	program := "dns-sd"
	if runtime.GOOS == "linux" {
		program = "avahi-publish-address"
	} else if runtime.GOOS != "darwin" {
		t.Skip("no platform publisher")
	}
	dir := t.TempDir()
	marker := filepath.Join(dir, "called")
	t.Setenv("PATH", dir)
	t.Setenv("PUBLISHER_MARKER", marker)
	if err := os.WriteFile(filepath.Join(dir, program), []byte("#!/bin/sh\nprintf '%s' \"$*\" > \"$PUBLISHER_MARKER\"\nexec /bin/sleep 60\n"), 0700); err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	stop := Advertise(ctx, &net.TCPAddr{IP: net.ParseIP("192.0.2.8"), Port: 8088}, slog.New(slog.NewTextHandler(io.Discard, nil)))
	defer stop()
	deadline := time.Now().Add(3 * time.Second)
	for {
		if _, err := os.Stat(marker); err == nil {
			break
		}
		if time.Now().After(deadline) {
			t.Fatal("publisher never started")
		}
		time.Sleep(time.Millisecond * 10)
	}
	cancel()
	stop()
}
