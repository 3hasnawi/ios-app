import Foundation
import CryptoKit
import AuthenticationServices
import AppKit
import Security

struct DriveIssue: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
    static let invalid = DriveIssue("لم تتطابق بيانات النسخة مع فهرس OneDrive. حدّث القائمة أو اختر ملفاً محلياً.")
}

// يستخدم تسجيل التطبيق نفسه للوصول إلى مجلد النسخ المشترك. يُحفظ إذن التجديد في سلسلة المفاتيح.
@MainActor final class MacSignIn: NSObject, ASWebAuthenticationPresentationContextProviding {
    private let client = "986d159c-3325-4480-af32-3572c0c9f3c9"
    private let scheme = "msauth.com.example.SalaryApp"
    private let base = "https://login.microsoftonline.com/consumers/oauth2/v2.0/"
    private var session: ASWebAuthenticationSession?
    private var reply: CheckedContinuation<URL,Error>?
    private let window: NSWindow
    init(window: NSWindow) { self.window = window }
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { window }
    private func encode(_ bytes: Data) -> String {
        bytes.base64EncodedString().replacingOccurrences(of:"+",with:"-").replacingOccurrences(of:"/",with:"_").replacingOccurrences(of:"=",with:"")
    }
    private func finish(_ result: Result<URL,Error>) {
        let pending = reply
        reply = nil
        session = nil
        pending?.resume(with:result)
    }
    func cancel() { session?.cancel(); finish(.failure(CancellationError())) }
    func login(link:Bool=false) async throws -> (String,String?) {
        let verifier = encode(SymmetricKey(size:.bits256).withUnsafeBytes { Data($0) })
        let state = UUID().uuidString
        let challenge = encode(Data(SHA256.hash(data:Data(verifier.utf8))))
        let redirect = scheme + "://auth"
        var url = URLComponents(string:base+"authorize")!
        url.queryItems = ["client_id":client,"redirect_uri":redirect,"response_type":"code","response_mode":"query",
                          "scope":"https://graph.microsoft.com/Files.ReadWrite.AppFolder"+(link ? " offline_access" : ""),"prompt":"select_account",
                          "state":state,"code_challenge":challenge,"code_challenge_method":"S256"].map{URLQueryItem(name:$0.key,value:$0.value)}
        let callback: URL = try await withCheckedThrowingContinuation { continuation in
            reply = continuation
            let browser = ASWebAuthenticationSession(url:url.url!, callbackURLScheme:scheme) { [weak self] callback,error in
                Task { @MainActor in
                    if let callback { self?.finish(.success(callback)) }
                    else if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin { self?.finish(.failure(CancellationError())) }
                    else { self?.finish(.failure(DriveIssue("لم يكتمل تسجيل الدخول. جرّب فتح ملف ZIP محلياً."))) }
                }
            }
            browser.presentationContextProvider = self
            browser.prefersEphemeralWebBrowserSession = true
            session = browser
            if !browser.start() { finish(.failure(DriveIssue("تعذّر بدء تسجيل الدخول إلى Microsoft."))) }
        }
        try Task.checkCancellation()
        let code = try OneDriveAuthorizationReply.code(from:callback,scheme:scheme,state:state)
        var req = URLRequest(url:URL(string:base+"token")!)
        req.httpMethod = "POST"
        let fields = ["client_id":client,"redirect_uri":redirect,"code":code,"code_verifier":verifier,"grant_type":"authorization_code"]
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn:"-._~"))
        req.httpBody = Data(fields.map { $0.key+"="+($0.value.addingPercentEncoding(withAllowedCharacters:safe) ?? "") }.joined(separator:"&").utf8)
        req.setValue("application/x-www-form-urlencoded",forHTTPHeaderField:"Content-Type")
        let (data,response) = try await DriveClient.network.data(for:req)
        let values = try JSONSerialization.jsonObject(with:data) as? [String:Any]
        if let reason = values?["error"] as? String {
            throw OneDriveAuthorizationReply.serviceError(reason,description:values?["error_description"] as? String)
        }
        guard (response as? HTTPURLResponse)?.statusCode == 200, let token = values?["access_token"] as? String, !token.isEmpty else { throw DriveIssue("تعذّر تأكيد جلسة Microsoft.") }
        return (token,values?["refresh_token"] as? String)
    }
}

struct DrivePoint: Decodable, Sendable {
    let format: Int
    let at: Int64?
    let fileID: String?
    let size: Int64
    let sha256, previous: String
    let blocks: [String]?
    static func valid(_ hash:String) -> Bool {
        hash.utf8.count == 64 && hash.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
    static func revision(_ marker:String) throws -> String {
        let parts = marker.components(separatedBy:"/")
        if parts.count == 3, parts[0] == "restore", valid(parts[1]), valid(parts[2]) { return parts[2] }
        guard valid(marker) else { throw DriveIssue.invalid }
        return marker
    }
    static func hash(_ data:Data) -> String { SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined() }
    static func decode(_ bytes:Data, revision:String) throws -> Self {
        guard hash(bytes) == revision else { throw DriveIssue.invalid }
        let p = try JSONDecoder().decode(Self.self,from:bytes)
        guard p.size > 0, p.size < (1 << 48), valid(p.sha256), p.previous.isEmpty || valid(p.previous) else { throw DriveIssue.invalid }
        if p.format == 1 {
            guard let ids = p.blocks, !ids.isEmpty, ids.count-1 <= p.size/(1<<20), ids.allSatisfy(valid) else { throw DriveIssue.invalid }
        } else if p.format != 2 || p.fileID?.isEmpty != false { throw DriveIssue.invalid }
        return p
    }
    var label:String {
        let date = at.map{ Date(timeIntervalSince1970:Double($0)/1000).formatted(date:.abbreviated,time:.shortened) } ?? "تاريخ غير متاح"
        return date+"   ·   "+ByteCountFormatter.string(fromByteCount:size,countStyle:.file)
    }
    func verify(_ url:URL, meter:DriveMeter? = nil) throws {
        let input = try FileHandle(forReadingFrom:url)
        defer { try? input.close() }
        var digest = SHA256(), count:Int64 = 0
        while let chunk = try input.read(upToCount:1<<20), !chunk.isEmpty {
            try Task.checkCancellation()
            count += Int64(chunk.count)
            guard count <= size else { throw DriveIssue.invalid }
            digest.update(data:chunk)
            meter?.verified(count)
        }
        guard count == size, digest.finalize().map({String(format:"%02x",$0)}).joined() == sha256 else { throw DriveIssue.invalid }
    }
}

final class TemporaryBackup: Sendable {
    let url:URL
    init() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Mahasibi-"+UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        url = folder.appendingPathComponent("backup.zip")
    }
    deinit { try? FileManager.default.removeItem(at:url.deletingLastPathComponent()) }
}

// لا نرسل رمز Microsoft عند اتباع رابط التنزيل المؤقت.
class DriveRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard task.originalRequest?.httpMethod == "GET", let url = request.url, url.scheme == "https", url.user == nil, url.password == nil else { completionHandler(nil); return }
        var redirected=URLRequest(url:url)
        if let range=task.originalRequest?.value(forHTTPHeaderField:"Range"){
            redirected.setValue(range,forHTTPHeaderField:"Range")
            redirected.setValue("identity",forHTTPHeaderField:"Accept-Encoding")
        }
        completionHandler(redirected)
    }
}

// يُقرأ العداد من الواجهة على فترات ثابتة حتى لا يزدحم خيط العرض مع كل دفعة.
final class DriveMeter: @unchecked Sendable {
    struct Reading: Sendable {
        let total, received: Int64
        let checked: Int64?
        var remaining: Int64 { total - received }
        var percent: Int { Int(received * 100 / total) }
    }
    private let lock = NSLock()
    private let total: Int64
    private var received: Int64 = 0
    private var checked: Int64?
    init(total: Int64) { self.total = max(1,total) }
    var reading: Reading {
        lock.withLock { Reading(total:total,received:received,checked:checked) }
    }
    func reset(_ bytes:Int64){lock.withLock{received=bytes;checked=nil}}
    func record(_ bytes:Int64) {
        lock.withLock { received = min(total,max(received,bytes)) }
    }
    func verified(_ count:Int64) {
        lock.withLock { checked = min(total,max(checked ?? 0,count)) }
    }
}

// جلسة مستقلة تستقبل دفعات التنزيل مباشرة وتكتبها إلى القرص دون جمع الملف في الذاكرة.
private final class FileTransfer: DriveRedirect, URLSessionDataDelegate, @unchecked Sendable {
    let writer: FileHandle
    let limit: Int64
    let meter: DriveMeter?
    private var count: Int64 = 0
    private var failure: Error?
    private let startLock = NSLock()
    private var started = false
    private var completion: CheckedContinuation<Void,Error>?
    init(file:URL,limit:Int64,meter:DriveMeter?) throws {
        self.writer = try FileHandle(forWritingTo:file)
        count=Int64(try writer.seekToEnd())
        guard count<=limit else{throw DriveIssue.invalid}
        meter?.reset(count)
        self.limit = limit
        self.meter = meter
        super.init()
    }
    func run(_ request:URLRequest, configuration:URLSessionConfiguration) async throws {
        let session = URLSession(configuration:configuration,delegate:self,delegateQueue:nil)
        defer { session.invalidateAndCancel(); try? writer.close() }
        let task = session.dataTask(with:request)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (pending:CheckedContinuation<Void,Error>) in
                startLock.withLock {
                    if Task.isCancelled { pending.resume(throwing:CancellationError()); return }
                    completion = pending
                    started = true
                    task.resume()
                }
            }
        } onCancel: { if self.startLock.withLock({ self.started }) { task.cancel() } }
        try Task.checkCancellation()
    }
    func urlSession(_ session:URLSession,dataTask:URLSessionDataTask,didReceive response:URLResponse,
                    completionHandler:@escaping (URLSession.ResponseDisposition)->Void) {
        do {
            guard let http=response as? HTTPURLResponse else{throw DriveIssue.invalid}
            if [408,500,502,504].contains(http.statusCode){throw URLError(.networkConnectionLost)}
            if http.statusCode==206 {
                let expected="bytes \(count)-\(limit-1)/\(limit)"
                guard http.value(forHTTPHeaderField:"Content-Range")==expected else{throw DriveIssue.invalid}
            }else{
                try DriveClient.check(response)
                if count>0 {
                    try writer.truncate(atOffset:0)
                    try writer.seek(toOffset:0)
                    count=0
                    meter?.reset(0)
                }
            }
            guard response.expectedContentLength <= limit-count else { throw DriveIssue.invalid }
            completionHandler(.allow)
        } catch { failure = error; completionHandler(.cancel) }
    }
    func urlSession(_ session:URLSession,dataTask:URLSessionDataTask,didReceive data:Data) {
        guard failure == nil else { return }
        do {
            guard data.count <= limit-count else { throw DriveIssue.invalid }
            try writer.write(contentsOf:data)
            count += Int64(data.count)
            meter?.record(count)
        } catch { failure = error; dataTask.cancel() }
    }
    func urlSession(_ session:URLSession,task:URLSessionTask,didCompleteWithError error:Error?) {
        let pending = completion
        completion = nil
        if let error = failure ?? error { pending?.resume(throwing:error) }
        else if count != limit { pending?.resume(throwing:URLError(.networkConnectionLost)) }
        else { pending?.resume() }
    }
}

struct DrivePart:Sendable {
    static let folder=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Mahasibi/OneDrive-v1",isDirectory:true)
    let directory:URL
    let point:DrivePoint
    var url:URL{directory.appendingPathComponent(".onedrive-"+point.sha256+".part")}
    var count:Int64{
        guard let info=try? url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
              info.isRegularFile==true,info.isSymbolicLink != true,let n=info.fileSize,n<=point.size else{return 0}
        return Int64(n)
    }
    func acquire()throws->FileHandle {
        guard DrivePoint.valid(point.sha256) else{throw DriveIssue.invalid}
        let fm=FileManager.default
        try fm.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let fd=open(directory.appendingPathComponent("transfer.lock").path,O_CREAT|O_RDWR|O_NOFOLLOW|O_CLOEXEC,0o600)
        guard fd>=0 else{throw DriveIssue("تعذّر فتح مجلد التنزيل.")}
        guard flock(fd,LOCK_EX|LOCK_NB)==0 else{close(fd);throw DriveIssue("هناك تنزيل قيد التنفيذ.")}
        return FileHandle(fileDescriptor:fd,closeOnDealloc:true)
    }
    func discard()throws{
        let lock=try acquire()
        defer{try? lock.close()}
        if FileManager.default.fileExists(atPath:url.path){try FileManager.default.removeItem(at:url)}
    }
    func prepare()throws{
        let fm=FileManager.default
        for name in try fm.contentsOfDirectory(atPath:directory.path) where name.hasSuffix(".part") && DrivePoint.valid(String(name.dropLast(5)).replacingOccurrences(of:".onedrive-",with:"")) {
            if name != url.lastPathComponent || count==0{try fm.removeItem(at:directory.appendingPathComponent(name))}
        }
        try CheckedArchive.checkSpace(for:UInt64(point.size-count),at:directory)
        if count==0 {
            let fd=open(url.path,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW,0o600)
            guard fd>=0 else{throw DriveIssue("تعذّر تجهيز ملف التنزيل.")}
            close(fd)
        }
    }
}

struct DriveClient: Sendable {
    static let network:URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.httpCookieStorage = nil
        c.timeoutIntervalForResource = 7200
        return URLSession(configuration:c,delegate:DriveRedirect(),delegateQueue:nil)
    }()
    let token:String
    var session = network
    var directory=DrivePart.folder
    private func segment(_ value:String) throws -> String {
        guard !value.isEmpty, value != ".", value != "..", !value.contains("/"), let escaped = value.addingPercentEncoding(withAllowedCharacters:.alphanumerics) else { throw DriveIssue.invalid }
        return escaped
    }
    private func request(_ path:String) throws -> URLRequest {
        guard let url = URL(string:"https://graph.microsoft.com/v1.0/me/drive/"+path) else { throw DriveIssue.invalid }
        var req = URLRequest(url:url)
        req.setValue("Bearer "+token,forHTTPHeaderField:"Authorization")
        return req
    }
    static func check(_ response:URLResponse) throws {
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return
        case 401,403: throw DriveIssue("تعذّر الوصول إلى مجلد محاسبي. أعد تسجيل الدخول بالحساب الشخصي الذي رُفعت منه النسخة.")
        case 404: throw DriveIssue("لم يُعثر على النسخة في مجلد محاسبي. تحقق من الحساب أو نزّل ملف ZIP وافتحه محلياً.")
        case 429,503: throw DriveIssue("خدمة OneDrive مشغولة. أعد المحاولة بعد قليل.")
        default: throw DriveIssue("لم يكتمل الاتصال بخدمة OneDrive.")
        }
    }
    private func get(_ path:String,limit:Int = 1<<20, meter:DriveMeter? = nil, offset:Int64 = 0) async throws -> Data {
        let (stream,response) = try await session.bytes(for:request(path))
        try Self.check(response)
        guard response.expectedContentLength <= limit else { throw DriveIssue.invalid }
        var bytes = Data()
        for try await byte in stream {
            guard bytes.count < limit else { throw DriveIssue.invalid }
            bytes.append(byte)
            if bytes.count % 32768 == 0 { meter?.record(offset + Int64(bytes.count)) }
        }
        return bytes
    }
    func history() async throws -> DriveList {
        struct Root: Decodable { let id:String }
        struct Marker: Decodable { let description:String? }
        let folder = try JSONDecoder().decode(Root.self,from:await get("special/approot"))
        let root = "items/"+(try segment(folder.id))+":/"
        let marker = try JSONDecoder().decode(Marker.self,from:await get(root+"payroll-workspace-v1.json?$select=id,eTag,description"))
        guard let value = marker.description, !value.isEmpty else { throw DriveIssue("لا توجد نسخة مكتملة في هذا الحساب.") }
        let current = try DrivePoint.revision(value)
        func point(_ hash:String) async throws -> DrivePoint {
            try DrivePoint.decode(await get(root+"payroll-work-index-v1-"+hash+":/content",limit:32<<20),revision:hash)
        }
        let head = try await point(current)
        var points = [head]
        if !head.previous.isEmpty, head.previous != current, let older = try? await point(head.previous) { points.append(older) }
        try Task.checkCancellation()
        return DriveList(client:self,root:root,points:points,head:current)
    }
    func download(_ p:DrivePoint,root:String,meter:DriveMeter? = nil) async throws -> TemporaryBackup {
        let copy = try TemporaryBackup()
        if p.format == 2, let id = p.fileID {
            let part=DrivePart(directory:directory,point:p)
            let lock=try part.acquire()
            defer{try? lock.close()}
            try Task.checkCancellation()
            try part.prepare()
            for attempt in 0..<4 {
                try Task.checkCancellation()
                let offset=part.count
                if offset==p.size{break}
                var req=try request("items/"+segment(id)+"/content")
                req.setValue("identity",forHTTPHeaderField:"Accept-Encoding")
                if offset>0{req.setValue("bytes=\(offset)-",forHTTPHeaderField:"Range")}
                let transfer=try FileTransfer(file:part.url,limit:p.size,meter:meter)
                do{
                    try await transfer.run(req,configuration:session.configuration)
                    break
                }catch let error as URLError where [.timedOut,.notConnectedToInternet,.networkConnectionLost,.cannotConnectToHost,.cannotFindHost,.dnsLookupFailed].contains(error.code){
                    try Task.checkCancellation()
                    guard attempt<3 else{throw DriveIssue("انقطع الاتصال. اختر النسخة نفسها لإكمال التنزيل من الجزء المحفوظ.")}
                    try await Task.sleep(for:.seconds(1 << attempt))
                }
            }
            meter?.record(p.size)
            meter?.verified(0)
            do{try p.verify(part.url,meter:meter)}
            catch let error as DriveIssue{try? FileManager.default.removeItem(at:part.url);throw error}
            try Task.checkCancellation()
            try FileManager.default.moveItem(at:part.url,to:copy.url)
            return copy
        } else {
            try CheckedArchive.checkSpace(for:UInt64(p.size),at:copy.url.deletingLastPathComponent())
            try Data().write(to:copy.url)
            let output = try FileHandle(forWritingTo:copy.url)
            defer { try? output.close() }
            var count:Int64 = 0
            for id in p.blocks ?? [] {
                try Task.checkCancellation()
                let bytes = try await get(root+"payroll-work-block-v1-"+id+":/content",limit:8<<20,meter:meter,offset:count)
                count += Int64(bytes.count)
                guard count <= p.size, DrivePoint.hash(bytes) == id else { throw DriveIssue.invalid }
                try output.write(contentsOf:bytes)
                meter?.record(count)
            }
        }
        guard let actual = try copy.url.resourceValues(forKeys:[.fileSizeKey]).fileSize, Int64(actual) == p.size else { throw DriveIssue.invalid }
        meter?.record(p.size)
        meter?.verified(0)
        try p.verify(copy.url,meter:meter)
        return copy
    }
}
struct DriveList: Identifiable, Sendable {
    let id = UUID()
    let client:DriveClient
    let root:String
    let points:[DrivePoint]
    var head=""
}

// ينشر المؤشر بعد تأكيد الملف والفهرس فقط. يبقى المؤشر القديم عند فشل أي جزء.
extension DriveClient {
    private struct CloudItem:Decodable {
        var id:String?,name:String?,size:Int64?,eTag:String?,description:String?,uploadUrl:String?,nextExpectedRanges:[String]?
    }
    private func send(_ request:URLRequest,accept:[Int])async throws->(Int,Data){
        try Task.checkCancellation()
        let (stream,response)=try await session.bytes(for:request)
        guard let code=(response as? HTTPURLResponse)?.statusCode else{throw DriveIssue.invalid}
        if code==412{throw CloudConflict()}
        guard accept.contains(code) else{
            try Self.check(response)
            throw DriveIssue.invalid
        }
        var data=Data()
        for try await byte in stream{
            guard data.count<1<<20 else{throw DriveIssue.invalid}
            data.append(byte)
        }
        return (code,data)
    }
    private func json(_ path:String,_ method:String,_ values:[String:Any])throws->URLRequest {
        var req=try request(path)
        req.httpMethod=method
        req.setValue("application/json",forHTTPHeaderField:"Content-Type")
        req.httpBody=try JSONSerialization.data(withJSONObject:values)
        return req
    }
    func upload(_ file:URL,size:Int64,digest:String,meter:DriveMeter,expected:String?=nil)async throws {
        guard size>0,size<1<<48,DrivePoint.valid(digest),
              try file.resourceValues(forKeys:[.fileSizeKey]).fileSize==Int(size) else{throw DriveIssue.invalid}
        let decoder=JSONDecoder()
        let folder=try decoder.decode(CloudItem.self,from:await get("special/approot"))
        let root="items/"+(try segment(folder.id ?? ""))+":/"
        let marker=root+"payroll-workspace-v1.json"
        let meta=try request(marker+"?$select=id,eTag,description")
        var (status,raw)=try await send(meta,accept:[200,404])
        if status==404{
            guard expected==nil else{throw CloudConflict()}
            let create=try json(marker+":/content?@microsoft.graph.conflictBehavior=fail","PUT",["format":1])
            _=try await send(create,accept:[200,201,409])
            (status,raw)=try await send(meta,accept:[200])
        }
        let head=try decoder.decode(CloudItem.self,from:raw)
        guard let tag=head.eTag,!tag.isEmpty,let markerID=head.id,!markerID.isEmpty else{throw DriveIssue.invalid}
        let value=head.description ?? ""
        let previous=value.isEmpty ? "" : try DrivePoint.revision(value)
        if previous.isEmpty && expected != nil{throw CloudConflict()}
        if !previous.isEmpty{
            let index=try await get(root+"payroll-work-index-v1-"+previous+":/content",limit:32<<20)
            let remote=try DrivePoint.decode(index,revision:previous)
            if remote.sha256==digest && remote.size==size{meter.record(size);return}
            if let expected,expected != remote.sha256{throw CloudConflict()}
        }
        let name="payroll-backup-"+UUID().uuidString.lowercased()+".zip"
        let begin=try json(root+name+":/createUploadSession","POST",["item":["@microsoft.graph.conflictBehavior":"fail","name":name]])
        let upload=try decoder.decode(CloudItem.self,from:await send(begin,accept:[200,201]).1)
        guard let address=upload.uploadUrl,let url=URL(string:address),url.scheme=="https",url.host != nil,url.user==nil,url.password==nil else{throw DriveIssue.invalid}
        let input=try FileHandle(forReadingFrom:file)
        defer{try? input.close()}
        var offset:Int64=0,hash=SHA256(),fileID=""
        while offset<size {
            try Task.checkCancellation()
            let length=min(size-offset,10<<20)
            guard let part=try input.read(upToCount:Int(length)),part.count==length else{throw DriveIssue.invalid}
            hash.update(data:part)
            let end=offset+length
            var req=URLRequest(url:url,timeoutInterval:1800)
            req.httpMethod="PUT"
            req.httpBody=part
            req.setValue("application/octet-stream",forHTTPHeaderField:"Content-Type")
            req.setValue("bytes \(offset)-\(end-1)/\(size)",forHTTPHeaderField:"Content-Range")
            let response=try await send(req,accept:end<size ? [202]:[200,201])
            let result=try decoder.decode(CloudItem.self,from:response.1)
            if end<size {
                guard result.nextExpectedRanges?.first?.hasPrefix("\(end)-")==true else{throw DriveIssue.invalid}
            }else{
                guard let id=result.id,!id.isEmpty,result.name==name,result.size==size else{throw DriveIssue.invalid}
                fileID=id
            }
            offset=end
            meter.record(offset)
        }
        guard hash.finalize().map({String(format:"%02x",$0)}).joined()==digest else{throw DriveIssue.invalid}
        let fields:[String:Any]=["format":2,"kind":"backup","previous":previous,"fileID":fileID,"fileName":name,
                                 "size":size,"sha256":digest,"blocks":NSNull(),"at":Int64(Date().timeIntervalSince1970*1000)]
        let index=try JSONSerialization.data(withJSONObject:fields,options:.sortedKeys)
        let revision=DrivePoint.hash(index)
        let path=root+"payroll-work-index-v1-"+revision+":/content"
        var put=try request(path+"?@microsoft.graph.conflictBehavior=fail")
        put.httpMethod="PUT"
        put.httpBody=index
        put.setValue("application/octet-stream",forHTTPHeaderField:"Content-Type")
        _=try await send(put,accept:[200,201])
        guard try await get(path)==index else{throw DriveIssue.invalid}
        let description="restore/"+DrivePoint.hash(Data(revision.utf8))+"/"+revision
        var patch=try json("items/"+segment(markerID),"PATCH",["description":description])
        patch.setValue(tag,forHTTPHeaderField:"If-Match")
        try Task.checkCancellation()
        let updated=try decoder.decode(CloudItem.self,from:await send(patch,accept:[200]).1)
        guard updated.description==description else{throw DriveIssue("تعذّر تأكيد النشر. راجع سجل OneDrive قبل إعادة الرفع.")}
    }
}

struct CloudConflict:LocalizedError{
    var errorDescription:String?{"تغيّرت نسخة OneDrive. راجعها قبل استبدالها."}
}

enum DriveCredential{
    private static var query:[String:Any]{
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:"com.example.SalaryApp.mac.onedrive",
         kSecAttrAccount as String:"linked-backup"]
    }
    private static let problem=DriveIssue("تعذّر الوصول إلى سلسلة المفاتيح. أعد ربط OneDrive.")
    static func set(_ value:String?)throws{
        guard let value else{
            let status=SecItemDelete(query as CFDictionary)
            guard status==errSecSuccess || status==errSecItemNotFound else{throw problem}
            return
        }
        guard !value.isEmpty else{throw problem}
        let data=Data(value.utf8)
        var status=SecItemUpdate(query as CFDictionary,[kSecValueData as String:data] as CFDictionary)
        if status==errSecItemNotFound{
            var add=query
            add[kSecValueData as String]=data
            add[kSecAttrLabel as String]="محاسبي · OneDrive"
            status=SecItemAdd(add as CFDictionary,nil)
        }
        guard status==errSecSuccess else{throw problem}
    }
    static func refresh(_ session:URLSession=DriveClient.network)async throws->DriveClient{
        var q=query
        q[kSecReturnData as String]=true
        var raw:CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary,&raw)==errSecSuccess,let data=raw as? Data,
              let token=String(data:data,encoding:.utf8),!token.isEmpty else{throw problem}
        var request=URLRequest(url:URL(string:"https://login.microsoftonline.com/consumers/oauth2/v2.0/token")!)
        request.httpMethod="POST"
        request.setValue("application/x-www-form-urlencoded",forHTTPHeaderField:"Content-Type")
        let fields=["client_id":"986d159c-3325-4480-af32-3572c0c9f3c9","grant_type":"refresh_token","refresh_token":token]
        request.httpBody=Data(fields.map{$0.key+"="+($0.value.addingPercentEncoding(withAllowedCharacters:.alphanumerics) ?? "")}.joined(separator:"&").utf8)
        let (bytes,response)=try await session.data(for:request)
        guard (response as? HTTPURLResponse)?.statusCode==200,
            let result=try JSONSerialization.jsonObject(with:bytes) as? [String:Any],
            let access=result["access_token"] as? String,!access.isEmpty else{throw DriveIssue("أعد ربط حساب OneDrive.")}
        try Task.checkCancellation()
        if let replacement=result["refresh_token"] as? String{try set(replacement)}
        return DriveClient(token:access,session:session)
    }
}
