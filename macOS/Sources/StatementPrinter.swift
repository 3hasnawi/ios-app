import WebKit
import PDFKit

@MainActor final class StatementPrinter:NSObject,WKNavigationDelegate {
    private var completion:CheckedContinuation<Data,Error>?
    private let web:WKWebView
    private let window=NSWindow(contentRect:NSRect(x:0,y:0,width:720,height:900),styleMask:.borderless,backing:.buffered,defer:false)
    private let landscape:Bool
    private static var idle:WKWebView?
    private static func makeWeb()->WKWebView {
        let config=WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript=false
        return WKWebView(frame:CGRect(x:0,y:0,width:720,height:900),configuration:config)
    }
    private static var expiry:Task<Void,Never>?
    static func clearIdle(){
        expiry?.cancel()
        expiry=nil
        idle?.stopLoading()
        idle=nil
    }
    private static func recycle(_ view:WKWebView){
        clearIdle()
        guard !ProcessInfo.processInfo.isLowPowerModeEnabled else{return}
        idle=view
        expiry=Task { @MainActor in
            do{try await Task.sleep(for:.seconds(30),tolerance:.seconds(3))}catch{return}
            clearIdle()
        }
    }
    static func warm(){
        guard idle==nil else{return}
        let view=makeWeb()
        view.loadHTMLString("<html></html>",baseURL:nil)
        recycle(view)
    }
    private var navigation:WKNavigation?
    init(landscape:Bool) {
        self.landscape=landscape
        web=Self.idle ?? Self.makeWeb()
        Self.expiry?.cancel()
        Self.expiry=nil
        Self.idle=nil
        web.frame=CGRect(x:0,y:0,width:landscape ? 1050:720,height:900)
        super.init()
        window.contentView=web
        web.navigationDelegate=self
    }
    func pdf(_ html:String) async throws -> Data {
        try Task.checkCancellation()
        // WebKit clips collapsed borders painted outside its printable rectangle.
        // Inset before pagination so the PDF, preview and print share the same edges.
        let margin="@media print{section{box-sizing:border-box;padding:4pt 4pt 2pt!important}}"
        let safe=html.replacingOccurrences(of:"<meta charset='utf-8'>",with:"<meta charset='utf-8'><meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; style-src 'unsafe-inline'; img-src data:\"><style>*{-webkit-print-color-adjust:exact}\(margin)</style>")
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                completion=continuation
                navigation=web.loadHTMLString(safe,baseURL:nil)
                if navigation==nil {finish(.failure(CocoaError(.fileReadUnknown)))}
            }
        } onCancel: { Task { @MainActor in if self.target==nil {self.finish(.failure(CancellationError()))} } }
    }
    private func finish(_ result:Result<Data,Error>){
        guard let callback=completion else{return}
        completion=nil
        web.navigationDelegate=nil
        web.stopLoading()
        window.contentView=nil
        if case .success=result {Self.recycle(web)}
        callback.resume(with:result)
    }
    func webView(_ webView:WKWebView,didFail navigation:WKNavigation!,withError error:Error){if navigation === self.navigation {finish(.failure(error))}}
    func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error){if navigation === self.navigation {finish(.failure(error))}}
    func webViewWebContentProcessDidTerminate(_ webView:WKWebView){finish(.failure(CocoaError(.fileReadUnknown)))}
    func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!){
        guard navigation === self.navigation else{return}
        DispatchQueue.main.async { self.render() }
    }
    private func render(){
        guard completion != nil else{return}
        let info=NSPrintInfo(dictionary:[:])
        info.paperSize=NSSize(width:595.28,height:841.89)
        info.orientation=landscape ? .landscape:.portrait
        info.leftMargin=landscape ? 22:28
        info.rightMargin=info.leftMargin
        info.topMargin=landscape ? 18:28
        info.bottomMargin=32
        let work: ScratchSpace
        do { work = try ScratchSpace(.printPDF) }
        catch { finish(.failure(error)); return }
        target = work
        let url = work.root.appendingPathComponent("statement.pdf")
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL]=url
        let operation=web.printOperation(with:info)
        operation.canSpawnSeparateThread=true
        operation.showsPrintPanel=false
        operation.showsProgressPanel=false
        operation.runModal(for:window,delegate:self,didRun:#selector(done(_:success:context:)),contextInfo:nil)
    }
    private var target:ScratchSpace?
    // NSPrintOperation may deliver its delegate callback on the print thread.
    @objc nonisolated private func done(_ op:NSPrintOperation,success:Bool,context:UnsafeMutableRawPointer?){
        DispatchQueue.main.async { self.completePrint(success) }
    }
    private func completePrint(_ success:Bool){
        defer { target = nil }
        guard success,let work=target,let data=try? Data(contentsOf:work.root.appendingPathComponent("statement.pdf")),let doc=PDFDocument(data:data),doc.pageCount>0 else{
            finish(.failure(CocoaError(.fileWriteUnknown)));return
        }
        finish(.success(data))
    }
}
