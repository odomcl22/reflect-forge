import Foundation

/// No arguments runs validation only. Pass absolute paths to a trusted
/// llama-server and a small GGUF file to test a real local generation.
@main
struct GGUFTests {
    struct Failed: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    static func main() async {
        do { try await run() }
        catch {
            FileHandle.standardError.write(Data("GGUF test failed: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    private static func run() async throws {
        let server = GGUF()
        defer { server.stop() }
        let args = Array(CommandLine.arguments.dropFirst())
        for path in ["llama-server", "/bin/sh", "/usr/bin/../bin/false", "/bin/false\0llama-server"] {
            do {
                _ = try await server.start(server: path, file: "/dev/null")
                throw Failed("Accepted invalid runner path")
            } catch let error as Failed { throw error }
            catch {
                guard error.localizedDescription.contains("llama-server") else { throw error }
            }
        }
        guard !server.isRunning else { throw Failed("Invalid input started a process") }
        if args.isEmpty {
            print("Passed GGUF path checks. Live model test skipped, no paths supplied.")
            return
        }
        guard args.count == 2 else { throw Failed("Expected absolute paths to llama-server and a GGUF file.") }
        do {
            _ = try await server.start(server: args[0], file: args[0])
            throw Failed("Accepted a non-model file")
        } catch let error as Failed { throw error }
        catch {
            guard error.localizedDescription.contains(".gguf") else { throw error }
        }

        let config = try await server.start(server: args[0], file: args[1])
        guard server.isRunning, let key = config["key"] as? String, key.count >= 32,
              let endpoint = config["endpoint"] as? String, endpoint.hasPrefix("http://127.0.0.1:"),
              let model = config["model"] as? String else { throw Failed("Invalid local server configuration") }
        let client = Models()
        guard try await client.list(config).contains(model) else { throw Failed("Missing model") }
        print("Local model ready: \(model)")
        let prompt = [["role": "user", "content": "Reply with the single word Hello."]]
        var unauthorized = config
        unauthorized["key"] = "invalid"
        do {
            _ = try await client.chat(unauthorized, messages: prompt) { _ in }
            throw Failed("Unauthenticated inference was allowed")
        } catch let error as Failed { throw error }
        catch {
            guard error.localizedDescription.contains("401") else { throw error }
        }
        let watchdog = Task {
            try await Task.sleep(for: .seconds(45))
            client.cancel()
        }
        defer { watchdog.cancel() }
        var stream = ""
        let reply = try await client.chat(config, messages: prompt) { stream += $0 }
        guard !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, stream == reply else {
            throw Failed("Empty response or stream mismatch")
        }
        print("Authenticated streamed response: \(String(reply.prefix(100)))")
        server.stop()
        server.stop()
        guard !server.isRunning else { throw Failed("Server still running") }
        do {
            _ = try await client.list(config)
            throw Failed("Server still reachable after stopping")
        } catch let error as Failed { throw error }
        catch { /* Expected a closed listener. */ }
        print("Passed GGUF validation, model discovery, authentication, generation, and shutdown.")
    }
}
