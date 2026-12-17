![Nook](docs/preview.png)

# Nook

Your MacBook's notch, put to work. Nook turns the notch into a small panel for:

- **Music**: what's playing in Spotify or Music, with play/pause and skip.
- **Battery**: charge level and whether you're charging.
- **Agents**: your Claude Code and Codex sessions. Nook shows whether each one is working, done or needs you, and alerts you in the notch when it needs you.

The UI follows the system language (English or Czech).

## Install

Requires macOS 14 or later and Apple's Command Line Tools (no Xcode needed).

```sh
./build.sh run
```

This builds `~/Applications/Nook.app` and starts it. To connect Claude Code and Codex, run `python3 hooks/install.py` once; see [hooks/README.md](hooks/README.md).

When the sources change (for example, synced from another Mac), Nook rebuilds and restarts itself.
