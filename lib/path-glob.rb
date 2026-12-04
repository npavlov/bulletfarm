# Ruby's fnmatch treats a trailing ** like a single star. A final **/*
# expresses every descendant, including dotfiles, in the canonical dialect.
def bf_path_matches?(glob, path)
  return true if glob == '**'
  glob = "#{glob}/*" if glob.end_with?('/**')
  File.fnmatch?(glob, path, File::FNM_PATHNAME | File::FNM_DOTMATCH)
end
