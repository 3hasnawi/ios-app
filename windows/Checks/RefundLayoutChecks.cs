using AnbarPayroll;
using UglyToad.PdfPig;
using A=SalaryDesktop.Core;

internal static class RefundLayoutChecks
{
    public static void Run(string folder)
    {
        Directory.CreateDirectory(folder);
        string dir=OperatingSystem.IsMacOS()?"/System/Library/Fonts/Supplemental":Environment.GetFolderPath(Environment.SpecialFolder.Fonts);
        byte[] Font(string file,string mac)=>File.ReadAllBytes(Path.Combine(dir,OperatingSystem.IsMacOS()?mac:file));
        var fonts=A.LetterFonts.Resolve(Font("timesbd.ttf","Times New Roman Bold.ttf"),
            Font("arialbd.ttf","Arial Bold.ttf"),File.ReadAllBytes(Path.Combine(AppContext.BaseDirectory,"IraqEmblem.png")));
        var people=new List<RefundPayee>();
        foreach(var (code,bank) in new[]{("RAFB","الرافدين"),("RSHD","مصرف الرشيد"),("IRIB","المصرف العراقي الإسلامي"),("NBIQ","المصرف الأهلي العراقي"),("IDBQ","مصرف التنمية الدولي للاستثمار والتمويل")}){
            int index=people.Count+1;
            people.Add(new("منتسب تجريبي "+index,"موظف","قسم تجريبي","تشرين الثاني 2026",AccountingTests.Iban(code,index),bank,code+"IQBA123",1000*index));
        }
        var batch=new RefundBatch(Guid.NewGuid().ToString(),"جهة تنفيذ تجريبية",new(2026,11,1),"قسم الحسابات",AccountingTests.Iban("RAFB",100),people);
        var style=new A.GroupLetterSettings("جمهورية العراق\nوزارة الداخلية\nقيادة شرطة محافظة الأنبار\nقسم الحسابات","١‏/٢٢/ح/",
            "معاون مدير تدقيق\nاسم تجريبي\nالمصروفات","العميد\nاسم تجريبي\nمدير الحسابات","لواء الشرطة\nاسم تجريبي\nقائد الشرطة","نسخة منه إلى",null,null,0,null);
        var groups=batch.Groups();
        var sheet=batch.ListSheet(batch.Payer,groups);
        if(sheet.SummaryCount!=groups.Count || sheet.Rows.Count!=groups.Count+1+people.Count ||
            sheet.SerialAt(groups.Count+1)!=1 || sheet.Total!=people.Sum(p=>p.Amount))
            throw new InvalidDataException("Refund summary and roster totals");
        var assets=new A.ReportAssets(Font("arial.ttf","Arial.ttf"),Font("arialbd.ttf","Arial Bold.ttf"),null);
        var excel=A.XlsxReport.Generate(sheet);
        File.WriteAllBytes(Path.Combine(folder,"statement.xlsx"),excel);
        void CheckRoster(string file,RefundBatch sample,bool singlePage,bool workplace=false){
            var report=sample.ListSheet(sample.Payer,sample.Groups(),showWorkplace:workplace);
            var bytes=A.ReportPdf.Generate([report],assets,DateTime.Now);
            File.WriteAllBytes(Path.Combine(folder,file+".pdf"),bytes);
            using var pdf=PdfDocument.Open(bytes);
            Console.WriteLine($"{file}: {pdf.NumberOfPages} page(s), {pdf.GetPage(1).Width} x {pdf.GetPage(1).Height}");
            if((pdf.NumberOfPages==1)!=singlePage || pdf.GetPages().Any(p=>Math.Abs(p.Width-595)>1 || Math.Abs(p.Height-842)>1))
                throw new InvalidDataException("Unexpected refund statement pagination: "+file);
            var lines=pdf.GetPages().SelectMany(p=>p.Letters.GroupBy(l=>Math.Round(l.StartBaseLine.Y,1))
                .Select(line=>string.Concat(line.Select(l=>l.Value)))).ToArray();
            if(sample.People.Any(person=>!lines.Any(line=>line.Contains(person.Iban))) ||
               !string.Concat(pdf.GetPage(pdf.NumberOfPages).Letters.Select(l=>l.Value)).Contains(A.ReportSheet.Money(report.Total)))
                throw new InvalidDataException("Missing or split IBAN or final total: "+file);
        }
        RefundBatch Sample(int count,int bankCount=5)=>batch with{People=Enumerable.Range(0,count).Select(i=>{
            var person=people[i%bankCount];
            return person with{Name="منتسب تجريبي لاختبار الطباعة "+(i+1),Iban=AccountingTests.Iban(person.Iban.Substring(4,4),i+101),Amount=125000};
        }).ToList()};
        CheckRoster("statement-16",Sample(16,3),true);
        CheckRoster("statement-25",Sample(25),true);
        CheckRoster("statement-wide-amount",batch with{People=[people[0] with{Amount=999_999_999_999_999}]},true);
        CheckRoster("statement",batch,true);
        CheckRoster("statement-large",Sample(90),false);
        var mixed=Sample(16,3) with{Source="إعادة استقطاعات شهر تشرين الثاني عن فروقات الرواتب للمنتسبين المشمولين بالتسوية النهائية BATCH42"};
        mixed.People[0]=mixed.People[0] with{Workplace="قسم الحسابات وشؤون المنتسبين / شعبة التدقيق والمتابعة"};
        mixed.People[1]=mixed.People[1] with{Workplace="  "};
        var sampleBanks=mixed.Groups();
        var standard=mixed.ListSheet(mixed.Payer,sampleBanks);
        var byWorkplace=mixed.ListSheet(mixed.Payer,sampleBanks,showWorkplace:true);
        var names=sampleBanks.SelectMany(b=>b.People).Select(p=>string.IsNullOrWhiteSpace(p.Workplace)?"—":p.Workplace).ToArray();
        int start=sampleBanks.Count+1;
        if(!standard.Title.Contains(mixed.Source) || byWorkplace.Title!=standard.Title ||
           (mixed with{Source=""}).ListSheet(mixed.Payer).Title!="كشف إعادة المبالغ" ||
           standard.Columns[^1].Title!="المصرف" || byWorkplace.Columns[^1].Title!="محل العمل" ||
           !standard.Rows.Skip(start).Select(r=>r[^1]).SequenceEqual(sampleBanks.SelectMany(b=>b.People.Select(_=>b.Name))) ||
           !byWorkplace.Rows.Skip(start).Select(r=>r[^1]).SequenceEqual(names) ||
           !standard.Amounts.SequenceEqual(byWorkplace.Amounts) || !standard.SummaryTitles.SequenceEqual(byWorkplace.SummaryTitles) ||
           standard.Rows.Where((row,i)=>!row.Take(i<sampleBanks.Count?5:4).SequenceEqual(byWorkplace.Rows[i].Take(i<sampleBanks.Count?5:4))).Any())
            throw new InvalidDataException("Refund workplace option changed other fields");
        CheckRoster("statement-workplace",mixed,true,workplace:true);
        using(var pdf=PdfDocument.Open(Path.Combine(folder,"statement-workplace.pdf"))){
            if(!string.Concat(pdf.GetPage(1).Letters.Select(l=>l.Value)).Contains("BATCH42"))
                throw new InvalidDataException("Long refund batch title truncated");
        }
        CheckRoster("statement-workplace-large",Sample(90),false,workplace:true);
        var workplaceExcel=A.XlsxReport.Generate(byWorkplace);
        File.WriteAllBytes(Path.Combine(folder,"statement-workplace.xlsx"),workplaceExcel);
        using(var book=new ClosedXML.Excel.XLWorkbook(new MemoryStream(workplaceExcel))){
            var ws=book.Worksheet(1);
            int first=sampleBanks.Count+6;
            if(!ws.Cell("A2").GetString().Contains(mixed.Source) || !ws.Cell("A2").Style.Alignment.WrapText ||
               ws.Cell(3,5).GetString()!="SWIFT" || ws.Cell(first-1,5).GetString()!="محل العمل" ||
               names.Where((name,i)=>ws.Cell(first+i,5).GetString()!=name).Any() ||
               ws.Cell(first+names.Length,3).GetValue<decimal>()!=standard.Total)
                throw new InvalidDataException("Refund workplace Excel column or total");
        }
        Console.WriteLine("PASS refund workplace and bank options preserve the summary, order, IBANs and amounts");
        using(var book=new ClosedXML.Excel.XLWorkbook(new MemoryStream(excel))){
            var setup=book.Worksheet(1).PageSetup;
            if(setup.PageOrientation!=ClosedXML.Excel.XLPageOrientation.Portrait || setup.PagesWide!=1 || setup.PagesTall!=1)
                throw new InvalidDataException("Refund Excel print setup");
        }
        void Verify(string file,List<RefundBank> banks,A.GroupLetterSettings format){
            var bytes=batch.Letter(banks,format,fonts);
            using var pdf=PdfDocument.Open(bytes);
            if(pdf.NumberOfPages!=1 || pdf.GetPage(1).Letters.Count==0)throw new InvalidDataException(file);
            var text=string.Concat(pdf.GetPage(1).Letters.Select(l=>l.Value));
            foreach(var bank in banks)if(!text.Contains(bank.Bic,StringComparison.Ordinal))throw new InvalidDataException("Missing bank BIC: "+bank.Code);
            File.WriteAllBytes(Path.Combine(folder,file+".pdf"),bytes);
        }
        foreach(bool raf in new[]{true,false}){
            var empty=style with{First="",Second="",Third=""};
            var draft=batch.WithLetter(raf,empty) with{ArchiveId="draft"};
            var placeholder=draft.LetterStyle(raf,style);
            var committee=new A.GroupLetterSettingsReader.Committee("MemberOne","MemberTwo","MemberThree");
            var form=RefundBatch.RefundEditor(committee.Apply(placeholder));
            var saved=draft.WithLetter(raf,form.Style()).LetterStyle(raf,empty);
            var banks=groups.Where(g=>(g.Code=="RAFB")==raf).ToList();
            using var pdf=PdfDocument.Open(draft.Letter(banks,saved,fonts));
            var rendered=string.Concat(pdf.GetPages().SelectMany(p=>p.Letters).Select(l=>l.Value));
            if(new[]{committee.First,committee.Second,committee.Third}.Any(v=>!rendered.Contains(v)))
                throw new InvalidDataException("Missing committee in refund PDF "+raf);
            var cleared=draft.WithLetter(raf,RefundBatch.RefundEditor(empty).Style());
            var blank=cleared.LetterStyle(raf,style);
            if(committee.Apply(blank).Template?.FirstSigner!=committee.First ||
               committee.Apply(style).First!=committee.First || placeholder.First!="" || blank.First!="")
                throw new InvalidDataException("Bank committee not applied or archived letter changed");
        }
        Console.WriteLine("PASS three committee signatures restored in both refund PDFs without rewriting archived copies");
        var editor=RefundBatch.RefundEditor(style);
        var edited=editor with{Body="للتجربة\u2028"+editor.Body};
        RefundBatch.ValidateRefundTemplate(edited);
        var savedBatch=batch.WithLetter(true,edited.Style());
        var restoredStyle=savedBatch.LetterStyle(true,style);
        if(RefundBatch.RefundEditor(restoredStyle).Body!=edited.Body ||
           RefundBatch.RefundEditor(savedBatch.LetterStyle(false,style)).Body!=editor.Body)
            throw new InvalidDataException("Refund template identity or line break lost");
        foreach(var token in new[]{"{{المبلغ}}","{{الوجهة}}","{{العدد}}","{{الحساب}}","{{كتابة}}","{{المصدر}}"}){
            try{RefundBatch.ValidateRefundTemplate(edited with{Body=edited.Body.Replace(token,"")});}
            catch(InvalidDataException){continue;}
            throw new InvalidDataException("Accepted missing refund field "+token);
        }
        Verify("edited-refund",groups.Where(g=>g.Code=="RAFB").ToList(),restoredStyle);
        Verify("rafidain",groups.Where(g=>g.Code=="RAFB").ToList(),style);
        Verify("one-other",groups.Where(g=>g.Code=="RSHD").ToList(),style);
        Verify("multiple-banks",groups.Where(g=>g.Code!="RAFB").ToList(),style);
        Verify("saved-without-signatures",groups.Where(g=>g.Code!="RAFB").ToList(),style with {First="",Second="",Third=""});
        foreach(var bank in groups){
            var text=System.Text.Encoding.UTF8.GetString(batch.Csv(bank,batch.Date));
            if(!bank.People.All(p=>text.Contains(p.Bic+"|"+p.Name+"|"+p.Iban)))throw new InvalidDataException(bank.Code);
        }
        if (Environment.GetEnvironmentVariable("TRIAL_REFUND_SNAPSHOT") is {} path) {
            batch=Store.DecodeRefund(System.Text.Json.Nodes.JsonNode.Parse(File.ReadAllBytes(path))!.AsObject());
            var synced=new Store(Path.Combine(folder,"saved-refund-sync-"+Guid.NewGuid().ToString("N")));
            var id=Guid.Parse(batch.Id);
            var json=File.ReadAllText(path);
            synced.ApplySharedRefund(id,json,"");
            if(synced.ReadSharedRefund(id)!=json || synced.Refunds().Single().Id!=batch.Id)
                throw new InvalidDataException("Saved refund archive roundtrip");
            var stale=false;
            try{synced.ApplySharedRefund(id,json,"stale");}catch(InvalidDataException){stale=true;}
            if(!stale || synced.ReadSharedRefund(id)!=json)throw new InvalidDataException("Lost concurrent edit");
            groups=batch.Groups();
            if(batch.People.Count!=2 || groups.Count!=2 || groups.Sum(g=>g.Total)!=40000)
                throw new InvalidDataException("Trial refund totals");
            foreach(var group in groups){
                Verify("trial-"+group.Code,[group],batch.LetterStyle(group.Code=="RAFB",style));
                File.WriteAllBytes(Path.Combine(Path.GetDirectoryName(path)!,group.Code+".csv"),batch.Csv(group,new DateOnly(2026,12,1)));
            }
        }
        Console.WriteLine("PASS individual CSV files, both refund letters, one or multiple other banks, archived blank committee and single-page rendering");
    }
}
