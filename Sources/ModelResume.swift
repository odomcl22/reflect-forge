import Foundation
import Darwin

/// Approval is separate from restorable chat state. Only the built-in worker can
/// be reopened and only with the local file approved in the native load dialog.
struct ModelResume {
    let directory: URL
    private var receipt: URL {directory.appendingPathComponent("approved-gguf.json")}
    struct Identity: Codable, Equatable {
        let path: String
        let device: Int32, inode: UInt64, size: Int64, modified: Int, nanos: Int
        let cache: Bool
        init(_ file:String,cache:Bool) throws {
            var st=stat()
            guard file.hasPrefix("/"), !file.utf8.contains(0),file.lowercased().hasSuffix(".gguf"),
                  lstat(file,&st)==0, st.st_mode & S_IFMT == S_IFREG,
                  try URL(fileURLWithPath:file).resourceValues(forKeys:[.volumeIsLocalKey]).volumeIsLocal==true
            else {throw MLX.Failure("Choose a regular GGUF on this Mac or turn off reopening at launch.")}
            path=file
            device=st.st_dev
            inode=st.st_ino
            size=st.st_size
            modified=st.st_mtimespec.tv_sec
            nanos=st.st_mtimespec.tv_nsec
            self.cache=cache
        }
    }
    func clear() throws {
        do {try FileManager.default.removeItem(at:receipt)}
        catch let error as CocoaError where error.code == .fileNoSuchFile {return}
    }
    func remember(_ identity:Identity) throws {
        guard try Identity(identity.path,cache:identity.cache)==identity else {throw MLX.Failure("The model changed during loading. Choose the file again.")}
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        try JSONEncoder().encode(identity).write(to:receipt,options:.atomic)
    }
    /// Consume before loading so an interrupted or failed launch cannot loop.
    func consume(_ config:[String:Any]) throws -> Identity {
        let data=try? Data(contentsOf:receipt)
        try clear()
        guard let data,let identity=try? JSONDecoder().decode(Identity.self,from:data),
              config["kind"] as? String=="gguf",config["endpoint"] as? String=="",
              config["file"] as? String==identity.path,
              config["model"] as? String==URL(fileURLWithPath:identity.path).deletingPathExtension().lastPathComponent,
              config["reopen"] as? Bool==true,(config["cache"] as? Bool != false)==identity.cache,
              let current=try? Identity(identity.path,cache:identity.cache),current==identity else {
            throw MLX.Failure("The saved model is unavailable or changed. Choose it again in Models.")
        }
        return identity
    }
}
