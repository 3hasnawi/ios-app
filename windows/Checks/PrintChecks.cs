using System.IO.Compression;
using System.Text.Json;
using AnbarPayroll;
using ClosedXML.Excel;
using UglyToad.PdfPig;
using A=SalaryDesktop.Core;

static class PrintChecks
{
    public static void Run(string dir,Action<bool,string> check){
        if(!OperatingSystem.IsWindows())return;
        string folder=Path.Combine(dir,"printed");Directory.CreateDirectory(folder);
        string fonts=Environment.GetFolderPath(Environment.SpecialFolder.Fonts);
        var assets=new A.ReportAssets(File.ReadAllBytes(Path.Combine(fonts,"arial.ttf")),File.ReadAllBytes(Path.Combine(fonts,"arialbd.ttf")),null);
        var logo=File.ReadAllBytes(Path.Combine(AppContext.BaseDirectory,"IraqEmblem.png"));var times=File.ReadAllBytes(Path.Combine(fonts,"timesbd.ttf"));
        var style=new A.GroupLetterSettings("ترويسة تجريبية\nقسم الحسابات","١‏/٢٢/ح/","العضو الأول","العضو الثاني","العضو الثالث","نسخة منه إلى\nشعبة الحسابات",null,null,0,null);
        var s=new Store(Path.Combine(dir,"print-source"),localSections:true);s.Import(Path.Combine(dir,"exchange","windows-exchange.zip"));
        // يضم شهر المقارنة بندين فعليين حتى تُختبر تصفية كشفي الرعاية والصندوق من الواجهة.
        using(var demo=new XLWorkbook(Path.Combine(dir,"monthly.xlsx"))){
            var pay=demo.Worksheet("الرواتب");
            // فروق معروفة بين شهري المقارنة لاختبار التنقل بين بطاقات المراجعة.
            pay.Cell(2,3).Value="قسم سابق تجريبي";
            pay.Cell(2,4).Value="4500";
            pay.Cell(2,17).Value=3000;pay.Cell(3,17).Value=3000;
            pay.Cell(2,12).Value=2000;pay.Cell(2,13).Value=3500;
            var path=Path.Combine(dir,"screen-october.xlsx");demo.SaveAs(path);
            s.ApplyExcel(s.PreviewExcel(path,"تشرين الأول 2026"),s.Active);
        }
        var cycle=new Store(Path.Combine(dir,"monthly-cycle"),localSections:true).Snapshot();
        s.ImportStaff(A.StaffRecords.Read(cycle),"ملاك تجريبي",s.Active);
        s.ImportTrust(A.SalaryTrustSpreadsheet.Read(Path.Combine(dir,"trust-cycle.xlsx")),s.Active);
        var snapshot=s.Snapshot("تشرين الثاني 2026");var refund=s.Refunds().Single();var groups=refund.Groups();
        void Pdf(string name,byte[] bytes,Func<int,bool> pages){using var pdf=PdfDocument.Open(bytes);check(pages(pdf.NumberOfPages)&&pdf.GetPages().All(p=>p.Letters.Count>0),"vector PDF page count and selectable text "+name);File.WriteAllBytes(Path.Combine(folder,name+".pdf"),bytes);}
        Pdf("staff-profile",A.StaffReportPdf.Generate(A.StaffRecords.Read(cycle).Single(),assets,logo,DateTime.Now),n=>n==1);
        var t=A.LetterTemplate.From(style,"اختبار القالب","يرجى صرف المبلغ (123456) لشهر {{الشهر}} من عام {{السنة}}.") with{FirstSigner="رئيس اللجنة\nاسم تجريبي\nمدير الحسابات",SecondSigner="",ThirdSigner="",Attachments="قائمة واحدة",Source="manual",BodyKashida="medium",SignatureHorizontalOffset=5,FontSizes=new(){{"body",13},{"signatures",10},{"attachments",11}}};
        var letterFonts=A.LetterFonts.Resolve(times,assets.Bold,logo);
        LetterBreakChecks.Run(letterFonts,check);
        LetterBreakChecks.CheckLibrary(Path.Combine(dir,"refunds.zip"),dir,letterFonts,check);
        var savedPdf=A.TemplateLetterPdf.Custom(t,snapshot,"تشرين الثاني 2026",letterFonts);
        Pdf("custom-template",savedPdf,n=>n==1);
        using(var saved=PdfDocument.Open(savedPdf))
        using(var editor=PdfDocument.Open(A.TemplateLetterPdf.LayoutPreview(t,"تشرين الثاني 2026",letterFonts,includeAccount:true))){
            string TextOf(PdfDocument doc)=>string.Concat(doc.GetPages().SelectMany(p=>p.Letters).Select(l=>l.Value));
            var printed=TextOf(saved);
            var digits=string.Concat(printed.Where(char.IsDigit).Select(char.GetNumericValue));
            check(printed==TextOf(editor) && digits.Contains("123456"),
                "saved manual book matches editor and contains its written amount");
        }
        foreach(var group in groups)Pdf("refund-"+group.Code,refund.Letter([group],style,A.LetterFonts.Resolve(times,assets.Bold,logo)),n=>n==1);
        var sheet=refund.ListSheet("اختبار");Pdf("refund-list",A.ReportPdf.Generate([sheet],assets,DateTime.UtcNow),n=>n==1);
        var split=Store.ActiveBatch(snapshot,"تشرين الثاني 2026")!;
        var groupPlan=A.GroupLetterPreparation.Prepare(split.Plan(true),A.TransferGroup.OtherBanks,refund.Date);
        var groupStyle = style with { Footer = "نسخة منه إلى\n. (" + new string(' ', 106) + ") للتفضل بالاطلاع وإعلامنا الاستلام ... مع التقدير .\n. جهة (مذكورة)" };
        var groupPdf = A.GroupLetterPdf.Generate(groupPlan,groupStyle,times,assets.Bold,logo);
        Pdf("deferred-group",groupPdf,n=>n==2);
        using (var document = PdfDocument.Open(groupPdf))
        {
            var footer = document.GetPage(1).Letters.Where(l => l.StartBaseLine.Y < 90);
            var receipt = footer.GroupBy(l => Math.Round(l.StartBaseLine.Y, 1))
                .Single(line => line.Any(l => l.Value == "(") && line.Any(l => l.Value == ")") &&
                                line.Max(l => l.StartBaseLine.X) - line.Min(l => l.StartBaseLine.X) > 350);
            var left = receipt.Min(l => l.StartBaseLine.X);
            check(left is >= 45 and <= 54, "group receipt and closing fit one line near the printable left edge");
        }
        var period=A.BankReconciliation.ReadFromBackup(snapshot).Single();
        var extra=Enumerable.Range(1,90).Select(i=>new A.BankMovement(Guid.NewGuid(),period.Start,"صرف دفعة تجريبية من المصرف "+i,i,A.MovementDirection.Debit,Matched:true));
        Pdf("bank-long",A.ReconciliationPdf.Statement(period with{Movements=period.Movements.Concat(extra).ToArray(),OpeningBalance=10000,Committee=(period.Committee??new A.BankCommittee()) with{SecondDate="٢٠٢٦ / ١٢"}},A.TransferPreparation.Account(snapshot),true,assets,new DateTimeOffset(2026,12,31,21,5,0,TimeSpan.Zero)),n=>n>=3);
        var trust=new A.SalaryTrustEntry(Guid.NewGuid().ToString(),"اسم أمانة تجريبي","عقد","مركز تجريبي",2026,11,3500,"حالة تجريبية","ملاحظة طويلة","مصروف",true,false,[],null,"٢٠٢٦/١١/١٠");
        var trustSheet=A.SalaryTrustReports.Sheet(new(2,[trust],true),[trust],"اختبار","الكل","الكل","");
        Pdf("trust",A.SalaryTrustReports.Pdf(trustSheet,assets,DateTime.UtcNow),n=>n==1);
        TrustReportChecks.Run(assets,check);
        var trustMonth=A.SalaryTrustReports.MonthlySheet(new(2,[trust,trust with{Id=Guid.NewGuid().ToString(),Year=2025,Amount=100},trust with{Id=Guid.NewGuid().ToString(),Month=12,Amount=200}],true),2026,11,"اختبار");
        check(!trustMonth.Landscape && trustMonth.Total==trust.Amount && trustMonth.Rows.Single().SequenceEqual(new[]{"",trust.Rank,trust.Name,"",trust.Workplace}) &&
            trustMonth.Columns.Select(c=>c.Title).SequenceEqual(new[]{"ت","الرتبة","الاسم الكامل","المبلغ","محل العمل"}),"monthly trust includes the original amount for the selected year and month");
        var monthPdf=A.ReportPdf.Generate([trustMonth],assets,DateTime.UtcNow);
        using(var doc=PdfDocument.Open(monthPdf))check(doc.GetPages().All(p=>p.Height>p.Width),"monthly trust portrait pages");
        Pdf("trust-monthly",monthPdf,n=>n==1);
        var entries = Enumerable.Range(1, 43).Select(i => trust with { Id = Guid.NewGuid().ToString(), Amount = 1_100_000 + i,
            Name = (i % 3 == 0 ? "اسم رباعي تجريبي " : "منتسب تجريبي ") + i,
            Rank = i % 3 == 0 ? "مفوض أول" : "رقيب",
            Workplace = i % 4 == 0 ? "مركز تجريبي" : "مديرية الشؤون الإدارية والمالية / قسم تجريبي" }).ToArray();
        var denseMonth = A.SalaryTrustReports.MonthlySheet(new(2, entries, true), 2026, 11, "اختبار");
        Pdf("trust-monthly-43", A.ReportPdf.Generate([denseMonth], assets, DateTime.UtcNow), n => n == 1);
        var longWorkplace = string.Join(" ", Enumerable.Repeat("قسم تجريبي", 18));
        var wrappedMonth = denseMonth with { Rows = denseMonth.Rows.Select(r => new[] { r[0], r[1], r[2], r[3], longWorkplace }).ToArray() };
        Pdf("trust-monthly-single-line", A.ReportPdf.Generate([wrappedMonth], assets, DateTime.UtcNow), n => n == 1);
        using var xl=new XLWorkbook(new MemoryStream(A.SalaryTrustReports.Excel(trustSheet,[trust])));
        check(xl.Worksheet(1).Cell(4,10).GetString()==trust.ImportedPaymentDate,"trust date and notes survive Excel output");
    }
}
