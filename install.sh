#!/bin/sh
# Builds Touchbar Claude, installs the Claude Code hooks, and (optionally) starts it at login.
#   ./install.sh            build + hooks + launch
#   ./install.sh --login    also start Touchbar Claude automatically when you log in
#   ./install.sh --no-login stop starting it at login (the app and hooks stay)
#   ./install.sh --uninstall
set -e
cd "$(dirname "$0")"
HOOK_DIR="$HOME/.claude/claudebar"
SETTINGS="$HOME/.claude/settings.json"
AGENT="$HOME/Library/LaunchAgents/com.touchbarclaude.app.plist"

if [ "$1" = "--no-login" ]; then
  launchctl unload "$AGENT" 2>/dev/null || true
  rm -f "$AGENT"
  # Unloading stops the copy launchd started at login: keep it running.
  pgrep -x TouchbarClaude >/dev/null || open "build/Touchbar Claude.app"
  echo "Touchbar Claude won't start at login any more."
  exit 0
fi

if [ "$1" = "--uninstall" ]; then
  python3 - "$SETTINGS" remove <<'PY'
import json, os, sys
p = sys.argv[1]
if not os.path.exists(p): sys.exit(0)
s = json.load(open(p))
hooks = s.get("hooks", {})
for ev in list(hooks):
    hooks[ev] = [g for g in hooks[ev] if not any("claudebar-hook" in h.get("command", "") for h in g.get("hooks", []))]
    if not hooks[ev]: del hooks[ev]
if not hooks: s.pop("hooks", None)
if "claudebar" in s.get("statusLine", {}).get("command", ""): s.pop("statusLine")
json.dump(s, open(p, "w"), indent=2)
PY
  launchctl unload "$AGENT" 2>/dev/null || true
  rm -f "$AGENT"; pkill -x TouchbarClaude || true
  rm -rf "$HOOK_DIR"
  echo "Touchbar Claude removed."
  exit 0
fi

./build.sh
mkdir -p "$HOOK_DIR"
cp hooks/claudebar-hook.sh "$HOOK_DIR/claudebar-hook.sh"
chmod +x "$HOOK_DIR/claudebar-hook.sh"
cp hooks/claudebar-statusline.sh "$HOOK_DIR/claudebar-statusline.sh"
chmod +x "$HOOK_DIR/claudebar-statusline.sh"

[ -f "$SETTINGS" ] && cp "$SETTINGS" "$SETTINGS.claudebar-backup"
python3 - "$SETTINGS" <<'PY'
import json, os, sys
p = sys.argv[1]
s = json.load(open(p)) if os.path.exists(p) else {}
cmd = lambda st: '"$HOME/.claude/claudebar/claudebar-hook.sh" ' + st
wanted = [
    ("SessionStart", None, "idle"),
    ("UserPromptSubmit", None, "working"),
    ("PreToolUse", "*", "working"),          # the hook itself turns AskUserQuestion / ExitPlanMode into waiting
    ("PostToolUse", "*", "working"),
    ("PostToolUseFailure", "*", "working"),  # a failed or denied tool: Claude carries on
    ("PermissionRequest", "*", "waiting"),   # right away, before the permission dialog
    ("Notification", "permission_prompt", "waiting"),     # backup for the above (about 6 s later)
    ("Notification", "elicitation_dialog", "waiting"),    # an MCP server is asking you something
    ("Notification", "elicitation_url_dialog", "waiting"),
    ("Stop", None, "done"),
    ("StopFailure", None, "idle"),           # the turn ended on an API error: not working any more
    ("SessionEnd", None, "end"),
]
hooks = s.setdefault("hooks", {})
ours = lambda g: any("claudebar-hook" in h.get("command", "") for h in g.get("hooks", []))
for ev in list(hooks):   # drop our old entries first, so an event can have several of ours
    hooks[ev] = [g for g in hooks[ev] if not ours(g)]
    if not hooks[ev]: del hooks[ev]
for ev, matcher, st in wanted:
    # PermissionRequest waits for an answer tapped on the Touch Bar (up to 5 minutes).
    g = {"hooks": [{"type": "command", "command": cmd(st), "timeout": 310 if ev == "PermissionRequest" else 5}]}
    if matcher: g = {"matcher": matcher, **g}
    hooks.setdefault(ev, []).append(g)
# Status line: only claim it if you don't already have one (it prints nothing).
if "statusLine" not in s:
    s["statusLine"] = {"type": "command", "command": '"$HOME/.claude/claudebar/claudebar-statusline.sh"'}
elif "claudebar" not in s["statusLine"].get("command", ""):
    print("You already have a statusLine, so plan usage % won't be shown on the Touch Bar.")
json.dump(s, open(p, "w"), indent=2)
print("Hooks installed in", p)
PY

if [ "$1" = "--login" ]; then
  mkdir -p "$HOME/Library/LaunchAgents"
  cat > "$AGENT" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>com.touchbarclaude.app</string>
  <key>ProgramArguments</key><array><string>$(pwd)/build/Touchbar Claude.app/Contents/MacOS/TouchbarClaude</string></array>
  <key>RunAtLoad</key><true/>
</dict></plist>
PLIST
  launchctl unload "$AGENT" 2>/dev/null || true
  launchctl load "$AGENT"
  echo "Touchbar Claude will start at login."
fi

pkill -x TouchbarClaude 2>/dev/null || true
sleep 0.5
open "build/Touchbar Claude.app"
echo "Touchbar Claude is running. Look at your Touch Bar."
