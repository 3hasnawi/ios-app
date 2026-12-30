import Foundation
import ZIPFoundation
import CryptoKit

@main enum SectionStorage {
    static func main() async throws {
        setbuf(stdout,nil)
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
        defer {try? FileManager.default.removeItem(at:root)}
        let store=PayrollStore(root:root.appendingPathComponent("Library"))
        let input=URL(fileURLWithPath:CommandLine.arguments[1])
        let month="تشرين الثاني 2026"
        func measure<T>(_ name:String,_ body:()throws->T) rethrows ->T {
            let start=ContinuousClock.now
            let result=try body()
            print(name,start.duration(to:.now))
            return result
        }
        var revision=try measure("import"){try store.install(input,name:"test",expected:nil)}.history.current!
        func call(_ op:String,_ id:String="",_ fields:[String:String]=[:],key:String="",write:Bool=true)throws->FinancePage{
            let data=try JSONEncoder().encode(["title":op,"op":op,"id":id,"key":key,"mode":write ? "write":""])
            let cmd=try JSONDecoder().decode(FinanceCommand.self,from:data)
            let result=try measure(op){try FinanceCall(revision:revision,month:month,page:op.hasPrefix("trust") ? "trust":"bank",command:cmd,fields:fields).run(store:store)}
            if write {guard let next=result.session?.history.current,next.id != revision.id else{throw StoreProblem.damaged};revision=next}
            return result.page
        }
        let id="00000000-0000-0000-0000-0000000000d4"
        _=try call("trust",write:false)
        _=try call("trustNew",write:false)
        let initial=try call("trustEdit",id,write:false)
        let saved=try call("trustSave",id,["payment":"1000","note":"اختبار"])
        precondition(revision.sections?.parts.contains{$0.kind == .trust}==true)
        let partial=try store.resume()!.snapshot.lines(.trust,month:month)
        precondition(partial.first?.value==3800)
        _=try call("trust",write:false)
        let editedTrust=try call("trustEdit",id,write:false)
        precondition(editedTrust.fields.contains{$0.key=="note" && $0.value=="اختبار"})
        precondition(editedTrust.rows.count==initial.rows.count+1)
        let pay=try call("trustPay",saved.marker,write:false)
        precondition(pay.fields.contains{$0.key=="pay"+id})
        let review=try call("trustReview",saved.marker,["pay"+id:"100"],write:false)
        precondition(review.rows.count==1)
        let period=try call("bankPeriodSave","",["start":"2026-11-01","end":"2026-11-30","period":month,"opening":"2000"]).marker
        _=try call("bankOpen",period,write:false)
        _=try call("bankMoveSave",period,["description":"اختبار","date":"2026-11-02","type":"دائن","amount":"500"])
        revision=try measure("bookEdit"){try ArchiveWrite(revision:revision,action:"edit",id:UUID(uuidString:"00000000-0000-0000-0000-00000000002A")!,title:"اختبار التعديل",month:month,entity:"جهة",number:"12",data:nil).run(store:store)}.history.current!
        _=try measure("resume"){try store.resume()}
        let output=root.appendingPathComponent("out.zip")
        try measure("export"){try store.export(revision,to:output,verifyContents:true)}
        func reject(_ work:()throws->Void) {
            do {try work();fatalError("accepted invalid operation")} catch {}
        }
        let fm=FileManager.default
        let pointer=store.root.appendingPathComponent("current.json")
        let dir=store.archive(revision.id).deletingLastPathComponent()
        let original=try Data(contentsOf:pointer)
        let blocker=dir.appendingPathComponent(".retired")
        try fm.createDirectory(at:blocker,withIntermediateDirectories:false)
        defer {try? fm.removeItem(at:blocker)}
        reject { _=try call("trustSave",id,["payment":"100"]) }
        try fm.removeItem(at:blocker)
        let retained=try store.resume()!.snapshot.lines(.trust,month:month)
        precondition(retained.first?.value==3800)
        let current=revision
        let cancelled=Task.detached {
            withUnsafeCurrentTask{$0?.cancel()}
            try store.export(current,to:output)
        }
        do {try await cancelled.value;fatalError("export ignored cancellation")} catch is CancellationError {}
        print("failed publication and cancelled export OK")
        let files=dir.appendingPathComponent("sections-"+revision.sectionFolder!)
        let part=try fm.contentsOfDirectory(at:files,includingPropertiesForKeys:nil).first{$0.lastPathComponent.hasSuffix("directory.part")}!
        let bytes=try Data(contentsOf:part)
        try fm.removeItem(at:part)
        reject { _=try store.resume() }
        reject { try store.export(revision,to:output) }
        var bad=bytes
        bad[0] ^= 1
        try bad.write(to:part)
        reject { _=try store.resume() }
        reject { try store.export(revision,to:output) }
        try bytes.write(to:part)
        reject { _=try store.install(input,name:"stale",expected:UUID()) }
        let persisted=try PayrollStore.digest(output)
        let unchanged=try Data(contentsOf:pointer)
        precondition(unchanged==original && persisted==revision.digest)
        print("missing, corrupted, stale OK")
        var legacy=revision
        legacy.sections=nil;legacy.sectionFolder=nil;legacy.standaloneTrust=nil
        try fm.removeItem(at:files)
        let data=try JSONEncoder().encode(LocalHistory(current:legacy))
        try data.write(to:pointer)
        try JSONEncoder().encode(legacy).write(to:dir.appendingPathComponent("revision.json"))
        let migrated=try store.resume()!
        revision=migrated.history.current!
        precondition(revision.digest==persisted && revision.sections != nil)
        try fm.removeItem(at:dir.appendingPathComponent("records.sqlite"))
        let reopened=try store.resume()!
        precondition(reopened.rebuilt)
        revision=reopened.history.current!
        let lines=try reopened.snapshot.lines(.trust,month:month)
        precondition(lines.first?.value==3800)
        print("migration, rebuilt index OK")
        let person=try call("trust",write:false).rows.first!.commands.first!.id
        let payment="{\""+id+"\":3800,\"00000000-0000-0000-0000-0000000000d5\":3300}"
        reject { _=try call("trustPaySave",person,key:"{\""+id+"\":3801}") }
        _=try call("trustPaySave",person,key:payment)
        reject { _=try call("trustPaySave",person,key:payment) }
        let session=try store.resume()!
        let paid=try session.snapshot.lines(.trust,month:month)
        precondition(paid.first?.value==0)
        let detail=try call("trustPerson",person,write:false)
        precondition(detail.rows.count==2 && detail.rows.allSatisfy{$0.trust?.remaining==0})
        _=try call("trustPersonReport",person,write:false)
        try store.export(revision,to:output)
        func stable(_ url:URL)throws->[String:Data] {
            let archive=try Archive(url:url,accessMode:.read)
            var hashes=[String:Data]()
            for e in archive {
                precondition(!e.path.hasSuffix(".part") && e.path != "workspace.json")
                if ["manifest.json","salary-trust.plist","books/index.json","settings.json","ledger-parts.json"].contains(e.path) || e.path.hasPrefix("ledger-part-"){continue}
                var h=SHA256()
                try CheckedArchive.consume(e,from:archive,limit:e.uncompressedSize){ h.update(data:$0) }
                hashes[e.path]=Data(h.finalize())
            }
            return hashes
        }
        let identical=try stable(input)==stable(output)
        precondition(identical)
        let other=PayrollStore(root:root.appendingPathComponent("restored"))
        let incoming=try PayrollStore.Incoming(file:output,name:"restore",digest:revision.digest)
        let restored=try other.accept(incoming,expected:nil)
        let result=try restored.snapshot.lines(.trust,month:month)
        precondition(result.first?.value==0)
        print("partial, multi, excess, duplicate, person, report, restore OK")
    }
}
