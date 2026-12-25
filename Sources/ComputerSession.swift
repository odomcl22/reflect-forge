import Foundation

// The bounded command history and two-Escape switch below adapt SeenCommands.swift
// and Safety.swift from Freefall v0.3.0, copyright (c) 2026 Freefall contributors.
// MIT. See ThirdParty/Freefall-LICENSE.txt, also installed in Resources/Notices.
struct ComputerSession {
    private var seen = Set<UUID>()
    private var order: [UUID] = []
    private var lastEscape: TimeInterval?
    private(set) var epoch = UUID()
    private(set) var active = false

    mutating func start() {
        self = ComputerSession()
        active = true
    }
    mutating func end() { self = ComputerSession() }
    mutating func accept(_ request: [String:Any]) throws {
        guard active, request["session"] as? String == epoch.uuidString,
              let input=request["id"] as? String,let id=UUID(uuidString:input),
              seen.insert(id).inserted else { throw SessionFailure() }
        order.append(id)
        if order.count>512 { seen.remove(order.removeFirst()) }
    }
    mutating func escape(at t: TimeInterval) -> Bool {
        guard active else { return false }
        if let last=lastEscape, t>=last && t-last<=1 {
            end()
            return true
        }
        lastEscape=t
        return false
    }
    struct SessionFailure: LocalizedError {
        var errorDescription:String? { "This desktop request expired or was already reviewed. Inspect the app again." }
    }
}
