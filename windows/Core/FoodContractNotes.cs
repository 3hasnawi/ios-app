using System.Globalization;
using System.Text.Json;
using Claunia.PropertyList;
using A=SalaryDesktop.Core;

namespace AnbarPayroll;

public static class FoodContractNotes
{
    public const string Key="foodContractNotesV1";
    public static string Field(string month,A.FoodContractReport.Row row) =>
        string.Join("\u001f",month,row.Item,row.Amount.ToString("0.############################",CultureInfo.InvariantCulture));
    public static string LeaveField(string month,string item) => string.Join("\u001f",month,item,"leaveNote");
    public static string LeaveSizeField(string month,string item) => string.Join("\u001f",month,item,"leaveNoteSize");
    public static int LeaveSize(Dictionary<string,string> values,string month,string item) =>
        int.TryParse(values.GetValueOrDefault(LeaveSizeField(month,item)),NumberStyles.Integer,CultureInfo.InvariantCulture,out var size)
        && size is >= A.FoodContractReport.MinimumLeaveSize and <= A.FoodContractReport.MaximumLeaveSize
            ? size : A.FoodContractReport.DefaultLeaveSize;
    public static Dictionary<string,string> Read(A.BackupSnapshot source) =>
        source.SettingsPlists.TryGetValue(Key,out var plist)
            ? JsonSerializer.Deserialize<Dictionary<string,string>>(PlistData.Unwrap(plist)) ?? throw new InvalidDataException("تعذّرت قراءة ملاحظات الكشف.")
            : new();
}

public sealed partial class Store
{
    public A.BackupSnapshot SaveFoodContractNotes(A.BackupSnapshot source,Dictionary<string,string> values)
    {
        var revision=SaveUnindexedSettings(source,new Dictionary<string,byte[]>{
            [FoodContractNotes.Key]=Plist(new NSData(JsonSerializer.SerializeToUtf8Bytes(values)))});
        return ReadSnapshot([],null,Path.Combine(revision,BackupName));
    }
}
