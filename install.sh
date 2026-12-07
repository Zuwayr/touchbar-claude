#!/bin/sh
# Builds Touchbar Claude, installs it in ~/Applications, sets up the Claude Code hooks, and starts it.
#   ./install.sh            build + install + hooks + launch
#   ./install.sh --login    also start Touchbar Claude automatically when you log in
#   ./install.sh --uninstall
set -e
cd "$(dirname "$0")"
HOOK_DIR="$HOME/.claude/claudebar"
SETTINGS="$HOME/.claude/settings.json"
AGENT="$HOME/Library/LaunchAgents/com.touchbarclaude.app.plist"
APP_DIR="$HOME/Applications"
APP="$APP_DIR/Touchbar Claude.app"

# Edits settings.json safely: written to a temporary file first, then swapped in, so a failure
# halfway never leaves Claude Code with a broken settings file.
edit_settings() {
  python3 - "$SETTINGS" "$1" <<'PY'
import json, os, sys, tempfile
p, mode = sys.argv[1], sys.argv[2]
s = json.load(open(p)) if os.path.exists(p) else {}
mine = lambda g: any("claudebar-hook" in h.get("command", "") for h in g.get("hooks", []))
hooks = s.setdefault("hooks", {})
for ev in list(hooks):                                  # take out every hook of ours first
    hooks[ev] = [g for g in hooks[ev] if not mine(g)]
    if not hooks[ev]: del hooks[ev]
if mode == "install":
    cmd = lambda st, ev: '"$HOME/.claude/claudebar/claudebar-hook.sh" %s %s' % (st, ev)
    wanted = [
        ("SessionStart", None, "idle"),
        ("UserPromptSubmit", None, "working"),
        ("PreToolUse", "*", "working"),
        ("PostToolUse", "*", "working"),
        ("PostToolUseFailure", "*", "working"),
        ("PermissionRequest", "*", "waiting"),               # Allow / Deny from the bar: waits for your tap
        ("Notification", "permission_prompt", "waiting"),
        ("Notification", "elicitation_dialog", "waiting"),   # Claude asks you a question
        ("Notification", "idle_prompt", "interrupted"),      # after Esc there's no Stop: this ends "working"
        ("PreCompact", None, "working"),                     # compacting the context: its own animation
        ("Stop", None, "done"),
        ("SessionEnd", None, "end"),
    ]
    for ev, matcher, st in wanted:
        # The permission hook waits (up to 9 minutes) for a tap on the bar; Claude Code's own
        # dialog is up at the same time, so the wait never holds you up.
        g = {"hooks": [{"type": "command", "command": cmd(st, ev), "timeout": 600 if ev == "PermissionRequest" else 5}]}
        if matcher: g = {"matcher": matcher, **g}
        hooks.setdefault(ev, []).append(g)
    # Status line: only claim it if you don't already have one (it prints only a coloured dot).
    if "statusLine" not in s:
        s["statusLine"] = {"type": "command", "command": '"$HOME/.claude/claudebar/claudebar-statusline.sh"'}
    elif "claudebar" not in s["statusLine"].get("command", ""):
        print("You already have a statusLine, so plan usage % won't be shown on the Touch Bar (see README).")
else:
    if "claudebar" in s.get("statusLine", {}).get("command", ""): s.pop("statusLine")
if not hooks: s.pop("hooks", None)
os.makedirs(os.path.dirname(p), exist_ok=True)
fd, tmp = tempfile.mkstemp(dir=os.path.dirname(p), prefix=".settings.", suffix=".json")
with os.fdopen(fd, "w") as f:
    json.dump(s, f, indent=2)
    f.write("\n")
if os.path.exists(p): os.chmod(tmp, os.stat(p).st_mode & 0o777)
os.replace(tmp, p)
print("Hooks", "installed in" if mode == "install" else "removed from", p)
PY
}

if [ "$1" = "--uninstall" ]; then
  [ -f "$SETTINGS" ] && edit_settings remove
  launchctl unload "$AGENT" 2>/dev/null || true
  rm -f "$AGENT"; pkill -x TouchbarClaude || true
  rm -rf "$HOOK_DIR" "$APP"
  echo "Touchbar Claude removed."
  exit 0
fi

./make-signing-cert.sh >/dev/null 2>&1 || echo "Couldn't create the local signing certificate; macOS may ask for Accessibility again after rebuilds."
./build.sh

# Install the app outside the project folder, so moving or deleting the folder doesn't break it.
# The login item restarts the app if it stops, so take it down first; it's loaded again below.
if [ -f "$AGENT" ]; then launchctl unload "$AGENT" 2>/dev/null || true; fi
pkill -x TouchbarClaude 2>/dev/null || true
mkdir -p "$APP_DIR"
rm -rf "$APP"
ditto "build/Touchbar Claude.app" "$APP"

mkdir -p "$HOOK_DIR"
cp hooks/claudebar-hook.sh "$HOOK_DIR/claudebar-hook.sh"
chmod +x "$HOOK_DIR/claudebar-hook.sh"
cp hooks/claudebar-statusline.sh "$HOOK_DIR/claudebar-statusline.sh"
chmod +x "$HOOK_DIR/claudebar-statusline.sh"

# Keep the settings from before the very first install: later runs must not overwrite that backup.
if [ -f "$SETTINGS" ] && [ ! -f "$SETTINGS.claudebar-backup" ]; then
  cp "$SETTINGS" "$SETTINGS.claudebar-backup"
fi
edit_settings install

if [ "$1" = "--login" ] || [ -f "$AGENT" ]; then
  mkdir -p "$HOME/Library/LaunchAgents"
  cat > "$AGENT" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>com.touchbarclaude.app</string>
  <key>ProgramArguments</key><array><string>$APP/Contents/MacOS/TouchbarClaude</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
</dict></plist>
PLIST
  launchctl unload "$AGENT" 2>/dev/null || true
  launchctl load "$AGENT"
  echo "Touchbar Claude will start at login."
fi

sleep 0.5
pgrep -x TouchbarClaude >/dev/null || open "$APP"
echo "Touchbar Claude is running from $APP. Look at your Touch Bar."
