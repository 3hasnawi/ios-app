// Compile with the macOS reader, book services and the embedded MacLedger.
// Pass the v17.zip fixture produced by variants.py. Never open a live library.
import Foundation
@main enum BookChecks {
 static func main() {
  setbuf(stdout,nil)
  do{try run()}catch{print("FAIL",error.localizedDescription);exit(1)}
 }
 static func run()throws {
  let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer{try? FileManager.default.removeItem(at:root)}
  let fixture=URL(fileURLWithPath:CommandLine.arguments[1])
  let db=PayrollStore(root:root)
  let start=try db.install(fixture,name:"Test",expected:nil)
  func revision() throws ->LocalRevision{try db.history().current!}
  func session()throws->LetterSession{try LetterSession(month:month,revision:revision(),store:db)}
  let month="تشرين الثاني 2026"
  func timed<T>(_ label:String,_ f:()throws->T)throws->T{
   let t=Date();let v=try f();print(label,Date().timeIntervalSince(t));return v
  }
  let work=try session()
  let library=try timed("list"){try work.list()}
  var book=library.blank
  book.id=UUID();book.title="تجربة آلية";book.body="الرجاء الاطلاع";book.subject="تجربة";book.recipient="قسم الحسابات"
  let pdf=try work.preview(book,kind:"custom")
  guard pdf.starts(with:Data("%PDF".utf8)) else{throw StoreProblem.damaged}
  let count=library.custom.count
  for i in 0...2 {
   if i==1 {book.title="اختبار التعديل"}
   let editor=try session()
   let next=try timed("template \(i)"){try editor.commit(book,kind:"custom",delete:i==2)}
   let rows=try next.snapshot.lines(.custom,month:"")
   guard rows.count==count+(i==2 ? 0:1),rows.contains(where:{$0.first==book.title}) == (i != 2) else{throw StoreProblem.damaged}
   if i==0 {
    do {_=try work.commit(book,kind:"custom");throw CancellationError()}catch is StoreProblem {print("PASS stale")}
   }
  }
  var a=book, b=book
  a.id=UUID(); b.id=UUID(); a.title="أول"; b.title="ثاني"
  _=try session().commit(a,kind:"custom")
  _=try session().commit(b,kind:"custom")
  let simultaneous=try session()
  let startBooks=try simultaneous.list().custom
  let first=startBooks.first{$0.id==a.id}!,second=startBooks.first{$0.id==b.id}!
  a.title="أول بعد التعديل"; b.title="ثاني بعد التعديل"
  _=try simultaneous.commit(a,kind:"custom",original:first)
  _=try simultaneous.commit(b,kind:"custom",original:second)
  do { _=try simultaneous.commit(first,kind:"custom",original:first); throw CancellationError() } catch is StoreProblem {}
  let both=try session().list().custom
  guard both.contains(where:{$0.title==a.title}),both.contains(where:{$0.title==b.title}) else{throw StoreProblem.damaged}
  _=try session().commit(a,kind:"custom",delete:true)
  _=try session().commit(b,kind:"custom",delete:true)
  print("PASS simultaneous independent edits and rejection of stale edit")
  do { _=try simultaneous.commit(first,kind:"custom",original:first);throw CancellationError() } catch is StoreProblem {}
  // Same titles do not imply identity. A changed profile, however, must block a stale save.
  var linked=book, peer=book
  linked.id=UUID();peer.id=UUID()
  linked.transferLink = .init(entity:"جهة تجريبية",branch:"فرع",entryId:nil)
  linked.account="123456789012345"
  let creation=try session()
  _=try creation.commit(linked,kind:"custom")
  _=try creation.commit(peer,kind:"custom")
  let editing=try session()
  let baseline=try editing.list().custom
  guard let original=baseline.first(where:{$0.id==linked.id}) else{throw StoreProblem.damaged}
  peer.footer="تعديل مستقل"
  _=try session().commit(peer,kind:"custom")
  linked.footer="نسخة للمستفيد"
  _=try editing.commit(linked,kind:"custom",original:original)
  let cached=try session()
  try cached.stageLinkedLibrary()
  let updated=try session().list().custom
  guard let linkedCurrent=updated.first(where:{$0.id==linked.id}),linkedCurrent.footer==linked.footer,
        updated.contains(where:{$0.id==peer.id && $0.footer==peer.footer}) else{throw StoreProblem.damaged}
  var shared=linkedCurrent;shared.id=UUID();shared.footer="إعداد أحدث"
  _=try session().commit(shared,kind:"custom")
  do {_=try cached.commit(linkedCurrent,kind:"custom",original:linkedCurrent);throw CancellationError()}
  catch let error as StoreProblem {guard error.localizedDescription.contains("المستفيد") else{throw error}}
  for item in [peer,linked,shared] {_=try session().commit(item,kind:"custom",delete:true)}
  print("PASS identical titles, stale deletion and beneficiary conflict")
  let reloaded=try session().list()
  guard reloaded.custom.count==count else{throw StoreProblem.damaged}
  func index()throws->ArchiveIndex {try ArchiveIndex(db.archive(revision().id))}
  let prior=try index().books.count
  var id=UUID()
  for act in ["create","edit","delete"] {
   let title="QA-"+act
   let job=ArchiveWrite(revision:try revision(),action:act,id:id,title:title,month:month,entity:"",number:"",data:act=="create" ? pdf:nil)
   let next=try timed(act){try job.run(store:db)}
   let idx=try index()
   let rows=try next.snapshot.lines(.archive,month:month)
   guard idx.books.count==prior+(act=="delete" ? 0:1) else{throw StoreProblem.damaged}
   if act != "delete" {
    guard let item=idx.books.first(where:{$0.title==title}),try idx.read(item)==pdf,rows.contains(where:{$0.first==title}) else{throw StoreProblem.damaged}
    id=item.id
   }else{guard !idx.books.contains(where:{$0.id==id}),!rows.contains(where:{$0.first=="QA-edit"}) else{throw StoreProblem.damaged}}
  }
  let builtIn=try session().open("cash_salary")
  var draft=builtIn.draft
  draft.subject="تجربة تعديل القالب";draft.firstSigner="المحاسب\nتجربة\nقسم الحسابات"
  _=try session().commit(draft,kind:builtIn.kind)
  guard try session().open(builtIn.kind).draft.subject==draft.subject else{throw StoreProblem.damaged}
  // Reuse the form supplied with the monthly statement. No second payroll read.
  let current=try revision()
  let bank=try BankScreen.read(month,current,store:db,kind:"bankMonthly")
  guard let settings=bank.settings,let save=settings.actions.first(where:{$0.op=="bankSettingsSave"}) else{throw StoreProblem.damaged}
  var fields=Dictionary(uniqueKeysWithValues:settings.fields.map{($0.key,$0.value)})
  fields["sign1"]="الأول";fields["sign2"]="الثاني";fields["sign3"]="الثالث";fields["reward"]="456"
  let call=FinanceCall(revision:current,month:month,page:"bank",command:save,fields:fields)
  _=try timed("bank settings"){try call.run(store:db)}
  let edited=try revision()
  guard edited.id != current.id,try session().open("rafidain_group").draft.thirdSigner=="الثالث" else{throw StoreProblem.damaged}
  for period in [month,"شباط 2025"] {
   let panel=try BankScreen.read(period,edited,store:db,kind:"bankMonthly")
   let values=Dictionary(uniqueKeysWithValues:(panel.settings?.fields ?? []).map{($0.key,$0.value)})
   guard values["sign1"]=="الأول",values["reward"]==(period==month ? "456":nil) else{throw StoreProblem.damaged}
  }
  do{_=try call.run(store:db);throw CancellationError()}catch is StoreProblem{}
  print("PASS shared committee, monthly amounts and stale settings")
  let last=try db.resume()!
  guard !last.rebuilt && last.snapshot.months==start.snapshot.months else{throw StoreProblem.damaged}
  let saved=try revision()
  let url=db.archive(saved.id)
  let full=try PayrollSnapshot.open(url)
  for month in full.months {
   for page in [Desk.salary,.deduction,.custom,.archive,.bank,.refunds] {
    let expected=try full.report(page,month:month,compare:"",query:"")
    let actual=try last.snapshot.report(page,month:month,compare:"",query:"")
    guard actual.map(\.first)==expected.map(\.first),actual.map(\.value)==expected.map(\.value) else{throw StoreProblem.damaged}
   }
  }
  let broken=root.appendingPathComponent("broken.zip")
  try FileManager.default.copyItem(at:url,to:broken)
  try Data("invalid".utf8).write(to:broken.appendingPathExtension("sha256"))
  do {_=try db.install(broken,name:"invalid",expected:saved.id,bookPage:.archive);throw CancellationError()}
  catch is StoreProblem {}
  guard try revision()==saved else{throw StoreProblem.damaged}
  print("PASS incremental books, full reimport and rejected damaged receipt")
 }
}
