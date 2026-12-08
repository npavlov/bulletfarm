package livestate

import (
	"context"
	"testing"

	"github.com/npavlov/bulletfarm/control-center/internal/gcexec"
)

func TestSoleRig(t *testing.T) {
	for _, tc := range []struct{ name, list, want string }{
		{"one project rig beside the HQ", `{"ok":true,"rigs":[{"name":"hq","hq":true},{"name":"app"}]}`, "app"},
		{"several project rigs", `{"ok":true,"rigs":[{"name":"app"},{"name":"api"}]}`, ""},
		{"no project rig", `{"ok":true,"rigs":[{"name":"hq","hq":true}]}`, ""},
	} {
		t.Run(tc.name, func(t *testing.T) {
			f := gcexec.NewFake()
			f.Set("rig list --json", tc.list)
			got, err := (&Client{Runner: f}).SoleRig(context.Background())
			if err != nil || got != tc.want {
				t.Fatalf("SoleRig() = %q, %v; want %q", got, err, tc.want)
			}
		})
	}
}
