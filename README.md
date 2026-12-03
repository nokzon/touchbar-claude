# Touchbar Claude

A little Claude guy on your MacBook Touch Bar that shows what Claude Code is doing!

<img width="900" alt="image" src="https://github.com/user-attachments/assets/f6561446-86c8-4908-834e-499452944474" />

<br>

## What it shows (╭ರ_•́)

### Several sessions: one chip each

With two or more Claude Code sessions running, say one in each Terminal tab, the bar shows one chip per session, so you can see which one needs you next. To keep the one-line status instead, turn off **Show a chip per session** in the menu bar icon.

<img width="1004" alt="Touch Bar with five session chips: login bug asking for permission, dark mode finished, billing and API docs working, website idle" src="docs/images/chips-needs-you.png" />

**login bug** has been asking for permission for 3 minutes, **dark mode** finished 2 minutes ago, **billing** and **API docs** are working, and **website** is waiting for its first prompt.

<img width="1004" alt="Touch Bar with four session chips: dark mode finished, billing, API docs and login bug working" src="docs/images/chips-working.png" />

Nothing is asking for permission: **dark mode** finished, and the other three are working.

| Chip | Means |
|---|---|
| Pulsing orange, **!** | Asking for permission. Shows how long it has waited |
| Green, **✓** | Finished: your turn. Shows how long ago |
| Spinner | Working |
| Grey ring | Idle, waiting for your first prompt |

Chips are sorted by who needs you: asking first, then finished, then working, then idle. Within a group, the one that has waited longest comes first.

Each chip shows the session's name, the one Claude Code shows in `claude agents` and as the tab title (a name you gave it, else its AI-written title). A session without a name yet shows its git branch, or its project on `main` or `master`. Projects that share a prefix show only what differs (`acme-web` and `acme-api` become `web` and `api`), and identical names are numbered (`api`, `api 2`). Sessions whose processes have exited are hidden.

### One session

With one session, the bar shows what it's doing in words:

#### Ready

<img width="1085" height="30" alt="Touch Bar Shot 2026-11-20 at 5 11 59 PM" src="https://github.com/user-attachments/assets/058f16f5-76c1-4f45-9292-b77e7c42cda8" />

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

## Tap and hold (｡- .•)

- **Tap a chip** to jump to that session's Terminal tab.
- **Hold a chip** to see that session's details. Tap while they show to jump to it.
- **Tap the mascot** to jump to the session it's reacting to (the only one, when there's just one).
- **Hold the mascot** to see that session's details.

The details close by themselves after 15 seconds, or when you hold anywhere on the bar again.

<img width="1004" alt="Touch Bar showing details for the held billing chip: model, context, 5-hour and weekly usage, project and branch" src="docs/images/chip-details.png" />

Holding **billing**: its model, context, plan usage, and project and branch.

### What the details show

What you see depends on where you're using Claude Code:

| Detail | Claude app | Terminal |
|---|:---:|:---:|
| Model and effort | ✓ | ✓ |
| Context used | ✓ | ✓ |
| Context limit | – | ✓ |
| 5-hour and weekly usage | – | ✓ |
| Project and branch | ✓ | ✓ |

#### Claude app

<img width="1085" height="30" alt="Touch Bar Shot 2026-11-30 at 1 19 04 AM" src="https://github.com/user-attachments/assets/8e0b7f41-957c-474d-b4ed-5280b057588b" />

<br>

#### Terminal

<img width="1085" height="30" alt="Touch Bar Shot 2026-11-30 at 1 20 00 AM" src="https://github.com/user-attachments/assets/5912ab0d-c8c7-4812-9372-39adf184c05e" />

<br>

### Jumping to a Terminal tab

A tap finds the session's tab: the tab running it or, for a background session, the `claude agents` tab showing it (by its title, the session's name). If no tab shows it, Terminal comes forward. Other apps (iTerm, VS Code, the Claude app) come forward without picking a tab.

The first time, macOS asks whether Touchbar Claude may control Terminal: click **Allow**. If you say no, a tap only brings Terminal forward. You can change it in System Settings → Privacy & Security → Automation; Terminal doesn't need restarting. To check it without tapping:

```bash
~/touchbar-claude/install.sh --check
```

<br>

### Why can't I see my usage limits? (≖_≖ )

Claude Code only shares usage limits with Touchbar Claude in Terminal, and only for Claude subscriptions, not API keys.

Touchbar Claude hides them when they might be out of date, so you'll see them:

- after Claude's first reply in a Terminal session
- for up to 5 minutes after Claude's latest reply
- for the session whose details you're looking at

If they're missing, send a message in that session and hold its chip (or the mascot) again.

If you use your own status line, see [Already have a status line?](#already-have-a-status-line)

<br>

## Install („• ֊ •„)

You need a MacBook Pro with a Touch Bar, and Apple's Command Line Tools to build it (if they're missing, the installer tells you how to get them).

Paste this into Terminal:

```bash
git clone https://github.com/nokzon/touchbar-claude.git ~/touchbar-claude && ~/touchbar-claude/install.sh --login
```

That downloads it to `~/touchbar-claude`, builds the app, adds its Claude Code hooks, starts it, and starts it again whenever you log in. To start it yourself instead, leave off `--login`.

Claude sessions that are already open show up after their next prompt. The first time you tap a session chip, macOS asks whether Touchbar Claude may control Terminal: click **Allow**.

### Already have a status line?

The installer leaves your status line in place, so the context limit and usage won't show on the Touch Bar.

To get both, add this near the top of your status line script:

```bash
input=$(cat)
[ -x "$HOME/.claude/claudebar/claudebar-statusline.sh" ] && printf '%s' "$input" | "$HOME/.claude/claudebar/claudebar-statusline.sh"
```

If your script already has a line like `input=$(cat)`, add only the second line below it, using your own variable name. This works for shell scripts (bash, zsh or sh).

Thanks to [@TheIrrelevant](https://github.com/TheIrrelevant) for the tip!

<br>

## Everyday use (๑'ᵕ'๑)⸝*

You only need to install once. After that:

- **Start it** (if you didn't use `--login`): `open ~/touchbar-claude/build/Touchbar\ Claude.app`
- **Preview an animation:** menu bar icon → Preview animation
- **Stop it:** menu bar icon → Quit Touchbar Claude
- **Check it may switch Terminal tabs:** `~/touchbar-claude/install.sh --check`
- **After changing the code:** `~/touchbar-claude/install.sh` rebuilds and restarts it
- **Show made-up sessions** (for screenshots): quit it, then `open ~/touchbar-claude/build/Touchbar\ Claude.app --args --demo chips` (or `working`, `details`). Quit and open it again for your real sessions

<br>

<img width="307" height="233" alt="image" src="https://github.com/user-attachments/assets/55aa0922-937b-41c1-bb30-450b2f58749b" />

<br>

## Updating 〜⁠(⁠꒪⁠꒳⁠꒪⁠)⁠〜

Touchbar Claude doesn't update itself. To get the latest version:

```bash
~/touchbar-claude/install.sh --update
```

That downloads the latest version, rebuilds the app, refreshes its Claude Code hooks and restarts it. If it starts at login, it keeps doing so.

To hear about new versions, click **Watch → Custom → Releases** at the top of the GitHub page.

<br>

## Uninstall (•́ ᴖ •̀)

```bash
~/touchbar-claude/install.sh --uninstall && rm -rf ~/touchbar-claude
```

That removes its Claude Code hooks (your own hooks and status line stay), its files in `~/.claude/claudebar`, starting at login and its permission to control Terminal, then deletes the app. Your Claude Code settings from before the last install are kept in `~/.claude/settings.json.claudebar-backup`.

<br>

## License

Made by [Janelle Tan](https://github.com/nokzon). Released under the [MIT License](LICENSE).

If you share or build on this, please keep the copyright notice and link back here.

The MIT License also applies to all earlier versions of this project.
