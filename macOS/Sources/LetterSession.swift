import Foundation

struct LetterDraft:Codable,Identifiable,Equatable,Sendable {
    struct Link:Codable,Equatable,Sendable {let entity,branch:String;let entryId:String?}
    var id:UUID
    var title,header,number,recipient,subject,body,firstSigner,secondSigner,thirdSigner,footer,source,sourceName,account:String
    // Transient editor intent. It never becomes part of the saved template.
    var useBankCommittee:Bool?=nil
    var treasuryItems:[String]?
    var bodyAlignment,bodyKashida,bodySpacing:String?
    var bodyBold:Bool?
    var signatureVerticalOffset,signatureHorizontalOffset:Int?
    var openingText,closingText:String?
    var transferLink:Link?
    var attachments,foodContractReference,bodyMonth,outgoingDate,committeeDate,outgoingMonth:String?
    var fontSizes:[String:Int]?
    static let opening="تحية طيبة .."
    static let closing="للتفضل بالاطلاع وإجراء اللازم وإعلامنا... مع التقدير."
    // Only explicit issue-month phrases qualify. Bare dates may be historical.
    struct MonthSlot {
        let range:Range<String.Index>
        let replacement:String
        let label:String
    }
    private static let monthPattern = try! NSRegularExpression(pattern:
        #"(?<![\p{L}\p{N}])(?:لـ*|عـ*ن\s+)(?:اـ*لـ*)?شـ*هـ*ر\s*[:：]?\s*[\(（]?\s*((?:كانون|تشرين)\s+(?:ال[أا]ول|الثاني)|شباط|[آا]ذار|نيسان|[أا]يار|حزيران|تموز|[آا]ب|[أا]يلول|يناير|فبراير|مارس|[أا]بريل|مايو|يونيو|يوليو|[أا]غسطس|سبتمبر|[أا]كتوبر|نوفمبر|ديسمبر)(\s*[/\-]\s*|\s+)(\p{Nd}{4})(?![\p{L}\p{N}])(?!\s*[\)）]?\s*(?:لغاية|حتى|[إا]لى|[-–]))"#)
    var monthSlots:[MonthSlot] {
        guard !body.contains("{{الشهر}}"),!body.contains("{{السنة}}") else{return []}
        return Self.monthPattern.matches(in:body,range:NSRange(body.startIndex...,in:body)).compactMap {match in
            guard let m=Range(match.range(at:1),in:body),let y=Range(match.range(at:3),in:body),
                  let year=Int(ArabicText.latinDigits(String(body[y]))),(1900...2200).contains(year) else{return nil}
            let span=m.lowerBound..<y.upperBound
            return MonthSlot(range:span,replacement:"{{الشهر}}"+body[m.upperBound..<y.lowerBound]+"{{السنة}}",label:String(body[span]))
        }
    }
    mutating func bindMonth(at index:Int){
        let slots=monthSlots
        guard slots.indices.contains(index) else{return}
        let slot=slots[index]
        body.replaceSubrange(slot.range,with:slot.replacement)
    }
    mutating func editBodyMonth(_ newValue:String,custom:Bool){
        let old=bodyMonth
        bodyMonth=newValue
        let text=newValue.trimmingCharacters(in:.whitespacesAndNewlines)
        let period=PayrollSnapshot.period(text)
        guard custom,old != newValue,monthSlots.count==1,
              (period/100>=1900 && (1...12).contains(period%100)) || (text.isEmpty && old?.isEmpty==false) else{return}
        bindMonth(at:0)
    }
    var cleaned:Self {
        var t=self
        for key in [\Self.title,\.header,\.number,\.recipient,\.subject,\.body,\.firstSigner,\.secondSigner,\.thirdSigner,\.footer,\.account] {
            var trim = CharacterSet.whitespacesAndNewlines
            if key == \Self.body { trim.remove(charactersIn:"\u{2028}") }
            t[keyPath:key]=t[keyPath:key].replacingOccurrences(of:"\r\n",with:"\n").trimmingCharacters(in:trim)
        }
        for key in [\Self.openingText,\.closingText,\.bodyMonth,\.outgoingDate,\.committeeDate,\.attachments,\.foodContractReference] {
            t[keyPath:key]=t[keyPath:key]?.trimmingCharacters(in:.whitespacesAndNewlines)
        }
        t.bodyBold=t.bodyBold ?? false
        t.bodySpacing=t.bodySpacing ?? "medium"
        if t.openingText==Self.opening {t.openingText=nil}
        if t.closingText==Self.closing {t.closingText=nil}
        if t.committeeDate=="" {t.committeeDate=nil}
        if let date=t.outgoingDate {
            let simple=(1...2).contains(date.count) && date.allSatisfy(\.isNumber)
            t.outgoingMonth=simple ? date:nil
            if simple || date.isEmpty {t.outgoingDate=nil}
        }
        return t
    }
}
struct LetterLibrary:Decodable,Sendable {
    struct Builtin:Decodable,Sendable {let kind,label:String;let template:LetterDraft}
    struct Account:Decodable,Sendable {let label,number:String}
    let custom:[LetterDraft],builtin:[Builtin],accounts:[Account],blank:LetterDraft
}
struct LetterSelection:Identifiable,Sendable {
    let id=UUID()
    let draft:LetterDraft
    var isNewDraft=false
    var kind="custom"
    var accountEnabled=true
    var refundCommittee:[String]?=nil
}
final class LetterSession:Sendable {
    struct Opened:Decodable {let template:LetterDraft;let accountEnabled:Bool;let committee:[String]?}
    struct Request:Encodable {
        var operation="letters"
        let month,action,kind:String
        let template:LetterDraft?
        let bookDigest:String?
    }
    let month:String
    let revision:LocalRevision?
    private let refund:FinanceCommand?
    private let copy:ScratchSpace
    private let store:PayrollStore
    private let lock=NSLock()
    init(month:String,revision:LocalRevision?,store:PayrollStore = .standard,refund:FinanceCommand?=nil)throws {
        self.refund=refund
        self.month=month
        self.revision=revision
        self.store=store
        copy=try ScratchSpace(.ledger, revision: revision?.id)
    }
    // Unlinked cards stage on first use. Linked cards also stage on a cache hit
    // under the session lock, including after returning from a different page.
    private func stage(_ root:URL)throws {
        let url=root.appendingPathComponent("base.zip")
        if FileManager.default.fileExists(atPath:root.appendingPathComponent("scratch/current").path) {return}
        if FileManager.default.fileExists(atPath:url.path) {return}
        try? FileManager.default.removeItem(at:url.appendingPathExtension("hashes"))
        let pending=root.appendingPathComponent("staging.zip")
        defer { try? FileManager.default.removeItem(at:pending) }
        if let revision {try store.bookCopy(revision,to:pending)}
        else if let demo=Bundle.main.url(forResource:"valid",withExtension:"zip"){try FileManager.default.copyItem(at:demo,to:pending)}
        else {throw StoreProblem.damaged}
        try FileManager.default.moveItem(at:pending,to:url)
        try? FileManager.default.moveItem(at:pending.appendingPathExtension("hashes"),to:url.appendingPathExtension("hashes"))
    }
    // A cached list normally has no snapshot. Keep the original beneficiary
    // settings available even after another editor replaces the live archive.
    func stageLinkedLibrary() throws {
        lock.lock()
        defer { lock.unlock() }
        try stage(copy.root)
    }
    private func call(_ action:String,kind:String="custom",draft:LetterDraft?=nil)throws->Data {
        lock.lock()
        defer {lock.unlock()}
        try Task.checkCancellation()
        let root=copy.root
        var request=Request(month:month,action:action,kind:kind,template:draft?.cleaned,bookDigest:revision?.bookDigest)
        if action=="preview",let draft=request.template,
           kind != "custom" || (draft.transferLink==nil && ["manual","none"].contains(draft.source)){
            request.operation="letterLayout"
        }else{
            try stage(root)
        }
        try JSONEncoder().encode(request).write(to:root.appendingPathComponent("request.json"),options:.atomic)
        let result=root.appendingPathComponent("result.json")
        if FileManager.default.fileExists(atPath:result.path){try FileManager.default.removeItem(at:result)}
        let data=try MonthEngine.execute(root)
        if action=="preview" {return try Data(contentsOf:root.appendingPathComponent("letter.pdf"))}
        return data
    }
    func list()throws->LetterLibrary { try JSONDecoder().decode(LetterLibrary.self,from:call("list")) }
    func open(_ kind:String)throws->LetterSelection {
        let opened=try JSONDecoder().decode(Opened.self,from:call("open",kind:kind))
        return LetterSelection(draft:opened.template,kind:kind,accountEnabled:opened.accountEnabled,refundCommittee:opened.committee)
    }
    private func refundCall(_ draft:LetterDraft,save:Bool)throws->FinanceCall.Reply {
        guard let refund else {throw StoreProblem.damaged}
        let json=String(decoding:try JSONEncoder().encode(draft.cleaned),as:UTF8.self)
        let command=FinanceCommand(save ? "refundTemplateSave":"refundLetter",id:refund.id,key:refund.key)
        return try FinanceCall(revision:revision,month:month,page:Desk.refunds.rawValue,command:command,
                               fields:["refundTemplate":json]).run(store:store)
    }
    func preview(_ draft:LetterDraft,kind:String)throws->Data {
        if kind=="refund" {
            guard let data=try refundCall(draft,save:false).data else{throw StoreProblem.damaged}
            return data
        }
        return try call("preview",kind:kind,draft:draft)
    }
    private struct ProfileReply:Decodable,Equatable {
        struct Profile:Decodable,Equatable { let attachments,copies:String }
        let profile:Profile?
    }
    private func profile(_ draft:LetterDraft)throws->ProfileReply {
        try JSONDecoder().decode(ProfileReply.self,from:call("draftProfile",draft:draft))
    }
    func commit(_ draft:LetterDraft,kind:String,delete:Bool=false,original:LetterDraft?=nil)throws->LocalSession {
        guard let revision else {throw StoreProblem("افتح نسخة محفوظة أولاً. بيانات التجربة للمعاينة.")}
        if kind=="refund" {
            guard !delete,let next=try refundCall(draft,save:true).session else{throw StoreProblem.damaged}
            return next
        }
        // Isolate writes from cancelled previews and from retries after a failed install.
        guard let current = try store.history().current else { throw StoreProblem.busy }
        let transaction=try LetterSession(month:month,revision:current,store:store)
        if current != revision {
            guard kind == "custom" else {throw StoreProblem.busy}
            let latest = try transaction.list().custom.first { $0.id == draft.id }
            guard latest == original, original == nil || original?.id == draft.id else {
                throw StoreProblem(latest == nil ? "حُذفت المسودة من مكان آخر. يمكنك نسخ نصك قبل الإغلاق." :
                    "تغيّرت المسودة من مكان آخر. انسخ تعديلاتك وراجع النسخة الأحدث.")
            }
            // Compare the shared profile at the destination key, including a newly chosen account.
            if !delete, draft.transferLink != nil {
                guard try profile(draft) == transaction.profile(draft) else {
                    throw StoreProblem("تغيّرت إعدادات المستفيد. انسخ تعديلاتك وراجع المسودة قبل الحفظ.")
                }
            }
        }
        return try store.editBook(transaction.copy.url,name:"قوالب الكتب · "+month,revision:current,page:.custom){
            _=try transaction.call(delete ? "delete":"save",kind:kind,draft:draft)
        }
    }
}
func letterTask<T:Sendable>(_ work:@escaping @Sendable () throws->T)async throws->T {
    let task=Task.detached(priority:.userInitiated,operation:work)
    return try await withTaskCancellationHandler {try await task.value} onCancel:{task.cancel()}
}
