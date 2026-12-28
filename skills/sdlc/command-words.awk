# Splits shell text into its commands: one per line, words between \037 with quotes removed, so a guard can tell a flag
# from prose in a quoted title or body. Text inside $(…), `…`, `bash -c` and `eval` is listed as commands of its own.
# A newline inside quotes or nested text is kept as \036 until output, so a comment ends there and the next line is still read.
# Heredoc bodies and comments are dropped, but a heredoc that a shell runs or that never closes is read as commands, and so is a $(…) on a line of an unquoted one.
# Words piped or here-stringed into a shell and a trap's command are read as commands too. Not a full parser: variables stay as written.

function top() { return substr(modes, length(modes)) }
function push(mode) { modes = modes mode }
function pop() { modes = substr(modes, 1, length(modes) - 1) }
function raw() { return modes ~ /[PB]/ }
function add(text) { word = word text; in_word = 1 }
function to_shell(text) { return text ~ /^([A-Za-z_][A-Za-z0-9_]*=[^\037]*\037)*([^\037]*\/)?(ba|da|k|z)?sh\037/ }
function runs_next(flag) { return flag ~ /^(-[a-z]*c|eval|trap)$/ || (flag ~ /^-[A-Za-z]*c[A-Za-z]*$/ && to_shell(command)) }

function end_word(  inner) {
  if (!in_word) return
  command = command word "\037"
  inner = word
  if (sub(/^[^`$]*(\$[^(`][^`$]*)*(\$\(|`)/, "", inner)) nested[++nested_count] = inner
  if (runs_next(last) || (last == "<<<" && to_shell(command))) nested[++nested_count] = word
  else if (word ~ /^<<<./ && to_shell(command)) nested[++nested_count] = substr(word, 4)
  if (word !~ /^-/ || !runs_next(last) || !(to_shell(command) || last ~ /^(eval|trap)$/)) last = word
  word = ""; in_word = 0
}

function end_command(separator,  fed, k) {
  end_word()
  if (piped != "" && to_shell(command)) for (k = split(piped, fed, "\037"); k > 0; k--) nested[++nested_count] = fed[k]
  if (command != "" || separator == "|") piped = separator == "|" ? command : ""
  gsub(/\036/, " ", command)
  if (command != "") print "\037" command
  command = ""; last = ""
}

function reset() { modes = "N"; word = command = last = heredoc = piped = ""; in_word = 0 }

function runs_shell(text) {
  return text ~ /(^|[^A-Za-z0-9_.$-])(ba|da|k|z)?sh([ \t]+([-+][^ \t]*|pipefail|errexit|nounset|[0-9&]*[<>]+[ \t]*[^ \t]+))*([ \t]+-[a-z]*s[ \t].*|[ \t]*($|[;&|)#]))/ || text ~ /\|[ \t]*\\?$/
}

function before_heredoc(  finished, open) {
  finished = command; open = word
  if (top() == "P") gsub(/"[^"]*"|'[^']*'/, "_", open)
  else { finished = finished open; open = "" }
  gsub(/[^A-Za-z0-9_\037\/.$<>&=+-]/, "_", finished)
  gsub(/\037/, " ", finished)
  return finished open
}

function open_heredoc(rest,  size) {
  if (!match(rest, /^<<-?[ \t]*("[^"]+"|'[^']+'|[^ \t;&|<>()"']+)/)) return 0
  size = RLENGTH
  heredoc = substr(rest, 1, size)
  sub(/^<<-?[ \t]*/, "", heredoc)
  expands = !gsub(/["'\\]/, "", heredoc)
  dropped_count = 0
  for_shell = runs_next(last) || runs_shell(before_heredoc() " " substr(rest, size + 1))
  return size
}

function close_heredoc(  k, inner) {
  heredoc = ""
  if (!for_shell) {
    for (k = 1; expands && k <= dropped_count; k++) {
      inner = dropped[k]
      gsub(/\\./, "", inner)
      if (sub(/^[^`$]*(\$[^(`][^`$]*)*(\$\(|`)/, "", inner)) nested[++nested_count] = inner
    }
    return
  }
  for (k = 1; k <= dropped_count; k++) {
    while (k < dropped_count && sub(/\\$/, "", dropped[k])) { dropped[k + 1] = dropped[k] dropped[k + 1]; k++ }
    nested[++nested_count] = dropped[k]
  }
}

function arithmetic(start, rest,  end) {
  if (start != "$((" && (substr(start, 1, 2) != "((" || top() != "N" || in_word)) return 0
  end = index(rest, "))")
  return end ? end + 1 : 0
}

function scan(line,  i, n, c, following, mode, skipped) {
  n = length(line)
  for (i = 1; i <= n; i++) {
    c = substr(line, i, 1); following = substr(line, i + 1, 1); mode = top()
    if (mode == "S") {
      if (c == "'") { pop(); if (raw()) add(c) } else add(c == "`" && !raw() ? "'" : c)
    } else if (mode == "A") {
      if (c == "\\" && i < n) { add(raw() ? c following : (following == "n" ? "\036" : (following == "t" ? " " : following))); i++ }
      else if (c == "'") { pop(); if (raw()) add(c) }
      else add(c)
    } else if (c == "\\") {
      if (i == n) return
      add(raw() ? c following : (following == "`" ? "'" : following)); i++
    } else if ((skipped = arithmetic(substr(line, i, 3), substr(line, i)))) {
      add("0"); i += skipped - 1
    } else if (mode == "B") {
      if (c == "`") pop()
      add(c)
    } else if (mode == "D") {
      if (c == "\"") { pop(); if (raw()) add(c) }
      else if (c == "$" && following == "(") { push("P"); add("$("); i++ }
      else if (c == "`") { push("B"); add(c) }
      else add(c)
    } else if (c == "$" && following == "$") {
      add("$$"); i++
    } else if (substr(line, i, 3) == "<<<") {
      if (mode == "N" && word ~ /[^0-9&<>]/) end_word()
      add("<<<"); i += 2
    } else if (c == "<" && following == "<" && (skipped = open_heredoc(substr(line, i)))) {
      i += skipped - 1
    } else if (mode == "P") {
      if (c == "$" && following == "'") { push("A"); add(c); c = following; i++ }
      else if (c == "'") push("S")
      else if (c == "\"") push("D")
      else if (c == "(") push("P")
      else if (c == ")") pop()
      add(c)
    } else if (c == " " || c == "\t") end_word()
    else if (c == "$" && following == "'") { push("A"); in_word = 1; i++ }
    else if (c == "$" && following == "\"") continue
    else if (c == "'") { push("S"); in_word = 1 }
    else if (c == "\"") { push("D"); in_word = 1 }
    else if (c == "`") { push("B"); add(c) }
    else if (c == "$" && following == "(") { push("P"); add("$("); i++ }
    else if (c == "#" && !in_word) { skipped = index(substr(line, i), "\036"); if (!skipped) break; i += skipped - 2 }
    else if (c == "<" || c == ">") {
      if (word ~ /[^0-9&<>]/) end_word()
      add(c)
      if (c == ">" && following == "|") i++
    }
    else if (c == "&" && (following == ">" || word ~ /[<>]$/)) {
      if (word ~ /[^0-9&<>]/) end_word()
      add(c)
    }
    else if (c ~ /[;&|()\036]/) end_command(c)
    else add(c)
  }
  if (top() == "N") end_command()
  else add("\036")
}

BEGIN { reset() }
heredoc != "" { sub(/^\t+/, ""); if ($0 == heredoc) close_heredoc(); else dropped[++dropped_count] = $0; next }
{ scan($0) }
END {
  end_command()
  if (heredoc != "") {
    reset()
    for (k = 1; k <= dropped_count; k++) scan(dropped[k])
    end_command()
  }
  for (k = 1; k <= nested_count; k++) { reset(); scan(nested[k]); end_command() }
}
