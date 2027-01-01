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
    private(set) var corner=false
    private var left=false
    private let cover=NSButton()
    private let bar=NSVisualEffectView()
    private let expand=NSButton()
    private let move=NSButton()
    var showingBrowser:Bool {browser?.superview === self}
    init(editor:WKWebView){
        self.editor=editor
        super.init(frame:NSRect(x:0,y:0,width:1240,height:816))
        addSubview(editor)
        bar.material = .popover
        bar.state = .active
        bar.wantsLayer=true
        bar.layer?.cornerRadius=12
        bar.layer?.masksToBounds=true
        bar.shadow=NSShadow()
        for (button,system,title,action) in [(expand,"rectangle.expand.vertical","Expand browser",#selector(restore)),(move,"arrow.left.arrow.right","Move to other corner",#selector(swap))] {
            button.image=NSImage(systemSymbolName:system,accessibilityDescription:nil)
            button.setAccessibilityLabel(title);button.toolTip=title
            button.isBordered=false;button.target=self;button.action=action
            bar.addSubview(button)
        }
        expand.title="Browser";expand.imagePosition = .imageLeading
        expand.font = .systemFont(ofSize:13,weight:.semibold)
        move.title=""
        cover.isTransparent=true
        cover.target=self;cover.action=#selector(restore)
        cover.setAccessibilityLabel("Expand live browser preview")
        cover.toolTip="Click to expand the browser"
    }
    @objc private func restore(){setCorner(false)}
    @objc private func swap(){
        left.toggle();needsLayout=true
        editor.callAsyncJavaScript("window.setBrowserCorner?.(true,isLeft)",arguments:["isLeft":left],in:nil,in:.page,completionHandler:nil)
    }
    // Keep the original page and viewport. The native browser remains a sibling
    // of chat. Its content never becomes HTML or an image in the transcript.
    func setCorner(_ enabled:Bool) {
        guard showingBrowser,let browser,corner != enabled else{return}
        corner=enabled
        if enabled {
            window?.makeFirstResponder(editor)
            addSubview(bar,positioned:.below,relativeTo:browser)
            addSubview(cover,positioned:.above,relativeTo:browser)
        } else {
            cover.removeFromSuperview();bar.removeFromSuperview()
        }
        needsLayout=true;layoutSubtreeIfNeeded()
        editor.callAsyncJavaScript("window.setBrowserCorner?.(on,isLeft)",arguments:["on":enabled,"isLeft":left],in:nil,in:.page,completionHandler:nil)
    }
    required init?(coder:NSCoder){fatalError()}
    override func layout(){
        super.layout()
        let width:CGFloat = showingBrowser ? min(660,max(385,(bounds.width*0.43).rounded())) : 0
        editor.frame=NSRect(x:0,y:0,width:bounds.width-(corner ? 0:width),height:bounds.height)
        guard showingBrowser,let browser else {return}
        let size=NSSize(width:width,height:bounds.height)
        let full=NSRect(origin:.zero,size:size)
        var frame=NSRect(x:bounds.width-width,y:0,width:width,height:bounds.height)
        if corner {
            let scale=min(300/width,0.43)
            let w=floor(width*scale),h=floor(bounds.height*scale)
            let x=left ? 20:bounds.width-w-20
            frame=NSRect(x:x,y:bounds.height-h-104,width:w,height:h)
            bar.frame=frame.insetBy(dx:-4,dy:-4)
            bar.frame.size.height+=36
            expand.frame=NSRect(x:4,y:h+5,width:w-40,height:34)
            move.frame=NSRect(x:w-36,y:h+5,width:36,height:34)
            cover.frame=frame
        }
        if browser.frame != frame {browser.frame=frame}
        if browser.bounds != full {browser.bounds=full}
    }
    func showBrowser(onShare:@escaping(String)->Void,onClose:@escaping()->Void){
        guard !showingBrowser else {browser?.focusAddress();return}
        let view=browser ?? ReflectBrowser(frame:NSRect(x:0,y:0,width:460,height:bounds.height))
        browser=view
        view.onShare=onShare
        view.onClose=onClose
        addSubview(view)
        needsLayout=true;layoutSubtreeIfNeeded()
        view.focusAddress()
    }
    func hideBrowser(){
        guard showingBrowser,let browser else {return}
        setCorner(false)
        browser.pauseForDesktop()
        browser.removeFromSuperview()
        needsLayout=true;layoutSubtreeIfNeeded()
        window?.makeFirstResponder(editor)
    }
    func closeBrowser(){
        setCorner(false)
        browser?.shutdown();browser?.removeFromSuperview();browser=nil
        needsLayout=true;layoutSubtreeIfNeeded()
        window?.makeFirstResponder(editor)
    }
}
