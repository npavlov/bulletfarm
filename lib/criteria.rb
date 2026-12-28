require 'json'

# Acceptance criteria an operator changed after a run was planned.
#
# The spec and design.md are never edited: they say what was asked first. Each
# change is recorded on the run, in bf.criteria_changes, as JSON:
#
#   [{"original": TEXT, "changed": TEXT, "round": 2, "at": "2026-01-02T03:04:05Z"}, ...]
#
# in the order the changes were made. "round" is the rework that made it. A
# criterion changed twice has two entries, the second with the first's changed
# text as its original. criteria-changes.md in the spec folder says the same
# for agents and people; it is rendered from the record and committed on the
# run branch, so the change carries it.
module Criteria
  KEY = 'bf.criteria_changes'.freeze
  FILE = 'criteria-changes.md'.freeze
  TITLE = '# Changed acceptance criteria'.freeze
  MAX_BYTES = 2000
  MAX_CHANGES = 10

  module_function

  # Two texts are the same criterion when only their spacing differs, as in
  # the verification record (lib/verification.rb).
  def key(text)
    text.to_s.split.join(' ')
  end

  def changes(meta)
    JSON.parse(meta[KEY].to_s.empty? ? '[]' : meta[KEY])
  end

  # The [original, changed] pairs one rework made.
  def pairs(meta, round)
    changes(meta).select { |c| c['round'].to_i == round.to_i }.map { |c| [c.fetch('original'), c.fetch('changed')] }
  end

  # The text that holds now for a criterion of the spec or the design.
  def current(changes, text)
    changes.inject(text) { |now, c| key(now) == key(c.fetch('original')) ? c.fetch('changed') : now }
  end

  def replaced?(changes, text)
    key(current(changes, text)) != key(text)
  end

  # Every changed criterion as it reads now.
  def changed_texts(changes)
    changes.map { |c| current(changes, c.fetch('original')) }.uniq { |text| key(text) }
  end

  # PAIRS as the operator gave them, checked against the criteria the run was
  # verified by: [{'criterion', 'unit'}]. UNITS are the design units selected
  # for the rework, if any.
  def check(pairs, known, units = [])
    return pairs if pairs.empty?
    raise "change at most #{MAX_CHANGES} acceptance criteria in one rework" if pairs.size > MAX_CHANGES
    raise 'this run has no recorded acceptance criteria to change; describe the change in the spec and dispatch it again' if known.empty?
    raise 'an acceptance criterion is changed twice' unless pairs.map { |original, _| key(original) }.uniq.size == pairs.size
    pairs.map do |original, changed|
      changed = changed.to_s.strip
      raise "supply the new text of #{original.to_s.strip.inspect}" if changed.empty?
      raise "a changed criterion takes at most #{MAX_BYTES} bytes" if changed.bytesize > MAX_BYTES
      found = known.select { |c| key(c.fetch('criterion')) == key(original) }
      raise "the run has no acceptance criterion #{original.to_s.strip.inspect}; copy one as `bulletfarm show` prints it" if found.empty?
      raise "the new text of #{original.to_s.strip.inspect} is the same" if key(changed) == key(original)
      raise "another acceptance criterion already reads #{changed.inspect}" if known.any? { |c| key(c.fetch('criterion')) == key(changed) }
      outside = found.map { |c| c['unit'] }.compact - units
      raise "criterion #{original.to_s.strip.inspect} belongs to unit #{outside.first}, which this rework does not select" if units.any? && outside.any?
      [found.first.fetch('criterion'), changed]
    end
  end

  # What is wrong with the criteria a receipt reports, or nil: a changed
  # criterion counts only in its new text, and has to be reported.
  def problem(changes, receipt)
    texts = %w[acceptance manual_qa].flat_map { |part| receipt.fetch(part, []) }.map { |entry| entry.fetch('criterion') }
    old = texts.find { |text| replaced?(changes, text) }
    return "the operator changed the criterion #{old.inspect}; verify and report it as #{current(changes, old).inspect} (#{FILE})" if old
    missing = changed_texts(changes).find { |text| texts.none? { |reported| key(reported) == key(text) } }
    "the receipt does not report the changed criterion #{missing.inspect} (#{FILE})" if missing
  end

  # A receipt written before a criterion changed says nothing about its new text.
  def without_replaced(changes, receipt)
    return receipt if changes.empty?
    kept = %w[acceptance manual_qa].select { |part| receipt[part] }.to_h do |part|
      [part, receipt[part].reject { |entry| replaced?(changes, entry['criterion']) }]
    end
    receipt.merge(kept)
  end

  def render(changes)
    lines = [TITLE, '', 'The operator changed these acceptance criteria after the feature was first published. ' \
      'The new text holds wherever the spec or `design.md` still has the original.']
    changes.each_with_index do |c, i|
      lines << '' << "## Change #{i + 1}, rework #{c.fetch('round')} (#{c.fetch('at')})" << ''
      lines << 'Original:' << '' << quote(c.fetch('original')) << '' << 'Now:' << '' << quote(c.fetch('changed'))
    end
    lines.join("\n") + "\n"
  end

  def quote(text)
    text.lines.map { |line| "> #{line.chomp}".rstrip }.join("\n")
  end
end
