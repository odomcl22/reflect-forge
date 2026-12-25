import Foundation
@main struct ComputerSessionTests {
    static func main() throws {
        var session=ComputerSession()
        func envelope()->[String:Any] { ["id":UUID().uuidString,"session":session.epoch.uuidString] }
        let expired=envelope()
        precondition((try? session.accept(expired)) == nil)
        session.start()
        let first=envelope()
        try session.accept(first)
        precondition((try? session.accept(first)) == nil)
        precondition((try? session.accept(expired)) == nil)
        precondition(!session.escape(at:3))
        precondition(!session.escape(at:4.1))
        let pending=envelope()
        precondition(session.escape(at:4.4))
        precondition(!session.active)
        session.start()
        precondition((try? session.accept(pending)) == nil)
        precondition(!session.escape(at:4.5))
        session.end()
        precondition(!session.escape(at:4.6))
        print("PASS  Desktop session invalidation, duplicate commands and double Escape")
    }
}
