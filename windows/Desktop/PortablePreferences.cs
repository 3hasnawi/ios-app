using System.Globalization;
using System.IO;
using System.Text.Json;

namespace AnbarPayroll.Desktop;

public partial class MainWindow
{
    static readonly Dictionary<string,string> PinIds = new() {
        [AgencyPage]="entities", [EmployeePage]="employeeDeductions", [HistoryPage]="deductionSearch",
        ["كشف البنك"]="bankStatement", [TransfersName]="transferFiles", [AuditName]="salaryAudit",
        [TrustName]="salaryTrust", [FundingName]="fundingExpenses", [VarianceName]="expenseVariance", [CommandName]="commandDeductions",
        [WorkReports.ContractGuaranteeTitle]="contractGuarantee", [GroupAgencyName]="transferGroupAgencies", [HealthName]="health", [FundName]="fund", [FoodName]="food", [TaxName]="mobileTax", [LeaveName]="leavePayments", [BankCsvName]="bankCSV", [AccountZeroForm.Name]="accountZero"
    };

    // نحفظ درجة ويندوز الدقيقة محلياً. لا نغير حجم جهاز قديم من قيمة الآيفون الصغيرة وحدها.
    static int PhoneSize(int level)=>level switch {
        <= -3=>0, -2=>1, -1=>2, 0=>3, 1 or 2=>4, 3=>5, _=>6
    };
    Dictionary<string,string> workPreferences = new();

    void LoadWorkPreferences(Dictionary<string,string> savedPreferences)
    {
        var revision = store.Active;
        workPreferences = savedPreferences;
        var migration = new Dictionary<string,string>();
        var oldPins = Path.Combine(store.Root,"pins.json");
        var defaults = Cards.Take(4).Select(c=>c.Name).Append(LeaveName).Append(BankCsvName).Append(AccountZeroForm.Name).Append(WorkReports.ContractGuaranteeTitle).Distinct().ToList();
        if(workPreferences.TryGetValue("homePinnedWorkItems",out var saved)){
            pins = Names(saved);
        }else if(workPreferences.TryGetValue("homeHiddenWorkReports",out var hidden)){
            var visible = new[]{"entities","food","fund","health","commandDeductions","contractGuarantee"}.Except(hidden.Split('|'));
            pins = Names(string.Join("|",visible));
        }else{
            pins = defaults;
            if(File.Exists(oldPins)){
                List<string>? legacy = null;
                try { legacy = JsonSerializer.Deserialize<List<string>>(File.ReadAllText(oldPins)); }
                catch(JsonException) { /* الاحتفاظ بالملف القديم مع عرض الاختصارات الافتراضية. */ }
                if(legacy!=null){
                    pins = legacy.Select(name=>name switch { "المصروفات والتمويل"=>FundingName, "ملفات التحويل" or "التحويلات"=>TransfersName, _=>name }).Where(PinIds.ContainsKey).Distinct().ToList();
                    migration["homePinnedWorkItems"] = string.Join("|",pins.Select(p=>PinIds[p]));
                }
            }
        }

        var legacyAppearance = Appearance.Read(store.Root);
        bool hasLegacy = File.Exists(Path.Combine(store.Root,"appearance.json"));
        bool hindi = legacyAppearance.Hindi;
        if(workPreferences.TryGetValue("appNumerals",out var digits)) hindi = digits=="arabicIndic";
        else if(hasLegacy) migration["appNumerals"] = hindi?"arabicIndic":"latin";
        int level = legacyAppearance.Level;
        if(int.TryParse(workPreferences.GetValueOrDefault("appTextSize"),out var phoneSize)){
            if(!int.TryParse(workPreferences.GetValueOrDefault("windowsContentTextLevel"),CultureInfo.InvariantCulture,out level)
                || !Appearance.ValidLevel(level) || PhoneSize(level)!=phoneSize)
                level = phoneSize>=6?4:phoneSize==5?3:phoneSize==4?1:0;
        }else if(hasLegacy){
            migration["windowsContentTextLevel"] = level.ToString(CultureInfo.InvariantCulture);
            migration["appTextSize"] = PhoneSize(level).ToString();
        }
        var theme=workPreferences.GetValueOrDefault("appAppearance")??legacyAppearance.Theme;
        if(theme is not ("system" or "dark" or "light"))theme="system";
        if(hasLegacy && !workPreferences.ContainsKey("appAppearance"))migration["appAppearance"]=theme;
        if(revision!=null && migration.Count>0) SavePreferences(revision,migration);
        appearance = new(level,hindi,theme,legacyAppearance.InterfaceFont);
        appearance.Apply();
    }

    static List<string> Names(string ids)
    {
        var names = PinIds.ToDictionary(pair=>pair.Value,pair=>pair.Key);
        return ids.Split('|').Where(names.ContainsKey).Distinct().Select(id=>names[id]).ToList();
    }

    void SavePreferences(string revision,Dictionary<string,string> changes)
    {
        store.SaveWorkPreferences(revision,changes);
        foreach(var pair in changes)workPreferences[pair.Key]=pair.Value;
    }

    void SavePins(List<string> selected)
    {
        if(store.Active is {} revision){
            SavePreferences(revision,new(){["homePinnedWorkItems"]=string.Join("|",selected.Select(name=>PinIds[name]))});
        }else{
            Directory.CreateDirectory(store.Root);
            SalaryDesktop.Core.ReportFiles.Save(JsonSerializer.SerializeToUtf8Bytes(selected),Path.Combine(store.Root,"pins.json"),".json");
        }
        pins=selected;
    }

    void SaveAppearance(Appearance next)
    {
        if(store.Active is not {} revision){next.Save(store.Root);return;}
        if(next.InterfaceFont!=appearance.InterfaceFont)next.Save(store.Root);
        var changes=new Dictionary<string,string>();
        if(next.Theme!=appearance.Theme)changes["appAppearance"]=next.Theme;
        if(next.Hindi!=appearance.Hindi)changes["appNumerals"]=next.Hindi?"arabicIndic":"latin";
        if(next.Level!=appearance.Level){
            changes["windowsContentTextLevel"]=next.Level.ToString(CultureInfo.InvariantCulture);
            changes["appTextSize"]=PhoneSize(next.Level).ToString();
        }
        if(changes.Count>0)SavePreferences(revision,changes);
    }
}
