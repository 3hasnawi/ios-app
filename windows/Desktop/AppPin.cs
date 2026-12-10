using System.IO;
using System.Security.Cryptography;
using System.Text.Json;
using Microsoft.Win32;

namespace AnbarPayroll.Desktop;

internal sealed record AppPin(byte[] Salt,byte[] Hash,int Failures=0,long RetryAfter=0,int Length=0)
{
    const int Iterations=600_000;
    internal static string Digits(string text)=>string.Concat(text.Select(c=>c switch {
        >= '٠' and <= '٩'=>(char)('0'+c-'٠'), >= '۰' and <= '۹'=>(char)('0'+c-'۰'), _=>c
    }));
    internal static bool Valid(string digits)=>digits.Length==4 && digits.All(char.IsAsciiDigit);
    internal static AppPin Create(string digits)
    {
        if(!Valid(digits))throw new ArgumentException("أدخل رمزاً من أربعة أرقام.");
        var salt=RandomNumberGenerator.GetBytes(16);
        return new(salt,Derive(digits,salt),Length:digits.Length);
    }
    static byte[] Derive(string digits,byte[] salt)=>Rfc2898DeriveBytes.Pbkdf2(digits,salt,Iterations,HashAlgorithmName.SHA256,32);
    internal bool Matches(string digits)=> (Length==0 ? digits.Length is >=6 and <=12 && digits.All(char.IsAsciiDigit) : Valid(digits)) && CryptographicOperations.FixedTimeEquals(Derive(digits,Salt),Hash);
    internal AppPin Rejected(long now){
        int failures=Math.Min(Failures+1,9);
        return this with{Failures=failures,RetryAfter=failures<5?0:now+Math.Min(300,30*(1<<(failures-5)))};
    }
}

internal sealed record LockSettings(int Delay,AppPin? Pin)
{
    const string Path=@"HKEY_CURRENT_USER\Software\AnbarPayroll", Name="AppPinLockV1";
    internal static LockSettings Read(){
        var stored=Registry.GetValue(Path,Name,null);
        if(stored==null){
            var legacy=Registry.GetValue(Path,"DeviceLockSeconds",null)??-1;
            if(legacy is int n && DeviceLock.Delays.Contains(n))return new(n,null);
        }else if(stored is byte[] bytes){
            var settings=JsonSerializer.Deserialize<LockSettings>(ProtectedData.Unprotect(bytes,null,DataProtectionScope.CurrentUser));
            if(settings!=null && DeviceLock.Delays.Contains(settings.Delay) &&
                (settings.Delay==-1?settings.Pin==null:settings.Pin is {Salt.Length:16,Hash.Length:32,Failures:>=0 and <=9,RetryAfter:>=0,Length:0 or 4}))
                return settings;
        }
        throw new InvalidDataException("تعذرت قراءة إعداد قفل التطبيق.");
    }

    internal void Save(){
        var bytes=ProtectedData.Protect(JsonSerializer.SerializeToUtf8Bytes(this),null,DataProtectionScope.CurrentUser);
        Registry.SetValue(Path,Name,bytes,RegistryValueKind.Binary);
    }
}
