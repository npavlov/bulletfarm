package livestate

import "context"

// ReadCity reads one bead from the rig's store through gc: the cheapest read
// that fails when the runs, agents and automations views would. gc answers
// `gc version` without its controller or stores, so Health asks this too.
func (c *Client) ReadCity(ctx context.Context) error {
	_, err := c.run(ctx, "gc bd list", append(c.rigArgs(), "bd", "list", "--limit", "1", "--json")...)
	return err
}
