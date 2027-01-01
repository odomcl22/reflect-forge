import Foundation
import CryptoKit
import Darwin

struct WorkspaceSnapshot: Codable, Equatable {
    // A review references one revision. A successful resume claims a new
    // revision, so a previously running instance cannot send more inputs.
    fileprivate(set) var id = UUID().uuidString
    let goal: String
    let scope: String
    fileprivate let project: String
    fileprivate let targets: [String:String]
    fileprivate(set) var used = [Int]()
    fileprivate(set) var decisions = 0
    fileprivate var pending = -1
    var uncertain: Bool { pending != -1 }
    var summary: [String:Any] {
        ["id":id,"goal":goal,"scope":scope,"inputs":used.count,"decisions":decisions,"uncertain":uncertain]
    }
}

/// One local checkpoint per project. Never persist a grant, screen, model
/// response or raw target identity. Dispatches are bracketed by durable writes.
@MainActor final class WorkspaceJournal {
    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message:String) { errorDescription=message }
    }
    private let stale=Failure("The workspace checkpoint changed. Reopen the review.")
    private let io=Failure("Could not safely access the workspace checkpoint. Check the local profile and disk space.")
    private let unknown=Failure("An input may already have been sent. Inspect the windows before forgetting this checkpoint.")
    private let root:URL
    private let project:String
    private var name:String { project+".json" }
    private var owned:WorkspaceSnapshot?
    private var canSend=false
    private static func digest(_ text:String)->String {
        SHA256.hash(data:Data(text.utf8)).map {String(format:"%02x",$0)}.joined()
    }
    init(root:URL,project:String) {
        self.root=root
        self.project=Self.digest(project)
    }

    func current() throws -> WorkspaceSnapshot? { try locked { _,state in state } }

    func start(goal:String,scope:String,targets:[String:String]) throws -> WorkspaceSnapshot {
        let state=WorkspaceSnapshot(goal:goal,scope:scope,project:project,targets:targets.mapValues(Self.digest))
        try locked { dir,old in
            guard old==nil else {throw Failure("Resume or forget the saved workspace objective first.")}
            try save(state,in:dir)
        }
        owned=state
        canSend=false
        return state
    }

    func resume(id:String,goal:String,scope:String,targets:[String:String]) throws -> WorkspaceSnapshot {
        let state=try locked { dir,current -> WorkspaceSnapshot in
            guard var saved=current,saved.id==id else {throw stale}
            guard !saved.uncertain else {throw unknown}
            guard saved.goal.utf8.elementsEqual(goal.utf8),saved.scope.utf8.elementsEqual(scope.utf8),
                  saved.targets==targets.mapValues(Self.digest) else {
                throw Failure("Select the original workspace targets and unchanged objective before resuming.")
            }
            saved.id=UUID().uuidString
            try save(saved,in:dir)
            return saved
        }
        owned=state
        canSend=false
        return state
    }

    private func update(_ change:(inout WorkspaceSnapshot)throws->Void) throws {
        owned=try locked { dir,current in
            guard var saved=current,saved==owned else {throw stale}
            try change(&saved)
            saved.id=UUID().uuidString
            try save(saved,in:dir)
            return saved
        }
    }

    func decision() throws {
        canSend=false
        try update { saved in
            guard !saved.uncertain else {throw unknown}
            guard saved.decisions<12 else {throw Failure("Workspace decision limit reached.")}
            saved.decisions+=1
        }
        canSend=true
    }

    func willSend(_ action:Int) throws {
        guard canSend else {throw stale}
        canSend=false
        try update { saved in
            guard !saved.uncertain else {throw unknown}
            guard (0..<10).contains(action),saved.used.count<10,!saved.used.contains(action) else {
                throw Failure("Workspace input unavailable or already used.")
            }
            saved.pending=action
        }
    }

    func didSend(_ action:Int) throws {
        try update { saved in
            guard saved.uncertain,saved.pending==action else {throw stale}
            saved.used.append(action)
            saved.pending = -1
        }
    }

    func finish() throws {
        guard let saved=owned else {throw stale}
        guard !saved.uncertain else {throw unknown}
        try forget(saved.id)
    }

    func forget(_ id:String) throws {
        try locked { dir,current in
            guard current?.id==id else {throw stale}
            guard unlinkat(dir,name,0)==0,fsync(dir)==0 else {throw io}
        }
        owned=nil
        canSend=false
    }

    private func validate(_ state:WorkspaceSnapshot) throws {
        let inputs=state.used+(state.uncertain ? [state.pending]:[])
        guard UUID(uuidString:state.id) != nil,state.project==project,
              !state.goal.isEmpty,!state.scope.isEmpty,!state.targets.isEmpty,
              Set(state.targets.keys).isSubset(of:["A","B","W"]),
              state.targets.values.allSatisfy({$0.utf8.count==64}),
              (0...12).contains(state.decisions),inputs.count<=state.decisions,
              inputs.allSatisfy({(0..<10).contains($0)}),Set(inputs).count==inputs.count else {throw io}
    }

    // Pin the directory and operate relative to its descriptor throughout.
    // A busy writer fails closed instead of blocking the main thread.
    private func locked<T>(_ work:(Int32,WorkspaceSnapshot?)throws->T) throws -> T {
        let flags=O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC
        let base=open(root.path,flags)
        guard base>=0 else {throw io}
        defer {close(base)}
        let folder="Workspace Checkpoints"
        if mkdirat(base,folder,0o700)==0 {
            guard fsync(base)==0 else {throw io}
        } else if errno != EEXIST {throw io}
        let dir=openat(base,folder,flags)
        guard dir>=0 else {throw io}
        defer {close(dir)}
        var info=stat()
        guard fstat(dir,&info)==0,info.st_uid==geteuid(),info.st_mode & 0o077 == 0,
              flock(dir,LOCK_EX|LOCK_NB)==0 else {throw io}
        defer {flock(dir,LOCK_UN)}
        let fd=openat(dir,name,O_RDONLY|O_NONBLOCK|O_NOFOLLOW|O_CLOEXEC)
        if fd<0 {
            guard errno==ENOENT else {throw io}
            return try work(dir,nil)
        }
        defer {close(fd)}
        guard fstat(fd,&info)==0,info.st_mode & S_IFMT == S_IFREG,info.st_nlink==1,
              info.st_uid==geteuid(),info.st_mode & 0o077 == 0,(1...65536).contains(info.st_size) else {throw io}
        let data=try FileHandle(fileDescriptor:fd,closeOnDealloc:false).read(upToCount:65536)
        guard let data,data.count==info.st_size,
              let saved=try? JSONDecoder().decode(WorkspaceSnapshot.self,from:data) else {throw io}
        try validate(saved)
        return try work(dir,saved)
    }

    private func save(_ state:WorkspaceSnapshot,in dir:Int32) throws {
        try validate(state)
        let bytes=try JSONEncoder().encode(state)
        guard bytes.count<=65536 else {throw io}
        let temp="."+UUID().uuidString
        let fd=openat(dir,temp,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW|O_CLOEXEC,0o600)
        guard fd>=0 else {throw io}
        defer {close(fd);unlinkat(dir,temp,0)}
        try FileHandle(fileDescriptor:fd,closeOnDealloc:false).write(contentsOf:bytes)
        guard fsync(fd)==0,renameat(dir,temp,dir,name)==0,fsync(dir)==0 else {throw io}
    }
}
