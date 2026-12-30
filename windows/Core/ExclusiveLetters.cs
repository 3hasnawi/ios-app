using System.Text.Json;
using System.Text.Json.Nodes;
using Claunia.PropertyList;
using A=SalaryDesktop.Core;
namespace AnbarPayroll;
public sealed partial class Store
{
    public sealed record BookChoice(string Id,string Title);
    public static List<BookChoice> LinkedBooks(A.BackupSnapshot source,A.TransferEntry entry,IReadOnlyList<A.TransferEntry> rows){
        List<BookChoice> books=[];
        if(entry.Group is A.TransferGroup.Rafidain or A.TransferGroup.OtherBanks)
            books.Add(new("group",entry.Group==A.TransferGroup.Rafidain?"مجموعة الرافدين":"مجموعة الرشيد والمصارف الأخرى"));
        else if(entry.Group==A.TransferGroup.Anbar){
            var refs=new Lazy<IReadOnlyDictionary<string,byte[]>>(()=>A.LetterReferencePack.Read(source));
            string? Reference(string id){
                if(!source.SettingsPlists.ContainsKey("transferReferenceArchiveData"))return null;
                try{return A.LetterReferencePack.IndividualAccount(refs.Value,id,A.TransferPreparation.Payer(source).Iban);}
                catch(InvalidDataException){return null;}
            }
            foreach(string id in new[]{"ramadi","housing","water","rafidain_anbar"})
                if(A.IndividualLetterLinks.Resolve(source,id,rows,()=>Reference(id))?.Id==entry.Id)books.Add(new(id,id));
        }
        foreach(var t in LetterLibrary(source)){
            if(!A.TemplateLetterPdf.MatchesBeneficiary(t,entry))continue;
            if(t.TransferLink!.EntryId==entry.Id || t.TransferLink.EntryId==null && rows.Count(e=>A.TemplateLetterPdf.MatchesBeneficiary(t,e))==1)
                books.Add(new(t.Id.ToString(),t.Title));
        }
        return books;
    }
    public static void RequireExclusive(A.BackupSnapshot source,A.TransferEntry entry,A.TransferSnapshot plan){
        if(LinkedBooks(source,entry,plan.Entries).Count>1)
            throw new InvalidDataException(entry.Title+" · اختر كتاباً واحداً من مراجعة الجهة قبل التصدير.");
    }
    public string ChooseLetter(A.BackupSnapshot source,A.TransferEntry entry,IReadOnlyList<A.TransferEntry> rows,string selected,bool newBuiltin=false){
        if(entry.Month.Length==0 || rows.Count(x=>x.Id==entry.Id && x.Month==entry.Month)!=1 ||
           MonthlyApproval.Read(source).Any(x=>x.Month==entry.Month&&x.CancelledAt==null)||ActiveBatch(source,entry.Month)!=null)
            throw new InvalidDataException("لا يمكن تغيير ربط هذه الدفعة.");
        var choices=LinkedBooks(source,entry,rows);
        if(entry.Group!=A.TransferGroup.Anbar && selected!="group" || !newBuiltin && choices.All(x=>x.Id!=selected))
            throw new InvalidDataException("اختر الكتاب الموافق لتصنيف الحساب.");
        var changes=new Dictionary<string,byte[]>();
        var links=A.IndividualLetterLinks.Read(source);
        var library=LetterData(source,LibraryKey);
        foreach(var c in choices.Where(x=>x.Id!="group"&&x.Id!=selected)){
            if(Guid.TryParse(c.Id,out var id)){
                var item=library["templates"]!.AsArray().Single(x=>x!["id"]!.GetValue<Guid>()==id)!;
                var link=item["transferLink"]!;
                link["inactive"]=true;link["entryId"]=entry.Id;
                changes[LibraryKey]=Plist(new NSData(JsonSerializer.SerializeToUtf8Bytes(library)));
            }else links[c.Id]=(links.GetValueOrDefault(c.Id)??A.IndividualLetterLinks.FromEntry(entry)) with{Inactive=true};
        }
        if(newBuiltin)links[selected]=A.IndividualLetterLinks.FromEntry(entry);
        changes["transferLetterEntityLinks"]=A.IndividualLetterLinks.Encode(links);
        var settings=source.SettingsPlists.ToDictionary();
        foreach(var pair in changes)settings[pair.Key]=pair.Value;
        var proposed=source with{SettingsPlists=settings};
        if(LinkedBooks(proposed,entry,rows) is not [{Id:var winner}]||winner!=selected)
            throw new InvalidDataException("تعذّر تمييز كتاب وحيد لهذه الجهة. راجع المصدر.");
        return SaveUnindexedSettings(source,changes);
    }
}