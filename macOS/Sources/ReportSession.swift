import Foundation
import Darwin

// One serialized, read-only reporting process per open revision. Mutations
// always use a separate export and the normal revision-checked install.
final class ReportSession:@unchecked Sendable {
    static let shared=ReportSession()
    private let lock=NSLock()
    private var worker:Worker?
    private let expiry=DispatchSource.makeTimerSource(queue:.global(qos:.utility))
    private var deadline=DispatchTime.distantFuture
    private let idleSeconds:Double
    init(idleSeconds:Double=90){
        self.idleSeconds=idleSeconds
        expiry.setEventHandler{[weak self] in
            guard let self else{return}
            self.lock.lock()
            defer{self.lock.unlock()}
            if DispatchTime.now() >= self.deadline{self.releaseWorker()}
        }
        expiry.resume()
    }
    deinit{expiry.cancel()}
    private func releaseWorker(){
        deadline = .distantFuture
        expiry.schedule(deadline:deadline)
        worker=nil
    }
    // Wait off the UI thread for any active read to finish.
    func trim(){
        DispatchQueue.global(qos:.utility).async{[weak self] in
            guard let self else{return}
            self.lock.lock()
            defer{self.lock.unlock()}
            self.releaseWorker()
        }
    }
    private struct Reply:Decodable {let error:String?}
    private final class Worker {
        let revision:LocalRevision?
        let storeRoot:URL
        let copy:ScratchSpace
        let process=Process()
        var started=false
        let input=Pipe(),output=Pipe()
        var root:URL {copy.root}
        init(_ revision:LocalRevision?,store:PayrollStore)throws {
            self.revision=revision
            storeRoot=store.root
            copy=try ScratchSpace(.ledger, revision: revision?.id)
            let base=root.appendingPathComponent("base.zip")
            if let revision {try store.reportCopy(revision,to:base)}
            else if let demo=Bundle.main.url(forResource:"valid",withExtension:"zip"){
                try FileManager.default.copyItem(at:demo,to:base)
            }else{throw StoreProblem.damaged}
            try Data().write(to:root.appendingPathComponent("report-session"))
            process.executableURL=Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/MacLedger")
            process.arguments=[root.path]
            process.standardInput=input
            process.standardOutput=output
            process.standardError=FileHandle.nullDevice
            process.environment=["HOME":root.path,"TMPDIR":root.path,"DOTNET_EnableDiagnostics":"0","DOTNET_CLI_TELEMETRY_OPTOUT":"1"]
            if let revision{
                var env=process.environment ?? [:]
                env["MAHASIBI_REPORT_SHA"]=revision.digest
                env["MAHASIBI_REPORT_INDEX"]=store.archive(revision.id).deletingLastPathComponent().appendingPathComponent("reports.db").path
                process.environment=env
            }
            _=fcntl(input.fileHandleForWriting.fileDescriptor,F_SETNOSIGPIPE,1)
        }
        deinit {
            try? input.fileHandleForWriting.close()
            if started && process.isRunning {process.terminate();process.waitUntilExit()}
        }
        private static let financeOutputs=["out.pdf","out.xlsx","out.html","out.csv","out.zip"]
        func discardOutputs(){
            for name in Self.financeOutputs {try? FileManager.default.removeItem(at:root.appendingPathComponent(name))}
        }
        func send(_ fields:[String:String])throws->Data {
            for name in ["result.json","report.html","report.pdf","report.xlsx","backup.zip"]+Self.financeOutputs {
                let url=root.appendingPathComponent(name)
                if FileManager.default.fileExists(atPath:url.path){try FileManager.default.removeItem(at:url)}
            }
            try JSONEncoder().encode(fields).write(to:root.appendingPathComponent("request.json"),options:.atomic)
            if !started {try process.run();started=true}
            try input.fileHandleForWriting.write(contentsOf:Data([1]))
            let handle=output.fileHandleForReading
            var fd=pollfd(fd:handle.fileDescriptor,events:Int16(POLLIN),revents:0)
            // Finish a read already in flight before releasing the shared pipe.
            // Aborting it on every view change used to destroy the whole index.
            var cancelledAt:ContinuousClock.Instant?
            while true {
                if Task.isCancelled{
                    if let cancelledAt, cancelledAt.duration(to:.now) > .seconds(30){throw CancellationError()}
                    if cancelledAt==nil{cancelledAt = .now}
                }
                let status=poll(&fd,1,1000)
                if status==0 || (status<0 && errno==EINTR){continue}
                guard status>0,try handle.read(upToCount:1)==Data([1]) else {throw StoreProblem("تعذّر تشغيل محرك الكشوف.")}
                break
            }
            return try Data(contentsOf:root.appendingPathComponent("result.json"))
        }
    }
    func closeIfIdle(){
        guard lock.try() else{return}
        defer {lock.unlock()}
        releaseWorker()
    }
    func prepare(_ revision:LocalRevision?,store:PayrollStore = .standard) {
        try? request(["operation":"prepare"],revision:revision,store:store){_,_ in ()}
    }
    func request<T>(_ fields:[String:String],revision:LocalRevision?,store:PayrollStore,read:(Data,URL)throws->T)throws->T {
        lock.lock()
        defer {lock.unlock()}
        try Task.checkCancellation()
        if worker?.revision != revision || worker?.storeRoot != store.root || worker?.process.isRunning != true {worker=nil}
        if fields["operation"]=="prepare",let worker {return try read(Data(),worker.root)}
        let current=try worker ?? Worker(revision,store:store)
        let bytes:Data
        do {bytes=try current.send(fields)} catch {worker=nil;throw error}
        defer {if fields["operation"]=="finance"{current.discardOutputs()}}
        if let error=try JSONDecoder().decode(Reply.self,from:bytes).error {throw StoreProblem(error)}
        worker=current
        defer {
            if worker != nil {
                let seconds=ProcessInfo.processInfo.isLowPowerModeEnabled ? min(idleSeconds,20):idleSeconds
                deadline = .now()+seconds
                expiry.schedule(deadline:deadline,leeway:.milliseconds(500))
            }
        }
        defer {if FileManager.default.fileExists(atPath:current.copy.url.path){worker=nil}}
        try Task.checkCancellation()
        return try read(bytes,current.root)
    }
}
