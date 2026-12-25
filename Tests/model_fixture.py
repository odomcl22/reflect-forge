#!/usr/bin/python3
"""Local fake model service for ModelTests. No external requests or packages."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
import signal
import sys
import time


class ModelHandler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def respond(self, body, status=200, mime="application/json"):
        if not isinstance(body, str):
            body = json.dumps(body, indent=2)
        self.send_response(status)
        self.send_header("Content-Type", mime)
        self.end_headers()
        self.wfile.write(body.encode())

    def do_GET(self):
        if self.path == "/v1/models":
            self.respond({"data": [{"id": "alpha"}, {"id": "beta"}, {"id": "alpha"}]})
        elif self.path == "/api/tags":
            self.respond({"models": [{"name": "gamma"}, {"model": "omega"}]})
        elif self.path == "/redirect/models":
            self.send_response(302)
            self.send_header("Location", "/v1/models")
            self.end_headers()
        else:
            self.respond({"error": {"message": "Bad fixture route"}}, 404)

    def do_POST(self):
        data = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        mode = data["model"]
        if self.headers.get("Authorization") != "Bearer local-secret":
            return self.respond({"error": {"message": "Key not set"}}, 401)
        if data.get("messages") != [{"role": "user", "content": "hello"}]:
            return self.respond({"error": "Malformed messages"}, 400)
        if mode == "slow":
            self.send_response(200)
            self.end_headers()
            self.wfile.write(b": starting\n")
            self.wfile.flush()
            return time.sleep(12)
        if mode == "broken":
            return self.respond({"error": "No model loaded"})
        if mode == "code":
            return self.respond({"choices": [{"message": {"content": '<think>hidden</think>{"content":"<analysis>keep</analysis>"}'}}]})
        if mode == "truncate":
            return self.respond({"choices": [{"message": {"content": "partial"}, "finish_reason": "length"}]})
        # Deliberately valid tool JSON. Without a successful end marker it must
        # never be returned to the agent, even if the stream ended cleanly.
        tool = '{"tool":"propose","args":{"path":"index.html","content":"partial"}}'
        if mode == "stream-eof":
            delta = {"choices": [{"delta": {"content": tool}}]}
            return self.respond("data: " + json.dumps(delta) + "\n\n", mime="text/event-stream")
        if mode == "stream-incomplete":
            return self.respond('data: {"choices":[{"delta":{"content":"Partial"}}]}\n\ndata: {"cho',
                                mime="text/event-stream")
        if mode == "bare-delta":
            return self.respond({"choices": [{"delta": {"content": tool}}]})
        if mode == "stream-stop":
            return self.respond('data: {"choices":[{"delta":{"content":"done"},"finish_reason":"stop"}]}',
                                mime="text/event-stream")
        if mode == "thinking-only":
            return self.respond('data: {"choices":[{"delta":{"reasoning_content":"hidden"}}]}\n\ndata: [DONE]\n\n',
                                mime="text/event-stream")
        if mode == "stream-filtered":
            return self.respond({"choices": [{"message": {"content": tool}, "finish_reason": "content_filter"}]})
        if mode == "bad":
            return self.respond("Malformed response")
        if mode == "retry" and data.get("stream"):
            return self.respond({"error": "stream not supported"}, 400)
        if self.path == "/api/chat":
            if mode == "one":
                return self.respond({"message": {"content": "one!"}, "done": True})
            if mode == "ndjson-eof":
                return self.respond(json.dumps({"message": {"content": tool}}) + "\n", mime="application/x-ndjson")
            if mode == "done-false":
                return self.respond({"message": {"content": tool}, "done": False})
            if mode == "ollama-length":
                return self.respond({"message": {"content": tool}, "done": True, "done_reason": "length"})
            return self.respond('{"message":{"thinking":"hidden","content":"he"}}\n'
                                '{"message":{"content":"llo"},"done":true}\n', mime="application/x-ndjson")
        if self.path != "/v1/chat/completions":
            return self.respond({"error": "Bad chat route"}, 404)
        if mode in ("one", "retry"):
            return self.respond({"choices": [{"message": {"content": "one!"}}]})
        chunks = [{"role": "assistant", "reasoning_content": "hidden"},
                  {"content": "<thi"}, {"content": "nk>hidden</th"}, {"content": "ink>he"},
                  {"content": "llo"}, {"content": " ☀ < 4"}]
        stream = ": keepalive\n\n" + "".join("data: " + json.dumps({"choices": [{"delta": c}]}) + "\r\n\r\n" for c in chunks)
        return self.respond(stream + "data:[DONE]\n\n", mime="text/event-stream")


if __name__ == "__main__":
    if "--server" in sys.argv:
        server = ThreadingHTTPServer(("127.0.0.1", 0), ModelHandler)
        print(server.server_port, flush=True)
        server.serve_forever()
    else:
        payload = json.load(sys.stdin)
        if payload["model"] == "slow":
            signal.signal(signal.SIGTERM, signal.SIG_IGN)
            time.sleep(12)
        elif payload["model"] == "broken":
            sys.stderr.write("fixture error")
            sys.exit(3)
        elif payload["model"] == "bad-utf8":
            os.write(1, b"invalid\xff")
        else:
            assert "key" not in payload
            sys.stderr.write("x" * 131072)
            answer = payload["messages"][0]["content"].encode() + " ☀".encode()
            os.write(1, answer[:-1])
            time.sleep(0.06)
            os.write(1, answer[-1:])
