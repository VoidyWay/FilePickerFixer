# Agent instructions

## Simulator UI checks

Drive the simulator or emulator UI with `agent-device` (tap, type, scroll, read the screen). It is
on PATH, allowed in Claude Code and OpenCode, and never asks for approval, so checks run while the
owner is away. Start with `agent-device open <bundle-id> --platform ios --udid <UDID> --session
<name>`, act with `press @eN --settle`, and end with `agent-device close --session <name>`. Build,
install and launch with `xcodebuild` and `xcrun simctl`. Claude Code: don't use the desktop app's
simulator panel for this, because it waits for the owner's approval at the Mac; if it already
refused or went unanswered, report that instead of driving the simulator another way. Full rules:
`~/.config/opencode/AGENTS.md`.
