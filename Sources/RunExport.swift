import AppKit
import UniformTypeIdentifiers
import Darwin

/// The page can supply preview text, never a destination. Keep exports out of
/// the chat profile and don't give the model a tool to save them.
enum RunExport {
    static let maxBytes=1024*1024
    static let header="Reflect Forge · Selected evidence\n\n"
    struct Issue:LocalizedError {
        let errorDescription:String?
        init(_ text:String){errorDescription=text}
    }
    private static func bytes(_ text:String)throws->Data {
        guard text.hasPrefix(header),text.utf8.count<=maxBytes,
              !text.dropFirst(header.count).trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              !text.unicodeScalars.contains(where:{$0.properties.generalCategory == .control && $0.value != 9 && $0.value != 10}) else {
            throw Issue("Select evidence and keep the text under 1 MiB.")
        }
        return Data(text.utf8)
    }
    @MainActor static func save(_ text:String,in window:NSWindow) async throws -> Bool {
        _=try bytes(text)
        let panel=NSSavePanel()
        panel.title="Save selected evidence"
        panel.message="Choose a new text file. This export is unencrypted."
        panel.nameFieldStringValue="Forge evidence.txt"
        panel.allowedContentTypes=[.plainText]
        panel.allowsOtherFileTypes=false
        panel.isExtensionHidden=false
        guard await panel.beginSheetModal(for:window) == .OK,let url=panel.url else {return false}
        try write(text,to:url)
        return true
    }
    static func write(_ text:String,to url:URL)throws {
        let data=try bytes(text)
        guard url.isFileURL,url.pathExtension.lowercased()=="txt" else {throw Issue("Choose a .txt filename.")}
        // Create a private file, never replace an existing file or follow a
        // last-component link. Closing or cancelling the picker creates none.
        let fd=open(url.path,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW|O_CLOEXEC,0o600)
        guard fd>=0 else {
            if errno==EEXIST {throw Issue("A file already exists there. Choose a different name.")}
            throw Issue("Could not create the export. Choose a writable folder.")
        }
        let handle=FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        do {
            try handle.write(contentsOf:data)
            try handle.close()
        } catch {
            try? handle.close()
            throw Issue("Could not finish writing the export. Check the destination for a partial file.")
        }
    }
}
