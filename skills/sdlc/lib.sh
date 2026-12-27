# shellcheck shell=bash
# Shared by guard.sh, on-pr-create.sh, preflight.sh, agent-team/away.sh, sdlc/chain/run.sh,
# merge-gate.sh, guards/guards.sh, factory/run.sh, release/land.sh, deliver/local-checks.sh and daily-triage/gather.sh. Source it; it defines functions only.

guard_switches() { echo "${SDLC_KIT_HOME:-$HOME/.claude/sdlc-kit}/guards"; }

guard_profile() { cat "$(guard_switches)/profile" 2>/dev/null || echo relaxed; }

guard_on() { [ "$(cat "$(guard_switches)/$1" 2>/dev/null)" != off ]; }

# Directory a tool call acts on. In-session sdlc-factory workers share the parent session's cwd,
# so the repo comes from a tool's dir flag (`git -C`, `npm --prefix`, `yarn --cwd`, `cargo --manifest-path`, …),
# a leading `cd <dir>` or the edited file's path.
target_dir() {
  local cwd=$1 cmd=$2 path=$3 d
  if [ -n "$path" ]; then
    d=$(dirname "$path")
  else
    d=$(head -1 <<<"$cmd" | grep -oE -- '((git( +-c +[^ ]+)*|pnpm|make|go) +-C|--prefix|--cwd|--dir|--directory|--manifest-path|gradlew +-p|mvnw? +-f|^\(? *cd) +[^ ;&|)]+' | head -1 | sed -E 's/.* +//')
    d=${d//\"/}
    d=${d//\'/}
  fi
  [ -n "$d" ] || d=$cwd
  while [ -n "$d" ] && [ "$d" != / ] && [ ! -d "$d" ]; do d=$(dirname "$d"); done
  echo "${d:-.}"
}

# Directories the commands of a Bash call may run in: every `cd`/`pushd` target that is a git repo, and the session cwd.
# The cwd is left out only when the call starts with a plain `cd <repo dir>` followed by `&&`, `;` or a newline and no
# other move (`cd -`, `popd`, a variable or unknown target, a dir flag holding a variable) is on it. $3 is the command_words output; its order is not relied on.
line_dirs() {
  local cwd=$1 u=$'\x1f' lead=$'^[[:space:]]*cd[[:space:]]+[^[:space:];&|()<>]+[[:space:]]*(&&|;|\n)' keep='' out='' t base found
  [[ $2 =~ $lead ]] || keep=1
  ! LC_ALL=C grep -qE "$u(popd$u|(cd|pushd)$u\$|(-C|--prefix|--cwd|--dir|--directory|--manifest-path)${u}[^$u]*[\$\`])" <<<"$3" || keep=1
  while IFS= read -r t; do
    t=${t/#\~/$HOME} found=''
    case "$t" in
      -|*[\$\`]*) ;;
      /*) ! git -C "$t" rev-parse --git-dir >/dev/null 2>&1 || { out="$out$t"$'\n'; found=1; } ;;
      *) while IFS= read -r base; do
          [ -n "$base" ] && git -C "$base/$t" rev-parse --git-dir >/dev/null 2>&1 || continue
          out="$out$base/$t"$'\n'; found=1
        done <<<"$cwd"$'\n'"$out" ;;
    esac
    [ -n "$found" ] || keep=1
  done < <(LC_ALL=C sed -nE "s/.*$u(cd|pushd)$u((-[LPe@]+|--)$u)*([^$u]+)$u.*/\4/p" <<<"$3")
  [ -z "$keep" ] && [ -n "$out" ] || out="$out$cwd"
  awk 'NF && !seen[$0]++' <<<"$out"
}

# Directories one parsed command ($1, a command_words line) may run in: its own dir flag (`git -C`, `npm --prefix`, …)
# when that is a git repo, else the line's dirs ($2, from line_dirs).
command_dirs() {
  local u=$'\x1f' flags='--prefix|--cwd|--dir|--directory|--manifest-path' list w prev='' own='' base d out=''
  ! LC_ALL=C grep -qE "$u([^$u]*/)?(git|pnpm|make|go)$u" <<<"$1" || flags="$flags|-C"
  ! LC_ALL=C grep -qE "$u([^$u]*/)?gradlew$u" <<<"$1" || flags="$flags|-p"
  ! LC_ALL=C grep -qE "$u([^$u]*/)?mvnw?$u" <<<"$1" || flags="$flags|-f"
  IFS=$u read -ra list <<<"$1"
  for w in ${list[@]+"${list[@]}"}; do
    if [[ $prev =~ ^($flags)$ ]]; then
      w=${w/#\~/$HOME}
      case "$w" in /*) own=$w ;; *) own="${own:+$own/}$w" ;; esac
    fi
    prev=$w
  done
  case "$own" in ''|*[\$\`]*) echo "$2"; return ;; /*) base='' ;; *) base=$2 ;; esac
  while IFS= read -r d; do
    d="${d:+$d/}$own"
    [ -d "$d" ] || d=$(dirname "$d")
    ! git -C "$d" rev-parse --git-dir >/dev/null 2>&1 || out="$out$d"$'\n'
  done <<<"$base"
  [ -n "$out" ] || out=$2
  awk 'NF && !seen[$0]++' <<<"$out"
}

main_checkout() {
  local top git_dir common_dir worktree
  top=$(git -C "$1" rev-parse --show-toplevel 2>/dev/null) || { echo "$1"; return; }
  git_dir=$(git -C "$1" rev-parse --path-format=absolute --git-dir)
  common_dir=$(git -C "$1" rev-parse --path-format=absolute --git-common-dir)
  [ "$git_dir" = "$common_dir" ] && { echo "$top"; return; }
  worktree=$(git config --file "$common_dir/config" core.worktree 2>/dev/null)
  if [ -n "$worktree" ]; then
    (cd "$common_dir" && cd "$worktree" && pwd -P)
  elif [ "$(basename "$common_dir")" = .git ]; then
    dirname "$common_dir"
  else
    git -C "$1" worktree list --porcelain | sed -n '1s/^worktree //p'
  fi
}

origin_repo() { git -C "$1" remote get-url origin 2>/dev/null | sed -E 's#^.*[:/]([^/]+/[^/]+)$#\1#; s#\.git$##'; }

uncommitted() {
  git -C "$1" status --porcelain --untracked-files=all -- ':(top,exclude).sdlc' ':(top,exclude).prove-it' ':(top,exclude)node_modules.relink' \
    | LC_ALL=C grep -vE '^\?\? "?(.*/)?(\.DS_Store|Thumbs\.db|desktop\.ini)"?$'
}

sous_project() {
  local project
  project=$(bash "$(dirname "${BASH_SOURCE[0]}")/config.sh" "$1" --repo .sous.project 2>/dev/null)
  [ -n "$project" ] || project=$(sed -nE 's/^[-* ]*Sous project:[* ]*([A-Z0-9]+).*/\1/p' "$1/AGENTS.md" "$1/CLAUDE.md" 2>/dev/null | head -1)
  echo "$project"
}

branch_key() { git -C "$1" rev-parse --abbrev-ref HEAD 2>/dev/null | grep -oE '[A-Z]+-[0-9]+' | head -1; }

# Does a Claude Code permission rule body (inside `Bash(...)`) match a command?
# `:*` and a trailing ` *` are word-boundary prefixes; any other `*` is a glob.
# shellcheck disable=SC2053
rule_matches() {
  local p=$1 c=$2
  case "$p" in
    *:\*) p=${p%:\*} ;;
    *" *") p=${p% \*} ;;
    *) [[ $c == $p ]]; return ;;
  esac
  [[ $c == $p || $c == $p" "* ]]
}

# Each segment of the command's first line, with tool dir flags (`git -C <dir>`, `npm --prefix <dir>`, …)
# and a wrapping `(cd <dir> && …)` subshell dropped,
# so repo rules like `git commit *` still match how sdlc workers write commands.
# ponytail: splits on && || ; | only; quoted operators and subshells are not parsed.
segments() {
  local s=${1%%$'\n'*} nl=$'\n'
  s=${s//&&/$nl}; s=${s//||/$nl}; s=${s//;/$nl}; s=${s//|/$nl}
  sed -E 's/^[ (]+//; s/[ )]+$//
    s/^(git|pnpm|make|go) +-C +[^ ]+/\1/; s/^pnpm +--dir +[^ ]+/pnpm/; s/^npm +--prefix +[^ ]+/npm/
    s/^(yarn|bun) +--cwd +[^ ]+/\1/; s/^uv +--directory +[^ ]+/uv/
    s/^((\.\/)?gradlew) +-p +[^ ]+/\1/; s/^((\.\/)?mvnw?) +-f +[^ ]+/\1/' <<<"$s"
}

command_words() {
  local u=$'\x1f' words
  words=$(LC_ALL=C awk -f "$(dirname "${BASH_SOURCE[0]}")/command-words.awk" <<<"$1" 2>/dev/null) || words="$u${1//[[:space:]]/$u}$u"
  LC_ALL=C awk -F"$u" -v OFS="$u" '{
    for (changed = pass = 1; changed && pass < NF; pass++) {
      changed = 0
      for (i = 3; i < NF; i++) if ($(i - 1) == "-c" && match(tolower($i), /^alias\.[^=]+=!?/)) {
        name = substr($i, 7, index($i, "=") - 7); value = substr($i, RLENGTH + 1); gsub(/[ \t]+/, OFS, value)
        for (j = i + 1; j < NF; j++) if (tolower($j) == tolower(name) && $j != value) { $j = value; changed = 1 }
      }
    }
    print
  }' <<<"$words"
}

repo_marker() {
  local common session=${3:-} marker owner
  common="$(git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
  [ -n "$common" ] || return 0
  # shellcheck disable=SC2086
  while IFS= read -r marker; do
    owner="$(sed -n 2p "$marker")"
    if [ -z "$owner" ] || [ -z "$session" ] || [ "$owner" = "$session" ]; then echo "$marker"; return 0; fi
  done < <(grep -lxF "$common" "${SDLC_GUARD_DIR:-/tmp/sdlc-guard}"/$2 2>/dev/null)
}

# The factory marker of the repo a gh command names, when the run is this session's and the cwd is some other repo.
named_repo_marker() {
  local named marker owner url
  named=$(grep -oE '(--repo[ =]|-R +|repos/|github\.com/)[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+' <<<"$1" | sed -E 's#^(--repo[ =]|-R +|repos/|github\.com/)##')
  [ -n "$named" ] && [ -n "$2" ] || return 0
  for marker in "${SDLC_GUARD_DIR:-/tmp/sdlc-guard}"/factory-*.run; do
    [ -f "$marker" ] || continue
    owner="$(sed -n 2p "$marker")"
    [ "$owner" = "$2" ] || continue
    url="$(git --git-dir="$(head -1 "$marker")" remote get-url origin 2>/dev/null)"
    url="$(sed -E 's#\.git/?$##; s#^.*[:/]([^/]+/[^/]+)$#\1#' <<<"$url")"
    grep -qixF -- "${url:-none}" <<<"$named" && { echo "$marker"; return 0; }
  done
  return 0
}

arm_marker() {
  local g="${SDLC_GUARD_DIR:-/tmp/sdlc-guard}" common
  common="$(git -C "$2" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || { echo "$2 is not a git repo" >&2; return 1; }
  mkdir -p "$g"
  printf '%s\n' "$common" ${CLAUDE_CODE_SESSION_ID:+"$CLAUDE_CODE_SESSION_ID"} > "$g/$1"
  echo "$g/$1"
}

disarm_marker() {
  local base="${SDLC_GUARD_DIR:-/tmp/sdlc-guard}/${1%.*}"
  [ -f "$base.denied" ] && cat "$base.denied"
  rm -f "${SDLC_GUARD_DIR:-/tmp/sdlc-guard}/$1" "$base.denied" "$base.allow-workflows" "$base.allow-push"
}
