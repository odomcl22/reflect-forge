import Foundation

/// The controller operates on reviewed indices only. Screen text and model
/// replies can never supply a new selector, destination or typed payload.
@MainActor protocol WorkspaceSurface:LiveSurface {
    func fingerprint() throws -> String
    func offered(_ actions:[LiveStep]) async throws -> [Bool]
    func corroborates(_ expected:String) async throws -> Bool
}
extension LiveMacSurface:WorkspaceSurface {
    func fingerprint() throws -> String {try driver.workspaceIdentity()}
    func offered(_ actions:[LiveStep]) async throws -> [Bool] {
        try await driver.workspaceControls(actions.map{($0.op,$0.label)})
    }
    func corroborates(_ expected:String) async throws -> Bool {true}
}
extension LiveWebSurface:WorkspaceSurface {
    func fingerprint() throws -> String {try driver.validate();return driver.workspaceIdentity}
    func offered(_ actions:[LiveStep]) async throws -> [Bool] {
        if !driver.reviewedFrames.isEmpty {
            let live=try await driver.discoveryButtons()
            return actions.map { step in
                step.op=="press" && live.contains{$0.0==step.label && $0.1==driver.reviewedFrames[step.label]}
            }
        }
        let labels=try await buttonsNow()
        return actions.map{$0.op=="press" && labels.contains($0.label)}
    }
    func corroborates(_ expected:String) async throws -> Bool {try await driver.contains(expected,exact:true)}
}

struct WorkspaceReading:Equatable {
    let lines:[String]
    let available:[Int]
    let verified:Bool
    let fingerprint:String
}

@MainActor final class LiveWorkspaceRun {
    let plan:WorkspacePlan
    let modelName:String
    let resumeID:String
    let journal:WorkspaceJournal
    private let ask:LiveAdaptive.Ask
    private var positions=[Int:String]()
    func bindPositions(_ positions:[Int:String]) {self.positions=positions}
    private let validateProject:()throws->Void
    private var request:Task<String,Error>?
    private(set) var used=[Int]()
    private(set) var decisions=0
    private(set) var replans=0
    private(set) var finished=false
    private(set) var feedback:String?
    var deciding:Bool {request != nil}
    var review:String {
        let prior=resumeID.isEmpty ? "New objective" : "Resume · Recheck all windows and skip previous inputs"
        return "\(prior) · \(modelName)\n"+plan.review +
            "\n\nLocal checkpoint until completion or removal. Each listed input is allowed once, in any order. Typing requires an empty field. Only the exact result lines count as success."
    }

    init(_ plan:WorkspacePlan,modelName:String,journal:WorkspaceJournal,resume:String,
         validateProject:@escaping()throws->Void={},ask:@escaping LiveAdaptive.Ask) throws {
        self.plan=plan; self.modelName=modelName; self.journal=journal
        resumeID=resume; self.ask=ask; self.validateProject=validateProject
        try validateProject()
        if let saved=try journal.current() {
            guard !saved.uncertain,saved.id==resume,saved.scope==plan.scope,saved.goal==plan.goal,
                  saved.used.allSatisfy(plan.actions.indices.contains) else {
                throw LiveFailure("Inspect the existing checkpoint. Restore or forget it before starting another objective.")
            }
        } else if !resume.isEmpty {throw LiveFailure("This checkpoint is no longer current.")}
    }

    func begin(_ readings:[String:WorkspaceReading])throws {
        try validateProject()
        let targets=readings.mapValues(\.fingerprint)
        let snapshot = try resumeID.isEmpty
            ? journal.start(goal:plan.goal,scope:plan.scope,targets:targets)
            : journal.resume(id:resumeID,goal:plan.goal,scope:plan.scope,targets:targets)
        used=snapshot.used
        decisions=snapshot.decisions
    }
    func available(_ readings:[String:WorkspaceReading])->[Int] {
        let eligible=Set(readings.values.filter{!$0.verified}.flatMap(\.available))
        return plan.actions.indices.filter{eligible.contains($0) && !used.contains($0)}
    }
    func cancel(){request?.cancel()}
    func choose(_ readings:[String:WorkspaceReading],remaining:Double)async throws -> Int? {
        try validateProject()
        let choices=available(readings)
        guard !choices.isEmpty else {throw LiveFailure("No unused approved control is available for the unfinished results.")}
        guard decisions<12,remaining>0 else {throw LiveFailure("Decision or time limit reached.")}
        let messages=plan.messages(lines:readings.mapValues(\.lines),available:choices,used:used,feedback:feedback,positions:positions)
        #if LIVE_QA
        print("WORKSPACE OBSERVATION",messages.last?["content"] ?? "")
        fflush(stdout)
        #endif
        try journal.decision()
        decisions+=1
        let inference=Task{[ask] in try await ask(messages)}
        let timeout=Task {
            try await Task.sleep(for:.seconds(remaining))
            inference.cancel()
        }
        request=inference
        defer {timeout.cancel(); request=nil}
        let reply=try await withTaskCancellationHandler(operation:{try await inference.value},
                                                      onCancel:{inference.cancel()})
        try Task.checkCancellation()
        guard !inference.isCancelled else {throw CancellationError()}
        #if LIVE_QA
        print("WORKSPACE CHOICE",reply)
        fflush(stdout)
        #endif
        let chosen:Int?
        do {chosen=try plan.resolve(reply,available:choices)}
        catch {
            if feedback=="Choose one listed control exactly." {throw LiveFailure("Two unrecognized choices. No further input was sent.")}
            reconsider("Choose one listed control exactly.")
            return nil
        }
        guard let chosen,choices.contains(chosen) else {throw LiveFailure("The model stopped before all results were verified.")}
        return chosen
    }
    func reconsider(_ reason:String) {replans+=1;feedback=reason}
    func dispatch(_ index:Int,to target:any WorkspaceSurface)async throws {
        try validateProject()
        let command=try plan.actions[index].command(nil)
        // A crash or an uncertain AX/browser response between these two
        // durable writes is deliberately non-resumable. Never replay it.
        try journal.willSend(index)
        try await target.perform(command)
        try journal.didSend(index)
        feedback=nil
        used.append(index)
    }
    func finish()throws {
        try validateProject()
        try journal.finish()
        finished=true
    }
}
