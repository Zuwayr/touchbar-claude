#!/bin/bash
# Touchbar Claude hook: records what each Claude Code session is doing.
# Usage (from Claude Code hooks): claudebar-hook.sh <state> [<event>]
#   state: idle | working | waiting | done | end | interrupted (idle, but only if the session was working)
#   event: the hook event's name. Passing it saves parsing it out of the input.
# Writes ~/.claude/claudebar/sessions/<session_id> as: state since workStart updated tool running
#   running: 1 between a tool's PreToolUse and its PostToolUse (the tool is still going), else 0.
#   A tool that needed permission is running again once it's approved.
# Must stay silent on stdout (UserPromptSubmit output would be added to the prompt), except for
# PermissionRequest, whose answer from the Touch Bar (Allow, Always, Deny) goes back on stdout.
#
# This runs before and after every tool call, so it is kept cheap: each value is parsed out of the
# input only when it's needed, the common fields are read with shell string operations (no process
# per field), and the session's details (meta) are only refreshed when a session starts, on each
# prompt, or when they're missing.

state="$1"
event="$2"
base="$HOME/.claude/claudebar"
dir="$base/sessions"
[ -d "$dir" ] || mkdir -p "$dir" 2>/dev/null

input=$(cat)
# Claude Code puts the common fields (session_id, transcript_path, cwd, hook_event_name, tool_name)
# before the event's own data, so cfield looks for them in the start of the payload only. This keeps
# the string matching cheap when tool_input / tool_response hold megabytes.
head=${input:0:8192}

# field KEY: the value of KEY (a dotted path reaches into objects), printed. Uses plutil: a process
# per call, so only for what the common fields below don't cover.
field() { printf '%s' "$input" | plutil -extract "$1" raw -o - - 2>/dev/null || true; }

# (The string-matching approach is from nesidbod's "Faster hook" PR, nokzon/touchbar-claude#10.)
# cfield KEY: sets $v to the string value of one of the common fields. Matches "KEY" followed by a
# colon, so a string value that happens to read "KEY" is skipped. A value with escapes, or one not
# found up front, goes through plutil. Sets a variable instead of printing, so no subshell.
cfield() {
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
  v=$(field "$1")
}

[ -n "$event" ] || { cfield hook_event_name; event=$v; }
cfield session_id; sid=$v
case $sid in "" | *[!A-Za-z0-9_-]*) sid=$(printf '%s' "$sid" | tr -cd 'A-Za-z0-9_-') ;; esac
[ -z "$sid" ] && sid=default
f="$dir/$sid"
meta="$base/meta"
events="$base/events"

# Claude Code fires Stop when a turn ends, even while background work it started (shell commands,
# subagents, monitors) is still running, and picks the session up again once that work finishes.
# Stay "working" until nothing is left running, so "Done!" shows once, when everything is finished.
# (From nokzon/touchbar-claude#16.)
if [ "$state" = "done" ]; then
  n=$(field background_tasks)
  case "$n" in ''|*[!0-9]*) n=0 ;; esac
  i=0
  while [ "$i" -lt "$n" ]; do
    case "$(field "background_tasks.$i.status")" in
      completed|failed|killed|stopped|cancelled|done) ;;
      *) state=working; break ;;
    esac
    i=$((i + 1))
  done
fi

# Sessions someone is sitting at; `claude -p` and SDK runs (sdk-*) get no hello or goodbye wave.
interactive=1
case "${CLAUDE_CODE_ENTRYPOINT:-cli}" in cli|claude-vscode|claude-desktop) ;; *) interactive=0 ;; esac

if [ "$state" = "end" ]; then
  # Goodbye: the app waves when a session ends (not one of its own: the file is shared). Not for
  # /clear or a resume, where the same conversation carries straight on with a hello.
  case "$(field reason)" in clear|resume) ;; *)
    if [ "$interactive" = 1 ]; then
      mkdir -p "$events" 2>/dev/null
      printf 'bye %s\n' "$(date +%s)" > "$events/_bye.tmp" && mv -f "$events/_bye.tmp" "$events/_bye"
    fi ;;
  esac
  rm -f "$f" "$meta/$sid" "$events/$sid" "$base/colors/$sid" "$base/requests/$sid"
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

# Asking for permission: the Touch Bar offers Allow / Deny while Claude Code shows its own dialog
# (both are up at once; whichever answers first wins). Only in sessions someone can answer: a
# `claude -p` run (sdk-*) would otherwise sit here waiting.
if [ "$event" = "PermissionRequest" ]; then
  case "${CLAUDE_CODE_ENTRYPOINT:-cli}" in cli|claude-vscode|claude-desktop) ;; *) exit 0 ;; esac
  # A question for you (AskUserQuestion) or a plan to approve (ExitPlanMode) isn't a yes/no: "Allow"
  # from the bar would skip it unanswered. Leave those to Claude Code's own dialog.
  cfield tool_name
  case "$v" in AskUserQuestion|ExitPlanMode) exit 0 ;; esac
  state=waiting
fi

tool=""
case "$event" in
  PreToolUse|PostToolUse|PostToolUseFailure|PermissionRequest)
    cfield tool_name; tool=$v
    case $tool in *[!A-Za-z0-9_.-]*) tool=$(printf '%s' "$tool" | tr -cd 'A-Za-z0-9_.-') ;; esac ;;
  PreCompact) tool=Compact ;;                      # compacting the context: its own animation
esac
shown=$tool                                        # the tool as the app sees it
# A build command gets the block-stacking animation instead of the terminal.
if [ "$event" = "PreToolUse" ] && [ "$tool" = "Bash" ]; then
  [ "$(field tool_input.command | awk '
    function isbuild(seg,   w, n, k, a, b) {
      n = split(seg, w, /[ \t]+/); k = 1
      while (k <= n && (w[k] == "" || w[k] ~ /^[A-Za-z_][A-Za-z0-9_]*=/ || w[k] ~ /^(sudo|time|env|exec|command|nice|\(|\{)$/)) k++
      a = w[k]; sub(/^.*\//, "", a); b = w[k + 1]
      if (a ~ /^(npm|yarn|pnpm|bun)$/ && (b == "build" || (b == "run" && w[k + 2] ~ /^build/))) return 1
      if (a ~ /^(swift|cargo|go|dotnet|zig|gradle|gradlew|docker|flutter|stack|cabal|vite|next|nuxt|astro|turbo|nx)$/ && b == "build") return 1
      if (a ~ /^(mvn|mvnw)$/ && b ~ /^(package|install|compile|verify)$/) return 1
      if (a == "cmake" && b == "--build") return 1
      if (a == "make" && b !~ /^(test|check|clean|install|help)$/) return 1
      if (a == "xcodebuild") { for (j = k + 1; j <= n; j++) if (w[j] == "test") return 0; return 1 }
      if (a ~ /^(swiftc|tsc|webpack|esbuild|rollup|ninja|build\.sh|build)$/) return 1
      return 0
    }
    { s = s $0 "\n" }
    END { gsub(/&&|\|\||;|\|/, "\n", s); n = split(s, segs, "\n"); for (i = 1; i <= n; i++) if (isbuild(segs[i])) { print 1; exit } }')" = 1 ] && shown=Bash.build
fi

# The session's details, for the app: where its transcript is, what is hosting it, its project.
if [ "$event" = "SessionStart" ] || [ "$event" = "UserPromptSubmit" ] || [ ! -f "$meta/$sid" ]; then
  cfield transcript_path; transcript=$v
  cfield cwd; cwd=$v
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
  SessionStart)
    # A new (or resumed) session waves hello; not after compacting, and not for headless runs.
    [ "$interactive" = 1 ] && [ "$(field source)" != "compact" ] && kind=hello
    ;;
  PostToolUseFailure)
    case "$(field is_interrupt)" in
      true|1) ;;                                             # pressing Esc is not a mistake
      *)
        # You said no to a tool (or a permission rule did): a shrug, not a wince. Only Claude Code's own
        # wording counts; a shell's "Permission denied" or a rejected git push is an ordinary failure.
        case "$(field error | head -c 400 | sed 's/^[Ee]rror: *//')" in
          "The user doesn't want to proceed"*|"Permission to use "*" has been denied"*|"The user said no from the Touch Bar"*) kind=denied ;;
          *) kind=oops ;;
        esac
        ;;
    esac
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
            if (seg ~ /--dry-run/) return ""
            return w[j] == "commit" ? "commit" : (w[j] == "push" ? "push" : "")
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
          # A push beats a commit (commit && push is one happy moment), and both beat tests.
          for (i = 1; i <= n; i++) { c = cls(segs[i]); if (c == "push") r = c; else if (c == "commit" && r != "push") r = c; else if (c != "" && r == "") r = c }
          print r
        }')
    fi
    ;;
esac
if [ -n "$kind" ]; then
  mkdir -p "$events" 2>/dev/null
  # Commits in a row (each within 20 minutes of the last): the third one on is a streak.
  count=1
  if [ "$kind" = "commit" ] && [ -f "$events/$sid" ]; then
    read -r pkind ptime pcount < "$events/$sid"
    case "$pkind" in commit|streak)
      [ $((now - ${ptime:-0})) -lt 1200 ] 2>/dev/null && count=$(( ${pcount:-1} + 1 )) ;;
    esac
    [ "$count" -ge 3 ] && kind=streak
  fi
  printf '%s %s %s\n' "$kind" "$now" "$count" > "$events/$sid.tmp" && mv -f "$events/$sid.tmp" "$events/$sid"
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

# The question for the bar, in requests/<session_id>: id, tool, what it wants to do (one line),
# and the "always allow" rules Claude Code suggests (JSON, or empty). Written before the session
# turns "waiting", so the bar never shows "Needs you" without the question.
if [ "$event" = "PermissionRequest" ]; then
  req="$base/requests"
  mkdir -p "$req" 2>/dev/null
  id="$now.$$"
  case "$tool" in
    Bash) what=$(field tool_input.command) ;;
    Edit|MultiEdit|Write|NotebookEdit|Read) what=$(field tool_input.file_path); [ -n "$what" ] || what=$(field tool_input.notebook_path); what=${what##*/} ;;
    WebFetch) what=$(field tool_input.url) ;;
    WebSearch) what=$(field tool_input.query) ;;
    *) what=$(field tool_input.description) ;;
  esac
  what=$(printf '%s' "$what" | tr '\n\t\r' '   ' | cut -c1-240)
  # Only rules that allow something: never a suggestion that switches the whole permission mode.
  rules=$(printf '%s' "$input" | /usr/bin/python3 -c '
import json, sys
try:
    s = json.load(sys.stdin).get("permission_suggestions") or []
    r = [x for x in s if isinstance(x, dict) and x.get("type") == "addRules" and x.get("behavior") == "allow"]
    print(json.dumps(r) if r else "")
except Exception:
    pass' 2>/dev/null)
  printf '%s\n%s\n%s\n%s\n' "$id" "$tool" "$what" "$rules" > "$req/$sid.tmp" && mv -f "$req/$sid.tmp" "$req/$sid"
fi

running=0
[ "$event" = "PreToolUse" ] && running=1
printf '%s %s %s %s %s %s\n' "$state" "$since" "$work" "$now" "${shown:--}" "$running" > "$f.tmp" && mv -f "$f.tmp" "$f"
[ "$event" = "PermissionRequest" ] || exit 0

# Wait for an answer from the bar (answers/<session_id>.<id>: allow | always | deny). Stop waiting,
# without an answer, once the question is gone: answered in Claude Code (the next hook moves the
# session on from "waiting"), replaced by a newer one, or withdrawn by the app; or after 9 minutes.
ans="$req/$sid.$id.answer"
# Answered in Claude Code's own dialog, Claude Code may kill this hook before the loop sees it: clear
# the question then too, so the bar doesn't keep offering Allow / Deny for the rest of the tool's run.
cleanup() {
  rm -f "$ans"
  read -r rid 2>/dev/null < "$req/$sid" && [ "$rid" = "$id" ] && rm -f "$req/$sid"
}
# Which answer it was isn't known here. Most are a yes, so the tool counts as running (after a no,
# Claude's next hook comes within moments and puts it right).
gone() {
  cleanup
  read -r cur _r 2>/dev/null < "$f" && [ "$cur" = "waiting" ] &&
    printf 'working %s %s %s %s 1\n' "$now" "$work" "$(date +%s)" "${shown:--}" > "$f.tmp" && mv -f "$f.tmp" "$f"
  exit 0
}
trap gone HUP INT TERM PIPE
a=""; n=0
while [ $n -lt 2700 ]; do
  if [ -f "$ans" ]; then read -r a < "$ans"; break; fi
  kill -0 "$PPID" 2>/dev/null || break                 # Claude Code itself has quit
  read -r cur _r 2>/dev/null < "$f" || cur=""
  [ "$cur" = "waiting" ] || break
  if ! read -r rid 2>/dev/null < "$req/$sid"; then
    # Withdrawn by the app: you pressed Esc in Claude Code, which runs no hook after it.
    printf 'idle %s %s %s - 0\n' "$now" "$now" "$(date +%s)" > "$f.tmp" && mv -f "$f.tmp" "$f"
    break
  fi
  [ "$rid" = "$id" ] || break
  sleep 0.2
  n=$((n + 1))
done
trap - HUP INT TERM PIPE
cleanup

out='{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":'
case "$a" in
  allow)  printf '%s{"behavior":"allow"}}}\n' "$out" ;;
  always) if [ -n "$rules" ]; then printf '%s{"behavior":"allow","updatedPermissions":%s}}}\n' "$out" "$rules"
          else printf '%s{"behavior":"allow"}}}\n' "$out"; fi ;;
  deny)   printf '%s{"behavior":"deny","message":"The user said no from the Touch Bar."}}}\n' "$out" ;;
esac
# Answered: Claude carries on (the next hook fills in what it's doing). An approved tool runs now, so
# it counts as running until its PostToolUse: a long one gets the coffee mug like any other.
case "$a" in
  allow|always) ran=1 ;;
  deny) ran=0 ;;
  *) exit 0 ;;
esac
printf 'working %s %s %s %s %s\n' "$now" "$work" "$(date +%s)" "${shown:--}" "$ran" > "$f.tmp" && mv -f "$f.tmp" "$f"
exit 0
