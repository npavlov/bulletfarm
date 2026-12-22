package events

import (
	"bytes"
	"io"
	"os"
)

// GCLog watches a city's event log (<city>/.gc/events.jsonl) for changes that
// can concern a run, without starting gc. gc notices a change of a rig's beads
// only when it next reads that store, half a minute later on average, so the
// log says when to look at a quiet city; it does not replace reading a run at
// work.
type GCLog struct {
	Path string

	opened bool
	offset int64
}

// gcLogRead bounds one look at the log; more news than this is news.
const gcLogRead = 1 << 20

// Changed reports whether the log tells of a change since the last call, and
// whether there is a log to read. The first call only takes its place.
func (l *GCLog) Changed() (changed, ok bool) {
	info, err := os.Stat(l.Path)
	if err != nil {
		l.opened = false
		return false, false
	}
	size := info.Size()
	if !l.opened {
		l.opened, l.offset = true, size
		return false, true
	}
	if size == l.offset {
		return false, true
	}
	if size < l.offset || size-l.offset > gcLogRead {
		l.offset = size // gc started a new log, or a lot happened
		return true, true
	}
	file, err := os.Open(l.Path)
	if err != nil {
		return false, false
	}
	defer file.Close()
	news, err := io.ReadAll(io.NewSectionReader(file, l.offset, size-l.offset))
	if err != nil {
		return false, false
	}
	// A line gc is still writing waits for the next call.
	end := bytes.LastIndexByte(news, '\n') + 1
	l.offset += int64(end)
	for line := range bytes.Lines(news[:end]) {
		if concernsRuns(line) {
			return true, true
		}
	}
	return false, true
}

// runEventTypes are the event types that can change what the panel shows of a
// run: its beads, its convoys and whether the city and its rigs work.
var runEventTypes = [][]byte{[]byte(`"type":"bead.`), []byte(`"type":"convoy.`), []byte(`"type":"city.`), []byte(`"type":"controller.`), []byte(`"type":"rig.`)}

// concernsRuns leaves out the beads gc tracks its own orders with: an idle
// city writes nothing else, several a minute.
func concernsRuns(line []byte) bool {
	if bytes.Contains(line, []byte(`"order-tracking"`)) || bytes.Contains(line, []byte(`"title":"order:`)) {
		return false
	}
	for _, kind := range runEventTypes {
		if bytes.Contains(line, kind) {
			return true
		}
	}
	return false
}
