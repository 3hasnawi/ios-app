using AnbarPayroll;
using System.Text.Json;
using A=SalaryDesktop.Core;
using T=SalaryDesktop.Core.SalaryTrust;

static partial class UnifiedChecks
{
    static void Parity(Action<bool,string> check){
        var root=Directory.CreateTempSubdirectory("trust-parity-");
        try{
            CashParity(root.FullName,check);
            AccountParity(root.FullName,check);
        }finally{root.Delete(true);}
    }

    static void CashParity(string root,Action<bool,string> check){
        const string m="تشرين الثاني 2026",name="محمد صالح كريم حسن";
        A.Employee Cash(string who=name,string uid="71028",string status="",int net=1000000,string method="كاش")=>
            new(m,who,"شرطي","مركز",net,null,
                JsonSerializer.SerializeToUtf8Bytes(new Dictionary<string,string>{{"طريقة الدفع",method},{"الرقم الموحد",uid}}),
                JsonSerializer.SerializeToUtf8Bytes(new {headers=new[]{"صافي الراتب","ملاحظات"},values=new[]{net.ToString(),status}}));
        A.SalaryTrustLedger Import(A.SalaryTrustLedger s,params A.Employee[] rows)=>T.AddPayrollCash(s,202611,rows);
        var first=Import(T.Empty,Cash());
        var entry=first.Entries.Single();
        var payment=new A.SalaryTrustPayment(Guid.NewGuid().ToString(),600000,"١","2027-01-10","صرف");
        var book=Guid.NewGuid().ToString();
        var original=entry with{Payments=[payment],BookIds=[book]};
        A.SalaryTrustLedger Only(A.SalaryTrustEntry record)=>first with{Entries=[record]};
        var paid=Only(original);
        var card=Cash(method:"بطاقة");
        const string renamed="محمد صالح كريم حسين";
        var pending=Import(paid,Cash(renamed));
        var held=pending.Entries.Single(T.PendingName);
        foreach(var candidate in new[]{held with{CaseStatus="وصف"},held with{Note="ملاحظة"},held}){
            var left=Import(pending with{Entries=[pending.Entries.First(e=>e.Id==original.Id),candidate]},card);
            var kept=left.Entries.SingleOrDefault(e=>e.Id==candidate.Id);
            var old=left.Entries.Single(e=>e.Id==original.Id);
            check((candidate==held ? kept==null : kept==candidate with{CashDetached=true,NameReviewIds=null,ReviewPending=false}) &&
                T.StatementRows(left,202611).Length==0 && T.Outstanding(left.Entries)==0 &&
                old.Payments.Single()==payment && old.BookIds!.Single()==book,"pending to card protects "+(candidate==held?"only protected rows":candidate.CaseStatus!=""?"status":"note"));
        }
        bool Propose(string left,string right,string uid,string other)=>
            Import(Only(original with{Name=left,CashUnifiedId=uid}),Cash(right,other)).Entries.Any(T.PendingName);
        check(!Propose(name,"حيدر علي","071028","71028") && Propose(name,"حيدر علي","٠٧١٠٢٨","071028") &&
            !Propose(name,"حيدر علي","000","٠٠"),"exact nonzero cash identifier, Arabic digits and significant leading zero");
        check(!Propose("سعد","سعد حسن","","") && !Propose("عز عز","عز عد","","") &&
            Propose("سعد حسن","سعد حسين","","") && Propose("سعد حسن","سعد حسن جابر","",""),"name suggestion needs two words and sufficient letters");
        var second=original with{Id=Guid.NewGuid().ToString(),Name="علي كريم",Payments=[payment with{Id=Guid.NewGuid().ToString()}],BookIds=null};
        var both=Import(Only(original) with{Entries=[original,second]},Cash(renamed),Cash(second.Name));
        var noNumber=Import(T.Decode(T.Encode(both)),Cash(renamed,""));
        check(noNumber.Entries.Single(T.PendingName).NameReviewIds!.Single()==original.Id,
            "missing current identifier retains first candidate without suggesting another by stale number");
        var again=Import(noNumber,Cash(renamed,"٧١-٠٢٨"));
        var row=again.Entries.Single(T.PendingName);
        check(row.NameReviewIds!.ToHashSet().SetEquals([original.Id,second.Id]) && T.Outstanding(again.Entries)==0 &&
            !Import(T.ResolveName(again,row.Id,null),Cash(renamed)).Entries.Any(T.PendingName),"repeat payroll adds second paid candidate, preserves first, respects explicit separation");
        var returning=held with{ReviewPending=false,NameReviewIds=null,CashDetached=true,Note="مؤجل"};
        var reappeared=Import(Only(original) with{Entries=[original,returning]},Cash(renamed));
        check(reappeared.Entries.Single(e=>e.Id==returning.Id).NameReviewIds?.Single()==original.Id,"returning detached unpaid cash row must be reviewed");
        var secondBook=Guid.NewGuid().ToString();
        var noted=Import(paid with{Entries=[original with{Note="أصل",CaseStatus="قديم"},returning with{BookIds=[book,secondBook]}]},Cash(renamed));
        var same=T.ResolveName(noted,returning.Id,original.Id).Entries.Single();
        var separate=T.ResolveName(noted,returning.Id,null);
        check(same.Id==original.Id && same.Note=="أصل\nمؤجل" && same.Payments.Single()==payment && same.BookIds!.SequenceEqual(new[]{book,secondBook}) && same.CaseStatus=="قديم" &&
            separate.Entries.Single(x=>x.Id==returning.Id).Note=="مؤجل" && separate.Entries.Single(x=>x.Id==original.Id).Note=="أصل",
            "explicit name correction retains both notes and original book and payment, separation keeps notes independent");
        var longNote=Import(Only(original) with{Entries=[original with{Note=new string('س',2000)},returning]},Cash(renamed));
        check(Reject(()=>T.ResolveName(longNote,returning.Id,original.Id)) && longNote.Entries.Single(T.PendingName).Note=="مؤجل",
            "reject note overflow before merging instead of truncating");
        foreach(bool? origin in new bool?[]{true,false,null}){
            var cancelled=T.CancelPayment(Only(original with{AutomaticCash=origin,BookIds=null}),entry.Id,payment.Id,"تصحيح");
            var after=Import(T.Decode(T.Encode(cancelled)),card);
            var log=after.CancelledPayments!.Single();
            check(cancelled.Entries.Single().AutomaticCash==origin && log.EntryId==entry.Id && log.Payment==payment &&
                log.CancelledOn.Length==10 && log.Reason=="تصحيح" && after.Entries.Count==(origin==true?0:1) &&
                T.Outstanding(after.Entries)==0,"cancel then card preserves origin "+(origin?.ToString()??"absent")+" and immutable history");
        }
        foreach(var keep in new[]{original,original with{BookIds=null,Note="مهم"}}){
            var detached=Import(T.CancelPayment(Only(keep),entry.Id,payment.Id,"تصحيح"),card).Entries.Single();
            check(detached.AutomaticCash==true && detached.CashDetached==true && detached.Note==keep.Note && detached.BookIds==keep.BookIds,
                "protected cancellation retains "+(keep.BookIds==null?"note":"book"));
        }
        var changedId=Import(paid,Cash(uid:"٠٧١٠٢٨",net:500000));
        check(changedId.Entries.Single().CashUnifiedId=="071028" && changedId.Entries.Single().CashDetached==true &&
            changedId.Entries.Single().Payments.Single()==payment,"new number survives overpayment review without altering the payment");
        var below=Import(paid,Cash(status:"وصف جديد",net:500000));
        var restored=T.CancelPayment(below,entry.Id,payment.Id,"إلغاء");
        check(restored.Entries.Single().CaseStatus=="وصف جديد" && T.Outstanding(restored.Entries)==500000,
            "cancel overpayment restores current cash status");
        var guarded=entry with{CaseStatus="محمي"};
        check(Import(Only(guarded),card).Entries.Single()==guarded with{CashDetached=true},"direct card transition preserves prior status");

        var work=new Store(Path.Combine(root,"ledger"),true);
        void Apply(A.Employee e)=>work.ApplyExcel(new(m,[e],[],[]),work.Active);
        Apply(Cash(status:"وصف سابق"));
        var id=T.ReadFromBackup(work.Snapshot()).Entries.Single().Id;
        var pdf=new UglyToad.PdfPig.Writer.PdfDocumentBuilder();pdf.AddPage(300,300);
        work.ArchivePdf(work.Snapshot(),"كتاب اختبار",m,null,pdf.Build(),new HashSet<string>{id});
        var linked=work.Snapshot().Books.Single().Id;
        work.PayTrustMonths(work.Snapshot(),A.PersonProfiles.Key(name),new Dictionary<string,long>{{id,600000}});
        var before=T.ReadFromBackup(work.Snapshot()).Entries.Single();
        check(before.CaseStatus=="وصف سابق" && before.CashUnifiedId=="71028","initial import has source description and identifier");
        foreach(int net in new[]{800000,500000}){
            Apply(Cash(uid:"",net:net));
            var zip=Path.Combine(root,net+".zip");work.ExportBackup(zip);
            var copy=new Store(Path.Combine(root,"copy"+net),true);copy.Import(zip);
            var opened=new Store(copy.Root,true);var snapshot=opened.Snapshot();
            var ledger=T.ReadFromBackup(snapshot);var actual=ledger.Entries.Single();var list=T.StatementRows(ledger,202611).Single();
            check(actual.Id==id && actual.CaseStatus=="" && actual.CashUnifiedId=="71028" && list.CashUnifiedId==null && list.Id==id &&
                list.Amount==net && actual.Payments.Single()==before.Payments.Single() && Guid.Parse(actual.BookIds!.Single())==linked &&
                snapshot.Books.Single().Id==linked && T.Outstanding(ledger.Entries)==Math.Max(0,net-600000) && (actual.CashDetached==true)==(net<600000),
                "ZIP ledger vs cash list, partial payment, status, identifier and book "+net);
            var annual=opened.TrustStatement(snapshot,2026);var monthly=opened.TrustStatement(snapshot,2026,11);
            using var excel=new ClosedXML.Excel.XLWorkbook(new MemoryStream(annual.Excel()));
            check(annual.Sheets[10].Sheet.Amounts.Single()==net && monthly.Sheets.Single().Sheet.Amounts.Single()==net &&
                excel.Worksheet(11).Cell(4,4).GetDouble()==net,"saved monthly and annual statements and Excel "+net);
        }
        var beforeCancel=work.Snapshot();
        var movement=before.Payments.Single();
        var current=T.ReadFromBackup(beforeCancel);
        var edited=current with{Entries=[current.Entries.Single() with{Payments=[movement with{Note="تغيّر وصف الحركة"}]}]};
        var settings=beforeCancel.SettingsPlists.ToDictionary();
        settings[T.SettingsKey]=T.Plist(edited);
        var replacement=beforeCancel with{SettingsPlists=settings};
        check(Store.CompareInventory(beforeCancel,replacement).Any(x=>x.Section=="حركات الصرف"),
            "restore review detects changed payment details with identical totals");
        work.CancelTrustPayment(beforeCancel,id,movement.Id,"تصحيح الصرف");
        var logStamp=work.WorkspaceStamp;
        check(Reject(()=>work.CancelTrustPayment(beforeCancel,id,movement.Id,"تكرار")) && work.WorkspaceStamp==logStamp &&
            Store.CompareInventory(work.Snapshot(),beforeCancel).Any(x=>x.Detail.Contains("سيعود")),
            "stale cancellation cannot repeat and restoring old paid ledger warns about resurrection");
        work.UpdateTrustBook(work.Snapshot(),new HashSet<string>{id},linked,unlink:true);
        Apply(card);
        var returnCopy=new Store(Path.Combine(root,"cancelled-only"),true);
        returnCopy.Import(work.Archive);
        var empty=T.ReadFromBackup(new Store(returnCopy.Root,true).Snapshot());
        check(empty.Entries.Count==0 && empty.CashMonths!.Single().Rows.Length==0 &&
            empty.CancelledPayments!.Single() is {Reason:"تصحيح الصرف"} cancelledOnly &&
            cancelledOnly.EntryId==id && cancelledOnly.Payment==movement && cancelledOnly.CancelledOn.Length==10 &&
            work.ReadBook(work.Books().Single()).SequenceEqual(returnCopy.ReadBook(returnCopy.Books().Single())),
            "ZIP keeps cancellation history and archived PDF after last clean automatic trust leaves cash");
        var withNote=Import(Only(original with{Note="لا تُحذف",CaseStatus="سابق"}),Cash(uid:"",net:800000)).Entries.Single();
        check(withNote.CaseStatus=="" && withNote.Note=="لا تُحذف" && withNote.Id==entry.Id && withNote.Payments.Single()==payment,
            "blank imported description never clears a manual note");
    }

    static void AccountParity(string root,Action<bool,string> check){
        const string month="كانون الأول 2026";
        A.ExecutionAccount old=new("جهة اختبار",AccountingTests.Iban("RAFB",50),"مصرف الرافدين / فرع الأنبار","RAFBIQBA111",null);
        var individual=old with{Iban=AccountingTests.Iban("RAFB",51)};
        var group=old with{Iban=AccountingTests.Iban("RAFB",52),Branch="مصرف الرافدين / فرع تجريبي"};
        var other=new A.ExecutionAccount(old.Entity,AccountingTests.Iban("RDBA",53),"مصرف الرشيد","RDBAIQBA111",null);
        var payer=AccountingTests.Iban("RAFB",77);
        Store Create(string folder,A.ExecutionAccount account){
            var store=new Store(Path.Combine(root,folder),true);
            store.ApplyExcel(new(month,[],[new(month,"منتسب",account.Entity,3000,"","شرطي")],[]),null);
            store.SaveAccounts(store.Snapshot(month),"الدافع",payer,[account]);
            return store;
        }
        var work=Create("builtin",old);
        var source=work.Snapshot(month);
        var plan=A.TransferPreparation.Prepare(source,month);
        work.LinkIndividual(source,"housing",plan.Entries.Single(),plan.Entries);
        var template=new A.LetterTemplate{Title="صندوق الإسكان",Body=A.IndividualLetterBody.Default("housing")};
        void Customize(string number)=>work.SaveLetterTemplate(work.Snapshot(month),"housing",template,
            account:new(number,old.Entity,old.Iban[^15..],old.Iban[^15..]));
        Customize(group.Iban[^15..]);
        var before=work.Snapshot(month);
        var stamp=work.WorkspaceStamp;
        string error="";
        try{work.SaveAccountEdits(before,[new(null,other with{Entity="جهة إضافية"}),new(old,individual)]);}
        catch(InvalidDataException e){error=e.Message;}
        var after=new Store(work.Root,true).Snapshot(month);
        check(error.Contains("الإسكان") && work.WorkspaceStamp==stamp && after.Accounts.Single()==old &&
            A.IndividualLetterLinks.Read(after)["housing"].Iban==old.Iban &&
            A.IndividualAccountCustomization.Read(after,"housing")!.Value==group.Iban[^15..],"mismatched custom account blocks whole batch before changing link and names book");
        Customize(old.Iban);
        check(Reject(()=>work.SaveDirectoryAccount(work.Snapshot(month),old,individual)) && work.Snapshot().Accounts.Single()==old,
            "individual local account cannot silently accept a full IBAN in the wrong field");
        Customize(old.Iban[^15..]);
        work.SaveDirectoryAccount(work.Snapshot(month),old,individual);
        var reopened=new Store(work.Root,true).Snapshot(month);
        var account=A.IndividualAccountCustomization.Read(reopened,"housing")!;
        check(account.Value==individual.Iban[^15..] && account.Original==account.Value && account.Reference==old.Iban[^15..] &&
            A.IndividualLetterLinks.Read(reopened)["housing"].Iban==individual.Iban && A.TransferPreparation.Payer(reopened).Iban==payer,
            "matching local account updates book and link together and retains payer and reference");
        foreach(bool grouped in new[]{false,true}){
            var initial=grouped?group:old;
            var next=grouped?other:individual;
            var store=Create("template"+grouped,initial);
            var s=store.Snapshot(month);
            var current=A.TransferPreparation.Prepare(s,month).Entries.Single();
            var t=new A.LetterTemplate{Title="قالب قديم",Body=A.LetterTemplate.LinkedBody,Account=initial.Iban,Recipient="عنوان يدوي",
                TransferLink=new(initial.Entity,initial.Branch,current.Id),Attachments="مرفق",FirstSigner="توقيع"};
            var unrelated=t with{Id=Guid.NewGuid(),Title="للمراجعة فقط",Account=AccountingTests.Iban("RAFB",66)};
            store.SaveLetterTemplate(s,null,t);
            store.SaveLetterTemplate(store.Snapshot(month),null,unrelated);
            var pdf=new UglyToad.PdfPig.Writer.PdfDocumentBuilder();pdf.AddPage(300,300);
            store.ArchivePdf(store.Snapshot(),"أرشيف",month,null,pdf.Build());
            var approval=new MonthlyApproval(Guid.NewGuid(),202612,month,1,null,3000,[],[],"الدافع",payer,[],A.MobileTaxLedger.FromFood(202612,0),
                [new("كشف","pdf",pdf.Build()),new("تنفيذ","csv",[1,2,3])]);
            store.PersistApproval(store.Snapshot(),approval,false);
            s=store.Snapshot(month);
            var prior=Store.LetterLibrary(s).Single(x=>x.Id==unrelated.Id);
            var preview=Store.AccountReview(s,[new(initial,next)]);
            check(preview.Contains(unrelated.Title) && preview.Contains("مراجعة") && preview.Contains(t.Title),
                "preview lists custom account for review "+grouped);
            store.SaveDirectoryAccount(s,initial,next);
            var back=new Store(Path.Combine(root,"imported"+grouped),true);back.Import(store.Archive);
            var opened=back.Snapshot(month);
            var saved=Store.LetterLibrary(opened).Single(x=>x.Id==t.Id);
            var entries=A.TransferPreparation.Prepare(opened,month).Entries;
            check(saved.TransferLink!.IndividualOnly==(grouped?true:(bool?)null) && saved.Account==next.Iban &&
                Store.LinkedBooks(opened,entries.Single(),entries).Count==1 &&
                JsonSerializer.Serialize(Store.LetterLibrary(opened).Single(x=>x.Id==prior.Id))==JsonSerializer.Serialize(prior),
                "template migration and single coverage after ZIP "+grouped);
            check(A.TransferPreparation.Payer(opened).Iban==payer && opened.Books.SequenceEqual(s.Books) &&
                store.ReadBook(store.Books().Single()).SequenceEqual(back.ReadBook(back.Books().Single())) &&
                JsonSerializer.Serialize(MonthlyApproval.Read(opened))==JsonSerializer.Serialize(MonthlyApproval.Read(s)),
                "archive, approved PDF/CSV and payer unchanged "+grouped);
            if(grouped){
                back.SaveDirectoryAccount(opened,next,old);
                var returned=new Store(back.Root,true).Snapshot(month);
                var rows=A.TransferPreparation.Prepare(returned,month).Entries;
                check(Store.LetterLibrary(returned).Single(x=>x.Id==t.Id).TransferLink!.IndividualOnly==true &&
                    Store.LinkedBooks(returned,rows.Single(),rows).Single().Id==t.Id.ToString(),"return to individual retains marker and one original template");
            }
        }
    }
}
