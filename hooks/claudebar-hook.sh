#!/bin/sh
# Touchbar Claude hook: records what each Claude Code session is doing.
# Usage (from Claude Code hooks): claudebar-hook.sh <state> [<event>]
#   state: idle | working | waiting | done | end | interrupted (idle, but only if the session was working)
#   event: the hook event's name. Passing it saves parsing it out of the input.
# Writes ~/.claude/claudebar/sessions/<session_id> as: state since workStart updated tool
# Must stay silent on stdout (UserPromptSubmit output would be added to the prompt).
#
# This runs before and after every tool call, so it is kept cheap: each value is parsed out of the
# input only when it's needed, and the session's details (meta) are only refreshed when a session
# starts, on each prompt, or when they're missing.

state="$1"
event="$2"
base="$HOME/.claude/claudebar"
dir="$base/sessions"
mkdir -p "$dir" 2>/dev/null

input=$(cat)
field() { printf '%s' "$input" | plutil -extract "$1" raw -o - - 2>/dev/null || true; }
[ -n "$event" ] || event=$(field hook_event_name)
sid=$(field session_id | tr -cd 'A-Za-z0-9_-')
[ -z "$sid" ] && sid=default
f="$dir/$sid"
meta="$base/meta"
events="$base/events"

if [ "$state" = "end" ]; then
  rm -f "$f" "$meta/$sid" "$events/$sid" "$base/colors/$sid"
  exit 0
fi

# Interrupted (Esc): Claude Code runs no Stop hook then, so the idle notification after it is the
# signal. Only a session still marked working is moved to idle: one asking for permission stays put.
if [ "$state" = "interrupted" ]; then
  [ -f "$f" ] || exit 0
  read -r pstate _rest < "$f"
  [ "$pstate" = "working" ] || exit 0
  state=idle
fi

tool=""
case "$event" in
  PreToolUse|PostToolUse|PostToolUseFailure) tool=$(field tool_name | tr -cd 'A-Za-z0-9_.-') ;;
esac

# The session's details, for the app: where its transcript is, what is hosting it, its project.
if [ "$event" = "SessionStart" ] || [ "$event" = "UserPromptSubmit" ] || [ ! -f "$meta/$sid" ]; then
  transcript=$(field transcript_path)
  cwd=$(field cwd)
  if [ -n "$transcript" ]; then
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
    project=${cwd##*/}; branch=""; top=""
    if [ -n "$cwd" ]; then
      { read -r top; read -r common; read -r ref; } <<GIT
$(unset GIT_DIR GIT_WORK_TREE; git -C "$cwd" rev-parse --show-toplevel --git-common-dir --symbolic-full-name HEAD 2>/dev/null)
GIT
      case "$top" in /*) project=${top##*/} ;; esac
      case "$common" in /*/.git) common=${common%/.git}; project=${common##*/} ;; esac   # worktree: name the main repository
      case "$ref" in refs/heads/*) branch=${ref#refs/heads/} ;; esac                     # otherwise not on a branch
    fi
    # Line 7: the project's own slash commands and skills (names only), for the Touch Bar command list.
    pcmds=""
    for root in "$cwd" "$top"; do
      [ -n "$root" ] || continue
      for cf in "$root"/.claude/commands/*.md; do [ -f "$cf" ] && { n=${cf##*/}; pcmds="$pcmds ${n%.md}"; }; done
      for cf in "$root"/.claude/skills/*/SKILL.md; do [ -f "$cf" ] && { n=${cf%/SKILL.md}; pcmds="$pcmds ${n##*/}"; }; done
      [ "$top" = "$cwd" ] && break
    done
    # Line 8: how Claude Code was started (cli, claude-vscode, claude-desktop...), so the Touch Bar can
    # leave out terminal-only commands where there's no terminal (the VS Code panel, the Claude app).
    entry=$(printf '%s' "${CLAUDE_CODE_ENTRYPOINT:-}" | tr -cd 'A-Za-z0-9._-')
    printf '%s\n%s\n%s\n%s\n%s\n%s\n%s\n%s\n' "$transcript" "$cwd" "$app" "$chain" "$project" "$branch" "${pcmds# }" "$entry" > "$meta/$sid.tmp" \
      && mv -f "$meta/$sid.tmp" "$meta/$sid"
  fi
fi

now=$(date +%s)

# Moments the mascot reacts to, as "kind time" in events/<session_id>: a failed tool (oops), and a
# commit or test run that succeeded (a failed command comes as PostToolUseFailure, never PostToolUse).
kind=""
case "$event" in
  PostToolUseFailure)
    case "$(field is_interrupt)" in true|1) ;; *) kind=oops ;; esac   # pressing Esc is not a mistake
    ;;
  PostToolUse)
    if [ "$tool" = "Bash" ]; then
      # Look at what each part of the command line actually runs (split at && || ; |), so
      # `cat jest.config.js` or `echo "git commit"` don't count.
      kind=$(field tool_input.command | awk '
        function cls(seg,   w, n, k, j, a, b) {
          n = split(seg, w, /[ \t]+/); k = 1
          while (k <= n && (w[k] == "" || w[k] ~ /^[A-Za-z_][A-Za-z0-9_]*=/ || w[k] ~ /^(sudo|time|env|exec|command|nice|\(|\{)$/)) k++
          a = w[k]; sub(/^.*\//, "", a); b = w[k + 1]
          if (a == "git") {
            j = k + 1
            while (j <= n && w[j] ~ /^-/) { if (w[j] == "-C" || w[j] == "-c") j++; j++ }
            return (w[j] == "commit" && seg !~ /--dry-run/) ? "commit" : ""
          }
          if (a ~ /^(pytest|py\.test|jest|vitest|rspec|mocha|phpunit)$/) return "tests"
          if (a ~ /^python[0-9.]*$/ && b == "-m" && w[k + 2] ~ /^(pytest|unittest)$/) return "tests"
          if (a ~ /^(npx|bunx|pnpx)$/ && b ~ /^(jest|vitest|mocha|playwright)$/) return "tests"
          if (a ~ /^(npm|yarn|pnpm|bun)$/ && (b == "test" || b == "t" || (b == "run" && w[k + 2] ~ /^test/))) return "tests"
          if (a ~ /^(uv|poetry|pipenv|hatch|pdm)$/ && b == "run" && w[k + 2] ~ /^(pytest|py\.test)$/) return "tests"
          if (a == "bundle" && b == "exec" && w[k + 2] == "rspec") return "tests"
          if (a ~ /^(go|cargo|swift|mix|dotnet|deno|flutter)$/ && b == "test") return "tests"
          if (a == "make" && b ~ /^(test|check)$/) return "tests"
          if (a == "xcodebuild") { for (j = k + 1; j <= n; j++) if (w[j] == "test") return "tests" }
          return ""
        }
        { s = s $0 "\n" }
        END {
          gsub(/&&|\|\||;|\|/, "\n", s)
          n = split(s, segs, "\n"); r = ""
          for (i = 1; i <= n; i++) { c = cls(segs[i]); if (c == "commit") { print c; exit } if (c != "") r = c }
          print r
        }')
    fi
    ;;
esac
if [ -n "$kind" ]; then
  mkdir -p "$events" 2>/dev/null
  printf '%s %s\n' "$kind" "$now" > "$events/$sid.tmp" && mv -f "$events/$sid.tmp" "$events/$sid"
fi

pstate=""; psince=$now; pwork=$now
if [ -f "$f" ]; then
  read -r pstate psince pwork _rest < "$f"
fi

since=$now; work=$now
case "$state" in
  working)
    if [ "$pstate" = "working" ] || [ "$pstate" = "waiting" ]; then work=$pwork; fi
    [ "$pstate" = "working" ] && since=$psince
    ;;
  waiting|done)
    if [ "$pstate" = "working" ] || [ "$pstate" = "waiting" ]; then work=$pwork; fi
    [ "$pstate" = "$state" ] && since=$psince
    ;;
esac

printf '%s %s %s %s %s\n' "$state" "$since" "$work" "$now" "$tool" > "$f.tmp" && mv -f "$f.tmp" "$f"
exit 0
