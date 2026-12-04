package auth

import (
	"context"
	"errors"
	"sync/atomic"
	"testing"
	"time"
)

type fakeRegistrar struct{ err error }

func (f *fakeRegistrar) RegisterDevice(context.Context, string, string, []byte, time.Time) error {
	return f.err
}

func TestInvitationLifetime(t *testing.T) {
	ctx := context.Background()
	f := &fakeRegistrar{err: errors.New("offline")}
	p := Pairings{Devices: f}
	old, _ := p.Issue()
	code, _ := p.Issue()
	if _, err := p.Redeem(ctx, old, ""); !errors.Is(err, ErrNotAuthorized) {
		t.Fatal("superseded code accepted")
	}
	if _, err := p.Redeem(ctx, code, ""); !errors.Is(err, f.err) {
		t.Fatal("missing storage error")
	}
	f.err = nil
	var successes atomic.Int32
	done := make(chan struct{}, 2)
	for i := 0; i < 2; i++ {
		go func() {
			defer func() { done <- struct{}{} }()
			if _, err := p.Redeem(ctx, code, ""); err == nil {
				successes.Add(1)
			}
		}()
	}
	<-done
	<-done
	if successes.Load() != 1 {
		t.Fatalf("%d redemptions", successes.Load())
	}
	code, _ = p.Issue()
	p.expires = time.Now().Add(-time.Second)
	if _, err := p.Redeem(ctx, code, ""); !errors.Is(err, ErrNotAuthorized) {
		t.Fatal("expired code accepted")
	}
}
