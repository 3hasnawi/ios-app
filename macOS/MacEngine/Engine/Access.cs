using JetDatabaseReader;
using System.Globalization;
using A=SalaryDesktop.Core;
using AnbarPayroll;
internal static class StaffAccess {
    public static IReadOnlyList<A.StaffMember> Read(string file) {
        using var db=AccessReader.Open(file);
        var names=db.ListTables();
        List<Dictionary<string,string>> ReadTable(string table,bool schemaOnly=false){
            using var reader=db.CreateDataReader(table);
            if(reader.FieldCount>500)throw new InvalidDataException("عدد الأعمدة غير مدعوم.");
            var labels=Enumerable.Range(0,reader.FieldCount).Select(reader.GetName).ToArray();
            if(schemaOnly)return [labels.ToDictionary(x=>x,_=>"")];
            var result=new List<Dictionary<string,string>>();
            while(reader.Read()){
                if(result.Count>=500000)throw new InvalidDataException("تجاوز عدد السجلات الحد المدعوم.");
                var row=new Dictionary<string,string>();
                for(int i=0;i<labels.Length;i++)row[labels[i]]=reader.GetValue(i) switch {
                    null or DBNull or byte[]=>"", DateTime date=>date.ToString("yyyy/MM/dd",CultureInfo.InvariantCulture),
                    var v=>Convert.ToString(v,CultureInfo.InvariantCulture)?.Trim()??""};
                result.Add(row);
            }
            return result;
        }
        var main=names.FirstOrDefault(n=>n=="الرئيسي")??names.Where(n=>ReadTable(n,true)[0].ContainsKey("الاسم الكامل")).OrderByDescending(n=>db.GetRealRowCount(n)).FirstOrDefault()??throw new InvalidDataException("لم يُعثر على جدول الملاك الرئيسي.");
            var rows=ReadTable(main);if(rows.Count==0)throw new InvalidDataException("جدول الملاك فارغ.");
            var aliases=new Dictionary<string,string>{{"محافظة السكن","المحافظة"},{"الوكالة او الهيئة","الوكالة"},{"المديرية العامة","المديرية او الهيئة"},{"المنصب الاداري","المناصب"},{"الجهة المنقول اليها","الدائرة المنقول اليها"},{"هل يعمل ضمن مقر المديرية","هل يعمل ضمن المقر"},{"الشهر","شهر الترقية"}};
            foreach(string label in rows[0].Keys.ToArray()){
                string table=aliases.GetValueOrDefault(label,label);
                if(table==main||!names.Contains(table))continue;
                var used=rows.Select(r=>r[label]).Where(v=>v!="").ToHashSet();
                if(used.Count==0||!used.All(v=>long.TryParse(v,out _)))continue;
                var lookup=ReadTable(table);if(lookup.Count==0)continue;
                var columns=lookup[0].Keys;
                string? key=columns.Where(k=>lookup.All(r=>long.TryParse(r[k],out _))&&lookup.Select(r=>r[k]).Distinct().Count()==lookup.Count)
                    .OrderByDescending(k=>lookup.Count(r=>used.Contains(r[k]))).FirstOrDefault();
                string? text=columns.Where(k=>k!=key&&lookup.Any(r=>r[k].Any(char.IsLetter))).OrderByDescending(k=>k==label||k==table).FirstOrDefault();
                if(key==null||text==null)continue;
                var map=lookup.ToDictionary(r=>r[key],r=>r[text]);
                foreach(var row in rows)if(map.TryGetValue(row[label],out var translated)&&translated.Length>0)row[label]=translated;
            }
            return rows.Select(StaffInput.Member).ToArray();

    }
}
