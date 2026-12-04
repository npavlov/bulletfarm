# shellcheck shell=bash
# The TOML subset shared by review orders and project profiles.
# bf_toml_tokens FILE CONTEXT — parse the TOML subset. Prints, tab-separated:
#   T LINE TABLE                  a [table] header
#   K LINE PATH TYPE JSON         a key: PATH is table.key, TYPE is string,
#                                 integer, boolean or array, JSON its value
#   E LINE MESSAGE                the first syntax error; nothing follows it
bf_toml_tokens() {
  LC_ALL=C awk -v document="$2" '
    { sub(/\r$/, ""); lines[++n] = $0 }

    function ch() { return substr(lines[L], P, 1) }
    function fail(m) { if (!failed) { failed = 1; errline = L; errmsg = m } }
    function skip_ws() { while (ch() == " " || ch() == "\t") P++ }

    # Inside an array: blanks, comments and line ends are all whitespace.
    function arr_ws(   c) {
      while (1) {
        skip_ws()
        c = ch()
        if (c == "" || c == "#") {
          if (L >= n) { L = arrline; fail("array is never closed (missing ])"); return }
          L++; P = 1
          continue
        }
        return
      }
    }

    function basic_string(   out, c, e, hex) {
      P++
      if (substr(lines[L], P, 2) == "\"\"") { fail("multi-line strings (\"\"\") are not used in " document); return "" }
      out = ""
      while (1) {
        c = ch()
        if (c == "") { fail("string is never closed (missing \")"); return "" }
        if (c == "\"") { P++; break }
        if (c == "\\") {
          P++; e = ch()
          if (e == "\"") out = out "\\\""
          else if (e == "\\") out = out "\\\\"
          else if (e == "n") out = out "\\n"
          else if (e == "t") out = out "\\t"
          else if (e == "r") out = out "\\r"
          else if (e == "b") out = out "\\b"
          else if (e == "f") out = out "\\f"
          else if (e == "u") {
            hex = substr(lines[L], P + 1, 4)
            if (hex !~ /^[0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f]$/ || hex ~ /^[dD][89abAB]/) {
              fail("bad \\u escape: write four hex digits of a character"); return ""
            }
            out = out "\\u" hex; P += 4
          }
          else if (e == "U") { fail("\\U escapes are not supported here; write the character itself"); return "" }
          else { fail("bad escape \\" e " in a string (use \\\\ for a backslash, or a '\''literal'\'' string)"); return "" }
          P++
          continue
        }
        if (c == "\t") { out = out "\\t"; P++; continue }
        if (c ~ /[[:cntrl:]]/) { fail("control character in a string"); return "" }
        out = out c; P++
      }
      vtype = "string"
      return "\"" out "\""
    }

    function literal_string(   out, c) {
      P++
      if (substr(lines[L], P, 2) == "'\'''\''") { fail("multi-line strings ('\'''\'''\'') are not used in " document); return "" }
      out = ""
      while (1) {
        c = ch()
        if (c == "") { fail("string is never closed (missing '\'')"); return "" }
        if (c == "'\''") { P++; break }
        if (c == "\\") out = out "\\\\"
        else if (c == "\"") out = out "\\\""
        else if (c == "\t") out = out "\\t"
        else if (c ~ /[[:cntrl:]]/) { fail("control character in a string"); return "" }
        else out = out c
        P++
      }
      vtype = "string"
      return "\"" out "\""
    }

    function array(   out, count, c, s) {
      arrline = L
      P++
      out = ""; count = 0
      while (1) {
        arr_ws(); if (failed) return ""
        c = ch()
        if (c == "]") { P++; break }
        if (c == "\"") s = basic_string()
        else if (c == "'\''") s = literal_string()
        else if (c == "[") { fail("nested arrays are not used in " document); return "" }
        else { fail("arrays in " document " hold strings only, in quotes"); return "" }
        if (failed) return ""
        out = out (count ? "," : "") s; count++
        arr_ws(); if (failed) return ""
        c = ch()
        if (c == ",") { P++; continue }
        if (c == "]") { P++; break }
        fail("expected , or ] in the array"); return ""
      }
      vtype = "array"
      return "[" out "]"
    }

    function value(   c, tok) {
      c = ch()
      if (c == "\"") return basic_string()
      if (c == "'\''") return literal_string()
      if (c == "[") return array()
      if (c == "{") { fail("inline tables ({ ... }) are not used in " document "; use a [table]"); return "" }
      if (c == "" || c == "#") { fail("missing value after ="); return "" }
      tok = ""
      while (ch() != "" && ch() !~ /[ \t,#]/) { tok = tok ch(); P++ }
      if (tok == "true" || tok == "false") { vtype = "boolean"; return tok }
      if (tok ~ /^-?(0|[1-9][0-9]*)$/) {
        if (length(tok) > 15) { fail("integer " tok " is too large"); return "" }
        vtype = "integer"; return tok
      }
      if (tok ~ /^[A-Za-z]/) { fail("unquoted text " tok ": strings need quotes, e.g. \"" tok "\""); return "" }
      fail("unsupported value " tok ": use a \"string\", a whole number, true/false or [\"a\", \"list\"]")
      return ""
    }

    function header(   name) {
      P++
      if (ch() == "[") { fail("arrays of tables ([[...]]) are not used in " document); return }
      skip_ws()
      name = ""
      while (ch() != "" && ch() ~ /[A-Za-z0-9_.-]/) { name = name ch(); P++ }
      skip_ws()
      if (ch() != "]" || name !~ /^[A-Za-z0-9_-]+(\.[A-Za-z0-9_-]+)*$/) {
        fail("bad table header: write [name] or [name.sub] with letters, digits, _ and -"); return
      }
      P++
      if (name in tline) { fail("table [" name "] appears twice (first on line " tline[name] ")"); return }
      if (name in kline) { fail("[" name "] is already a key (line " kline[name] ")"); return }
      tline[name] = L
      table = name
      printf "T\t%d\t%s\n", L, name
    }

    function keyval(   key, path, start, v) {
      key = ""
      while (ch() != "" && ch() ~ /[A-Za-z0-9_-]/) { key = key ch(); P++ }
      if (key == "") {
        if (ch() == "\"" || ch() == "'\''") fail("quoted keys are not used in " document "; write the key bare")
        else fail("expected a key or a [table], found: " substr(lines[L], P))
        return
      }
      skip_ws()
      if (ch() == ".") { fail("dotted keys are not used in " document "; put " key " under its [table]"); return }
      if (ch() != "=") { fail("expected = after " key); return }
      P++; skip_ws()
      path = (table == "") ? key : table "." key
      if (path in kline) { fail(key " is set twice in " (table == "" ? "the file" : "[" table "]") " (first on line " kline[path] ")"); return }
      if (path in tline) { fail(key " is already a table (line " tline[path] ")"); return }
      start = L
      v = value()
      if (failed) return
      kline[path] = start
      printf "K\t%d\t%s\t%s\t%s\n", start, path, vtype, v
    }

    END {
      L = 1; table = ""
      while (L <= n && !failed) {
        P = 1
        skip_ws()
        c = ch()
        if (c == "" || c == "#") { L++; continue }
        if (c == "[") header(); else keyval()
        if (failed) break
        skip_ws()
        c = ch()
        if (c != "" && c != "#") { fail("unexpected text after the value: " substr(lines[L], P)); break }
        L++
      }
      if (failed) printf "E\t%d\t%s\n", errline, errmsg
    }
  ' "$1"
}
