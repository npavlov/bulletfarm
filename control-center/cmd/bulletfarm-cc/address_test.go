package main

import (
	"encoding/json"
	"net"
	"os"
	"testing"
)

func TestLoopbackURL(t *testing.T) {
	for _, c := range []struct {
		addr net.Addr
		want string
	}{
		{&net.TCPAddr{IP: net.IPv4(127, 0, 0, 1), Port: 7799}, "http://127.0.0.1:7799"},
		{&net.TCPAddr{IP: net.IPv4zero, Port: 7788}, "http://127.0.0.1:7788"},
		{&net.TCPAddr{IP: net.IPv6unspecified, Port: 7788}, "http://127.0.0.1:7788"},
		{&net.TCPAddr{IP: net.IPv6loopback, Port: 7788}, "http://[::1]:7788"},
	} {
		if got := loopbackURL(c.addr); got != c.want {
			t.Errorf("%v: got %q, want %q", c.addr, got, c.want)
		}
	}
}

func TestPublishAddress(t *testing.T) {
	city := t.TempDir()
	remove, err := publishAddress(city, &net.TCPAddr{IP: net.IPv4(127, 0, 0, 1), Port: 7799})
	if err != nil {
		t.Fatal(err)
	}
	var rec addressRecord
	data, err := os.ReadFile(addressRecordPath(city))
	if err != nil || json.Unmarshal(data, &rec) != nil {
		t.Fatalf("record %q: %v", data, err)
	}
	if rec.URL != "http://127.0.0.1:7799" || rec.CityPath != city || rec.PID != os.Getpid() || rec.StartedAt == "" {
		t.Fatalf("record %+v", rec)
	}
	remove()
	if _, err := os.Stat(addressRecordPath(city)); !os.IsNotExist(err) {
		t.Fatalf("record kept after shutdown: %v", err)
	}

	// A later instance replaced the record: the earlier one leaves it alone.
	remove, err = publishAddress(city, &net.TCPAddr{IP: net.IPv4(127, 0, 0, 1), Port: 7799})
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(addressRecordPath(city), []byte(`{"url":"http://127.0.0.1:7800","pid":1}`), 0o644); err != nil {
		t.Fatal(err)
	}
	remove()
	if _, err := os.Stat(addressRecordPath(city)); err != nil {
		t.Fatalf("another instance's record removed: %v", err)
	}
}
