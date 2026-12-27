using System.Text.Json;
using UglyToad.PdfPig;
using A=SalaryDesktop.Core;

static class LetterBreakChecks
{
    public static void CheckLibrary(string fixture,string dir,A.LetterFonts fonts,Action<bool,string> check)
    {
        const string month="تشرين الثاني 2026";
        var store=new AnbarPayroll.Store(Path.Combine(dir,"letter-library"));
        store.Import(fixture);
        var source=store.Snapshot();
        var ids=new[]{"rafidain_group","other_banks_group","food_company","food_tax","tax_social","cash_salary",
            "contracts","ramadi","housing","water","rafidain_anbar","treasury_guarantee","treasury_schools","custom"};
        check(AnbarPayroll.Store.CustomLetterHeading(source,new A.LetterTemplate()).Header==A.LetterTemplate.StandardHeading,
            "standard heading for custom letters");
        var drafts=new Dictionary<string,A.LetterTemplate>();
        foreach(var id in ids){
            var body=id=="custom"?"مع التقدير":id.EndsWith("_group")?A.GroupLetterPdf.DefaultBodyTemplate:A.IndividualLetterBody.Default(id);
            var draft=new A.LetterTemplate{Title=id,Body="يرجى التفضل بالاطلاع وإجراء اللازم ومفاتحة الجهات المختصة\u2028"+body,
                Header=id.EndsWith("_group")?A.LetterTemplate.LegacyHeading:"ترويسة تجريبية",FirstSigner=id=="custom"?"اسم تجريبي":"",FoodContractReference="١٢٣ / ٢٠٢٦",BodyKashida="medium"};
            source=store.SaveLetterTemplate(source,id=="custom"?null:id,draft);
            drafts[id]=draft with{Header=A.LetterTemplate.CompleteHeading(draft.Header)};
        }
        var restored=new AnbarPayroll.Store(Path.Combine(dir,"letter-reload"));
        restored.Import(store.Archive);
        var snapshot=restored.Snapshot();
        foreach(var (id,draft) in drafts){
            var saved=id=="custom"?AnbarPayroll.Store.LetterLibrary(snapshot).Single(t=>t.Id==draft.Id):
                A.GroupLetterSettingsReader.Read(snapshot,id).Template!;
            check(saved.Id==draft.Id && saved.Body==draft.Body && saved.Header==draft.Header &&
                saved.FirstSigner==draft.FirstSigner && saved.BodyKashida==draft.BodyKashida,"letter archive "+id);
            using var preview=PdfDocument.Open(A.TemplateLetterPdf.LayoutPreview(draft,month,fonts));
            using var output=PdfDocument.Open(A.TemplateLetterPdf.LayoutPreview(saved,month,fonts));
            string Text(PdfDocument pdf)=>string.Concat(pdf.GetPages().SelectMany(p=>p.Letters).Select(l=>l.Value));
            check(Text(output).Contains('ـ') && Text(preview)==Text(output),"letter preview after restore "+id);
        }
        var payer=A.TransferPreparation.Payer(snapshot);
        const string signer="صفة\r\nاسم تجريبي\r\nمنصب";
        var legacyBytes=JsonSerializer.SerializeToUtf8Bytes(new{common=new{},individual=new{rafidain_group=new{manualCommittee=true,committeeFirst="قديم"}},bankCommittee=new{first=signer,second=signer,third=signer}});
        using var plist=new MemoryStream();
        Claunia.PropertyList.PropertyListParser.SaveAsBinary(new Claunia.PropertyList.NSData(legacyBytes),plist);
        var legacy=snapshot with{SettingsPlists=new Dictionary<string,byte[]>(snapshot.SettingsPlists){["transferLetterCustomizations"]=plist.ToArray()}};
        var inherited=A.GroupLetterSettingsReader.BankCommittee(legacy)!;
        check(inherited.First==signer.Replace("\r","") && ids.Where(id=>id!="custom").All(id=>{
            var t=A.LetterTemplate.From(A.GroupLetterSettingsReader.Read(legacy,id),id,drafts[id].Body);
            t.Validate();
            return t.FirstSigner==inherited.First && t.SecondSigner==inherited.First && t.ThirdSigner==inherited.First;
        }),"all built-in letters accept restored Windows CRLF bank signatures");
        var own=JsonSerializer.Deserialize<A.LetterTemplate>(JsonSerializer.Serialize(new{title="تجربة",body="المتن",firstSigner=signer}),A.LetterTemplate.Json)!;
        own.Validate();
        check(own.FirstSigner==inherited.First,"saved manual signature keeps its three lines");
        try{(own with{FirstSigner="اسم\0تجريبي"}).Validate();throw new Exception("accepted control in signature");}
        catch(InvalidDataException){check(true,"other controls still rejected in signatures");}
        var committee=new A.GroupLetterSettingsReader.Committee("الأول","الثاني","الثالث");
        restored.SaveBankStatementSettings(snapshot,month,null,payer.Name,payer.Iban,committee);
        snapshot=restored.Snapshot();
        foreach(var id in ids.Where(id=>id!="custom")){
            var style=A.GroupLetterSettingsReader.Read(snapshot,id);
            check(style.First==committee.First && style.Second==committee.Second && style.Third==committee.Third &&
                style.Template?.FirstSigner==committee.First,"bank committee "+id);
        }
        var manual=drafts["rafidain_group"] with{FirstSigner="يدوي"};
        snapshot=restored.SaveLetterTemplate(snapshot,"rafidain_group",manual);
        var changed=committee with{First="الجديد"};
        restored.SaveBankStatementSettings(snapshot,month,null,payer.Name,payer.Iban,changed);
        snapshot=restored.Snapshot();
        check(A.GroupLetterSettingsReader.Read(snapshot,"rafidain_group").First==changed.First &&
            A.GroupLetterSettingsReader.Read(snapshot,"other_banks_group").First=="الجديد" &&
            A.GroupLetterSettingsReader.BankCommittee(snapshot)==changed &&
            AnbarPayroll.Store.LetterLibrary(snapshot).Single(t=>t.Id==drafts["custom"].Id).FirstSigner=="اسم تجريبي",
            "bank committee overrides built-in signer input and leaves manual drafts unchanged");

        const string idForOverride="rafidain_group";
        var same=new A.GroupLetterSettingsReader.Committee(manual.FirstSigner,manual.SecondSigner,manual.ThirdSigner);
        restored.SaveBankStatementSettings(snapshot,month,null,payer.Name,payer.Iban,same);
        var equal=restored.Snapshot();
        var footerOnly=A.GroupLetterSettingsReader.Read(equal,idForOverride).Template! with{Footer="تعديل التذييل"};
        restored.SaveLetterTemplate(equal,idForOverride,footerOnly);
        var path=Path.Combine(dir,"matching-signers.zip");
        restored.ExportBackup(path);
        var again=new AnbarPayroll.Store(Path.Combine(dir,"matching-signers"));
        again.Import(path);
        again.SaveBankStatementSettings(again.Snapshot(),month,null,payer.Name,payer.Iban,changed);
        var after=again.Snapshot();
        var fixedStyle=A.GroupLetterSettingsReader.Read(after,idForOverride);
        check(fixedStyle.First==changed.First && fixedStyle.Footer==footerOnly.Footer &&
            A.GroupLetterSettingsReader.Read(after,"other_banks_group").First==changed.First,
            "both built-in letters follow the bank after footer edit, export and restore");
        var linked=changed.Apply(fixedStyle).Template!;
        after=again.SaveLetterTemplate(after,idForOverride,linked);
        again.SaveBankStatementSettings(after,month,null,payer.Name,payer.Iban,committee);
        check(A.GroupLetterSettingsReader.Read(again.Snapshot(),idForOverride).First==committee.First,
            "saved built-in letter still follows a later bank change");
        again.SaveBankStatementSettings(again.Snapshot(),month,null,payer.Name,payer.Iban,new("","",""));
        var cleared=again.Snapshot();
        var unsigned=A.GroupLetterSettingsReader.Read(cleared,idForOverride).Template!;
        check(unsigned.FirstSigner=="" && unsigned.SecondSigner=="" && unsigned.ThirdSigner=="" &&
            AnbarPayroll.Store.LetterLibrary(cleared).Single(t=>t.Id==drafts["custom"].Id).FirstSigner=="اسم تجريبي",
            "clearing bank signers never revives a built-in override or alters manual drafts");
        try{unsigned.Validate();throw new Exception("unsigned issue");}
        catch(InvalidDataException ex){check(ex.Message.Contains("كشف البنك"),"unsigned built-in template cannot issue a letter");}
    }

    public static void Run(A.LetterFonts fonts, Action<bool,string> check)
    {
        const string line = "يرجى التفضل بالاطلاع وإجراء اللازم ومفاتحة الجهات المختصة";
        const string account = "IQ00TEST000000000000000";
        var body = A.LetterTemplate.EditorBody(line+"\r\n"+line+"\u2028مع التقدير.\r\n"+
            "يرجى تحويل 123456 إلى "+account+"\u2028");
        var draft = new A.LetterTemplate { Title="تجربة", Body=body, BodyKashida="none", Source="manual", FirstSigner="اسم تجريبي" };
        var saved = JsonSerializer.Deserialize<A.LetterTemplate>(
            JsonSerializer.Serialize(draft,A.LetterTemplate.Json),A.LetterTemplate.Json)!;
        check(saved.Body.StartsWith(line+"\n"+line+"\u2028") && saved.Body.EndsWith('\u2028'),
            "Shift+Enter survives CRLF normalization and template reload");

        using var preview = PdfDocument.Open(A.TemplateLetterPdf.LayoutPreview(draft,"تشرين الثاني 2026",fonts));
        using var output = PdfDocument.Open(A.TemplateLetterPdf.LayoutPreview(saved,"تشرين الثاني 2026",fonts,original:true));
        var letters = output.GetPage(1).Letters;
        check(preview.GetPage(1).Letters.Select(l=>l.Value).SequenceEqual(letters.Select(l=>l.Value)),
            "preview and saved letter have identical text");
        var rows = letters.GroupBy(l=>Math.Round(l.StartBaseLine.Y,1)).OrderByDescending(g=>g.Key)
            .Select(g=>new { Text=string.Concat(g.Select(l=>l.Value)), Left=g.Min(l=>l.StartBaseLine.X),
                Right=g.Max(l=>l.EndBaseLine.X) }).ToArray();
        var extended = rows.Where(r=>r.Text.Contains('ـ')).ToArray();
        check(extended.Length==2 && extended.All(r=>Math.Abs(r.Left-38)<2 && Math.Abs(r.Right-557.3)<2),
            "manual breaks reach both margins, including the final break");
        check(extended.Length==2 && rows.Any(r=>r.Text==extended[0].Text.Replace("ـ","") && r.Left>100),
            "ordinary Enter keeps the same Arabic text at its natural width");
        check(extended.Length==2 && extended[1].Text.Contains(account) &&
            string.Concat(extended[1].Text.Where(char.IsDigit).Select(char.GetNumericValue)).Contains("123456"),
            "manual justification preserves the account and amount");
    }
}
