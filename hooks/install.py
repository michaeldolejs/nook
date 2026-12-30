#!/usr/bin/env python3
"""Connects Claude Code, Codex, Antigravity and OpenCode to Nook. Backs up config files first.

Claude: adds alert and clear hooks to ~/.claude/settings.json.
Codex:  wraps the existing `notify` command in ~/.codex/config.toml so both run.
Antigravity: adds a "nook" entry to ~/.gemini/config/hooks.json, if Antigravity is used.
OpenCode: puts a small plugin in ~/.config/opencode/plugins, if OpenCode is used.
"""
import json, os, re, shutil, sys, time

home = os.path.expanduser("~")
# A build from source lives in ~/Applications, a downloaded copy usually in /Applications.
places = [f"{home}/Applications", "/Applications"]
nook = next((p for p in (f"{d}/Nook.app/Contents/MacOS/Nook" for d in places) if os.path.exists(p)), None)
if nook is None:
    sys.exit("Nook.app not found. Move it into Applications first, then run this again.")
wrapper = os.path.join(os.path.dirname(os.path.abspath(__file__)), "codex-notify.sh")
stamp = time.strftime("%Y%m%d-%H%M%S")

# Claude Code
path = f"{home}/.claude/settings.json"
settings = json.load(open(path)) if os.path.exists(path) else {}
# The first three raise the alert (permission prompts, questions, plans, idle
# waiting); the last two mean Claude is moving again and clear it.
alert, clear = f'"{nook}" --hook claude', f'"{nook}" --clear claude'
wanted = [
    ("Notification", None, alert),
    ("PermissionRequest", None, alert),
    ("PreToolUse", "AskUserQuestion|ExitPlanMode", alert),
    ("Stop", None, f'"{nook}" --done claude'),
    ("UserPromptSubmit", None, clear),
    ("PostToolUse", None, clear),
]
hooks = settings.setdefault("hooks", {})
missing = [
    (event, matcher, command) for event, matcher, command in wanted
    if not any(command == h.get("command") for e in hooks.get(event, []) for h in e.get("hooks", []))
]
if not missing:
    print("Claude: already connected")
else:
    if os.path.exists(path):
        shutil.copy(path, f"{path}.bak-{stamp}")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    for event, matcher, command in missing:
        entry = {"hooks": [{"type": "command", "command": command}]}
        if matcher:
            entry = {"matcher": matcher, **entry}
        hooks.setdefault(event, []).append(entry)
    json.dump(settings, open(path, "w"), indent=2, ensure_ascii=False)
    print("Claude: hooks added:", ", ".join(event for event, _, _ in missing))

# Codex
path = f"{home}/.codex/config.toml"
if os.path.exists(path):
    text = open(path).read()
    match = re.search(r"^notify\s*=\s*\[(.*?)\]\s*$", text, re.M | re.S)
    if match and "codex-notify.sh" in match.group(1):
        # The project folder may have moved (Notch → Nook): point every copy of
        # the wrapper path, plain or JSON-escaped inside another tool's
        # argument, at this folder.
        old = match.group(1)
        new, pos = old, 0
        while (end := new.find("codex-notify.sh", pos)) >= 0:
            end += len("codex-notify.sh")
            start = new.rfind('"', 0, end) + 1
            found = new[start:end]
            escaped = "\\/" in found
            target = wrapper.replace("/", "\\\\/") if escaped else wrapper
            new = new[:start] + target + new[end:]
            pos = start + len(target)
        if new != old:
            shutil.copy(path, f"{path}.bak-{stamp}")
            open(path, "w").write(text[:match.start(1)] + new + text[match.end(1):])
            print("Codex: wrapper path updated")
        else:
            print("Codex: already connected")
    else:
        shutil.copy(path, f"{path}.bak-{stamp}")
        previous = match.group(1).strip() if match else ""
        line = f'notify = [ {json.dumps(wrapper)}{", " + previous if previous else ""} ]'
        text = text[:match.start()] + line + text[match.end():] if match else line + "\n" + text
        open(path, "w").write(text)
        print("Codex: notify wrapped")

# Antigravity
folder = f"{home}/.gemini/config"
if os.path.isdir(folder):
    path = f"{folder}/hooks.json"
    config = json.load(open(path)) if os.path.exists(path) and os.path.getsize(path) else {}
    # Antigravity waits for each hook and reads JSON back; {} means "carry on".
    def command(flag):
        return {"type": "command", "command": f'"{nook}" --{flag} antigravity > /dev/null 2>&1; echo "{{}}"', "timeout": 5}
    # The model is called: at work. The loop ends: done. Permission prompts have
    # no hook, and one before every tool could change what Antigravity allows.
    entry = {"PreInvocation": [command("clear")], "Stop": [command("done")]}
    # Turned off by hand stays off.
    if config.get("nook", {}).get("enabled") is False:
        entry["enabled"] = False
    if config.get("nook") == entry:
        print("Antigravity: already connected")
    else:
        if os.path.exists(path):
            shutil.copy(path, f"{path}.bak-{stamp}")
        config["nook"] = entry
        json.dump(config, open(path, "w"), indent=2, ensure_ascii=False)
        print("Antigravity: hooks added")

# OpenCode
folder = f"{home}/.config/opencode"
if os.path.isdir(folder) or os.path.isdir(f"{home}/.local/share/opencode"):
    path = f"{folder}/plugins/nook.js"
    template = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "opencode-nook.js")).read()
    plugin = template.replace('"__NOOK__"', json.dumps(nook))
    if os.path.exists(path) and open(path).read() == plugin:
        print("OpenCode: already connected")
    else:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        open(path, "w").write(plugin)
        print("OpenCode: plugin installed")
