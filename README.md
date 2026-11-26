# Pip: a desk cat for Claude Code

Pip is a small cat that sits on your screen, on top of everything (even full-screen YouTube), and watches your Claude Code chats for you.

- **When a chat finishes:** a bubble pops up above the cat with a sound. Click it to jump straight to that chat.
- **When Claude asks you something:** the question appears under the cat. This covers multiple-choice questions, "yes / no" questions, and permission prompts like "Allow this command?". Click your answer and Claude keeps going. Your video keeps playing because the cat never takes focus.
- **The cat reacts:** it hops while Claude works, jumps when it's done, tilts its head when it has a question, and dozes off when nothing is happening.

<img src="Resources/cat.png" width="120" alt="Pip the cat">

**Needs:** a Mac (macOS 14 or newer) and Claude Code. Use it in the Code tab of the Claude desktop app, or `claude` in a terminal. It doesn't work with regular Claude chats on claude.ai.

## Install

In Claude Code, run:

```
/plugin marketplace add vitjapavlin75-gif/pip-desk-cat
/plugin install pip@pip-desk-pet
```

Or from a terminal:

```bash
claude plugin marketplace add vitjapavlin75-gif/pip-desk-cat && claude plugin install pip@pip-desk-pet
```

Then **open a new Claude Code chat**. The cat appears on the right side of your screen.

## Using it

- **Drag** the cat anywhere.
- **Click a bubble** to open that chat. Click **×** to dismiss it.
- **Right-click the cat**, or click the 🐱 in the menu bar, for these settings: turn sounds off, start Pip at login, reset its position, quit, or stop it from catching questions so they stay in Claude.
- On any question card, **Answer in Claude instead** hands that question back to the chat.

If the cat isn't running, nothing changes. Claude Code works exactly as it does without the plugin.

## Uninstall

```
/plugin uninstall pip@pip-desk-pet
```

Then right-click the cat and choose **Quit Pip**.

## For developers

The app is in `Sources/` (Swift, AppKit + SwiftUI, no dependencies). `./build.sh` rebuilds `app/Pip.app` for both Apple Silicon and Intel Macs. The plugin's hooks are in `hooks/hooks.json`. Each hook sends its event to the app over `127.0.0.1:47821` and, for questions, waits for your answer. What the cat sees is logged to `~/Library/Logs/Pip.log`.

To use your own pet, replace `Resources/cat.png` with a PNG that has a transparent background, then run `./build.sh`.
