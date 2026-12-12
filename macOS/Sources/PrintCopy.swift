import PDFKit
import AppKit

enum PrintCopy {
    // Keep the original page bounds. Render only one page at a time.
    static func make(_ data:Data,fixed:Bool,footer:String?=nil)throws->Data{
        guard let doc=PDFDocument(data:data),doc.pageCount>0 else {throw CocoaError(.fileReadCorruptFile)}
        let result=NSMutableData()
        guard let consumer=CGDataConsumer(data:result),let pdf=CGContext(consumer:consumer,mediaBox:nil,nil) else {throw CocoaError(.fileWriteUnknown)}
        let date=DateFormatter()
        date.locale=Locale(identifier:"ar_IQ@numbers=arab")
        date.dateFormat="yyyy/MM/dd HH:mm"
        let stamp=date.string(from:Date())
        let formatter=NumberFormatter()
        formatter.locale=date.locale
        for index in 0..<doc.pageCount {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let page=doc.page(at:index) else {throw CocoaError(.fileReadCorruptFile)}
                var box=page.bounds(for:.mediaBox)
                let bounds=NSData(bytes:&box,length:MemoryLayout<CGRect>.size)
                pdf.beginPDFPage([kCGPDFContextMediaBox as String:bounds] as CFDictionary)
                func draw(_ ctx:CGContext){
                    ctx.setFillColor(NSColor.white.cgColor)
                    ctx.fill(box)
                    page.draw(with:.mediaBox,to:ctx)
                    guard let footer else{return}
                    func number(_ n:Int)->String { formatter.string(from:NSNumber(value:n)) ?? String(n) }
                    let label="صفحة "+number(index+1)+" من "+number(doc.pageCount)
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current=NSGraphicsContext(cgContext:ctx,flipped:false)
                    defer {NSGraphicsContext.restoreGraphicsState()}
                    for (i,text) in [stamp,label,footer].enumerated(){
                        let attrs:[NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:8.5,weight:i==2 ? .bold:.regular),.foregroundColor:NSColor.darkGray]
                        let width=(text as NSString).size(withAttributes:attrs).width
                        let x:[CGFloat]=[28,(box.width-width)/2,box.width-width-28]
                        (text as NSString).draw(at:CGPoint(x:x[i],y:10),withAttributes:attrs)
                    }
                }
                if fixed {
                    let scale:CGFloat=5
                    guard let bitmap=CGContext(data:nil,width:Int(box.width*scale),height:Int(box.height*scale),bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else {throw CocoaError(.fileWriteUnknown)}
                    bitmap.scaleBy(x:scale,y:scale)
                    draw(bitmap)
                    guard let image=bitmap.makeImage() else {throw CocoaError(.fileWriteUnknown)}
                    pdf.draw(image,in:box)
                } else {draw(pdf)}
                pdf.endPDFPage()
            }
        }
        pdf.closePDF()
        return result as Data
    }
}
