import CryptoKit
import Darwin
import Foundation
import ZIPFoundation

/// A revision's private on-disk layout. Parts are consecutive ranges of the
/// verified portable ZIP, never paths supplied by the archive. The large prefix
/// shares APFS blocks with the read-only ZIP used by PDF and search readers.
struct LocalSections: Codable, Equatable, Sendable {
    struct Part: Codable, Equatable, Sendable {
        let kind: Kind
        let bytes: Int64
        enum Kind: String, Codable, Sendable { case base, trust, bankAndLetters, books, refunds, directory }
    }
    let parts: [Part]
    var overhead: Int64 { parts.dropFirst().reduce(0) { $0 + min(16<<20,max(0,$1.bytes)) } }

    private func file(_ directory:URL, _ i:Int) -> URL {
        directory.appendingPathComponent("\(i)-\(parts[i].kind.rawValue).part")
    }

    // The writer moves changed members to the end. Group adjacent small
    // members there, keeping large PDFs and payroll in the shared prefix.
    // Layout discovery is optional. ZIPFoundation remains the format validator.
    private static func layout(_ zip:URL, bytes:Int64) throws -> LocalSections? {
        let input=try FileHandle(forReadingFrom:zip)
        defer {try? input.close()}
        let archive=try Archive(url:zip,accessMode:.read)
        var ranges=[(Int64,Part.Kind)]()
        var offset:Int64=0
        for entry in archive {
            try Task.checkCancellation()
            guard entry.compressedSize <= bytes, offset <= bytes-30 else {return nil}
            try input.seek(toOffset:UInt64(offset))
            guard let h=try input.read(upToCount:30), h.count==30,
                  h.starts(with:[0x50,0x4b,3,4]), h[6] & 8 == 0 else {return nil}
            let length=Int(h[26])+256*Int(h[27])
            let extra=Int(h[28])+256*Int(h[29])
            guard length==entry.path.utf8.count, try input.read(upToCount:length)==Data(entry.path.utf8) else{return nil}
            let kind:Part.Kind
            switch entry.path {
            case "salary-trust.plist":kind = .trust
            case "books/index.json":kind = .books
            case "refunds.jsonl":kind = .refunds
            case "manifest.json":kind = .directory
            case "settings.json","ledger-parts.json":kind = .bankAndLetters
            default:kind = entry.path.hasPrefix("ledger-part-") ? .bankAndLetters : .base
            }
            if kind == .base || bytes-offset > 16<<20 {ranges.removeAll(keepingCapacity:true)}
            else if ranges.last?.1 != kind {ranges.append((offset,kind))}
            offset += Int64(30+length+extra)+Int64(entry.compressedSize)
        }
        guard offset>0, offset<bytes, bytes-offset<=16<<20 else{return nil}
        if ranges.last?.1 != .directory {ranges.append((offset,.directory))}
        if ranges.first?.0 != 0 {ranges.insert((0,.base),at:0)}
        guard ranges.count<=64 else{return nil}
        return Self(parts:ranges.enumerated().map { i,r in
            Part(kind:r.1,bytes:(i+1<ranges.count ? ranges[i+1].0 : bytes)-r.0)
        })
    }

    static func stage(_ zip:URL, bytes:Int64, at directory:URL) throws -> LocalSections? {
        guard let layout=try layout(zip,bytes:bytes) else{return nil}
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:false)
        var complete=false
        defer {if !complete {try? FileManager.default.removeItem(at:directory)}}
        let input=try FileHandle(forReadingFrom:zip)
        defer {try? input.close()}
        for (i,part) in layout.parts.enumerated() {
            try Task.checkCancellation()
            let url=layout.file(directory,i)
            if i==0 && part.kind == .base {
                // Never fall back to storing a second full archive on non-APFS disks.
                guard clonefile(zip.path,url.path,0)==0 else{return nil}
                let file=try FileHandle(forWritingTo:url)
                defer {try? file.close()}
                try file.truncate(atOffset:UInt64(part.bytes))
                try file.synchronize()
                try input.seek(toOffset:UInt64(part.bytes))
            } else {
                guard let data=try input.read(upToCount:Int(part.bytes)),data.count==part.bytes else{throw StoreProblem.damaged}
                try data.write(to:url,options:.withoutOverwriting)
                // The prefix is an exact clone of the immutable verified ZIP.
                // Read back only the tail bytes we wrote independently.
                guard try Data(contentsOf:url)==data else{throw StoreProblem.damaged}
            }
        }
        _=try layout.checked(directory,bytes:bytes)
        complete=true
        return layout
    }

    private func checked(_ directory:URL, bytes:Int64) throws -> [URL] {
        guard !parts.isEmpty,parts.count<=64,try directory.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink==false else {throw StoreProblem.damaged}
        var left=bytes
        let urls=try parts.enumerated().map { i,part in
            let url=file(directory,i)
            let attr=try url.resourceValues(forKeys:[.isSymbolicLinkKey,.isRegularFileKey,.fileSizeKey])
            guard part.bytes>0,part.bytes<=left,attr.isRegularFile==true,attr.isSymbolicLink==false,
                  attr.fileSize.map(Int64.init)==part.bytes else {throw StoreProblem.damaged}
            left-=part.bytes
            return url
        }
        guard left==0 else {throw StoreProblem.damaged}
        return urls
    }

    func verify(_ directory:URL,bytes:Int64,digest:String)throws {
        var hash=SHA256()
        for url in try checked(directory,bytes:bytes) {
            let input=try FileHandle(forReadingFrom:url)
            defer{try? input.close()}
            while let data=try BackupLineReader.chunk(from:input,count:1<<20),!data.isEmpty {
                try Task.checkCancellation()
                hash.update(data:data)
            }
        }
        guard hash.finalize().map({String(format:"%02x",$0)}).joined()==digest else{throw StoreProblem.damaged}
    }

    // Only create private staging files. Every consumer authenticates the
    // complete result before reading it or replacing a user-selected target.
    func assemble(_ directory:URL,bytes:Int64,to target:URL)throws {
        let urls=try checked(directory,bytes:bytes)
        if clonefile(urls[0].path,target.path,0) != 0 {
            try FileManager.default.copyItem(at:urls[0],to:target)
        }
        if urls.count==1 {return}
        let out=try FileHandle(forWritingTo:target)
        defer {try? out.close()}
        try out.seekToEnd()
        for url in urls.dropFirst() {
            let input=try FileHandle(forReadingFrom:url)
            defer {try? input.close()}
            while let data=try BackupLineReader.chunk(from:input,count:1<<20),!data.isEmpty {
                try Task.checkCancellation()
                try out.write(contentsOf:data)
            }
        }
        try out.synchronize()
    }
}
