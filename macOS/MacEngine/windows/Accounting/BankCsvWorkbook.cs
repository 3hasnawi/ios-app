using System.Globalization;
using System.IO.Compression;
using System.Text;

namespace SalaryDesktop.Core;

public sealed record BankCsvPayment(string Beneficiary, long Amount, string Bank, string Bic, string Iban)
{
    public void Validate(){
        if(string.IsNullOrWhiteSpace(Beneficiary) || !TransferPreparation.SafeField(Beneficiary) || string.IsNullOrWhiteSpace(Bank) ||
           Amount is <=0 or >999999999999999 || string.IsNullOrWhiteSpace(Bic) || !TransferPreparation.ValidSwift(Bic) ||
           Iban?.Length!=23 || Iban!=TransferPreparation.NormalizeAccount(Iban) || !TransferPreparation.ValidIban(Iban) ||
           !Iban.Substring(2,2).All(char.IsAsciiDigit) || !Iban.Substring(4,4).All(char.IsAsciiLetterUpper) || !Iban.Substring(8,3).All(char.IsAsciiDigit))
            throw new InvalidDataException("راجع المستفيد والمبلغ والمصرف والآيبان والسويفت.");
    }
    public void ValidateForTransfer(){
        Validate();
        if(!TransferPreparation.SwiftMatchesIban(Iban,Bic))throw new InvalidDataException("رمز SWIFT لا يطابق مصرف الآيبان.");
    }
    [System.Text.Json.Serialization.JsonIgnore]
    public string BankCode => Iban.Substring(4, 4);
}

public static class BankCsvWorkbook
{
    static readonly string[][] Headings = [
        ["اسم المستلم", "اسم المستفيد", "Beneficiary Name"], ["المبلغ المدفوع", "المبلغ", "Amount"],
        ["المصرف", "اسم المصرف", "Bank"], ["سوفت كود", "سويفت كود", "سويفت", "رمز السويفت", "SWIFT", "SWIFT Code", "BIC", "Receiver BIC"],
        ["رقم الايبان", "ايبان", "IBAN", "Beneficiary Account"]
    ];
    static string Key(string value) => PayrollAnalysis.Normalize(value).Trim().ToLowerInvariant();
    public static List<BankCsvPayment> Read(string path)
    {
        using var file = File.OpenRead(path);
        if (file.Length > 32 * 1024 * 1024) throw new InvalidDataException("ملف Excel كبير جداً.");
        using (var archive = new ZipArchive(file, ZipArchiveMode.Read, true))
            if (archive.Entries.Sum(e => e.Length) > 128 * 1024 * 1024) throw new InvalidDataException("ملف Excel كبير جداً.");
        file.Position = 0;
        using var reader = PayrollSpreadsheet.OpenWorkbook(file);
        var payments = new List<BankCsvPayment>();
        do {
            int[]? columns = null;
            decimal sum = 0;
            string Cell(int index) => index < reader.FieldCount ? Convert.ToString(reader.GetValue(index), CultureInfo.InvariantCulture)?.Trim() ?? "" : "";
            InvalidDataException Error(string reason) => new($"ورقة {reader.Name}، الصف {reader.Depth + 1}. {reason}");
            while (reader.Read()) {
                var cells = Enumerable.Range(0, reader.FieldCount).Select(Cell).ToArray();
                if (columns == null) {
                    var keys = cells.Select(Key).ToArray();
                    var matches = Headings.Select(aliases => Enumerable.Range(0, keys.Length).Where(i => aliases.Any(a => Key(a) == keys[i])).ToArray()).ToArray();
                    if (matches.Count(m => m.Length > 0) < 3) continue;
                    int invalid = Array.FindIndex(matches, m => m.Length != 1);
                    if (invalid >= 0) throw Error(matches[invalid].Length == 0
                        ? $"عمود «{Headings[invalid][0]}» مفقود." : $"عنوان العمود «{Headings[invalid][0]}» مكرر.");
                    columns = matches.Select(m => m[0]).ToArray();
                    continue;
                }
                if (cells.All(string.IsNullOrEmpty)) continue;
                var values = columns.Select(Cell).ToArray();
                var amount = PayrollSpreadsheet.ParseMoney(values[1]);
                if (values[3] == "" && values[4] == "") {
                    var labels = cells.Where((v, i) => i != columns[1] && v.Length > 0).Select(Key).ToArray();
                    if (labels.Length == 1 && (labels[0] == Key("المجموع") || labels[0] == Key("الاجمالي"))) {
                        if (amount != sum) throw Error("المجموع لا يطابق مبالغ الحوالات في الورقة.");
                        continue;
                    }
                }
                if (!TransferPreparation.SafeField(values[0]) || values[2] == "") throw Error("راجع اسم المستلم والمصرف.");
                if (amount is null or <= 0 or > 999999999999999m || decimal.Truncate(amount.Value) != amount) throw Error("راجع المبلغ المدفوع بالدينار.");
                var iban = TransferPreparation.NormalizeAccount(values[4]);
                var bic = values[3].ToUpperInvariant();
                if (iban.Length == 0) throw Error("خانة الآيبان فارغة.");
                if (iban.Length != 23) throw Error($"طول الآيبان العراقي ٢٣ خانة. عدد الخانات في الملف: {iban.Length}.");
                if (!TransferPreparation.ValidIban(iban) || !iban.Substring(2, 2).All(char.IsAsciiDigit) ||
                    !iban.Substring(4, 4).All(char.IsAsciiLetter) || !iban.Substring(8, 3).All(char.IsAsciiDigit))
                    throw Error("الآيبان غير صالح. تحقّق من حروفه وأرقامه.");
                if (bic.Length == 0) throw Error("خانة السويفت (SWIFT) فارغة.");
                if (!TransferPreparation.ValidSwift(bic)) throw Error("صيغة السويفت غير صالحة. راجع الرمز المصرفي المكوّن من ٨ أو ١١ خانة.");
                if (!TransferPreparation.SwiftMatchesIban(iban,bic)) throw Error("رمز SWIFT لا يطابق مصرف الآيبان.");
                if (payments.Count >= 100000) throw Error("تجاوز الملف عدد الحوالات المدعوم.");
                payments.Add(new(values[0], (long)amount.Value, values[2], bic, iban));
                sum += amount.Value;
            }
        } while (reader.NextResult());
        if (payments.Count == 0) throw new InvalidDataException("لم توجد حوالات تحت عناوين اسم المستلم والمبلغ والمصرف وسوفت كود ورقم الايبان.");
        return payments;
    }

    public static void ValidatePayer(string payer,string account,string information){
        if(string.IsNullOrWhiteSpace(payer) || !TransferPreparation.SafeField(payer) || string.IsNullOrWhiteSpace(information) || !TransferPreparation.SafeField(information) || string.IsNullOrEmpty(account) || !TransferPreparation.ValidIban(account))
            throw new InvalidDataException("راجع اسم الجهة الدافعة ورقم IBAN للدافع وبيانات الحوالة.");
    }

    static string FileName(string bank,string code)
    {
        var label=System.Text.RegularExpressions.Regex.Replace(bank.Split('/')[0],@"[^\p{L}\p{M}\p{Nd}()]+"," ").Trim();
        var shortName=string.Concat(label.EnumerateRunes().Take(48)).TrimEnd();
        return (shortName.Length==0?"مصرف":shortName)+" - "+code+".csv";
    }

    public static Dictionary<string, byte[]> Files(IReadOnlyList<BankCsvPayment> rows, string payer, string account, string information, DateOnly date)
    {
        payer = payer.Trim(); information = information.Trim();
        if(rows.Count==0)throw new InvalidDataException("الدفعة فارغة.");
        account=TransferPreparation.NormalizeAccount(account);
        ValidatePayer(payer,account,information);
        string day = date.ToString("yyyyMMdd", CultureInfo.InvariantCulture);
        var groups = new Dictionary<string, List<string>>();
        var filenames = new Dictionary<string, string>();
        for (int i = 0; i < rows.Count; i++) {
            var row = rows[i];
            try { row.ValidateForTransfer(); }
            catch(InvalidDataException e){throw new InvalidDataException($"السجل {i+1} · {e.Message}",e);}
            if (!groups.TryGetValue(row.BankCode, out var lines)) {
                groups[row.BankCode] = lines = [TransferPreparation.CsvHeader];
                filenames[row.BankCode] = FileName(row.Bank, row.BankCode);
            }
            string prefix = row.BankCode == "RAFB" ? "30000" : "20000";
            lines.Add(TransferPreparation.BankRow(day + prefix + (i + 1).ToString(CultureInfo.InvariantCulture), day,
                payer, account, row.Amount, row.Bic, row.Beneficiary, row.Iban, information));
        }
        return groups.ToDictionary(g => filenames[g.Key], g => Encoding.UTF8.GetBytes(string.Join("\r\n", g.Value)));
    }
}
