# Connect a local MCP server

Forge can launch a trusted program and discover its tools over standard input and output. The program runs with your Mac account’s permissions. It may be able to access files or network services beyond the project. Read the program’s documentation and review its executable and arguments before connecting.

## Try a private example

The included [offline sample](Tests/mcp_fixture.py) offers two tools without a network connection or API key. It echoes text and counts whitespace-separated words.

1. In **Abilities**, add a local MCP connection. Use a short identifier such as `demo` if the form asks for one.
2. Choose the executable `Tests/mcp_fixture.py` in this source folder and leave the arguments empty. The sample uses the Mac’s `/usr/bin/python3`. You can also choose that interpreter directly and supply the arguments `-I`, `-B` and the full path to the script as three separate entries. Keep spaces inside the path.
3. Connect and confirm that `echo` and `word_count` appear. Check that the tool’s input schema requires a text string.
4. Ask the agent to use `word_count` on “Local tools stay useful offline” and report the result. Before approval, check that the server, tool name and text match your request. The expected result is **5**.
5. Disconnect when finished. A disconnected server cannot receive a new tool request until you connect again.

The user-facing tool name is scoped to its connection. Two servers can both advertise `echo`. The name in the server’s own metadata is self-reported. Use the connection identifier and the executable path to tell them apart.

## Add another server

Choose a local executable that supports the MCP stdio transport. Specify only arguments the publisher documents. For example, use the absolute path of your Python environment’s interpreter as the executable and an absolute script path as a single argument. The working directory is the system temporary location. Forge passes the argument vector directly and does not expand shell variables or command substitutions.

Keep passwords, private keys and tokens out of saved arguments. The child receives a limited environment containing PATH, HOME, TMPDIR and LANG. Supply authentication through the server’s own supported setup. A local server can still contact remote systems. Review what data the tool will receive. The client suppresses stderr and raw JSON-RPC error details and performs best-effort masking of common credential patterns in results. Assume arbitrary tool text can still contain sensitive information or misleading instructions.

## What the transport covers

- Forge probes for modern [MCP stdio](https://modelcontextprotocol.io/specification/2026-07-28/basic/transports/stdio), including per-request metadata. An older server can use the [initialization handshake](https://modelcontextprotocol.io/specification/2025-11-25/basic/lifecycle). The client recognizes revisions 2025-11-25, 2025-06-18, 2025-03-26 and 2024-11-05.
- [Tool discovery and invocation](https://modelcontextprotocol.io/specification/2026-07-28/server/tools) cover paginated lists, input schemas, text results and bounded structured data. A changed list requires a refresh. Only an advertised tool on the selected server can be called.
- There is one active request per server and a maximum of 16 connections. A tool call times out after 60 seconds by default. Stop requests cancellation and closes the active connector. Idle connections are unaffected. Stopping a call cannot reverse a change that already happened. Check the target system before retrying.
- The client accepts up to 64 KiB of tool arguments, 1 MiB per incoming frame, 16 discovery pages, 256 tool definitions and 512 KiB of tool metadata per server. Returned content has limits of 48 KiB of text, 16 KiB of structured data and 96 KiB of serialized output. Unsupported media and partial content set the truncation flag.
- This module handles local stdio tools. HTTP endpoints, server-driven model requests, interactive elicitation, automatic credential negotiation, resources, prompts and subscription streams require separate support. The client never automatically retries an interrupted invocation.

## Check the connector

From the Reflect Forge source directory with Apple’s command-line tools installed, run the isolated component test.

```sh
mkdir -p build/tests
swiftc -swift-version 5 -target arm64-apple-macosx14.0 -module-cache-path "$TMPDIR/ReflectModules" -warnings-as-errors Sources/ForgeMCP.swift Tests/MCPTests.swift -o build/tests/MCPTests
build/tests/MCPTests
```

The tests launch local Python fixtures over real pipes. They cover modern discovery, legacy negotiation, two simultaneous servers, a silent probe, split UTF-8 and CRLF frames, pagination, stale catalogs, cancellation, malformed messages and output limits. They need no model or remote service.

The [Freefall preset](Freefall.md) supplies the local executable and a single `mcp` argument. The [Abilities cookbook](Abilities.md) shows how to reference a connection from a skill and link that skill in an agent flow. Review the connection name and tool before approving. Each server runs with your own Mac permissions.
