using System.Buffers.Binary;
using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using A=SalaryDesktop.Core;

namespace AnbarPayroll;
public sealed record RefundPayee(string Name,string Rank,string Workplace,string Month,string Iban,string Bank,string Bic,long Amount,JsonObject? Original=null){
    public string BicState {get;init;}="value";
}
public sealed record RefundBank(string Code,string Name,string Bic,List<RefundPayee> People){public long Total=>People.Sum(p=>p.Amount);}
public sealed record RefundBatch(string Id,string Source,DateOnly Date,string Payer,string Account,List<RefundPayee> People,JsonObject? Original=null,string? ArchiveId=null)
{
    public string? ArchiveDigest {get;init;}
    public static RefundPayee Employee(A.Employee e){
        var fields=WorkReports.Fields(e);
        string Get(string label)=>fields.GetValueOrDefault(Arabic.Key(label))??"";
        string Format(string v)=>A.TransferPreparation.NormalizeAccount(string.Concat(v.Where(c=>CharUnicodeInfo.GetUnicodeCategory(c)!=UnicodeCategory.Format)));
        string HeaderKey(string t)=>string.Concat(Arabic.Key(t).Where(char.IsLetterOrDigit));
        var bicKeys=new[]{"الرفرنس", "رفرنس", "SWIFT", "BIC", "SWIFT Code", "BIC Code", "SWIFT/BIC", "BIC/SWIFT", "Receiver BIC", "Bank BIC",
        "Bank Swift Code", "Branch BIC", "Branch Swift Code", "Beneficiary BIC",
        "سويفت", "سوفت", "سويفت كود", "سوفت كود", "رمز السويفت", "رمز السوفت",
        "رمز سويفت", "رمز سوفت", "كود السويفت", "كود السوفت", "السويفت كود", "السوفت كود",
        "السويفت", "السوفت", "سويفت المصرف", "سوفت المصرف", "سويفت الفرع", "سوفت الفرع",
        "رمز السويفت للمصرف", "رمز السويفت للفرع", "رمز SWIFT", "رمز BIC"}.Select(HeaderKey).ToHashSet();
        bool found=false;var codes=new HashSet<string>();
        void Add(string key,string value){if(!bicKeys.Contains(HeaderKey(key)))return;found=true;var code=Arabic.Digits(string.Concat(value.Where(c=>CharUnicodeInfo.GetUnicodeCategory(c)!=UnicodeCategory.Format)).Trim()).ToUpperInvariant();if(code.Length>0&&code!="0")codes.Add(code);}
        if(e.RawColumns!=null){using var doc=JsonDocument.Parse(e.RawColumns);foreach(var (k,v) in doc.RootElement.GetProperty("headers").EnumerateArray().Zip(doc.RootElement.GetProperty("values").EnumerateArray()))Add(k.GetString()!,v.GetString()!);}
        if(e.Details!=null)foreach(var (k,v) in JsonSerializer.Deserialize<Dictionary<string,string>>(e.Details)!)Add(k,v);
        return new(e.Name,e.Rank,e.Workplace,e.Month,Format(Get("IBAN")),Get("توطين المصرف"),codes.Count==1?codes.Single():"",0){BicState=codes.Count==1?"value":codes.Count>1?"conflicting":found?"empty":"missingColumn"};
    }
    public static long ParseAmount(string text){
        var clean=Arabic.Digits(text.Trim()).Replace('٬',',');
        if(!System.Text.RegularExpressions.Regex.IsMatch(clean,@"^(?:[0-9]+|[0-9]{1,3}(?:,[0-9]{3})+)$")||
            !long.TryParse(clean.Replace(",",""),NumberStyles.None,CultureInfo.InvariantCulture,out var amount)||amount is <=0 or >999_999_999_999_999)
            throw new InvalidDataException("أدخل مبلغاً صحيحاً بالدينار.");
        return amount;
    }
    public RefundBatch SetSearchAmount(RefundPayee candidate,long amount){
        if(ArchiveId is not (null or "draft") || !A.TransferPreparation.ValidIban(candidate.Iban) ||
            People.Any(p=>p.Month!=candidate.Month) || amount is <=0 or >999_999_999_999_999)
            throw new InvalidDataException("راجع المسودة وشهر الراتب والمبلغ وآيبان المنتسب.");
        var next=People.ToList();
        var position=next.FindIndex(p=>p.Iban==candidate.Iban);
        if(position<0)next.Add(candidate with{Amount=amount});
        else{
            var prior=next[position];
            if(prior.Name!=candidate.Name || prior.Rank!=candidate.Rank || prior.Workplace!=candidate.Workplace ||
                prior.Bank!=candidate.Bank || prior.Bic!=candidate.Bic || prior.BicState!=candidate.BicState)
                throw new InvalidDataException("الحساب موجود ببيانات مختلفة. راجع المنتسب في مسودة الإعادة.");
            next[position]=prior with{Amount=amount};
        }
        return this with{People=next,ArchiveId="draft"};
    }
    public const string Copies="نسخة منه إلى\nشعبة المصروفات / شعبة الموازنة / شعبة الرواتب / إجراء اللازم والمتابعة.";
    static JsonObject DefaultLetter()=>new(){["header"]=A.LetterTemplate.StandardHeading,["number"]="١‏/٢٢/ح/",["recipient"]="مصرف الرافدين / فرع الأنبار",["first"]="",["second"]="",["third"]="",["signatureOffset"]=0,["footer"]=Copies};
    internal static JsonObject DefaultLetters()=>new(){["rafidain"]=DefaultLetter(),["otherBanks"]=DefaultLetter()};
    public RefundBatch SeedCommittee(Func<string,A.LetterTemplate> read){
        var data=Original?.DeepClone().AsObject()??new JsonObject();
        data["letters"]??=DefaultLetters();
        foreach(var (key,group) in new[]{("rafidain","rafidain_group"),("otherBanks","other_banks_group")}){
            var entry=data["letters"]![key]??=DefaultLetter();
            var committee=read(group);
            entry["first"]=committee.FirstSigner;
            entry["second"]=committee.SecondSigner;
            entry["third"]=committee.ThirdSigner;
            if(entry["template"] is JsonObject form){
                form["firstSigner"]=committee.FirstSigner;
                form["secondSigner"]=committee.SecondSigner;
                form["thirdSigner"]=committee.ThirdSigner;
            }
        }
        return this with{Original=data};
    }
    public A.GroupLetterSettings LetterStyle(bool rafidain,A.GroupLetterSettings fallback){
        if(Original?["letters"]?[rafidain?"rafidain":"otherBanks"] is not JsonObject saved)return fallback with{Header=Store.RefundHeading(fallback.Header),Footer=Copies,BodyTemplate=null};
        var template=saved["template"]?.Deserialize<A.LetterTemplate>(A.LetterTemplate.Json)??new A.LetterTemplate{Title="إعادة المبالغ",Recipient=(string?)saved["recipient"]??"مصرف الرافدين / فرع الأنبار"};
        return fallback with{BodyMonth=template.BodyMonth,OutgoingMonth=template.Style().OutgoingMonth,Template=template with{Recipient=(string?)saved["recipient"]??template.Recipient},BodyTemplate=null,Header=Store.RefundHeading((string?)saved["header"]??fallback.Header),First=(string?)saved["first"]??fallback.First,Second=(string?)saved["second"]??fallback.Second,
            Third=(string?)saved["third"]??fallback.Third,SignatureOffset=(int?)saved["signatureOffset"]??fallback.SignatureOffset,Footer=Copies};
    }
    public RefundBatch WithLetter(bool rafidain,A.GroupLetterSettings style){
        var data=Original?.DeepClone().AsObject()??new();data["letters"]??=DefaultLetters();var letters=data["letters"]!.AsObject();
        var key=rafidain?"rafidain":"otherBanks";
        letters[key]??=DefaultLetter();
        var letter=letters[key]!.AsObject();
        letter["header"]=style.Header;letter["first"]=style.First;letter["second"]=style.Second;letter["third"]=style.Third;letter["signatureOffset"]=style.SignatureOffset;letter["footer"]=Copies;
        if(style.Template!=null){letter["template"]=JsonSerializer.SerializeToNode(style.Template,A.LetterTemplate.Json);letter["recipient"]=style.Template.Recipient;}
        return this with{Original=data};
    }
    public List<RefundBank> Groups(){
        static bool Safe(string s)=>s.Trim().Length>0&&s.IndexOfAny(['|','\n','\r','"'])<0;
        if(!A.TransferPreparation.ValidIban(Account)||!Safe(Payer)||Source.Length>0&&!Safe(Source)||People.Count==0)throw new InvalidDataException("أكمل بيانات الجهة الدافعة والمستفيدين.");
        var rows=new Dictionary<string,List<RefundPayee>>();var seen=new HashSet<string>();long sum=0;
        foreach(var p in People){
            if(!Safe(p.Name)||!A.TransferPreparation.ValidIban(p.Iban)||p.Iban==Account||!seen.Add(p.Iban)||!A.TransferPreparation.SwiftMatchesIban(p.Iban,p.Bic)||p.Amount<=0||p.Amount>999_999_999_999_999L-sum)throw new InvalidDataException("راجع المبلغ والسويفت وتفرّد آيبان "+p.Name);
            sum+=p.Amount;var bank=p.Iban.Substring(4,4);if(!rows.TryGetValue(bank,out var list))rows[bank]=list=[];list.Add(p);
        }
        return rows.OrderBy(p=>p.Key,StringComparer.Ordinal).Select(pair=>{
            var saved=Original?["banks"]?[pair.Key];var preferred=(string?)saved?["bic"];
            var name=pair.Key=="RAFB"?"مصرف الرافدين / فرع المستنصر":(string?)saved?["name"]??pair.Value.Select(p=>p.Bank).FirstOrDefault(Safe)??"";
            if(!Safe(name))throw new InvalidDataException("راجع اسم المصرف "+pair.Key);
            var bic=pair.Key=="RAFB"?"RAFBIQB1098":pair.Value.GroupBy(p=>p.Bic).OrderByDescending(g=>g.Count()).ThenByDescending(g=>g.Key==preferred).ThenBy(g=>g.Key,StringComparer.Ordinal).First().Key;
            return new RefundBank(pair.Key,name,bic,pair.Value);
        }).ToList();
    }
    internal static string Reference(DateOnly date,string account,string iban,long amount,string source,string bic){
        var day=date.ToString("yyyyMMdd",CultureInfo.InvariantCulture);
        var reason="إعادة مبالغ زائدة في التسديد"+(source.Length>0?" - "+source:"");
        var hash=SHA256.HashData(Encoding.UTF8.GetBytes(string.Join('|',day,account,iban,amount.ToString(CultureInfo.InvariantCulture),reason,bic)));
        return day+(iban.Substring(4,4)=="RAFB"?"30000":"20000")+"0"+BinaryPrimitives.ReadUInt64BigEndian(hash).ToString(CultureInfo.InvariantCulture);
    }
    public byte[] Csv(RefundBank group,DateOnly exportDay){
        var day=exportDay.ToString("yyyyMMdd",CultureInfo.InvariantCulture);
        var lines=new List<string>{RefundRecovery.Header};
        foreach(var p in group.People){
            if(!A.TransferPreparation.ValidIban(p.Iban)||!A.TransferPreparation.SwiftMatchesIban(p.Iban,p.Bic))
                throw new InvalidDataException("راجع الآيبان ورمز SWIFT في الإعادة.");
            var amount=p.Amount.ToString(CultureInfo.InvariantCulture);
            string reference=Reference(exportDay,Account,p.Iban,p.Amount,Source,p.Bic);
            var recovered=p.Original?["recoveredReference"];if((string?)recovered?["computed"]==reference&&((string?)recovered?["original"]) is {} original&&original.All(char.IsAsciiDigit))reference=original;
            lines.Add(string.Join('|',reference,day,Payer,Account,amount,"IQD",p.Bic,p.Name,p.Iban,"اعادة مبالغ تنفيذ","SLEV"));
        }
        return Encoding.UTF8.GetBytes(string.Join("\r\n",lines));
    }
    public A.ReportSheet ListSheet(string header,IReadOnlyList<RefundBank> banks,bool showWorkplace=false){
        A.ReportColumn[] columns=[new("ت",5,A.ReportColumnKind.Serial),new("اسم المنتسب",32,A.ReportColumnKind.Text),
            new("المبلغ",16,A.ReportColumnKind.Amount),new("آيبان المنتسب",35,A.ReportColumnKind.Text),new(showWorkplace?"محل العمل":"المصرف",30,A.ReportColumnKind.Text)];
        // Summary amounts are display values. Only individual payments feed the total.
        var rows=banks.Select(b=>new[]{"",b.Name,A.ReportSheet.Money(b.Total),b.People.Count.ToString(),b.Bic}).ToList();
        rows.Add(columns.Select(c=>c.Title).ToArray());
        var amounts=Enumerable.Repeat(0m,rows.Count).ToList();
        foreach(var bank in banks)foreach(var p in bank.People){
            var last=showWorkplace?(string.IsNullOrWhiteSpace(p.Workplace)?"—":p.Workplace):bank.Name;
            rows.Add(["",p.Name,"",p.Iban,last]);
            amounts.Add(p.Amount);
        }
        var title="كشف إعادة المبالغ";
        if(!string.IsNullOrWhiteSpace(Source) && Source.Trim()!=header.Trim())title+=" — "+Source.Trim();
        return new(header,title,columns,rows,amounts,ForcePortrait:true){
            StatementDate=Date.ToString("yyyy/MM/dd",CultureInfo.InvariantCulture),BoldDetailRows=true,IsRefundRoster=true,
            SummaryCount=banks.Count,SummaryTitles=["ت","ملخص المصارف","المبلغ","عدد المنتسبين","SWIFT"]};
    }
    public const string RefundBody="نرجو تحويل مبلغ قدره ({{المبلغ}}) ({{كتابة}}) لا غيرها من حسابنا المرقم ({{الحساب}}) المفتوح لديكم {{الوجهة}}، والذي يمثل إعادة مبالغ{{المصدر}} لمنتسبي قيادة شرطة محافظة الأنبار والبالغ عددهم ({{العدد}})، وتزويدنا بالإشعار اللازم بذلك.";
    // Older batches stored an editor hint or a group-letter body. Only refund drafts have these slots.
    static string BodyFor(A.GroupLetterSettings style){
        var text=style.Template?.Body;
        return text!=null && text.Contains("{{الوجهة}}") ? text : RefundBody;
    }
    public static A.LetterTemplate RefundEditor(A.GroupLetterSettings style) =>
        A.LetterTemplate.From(style,"إعادة المبالغ",RefundBody) with{
            Header=Store.RefundHeading(style.Header),Title="إعادة المبالغ",Number="١‏/٢٢/ح/",Subject="تحويل مبلغ",Attachments="١. قرص CD",
            Footer=Copies,Body=BodyFor(style),BodyMonth=null};
    public static void ValidateRefundTemplate(A.LetterTemplate t){
        t.Validate(false);
        if(string.IsNullOrWhiteSpace(t.Header)||string.IsNullOrWhiteSpace(t.Recipient))
            throw new InvalidDataException("أكمل ترويسة الكتاب والجهة المخاطبة.");
        CheckRefundBody(t.Body);
    }
    static void CheckRefundBody(string body){
        foreach(string field in new[]{"المبلغ","كتابة","الحساب","الوجهة","المصدر","العدد"}){
            var token="{{"+field+"}}";
            if(body.IndexOf(token,StringComparison.Ordinal)<0 || body.IndexOf(token,StringComparison.Ordinal)!=body.LastIndexOf(token,StringComparison.Ordinal))
                throw new InvalidDataException("يجب أن يظهر الحقل "+token+" مرة واحدة في متن الإعادة.");
            body=body.Replace(token,"");
        }
        if(body.Contains('{')||body.Contains('}'))throw new InvalidDataException("راجع الحقول بين الأقواس في متن الإعادة.");
    }
    public byte[] Letter(IReadOnlyList<RefundBank> groups,A.GroupLetterSettings style,A.LetterFonts fonts){
        long sum=groups.Sum(g=>g.Total);int count=groups.Sum(g=>g.People.Count);bool raf=groups[0].Code=="RAFB";
        string Dest()=>raf?"إلى حساب "+groups[0].Name+" المرقم ("+groups[0].Bic+") وحسب ما مؤشر في قرص CD":groups.Count==1?"إلى حساب "+groups[0].Name+"، رمز السويفت ("+groups[0].Bic+")، وحسب ما مؤشر في ملف CSV المرفق":"إلى حسابات المصارف المبينة في الجدول أدناه وحسب ما مؤشر في ملفات CSV المرفقة";
        var dates=A.LetterDates.Resolve(style);
        var pattern=BodyFor(style);
        CheckRefundBody(pattern);
        var body=System.Text.RegularExpressions.Regex.Replace(pattern,@"\{\{([^{}]+)\}\}",m=>m.Groups[1].Value switch{
            "المبلغ"=>Arabic.Eastern(Arabic.Money(sum)), "كتابة"=>A.ArabicAmountWords.Dinars(sum),
            "الحساب"=>Account, "الوجهة"=>Dest(), "المصدر"=>Source.Length>0?" من "+Source:"",
            "العدد"=>Arabic.Eastern(count.ToString()), _=>throw new InvalidDataException("حقل غير معروف في متن الإعادة.")
        });
        string recipient=style.Template?.Recipient??(string?)Original?["letters"]?[raf?"rafidain":"otherBanks"]?["recipient"]??"مصرف الرافدين / فرع الأنبار";
        var blocks=A.AdaptiveLetterPdf.Opening(style with{Header=Store.RefundHeading(style.Header),Number="١‏/٢٢/ح/",Template=null},dates.Outgoing,body,recipient);
        if(!raf){var rows=groups.Select((g,i)=>new[]{Arabic.Eastern((i+1).ToString()),g.Name,Arabic.Eastern(Arabic.Money(g.Total)),Arabic.Eastern(g.People.Count.ToString()),g.Bic}).ToList();
            if(groups.Count>1)rows.Add(["","المجموع",Arabic.Eastern(Arabic.Money(sum)),Arabic.Eastern(count.ToString()),""]);
            blocks.Add(A.LetterBlock.Of(new A.LetterTable(["ت","اسم المصرف","المبلغ","عدد المنتسبين","Receiver BIC"],rows,"Arial",19,[1,8,5,4,5],BoldLastRow:groups.Count>1)));}
        blocks.Add(A.LetterBlock.Of(new A.LetterParagraph("المرفقات:\n١. قرص CD",HalfPoints:22)));
        blocks.Add(new[]{style.First,style.Second,style.Third}.All(string.IsNullOrWhiteSpace)
            ? A.LetterBlock.Of(new A.LetterTable([], [new[]{"","",""}], "Times New Roman",32,ShowBorders:false))
            : A.AdaptiveLetterPdf.Signatures(style,dates.Committee));blocks.Add(A.AdaptiveLetterPdf.Footer(style with{Footer="نسخة منه إلى\nشعبة المصروفات / شعبة الموازنة / شعبة الرواتب / إجراء اللازم والمتابعة."}));
        return A.AdaptiveLetterPdf.Write(blocks,fonts,false,style.SignatureOffset,[Account,sum.ToString(CultureInfo.InvariantCulture)],style.Template is {} template ? template with{Attachments=null} : null,singlePageBankRefund:!raf);
    }
}
public sealed partial class Store
{
    internal static RefundBatch ReadRefund(byte[] contents,string id){
        try{
            if(JsonNode.Parse(contents) is not JsonObject data)throw new InvalidDataException("تعذّرت قراءة دفعة إعادة المبالغ.");
            return DecodeRefund(data,id);
        }catch(Exception ex) when(ex is JsonException or InvalidOperationException or FormatException or ArgumentException or OverflowException){
            throw new InvalidDataException("تعذّرت قراءة بيانات دفعة إعادة المبالغ في النسخة.",ex);
        }
    }
    public static RefundBatch DecodeRefund(JsonObject data,string? archiveId=null){
        static InvalidDataException Invalid(string key)=>new("حقل غير صالح في دفعة إعادة المبالغ · "+key);
        static string Required(JsonNode obj,string key)=>obj[key] is JsonValue v && v.TryGetValue<string>(out var text)?text:throw Invalid(key);
        string batchId=Required(data,"batchID");
        if(!Guid.TryParse(batchId,out _))throw Invalid("batchID");
        if(data["date"] is not JsonValue time || !time.TryGetValue<double>(out var seconds) || !double.IsFinite(seconds))throw Invalid("date");
        var date=AppleEpoch.AddSeconds(seconds).ToLocalTime();
        if(data["banks"] is not JsonObject banks)throw Invalid("banks");
        foreach(var (_,bank) in banks){
            if(bank is not JsonObject info)throw Invalid("banks");
            Required(info,"name");Required(info,"bic");
        }
        if(data["letters"] is not JsonObject letters)throw Invalid("letters");
        foreach(var key in new[]{"rafidain","otherBanks"}){
            if(letters[key] is not JsonObject letter)throw Invalid(key);
            foreach(var field in new[]{"header","number","recipient","first","second","third","footer"})Required(letter,field);
            if(letter["signatureOffset"] is not JsonValue offset || !offset.TryGetValue<int>(out _))throw Invalid("signatureOffset");
            if(letter["template"] is {} template)template.Deserialize<A.LetterTemplate>(A.LetterTemplate.Json);
        }
        if(data["rows"] is not JsonArray rows)throw Invalid("rows");
        var entries=new List<RefundPayee>();
        foreach(var element in rows){
            if(element is not JsonObject row || row["candidate"] is not JsonObject c || c["person"] is not JsonObject p)throw Invalid("candidate");
            if(c["id"] is null)throw Invalid("candidate.id");
            if(row["recoveredReference"] is {} recovered){
                Required(recovered,"computed");Required(recovered,"original");
            }
            // Preserve unfinished amounts and payroll warnings in editable drafts.
            var parsed=A.PayrollSpreadsheet.ParseMoney(Required(row,"amount"));
            long value=parsed is >0 and <=999_999_999_999_999m && parsed==decimal.Truncate(parsed.Value)?(long)parsed.Value:0;
            if(p["payrollBIC"] is not JsonObject code || code.Count!=1 || code.First().Value is not JsonObject info)
                throw Invalid("payrollBIC");
            var state=code.First().Key;
            var bic=state switch{
                "value"=>Required(info,"_0"),
                "empty" or "conflicting" or "missingColumn"=>"",
                _=>throw Invalid("payrollBIC")
            };
            entries.Add(new(Required(p,"name"),Required(p,"rank"),Required(p,"workplace"),Required(c,"month"),Required(p,"iban"),Required(p,"bank"),bic,value,row){BicState=state});
        }
        return new(batchId,Required(data,"source"),DateOnly.FromDateTime(date),Required(data,"payer"),Required(data,"account"),entries,data,archiveId);
    }
    public List<RefundBatch> Refunds(string? selected=null){
        var result=new List<RefundBatch>();using var zip=System.IO.Compression.ZipFile.OpenRead(Archive);
        Records(zip,"refunds.jsonl",line=>{
            if(selected!=null && line.GetProperty("id").GetString()!=selected)return;
            var bytes=line.GetProperty("contents").GetBytesFromBase64();
            result.Add(ReadRefund(bytes,line.GetProperty("id").GetString()!) with {ArchiveDigest=Convert.ToHexStringLower(SHA256.HashData(bytes))});
        });return result.OrderByDescending(b=>b.Date).ToList();
    }
    // Preserve original timestamps, payroll identities and all other batch fields.
    public string SaveRefundTemplate(RefundBatch batch,string? revision,bool raf,A.LetterTemplate template){
        if(batch.Original==null || batch.ArchiveId is null or "draft")throw new InvalidDataException("افتح دفعة محفوظة.");
        RefundBatch.ValidateRefundTemplate(template);
        var updated=batch.WithLetter(raf,template.Style());
        if(bookWorkspace){
            var contents=JsonSerializer.SerializeToUtf8Bytes(updated.Original,IosJson);
            return Install(Archive,null,default,true,revision,changeSupportingFiles:path=>
                PatchSupportingEntries(path,(zip,manifest,updates)=>{
                    const string file="refunds.jsonl";
                    using var output=new MemoryStream();
                    bool found=false;
                    Records(zip,file,row=>{
                        var id=row.GetProperty("id").GetString();
                        if(id==batch.ArchiveId){
                            var old=row.GetProperty("contents").GetBytesFromBase64();
                            if(found || Convert.ToHexStringLower(SHA256.HashData(old))!=batch.ArchiveDigest)
                                throw new InvalidDataException("تغيّرت الدفعة. أعد فتح الكتاب.");
                            found=true;
                            ReadRefund(contents,id!);
                            JsonSerializer.Serialize(output,new{id,contents});
                        }else JsonSerializer.Serialize(output,row);
                        output.WriteByte(10);
                    });
                    if(!found)throw new InvalidDataException("لم تعد الدفعة موجودة.");
                    updates[file]=output.ToArray();
                }));
        }
        return Rewrite(revision,null,null,refunds:new Dictionary<string,byte[]?>{
            [batch.ArchiveId]=JsonSerializer.SerializeToUtf8Bytes(updated.Original,IosJson)});
    }
    public string SaveRefund(RefundBatch batch,string? revision,bool remove=false,bool asDraft=false)
        =>SaveRefund(batch,revision,out _,remove,asDraft);
    public string SaveRefund(RefundBatch batch,string? revision,out string savedKey,bool remove=false,bool asDraft=false){
        if(!remove && !asDraft && (batch.ArchiveId is null or "draft")){
            var used=new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            using var zip=System.IO.Compression.ZipFile.OpenRead(Archive);
            Records(zip,"refunds.jsonl",line=>{
                var keyInFile=line.GetProperty("id").GetString()!;
                if(keyInFile=="draft")return;
                used.Add(keyInFile);
                using var stored=JsonDocument.Parse(line.GetProperty("contents").GetBytesFromBase64());
                used.Add(stored.RootElement.GetProperty("batchID").GetGuid().ToString());
            });
            while(used.Contains(batch.Id))batch=batch with{Id=Guid.NewGuid().ToString().ToUpperInvariant()};
        }
        savedKey=batch.ArchiveId is null or "draft" ? batch.Id : batch.ArchiveId;
        if(asDraft && batch.ArchiveId!="draft")throw new InvalidDataException("اختر مسودة إعادة المبالغ.");
        var key=batch.ArchiveId??batch.Id;
        if(remove)return Rewrite(revision,null,null,refunds:new Dictionary<string,byte[]?>{{key,null}});
        var groups=asDraft?null:batch.Groups();var data=batch.Original?.DeepClone().AsObject()??new();
        data["batchID"]=batch.Id;data["payer"]=batch.Payer;data["account"]=batch.Account;data["source"]=batch.Source;
        data["date"]=(batch.Date.ToDateTime(new TimeOnly(12,0)).ToUniversalTime()-AppleEpoch).TotalSeconds;
        var rows=new JsonArray();int serial=0;string storage=Guid.NewGuid().ToString().ToUpperInvariant();
        foreach(var p in batch.People){
            var row=p.Original?.DeepClone().AsObject()??new();
            if(row["candidate"]==null){
                string pk="p"+(++serial);var identity=SwiftIdentity(storage,pk);
                row["candidate"]=JsonSerializer.SerializeToNode(new{id=identity,month=p.Month,person=new{name=p.Name,rank=p.Rank,workplace=p.Workplace,iban=p.Iban,bank=p.Bank,payrollBIC=new JsonObject{[p.BicState]=p.BicState=="value"?new JsonObject{["_0"]=p.Bic}:new JsonObject()}}});
            }
            if(!asDraft || p.Amount!=0 || row["amount"]==null)row["amount"]=p.Amount.ToString(CultureInfo.InvariantCulture);rows.Add(row);
        }
        data["rows"]=rows;
        if(asDraft){
            data["banks"]??=new JsonObject();
            foreach(var p in batch.People.Where(p=>A.TransferPreparation.ValidIban(p.Iban))){
                var code=p.Iban.Substring(4,4);
                if(code!="RAFB")data["banks"]![code]??=new JsonObject{["name"]=p.Bank,["bic"]=""};
            }
        }else data["banks"]=JsonSerializer.SerializeToNode(groups!.ToDictionary(g=>g.Code,g=>new{name=g.Name,bic=g.Bic}));
        data["letters"]??=RefundBatch.DefaultLetters();
        var recordID=key=="draft"&&!asDraft?batch.Id:key;
        var contents=JsonSerializer.SerializeToUtf8Bytes(data,IosJson);
        ReadRefund(contents,recordID);
        var changes=new Dictionary<string,byte[]?>{[recordID]=contents};
        if(key=="draft"&&!asDraft)changes[key]=null;
        return Rewrite(revision,null,null,refunds:changes);
    }
    static object SwiftIdentity(string storage,string pk)=>new{implementation=new{storeIdentifier=storage,entityName="Employee",primaryKey=pk,isTemporary=false,uriRepresentation="x-coredata://"+storage+"/Employee/"+pk}};
}
