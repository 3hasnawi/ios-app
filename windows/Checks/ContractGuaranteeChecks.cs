using System.Text.Json;
using AnbarPayroll;
using A=SalaryDesktop.Core;

internal static class ContractGuaranteeChecks
{
    static void CheckSegmentedEdits(Store source,string month,A.LetterTemplate draft)
    {
        var root=Directory.CreateTempSubdirectory("segmented-edit-");
        try{
            var store=new Store(root.FullName);
            store.Import(source.Archive);
            var bank=new A.BankManualAmounts(100,200,300);
            var iban=AccountingTests.Iban("TEST",1);
            var committee=new A.GroupLetterSettingsReader.Committee("الأول","الثاني","الثالث");
            store.SaveBankStatementSettings(store.Snapshot(),month,bank,"جهة تجريبية",iban,committee);
            var saved=store.Snapshot();
            if(A.TransferPreparation.Payer(saved).Iban!=iban || A.BankStatementCalculator.Manual(saved,month)!=bank ||
               A.GroupLetterSettingsReader.BankCommittee(saved)!=committee)throw new Exception("Bank settings not retained");
            var builtin=draft with{Body=A.GroupLetterPdf.DefaultBodyTemplate,FirstSigner="اسم تجريبي"};
            saved=store.SaveLetterTemplate(saved,"rafidain_group",builtin);
            if(A.GroupLetterSettingsReader.Read(saved,"rafidain_group").Template?.Id!=builtin.Id)
                throw new Exception("Built-in letter not retained");
            var bankView=store.BankSnapshot();
            if(A.TransferPreparation.Account(bankView)!=A.TransferPreparation.Account(saved) ||
               !bankView.Months.Any(m=>m.Name==month))throw new Exception("Missing bank account or months");
            var day=new DateOnly(2026,10,1);
            var period=new A.BankPeriod(Guid.NewGuid(),"تشرين الأول 2026",day,day.AddDays(30),0,"أ","ب",null,null,[]);
            store.SaveBank(bankView,[period]);
            period=period with{Movements=[new A.BankMovement(Guid.NewGuid(),day,"حركة تجريبية",1000,A.MovementDirection.Credit)]};
            store.SaveBank(store.BankSnapshot(),[period]);
            var original=saved;
            saved=store.Snapshot();
            if(original.SettingsPlists.Any(kv=>!saved.SettingsPlists[kv.Key].SequenceEqual(kv.Value)) ||
               A.BankReconciliation.ReadFromBackup(saved).Single().Movements.Single().Amount!=1000)
                throw new Exception("Reconciliation changed unrelated segmented data");
            var revision=store.Active!;
            using(var lease=File.Open(Path.Combine(store.Root,"import.lock"),FileMode.Open,FileAccess.ReadWrite,FileShare.None)){
                try{store.SaveLetterTemplate(saved,null,draft);throw new Exception("Concurrent write accepted");}
                catch(IOException){}
            }
            if(store.Active!=revision || Store.LetterLibrary(store.Snapshot()).Count!=0)throw new Exception("Failed save changed active data");
            // Simulate the old broken writer, including a matching local file checksum.
            using(var zip=System.IO.Compression.ZipFile.Open(store.Archive,System.IO.Compression.ZipArchiveMode.Update))
                zip.Entries.First(e=>e.FullName.StartsWith("ledger-part-",StringComparison.Ordinal)).Delete();
            using(var file=File.OpenRead(store.Archive))
                File.WriteAllText(Path.Combine(revision,"archive.sha256"),Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(file)));
            try{store.BankSnapshot();throw new Exception("Bank view accepted missing ledger part");}
            catch(InvalidDataException){}
            try{store.SaveBank(saved,[period]);throw new Exception("Bank save accepted missing ledger part");}
            catch(InvalidDataException){}
            try{store.SaveLetterTemplate(saved,null,draft);throw new Exception("Incomplete ledger accepted");}
            catch(InvalidDataException){}
            if(store.Active!=revision || Directory.GetDirectories(store.Root).Length!=1)throw new Exception("Damaged revision committed");
            Console.WriteLine("PASS segmented bank settings, built-in letter, blocked writes and missing ledger part before commit");
        }finally{root.Delete(true);}
    }

    public static void Run()
    {
        const string month="تشرين الأول 2026";
        var items=JsonSerializer.SerializeToUtf8Bytes(new Dictionary<string,int>{{"الاسمي",10001},{"توقيفات تقاعدية",200}});
        var person=new A.Employee(month,"اسم اختباري","عقود","",0,items,TrustCashChecks.Card,null);
        var source=new A.BackupSnapshot("","",1,[new(month,4,0)],
            [person,person,person with {Rank="عقد"},person with {Month="آب 2026"}],[],0,[],[],new Dictionary<string,byte[]>());
        var report=WorkReports.ContractGuarantee(source,month);
        var rows=report.Sheets.Single().Rows;
        void Check(bool passed){if(!passed)throw new InvalidDataException("Contract guarantee reconciliation failed");}
        foreach(var (nominal,expected) in new[]{(1125m,135m),(1126m,136m),(0m,0m),(1000000m,120000m)}){
            var figures=A.BankStatementCalculator.Calculate(source,month) with{ContractNominal=nominal,ContractRetirement=50};
            Check(figures.ContractNominalShare==expected && figures.ContractContribution==expected+50);
        }
        A.Employee Member(string name,int nominal)=>person with{Name=name,Net=500,
            Items=JsonSerializer.SerializeToUtf8Bytes(new Dictionary<string,int>{{"الاسمي",nominal},{"توقيفات تقاعدية",25}})};
        foreach(var (second,expected) in new[]{(124,135m),(125,136m)}){
            var two=source with{Employees=[Member("الأول",1001),Member("الثاني",second)],Months=[new(month,2,0)]};
            var (summary,people)=A.BankStatementCalculator.ContractList(two,month);
            var letter=A.IndividualLetterPreparation.PayrollFigures("contracts",summary);
            Check(people.Count==2 && people.Sum(p=>p.Share)==(1001+second)*.12m && summary.ContractNominalShare==expected &&
                summary.ContractRetirement==50 && summary.BankTotal==1050+expected &&
                letter.Total==expected+50 && A.MonthlyBankReport.Sheet(two,summary).Amounts!.Last()==summary.BankTotal);
        }
        var salaryCase=new A.BankStatementCalculator.ContributionRow("عقود","اسم واحد","",500002m,25000m);
        var salaryDraft=ContractSettlement.Edit([salaryCase],null,85000m,null,null);
        var salaryApproval=salaryDraft.Accept(month,[salaryCase],salaryDraft.Suggest(month,[salaryCase])!);
        var priorVersion=salaryApproval with {ApprovedRows=salaryApproval.ApprovedRows!.Select(p=>p with {Nominal=null}).ToList()};
        Check(WorkReports.ArchivedContractList(source,month,priorVersion).Sheets.Single().Rows[0][3] is 500002m);
        const string historical="أيلول ٢٠٢٦";
        var high=new A.BankStatementCalculator.ContributionRow("عقود","ب","س",1000,100);
        var low=high with {Name="أ",Retirement=50};
        var pair=new[]{low,high};
        foreach(var delta in new[]{-.24m,.24m,-200m}){
            var draft=ContractSettlement.Edit(pair,null,390+delta,null,null);
            var offer=draft.Suggest(historical,pair)!;
            var first=offer.Lines[0];
            Check(first.Person==low && first.Before==170 && first.After==Math.Max(50m,170+delta));
            Check(draft.Suggest("تشرين الأول ٢٠٢٦",pair)!.Lines.SequenceEqual(offer.Lines) && draft.Suggest("تشرين الثاني ٢٠٢٦",pair)!.Lines.SequenceEqual(offer.Lines));
            Check(draft.Entries.Count==0 && draft.ApprovedRows==null);
            var result=draft.Accept(historical,pair,offer);
            Check(offer.Remaining==0 && result.ApprovedRows?.Sum(r=>r.Amount)==draft.Actual);
            Check(offer.Lines.Count==(delta==-200?2:1));
            Check(draft.Suggest(historical,[high,high])==null);
            try{draft.Accept(historical,pair,offer with {Lines=[]});throw new Exception("Accepted stale suggestion");} catch(InvalidDataException){}
        }
        // Historic Excel residues and a fractional transfer: only the two matching names should move.
        var fractional=new[]{low with {Name="س",Retirement=25.910000000003m},low with {Name="ص",Retirement=25.91m},low with {Name="ع",Retirement=25.5m}};
        var legacy=new ContractSettlement(437.5m,.179999999997m,437.320000000003m,3,[]);
        var clean=ContractBankMonth.Resolve("تموز 2025",fractional,[],legacy).Record!;
        var split=clean.Suggest("تموز 2025",fractional)!;
        Check(clean.General==.18m && split.Lines.Count==2 && split.Lines.All(l=>l.Before==145.91m && l.After==146));
        var approvedSplit=clean.Accept("تموز 2025",fractional,split);
        Check(approvedSplit.Valid() && approvedSplit.ApprovedRows!.Sum(r=>r.Amount)==437.5m &&
            approvedSplit.ApprovedRows!.Single(r=>r.Name=="س").Withheld==25.910000000003m);
        var negative=ContractSettlement.Edit(fractional,null,436.5m,null,null);
        Check(negative.Accept(month,fractional,negative.Suggest(month,fractional)!).NamesTotal==436.5m);
        // The former approval balanced the transfer, but its two paid columns still contained fractions.
        var splitPeople=new[]{low with {Name="أول",Nominal=1001,Retirement=50.88m},
            high with {Name="ثان",Nominal=1004,Retirement=50.52m}};
        var legacySplit=ContractSettlement.Edit(splitPeople,null,342m,null,null).Approve(splitPeople);
        var componentOffer=legacySplit.Suggest(historical,splitPeople)!;
        var corrected=legacySplit.Accept(historical,splitPeople,componentOffer);
        var paidRows=corrected.ApprovedRows!;
        Check(componentOffer.WithholdingTarget==101 && componentOffer.Adjustment==0 && componentOffer.Lines.Count==2);
        Check(paidRows.Sum(r=>r.Withheld)==101.4m && paidRows.Sum(r=>r.ReportedWithholding)==101m);
        Check(paidRows.Sum(r=>r.Amount-r.ReportedWithholding)==241m && paidRows.Sum(r=>r.Amount)==342m);
        Check(corrected.Suggest(historical,splitPeople)==null && legacySplit.ApprovedRows!.All(r=>r.PaidWithholding==null));
        var audited=WorkReports.ArchivedContractList(source,historical,corrected).Sheets.Single().Rows;
        Check(audited[^1][4] is 241m && audited[^1][5] is 101m && audited[^1][6] is 342m);
        var testHistory=new ContractArchive();
        testHistory.Remember(historical,legacySplit);
        testHistory.Remember(historical,corrected);
        var roundTrip=ContractArchive.Read(testHistory.Encode()).Approvals[historical][1];
        Check(roundTrip.ApprovedRows!.SequenceEqual(paidRows) && roundTrip.Entries.SequenceEqual(corrected.Entries));
        var duplicates=new[]{high,high};
        Check(ContractSettlement.Edit(duplicates,null,441,null,null).Suggest(historical,duplicates)==null);
        Check(rows.Count==6 && Equals(rows[0][3],1200.12m) && Equals(rows[0][4],200m) && Equals(rows[0][5],1400.12m));
        Check(Equals(rows[1][0],2) && Equals(rows[2][5],2800.24m) && Equals(rows[3][5],2801m) && Equals(rows[^1][5],.76m));
        Check(report.Html().Contains("1,400.12"));
        var directory=Directory.CreateTempSubdirectory("contract-guarantee-");
        try {
            var file=Path.Combine(directory.FullName,"contract-guarantee.xlsx");
            report.Excel(file);
            using var workbook=new ClosedXML.Excel.XLWorkbook(file);
            var sheet=workbook.Worksheets.Single();
            Check(sheet.Cell("D4").GetDouble()==1200.12 && sheet.Cell("E4").GetDouble()==200 &&
                  sheet.Cell("F4").GetDouble()==1400.12 && sheet.Cell("F9").GetDouble()==.76);
        } finally { directory.Delete(true); }
        var ledgerDir=Directory.CreateTempSubdirectory("contract-settlement-");
        try {
            var store=new Store(ledgerDir.FullName);
            store.ApplyExcel(new(month,[person,person with {Name="اسم ثانٍ"}],[],[]),store.Active);
            var before=store.Snapshot(month);
            var (bank,group)=A.BankStatementCalculator.ContractList(before,month);
            var adjusted=ContractSettlement.Edit(group,null,2800m,group[0],1400m);
            store.SaveContractSettlement(before,month,adjusted);
            // An inline draft update must preserve every indexed ledger part.
            var segmented=store.Snapshot();
            Check(segmented.Version==17);
            var letterDraft=new A.LetterTemplate{Title="مسودة اختبار",Body="نص أول"};
            var created=store.SaveLetterTemplate(segmented,null,letterDraft);
            var edited=store.SaveLetterTemplate(created,null,letterDraft with{Body="نص معدل"});
            Check(Store.LetterLibrary(edited).Single(x=>x.Id==letterDraft.Id).Body=="نص معدل");
            store.SaveLetterTemplate(edited,null,letterDraft,true);
            CheckSegmentedEdits(store,month,letterDraft);
            var saved=store.Snapshot(month);
            Check(store.ContractPeople(saved).Count==0);
            var firstReport=WorkReports.ContractGuarantee(saved,month).Sheets[0];
            Check(Equals(firstReport.Rows[^1][7],-.12m));
            var balanced=ContractSettlement.Edit(group,adjusted,2800m,null,null);
            Check(balanced.General==-.12m && balanced.Entries.Count==1);
            store.SaveContractSettlement(saved,month,balanced);
            var path=Path.Combine(ledgerDir.FullName,"portable.zip");
            store.ExportBackup(path);
            var restored=new Store(Path.Combine(ledgerDir.FullName,"restored"));
            restored.Import(path);
            var recovered=restored.Snapshot(month);
            Check(A.BankStatementCalculator.Calculate(recovered,month).ContractContribution==bank.ContractContribution);
            var after=WorkReports.ContractGuarantee(recovered,month).Sheets[0];
            Check(Equals(after.Rows[^1][7],-.12m) && Equals(after.Rows[^3][6],-.12m));
            Check(after.Rows.Take(2).All(r=>Equals(r[5],1400.12m)));
            bool Blocked(Action action){try{action();return false;}catch(InvalidDataException){return true;}}
            Check(Blocked(()=>WorkReports.ApprovedContractList(recovered,month)) && Blocked(()=>balanced.Approve(group)));
            var other=group.Single(p=>p!=group[0]);
            Check(Blocked(()=>ContractSettlement.Edit(group,balanced,2800,other,1399,true)));
            var allocated=ContractSettlement.Edit(group,balanced,2800,other,1400,true);
            var approved=allocated.Approve(group);
            Check(approved.ApprovedRows!.Count==2 && approved.NamesTotal==2800 && approved.General==0);
            Check(Blocked(()=>ContractSettlement.Edit(group,approved,2800,other,1400)));
            restored.SaveContractSettlement(recovered,month,approved);
            var newCopy=Path.Combine(ledgerDir.FullName,"approved.zip");
            restored.ExportBackup(newCopy);
            var second=new Store(Path.Combine(ledgerDir.FullName,"approved-restored"));
            second.Import(newCopy);
            var paymentSource=second.Snapshot(month);
            var beneficiary=second.ContractPeople(paymentSource).Single(p=>p.Name==person.Name);
            var paymentBook=new ContractPaymentBook(paymentSource);
            var direct=second.ContractPerson(paymentBook," "+person.Name+" ")!;
            Check(direct.Name==beneficiary.Name && direct.Rank==beneficiary.Rank &&
                direct.Workplace==beneficiary.Workplace && direct.First==beneficiary.First && direct.Last==beneficiary.Last &&
                direct.Payments.SequenceEqual(beneficiary.Payments) && !direct.Ambiguous);
            Check(second.ContractPerson(paymentBook,"إسم اختباري")==null);
            Check(store.ContractPerson(new ContractPaymentBook(saved),person.Name)==null);
            var directReport=second.ContractPersonReport(paymentBook,direct,202610,202610);
            Check(directReport.PaidMonths==1 && directReport.Sheets.Single().Total==1400m &&
                directReport.ContractInfo!.Five[202610]==200m);
            Check(Blocked(()=>second.ContractPersonReport(paymentBook,direct,202609,202609)));
            var duplicateBook=new ContractPaymentBook(paymentSource);
            var approvedPeople=duplicateBook.Ledger[month].ApprovedRows!;
            approvedPeople.Add(approvedPeople.Single(p=>p.Name==person.Name));
            var repeated=second.ContractPerson(duplicateBook,person.Name)!;
            Check(repeated.Ambiguous && Blocked(()=>second.ContractPersonReport(duplicateBook,repeated,0,0)));
            Check(beneficiary.First==month && beneficiary.Last==month);
            var settled=second.ContractPersonReport(paymentSource,beneficiary,0,0);
            Check(settled.PaidMonths==1 && settled.Sheets.Single().Total==1400m);
            var sharesReport=settled.SeparateContractShares();
            var splitRow=sharesReport.Sheets.Single().Rows[9];
            Check(Equals(splitRow[1],200m) && Equals(splitRow[2],1200m) && Equals(splitRow[3],1400m));
            Check(settled.Sheets.Single().Rows[9].Length==2 && sharesReport.Html().Contains("١٢٪"));
            var splitFile=Path.Combine(ledgerDir.FullName,"shares.xlsx");
            sharesReport.Excel(splitFile);
            using(var splitBook=new ClosedXML.Excel.XLWorkbook(splitFile)){
                var tab=splitBook.Worksheet(1);
                Check(tab.Cell("B6").IsMerged() && tab.Cell("B6").GetDouble()==2026 && tab.Cell("B7").GetString()=="٥٪" && tab.Cell("C7").GetString()=="١٢٪");
                Check(tab.Cell("B20").GetDouble()==200 && tab.Cell("C20").GetDouble()==1200 && tab.Cell("B22").GetDouble()==1400);
            }
            var amounts=new SortedDictionary<int,decimal>();
            for(int k=202311;k<=202610;k=k%100==12?k+89:k+1)
                if(k!=202510)amounts.Add(k,51000+8500*(k/100-2023));
            var demo=beneficiary with {Payments=amounts,First="تشرين الثاني 2023",Last="تشرين الأول 2026"};
            var allYears=demo.StatementFor("اختبار",0,0);
            Check(allYears.Landscape && allYears.PaidMonths==35 && allYears.Sheets.Sum(y=>y.Total)==2329000m);
            foreach(var (key,value) in amounts)allYears.ContractInfo!.Five[key]=value*5/17;
            var grouped=allYears.SeparateContractShares();
            var html=grouped.Html();
            Check(html.Split("scope='colgroup'").Length==5 && html.Split("<th>٥٪</th><th>١٢٪</th>").Length==5);
            grouped.Excel(splitFile);
            using(var groupedBook=new ClosedXML.Excel.XLWorkbook(splitFile)){
                var tab=groupedBook.Worksheet(1);
                Check(tab.Cell("H6").GetDouble()==2026 && tab.Cell("H8").GetDouble()==22500 && tab.Cell("I8").GetDouble()==54000);
                Check(tab.Cell("B22").GetDouble()==2329000);
            }
            var period=demo.StatementFor("اختبار",202403,202609);
            Check(period.PaidMonths==30 && period.Sheets.Sum(y=>y.Total)==2031500m);
            var missing=period.SeparateContractShares();
            Check(Equals(missing.Sheets[0].Rows[2][1],"غير متوفر") && Equals(missing.Sheets[0].Rows[2][3],59500m));
            Check(Equals(ContractPaymentInfo.Subtotal(missing.Sheets[0],1),"غير متوفر"));
            Check(period.ContractInfo?.First==demo.First && period.ContractInfo.Last==demo.Last);
            Check(period.Sheets[0].Rows[1][1]==null && Equals(period.Sheets[1].Rows[9][1],"—") && period.Sheets[2].Rows[9][1]==null);
            Check(period.Html().Contains("أول راتب") && !period.Html().Contains("رقم وتاريخ الإضبارة"));
            Check(Blocked(()=>demo.StatementFor("",202510,202510)) && Blocked(()=>demo.StatementFor("",202611,202610)));
            Check(Blocked(()=>(demo with {Ambiguous=true}).StatementFor("",0,0)));
            var workbook=Path.Combine(ledgerDir.FullName,"payments.xlsx");
            period.Excel(workbook);
            using(var book=new ClosedXML.Excel.XLWorkbook(workbook)){
                Check(book.Worksheets.Count==3 && book.Worksheet(1).Cell("B21").GetDouble()==2031500);
            }
            var final=WorkReports.ApprovedContractList(second.Snapshot(month),month);
            Check(final.Sheets.Single().Rows.Count==3 && final.Sheets[0].Columns.Length==7);
            var xlsx=Path.Combine(ledgerDir.FullName,"approved.xlsx");
            final.Excel(xlsx);
            using(var checkedFile=new ClosedXML.Excel.XLWorkbook(xlsx)){
                var ws=checkedFile.Worksheets.Single();
                Check(ws.LastRowUsed()!.RowNumber()==6 && ws.LastColumnUsed()!.ColumnNumber()==7 &&
                    ws.Cell("D3").GetString()=="الراتب الاسمي" && ws.Cell("D4").GetValue<decimal>()==10001 &&
                    ws.Cell("E4").GetValue<decimal>()==1200 && ws.Cell("F4").GetValue<decimal>()==200 &&
                    ws.Cell("G4").GetValue<decimal>()+ws.Cell("G5").GetValue<decimal>()==2800 &&
                    ws.Cell("C6").GetString()=="المجموع الكلي" && ws.Cell("A6").GetString()=="" &&
                    ws.Cell("D6").GetValue<decimal>()==20002 && ws.Cell("E6").GetValue<decimal>()==2400 &&
                    ws.Cell("F6").GetValue<decimal>()==400 && ws.Cell("G6").GetValue<decimal>()==2800);
            }
            Check(Blocked(()=>WorkReports.ApprovedContractList(second.Snapshot(month),"آب 2026")));
            const string otherMonth="أيلول 2026";
            var newPerson=person with {Month=otherMonth};
            second.ApplyExcel(new(otherMonth,[newPerson],[],[]),second.Active);
            var otherSnapshot=second.Snapshot(otherMonth);
            var otherPeople=A.BankStatementCalculator.ContractList(otherSnapshot,otherMonth).People;
            second.SaveContractSettlement(otherSnapshot,otherMonth,ContractSettlement.Edit(otherPeople,null,1400m,null,null));
            var firstSnapshot=second.Snapshot(month);
            var records=ContractSettlement.Read(firstSnapshot.SettingsPlists[ContractSettlement.Key]);
            Check(records[month].ApprovedRows?.Count==2 && records[otherMonth].General==-.12m && records[otherMonth].ApprovedRows==null);
            second.SaveContractSettlement(firstSnapshot,month,records[month] with {ApprovedRows=null});
            var reopened=ContractSettlement.Read(second.Snapshot(otherMonth).SettingsPlists[ContractSettlement.Key]);
            Check(reopened[month].ApprovedRows==null && reopened[otherMonth].General==-.12m);
            var pendingSource=second.Snapshot(otherMonth);
            var pendingRevision=second.Active;
            WorkReports.ContractGuarantee(pendingSource,otherMonth,out var pendingLink,out var suggested);
            Check(suggested is {Adjustment:-.12m,Remaining:0} && pendingRevision==second.Active);
            Check(Blocked(()=>WorkReports.ApprovedContractList(pendingSource,otherMonth)));
            second.SaveContractSettlement(pendingSource,otherMonth,pendingLink.Record!.Accept(otherMonth,otherPeople,suggested!));
            Check(WorkReports.ApprovedContractList(second.Snapshot(otherMonth),otherMonth).Sheets.Single().Rows[0][6] is 1400m);

            recovered=restored.Snapshot(month);
            restored.SaveContractSettlement(recovered,month,null);
            Check(WorkReports.ContractGuarantee(restored.Snapshot(month),month).Sheets[0].Columns.Length==6);
        } finally { ledgerDir.Delete(true); }
        var choiceFolder=Directory.CreateTempSubdirectory("contract-source-choice-");
        try {
            var store=new Store(choiceFolder.FullName);
            store.ApplyExcel(new(month,[person],[],[]),store.Active);
            A.BackupSnapshot Snapshot()=>store.Snapshot(month);
            var people=A.BankStatementCalculator.ContractList(Snapshot(),month).People;
            Check(ContractBankMonth.Read(Snapshot(),month) is {Linked:true,Transferred:null});
            var selected=ContractSettlement.ChooseSource(people,null,1400,false);
            store.SaveContractSettlement(Snapshot(),month,selected);
            var offer=selected.Suggest(month,people)!;
            store.SaveContractSettlement(Snapshot(),month,selected.Accept(month,people,offer));
            var line=new ApprovalLine("contracts","ضمان",1500,1500,0,["ضمان"],[]);
            var approval=new MonthlyApproval(Guid.NewGuid(),202610,month,1,null,1500,[line],[],"","",[],null,[]);
            store.PersistApproval(Snapshot(),approval,false);
            var manualLink=ContractBankMonth.Read(store.ContractYearSnapshot(month),month);
            Check(!manualLink.Linked && manualLink.Record?.ApprovedRows?.Single().Amount==1400);
            var zip=Path.Combine(choiceFolder.FullName,"manual.zip");
            store.ExportBackup(zip);
            var restored=new Store(Path.Combine(choiceFolder.FullName,"restored"));
            restored.Import(zip);
            Check(ContractBankMonth.Read(restored.ContractYearSnapshot(month),month) is {Linked:false,Record.Actual:1400});
            var switchToBook=ContractSettlement.ChooseSource(people,manualLink.Record,1500,true);
            store.SaveContractSettlement(Snapshot(),month,switchToBook);
            Check(ContractBankMonth.Read(Snapshot(),month) is {Linked:true,Transferred:1500,Record.ApprovedRows:null});
            Check(ContractArchive.Read(Snapshot().SettingsPlists[ContractArchive.Key]).Approvals[month].Any(r=>r.Actual==1400));
            var back=ContractSettlement.ChooseSource(people,switchToBook,1400,false);
            store.SaveContractSettlement(Snapshot(),month,back);
            store.ChangeApproval(Snapshot(),approval,true);
            Check(ContractBankMonth.Read(Snapshot(),month) is {Linked:false,Record.Actual:1400});
            store.WaitForContractLetter(Snapshot(),month);
            Check(ContractBankMonth.Read(Snapshot(),month) is {Linked:true,Transferred:null,Record:null});
            var reissued=approval with {Id=Guid.NewGuid()};
            store.PersistApproval(Snapshot(),reissued,false);
            Check(ContractBankMonth.Read(Snapshot(),month) is {Linked:true,Transferred:1500});
        } finally {choiceFolder.Delete(true);}
        CheckAnnualFiles();
        foreach(bool bankFirst in new[]{true,false}){
            var folder=Directory.CreateTempSubdirectory("contract-bank-link-");
            try{
                string future=bankFirst?"تشرين الثاني ٢٠٢٦":"كانون الأول 2026";
                var store=new Store(folder.FullName);
                var row=person with {Month=future};
                if(bankFirst)store.ApplyExcel(new(future,[row],[],[]),store.Active);
                else store.ApplyExcel(new(month,[person],[],[]),store.Active);
                var day=new DateOnly(2026,bankFirst?11:12,15);
                var line=new ApprovalLine("contracts","ضمان العقود",1500,bankFirst?1400:0,bankFirst?0:1400,["ضمان العقود"],[]);
                var approval=new MonthlyApproval(Guid.NewGuid(),A.MonthNames.SortKey(future),future,1,null,1500,[line],[],"","",[],null,[]);
                A.BackupSnapshot Current()=>store.Snapshot(future);
                if(bankFirst)store.ApproveContract(Current(),future,1500);
                Check(ContractBankMonth.Read(Current(),future).Transferred==null);
                store.PersistApproval(Current(),approval,false);
                if(!bankFirst){
                    store.ApplyExcel(new(future,[row],[],[]),store.Active);
                    store.ContractYearSnapshot(future);
                    var revision=store.Active;
                    store.ContractYearSnapshot(future);
                    Check(revision==store.Active);
                    Check(MonthlyApproval.Read(Current()).Single().CancelledAt!=null && ContractBankMonth.Read(Current(),future).Transferred==null);
                    approval=approval with{Id=Guid.NewGuid(),ApprovedAt=2};
                    store.PersistApproval(Current(),approval,false);
                }
                var link=ContractBankMonth.Read(Current(),future);
                Check(link.Linked && link.Transferred==1400 && link.Record is {General:-.12m,ApprovedRows:null});
                var people=A.BankStatementCalculator.ContractList(Current(),future).People;
                var allocated=ContractSettlement.Edit(people,link.Record,1400,people[0],1400,true);
                store.SaveContractSettlement(Current(),future,allocated);
                var archive=ContractSettlement.Read(Current().SettingsPlists[ContractSettlement.Key])[future];
                Check(archive.BankManaged && archive.ApprovedRows?.Single().Amount==1400);
                var linkedBook=new ContractPaymentBook(Current());
                var linkedPerson=store.ContractPerson(linkedBook,row.Name)!;
                Check(store.ContractPersonReport(linkedBook,linkedPerson,0,0).Sheets.Single().Total==1400m);
                var portable=Path.Combine(folder.FullName,"linked.zip");
                store.ExportBackup(portable);
                var restored=new Store(Path.Combine(folder.FullName,"restored"));
                restored.Import(portable);
                Check(ContractBankMonth.Read(restored.Snapshot(future),future).Record?.ApprovedRows?.Single().Amount==1400);
                Check(WorkReports.ApprovedContractList(Current(),future).Sheets.Single().Rows.Count==2);
                for(int i=1;i<=13;i++){
                    var next=day.AddMonths(i);
                    var name=Arabic.Months[next.Month-1]+" "+next.Year;
                    restored.ApplyExcel(new(name,[person with {Month=name}],[],[]),restored.Active);
                }
                Check(restored.Snapshot(future).Employees.Count==0);
                restored.ExportBackup(portable);
                var afterRetention=new Store(Path.Combine(folder.FullName,"after-retention"));
                afterRetention.Import(portable);
                Check(WorkReports.ApprovedContractList(afterRetention.Snapshot(future),future).Sheets.Single().Rows[0][6] is 1400m);
                store.ChangeApproval(Current(),approval,true);
                Check(ContractBankMonth.Read(Current(),future).Transferred==null);
                var revised=approval with {Id=Guid.NewGuid(),Rows=[line with {Current=1399,Deferred=0}]};
                store.PersistApproval(Current(),revised,false);
                Check(ContractBankMonth.Read(Current(),future) is {Transferred:1399,Record.ApprovedRows:null});
                Check(ContractBankMonth.Resolve(future,people,[revised with {Rows=[line,line]}],null).Transferred==null);
                Check(ContractBankMonth.Resolve(future,people,[revised with {Period=202610}],null).Transferred==null);
                var incomplete=ContractSettlement.Settle(people,null,1400,null,null,false,true);
                Check(incomplete.General==-.12m && incomplete.ApprovedRows==null);
                Check(ContractSettlement.Settle(people,incomplete,1400,people[0],1400,false,true).ApprovedRows?.Single().Amount==1400);
                Check(ContractSettlement.Settle(people,incomplete,1400,people[0],1400,true,true).ApprovedRows?.Single().Amount==1400);
            }finally{folder.Delete(true);}
        }
        var manual=A.ContractOverrides.Set(null,month,new(3000,20002,400,2,0));
        var changed=source with {SettingsPlists=new Dictionary<string,byte[]>{{A.ContractOverrides.SettingsKey,manual}}};
        rows=WorkReports.ContractGuarantee(changed,month).Sheets[0].Rows;
        Check(Equals(rows[^2][5],199m) && Equals(rows[^1][5],199.76m) && Equals(rows[0][5],1400.12m));
        rows=WorkReports.ContractGuarantee(changed with {Employees=[person]},month).Sheets[0].Rows;
        Check(Equals(rows[^1][5],"—"));
        rows=WorkReports.ContractGuarantee(source with {Employees=[person with {Items=null}]},month).Sheets[0].Rows;
        Check(rows.Count==3 && Equals(rows[0][5],0m));
        rows=WorkReports.ContractGuarantee(source with {Employees=[]},month).Sheets[0].Rows;
        Check(rows.Count==3 && Equals(rows[^1][5],"—"));
        var zero=JsonSerializer.SerializeToUtf8Bytes(new Dictionary<string,int>{{"الاسمي",0},{"التوقيفات التقاعدية",0}});
        rows=WorkReports.ContractGuarantee(source with {Employees=[person with {Items=zero}]},month).Sheets[0].Rows;
        Check(rows.Count==3 && Equals(rows[0][5],0m));
        var nominalOnly=person with {Name="اسمي فقط",Items=JsonSerializer.SerializeToUtf8Bytes(new Dictionary<string,int>{{"الاسمي",10000}})};
        var withholdingOnly=person with {Name="توقيف فقط",Items=JsonSerializer.SerializeToUtf8Bytes(new Dictionary<string,int>{{"التوقيفات التقاعدية",300}})};
        var mixed=source with {Employees=[person,nominalOnly,withholdingOnly,person with {Items=null},person with {Items=zero}]};
        var eligible=ContractArchive.List(mixed,month).People;
        Check(eligible.Count==3 && eligible.Sum(p=>p.Total)==2900.12m);
        var transfer=new MonthlyApproval(Guid.NewGuid(),202610,month,1,null,2900,[new ApprovalLine("contracts","ضمان",2900,2900,0,["كتاب"],[])],[],"","",[],null,[]);
        var linked=ContractBankMonth.Resolve(month,eligible,[transfer],null).Record!;
        var proposal=linked.Suggest(month,eligible)!;
        Check(proposal.Lines.Single().Person.Name==person.Name && proposal.Adjustment==-.12m && proposal.Remaining==0);
        Check(linked.Accept(month,eligible,proposal).ApprovedRows!.Sum(r=>r.Amount)==2900m);
        // Enter a manual transfer using the same parser, store and reload path as the Windows dialog.
        foreach(var period in new[]{"أيلول 2026","تشرين الأول 2026"}){
            var folder=Directory.CreateTempSubdirectory("manual-contract-month-");
            try{
                var store=new Store(folder.FullName);
                var payroll=mixed.Employees.Select((p,i)=>p with {Month=period,Name="تجريبي "+i}).ToList();
                store.ApplyExcel(new(period,payroll,[],[]),store.Active);
                var initial=store.ContractYearSnapshot(period);
                var roster=ContractArchive.List(initial,period).People;
                var entered=A.PayrollSpreadsheet.ParseMoney("٢٬٩٠٠")!.Value;
                var draft=ContractBankMonth.UsesBank(period)
                    ? ContractSettlement.ChooseSource(roster,null,entered,false)
                    : ContractSettlement.Settle(roster,null,entered,null,null,false,true);
                store.SaveContractSettlement(initial,period,draft);
                var reopened=store.ContractYearSnapshot(period);
                WorkReports.ContractGuarantee(reopened,period,out var sourceLink,out var proposed);
                Check(!sourceLink.Linked && sourceLink.Record?.Actual==2900m && sourceLink.Record.NamesTotal==2900.12m &&
                    sourceLink.Record.ApprovedRows==null && proposed?.Adjustment==-.12m);
                store.SaveContractSettlement(reopened,period,sourceLink.Record!.Accept(period,roster,proposed!));
                var final=WorkReports.ApprovedContractList(store.ContractYearSnapshot(period),period);
                Check(final.Sheets.Single().Rows.Count==4 && Equals(final.Sheets.Single().Rows[^1][6],entered));
            }finally{folder.Delete(true);}
        }
        Console.WriteLine("PASS per-contract contributions, duplicates, filters, bank rounding, override, incomplete and zero");
    }

    static void CheckAnnualFiles()
    {
        var folder=Directory.CreateTempSubdirectory("contracts-annual-");
        try {
            var path=Path.Combine(folder.FullName,"year.xlsx");
            using var workbook=new ClosedXML.Excel.XLWorkbook();
            for(int i=12;i>=1;i--){
                var sheet=workbook.AddWorksheet(i%2==0?Arabic.Eastern(i.ToString()):i.ToString());
                sheet.Cell("A1").Value="الاسم الكامل";
                sheet.Cell("B1").Value="الراتب الاسمي";
                sheet.Cell("C1").Value="تقاعد 5 % ";
                sheet.Cell("A2").Value="اسم تجريبي "+i;
                sheet.Cell("B2").Value=1000*i;
                sheet.Cell("C2").Value=51;
                sheet.Cell("A3").Value="اسم بلا مبالغ";
                sheet.Cell("A4").Value="اسمي فارغ وتوقيف صفر";sheet.Cell("C4").Value=0;
                sheet.Cell("A5").Value="صفران";sheet.Cell("B5").Value=0;sheet.Cell("C5").Value=0;
                if(i==2){sheet.Cell("A6").Value="توقيف فقط";sheet.Cell("C6").Value=10;}
                if(i==3){sheet.Cell("A6").Value="اسمي وتوقيف صفري";sheet.Cell("B6").Value=100;sheet.Cell("C6").Value=0;}
            }
            workbook.SaveAs(path);
            var store=new Store(Path.Combine(folder.FullName,"app"));
            foreach(var year in new[]{2024,2025})store.ImportContractYear(store.Active,path,year);
            const string first="كانون الثاني 2024";
            var snapshot=store.Snapshot(first);
            var group=ContractArchive.List(snapshot,first).People;
            if(snapshot.Months.Count!=0 || group.Single().Total!=171m)throw new Exception("Annual import affected payroll or mapped sheets incorrectly");
            if(ContractArchive.List(snapshot,"شباط 2024").People.Last().Nominal!=null ||
                ContractArchive.List(snapshot,"آذار 2024").People.Last().Total!=12)throw new Exception("Partial source lost");
            var approved=ContractSettlement.Edit(group,null,171m,null,null).Approve(group);
            store.SaveContractSettlement(snapshot,first,approved);
            var legacy=approved with {ApprovedRows=approved.ApprovedRows!.Select(p=>p with {Withheld=null,Nominal=null}).ToList()};
            var recoveredSplit=WorkReports.ArchivedContractList(snapshot,first,legacy).Sheets.Single().Rows[0];
            if(recoveredSplit[3] is not 1000m || recoveredSplit[4] is not 120m || recoveredSplit[5] is not 51m || recoveredSplit[6] is not 171m)
                throw new Exception("Legacy payroll breakdown did not match historical withholding");
            var unknown=WorkReports.ArchivedContractList(snapshot,"نيسان 2026",legacy).Sheets.Single().Rows[0];
            if(!Equals(unknown[3],"—") || !Equals(unknown[4],"—") || !Equals(unknown[5],"—") || unknown[6] is not 171m)
                throw new Exception("Missing legacy amounts were inferred");
            var partial=store.ApprovedContractYear(store.Snapshot(),2024);
            if(partial.Sheets.Count!=1 || partial.Sheets[0].Rows[0][6] is not 171m)throw new Exception("Wrong partial year");
            for(int number=12;number>=1;number--){
                var month=Arabic.Months[number-1]+" 2025";
                var fresh=store.Snapshot(month);
                var people=ContractArchive.List(fresh,month).People;
                // Leave February unapproved to exercise partial-year export.
                if(number==2){
                    if(people.Last().Total!=10m)throw new Exception("Withholding-only contract was lost");
                    continue;
                }
                var ready=ContractSettlement.Edit(people,null,people.Sum(p=>p.Total)!.Value,null,null).Approve(people);
                store.SaveContractSettlement(fresh,month,ready);
            }
            var report=store.ApprovedContractYear(store.Snapshot(),2025);
            var annualStats=store.ContractStatistics(store.Snapshot(),2025);
            var annualRows=annualStats.Sheets.Single().Rows;
            if(!annualStats.Landscape || annualRows.Count!=13 || annualRows[0][1] is not 1 ||
                annualRows[0][2] is not 120m || annualRows[0][3] is not 51m || annualRows[0][4] is not 171m ||
                !Equals(annualRows[1][4],"—") || annualRows[^1][1] is not 12 ||
                !Equals(annualRows[^1][4],report.Sheets.Sum(s=>s.Total)))throw new Exception("Incorrect approved monthly statistics");
            var comparison=store.ContractStatistics(store.Snapshot(),null);
            var comparisonSheet=comparison.Sheets.Single();
            if(!comparisonSheet.ComparisonYears.SequenceEqual(new[]{2024,2025}) || comparisonSheet.Rows[0][2] is not 171m ||
                comparisonSheet.Rows[0][4] is not 171m || !Equals(comparisonSheet.Rows[^1][4],annualRows[^1][4]))
                throw new Exception("Incorrect year comparison");
            var statisticsPath=Path.Combine(folder.FullName,"statistics.xlsx");
            comparison.Excel(statisticsPath);
            using(var file=new ClosedXML.Excel.XLWorkbook(statisticsPath)){
                var w=file.Worksheets.Single();
                if(w.Cell("B3").GetValue<int>()!=2024 || w.Cell("D3").GetValue<int>()!=2025 ||
                    w.Cell("C5").GetValue<decimal>()!=171 || w.PageSetup.PagesTall!=1 ||
                    w.PageSetup.PageOrientation!=ClosedXML.Excel.XLPageOrientation.Landscape)
                    throw new Exception("Year comparison Excel layout");
            }
            var expected=Arabic.Months.Where((_,i)=>i!=1).ToArray();
            if(!report.Sheets.Select(s=>s.Name).SequenceEqual(expected))throw new Exception("Year order or missing month incorrect");
            var export=Path.Combine(folder.FullName,"partial-year.xlsx");
            report.Excel(export);
            using(var check=new ClosedXML.Excel.XLWorkbook(export)){
                if(!check.Worksheets.Select(s=>s.Name).SequenceEqual(expected) || check.Worksheets.Any(w=>w.LastColumnUsed()!.ColumnNumber()!=7))
                    throw new Exception("Annual Excel layout incorrect");
            }
            workbook.Worksheet(Arabic.Eastern("2")).Cell("B6").Value=100;
            workbook.Save();
            store.ImportContractYear(store.Active,path,2025);
            var feb=Arabic.Months[1]+" 2025";
            var febSource=store.Snapshot(feb);
            var febPeople=ContractArchive.List(febSource,feb).People;
            var febRecord=ContractSettlement.Edit(febPeople,null,febPeople.Sum(p=>p.Total)!.Value,null,null).Approve(febPeople);
            store.SaveContractSettlement(febSource,feb,febRecord);
            var full=store.ApprovedContractYear(store.Snapshot(),2025);
            if(!full.Sheets.Select(s=>s.Name).SequenceEqual(Arabic.Months))throw new Exception("Full year incomplete");
            full.Excel(export);
            using(var check=new ClosedXML.Excel.XLWorkbook(export)){
                if(check.Worksheets.Count!=12 || check.Worksheet(2).LastRowUsed()!.RowNumber()!=6)throw new Exception("Full year worksheet lost a row");
            }
            store.ImportContractYear(store.Active,path,2024);
            var original=store.Active;
            workbook.Worksheet("1").Cell("C2").Value=40;
            workbook.Save();
            try {store.ImportContractYear(store.Active,path,2024);throw new Exception("Approved source overwritten");} catch(InvalidDataException){}
            workbook.Worksheet("1").Delete();workbook.Save();
            try {store.ImportContractYear(store.Active,path,2024);throw new Exception("Incomplete year accepted");} catch(InvalidDataException){}
            if(store.Active!=original)throw new Exception("Partial import persisted");
            store.SaveContractSettlement(store.Snapshot(first),first,approved with {ApprovedRows=null});
            try {store.ApprovedContractYear(store.Snapshot(),2024);throw new Exception("Reopened month exported");} catch(InvalidDataException){}
            while(workbook.Worksheets.Count>2)workbook.Worksheet(workbook.Worksheets.Count).Delete();
            workbook.Save();
            store.ImportContractYear(store.Active,path,2023);
            var opening=ContractArchive.List(store.Snapshot(),"تشرين الثاني 2023").People;
            if(opening.Single().Nominal!=11000m)throw new Exception("Opening month not imported");
            workbook.Worksheet(2).Delete();workbook.Save();
            var beforeRejected=store.Active;
            try {store.ImportContractYear(beforeRejected,path,2023);throw new Exception("Missing opening month accepted");} catch(InvalidDataException){}
            if(store.Active!=beforeRejected)throw new Exception("Incomplete opening year persisted");
            var zip=Path.Combine(folder.FullName,"backup.zip");store.ExportBackup(zip);
            var recovered=new Store(Path.Combine(folder.FullName,"restore"));recovered.Import(zip);
            snapshot=recovered.Snapshot(first);
            var archive=ContractArchive.Read(snapshot.SettingsPlists[ContractArchive.Key]);
            if(archive.Sources.Count!=26 || archive.Sources["كانون الأول 2023"].Single().Nominal!=12000m || archive.Approvals[first].Count!=1 ||
                WorkReports.ArchivedContractList(snapshot,first,archive.Approvals[first][0]).Sheets.Single().Rows[0][6] is not 171m)
                throw new Exception("Independent contract history missing after restore");
        } finally { folder.Delete(true); }
    }
}
