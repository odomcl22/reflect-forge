#!/usr/bin/python3
"""Deterministic Reflect Forge bridge for testing the tool loop without a model.

A real bridge can replace respond() with inference through the selected model.
Read a single JSON object from stdin and write only the answer to stdout.
"""
import json
import re
import sys


def respond(model, messages):
    results = {}
    prompt = ""
    for message in reversed(messages):
        if message.get("role") != "user":
            continue
        text = message.get("content", "")
        match = re.match(r"Tool result \((\w+)\)\s*([\s\S]*)", text)
        if not match:
            prompt = text
            break
        try:
            results[match[1]] = json.loads(match[2])
        except ValueError:
            results[match[1]] = {}

    def tool(name, **args):
        return json.dumps({"tool": name, "args": args})

    if "list" not in results:
        return tool("list", path=".")
    listing = results["list"]
    entries = listing.get("entries", []) if isinstance(listing, dict) else []
    readme = next((item.get("name") for item in entries
                   if item.get("name", "").lower() == "readme.md" and not item.get("directory")), None)
    if readme and "read" not in results:
        return tool("read", path=readme)
    folders = sum(1 for item in entries if item.get("directory"))
    files = len(entries) - folders
    file_text = "1 file" if files == 1 else f"{files} files"
    folder_text = "1 folder" if folders == 1 else f"{folders} folders"
    summary = f"I found {file_text} and {folder_text} in the top-level listing."
    read = results.get("read")
    if isinstance(read, dict) and read.get("content", "").strip():
        first = read["content"].strip().splitlines()[0].lstrip("# ").strip()
        summary += f" The first line of {readme} reads “{first[:120]}”."
    change = re.search(r"\b(create|write|add|make|generate|draft)\b.{0,90}\b(note|file)\b", prompt, re.I)
    negated = re.search(r"\b(no|never|without|do not|don['’]t|avoid|only|read-only)\b", prompt, re.I)
    if change and not negated and "propose" not in results:
        if any(item.get("name", "").lower() == "reflect-note.md" for item in entries):
            return summary + " I left the existing reflect-note.md untouched."
        return tool("propose", path="reflect-note.md", content="# Workspace note\n\n" + summary + "\n")
    if "propose" in results:
        return summary + " I proposed a workspace note in `reflect-note.md` for your review."
    return summary + " This is the offline demo. Ask me to `create a workspace note` to try the review flow."


if __name__ == "__main__":
    request = json.load(sys.stdin)
    print(respond(request["model"], request["messages"]), end="", flush=True)
