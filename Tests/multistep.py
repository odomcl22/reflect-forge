#!/usr/bin/python3
"""Window QA bridge. Only reply to the harness. Never open project files."""
import json
import sys

PROMISE = "I will create the page."
PAGE = """<!doctype html>
<html lang="en">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Silver Lake Trail</title>
<style>
body { background: #112522; color: #a4efd0; font: 1.2rem system-ui; margin: 10vw; }
</style>
<main>
  <h1>Silver Lake Trail</h1>
  <p>A four-mile loop through cedar groves to a clear mountain lake.</p>
</main>
</html>
"""


def respond(messages):
    results = {}
    for message in messages:
        if message["role"] != "user":
            continue
        for name in ("propose", "read"):
            header = f"Tool result ({name})"
            if message["content"].startswith(header):
                payload = message["content"][len(header):].lstrip()
                results[name], _ = json.JSONDecoder().raw_decode(payload)
    if any(m["content"] == "Create first.txt and second.txt" for m in messages):
        if "propose" in results:
            return "Done."
        name = "second.txt" if any("Previous task evidence" in m["content"] for m in messages) else "first.txt"
        return json.dumps({"tool":"propose", "args":{"path":name, "content":name}})
    if "read" in results:
        if results["read"].get("content") != PAGE:
            raise ValueError("The page read back from disk differs from the proposed HTML.")
        return "Created `trail.html` and read it back. Its heading is **Silver Lake Trail**."
    if "propose" in results:
        if not results["propose"].get("applied"):
            raise ValueError("The edit did not succeed.")
        return json.dumps({"tool": "read", "args": {"path": "trail.html"}})
    if any(PROMISE in message["content"] for message in messages):
        return json.dumps({"tool": "propose", "args": {"path": "trail.html", "content": PAGE}})
    return PROMISE


if __name__ == "__main__":
    print(respond(json.load(sys.stdin)["messages"]), end="", flush=True)
