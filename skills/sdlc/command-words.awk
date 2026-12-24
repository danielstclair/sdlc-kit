# Splits shell text into its commands: one per line, words between \037 with quotes removed, so a guard can tell a flag
# from prose in a quoted title or body. Text inside $(…), `…`, `bash -c` and `eval` is listed as commands of its own.
# Heredoc bodies and comments are dropped. Not a full parser: variables stay as written.

function top() { return substr(modes, length(modes)) }
function push(mode) { modes = modes mode }
function pop() { modes = substr(modes, 1, length(modes) - 1) }
function raw() { return modes ~ /[PB]/ }
function add(text) { word = word text; in_word = 1 }

function end_word(  inner) {
  if (!in_word) return
  command = command word "\037"
  inner = word
  if (sub(/^[^`$]*(\$[^(`][^`$]*)*(\$\(|`)/, "", inner)) nested[++nested_count] = inner
  else if (last ~ /^(-[a-z]*c|eval)$/) nested[++nested_count] = word
  last = word; word = ""; in_word = 0
}

function end_command() {
  end_word()
  if (command != "") print "\037" command
  command = ""; last = ""
}

function reset() { modes = "N"; word = command = last = heredoc = ""; in_word = 0 }

function open_heredoc(rest) {
  if (!match(rest, /^<<-?[ \t]*["'\\]?[A-Za-z_0-9]+["']?/)) return 0
  heredoc = substr(rest, 1, RLENGTH)
  gsub(/[^A-Za-z_0-9]/, "", heredoc)
  return RLENGTH
}

function scan(line,  i, n, c, following, mode, skipped) {
  n = length(line)
  for (i = 1; i <= n; i++) {
    c = substr(line, i, 1); following = substr(line, i + 1, 1); mode = top()
    if (mode == "S") {
      if (c == "'") { pop(); if (raw()) add(c) } else add(c)
    } else if (c == "\\") {
      if (i == n) return
      add(raw() ? c following : (following == "`" ? "'" : following)); i++
    } else if (mode == "B") {
      if (c == "`") pop()
      add(c)
    } else if (mode == "D") {
      if (c == "\"") { pop(); if (raw()) add(c) }
      else if (c == "$" && following == "(") { push("P"); add("$("); i++ }
      else if (c == "`") { push("B"); add(c) }
      else add(c)
    } else if (c == "<" && following == "<" && substr(line, i + 2, 1) != "<" && (skipped = open_heredoc(substr(line, i)))) {
      i += skipped - 1
    } else if (mode == "P") {
      if (c == "'") push("S")
      else if (c == "\"") push("D")
      else if (c == "(") push("P")
      else if (c == ")") pop()
      add(c)
    } else if (c == " " || c == "\t") end_word()
    else if (c == "'") { push("S"); in_word = 1 }
    else if (c == "\"") { push("D"); in_word = 1 }
    else if (c == "`") { push("B"); add(c) }
    else if (c == "$" && following == "(") { push("P"); add("$("); i++ }
    else if (c == "#" && !in_word) break
    else if (c == "&" && (following == ">" || word ~ /[<>]$/)) add(c)
    else if (c ~ /[;&|()]/) end_command()
    else add(c)
  }
  if (top() == "N") end_command()
  else add(top() == "P" ? ";" : " ")
}

BEGIN { reset() }
heredoc != "" { sub(/^\t+/, ""); if ($0 == heredoc) heredoc = ""; next }
{ scan($0) }
END {
  end_command()
  for (k = 1; k <= nested_count; k++) { reset(); scan(nested[k]); end_command() }
}
