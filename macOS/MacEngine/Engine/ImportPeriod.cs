using System.Globalization;
using System.Text.RegularExpressions;
using AnbarPayroll;
using A=SalaryDesktop.Core;

// Only inspect labels, sheet headings and explicit period columns. Payroll rows
// contain identifiers, amounts and other dates unrelated to the import month.
static class ImportPeriod
{
    public static (int Period,string Source) Read(string path,string filename)
    {
        var months=new HashSet<int>();
        var years=new HashSet<int>();
        string source="";
        int current=DateTime.Today.Year;
        void Add(string text,string origin,bool monthCell=false)
        {
            if(string.IsNullOrWhiteSpace(text))return;
            var key=Arabic.Key(text);
            var compact=Regex.Match(key,@"(?<!\d)((?:19|20|21)\d{2}|2200)(0[1-9]|1[0-2])(?!\d)");
            if(compact.Success)key=key.Replace(compact.Value,compact.Groups[1].Value+" "+compact.Groups[2].Value);
            var tokens=Regex.Split(key,@"[^\p{L}\d]+").Where(t=>t.Length>0).ToArray();
            var numbers=tokens.Select(t=>int.TryParse(t,out var n)?n:0).ToArray();
            var named=tokens.Select((t,i)=>char.IsLetter(t[0])
                ? Arabic.Period(t+(i+1<tokens.Length && char.IsLetter(tokens[i+1][0]) ? " "+tokens[i+1]:""),current):0)
                .Where(p=>p>0).Select(p=>p%100).Distinct().ToArray();
            // A full date is not reliable evidence of a salary period.
            var numeric=numbers.Where(n=>n>0 && n<1900).ToArray();
            var year=numbers.Where(n=>n is >=1900 and <=2200).Distinct().ToArray();
            if(named.Length==0 && numeric.Length==1 && (year.Length>0 || monthCell) && numeric[0]<=12)
                named=[numeric[0]];
            if(named.Length==0)return;
            months.UnionWith(named);
            years.UnionWith(year);
            source=origin;
        }
        Add(Path.GetFileNameWithoutExtension(filename),"filename");
        using var stream=File.OpenRead(path);
        using var reader=A.PayrollSpreadsheet.OpenWorkbook(stream);
        int total=0;
        int? columnPeriod=null;
        do {
            int month=-1,year=-1,row=0;
            string? previous=null;
            var titles=new List<string>();
            while(reader.Read()){
                if(++row>200000 || ++total>500000 || reader.FieldCount>500)throw new InvalidDataException("تجاوز الملف حدود قراءة الشهر.");
                string Cell(int i)=>i<0 || i>=reader.FieldCount ? "":Convert.ToString(reader.GetValue(i),CultureInfo.InvariantCulture)?.Trim()??"";
                if(month<0){
                    if(row>20)break;
                    var cells=Enumerable.Range(0,reader.FieldCount).Select(Cell).ToArray();
                    var (_,_,amount)=A.PayrollSpreadsheet.MonthlyColumns(cells.Select(A.PayrollAnalysis.Normalize).ToArray());
                    if(amount<0){
                        titles.Add(string.Join(" ",cells.Where(v=>v.Length>0)));
                        continue;
                    }
                    Add(reader.Name??"","sheet");
                    foreach(var title in titles)Add(title,"heading");
                    month=Array.FindIndex(cells,v=>Arabic.Key(v) is "الشهر" or "شهر" or "شهر الراتب" or "شهر الاستقطاع" or "month" or "الفتره");
                    if(month<0)break;
                    year=Array.FindIndex(cells,v=>Arabic.Key(v) is "السنه" or "سنه" or "العام" or "year");
                    continue;
                }
                if(month>=reader.FieldCount)continue;
                string value=reader.GetValue(month) is DateTime date ? date.ToString("yyyy MM",CultureInfo.InvariantCulture):Cell(month)+" "+Cell(year);
                if(value==previous || string.IsNullOrWhiteSpace(value))continue;
                previous=value;
                var parsed=Arabic.Period(value,current);
                if(parsed==0 && int.TryParse(Arabic.Digits(value),out var m) && m is >=1 and <=12)parsed=current*100+m;
                if(parsed>0){
                    if(columnPeriod.HasValue && columnPeriod!=parsed)
                        throw new InvalidDataException("الملف يجمع سجلات لأكثر من شهر. افصل الأشهر قبل الاستيراد.");
                    columnPeriod=parsed;
                }
                Add(value,"column",true);
            }
        }while(reader.NextResult());
        if(months.Count>1 || years.Count>1)return (0,"conflict");
        if(months.Count==0)return (0,"");
        return ((years.Count==0?current:years.Single())*100+months.Single(),years.Count==0?"assumedYear":source);
    }
}
