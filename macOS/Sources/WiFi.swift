import Foundation
import Darwin
import CoreImage
import Vision
import ZIPFoundation

enum WiFiPairing {
    static func addresses() -> [String] {
        var head:UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0,let head else { return [] }
        defer { freeifaddrs(head) }
        var result = [String]()
        for item in sequence(first:head,next:{$0.pointee.ifa_next}) {
            let a = item.pointee
            guard a.ifa_flags & UInt32(IFF_UP | IFF_RUNNING) == UInt32(IFF_UP | IFF_RUNNING),
                  String(cString:a.ifa_name).hasPrefix("en"),
                  let address = a.ifa_addr, address.pointee.sa_family == AF_INET else { continue }
            var host = [CChar](repeating:0,count:Int(NI_MAXHOST))
            guard getnameinfo(address,socklen_t(address.pointee.sa_len),&host,socklen_t(host.count),nil,0,NI_NUMERICHOST) == 0 else { continue }
            let ip = String(cString:host), parts = ip.split(separator:".").compactMap{Int($0)}
            if parts.count == 4 && (parts[0] == 10 || parts[0] == 172 && (16...31).contains(parts[1]) ||
                parts[0] == 192 && parts[1] == 168 || parts[0] == 169 && parts[1] == 254) {
                result.append(ip)
            }
        }
        return result
    }

    static func image(_ code:String) -> CGImage? {
        guard let filter = CIFilter(name:"CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(code.utf8),forKey:"inputMessage")
        filter.setValue("M",forKey:"inputCorrectionLevel")
        guard let raw = filter.outputImage else { return nil }
        let padded = raw.composited(over:CIImage(color:.white).cropped(to:raw.extent.insetBy(dx:-4,dy:-4)))
        let scaled = padded.transformed(by:CGAffineTransform(scaleX:6,y:6))
        return CIContext().createCGImage(scaled,from:scaled.extent)
    }

    static func invitation(_ image:CGImage,send:Bool) throws -> String {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        try VNImageRequestHandler(cgImage:image).perform([request])
        let codes = (request.results ?? []).compactMap(\.payloadStringValue).filter { !$0.utf8.contains(0) && macWifiRole($0) >= 0 }
        guard codes.count == 1 else { throw DriveIssue("اختر صورة واضحة تتضمن رمز اقتران واحداً من محاسبي.") }
        guard macWifiRole(codes[0]) == (send ? 1 : 0) else {
            throw DriveIssue(send ? "اختر استيراد نسخة على ويندوز ثم افتح صورة الرمز الجديد." : "اختر رفع نسخة على ويندوز ثم افتح صورة الرمز الجديد.")
        }
        return codes[0]
    }
    static func scan(_ url:URL,send:Bool) throws -> String {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceThumbnailMaxPixelSize:4096,kCGImageSourceCreateThumbnailWithTransform:true] as CFDictionary
        guard let src = CGImageSourceCreateWithURL(url as CFURL,nil),
              let image = CGImageSourceCreateThumbnailAtIndex(src,0,options) else { throw DriveIssue("تعذّرت قراءة صورة الرمز.") }
        return try invitation(image,send:send)
    }
}

final class WiFiSession: @unchecked Sendable {
    struct Status {
        var code:String?
        var deadline:Date?
        var done:Int64 = 0
        var total:Int64 = 0
    }
    let send:Bool
    private let lock = NSLock()
    private var state = Status()
    private var cancelled = false
    private var insufficient = false
    init(send:Bool) { self.send = send }
    var status:Status { lock.withLock { state } }
    func cancel() { lock.withLock { cancelled = true; state.code = nil } }

    private func update(_ code:UnsafePointer<CChar>?,_ done:Int64,_ total:Int64) -> Int32 {
        lock.withLock {
            if cancelled || insufficient { return 1 }
            if let code { state.code = String(cString:code); state.deadline = Date().addingTimeInterval(300) }
            if total > 0 {
                state.code = nil
                if !send && state.total == 0 {
                    do { try CheckedArchive.checkSpace(for:UInt64(total),at:FileManager.default.temporaryDirectory) }
                    catch { insufficient = true; return 1 }
                }
                state.done = done
                state.total = total
            }
            return 0
        }
    }
    func transfer(host:Bool,address:String,file:URL) throws {
        try Task.checkCancellation()
        let rc = macWifiRun(Unmanaged.passUnretained(self).toOpaque(), { raw, qr, done, total in
            guard let raw else { return 1 }
            return Unmanaged<WiFiSession>.fromOpaque(raw).takeUnretainedValue().update(qr,done,total)
        },host ? 1:0,address,send ? 1:0,file.path)
        lock.withLock { state.code = nil }
        if lock.withLock({cancelled}) { throw CancellationError() }
        if lock.withLock({insufficient}) { throw CheckedArchive.Failure.noSpace }
        switch rc {
        case 0: return
        case 2: throw DriveIssue("انتهت صلاحية رمز الاقتران. أنشئ رمزاً جديداً.")
        case 3: throw DriveIssue("تعذّر التحقق من هوية الجهاز أو اتجاه النقل. استخدم رمزاً جديداً.")
        case 4: throw DriveIssue("لم يتطابق حجم الملف أو بصمته. أعد النقل.")
        default: throw DriveIssue("تعذّر النقل. تأكد من اتصال الجهازين بنفس الشبكة والسماح لمحاسبي بالوصول للشبكة المحلية، ثم أعد الاقتران.")
        }
    }
}

struct ReceivedBackup:Identifiable {
    let id = UUID()
    let copy:TemporaryBackup
    let summary:String
    static func verified(_ copy:TemporaryBackup) throws -> Self {
        _ = try PayrollSnapshot.open(copy.url)
        let archive = try Archive(url:copy.url,accessMode:.read)
        guard let entry = archive["manifest.json"] else { throw BackupError.notBackup }
        let manifest = try JSONDecoder().decode(BackupFormat.Manifest.self,from:CheckedArchive.data(entry,from:archive,limit:8<<20))
        let size = try copy.url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
        let details = manifest.createdAt.formatted(date:.abbreviated,time:.shortened) + " · " + ByteCountFormatter.string(fromByteCount:Int64(size),countStyle:.file)
        return Self(copy:copy,summary:details+"\nعدد الأشهر "+String(manifest.months.count)+" · سجلات الرواتب "+String(manifest.employees)+" · الاستقطاعات "+String(manifest.deductions))
    }
}
