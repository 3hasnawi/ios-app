using System.Text.Json;
using UglyToad.PdfPig;
using A=SalaryDesktop.Core;

static class LetterBreakChecks
{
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
