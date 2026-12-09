# Automations name the rig they run in. Saving an order that names none pins
# it to the city's only rig; once a city has more rigs, an order must name a
# bound one. Binding a second rig first pins existing orders to the first, so
# they keep running. An older order left ambiguous is reported as a setting to
# fix (exit 2), by list, the sweeps and Run now, never as a Gas City failure.
# The rig check runs before any forge or beads call: gc is a stub that fails.
. "$(dirname "$0")/../helpers.sh"
t_scratch
city="$T_SCRATCH/city"
mkdir -p "$city/.gc" "$T_SCRATCH/bin"
: > "$city/city.toml"
printf '#!/bin/sh\necho "gc must not be called: $*" >&2\nexit 3\n' > "$T_SCRATCH/bin/gc"
chmod +x "$T_SCRATCH/bin/gc"
export GC_BIN="$T_SCRATCH/bin/gc"
bf() { "$T_ROOT/bin/bulletfarm" --city "$city" "$@"; }
one_rig() { printf '%s\n' '[[rig]]' 'name = "demo"' 'path = "/example/demo"' > "$city/.gc/site.toml"; }
two_rigs() { one_rig; printf '%s\n' '[[rig]]' 'name = "other"' 'path = "/example/other"' >> "$city/.gc/site.toml"; }
rig_of() { "$BASH" "$T_ROOT/lib/$1" json "$city/orders/$2.toml" | jq -r .rig; }
legacy() { # legacy KIND NAME REPOSITORY — an order saved before orders named their rig
  printf '[order]\ntrigger = "cooldown"\ninterval = "5m"\nexec = "gc bulletfarm %s-sweep %s"\nenabled = true\n\n[%s]\nforge = "github"\nrepository = "%s"\n' \
    "$1" "$2" "$1" "$3" > "$city/orders/$2.toml"
}

# One rig: an order that names no rig is saved naming it.
one_rig
t_status 'QA automation without a rig is created' 0 bf qa-order create qa-widgets --forge github --repository example-org/widgets
t_eq 'and names the only rig' demo "$(rig_of qa-orders.sh qa-widgets)"
t_status 'Code Review automation without a rig is created' 0 bf order create review-widgets --settings '{"forge":"github","repository":"example-org/widgets"}'
t_eq 'and names the only rig' demo "$(rig_of orders.sh review-widgets)"
t_status 'an unbound rig is refused on save' 2 bf qa-order create qa-gadgets --settings '{"forge":"github","repository":"example-org/gadgets","rig":"nosuch"}'
t_contains 'naming the rig' 'no rig named nosuch is bound in this city (bound: demo)' "$T_OUT"
t_status 'and nothing is written' 1 test -e "$city/orders/qa-gadgets.toml"
t_status 'an invalid repository is refused on save' 1 bf qa-order create qa-gadgets --settings '{"forge":"github","repository":"not a repo"}'
t_contains 'with the rule' 'qa-gadgets.toml:' "$T_OUT"
t_contains 'naming the setting' '[qa] repository must be owner/name' "$T_OUT"
t_not_contains 'without the private staging path' '-stage-' "$T_OUT"

# Orders saved before they named a rig are pinned before a second rig is bound.
legacy qa qa-legacy example-org/legacy
legacy review review-legacy example-org/legacy
t_status 'pinning existing orders to the only rig' 0 ruby --disable-gems "$T_ROOT/commands/order/pin-rig.rb" "$city/orders" demo
t_contains 'reports what it pinned' 'qa-legacy: now names rig demo' "$T_OUT"
t_eq 'the legacy QA order names the rig' demo "$(rig_of qa-orders.sh qa-legacy)"
t_eq 'the legacy review order names the rig' demo "$(rig_of orders.sh review-legacy)"
t_eq 'and stays enabled' true "$("$BASH" "$T_ROOT/lib/qa-orders.sh" json "$city/orders/qa-legacy.toml" | jq -r .enabled)"
t_status 'every order still validates' 0 "$BASH" "$T_ROOT/lib/qa-orders.sh" validate-dir "$city/orders"
t_eq 'no staging directory is left behind' '' "$(find "$city/orders" -name '.*-stage-*')"

# Two rigs: orders must choose one.
two_rigs
t_status 'an order without a rig is refused when there are two' 2 bf qa-order create qa-gadgets --forge github --repository example-org/gadgets
t_contains 'naming the choice' 'names no rig and this city has more than one (demo, other)' "$T_OUT"
t_status 'naming a bound rig is accepted' 0 bf qa-order create qa-gadgets --settings '{"forge":"github","repository":"example-org/gadgets","rig":"other"}'
t_eq 'with that rig' other "$(rig_of qa-orders.sh qa-gadgets)"
t_status 'pinned orders list without a problem' 0 bf qa-order list --json
t_eq 'no problem for pinned orders' 'null/null/null' "$(printf '%s' "$T_OUT" | jq -r '[.orders[]|.problem]|map(tostring)|join("/")')"

# An order still left without a rig (bound by another tool) is a setting to fix.
legacy qa qa-stale example-org/stale
legacy review review-stale example-org/stale
t_status 'list reads it' 0 bf qa-order list --json
t_contains 'with its problem' 'It names no rig and this city has more than one (demo, other): edit it and choose its rig.' \
  "$(printf '%s' "$T_OUT" | jq -r '.orders[]|select(.name=="qa-stale").problem')"
t_status 'the review list reports it too' 0 bf order list --json
t_contains 'with its problem' 'It names no rig' "$(printf '%s' "$T_OUT" | jq -r '.orders[]|select(.name=="review-stale").problem')"
t_status 'a QA sweep names the setting to fix' 2 bf qa-sweep qa-stale --json
t_contains 'which automation and why' 'qa-sweep: qa-stale: it names no rig' "$T_OUT"
t_not_contains 'before contacting gc' 'gc must not be called' "$T_OUT"
t_status 'a review sweep names the setting to fix' 2 bf review-sweep review-stale --json
t_contains 'which automation and why' 'review-sweep: review-stale: it names no rig' "$T_OUT"
t_status 'enabling it is refused until a rig is chosen' 2 bf qa-order enable qa-stale
t_status 'editing it to name a rig fixes it' 0 bf qa-order edit qa-stale --settings '{"forge":"github","repository":"example-org/stale","rig":"demo"}'
t_eq 'it names the rig' demo "$(rig_of qa-orders.sh qa-stale)"
t_eq 'and keeps its enabled state' true "$("$BASH" "$T_ROOT/lib/qa-orders.sh" json "$city/orders/qa-stale.toml" | jq -r .enabled)"
t_status 'disabling never needs a rig' 0 bf order disable review-stale
t_done
