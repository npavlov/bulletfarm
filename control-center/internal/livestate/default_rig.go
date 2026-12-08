package livestate

import (
	"context"
	"encoding/json"
)

// SoleRig names the city's only project rig, or "" when there is none or more
// than one. Runs and their metadata live in a rig's bead store, so a service
// started without -rig would otherwise show every run without its type.
func (c *Client) SoleRig(ctx context.Context) (string, error) {
	out, err := c.run(ctx, "gc rig list", "rig", "list", "--json")
	if err != nil {
		return "", err
	}
	var list struct {
		Rigs []struct {
			Name string `json:"name"`
			HQ   bool   `json:"hq"`
		} `json:"rigs"`
	}
	if err := json.Unmarshal(out, &list); err != nil {
		return "", asUpstream("gc rig list", err)
	}
	name := ""
	for _, rig := range list.Rigs {
		if rig.HQ || rig.Name == "" {
			continue
		}
		if name != "" {
			return "", nil
		}
		name = rig.Name
	}
	return name, nil
}
