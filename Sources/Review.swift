import AppKit
import WebKit
import Vision
import ImageIO

/// Reading a user-picked screenshot is independent of Screen Recording
/// and Accessibility permissions. No image is sent to the language model.
enum ScreenshotReview {
    static func text(at file:URL) throws -> String {
        guard let source=CGImageSourceCreateWithURL(file as CFURL,nil),
              let image=CGImageSourceCreateThumbnailAtIndex(source,0,[
                kCGImageSourceCreateThumbnailFromImageAlways:true,
                kCGImageSourceCreateThumbnailWithTransform:true,
                kCGImageSourceThumbnailMaxPixelSize:4096] as CFDictionary)
        else {throw Problem("Choose a readable screenshot image.")}
        return try text(image)
    }
    static func text(_ image:CGImage) throws -> String {
        let request=VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage:image,options:[:]).perform([request])
        let lines=(request.results ?? []).compactMap{$0.topCandidates(1).first?.string}
        guard !lines.isEmpty else {throw Problem("No text detected. Try a higher-resolution screenshot.")}
        return String(lines.joined(separator:"\n").prefix(10000))
    }
    struct Problem: LocalizedError {
        let errorDescription:String?
        init(_ s:String){errorDescription=s}
    }
}

/// A second WKWebView in a distinct native view, outside the trusted app page.
@MainActor
final class DesktopSurface:NSView {
    let editor:WKWebView
    var browser:ReflectBrowser?
    init(editor:WKWebView){
        self.editor=editor
        super.init(frame:NSRect(x:0,y:0,width:1240,height:816))
        addSubview(editor)
    }
    required init?(coder:NSCoder){fatalError()}
    override func layout(){
        super.layout()
        let width:CGFloat = browser==nil ? 0 : min(660,max(385,(bounds.width*0.43).rounded()))
        editor.frame=NSRect(x:0,y:0,width:bounds.width-width,height:bounds.height)
        browser?.frame=NSRect(x:bounds.width-width,y:0,width:width,height:bounds.height)
    }
    func showBrowser(onShare:@escaping(String)->Void,onClose:@escaping()->Void){
        guard browser==nil else {browser?.focusAddress();return}
        let view=ReflectBrowser(frame:NSRect(x:0,y:0,width:460,height:bounds.height))
        browser=view
        view.onShare=onShare
        view.onClose=onClose
        addSubview(view)
        needsLayout=true;layoutSubtreeIfNeeded()
        view.focusAddress()
    }
    func closeBrowser(){
        browser?.shutdown();browser?.removeFromSuperview();browser=nil
        needsLayout=true;layoutSubtreeIfNeeded()
        window?.makeFirstResponder(editor)
    }
}
