import Foundation
import CryptoKit
import Security

// Same desktop workspace protocol used by Windows. Credentials only travel via stdin.
enum DriveWorkspace {
    // Keep the session URL encrypted outside the backup. The key stays on this Mac.
    private static func uploadKey() throws -> Data {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "Mahasibi") + ".upload-session",
            kSecAttrAccount as String: "v1"
        ]
        var lookup = query
        lookup[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &result)
        if status == errSecSuccess, let key = result as? Data, key.count == 32 { return key }
        let problem = DriveIssue("تعذّر فتح مفتاح استئناف الرفع في سلسلة المفاتيح.")
        guard status == errSecItemNotFound else { throw problem }
        let key = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        var item = query
        item[kSecValueData as String] = key
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw problem }
        return key
    }

    struct Reply:Decodable,Sendable {
        let status,error,warning,head,file,transaction:String?
        struct Point:Decodable,Sendable{let id:String}
        let points:[Point]?
    }
    static func call(_ action:String,client:DriveClient,stamp:String,fields:[String:String]=[:],meter:DriveMeter?=nil) async throws->Reply{
        let dir=client.directory
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        var values:[String:Any]=fields
        values["action"]=action;values["dir"]=dir.path;values["stamp"]=stamp
        values["recentBackups"]=true
        if action == "backup-upload" {
            values["uploadKey"] = try uploadKey().base64EncodedString()
        }
        if action != "backup-ack"{values["token"]=client.token}
        let payload=try JSONSerialization.data(withJSONObject:values)
        let process=Process(),input=Pipe(),events=Pipe(),output=Pipe()
        process.executableURL=Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/MacWorkspace")
        process.arguments=["--transfer-events"]
        process.standardInput=input;process.standardError=events;process.standardOutput=output
        process.environment=["HOME":dir.path,"TMPDIR":FileManager.default.temporaryDirectory.path]
        try Task.checkCancellation()
        // Register before launching: a fast helper can exit while we drain
        // the progress pipe on another thread. Buffer its status for the caller.
        let (exitStatus, completion) = AsyncStream<Int32>.makeStream()
        process.terminationHandler = { task in
            completion.yield(task.terminationStatus)
            completion.finish()
        }
        try process.run()
        return try await withTaskCancellationHandler{
            defer{
                try? input.fileHandleForWriting.close()
                if process.isRunning{process.terminate()}
            }
            try Task.checkCancellation()
            try input.fileHandleForWriting.write(contentsOf:payload)
            try input.fileHandleForWriting.close()
            let observer=Task.detached(priority:.utility){
                for try await line in events.fileHandleForReading.bytes.lines{
                    let parts=line.split(separator:" ")
                    if parts.count==4,parts[0]=="progress",let bytes=Int64(parts[2]),bytes>=0{
                        if bytes==0{meter?.reset(0)}else{meter?.record(bytes)}
                    }
                }
            }
            let result=try output.fileHandleForReading.readToEnd() ?? Data()
            try await observer.value
            var exit = exitStatus.makeAsyncIterator()
            let status = await exit.next()
            try Task.checkCancellation()
            guard status==0,!result.isEmpty else{throw DriveIssue("تعذّر تشغيل محرك OneDrive.")}
            let reply=try JSONDecoder().decode(Reply.self,from:result)
            if let error=reply.error,!error.isEmpty{throw DriveIssue(error)}
            return reply
        }onCancel:{if process.isRunning{process.terminate()}}
    }

    static func history(_ client:DriveClient,stamp:String)async throws->DriveList{
        let reply=try await call("history",client:client,stamp:stamp)
        guard reply.status=="history",let head=reply.head,let ids=reply.points?.map(\.id),!ids.isEmpty else{
            throw DriveIssue("لا توجد نسخة محفوظة على OneDrive.")
        }
        // Fetch display sizes and hashes for the resumable progress panel.
        let list=try await client.history()
        guard list.head==head,list.points.count==ids.count,ids.first==head,
              ids.count==1 || ids.last==list.points.first?.previous else{throw DriveIssue("تغيّر سجل النسخ. حدّث القائمة.")}
        for p in list.points{
            let part=DrivePart(directory:client.directory,point:p)
            let legacy=client.directory.appendingPathComponent(p.sha256+".part")
            if !FileManager.default.fileExists(atPath:part.url.path),FileManager.default.fileExists(atPath:legacy.path){
                try? FileManager.default.moveItem(at:legacy,to:part.url)
            }
        }
        return list
    }
}
