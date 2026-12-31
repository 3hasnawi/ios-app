using AnbarPayroll;
using A=SalaryDesktop.Core;
using T=SalaryDesktop.Core.SalaryTrust;

static partial class UnifiedChecks
{
    public static void Interrupt(){
        var root=Environment.GetEnvironmentVariable("PAYROLL_TEST_REVISION")??throw new Exception();
        if(!File.Exists(Path.Combine(root,"synthetic-only")))throw new Exception();
        var local=new Store(root,true){BeforeActivation=()=>Environment.Exit(73)};
        void Apply(Store s,string m)=>s.ApplyExcel(new(m,[],[new(m,"اسم","اختبار",50,"","")],[]),s.Active);
        local.ApplyImportBatch(local.Active,[s=>Apply(s,"شباط 2026"),s=>Apply(s,"آذار 2026")]);
    }
    static bool Reject(Action run){
        try{run();return false;}catch(Exception e) when(e is InvalidDataException or IOException or OperationCanceledException){return true;}
    }
    public static void Run(Action<bool,string> check){
        var root=Directory.CreateTempSubdirectory("unified-");
        try{
            string At(string file)=>Path.Combine(root.FullName,file);
            Parity(check);
            Trust(root.FullName,check);
            Transfers(root.FullName,check);
            Letters(root.FullName,check);
            Approval(root.FullName,check);
            Resplit(root.FullName,check);
            var store=new Store(At("imports"),true);
            const string a="أيلول 2026",b="تشرين الأول 2026",c="تشرين الثاني 2026",prior="اسم سابق",now="تسمية حديثة";
            void Rows(Store target,string m,string title)=>target.ApplyExcel(new(m,[],[new(m,"منتسب أول",title,100,"أ",""),new(m,"منتسب آخر",title,250,"ب","")],[]),target.Active);
            Rows(store,a,prior);
            var revision=store.Active;
            File.WriteAllText(At("imports/synthetic-only"),"");
            var start=new System.Diagnostics.ProcessStartInfo(Environment.ProcessPath!){UseShellExecute=false,CreateNoWindow=true};
            if(Path.GetFileNameWithoutExtension(start.FileName).Equals("dotnet",StringComparison.OrdinalIgnoreCase))
                start.ArgumentList.Add(typeof(UnifiedChecks).Assembly.Location);
            start.ArgumentList.Add("--stop-before-activation");
            start.Environment["PAYROLL_TEST_REVISION"]=At("imports");
            start.Environment["TEMP"]=start.Environment["TMP"]=root.FullName;
            using(var child=System.Diagnostics.Process.Start(start)!){
                child.WaitForExit();
                check(child.ExitCode==73 && Enumerable.Range(0,2).All(_=>{
                    var reopened=new Store(At("imports"),true);
                    return reopened.Active==revision && reopened.Snapshot().Months.Single().Name==a;
                }),"abrupt termination immediately before pointer swap preserves old state across two opens");
            }
            check(Reject(()=>store.ApplyImportBatch(revision,[s=>Rows(s,c,now),s=>throw new InvalidDataException()])) &&
                new Store(At("imports"),true).Active==revision && store.Snapshot().Months.Count==1,"last file failure cannot expose partial batch");
            store.ApplyImportBatch(revision,[s=>Rows(s,c,now),s=>Rows(s,b,now)]);
            var snap=store.Snapshot(a,b,c);
            check(snap.Months.Count==3 && store.CheckAgency(snap,now,prior).Count==2 &&
                Reject(()=>store.RenameAgency(snap,prior,now)) && Reject(()=>store.RenameAgency(snap,now,"حر")),"latest month chosen by date, reject reverse and free text");
            store.RenameAgency(snap,now,prior);
            var after=new Store(At("imports"),true).Snapshot(a,b,c);
            check(after.Deductions.SequenceEqual(snap.Deductions.Select(d=>d.Month==c?d with{Title=prior}:d)) &&
                Reject(()=>store.RenameAgency(snap,now,prior)),"exact agency rename only, no stale write");
            check(Reject(()=>store.ApplyImportBatch(store.Active,[s=>Rows(s,c,now),s=>Rows(store,b,"تعديل متزامن")]))
                && store.Snapshot(c).Deductions.All(d=>d.Title==prior),"concurrent revision refuses whole batch");
        }finally{root.Delete(true);}
    }
}