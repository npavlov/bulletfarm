package events

import (
	"encoding/json"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"time"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
)

// Handler serves GET /api/v1/events as a text/event-stream.
type Handler struct {
	Broker *Broker
	Logger *slog.Logger
	// KeepAlive is the interval between comment lines that keep proxies and
	// browsers from closing an idle stream. Zero means 15 seconds.
	KeepAlive time.Duration
	// Retry is the reconnect delay suggested to the browser. Zero means 3s.
	Retry time.Duration
}

const writeTimeout = 30 * time.Second

func (h *Handler) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		w.Header().Set("Allow", http.MethodGet)
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		return
	}
	keepAlive := h.KeepAlive
	if keepAlive <= 0 {
		keepAlive = 15 * time.Second
	}
	retry := h.Retry
	if retry <= 0 {
		retry = 3 * time.Second
	}
	log := h.Logger
	if log == nil {
		log = slog.Default()
	}

	lastID := r.Header.Get("Last-Event-ID")
	if lastID == "" {
		lastID = r.URL.Query().Get("lastEventId")
	}
	sub := h.Broker.Subscribe(lastID)
	defer sub.Close()

	rc := http.NewResponseController(w)
	hdr := w.Header()
	hdr.Set("Content-Type", "text/event-stream")
	hdr.Set("Cache-Control", "no-cache")
	hdr.Set("Connection", "keep-alive")
	hdr.Set("X-Accel-Buffering", "no")
	w.WriteHeader(http.StatusOK)

	send := func(write func() error) bool {
		_ = rc.SetWriteDeadline(time.Now().Add(writeTimeout))
		if err := write(); err != nil {
			log.Debug("event stream write failed", "err", err)
			return false
		}
		if err := rc.Flush(); err != nil {
			log.Debug("event stream flush failed", "err", err)
			return false
		}
		return true
	}

	if !send(func() error {
		_, err := fmt.Fprintf(w, "retry: %d\n\n", retry.Milliseconds())
		return err
	}) {
		return
	}
	if sub.Resync {
		ev := apigen.StateEvent{
			Id:      sub.ResyncID,
			Type:    apigen.Resync,
			At:      time.Now().UTC(),
			Message: "missed events are no longer available; refetch",
		}
		if !send(func() error { return writeEvent(w, ev) }) {
			return
		}
	}
	for _, ev := range sub.Replay {
		if !send(func() error { return writeEvent(w, ev) }) {
			return
		}
	}

	ticker := time.NewTicker(keepAlive)
	defer ticker.Stop()
	for {
		select {
		case <-r.Context().Done():
			return
		case ev, ok := <-sub.Events:
			if !ok {
				return
			}
			if !send(func() error { return writeEvent(w, ev) }) {
				return
			}
		case <-ticker.C:
			if !send(func() error {
				_, err := io.WriteString(w, ": keep-alive\n\n")
				return err
			}) {
				return
			}
		}
	}
}

// writeEvent writes one event in SSE framing. JSON never contains a raw
// newline, so the payload fits on one data line.
func writeEvent(w io.Writer, ev apigen.StateEvent) error {
	data, err := json.Marshal(ev)
	if err != nil {
		return err
	}
	_, err = fmt.Fprintf(w, "id: %s\nevent: %s\ndata: %s\n\n", ev.Id, ev.Type, data)
	return err
}
