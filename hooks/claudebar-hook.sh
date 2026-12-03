#!/bin/bash
# Touchbar Claude hook: records what each Claude Code session is doing.
# Usage (from Claude Code hooks): claudebar-hook.sh idle|working|waiting|done|end
# Writes ~/.claude/claudebar/sessions/<session_id> as: state since workStart updated tool
# Must stay silent on stdout: UserPromptSubmit output would be added to the prompt, and
# PermissionRequest output is read as a permission decision. The one exception is below: an answer
# tapped on the Touch Bar.
#
# It runs on every tool call (before and after), so the common path forks as little as possible:
# fields are read with shell string operations, plutil is only a fallback, and the session's
# folder, git branch and process chain are only looked up at the start of each turn.

state="$1"
base="$HOME/.claude/claudebar"
dir="$base/sessions"
meta="$base/meta"
[ -d "$meta" ] || mkdir -p "$dir" "$meta" 2>/dev/null

input=$(cat)
# Claude Code puts the common fields (session_id, transcript_path, cwd, hook_event_name, tool_name)
# before the event's own data, so look for them in the start of the payload only. This keeps the
# string matching cheap when tool_input / tool_response hold megabytes.
head=${input:0:8192}

# field KEY: sets $v to the string value of KEY. Matches "KEY" followed by a colon, so a string
# value that happens to read "KEY" is skipped. Values with escapes, or not found up front, go
# through plutil. Sets a variable instead of printing, so callers don't fork a subshell.
field() {
  local rest=$head
  while :; do
    case $rest in *"\"$1\""*) ;; *) break ;; esac
    rest=${rest#*\"$1\"}
    v=$rest
    while [ "${v:0:1}" = " " ]; do v=${v:1}; done
    [ "${v:0:1}" = ":" ] || continue
    v=${v:1}
    while [ "${v:0:1}" = " " ]; do v=${v:1}; done
    [ "${v:0:1}" = '"' ] || { v=""; return; }         # not a string (null, number...)
    v=${v:1}
    v=${v%%\"*}
    case $v in *\\*) break ;; esac                    # escaped characters: let plutil decode
    return
  done
  v=$(printf '%s' "$input" | plutil -extract "$1" raw -o - - 2>/dev/null) || v=""
  case $v in *"Could not extract"*) v="" ;; esac
}

field session_id; sid=$v
case $sid in "" | *[!A-Za-z0-9_-]*) sid=$(printf '%s' "$sid" | tr -cd 'A-Za-z0-9_-') ;; esac
[ -z "$sid" ] && sid=default
f="$dir/$sid"
m="$meta/$sid"

if [ "$state" = "end" ]; then
  rm -f "$f" "$m" "$base/ask/$sid".*
  exit 0
fi

field hook_event_name; event=$v
tool=""
case $event in PreToolUse | PostToolUse | PostToolUseFailure | PermissionRequest) field tool_name; tool=$v ;; esac
case $tool in *[!A-Za-z0-9_.-]*) tool=$(printf '%s' "$tool" | tr -cd 'A-Za-z0-9_.-') ;; esac

# Claude is waiting on you, not working, while it shows a question or a plan to approve.
if [ "$event" = "PreToolUse" ]; then
  case $tool in AskUserQuestion | ExitPlanMode) state=waiting ;; esac
fi

# Session info for the app: refreshed at the start and end of each turn (the branch can change
# while Claude works), or if it's missing.
case $event in SessionStart | UserPromptSubmit | Stop) refresh=1 ;; *) refresh= ;; esac
[ -f "$m" ] || refresh=1
if [ -n "$refresh" ]; then
  field transcript_path; transcript=$v
  field cwd; cwd=$v
  if [ -n "$transcript" ]; then
    # Lines 3-4 and 7: the app hosting this session (so tapping the bar can bring it forward),
    # our ancestor pids, and the Claude Code process itself (so the app notices when it's gone).
    app=""; chain=""; cpid=""
    if [ -f "$m" ] && [ "$event" != "SessionStart" ]; then
      { read -r _; read -r _; read -r app; read -r chain; read -r _; read -r _; read -r cpid; } < "$m"
    fi
    # No Claude pid yet (a session that was running when Touchbar Claude was updated): look again.
    if [ -z "$chain" ] || [ -z "$cpid" ]; then
      chain=""
      app=$(printf '%s' "${__CFBundleIdentifier:-}" | tr -cd 'A-Za-z0-9._-')
      p=$PPID; i=0; cpid=""
      while [ -n "$p" ] && [ "$p" -gt 1 ] 2>/dev/null && [ $i -lt 15 ]; do
        chain="$chain $p"
        read -r pp comm <<PS
$(ps -o ppid=,comm= -p "$p" 2>/dev/null)
PS
        # Claude Code runs hooks through sh -c, so the first ancestor that isn't a shell is Claude.
        if [ -z "$cpid" ]; then
          case ${comm##*/} in sh | bash | zsh | dash | fish | -*) ;; *) cpid=$p ;; esac
        fi
        p=$pp
        i=$((i + 1))
      done
      chain=${chain# }
    fi
    # Lines 5-6: project and git branch. Read here because this runs inside Terminal or Claude, which
    # already have access to the folder; the app reading it could bring up a macOS permission prompt.
    project=${cwd##*/}; branch=""
    if [ -n "$cwd" ]; then
      { read -r top; read -r common; read -r ref; } <<GIT
$(unset GIT_DIR GIT_WORK_TREE; git -C "$cwd" rev-parse --show-toplevel --git-common-dir --symbolic-full-name HEAD 2>/dev/null)
GIT
      case "$top" in /*) project=${top##*/} ;; esac
      case "$common" in /*/.git) common=${common%/.git}; project=${common##*/} ;; esac   # worktree: name the main repository
      case "$ref" in refs/heads/*) branch=${ref#refs/heads/} ;; esac                     # otherwise not on a branch
    fi
    printf '%s\n%s\n%s\n%s\n%s\n%s\n%s\n' "$transcript" "$cwd" "$app" "$chain" "$project" "$branch" "$cpid" > "$m"
  fi
fi

# write_state STATE: saves the session's state, keeping when its turn started.
write_state() {
  local st=$1 now since work pstate psince pwork ptool
  now=$(date +%s)
  pstate=""; psince=$now; pwork=$now; ptool=""
  [ -f "$f" ] && read -r pstate psince pwork _ ptool < "$f"
  # A notification about the same wait carries no tool name: keep the one we had.
  [ -z "$tool" ] && [ "$pstate" = "$st" ] && tool=$ptool
  since=$now; work=$now
  case "$st" in
    working)
      if [ "$pstate" = "working" ] || [ "$pstate" = "waiting" ]; then work=$pwork; fi
      [ "$pstate" = "working" ] && since=$psince
      ;;
    waiting|done)
      if [ "$pstate" = "working" ] || [ "$pstate" = "waiting" ]; then work=$pwork; fi
      [ "$pstate" = "$st" ] && since=$psince
      ;;
  esac
  printf '%s %s %s %s %s\n' "$st" "$since" "$work" "$now" "$tool" > "$f.$$.tmp" && mv -f "$f.$$.tmp" "$f"
}
write_state "$state"

# Answer buttons on the Touch Bar. Claude Code shows its own dialog while this hook runs and takes
# whichever answer comes first, so the hook hands the request to the app and waits for a tap.
# Each request gets its own files (ask/<session>.<hook pid>.json / .answer), so two requests in one
# session can't get each other's answers.
# It stops waiting when:
#   - an answer is tapped (printed as this hook's decision);
#   - the session moves on (answered in Claude, Esc, or another tool of the same turn starting);
#   - Touchbar Claude quits;
#   - Claude Code stops the hook;
#   - after 290 s, inside the 310 s hook timeout.
if [ "$event" = "PermissionRequest" ] && [ -f "$base/app.pid" ]; then
  read -r apid < "$base/app.pid"
  acomm=$(ps -o comm= -p "${apid:-0}" 2>/dev/null)   # a pid left by a crash may belong to something else now
  if [ "${acomm##*/}" = "TouchbarClaude" ]; then
    a="$base/ask/$sid.$$"
    [ -d "$base/ask" ] || mkdir -p "$base/ask"
    trap 'rm -f "$a.json" "$a.tmp" "$a.answer"' EXIT
    # Stopped by Claude Code (its dialog was answered first): the bar shouldn't keep saying "Needs you".
    trap 'write_state working; exit 0' TERM INT HUP
    printf '%s' "$input" > "$a.tmp" && mv -f "$a.tmp" "$a.json"
    limit=$((SECONDS + 290))
    while [ $SECONDS -lt $limit ]; do
      if [ -f "$a.answer" ]; then
        cat "$a.answer"
        write_state working   # Claude carries on (allowed) or reads the denial: it's working again
        break
      fi
      kill -0 "$apid" 2>/dev/null || break
      read -r st _ < "$f" || break
      [ "$st" = "waiting" ] || break
      sleep 0.2
    done
  fi
fi
exit 0
