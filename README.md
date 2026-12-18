# Touchbar Claude

A little Claude guy on your MacBook Touch Bar that shows what Claude Code is doing!

<img width="900" alt="image" src="https://github.com/user-attachments/assets/f6561446-86c8-4908-834e-499452944474" />

This is a fork of [nokzon/touchbar-claude](https://github.com/nokzon/touchbar-claude) that brings together the best of the community forks and adds its own:

- **Dresses for the job:** a hammer for edits, glasses and a book for reading, a magnifying glass for searches, a terminal for commands, a thought bubble while thinking.
- **Reacts:** jumps for joy after a commit or passing tests, winces when something fails.
- **Every session at a glance:** each one gets its own colour and a little buddy on the bar. Tap a buddy, or just switch to its window, and it takes the main stage.
- **Takes you there:** tapping jumps to the right Terminal, iTerm2 or Ghostty tab, or VS Code window, even on another Space.
- **Speech bubbles in the menu bar** when a session needs your OK, asks a question or finishes, quoting the start of Claude's reply.
- **Slash commands and stats pages,** plan usage for every session, and a tired or stressed mascot when you're near your limits.
- **Little moments:** naps, stretch breaks, a morning yawn, petting, and optional sound effects.
- **Company on the bar:** an optional pixel coder in the corner who codes along with you and reacts to taps, and snow with a little Christmas tree from December to mid-January.

Needs a Mac with a Touch Bar and [Claude Code](https://claude.com/claude-code). Works with Claude Code in Terminal, iTerm2, Ghostty, VS Code (its terminal and the Claude Code extension), and the Claude app.

<br>

## What it shows (╭ರ_•́)

#### Ready

<img width="1085" height="30" alt="Touch Bar Shot 2026-11-20 at 5 11 59 PM" src="https://github.com/user-attachments/assets/058f16f5-76c1-4f45-9292-b77e7c42cda8" />

While Claude waits for your prompt, the line shows how full the session's context is and what it has cost so far, like **Ready · 31% context · $2.03**.

<br>

#### Building

<img width="1085" height="30" alt="Touch Bar Shot 2026-11-20 at 5 12 16 PM" src="https://github.com/user-attachments/assets/f3cc5c26-6fd3-4e77-859f-e0691de239e5" />

<br>

#### Needs you

<img width="1085" height="30" alt="Touch Bar Shot 2026-11-20 at 5 14 10 PM" src="https://github.com/user-attachments/assets/0b59dc49-53f1-4e6f-96f6-c5e7075de15d" />

<br>

#### Done

<img width="1085" height="30" alt="Touch Bar Shot 2026-11-20 at 5 12 22 PM" src="https://github.com/user-attachments/assets/a2861c89-4eed-4410-bb4d-6cda91e292b5" />

<img width="1085" height="30" alt="Touch Bar Shot 2026-11-20 at 5 12 19 PM" src="https://github.com/user-attachments/assets/7c75d239-2dea-45ea-bd3e-bbdf167442d4" />

<br>
<br>

## What Claude is doing (๑•̀ㅂ•́)و

While Claude works, the mascot dresses for the job:

- **Editing files:** hammers away at a brick wall.
- **Reading files:** puts on glasses and reads a book.
- **Searching** the code or the web: sweeps a magnifying glass around.
- **Running a command:** types at a little terminal.
- **Thinking:** looks up, with a thought bubble.
- **Running a subagent:** a tiny helper hammers alongside it.
- **Browsing the web:** holds up a spinning globe.
- **Writing a new file:** scribbles on a sheet of paper with a pencil, line by line.
- **Planning:** ticks items off a clipboard.
- **Using an MCP tool:** pushes a plug into a socket, which lights up green.
- **Building the project** (`npm run build`, `swift build`, `make`, `cargo build` and more): stacks coloured blocks into a tower.
- **Compacting context:** squashes itself flat like an accordion while papers fly in.
- **A command running over 30 seconds:** sips a coffee, tapping a foot.

It also reacts when something happens:

- **Committed!** or **Tests passed!**: jumps for joy with sparkles after a successful `git commit` or test run (pytest, npm test, jest, vitest, go test, cargo test, swift test and more).
- **Oops:** winces `> <` when a tool fails. Pressing Esc doesn't count.
- **Pushed!** after a `git push`: points at a little rocket as it lifts off.
- **On a roll!** from the third commit in a row (each within 20 minutes): fireworks.
- **Okay, not that:** shrugs when you say no to a tool.
- **Hello!** and **Bye!**: waves when a session starts and when one ends.
- **After midnight** (until 5): wears a nightcap.
- **Remote Control on:** when the session has Remote Control turned on (`/remote-control`), he holds his phone up and waves, then keeps it in hand while he waits, glancing at it now and then. A little phone badge in the top-left corner shows it's on whatever he's doing. It's read from Claude Code's own session files in `~/.claude/sessions`, so there's nothing to set up.
- **6 7!** when a session's context crosses 67%, or Claude finishes in exactly 1m 7s: both hands out, bobbing up and down, with a little 6 and 7 riding on them.

#### Quick turns, long turns and background tasks

How a turn ends depends on how long it took:

- **Under 15 seconds:** a hop and a thumbs-up, with a couple of twinkles, instead of the flag.
- **15 seconds to 10 minutes:** the stomp, confetti and flag.
- **Over 10 minutes:** the stomp and confetti, then he holds up a little gold trophy. The title reads **Victory!**.
- **A turn that's still running after 10 minutes:** a bead of sweat while he works, and "Still going" in front of the status line.

If Claude ends its turn while a background shell command, subagent or monitor is still running, the bar stays on "working" and shows Done once, when the last one finishes. This needs the current hook: run `./install.sh` again after updating, or copy `hooks/claudebar-hook.sh` to `~/.claude/claudebar/`.

#### Background subagents

When Claude starts subagents in the background and ends its turn, the session keeps working until the last one reports back, in the subagent costume, instead of showing Done. Only the last 4 MB of a long transcript are read the first time, so even a huge session is quick to pick up.

<br>

## Several sessions (っ◔◡◔)っ

With more than one Claude session open:

- **One big mascot, plus buddies.** The big mascot shows one session. Each other session gets a little buddy at the right end of the bar: hammering, shrugging with a **?** when it needs you, hopping when it's done, or standing by while it waits for your next prompt. Left waiting more than 45 seconds, it dozes off with a little zzz. A buddy whose session has Remote Control on holds a phone instead (or wears a phone badge while it's busy). Up to 4 buddies show at once.
- **A colour per session.** The first is Claude orange, then blue, green, purple, pink and yellow. To see which terminal is which, look at the bottom of Claude Code: the status line shows a dot in that session's colour, like **● blue**. (Terminal sessions only, since the VS Code extension panel and the Claude app don't run a status line. If you use your own status line, see [Already have a status line?](#already-have-a-status-line).)
- **Which project?** With more than one session, the bar's text starts with the big mascot's project, like **touchbar-claude · Running a command · 2m**.
- **Tap a buddy** to jump to that session and make it the big mascot. It stays there until it ends, stepping aside only while another session needs you.
- **Or just switch windows.** Move to a VS Code, Terminal, iTerm2 or Ghostty window with a Claude session and that session becomes the big mascot. Turn this off with **Follow the window you're in** in the menu.
- **Hold a buddy to pin it.** A pinned session stays on the main stage, with a little red pin in the corner, whichever window you switch to or buddy you tap. Holding the big mascot pins the session it's showing, and holding it again unpins; holding another buddy moves the pin. The pin clears when that session ends, and a session that needs you still takes the stage until you've answered.

Where a tap takes you:

- **Terminal, iTerm2 and Ghostty:** that session's own window and tab.
- **VS Code** (and Cursor, Windsurf, VSCodium): the window that has that session's project open, even on another Space or in full screen. It can't pick the tab inside the window.
- **The Claude app:** the app comes to the front.

<br>

## Little moments (◕‿◕)

#### Tired and stressed

- **Tired** (dozing, with z's): the session's context window is at least 80% full. Try `/compact`.
- **Stressed** (trembling and sweating): your 5-hour or weekly usage limit is at least 80% used.

#### Napping

After 2 minutes with nothing happening, the mascot dozes off where it stands. It wakes when Claude gets busy, a session starts or ends, or you tap, hold or pet it.

#### Away

No keyboard or mouse for 5 minutes while Claude is idle, and the mascot curls up with a little zzz. When you're back it wakes with a jolt, and if a session finished while you were gone it waves with a green ✓. Touch Bar taps count as being there. macOS only says how long ago you last pressed a key (never which key), so it needs no permission. For a different time: `defaults write com.touchbarclaude.app awayMinutes -float 10`, then restart Touchbar Claude.

#### Running hot

When macOS says your Mac is running warm or hotter while Claude works, the mascot hammers a couple of times, puts the hammer down and fans itself, with sweat and flushed cheeks. To see it on a cool Mac: `defaults write com.touchbarclaude.app forceHot -bool true` (undo with `defaults delete com.touchbarclaude.app forceHot`).

#### Compacting

When Claude compacts a long conversation, the mascot smacks a messy stack of papers flat three times, ties it with a band and shows how much smaller it got (for example 168k → 41k tokens). It notices the compaction in the session's transcript, so it works in the Claude desktop app and in Terminal.

All three are in **Preview animation** (Away, Welcome back, Compacted) except the hot one.

#### Easy on the battery

The bar only draws as often as what's on it needs: smoothly while Claude works, far less while it waits or naps, and not at all while the display is asleep or the screen is locked.

#### Stretch timer

After an hour of Claude working, once it's idle the bar asks **Stretch timer?**

- Tap **5m**, **10m** or **15m** to start a countdown. It shows on the bar, even while Claude works.
- While the timer runs, the mascot stays put and stretches every 30 seconds.
- When the timer ends, the mascot does a full stretch and the bar pops up.
- Tap **Skip**, or ignore the prompt for 20 seconds, and it asks again after another hour of work.
- To cancel a running timer, use the menu bar icon → **Cancel stretch timer**.

#### Morning yawn

The first time the bar is idle each morning (6 to 11), it yawns.

#### Sound effects

Off by default. Turn them on from the menu bar icon → **Sound effects**. They use built-in macOS sounds: a chime when Claude needs you, a ta-da when it's done, a pop for a commit or passing tests, and a soft bonk when something fails.

#### A coder on the right 💻

A little pixel coder sits in the right corner of the Status page, with a brown backpack hanging on his chair. When the bar shows up he pulls a laptop out of the backpack, opens it and starts coding, with the screen lighting his face and little coloured lines of code flying off it. He types along whenever you type to Claude, and in short bursts of his own the rest of the time. Typing along needs the Accessibility permission (see Permissions below); without it he only codes in his own bursts.

Play with him whatever Claude is doing:

- **Tap** him: a wave, a stretch, a sip of coffee, a little celebration or a bug, picked at random.
- **Tap three or more times quickly:** he rage-types, with steam out of his ears.
- **Slide your finger over him:** he gets up out of his chair, has a big stretch and sits back down.

He's off by default, since he takes about 40 points of the bar: turn him on from the menu bar icon → **Pixel coder**. The buddies and the Allow / Deny and Stop buttons then sit just left of him.

#### Winter mode

Every year from **1 December to 19 January**, pixel snow falls across the bar onto an uneven snowbank, and a little Christmas tree with twinkling baubles stands in the right corner. To change that, use the menu bar icon → **Snow**: **Automatic** (those dates), **Always on** or **Off**. It changes straight away.

<br>

## Answer and stop from the bar (•̀ᴗ•́)و

#### Allow or Deny

When Claude asks to run a command, edit a file or use a tool, the bar shows the question, like **Run this? npm install --save-dev vitest**, with **Allow** and **Deny** buttons. Tap one and Claude carries on, without you switching windows.

- **Always** shows up when Claude Code can save the permission as a rule, so it won't ask again for that command. It only adds that rule and never changes your permission mode.
- Claude Code shows its own dialog at the same time, so you can still answer there. Whichever you answer first wins, and the bar clears.
- **Deny** tells Claude "The user said no from the Touch Bar." and it moves on.
- The bar only offers this in sessions you can answer (Terminal, iTerm2, Ghostty, VS Code and the Claude app). `claude -p` runs and scripts are never held up.

#### Stop

While Claude works in Terminal, iTerm2 or Ghostty, a **Stop** button sits on the right. Tap it, then tap the red **Stop?** within 3 seconds, and Touchbar Claude presses Esc in that session. Ghostty and iTerm2 take the key without the window coming forward. In Terminal the tab comes forward first, which needs the Accessibility permission.

<br>

## Tap and hold (｡- .•)

- **Tap** the bar to jump back to your Claude session.
- **No session running?** The mascot wanders along the bar on its own. Tap once to see **Tap to start Claude**, then tap again to open a new window and start `claude` in your home folder. It opens in Ghostty if that's where your sessions run, otherwise in Terminal.
- **Pet** the mascot by dragging a finger back and forth over it while it isn't busy: it smiles, puts on a bow and jumps for joy.
- **Hold** the bar to see details about the session: model and effort, context, plan usage, cost and project. With more than one session running, holding the mascot itself pins or unpins it instead, so hold the text for details.
- **Hold a buddy** to pin it to the main stage (see Several sessions above).
- **Change model or effort:** in that view, tap **MODEL**, choose **Model** or **Effort**, then tap an option. The app types `/model` or `/effort` into the session's tab (Terminal, iTerm2 and Ghostty, and only while Claude is idle). Claude Code also saves the choice as your default. With no session running, the choice applies to sessions you start from the bar.

<br>

## Pages: commands and stats (⌐■_■)

One button on the right of the bar cycles through the pages, showing the one a tap goes to next (mascot → / → stats → mascot). Press and hold it to pick any page from a bar of all three:

- **Mascot:** everything above.
- **/ (commands):** every slash command you can use: Claude Code's own, your project's commands and skills, yours in `~/.claude`, and your plugins' and claude.ai-synced skills. Slide to scroll and tap one to type it into the session you're using (or the one the bar is about), which is brought forward first. It's typed without pressing Return unless you turn on **Run slash commands right away**. Commands that only work in a terminal are left out for the VS Code extension panel and the Claude app.
- **Stats:** who's logged in and their plan, 5-hour and weekly usage, the current session's context, and today's tokens, prompts and sessions across every session.

When Claude needs you, the bar jumps back to the mascot page.

The / page types into whatever has the keyboard focus in that app, so keep your cursor in Claude, not in a file.

On a 13-inch MacBook Pro the Touch Bar is narrower, so the page is shrunk to keep the button in view. To change its width: `defaults write com.touchbarclaude.app pageWidth -float 480`, then restart Touchbar Claude.

<br>

## Where it works (ᵔ◡ᵔ)

Most things work everywhere Claude Code runs. The differences:

| | Terminal / iTerm2 / Ghostty | VS Code terminal | VS Code extension panel | Claude app |
|---|:---:|:---:|:---:|:---:|
| Status, costumes, reactions, buddies, sounds | ✓ | ✓ | ✓ | ✓ |
| Model, effort, context used, project | ✓ | ✓ | ✓ | ✓ |
| 5-hour and weekly usage, context limit | ✓ | ✓ | shared* | shared* |
| Session cost (API key only) | ✓ | ✓ | – | – |
| **● colour** dot in the status line | ✓ | ✓ | – | – |
| Tap jumps to the session | tab | window | window | app |
| Follow the window you're in | ✓ | ✓ | ✓ | – |
| / commands page | ✓ | ✓ | ✓ | ✓ |
| Change model or effort from the bar | ✓ | – | – | – |

\* Shared from a terminal session's status line.

### Why can't I see my usage limits? (≖_≖ )

Claude Code only shares usage limits with Touchbar Claude from a terminal session (Terminal, iTerm2 or VS Code's terminal), and only for Claude subscriptions, not API keys.

Usage limits are per account, so once any terminal session has shared them, every session shows them, including ones in the VS Code extension panel and the Claude app. They're tagged with the account that's logged in, so after you switch accounts you never see the old account's numbers.

Touchbar Claude hides them when they might be out of date: they show for up to 5 minutes after Claude's latest reply in a terminal session. If they're missing, send a message in a terminal session and hold the mascot again.

If you use your own status line, see [Already have a status line?](#already-have-a-status-line)

<br>

## Menu bar icon (˶ᵔ ᵕ ᵔ˶)

Click the Touchbar Claude icon in the menu bar for:

- **Status:** what Claude is doing right now.
- **Show on Touch Bar** / **Hide from Touch Bar**
- **Keep on Touch Bar:** brings the bar back on every status change.
- **Pop up when status changes:** brings the bar back when Claude needs you or finishes.
- **Sound effects:** plays a sound when Claude needs you, finishes, commits, passes tests or hits an error.
- **Speech bubbles:** on by default. See [Speech bubbles](#speech-bubbles) below.
- **Pixel coder:** off by default. The little coder in the right corner of the Status page.
- **Snow:** Automatic (1 December to 19 January), Always on or Off. See [Winter mode](#winter-mode).
- **Do not disturb:** for 1 hour, 3 hours, until tomorrow morning, or until you turn it off. No sounds, and the bar doesn't pop up by itself. Handy for screen sharing and meetings.
- **Follow the window you're in:** on by default. Switching to a window with a Claude session makes it the big mascot.
- **Run slash commands right away:** presses Return after typing a command from the / page.
- **Plan usage bars:** two thin bars along the Status page, 5-hour usage on the top edge and weekly on the bottom, coloured like the details view and dimmed when no status line has saved usage for 15 minutes (on by default; from nokzon's #19).
- **Only while Claude is running:** on by default. The bar, the Control Strip mascot and this icon hide a few seconds after the Claude app and every Claude Code session have quit, and come back when one starts.
- **Cancel stretch timer:** shown only while a timer runs.
- **Preview animation:** plays any state without a session, for example Building, Needs you, Done + flag, Tired, Stressed, Napping, Stretch break, Morning yawn, the Stretch timer prompt, Done after a quick or a long turn, a long way into a turn, each tool costume, Committed!, Oops, Several sessions, the permission question, the Stop button, 6 7 and the speech bubbles.
- **Quit Touchbar Claude**

### Speech bubbles

The menu bar mascot hops and a pixel speech bubble pops out under it when a session:

- **Needs your OK** for a tool, with what it wants to do, like **Run this: npm test**.
- **Has a question** for you, with the question.
- **Has a plan** for you to check.
- **Is finished** after a turn of 20 seconds or more, with the start of Claude's last reply.

Click a bubble to jump to that session, or its **×** to just close it. Bubbles never take focus, close after 6 seconds or more (longer messages stay up longer), and stack behind the newest one (hover to see them all). They stay quiet while that session's app is in front and during Do not disturb. Turn them off from the menu bar icon → **Speech bubbles** → **Show speech bubbles**.

Change how they read in the same **Speech bubbles** menu:

- **Font:** Rounded (the default), System, Pixel (Pixelify Sans) or Monospaced. Any installed font works too: `defaults write com.touchbarclaude.app bubbleFont "Avenir Next"`.
- **Size:** Small, Medium or Large.
- **Length:** how much of the message to show: 2, 4 (the default) or 8 lines. When there's more, click **Show more ▾** in the bubble to open it up to 22 lines, and **Show less ▴** to close it again. Bubbles get wider and stay up longer (up to 20 seconds) for longer messages.
- **Preview** shows one bubble of each kind with your settings.

Claude's reply is read straight from the session's transcript when the bubble opens; nothing of it is saved anywhere. The pixel font is [Pixelify Sans](https://github.com/eifetx/Pixelify-Sans) (SIL Open Font License, in `Resources/`).

<br>

## All the states (ﾉ◕ヮ◕)ﾉ

These are renders of each state from the app's drawing code, not photos of a Touch Bar. The files are in [`screenshots/`](screenshots). To see any of them animate, use **Preview animation** from the menu bar icon.

| Feature | Screenshot |
|---|---|
| Ready (session open) | ![Ready](screenshots/01-ready.png) |
| Tap to start Claude (no session) | ![Tap to start Claude](screenshots/02-tap-to-start.png) |
| Building | ![Building](screenshots/03-building.png) |
| Needs you | ![Needs you](screenshots/04-needs-you.png) |
| Done + flag | ![Done](screenshots/05-done.png) |
| Tired (context full) | ![Tired](screenshots/06-tired.png) |
| Stressed (usage limit) | ![Stressed](screenshots/07-stressed.png) |
| Napping | ![Napping](screenshots/08-napping.png) |
| Petting | ![Petting](screenshots/09-petting.png) |
| Stretch break | ![Stretch break](screenshots/10-stretch-break.png) |
| Morning yawn | ![Morning yawn](screenshots/11-morning-yawn.png) |
| Stretch timer prompt | ![Stretch timer prompt](screenshots/12-stretch-timer-prompt.png) |
| Stretch timer countdown | ![Stretch timer countdown](screenshots/13-stretch-timer-countdown.png) |
| Hold: model, context, usage | ![Details](screenshots/14-details.png) |
| Change model | ![Model picker](screenshots/15-model-picker.png) |
| Change effort | ![Effort picker](screenshots/16-effort-picker.png) |
| Next session (no session open) | ![Next session](screenshots/17-next-session.png) |
| Reading files | ![Reading](screenshots/18-reading.png) |
| Searching | ![Searching](screenshots/19-searching.png) |
| Running a command | ![Running a command](screenshots/20-running-command.png) |
| Thinking | ![Thinking](screenshots/21-thinking.png) |
| Running a subagent | ![Subagent](screenshots/22-subagent.png) |
| Committed! | ![Committed](screenshots/23-committed.png) |
| Tests passed! | ![Tests passed](screenshots/24-tests-passed.png) |
| Oops | ![Oops](screenshots/25-oops.png) |
| Several sessions: buddies | ![Buddies](screenshots/26-buddies.png) |
| A buddy on the main stage | ![Buddy on stage](screenshots/27-buddy-on-stage.png) |
| / commands page | ![Commands](screenshots/28-commands.png) |
| Stats page | ![Stats](screenshots/29-stats.png) |

<br>

## Install („• ֊ •„)

Get the code and go to the project folder:

```bash
git clone https://github.com/Zuwayr/touchbar-claude.git
cd touchbar-claude
```

Run the installer. It builds the app, sets up the Claude Code hooks and status line, and starts it:

```bash
./install.sh
```

To have it start on its own every time you log in, run this once instead:

```bash
./install.sh --login
```

Started at login, it also comes back on its own if it ever crashes. **Quit Touchbar Claude** in the menu keeps it closed until you next log in.

Claude Code reads its hooks when a session starts, so sessions that were already open pick up the new ones only after you restart them.

### Already have a status line?

The installer leaves your status line in place, so the context limit, usage and session colour dot won't show.

To get them, add this near the top of your status line script:

```bash
input=$(cat)
[ -x "$HOME/.claude/claudebar/claudebar-statusline.sh" ] && printf '%s' "$input" | "$HOME/.claude/claudebar/claudebar-statusline.sh"
```

If your script already has a line like `input=$(cat)`, add only the second line below it, using your own variable name. This works for shell scripts (bash, zsh or sh).

Thanks to [@TheIrrelevant](https://github.com/TheIrrelevant) for the tip!

<br>

## Permissions (・_・;)

macOS asks for these the first time a feature needs them:

- **Accessibility** (System Settings → Privacy & Security → Accessibility): to switch to the right VS Code window, follow the window you're in, type slash commands, and let the pixel coder type along with you (only while he's turned on, and only when you type, never which keys). If a tap stops switching windows after you allowed it, remove Touchbar Claude from that list with **−** and tap a buddy again to be asked afresh.
- **Automation → Terminal** (or iTerm2, or Ghostty): to bring a session's tab forward and to type `/model` or `/effort`. Click **Allow** when asked.

<img width="307" height="233" alt="image" src="https://github.com/user-attachments/assets/55aa0922-937b-41c1-bb30-450b2f58749b" />

So that macOS remembers these across rebuilds, the installer creates a local, self-signed "Touchbar Claude Local" code signing certificate in your login keychain and signs every build with it. It can only sign code and isn't trusted for anything else. Remove it any time with `security delete-identity -c "Touchbar Claude Local"`.

<br>

## Everyday use (๑'ᵕ'๑)⸝*

You only need to install once. After that:

- **Start it** (for example after restarting your Mac): `open ~/Applications/"Touchbar Claude.app"`, or find it in Spotlight
- **After changing the code:** run `./install.sh` again. It rebuilds, reinstalls and restarts it
- **Preview an animation:** menu bar icon → Preview animation
- **Stop it:** menu bar icon → Quit Touchbar Claude

<br>

## Updating 〜⁠(⁠꒪⁠꒳⁠꒪⁠)⁠〜

Touchbar Claude doesn't update itself. To get the latest version, go to the project folder and pull the changes:

```bash
cd path/to/touchbar-claude
git pull
```

Then run the installer again. It rebuilds the app, refreshes the Claude Code hooks and restarts Touchbar Claude:

```bash
./install.sh
```

If you set it up to start at login, use `./install.sh --login` instead.

<br>

## Uninstall (•́ ᴖ •̀)

```bash
./install.sh --uninstall
```

This removes the hooks, the status line and the app's data. To also remove the signing certificate: `security delete-identity -c "Touchbar Claude Local"`.

<br>

## Credits (っ˘ω˘ς )

- [Janelle Tan (@nokzon)](https://github.com/nokzon) made [Touchbar Claude](https://github.com/nokzon/touchbar-claude).
- [@DaliaAbb](https://github.com/DaliaAbb) added tap to start, the roaming and napping mascot, tired and stressed moods, petting, the stretch timer, the morning yawn and model and effort choices from the bar ([their fork](https://github.com/DaliaAbb/touchbar-claude)).
- [@kespeee](https://github.com/kespeee) made the menu bar speech bubbles ([their fork](https://github.com/kespeee/touchbar-claude)).
- [@stsak19](https://github.com/stsak19) added the slash command and stats pages, usage shared across sessions and accounts, showing only while Claude is running, the 13-inch layout, stable local signing, the pixel coder and winter mode ([their fork](https://github.com/stsak19/touchbar-claude)).
- [@Varun1102](https://github.com/Varun1102) worked out background subagent tracking, reading only the end of huge transcripts and restarting after a crash ([their fork](https://github.com/Varun1102/touchbar-claude)).
- [@sabuz796](https://github.com/sabuz796) drew the app icon from the mascot ([their fork](https://github.com/sabuz796/touchbar-claude)).
- [@BlueCheeseburger](https://github.com/BlueCheeseburger) made the mascot nap when you're away, fan itself when the Mac runs hot and smack the papers on compaction ([their fork](https://github.com/BlueCheeseburger/touchbar-claude)).
- [@Zuwayr](https://github.com/Zuwayr) brought these together and added tool costumes, reactions, buddies with session colours, jumping to and following sessions across Terminal and VS Code, and sound effects.

<br>

## License

Made by [Janelle Tan](https://github.com/nokzon). Released under the [MIT License](LICENSE).

If you share or build on this, please keep the copyright notice and link back to the [original project](https://github.com/nokzon/touchbar-claude).

The MIT License also applies to all earlier versions of this project.
