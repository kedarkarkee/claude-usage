# Claude Usage

A tiny macOS menu bar app that shows your [Claude Code](https://claude.com/claude-code) token usage, estimated cost and request log at a glance.

The menu bar shows today's tokens and cost (e.g. `1.2M · $3.40`). Click it for the dashboard:

- **Overview** – current 5-hour window (all sessions combined), today / 7d / 30d / all-time totals, 30-day cost chart, token breakdown and cache hit rate
- **Projects** – cost and tokens per project
- **Models** – cost and tokens per model
- **Log** – the 40 most recent requests

Everything is read locally from `~/.claude/projects/**/*.jsonl`. Nothing leaves your Mac. It refreshes every 30 seconds.

## Download and install (no build needed)

1. Download **ClaudeUsage.zip** from the [latest release](https://github.com/rshnkunwar/claude-usage/releases/latest).
2. Unzip it and drag **ClaudeUsage.app** into `/Applications`.
3. The app is not notarized by Apple, so macOS will block the first launch. Either:
   - Right-click the app → **Open** → **Open**, or
   - run `xattr -dr com.apple.quarantine /Applications/ClaudeUsage.app` in Terminal.
4. Look for the sparkle icon in the menu bar.

Requires macOS 14 or later. Works on Apple Silicon and Intel. To start it at login: System Settings → General → Login Items → add ClaudeUsage.

## Build from source

Requires Xcode or the Command Line Tools (Swift 5.9+).

```sh
./build.sh            # builds a universal ClaudeUsage.app
./build.sh --install  # also copies it to /Applications
./build.sh --zip      # also creates ClaudeUsage.zip for distribution
```

## Publish a release

```sh
./build.sh --zip
gh release create v1.0.0 ClaudeUsage.zip --title "v1.0.0" --notes "Release notes"
```

## Notes

- Costs use Anthropic API list prices per model (including 5-minute vs 1-hour cache-write rates and fast mode), so they match the session cost Claude Code reports. Edit `Pricing.table` in `Sources/ClaudeUsage/Data.swift` when prices change. On a Pro/Max plan, treat the dollars as relative usage, not a bill.
- The 5-hour window is an approximation (starts at the hour of your first message). Your real plan quota is not stored locally.
- Only Claude Code usage is counted, not claude.ai chat.
