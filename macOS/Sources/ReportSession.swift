import Foundation
import Darwin

// One serialized, read-only reporting process per open revision. Mutations
// always use a separate export and the normal revision-checked install.
final class ReportSession:@unchecked Sendable {
    static let shared=ReportSession()
    private let lock=NSLock()
    private var worker:Worker?
    private var generation=0
    private struct Reply:Decodable {let error:String?}
    private final class Worker {
        let revision:LocalRevision?
        let storeRoot:URL
        let copy:TemporaryBackup
        let process=Process()
        var started=false
        let input=Pipe(),output=Pipe()
        var root:URL {copy.url.deletingLastPathComponent()}
        init(_ revision:LocalRevision?,store:PayrollStore)throws {
            self.revision=revision
            storeRoot=store.root
            copy=try TemporaryBackup()
            let base=root.appendingPathComponent("base.zip")
            if let revision {try store.export(revision,to:base)}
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
            _=fcntl(input.fileHandleForWriting.fileDescriptor,F_SETNOSIGPIPE,1)
        }
        deinit {
            try? input.fileHandleForWriting.close()
            if started && process.isRunning {process.terminate();process.waitUntilExit()}
        }
        func send(_ fields:[String:String])throws->Data {
            for name in ["result.json","report.html","report.pdf","report.xlsx","backup.zip"] {
                let url=root.appendingPathComponent(name)
                if FileManager.default.fileExists(atPath:url.path){try FileManager.default.removeItem(at:url)}
            }
            try JSONEncoder().encode(fields).write(to:root.appendingPathComponent("request.json"),options:.atomic)
            if !started {try process.run();started=true}
            try input.fileHandleForWriting.write(contentsOf:Data([1]))
            let handle=output.fileHandleForReading
            var fd=pollfd(fd:handle.fileDescriptor,events:Int16(POLLIN),revents:0)
            while true {
                try Task.checkCancellation()
                let status=poll(&fd,1,100)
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
        worker=nil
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
        if let error=try JSONDecoder().decode(Reply.self,from:bytes).error {throw StoreProblem(error)}
        worker=current
        generation += 1
        let ticket=generation
        DispatchQueue.global(qos:.utility).asyncAfter(deadline:.now()+120){[weak self] in
            guard let self else{return}
            self.lock.lock()
            defer {self.lock.unlock()}
            if self.generation==ticket {self.worker=nil}
        }
        defer {if FileManager.default.fileExists(atPath:current.copy.url.path){worker=nil}}
        try Task.checkCancellation()
        return try read(bytes,current.root)
    }
}
