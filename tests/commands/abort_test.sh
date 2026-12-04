# A pooled session must be exclusive to the run before suspension.
. "$(dirname "$0")/../helpers.sh"
t_status 'suspend only exclusive active Bullet Farm sessions on this rig' 0 ruby --disable-gems - "$T_ROOT" <<'RUBY'
require File.join(ARGV.fetch(0), 'commands/abort/abort')
class SessionFixture < RunAbort
  attr_reader :stopped
  attr_accessor :rows
  def initialize
    super('/fixture/city', 'demo', '/fixture/rig', '/fixture/trees', 'demo-run')
    @stopped = []
  end
  def command(*args)
    args = args.drop(@gc.length)
    return '{}' if args == %w[session suspend exclusive --json]
    raise "unexpected operation: #{args.inspect}" unless args == %w[session list --state all --json]
    sessions = %w[exclusive unrelated shared other-rig operator].map do |id|
      {'id'=>id, 'state'=>'active', 'rig'=>id == 'other-rig' ? 'another' : 'demo',
       'template'=>id == 'operator' ? 'demo/operator' : 'demo/bulletfarm.solo'}
    end
    JSON.generate('sessions'=>sessions)
  end
end
def claim(id, session)
  {'id'=>id, 'status'=>'in_progress', 'metadata'=>{'gc.session_id'=>session}}
end
fixture = SessionFixture.new
mine = %w[exclusive other-rig operator].map { |id| claim("a-#{id}", id) }
fixture.rows = mine + [claim('b', 'unrelated')]
fixture.stop_sessions(fixture.rows, mine)
raise 'wrong sessions suspended' unless fixture.stopped == ['exclusive']
begin
  mine = [claim('a', 'shared')]
  fixture.rows = mine + [claim('b', 'shared')]
  fixture.stop_sessions(fixture.rows, mine)
  raise 'mixed session accepted'
rescue RuntimeError => e
  raise unless e.message.include?('also holds work on another run')
end
RUBY
t_done
