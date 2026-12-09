using System.Buffers.Binary;
using Claunia.PropertyList;

namespace SalaryDesktop.Core;

/// نحفظ طول بيانات Foundation كاملاً؛ قارئ plist-cil 2.3.1 يصفر البايت الأعلى من طول الحقل عند 16 MiB.
public static class AccountingPlist
{
    public static NSObject Parse(byte[] bytes)
    {
        if(bytes.Length < 1 << 24 || !bytes.AsSpan().StartsWith("bplist00"u8))
            return PropertyListParser.Parse(bytes);

        var trailer=bytes.AsSpan(bytes.Length-32);
        int width=trailer[6];
        int count=Number(trailer.Slice(8,8));
        int root=Number(trailer.Slice(16,8));
        int table=Number(trailer.Slice(24,8));
        if(width is <1 or >8 || root>=count || table<8 || (long)table+(long)count*width>bytes.Length-32)
            throw new InvalidDataException("فهرس بيانات الدفتر غير صالح.");

        int Position(int id)
        {
            int offset=Number(bytes.AsSpan(table+id*width,width));
            if(offset<8 || offset>=table)throw new InvalidDataException();
            return offset;
        }
        int start=Position(root);
        if(bytes[start]>>4==4){
            int length=bytes[start++]&15;
            if(length==15){
                if(start>=table || bytes[start] is <0x10 or >0x13)throw new InvalidDataException();
                int n=1<<(bytes[start++]&15);
                if(n>table-start)throw new InvalidDataException();
                length=Number(bytes.AsSpan(start,n));
                start+=n;
            }
            if(length>table-start)throw new InvalidDataException();
            return new NSData(bytes.AsSpan(start,length).ToArray());
        }

        // نوسّع ترميز الطول عند القراءة فقط حتى تبقى مرفقات كتب التحويل ومراجع الكائنات الأصلية سليمة.
        var widen=new SortedSet<int>();
        for(int i=0;i<count;i++){
            int p=Position(i);
            if(p<=table-6 && (bytes[p]>>4) is 4 or 5 or 6 or 7 or 10 or 11 or 12 or 13 &&
                (bytes[p]&15)==15 && bytes[p+1]==0x12 && bytes[p+2]!=0)widen.Add(p+1);
        }
        if(widen.Count==0)return PropertyListParser.Parse(bytes);
        int[] changes=widen.ToArray();
        int newTable=checked(table+changes.Length*4);
        var compatible=new byte[checked(newTable+4*count+32)];
        int from=0,to=0;
        foreach(int marker in changes){
            bytes.AsSpan(from,marker-from).CopyTo(compatible.AsSpan(to));
            to+=marker-from;
            compatible[to]=0x13;
            to+=5;
            from=marker+1;
        }
        bytes.AsSpan(from,table-from).CopyTo(compatible.AsSpan(to));
        for(int i=0;i<count;i++){
            int pos=Position(i);
            int changed=Array.BinarySearch(changes,pos);
            if(changed>=0)throw new InvalidDataException();
            BinaryPrimitives.WriteInt32BigEndian(compatible.AsSpan(newTable+i*4),pos+(~changed)*4);
        }
        var updated=compatible.AsSpan(compatible.Length-32);
        trailer.CopyTo(updated);
        updated[6]=4;
        BinaryPrimitives.WriteInt64BigEndian(updated[24..],newTable);
        return PropertyListParser.Parse(compatible);
    }

    static int Number(ReadOnlySpan<byte> bytes)
    {
        int value=0;
        foreach(byte b in bytes)value=checked(value*256+b);
        return value;
    }
}
