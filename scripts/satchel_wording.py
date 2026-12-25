#!/usr/bin/env python3
"""Satchel's wording, applied to the app's text table.

OpenMinis keeps its English text in src/ios/Localizable.xcstrings. Satchel
changes what the user reads without touching the keys the code looks up, so
this script can be run again after every merge from upstream:

    python3 scripts/satchel_wording.py

It renames the app, swaps developer terms for plain ones in English, and
renames the app in every other language. It is safe to run more than once.
"""
import json, re, os

P = os.path.join(os.path.dirname(__file__), "..", "src", "ios", "Localizable.xcstrings")
NAME = re.compile(r"(?<![A-Za-z_$\[-])Minis(?![A-Za-z_])")

EXACT = {
    "Manual Bearer Token": "API Key (Manual)", "Set Manual Bearer Token": "Set API Key Manually",
    "Manual Token": "Manual Key", "Instance not found": "Provider not found",
    "Custom API Base": "Custom Server Address", "Custom API Base (Optional)": "Custom Server Address (Optional)",
    "Routing Strategy": "When a Model Fails or Is Busy", "Fallback": "Try the Next Model",
    "Load Balance": "Spread Work Across Models", "Fallback Strategy": "When to Try the Next Model",
    "Input Modality": "Can Read", "Output Modality": "Can Produce", "Set All Bypass": "Allow Everything",
    "Allow minis-config": "Let Models Change Settings", "Configuration Tool": "Settings Changes",
    "Enhanced Background Execution": "Keep Working in the Background", "Keep-Alive": "Stay Awake",
    "AOJIT Optimization": "Speed", "AOJIT": "Speed", "Shell Terminal": "Terminal",
    "Rootfs Management": "Linux System", "Browser Settings": "Browser", "Container Network": "Network",
    "Open Terminal": "Terminal", "Open Browser": "Browser",
    "❌ Task failed": "Task failed", "⏸ Task paused": "Task paused", "✅ Task completed": "Task finished",
    "Loading models...": "Loading models…",
    "Could not fetch the model list automatically.": "Couldn't get the model list.",
    "Retry": "Try Again", "MCP Integrations": "Connections", "MCPs in Session": "Connections in This Chat",
    "Skills in Session": "Skills in This Chat", "Memories in Session": "Memories in This Chat",
    "Voice Services": "Voice", "Voice Service": "Voice",
    "Manage ASR/TTS models and Voice Services visibility.": "Choose the models for speech to text and reading aloud.",
    "Keep Screen On": "Keep Screen Awake", "Copy Session Data": "Copy Chat Data",
    "No providers configured": "No providers yet", "Add a provider to get started.": "Add one to start chatting.",
    "Session Token Usage": "Token Usage in This Chat", "Tokens (Session Total)": "Tokens (Chat Total)",
    "Sessions are distributed across models. Each session sticks to its assigned model unless it fails.":
        "Chats are spread across models. Each chat stays with its model unless it fails.",
    "Retry in %llds (%lld/%lld)": "Trying again in %1$lld seconds",
    "Empty folder": "This folder is empty", "Preview not available": "No preview for this kind of file",
    "Could not read file": "Couldn't read this file", "I Understand & Agree": "Continue",
    "Install Rootfs": "Install Linux System", "About Rootfs": "About the Linux System",
    "Short-Lived (~30s)": "About 30 Seconds", "Location Tracking": "Stay Awake Using Location",
    "Prefer Continued Background Processing (iOS 26+)": "Use iOS Background Tasks When Possible",
    "Task Status Privacy": "Hide Chat Names in Notifications", "Background Speak": "Read Aloud in the Background",
    "Hidden": "Hidden from Picker", "Model Groups": "Model Groups (Advanced)",
    "Groups let you combine models for fallback or load balancing.":
        "A group tries the next model when one fails, or spreads work across several.",
    "Environment Variables": "Secrets and Variables", "Mount External Folders": "Folders from Files",
    "Shared Folders": "Folders Shown in Files",
    "LLM Providers": "Model Providers",
    "Block Shell Traffic If Unreachable": "Block Linux Traffic If Tailscale Is Down",
    "Diagnose Network": "Check the Connection",
    "Default Route": "How Satchel Connects",
    "Follow Default": "Same as Everything Else",
    "Launch Session": "When Satchel Opens",
    "Global Auto-Grouping": "File Chats into Projects Automatically",
}

RULES = [
    (r"\b[Cc]hat [Ss]ession(s?)\b", lambda m: "chat" + m.group(1)),
    (r"\bSessions\b", "Chats"), (r"\bsessions\b", "chats"), (r"\bSession\b", "Chat"), (r"\bsession\b", "chat"),
    (r"\bRootfs\b", "Linux System"), (r"\brootfs\b", "Linux system"),
    (r"\bSoul\b", "Personality"), (r"\bsoul\b", "personality"),
    (r"\bASR/TTS\b", "speech-to-text and read-aloud"), (r"\bTTS\b", "Read Aloud"), (r"\bASR\b", "Speech to Text"),
    (r"\bMCP [Ss]ervers\b", "connections"), (r"\bMCP [Ss]erver\b", "connection"),
]
# "session" in these means a sign-in or a shell, not a chat.
KEEP = re.compile(r"sign|log ?in|OAuth|auth|cookie|SSH|shell|terminal|URL|token|expire", re.I)


def unit(value):
    return {"stringUnit": {"state": "translated", "value": value}}


def rename_everywhere(node):
    if isinstance(node, dict):
        for key, value in node.items():
            if key == "value" and isinstance(value, str):
                node[key] = NAME.sub("Satchel", value)
            else:
                rename_everywhere(value)
    elif isinstance(node, list):
        for item in node:
            rename_everywhere(item)


def main():
    with open(P, encoding="utf-8") as f:
        data = json.load(f)
    strings = data["strings"]
    changed = 0
    for key, entry in strings.items():
        if not key:
            continue
        loc = entry.setdefault("localizations", {})
        if key in EXACT:
            loc["en"] = unit(EXACT[key]); changed += 1
            continue
        if "en" in loc and "stringUnit" not in loc["en"]:
            continue  # plural forms: the rename below still reaches them
        english = loc.get("en", {}).get("stringUnit", {}).get("value", key)
        new = NAME.sub("Satchel", english)
        if not (KEEP.search(english) and re.search("session", english, re.I)):
            for pattern, replacement in RULES:
                new = re.sub(pattern, replacement, new)
        new = new.replace("a Linux System", "the Linux system").replace("Chat chat", "Chat").replace("chat chat", "chat")
        if new != english or (new != key and "en" not in loc):
            loc["en"] = unit(new); changed += 1
    for entry in strings.values():
        rename_everywhere(entry.get("localizations", {}))
    with open(P, "w", encoding="utf-8") as f:
        f.write(json.dumps(data, ensure_ascii=False, indent=2, separators=(",", " : ")) + "\n")
    print("Satchel wording applied to", changed, "entries")


if __name__ == "__main__":
    main()
