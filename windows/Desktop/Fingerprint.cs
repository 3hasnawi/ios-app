using System.Runtime.InteropServices;
using System.Security.Principal;

namespace AnbarPayroll.Desktop;

// Windows Biometric Framework performs the match against the signed-in account's enrollment.
internal static class Fingerprint
{
    const uint Finger = 8, SystemPool = 1;
    [StructLayout(LayoutKind.Sequential)]
    struct Identity {
        public uint Type, Size;
        [MarshalAs(UnmanagedType.ByValArray, SizeConst=68)] public byte[] Sid;
    }
    static Identity CurrentUser(){
        using var account=WindowsIdentity.GetCurrent();
        var sid=account.User??throw new InvalidOperationException();
        var bytes=new byte[68]; // SECURITY_MAX_SID_SIZE
        sid.GetBinaryForm(bytes,0);
        return new Identity{Type=3,Size=(uint)sid.BinaryLength,Sid=bytes};
    }

    [DllImport("winbio.dll")] static extern int WinBioGetEnrolledFactors(ref Identity owner,out uint factors);
    [DllImport("winbio.dll")] static extern int WinBioEnumBiometricUnits(uint factor,out IntPtr units,out nuint count);
    [DllImport("winbio.dll")] static extern int WinBioFree(IntPtr buffer);
    [DllImport("winbio.dll")] static extern int WinBioOpenSession(uint factor,uint pool,uint flags,IntPtr units,nuint count,IntPtr database,out uint session);
    [DllImport("winbio.dll")] static extern int WinBioVerify(uint session,ref Identity owner,byte subfactor,out uint unit,out byte match,out uint reject);
    [DllImport("winbio.dll")] static extern int WinBioCancel(uint session);
    [DllImport("winbio.dll")] static extern int WinBioCloseSession(uint session);

    internal static Task<bool> Available()=>Task.Run(()=>{
        var user=CurrentUser();
        if(WinBioGetEnrolledFactors(ref user,out var factors)<0 || (factors&Finger)==0)return false;
        if(WinBioEnumBiometricUnits(Finger,out var units,out var count)<0)return false;
        try{return count>0;}finally{if(units!=IntPtr.Zero)WinBioFree(units);}
    });
    internal static Task<bool> Verify(CancellationToken token)=>Task.Run(()=>{
        var user=CurrentUser();
        if(WinBioOpenSession(Finger,SystemPool,0,IntPtr.Zero,0,IntPtr.Zero,out var session)<0)return false;
        try{
            using var finished=new ManualResetEventSlim();
            Task? cancelling=null;
            var registration=token.Register(()=>cancelling=Task.Run(()=>{
                // قد يصل الإلغاء قبل دخول WinBioVerify مباشرة. لا نحجز خيط الواجهة.
                while(!finished.IsSet){
                    WinBioCancel(session);
                    if(finished.Wait(100))return;
                }
            }));
            try{
                token.ThrowIfCancellationRequested();
                int result=WinBioVerify(session,ref user,0xff,out _,out var match,out _);
                return !token.IsCancellationRequested && result>=0 && match!=0;
            }finally{
                registration.Dispose();
                finished.Set();
                cancelling?.GetAwaiter().GetResult();
            }
        }finally{WinBioCloseSession(session);}
    },token);
}
