![Nook](docs/preview.png)

# Nook

Your MacBook's notch, put to work. Nook turns the notch into a small panel for:

- **Music**: what's playing in Spotify or Music, with play/pause and skip. Optionally any other player macOS shows under Now Playing: YouTube in the browser, Tidal, SoundCloud, Podcasts.
- **Battery**: a notice when you plug in or unplug, when the battery is charged and when it runs low.
- **Focus**: a notice when Do Not Disturb or another Focus turns on or off (off by default).
- **Agents**: your Claude Code, Codex, Antigravity and OpenCode sessions. Nook shows whether each one is working, done or needs you, and alerts you in the notch when it needs you.

## Download

**[Download the latest Nook (DMG)](https://github.com/michaeldolejs/nook/releases/latest)**, open it and drag Nook into Applications. Requires macOS 14 or later, Apple Silicon or Intel.

Nook isn't signed with an Apple Developer ID, so macOS blocks the first launch. Open **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.

When a new version comes out, Nook tells you and offers the download.

To get alerts from Claude Code, Codex, Antigravity and OpenCode, download this repository and run `python3 hooks/install.py` once; see [hooks/README.md](hooks/README.md).

## Build from source

Requires macOS 14 or later and Apple's Command Line Tools (no Xcode needed).

```sh
./build.sh run
```

This builds `~/Applications/Nook.app` and starts it. To connect Claude Code, Codex, Antigravity and OpenCode, run `python3 hooks/install.py` once; see [hooks/README.md](hooks/README.md).

## Contact

Questions or problems: [michael.dolejs@me.com](mailto:michael.dolejs@me.com)
