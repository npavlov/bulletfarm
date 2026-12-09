package main

import (
	"encoding/json"
	"net"
	"os"
	"path/filepath"
	"strconv"
	"time"
)

// addressRecord is <city>/.gc/bulletfarm/control-center.json: where the
// control center serving this city answers on loopback. The operator CLI
// (lib/control-api.sh) reads it to reach the city it was given, then checks
// the service's own cityPath before sending anything.
type addressRecord struct {
	URL       string `json:"url"`
	CityPath  string `json:"cityPath"`
	PID       int    `json:"pid"`
	StartedAt string `json:"startedAt"`
}

func addressRecordPath(city string) string {
	return filepath.Join(city, ".gc", "bulletfarm", "control-center.json")
}

// loopbackURL is the origin a local client uses for the bound address: an
// unspecified address (0.0.0.0, ::) answers on 127.0.0.1 too.
func loopbackURL(a net.Addr) string {
	tcp, ok := a.(*net.TCPAddr)
	if !ok {
		return "http://" + a.String()
	}
	host := tcp.IP.String()
	if tcp.IP == nil || tcp.IP.IsUnspecified() {
		host = "127.0.0.1"
	}
	return "http://" + net.JoinHostPort(host, strconv.Itoa(tcp.Port))
}

// publishAddress records the bound address in the city and returns a
// function that removes the record again, unless another instance has
// replaced it meanwhile.
func publishAddress(city string, a net.Addr) (func(), error) {
	rec := addressRecord{URL: loopbackURL(a), CityPath: city, PID: os.Getpid(), StartedAt: time.Now().UTC().Format(time.RFC3339)}
	path := addressRecordPath(city)
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		return func() {}, err
	}
	data, err := json.Marshal(rec)
	if err != nil {
		return func() {}, err
	}
	tmp, err := os.CreateTemp(filepath.Dir(path), ".control-center-*.json")
	if err != nil {
		return func() {}, err
	}
	_, werr := tmp.Write(append(data, '\n'))
	if cerr := tmp.Close(); werr == nil {
		werr = cerr
	}
	if werr == nil {
		werr = os.Rename(tmp.Name(), path)
	}
	if werr != nil {
		os.Remove(tmp.Name())
		return func() {}, werr
	}
	return func() {
		var current addressRecord
		data, err := os.ReadFile(path)
		if err != nil || json.Unmarshal(data, &current) != nil {
			return
		}
		if current.PID == rec.PID && current.URL == rec.URL {
			os.Remove(path)
		}
	}, nil
}
