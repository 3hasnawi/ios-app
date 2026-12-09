using System.Text.Json;
using AnbarPayroll;
using Claunia.PropertyList;
using A=SalaryDesktop.Core;

internal static class LedgerGrowthChecks
{
    static byte[] Plist(NSObject item)
    {
        using var stream=new MemoryStream();
        PropertyListParser.SaveAsBinary(item,stream);
        return stream.ToArray();
    }

    public static void Run()
    {
        byte[] large=new byte[(1<<24)+17];
        large[0]=43;
        large[^1]=71;
        var nested=new NSDictionary();
        nested.Add("first",new NSData(large));
        nested.Add("second",new NSData(large.AsSpan(1).ToArray()));
        nested.Add("end","دفتر");
        var read=(NSDictionary)A.AccountingPlist.Parse(Plist(nested));
        if(!((NSData)read["first"]).Bytes.SequenceEqual(large) || !((NSData)read["second"]).Bytes.AsSpan().SequenceEqual(large.AsSpan(1)) || read["end"].ToString()!="دفتر")
            throw new InvalidDataException("Nested accounting documents were truncated");
        var settings=new Dictionary<string,byte[]>();
        var snap=new A.BackupSnapshot("","",17,[],[],[],0,[],[],settings);
        var date=new DateOnly(2025,1,1);
        var periods=Enumerable.Range(0,5001).Select(i=>new A.BankPeriod(Guid.NewGuid(),"شهر",date,date,i,"","",null,null,[])).ToList();
        settings[A.BankReconciliation.SettingsKey]=A.BankReconciliation.LedgerPlist(periods);
        var bank=A.BankReconciliation.ReadFromBackup(snap);
        if(bank.Count!=periods.Count || bank[^1].OpeningBalance!=5000)throw new InvalidDataException("Bank period history was cut short");
        var report=new FundingSnapshot("شهر",[new FundingRow(0,new string('س',600),125)],125,0,true,0,0,0,false);
        var records=Enumerable.Range(0,5001).Select(i=>new FundingRecord(Guid.NewGuid(),i,report,"revision","header")).ToList();
        var json=JsonSerializer.SerializeToUtf8Bytes(new {version=1,records},new JsonSerializerOptions(JsonSerializerDefaults.Web));
        if(json.Length<=16_000_000)throw new InvalidDataException("Insufficient funding stress data");
        settings["fundingExpenseApprovalsV1"]=Plist(new NSData(json));
        var history=Store.FundingHistory(snap,null);
        if(history.Count!=records.Count || history[^1].Id!=records[^1].Id || history.Sum(r=>r.Snapshot.BankTotal)!=625125)
            throw new InvalidDataException("Funding approval history was cut short");
        var leave=new A.LeaveRegister(1,Enumerable.Range(0,100001).Select(i=>new A.LeavePayment(i.ToString(),"اسم","رتبة",125,"تموز",2025,"")).ToList());
        leave.Validate();
        var templates=Enumerable.Range(0,251).Select(i=>new A.LetterTemplate{Title="كتاب "+i,Body=new string('س',1800),Source="payroll",SourceName="تضمين"}).ToList();
        var library=JsonSerializer.SerializeToUtf8Bytes(new {version=1,templates},A.LetterTemplate.Json);
        if(library.Length<=2_000_000)throw new InvalidDataException("Insufficient library stress data");
        settings["customTransferTemplatesV1"]=Plist(new NSData(library));
        if(Store.LetterLibrary(snap).Count!=251)throw new InvalidDataException("Custom letter library was cut short");
        Console.WriteLine("PASS nested large plists, 5,001 bank periods, 5,001 funding approvals and 100,001 leave entries");
    }
}
