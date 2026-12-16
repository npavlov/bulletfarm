# A local build that installs dependencies and takes its time to start.
. "$(dirname "$0")/../helpers.sh"
t_scratch
mkdir -p "$T_SCRATCH/tree" "$T_SCRATCH/city"
export GC_BIN=/usr/bin/false
cat > "$T_SCRATCH/start.rb" <<'RUBY'
pack, root, name, install, start = ARGV
require File.join(pack, 'commands/env/preview')
Preview.send(:remove_const, :ANSWER_LIMIT)
Preview::ANSWER_LIMIT = 2
preview = Preview.new(File.join(root, 'city'), 'demo', name)
commands = {'start' => start, 'stop' => 'echo stop >> stops'}
commands['install'] = install unless install.empty?
answer = preview.start(File.join(root, 'tree'), {'commands' => commands,
  'environment' => {'health' => 'test -f "$BF_ENV_DATA/ready"', 'url' => 'http://127.0.0.1:{port}/'}})
puts "answer #{answer['state']} #{answer['url'].sub(/\d+\/\z/, 'PORT')} #{answer['message']}"
until %w[running failed].include?((later = preview.status)['state'])
  sleep 0.1
end
puts "later #{later['state']} #{later['message']}"
puts "stopped #{preview.stop['state']}"
RUBY
build() { ruby --disable-gems "$T_SCRATCH/start.rb" "$T_ROOT" "$T_SCRATCH" "$@"; }

t_status "a slow build answers before it is ready" 0 build slow 'sleep 1; echo install >> order' \
  'echo start >> order; sleep 2; touch "$BF_ENV_DATA/ready"; sleep 60'
t_contains "with its state and address" "answer starting http://127.0.0.1:PORT Waiting for the build to become healthy." "$T_OUT"
t_contains "goes on starting by itself" "later running" "$T_OUT"
t_contains "and stops" "stopped stopped" "$T_OUT"
t_eq "installs once, before start" "install start" "$(tr '\n' ' ' < "$T_SCRATCH/tree/order" | sed 's/ $//')"
t_eq "stop ran for the started build" stop "$(cat "$T_SCRATCH/tree/stops")"

rm -f "$T_SCRATCH/tree/stops"
t_status "a failed install" 0 build broken 'exit 3' 'touch started'
t_contains "says so at once" "answer failed http://127.0.0.1:PORT The profile install command failed (exit 3)." "$(printf '%s' "$T_OUT" | sed 's/answer failed  /answer failed http:\/\/127.0.0.1:PORT /')"
t_status "start did not run" 1 test -e "$T_SCRATCH/tree/started"
t_status "nor did stop" 1 test -e "$T_SCRATCH/tree/stops"

t_status "a start command that fails" 0 build crash '' 'sleep 0.3; exit 7'
t_contains "does not wait for the time limit" "The profile start command failed (exit 7)." "$T_OUT"

t_status "a start command that leaves its server in the background" 0 build daemon '' '(sleep 1; touch "$BF_ENV_DATA/ready"; sleep 60) &'
t_contains "is waited for" "later running" "$T_OUT"

# The gate of a Manual QA plan waits for a build that is still starting.
cat > "$T_SCRATCH/wait.rb" <<'RUBY'
require File.join(ARGV[0], 'commands/qa/qa')
answers = JSON.parse(ARGV[1])
Preview.send(:define_method, :status) { {'state' => answers.size > 1 ? answers.shift : answers.first, 'message' => 'no such port'} }
flow = ManualQA.allocate
flow.instance_variable_set(:@city, '/nowhere')
flow.instance_variable_set(:@name, 'demo')
flow.await_preview('qa-1')
puts "left #{answers.size}"
RUBY
await() { ruby --disable-gems "$T_SCRATCH/wait.rb" "$T_ROOT" "$1"; }
t_status "a plan is accepted once the build runs" 0 await '["starting","running"]'
t_contains "after waiting for it" "left 1" "$T_OUT"
t_status "a build that does not start ends QA" 1 await '["starting","failed"]'
t_contains "with the reason" "The local build did not start: no such port" "$T_OUT"
t_done
