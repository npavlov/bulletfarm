# frozen_string_literal: true

# pin-rig.rb ORDERS_DIR RIG: names RIG in every Code Review and AI Manual QA
# order that names no rig. `bulletfarm rig add` runs it while RIG is still the
# city's only rig, before binding a second one: an order without a rig runs
# in the only rig, and would otherwise stop running once there are two. Each
# file is validated with every other order, then renamed into place.
require_relative 'manage'

if $PROGRAM_NAME == __FILE__
  begin
    dir, rig = ARGV
    raise UsageError, 'usage: pin-rig.rb ORDERS_DIR RIG' unless dir && rig && ARGV.size == 2
    %w[review qa].each do |kind|
      ReviewOrders.new(dir, kind).pin_rig(rig).each { |name| puts "#{name}: now names rig #{rig}" }
    end
  rescue UsageError, OrderError, JSON::ParserError, KeyError, SystemCallError => e
    warn "order: #{e.message}"
    exit 1
  end
end
