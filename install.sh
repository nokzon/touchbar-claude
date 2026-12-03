#!/bin/sh
# Touchbar Claude installer.
#   ./install.sh               install (or reinstall) and start it
#   ./install.sh --login       also start it whenever you log in (remembered from then on)
#   ./install.sh --update      get the latest version and reinstall
#   ./install.sh --check       check it may switch Terminal tabs
#   ./install.sh --uninstall   remove it
#
# Everything is inside main(), so the whole file is read before anything runs: `--update` can
# safely replace this script while it is running.

HOOK_DIR="$HOME/.claude/claudebar"
SETTINGS="$HOME/.claude/settings.json"
AGENT="$HOME/Library/LaunchAgents/com.touchbarclaude.app.plist"
BUNDLE_ID="com.touchbarclaude.app"

usage() {
  sed -n '2,7p' "$0" | sed 's/^# \{0,1\}//'
}

need_tools() {
  if ! xcrun --find swiftc >/dev/null 2>&1 || ! python3 -c '' >/dev/null 2>&1; then
    echo "Touchbar Claude needs Apple's Command Line Tools to build. Install them with:"
    echo
    echo "  xcode-select --install"
    echo
    echo "then run this again."
    exit 1
  fi
}

uninstall() {
  if [ -f "$SETTINGS" ]; then
    python3 - "$SETTINGS" <<'PY'
import json, sys
p = sys.argv[1]
s = json.load(open(p))
hooks = s.get("hooks", {})
for ev in list(hooks):
    hooks[ev] = [g for g in hooks[ev] if not any("claudebar-hook" in h.get("command", "") for h in g.get("hooks", []))]
    if not hooks[ev]: del hooks[ev]
if not hooks: s.pop("hooks", None)
if "claudebar" in s.get("statusLine", {}).get("command", ""): s.pop("statusLine")
json.dump(s, open(p, "w"), indent=2)
PY
  fi
  launchctl unload "$AGENT" 2>/dev/null || true
  rm -f "$AGENT"
  pkill -x TouchbarClaude 2>/dev/null || true
  rm -rf "$HOOK_DIR"
  tccutil reset AppleEvents "$BUNDLE_ID" >/dev/null 2>&1 || true   # its permission to control Terminal
  echo "Touchbar Claude removed: its Claude Code hooks, files and start-at-login are gone."
  echo "To delete the app too, delete this folder: $(pwd)"
}

install() {
  login=$1
  need_tools
  ./build.sh
  mkdir -p "$HOOK_DIR"
  cp hooks/claudebar-hook.sh hooks/claudebar-statusline.sh "$HOOK_DIR/"
  chmod +x "$HOOK_DIR/claudebar-hook.sh" "$HOOK_DIR/claudebar-statusline.sh"

  mkdir -p "$(dirname "$SETTINGS")"
  [ -f "$SETTINGS" ] && cp "$SETTINGS" "$SETTINGS.claudebar-backup"
  python3 - "$SETTINGS" <<'PY'
import json, os, sys
p = sys.argv[1]
s = json.load(open(p)) if os.path.exists(p) else {}
cmd = lambda st: '"$HOME/.claude/claudebar/claudebar-hook.sh" ' + st
wanted = [
    ("SessionStart", None, "idle"),
    ("UserPromptSubmit", None, "working"),
    ("PreToolUse", "*", "working"),
    ("PostToolUse", "*", "working"),
    ("Notification", "permission_prompt", "waiting"),
    ("Stop", None, "done"),
    ("SessionEnd", None, "end"),
]
hooks = s.setdefault("hooks", {})
for ev, matcher, st in wanted:
    groups = [g for g in hooks.get(ev, []) if not any("claudebar-hook" in h.get("command", "") for h in g.get("hooks", []))]
    g = {"hooks": [{"type": "command", "command": cmd(st), "timeout": 5}]}
    if matcher: g = {"matcher": matcher, **g}
    groups.append(g)
    hooks[ev] = groups
# Status line: only claim it if you don't already have one (it prints nothing).
if "statusLine" not in s:
    s["statusLine"] = {"type": "command", "command": '"$HOME/.claude/claudebar/claudebar-statusline.sh"'}
elif "claudebar" not in s["statusLine"].get("command", ""):
    print("You already have a status line, so plan usage won't show on the Touch Bar (see the README).")
json.dump(s, open(p, "w"), indent=2)
print("Claude Code hooks installed in", p)
PY

  # Start at login: when asked, or kept if it was set up before (the folder may have moved).
  if [ "$login" = yes ] || [ -f "$AGENT" ]; then
    mkdir -p "$(dirname "$AGENT")"
    cat > "$AGENT" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$BUNDLE_ID</string>
  <key>ProgramArguments</key><array><string>$(pwd)/build/Touchbar Claude.app/Contents/MacOS/TouchbarClaude</string></array>
  <key>RunAtLoad</key><true/>
</dict></plist>
PLIST
    launchctl unload "$AGENT" 2>/dev/null || true
    launchctl load "$AGENT"
    login_note="It starts by itself when you log in."
  else
    login_note="To start it whenever you log in: ./install.sh --login"
  fi

  pkill -x TouchbarClaude 2>/dev/null || true
  sleep 0.5
  open "build/Touchbar Claude.app"
  echo
  echo "Touchbar Claude is running. Look at your Touch Bar."
  echo "Claude sessions already open show up after their next prompt."
  echo "$login_note"
}

check() {
  # Launched with `open` so macOS checks Touchbar Claude's own permission, not this terminal's.
  out=$(mktemp)
  open -n --stdout "$out" "build/Touchbar Claude.app" --args --check-terminal-permission
  i=0
  while [ ! -s "$out" ] && [ $i -lt 50 ]; do sleep 0.1; i=$((i + 1)); done   # it answers at once
  if [ -s "$out" ]; then cat "$out"; else echo "Couldn't check: Touchbar Claude didn't answer. Is it built? Run ./install.sh"; fi
  rm -f "$out"
}

update() {
  if ! git pull --ff-only; then
    echo "Couldn't update: git pull failed (see above). Nothing was changed."
    exit 1
  fi
  exec ./install.sh   # the new version, which keeps start-at-login if it was on
}

main() {
  set -e
  cd "$(dirname "$0")"
  case "$1" in
    "") install no ;;
    --login) install yes ;;
    --update) update ;;
    --check) check ;;
    --uninstall) uninstall ;;
    -h|--help) usage ;;
    *) echo "Unknown option: $1"; echo; usage; exit 1 ;;
  esac
}

main "$@"
exit
