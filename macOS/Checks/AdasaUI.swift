import SwiftUI
@testable import MahasibiMac

@main enum AdasaUI {
    @MainActor static func main() throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let sample=root.appendingPathComponent("كتب تجريبية")
        try FileManager.default.createDirectory(at:sample,withIntermediateDirectories:true)
        let canvas=NSImage(size:NSSize(width:1200,height:880))
        canvas.lockFocus()
        NSColor.white.setFill()
        NSRect(x:0,y:0,width:1200,height:880).fill()
        func draw(_ text:String,_ x:Int,_ y:Int,_ size:CGFloat){
            (text as NSString).draw(at:NSPoint(x:x,y:y),withAttributes:[.font:NSFont.systemFont(ofSize:size,weight:.medium),.foregroundColor:NSColor.black])
        }
        draw("كشف الجهات التجريبي",385,715,48)
        for (i,name) in ["الجهة","مديرية تنفيذ المدائن","مديرية تنفيذ الهندية","مديرية تنفيذ الرمادي"].enumerated(){
            let y=560-i*116
            NSColor.darkGray.setStroke()
            NSBezierPath(rect:NSRect(x:78,y:y,width:1044,height:116)).stroke()
            NSBezierPath(rect:NSRect(x:78,y:y,width:340,height:116)).stroke()
            draw(name,568,y+28,43)
            draw(i==0 ? "العدد":String(2410+i),188,y+28,43)
        }
        canvas.unlockFocus()
        let data=NSBitmapImageRep(data:canvas.tiffRepresentation!)!.representation(using:.png,properties:[:])!
        try data.write(to:sample.appendingPathComponent("كشف الجهات.png"))
        let model=AdasaLibrary(location:root.appendingPathComponent("Adasa-v1"))
        model.apply(AdasaScope(folders:[try AdasaSource(sample)]))
        model.filter.text="المدائن"
        precondition(DeskSidebar.sections.suffix(2)==[.accounts,.adasa])
        let ui=HStack(spacing:0){
            DeskSidebar(selected:.adasa,navigate:{_ in},findPerson:{}).frame(width:212).background(DeskPalette.rail)
            VStack(alignment:.leading,spacing:0){
                Text(Desk.adasa.title).font(.title2.bold()).padding(.horizontal,16).padding(.vertical,10)
                AdasaMainView(model:model)
            }
        }.background(DeskPalette.paper).environment(\.layoutDirection,.rightToLeft).environment(\.locale,Locale(identifier:"ar_IQ"))
        let view=NSHostingView(rootView:ui)
        let w=NSWindow(contentRect:NSRect(x:-7500,y:-7500,width:1240,height:720),styleMask:.borderless,backing:.buffered,defer:false)
        w.contentView=view;w.orderFront(nil)
        func wait(_ time:Double){RunLoop.main.run(until:Date().addingTimeInterval(time))}
        for _ in 0..<360 where (model.busy||model.items.isEmpty)&&model.warning.isEmpty{wait(0.5)}
        print(model.items.count,model.warning,model.status.issue);fflush(stdout)
        guard model.current?.hits.first?.rects.isEmpty==false else{exit(2)}
        for name in ["light","dark"]{
            w.appearance=NSAppearance(named:name=="light" ? .aqua:.darkAqua)
            wait(1)
            let rep=view.bitmapImageRepForCachingDisplay(in:view.bounds)!
            view.cacheDisplay(in:view.bounds,to:rep)
            try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:CommandLine.arguments[1]+"/adasa-"+name+".png"))
        }
        print("PASS UI")
    }
}
