#!/bin/sh
# Touchbar Claude hook: records what each Claude Code session is doing.
# Usage: idle|working|thinking|compacting|compactend|interrupted|waiting|nudge|oops|denied|done|broken|end
# Writes ~/.claude/claudebar/sessions/<session_id> as: state since workStart updated tool agents ("-" = no tool)
# Must stay silent on stdout (UserPromptSubmit output would be added to the prompt).

state="$1"
dir="$HOME/.claude/claudebar/sessions"
mkdir -p "$dir" 2>/dev/null

input=$(cat)
field() { printf '%s' "$input" | plutil -extract "$1" raw -o - - 2>/dev/null || true; }
sid=$(field session_id)
case "$sid" in *"Could not extract"*) sid="" ;; esac
tool=$(field tool_name)
case "$tool" in *"Could not extract"*) tool="" ;; esac
tool=$(printf '%s' "$tool" | tr -cd 'A-Za-z0-9_.-')
[ -z "$sid" ] && sid=default
sid=$(printf '%s' "$sid" | tr -cd 'A-Za-z0-9_-')
f="$dir/$sid"

# Remember where this session's transcript lives (the app reads model + token usage from it).
meta="$HOME/.claude/claudebar/meta"
transcript=$(field transcript_path); case "$transcript" in *"Could not extract"*) transcript="" ;; esac
cwd=$(field cwd); case "$cwd" in *"Could not extract"*) cwd="" ;; esac
if [ -n "$transcript" ] && [ "$state" != "end" ]; then
  mkdir -p "$meta" 2>/dev/null
  # Lines 3-4: the app hosting this session (so tapping the bar can bring it forward).
  # Worked out once per session: bundle id the app passed down, and our ancestor pids.
  app=""; chain=""
  if [ -f "$meta/$sid" ]; then
    app=$(sed -n 3p "$meta/$sid"); chain=$(sed -n 4p "$meta/$sid")
  fi
  if [ -z "$chain" ]; then
    app=$(printf '%s' "${__CFBundleIdentifier:-}" | tr -cd 'A-Za-z0-9._-')
    p=$PPID; i=0
    while [ -n "$p" ] && [ "$p" -gt 1 ] 2>/dev/null && [ $i -lt 15 ]; do
      chain="$chain $p"
      p=$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ')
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
  printf '%s\n%s\n%s\n%s\n%s\n%s\n' "$transcript" "$cwd" "$app" "$chain" "$project" "$branch" > "$meta/$sid"
fi

if [ "$state" = "end" ]; then
  rm -f "$f" "$HOME/.claude/claudebar/meta/$sid"
  exit 0
fi

# SessionStart(source=compact) fires after a compaction, often mid-turn: PostCompact already handles that.
if [ "$state" = "idle" ]; then
  src=$(field source); [ "$src" = "compact" ] && exit 0
fi

now=$(date +%s)
pstate=""; psince=$now; pwork=$now; pupd=""; ptool=""; pagents=0
if [ -f "$f" ]; then
  read -r pstate psince pwork pupd ptool pagents _rest < "$f"
fi
case "$pagents" in ''|*[!0-9]*) pagents=0 ;; esac
busy() { case "$1" in working|thinking|compacting|waiting|oops|denied) return 0 ;; esac; return 1; }

# What kind of shell command is it? Lets the Touch Bar tell testing, installing and shipping apart.
if { [ "$state" = "working" ] || [ "$state" = "thinking" ]; } && [ "$tool" = "Bash" ]; then
  cmd=$(field tool_input.command | tr 'A-Z' 'a-z' | tr -d '\n' | cut -c1-400)
  case "$cmd" in *"Could not extract"*) cmd="" ;; esac
  if   printf '%s' "$cmd" | grep -Eq 'git (commit|push)|gh (pr|release) |npm publish|docker push|(vercel|netlify|wrangler|fly|firebase|railway|heroku).* deploy|(vercel|netlify) .*--prod|kubectl apply|terraform apply'; then tool=Bash.ship
  elif printf '%s' "$cmd" | grep -Eq '(^|[ ;&|])(pytest|vitest|jest|mocha|rspec|phpunit)|(npm|yarn|pnpm|bun)( run)? test|(go|cargo|swift|dotnet|mvn|gradle) test|playwright test|xcodebuild test'; then tool=Bash.test
  elif printf '%s' "$cmd" | grep -Eq '(npm|yarn|pnpm|bun) (install|add|ci|i )|npm i$|pip3? install|brew install|cargo (add|install)|bundle install|poetry (add|install)|apt(-get)? install|go (get|install)|gem install'; then tool=Bash.install
  elif printf '%s' "$cmd" | grep -Eq '(^|[ ;&|])(curl|wget|http|ssh|scp|ping)( |$)'; then tool=Bash.web
  elif printf '%s' "$cmd" | grep -Eq 'build|(^|[ ;&|])(make|tsc|swiftc|webpack|vite|esbuild|cargo run|xcodebuild)( |$)'; then tool=Bash.build
  fi
fi
# Claude asking you a question is "needs you", just like a permission prompt.
if [ "$state" = "working" ] && [ "$tool" = "AskUserQuestion" ]; then state=waiting; fi

# After a compaction: a manual /compact ends with no Stop hook, an automatic one is still mid-turn.
if [ "$state" = "compactend" ]; then
  trig=$(field trigger); case "$trig" in *"Could not extract"*) trig="" ;; esac
  if [ "$trig" = "manual" ]; then state=idle; tool=compact; else state=thinking; fi
fi
# The user pressed Esc: no Stop hook follows, so this is the end of the turn.
if [ "$state" = "interrupted" ]; then state=idle; tool=interrupt; fi

# Subagents running right now: +1 when a Task/Agent tool starts, -1 when it finishes.
agents=$pagents
case "$tool" in
  Task|Agent)
    if [ "$state" = "working" ]; then agents=$((pagents + 1))
    elif [ "$state" = "thinking" ] && [ "$pagents" -gt 0 ]; then agents=$((pagents - 1)); fi ;;
esac
# A new prompt (working, no tool) or the end of a turn starts from zero.
case "$state" in done|idle|broken|nudge) agents=0 ;; esac
if [ "$state" = "working" ] && [ -z "$tool" ]; then agents=0; fi

since=$now; work=$now
case "$state" in
  working)
    if busy "$pstate"; then work=$pwork; fi
    [ "$pstate" = "working" ] && since=$psince
    ;;
  thinking|compacting|waiting|oops|denied|done|broken)
    if busy "$pstate"; then work=$pwork; fi
    [ "$pstate" = "$state" ] && since=$psince
    ;;
  nudge)   # "Claude is waiting for you" must not wipe the timing of the turn that just finished
    work=$pwork
    [ "$pstate" = "nudge" ] && since=$psince
    ;;
esac

printf '%s %s %s %s %s %s\n' "$state" "$since" "$work" "$now" "${tool:--}" "$agents" > "$f.tmp" && mv -f "$f.tmp" "$f"
exit 0
