# Point CITY's files that name the pack at SOURCE at INSTALLED: pack.toml and
# the gate scripts of earlier runs, which also get PATH_LINE, the line that gives
# a gate the operator's tools (lib/gate-env.sh). Prints one line per change.
require 'shellwords'
require 'tempfile'

city, source, installed, path_line = ARGV

# Replace the file whole: gc reads it at any moment, and a running gate keeps
# reading the script it started.
def replace(file, text)
  Tempfile.create('.upgrade-', File.dirname(file)) do |tmp|
    tmp.write(text)
    tmp.flush
    tmp.chmod(File.stat(file).mode & 0o777)
    File.rename(tmp.path, file)
  end
end

pack = File.join(city, 'pack.toml')
text = File.read(pack)
literal = '"' + installed.gsub(/["\\]/) { |c| "\\#{c}" } + '"'
if source.to_s.empty?
  moved = text.sub(/^[ \t]*\[imports\.bulletfarm\][^\n]*\n/) { |header| "#{header}source = #{literal}\n" }
  moved = "#{text.chomp}\n\n[imports.bulletfarm]\nsource = #{literal}\n" if moved == text
else
  moved = text.sub(/^([ \t]*\[imports\.bulletfarm\][^\n]*\n(?:(?![ \t]*\[)[^\n]*\n)*?[ \t]*source[ \t]*=[ \t]*)(?:"[^"\n]*"|'[^'\n]*')/) { $1 + literal }
end
if moved != text
  replace(pack, moved)
  puts "pack.toml names #{installed} (was #{source.to_s.empty? ? 'nothing' : source})"
end

# A gate names the pack that installed it. One whose version was removed could
# only fail; one that names the pack the city leaves would check the work of
# agents that already follow the new one.
old = [source, (File.realpath(source) if !source.to_s.empty? && File.exist?(source))].compact
        .reject { |path| path.empty? || path == installed || path.include?('://') }.uniq
target = Shellwords.escape(installed) + '/'
gates = Dir.glob(File.join(city, '.gc', 'bulletfarm', '*-gates', '**', '*.sh')).count do |gate|
  script = File.read(gate)
  fixed = old.reduce(script) { |body, path| body.gsub(Shellwords.escape(path) + '/', target) }
  fixed = fixed.gsub(%r{(/(?:\\.|[^\s\\'"])*/libexec/bulletfarm/build\.[A-Za-z0-9]+)/}) do |match|
    File.directory?(Shellwords.split($1).first) ? match : target
  end
  fixed = fixed.sub(/\A(#![^\n]*\n)/) { "#{$1}#{path_line}\n" } unless fixed.include?(path_line)
  next false if fixed == script
  replace(gate, fixed)
  true
end
puts "#{gates} gate script#{'s' unless gates == 1} of earlier runs updated" if gates.positive?

config = File.join(city, 'city.toml')
text = File.read(config)
unless text.gsub(/^[ \t]*#.*$/, '').include?('mol-dog-stale-db')
  if text.match?(/^[ \t]*\[orders\]/)
    puts 'city.toml has its own [orders] table, left as it is: add skip = ["mol-dog-stale-db"] to it to stop the model session gc starts every four hours'
  else
    template = File.read(File.join(__dir__, '..', '..', 'city', 'city.toml.in'))
    replace(config, "#{text.chomp}\n\n#{template[/(?:^#[^\n]*\n)+\[orders\]\n[^\n]*\n/]}")
    puts "city.toml turns off gc's order mol-dog-stale-db; the pack's order dolt-cleanup does its work without a model"
  end
end
