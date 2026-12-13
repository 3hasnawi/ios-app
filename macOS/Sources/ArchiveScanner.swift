import SwiftUI
import Quartz
import ImageCaptureCore

struct ArchiveScanner:NSViewRepresentable {
    let receive:(Data)->Void
    let failure:(String)->Void
    func makeCoordinator()->Coordinator{Coordinator(self)}
    func makeNSView(context:Context)->NSStackView {
        let browser=IKDeviceBrowserView(frame:.zero)
        browser.displaysLocalCameras=false
        browser.displaysNetworkCameras=false
        browser.displaysLocalScanners=true
        browser.displaysNetworkScanners=true
        let scanner=context.coordinator.scanner
        scanner.transferMode = .memoryBased
        scanner.displaysDownloadsDirectoryControl=false
        scanner.displaysPostProcessApplicationControl=false
        scanner.scanControlLabel="مسح"
        scanner.overviewControlLabel="معاينة"
        scanner.delegate=context.coordinator
        browser.delegate=context.coordinator
        let stack=NSStackView(views:[browser,scanner])
        stack.orientation = .horizontal
        stack.alignment = .height
        browser.widthAnchor.constraint(equalToConstant:190).isActive=true
        return stack
    }
    func updateNSView(_ view:NSStackView,context:Context){}
    static func dismantleNSView(_ view:NSStackView,coordinator:Coordinator){
        (view.arrangedSubviews.first as? IKDeviceBrowserView)?.delegate=nil
        coordinator.scanner.delegate=nil
        coordinator.scanner.scannerDevice=nil
    }
    final class Coordinator:NSObject,IKDeviceBrowserViewDelegate,IKScannerDeviceViewDelegate {
        let scanner=IKScannerDeviceView(frame:.zero)
        let parent:ArchiveScanner
        init(_ parent:ArchiveScanner){self.parent=parent}
        func deviceBrowserView(_ browser:IKDeviceBrowserView!,selectionDidChange device:ICDevice!){
            scanner.scannerDevice=device as? ICScannerDevice
        }
        func deviceBrowserView(_ browser:IKDeviceBrowserView!,didEncounterError error:Error!){parent.failure(error.localizedDescription)}
        func scannerDeviceView(_ view:IKScannerDeviceView!,didEncounterError error:Error!){parent.failure(error.localizedDescription)}
        func scannerDeviceView(_ view:IKScannerDeviceView!,didScanTo url:URL!,fileData data:Data!,error:Error!){
            if let error{parent.failure(error.localizedDescription)}
            else if let data{parent.receive(data)}
            else if let url{scannerDeviceView(view,didScanTo:url,error:nil)}
        }
        func scannerDeviceView(_ view:IKScannerDeviceView!,didScanTo url:URL!,error:Error!){
            if let error{parent.failure(error.localizedDescription)}
            else if let url{do{parent.receive(try Data(contentsOf:url))}catch{parent.failure(error.localizedDescription)}}
        }
    }
}
