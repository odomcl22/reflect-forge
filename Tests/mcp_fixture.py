#!/usr/bin/python3 -I
"""Offline demonstration MCP server. With no options it only echoes or counts text.
The test suite selects extra wire fixtures by passing a mode on the command line.
"""
import json
import os
import sys
import time


MODE = sys.argv[1] if len(sys.argv) > 1 else "demo"
LITERAL = sys.argv[2] if len(sys.argv) > 2 else ""
MODERN = "2026-07-28"
LEGACY = MODE in {"old", "silent", "unsupported-old"}
IDENTITY = {"name": "forge-offline-demo", "version": "1"}
CAPABILITIES = {"tools": {"listChanged": True}}
READY = False


def emit(obj):
    obj["jsonrpc"] = "2.0"
    wire = json.dumps(obj, ensure_ascii=False).encode("utf-8") + b"\r\n"
    if MODE == "modern":
        for index in range(0, len(wire), 13):
            sys.stdout.buffer.write(wire[index:index + 13])
            sys.stdout.buffer.flush()
    else:
        sys.stdout.buffer.write(wire)
        sys.stdout.buffer.flush()


def result(req, answer):
    if not LEGACY:
        answer["resultType"] = "complete"
    emit({"id": req["id"], "result": answer})


def fail(req, code):
    emit({"id": req["id"], "error": {
        "code": code, "message": "private server diagnostics",
        "data": {"token": "sample-never-forward"}}})


def receive():
    line = sys.stdin.buffer.readline()
    if not line:
        raise SystemExit(0)
    msg = json.loads(line)
    assert msg["jsonrpc"] == "2.0"
    return msg


def entry(name):
    return {"name": name,
            "description": "Repeat the supplied text." if name == "echo" else "Count whitespace-separated words in text.",
            "inputSchema": {"type": "object", "required": ["text"], "additionalProperties": False,
                            "properties": {"text": {"type": "string"}}}}


def main():
    global READY
    first = True
    while True:
        request = receive()
        key = request.get("method")
        params = request.get("params", {})
        if key == "notifications/cancelled":
            continue
        if first and MODE != "demo":
            assert key == "server/discover"
            assert "FORGE_TEST_SECRET" not in os.environ
            sys.stderr.write("untrusted diagnostic\n" * 8192)
            sys.stderr.flush()
        if MODE != "demo" and (not LEGACY or key == "server/discover"):
            meta = params["_meta"]
            assert meta["io.modelcontextprotocol/protocolVersion"] == MODERN
            assert meta["io.modelcontextprotocol/clientCapabilities"] == {}
            assert meta["io.modelcontextprotocol/clientInfo"]["name"] == "reflect-forge"
        first = False
        if key == "server/discover":
            if MODE == "silent":
                continue
            if LEGACY:
                fail(request, -32004)
                continue
            if MODE == "unsupported":
                fail(request, -32022)
                continue
            result(request, {
                "_meta": {"io.modelcontextprotocol/serverInfo": IDENTITY},
                "supportedVersions": [MODERN],
                "capabilities": CAPABILITIES,
                "instructions": "Untrusted sample instructions, excluded from client output."})
            READY = True
        elif key == "initialize" and (LEGACY or MODE == "demo"):
            assert params["protocolVersion"] == "2025-11-25"
            result(request, {"serverInfo": IDENTITY, "capabilities": CAPABILITIES,
                             "protocolVersion": "2019-01-01" if MODE == "unsupported-old" else "2025-06-18"})
        elif key == "notifications/initialized":
            READY = True
        elif key == "tools/list":
            assert READY
            if MODE == "old":
                emit({"method": "ping", "id": "ping-id"})
                assert receive() == {"jsonrpc": "2.0", "id": "ping-id", "result": {}}
                emit({"method": "sampling/createMessage", "id": 77, "params": {}})
                assert receive()["error"]["code"] == -32601
            if MODE == "loop":
                result(request, {"tools": [], "nextCursor": "again"})
            elif MODE == "bad-tools":
                result(request, {"tools": [entry("echo"), entry("echo")]})
            elif "cursor" not in params:
                result(request, {"tools": [entry("echo")], "nextCursor": "page:two"})
            else:
                assert params["cursor"] == "page:two"
                result(request, {"tools": [entry("word_count")]})
        elif key == "tools/call":
            assert READY
            name = params["name"]
            if name not in ["echo", "word_count"]:
                fail(request, -32602)
                continue
            data = params.get("arguments", {}).get("text")
            if not isinstance(data, str):
                result(request, {"isError": True, "content": [{"type": "text", "text": "Supply a text string."}]})
                continue
            value = str(len(data.split())) if name == "word_count" else data
            content = [{"type": "text", "text": value}]
            output = {"content": content, "isError": False}
            if MODE != "demo":
                if data == "wait":
                    cancel = receive()
                    assert cancel["method"] == "notifications/cancelled"
                    assert cancel["params"]["requestId"] == request["id"]
                    continue
                if data == "late":
                    time.sleep(30)
                    continue
                if data == "rpc-error":
                    fail(request, -32602)
                    continue
                if data == "malformed":
                    sys.stdout.buffer.write(b"not json\n")
                    sys.stdout.buffer.flush()
                    continue
                if data == "oversize":
                    sys.stdout.buffer.write(b"x" * 1050000)
                    sys.stdout.buffer.flush()
                    continue
                if data == "bad-id":
                    emit({"id": "unexpected", "result": {}})
                    continue
                if data == "reask":
                    emit({"id": request["id"], "result": {"resultType": "input_required", "inputRequests": {}}})
                    continue
                if data == "changed-after":
                    wire = [{"id": request["id"], "result": {"resultType": "complete", **output}},
                            {"method": "notifications/tools/list_changed"}]
                    sys.stdout.buffer.write(b"".join(json.dumps({"jsonrpc":"2.0", **item}).encode() + b"\n" for item in wire))
                    sys.stdout.buffer.flush()
                    continue
                if data == "escaped":
                    content[0]["text"] = "\x01" * 50000
                if data == "large":
                    content[0]["text"] = "a" * 60000
                    content.append({"type": "image", "data": "never-forward"})
                if data == "argv":
                    content[0]["text"] = LITERAL
                if data == "sensitive":
                    output["structuredContent"] = {"nested": [{"apiKey": "sample-never-forward"}], "answer": 42}
                    content[0]["text"] = "Authorization: Bearer sample-never-forward and key\ntoken=sample-never-forward"
                if data == "changed":
                    emit({"method": "notifications/tools/list_changed"})
            result(request, output)
        else:
            fail(request, -32601)


if __name__ == "__main__":
    main()
