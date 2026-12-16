import SwiftUI

struct CloudPanel:View {
    let list:DriveList
    let select:(DrivePoint)->Void
    let close:()->Void
    @SwiftUI.State private var discard:DrivePoint?
    @SwiftUI.State private var message=""
    @SwiftUI.State private var refresh=0
    private func part(_ p:DrivePoint)->DrivePart{DrivePart(directory:list.client.directory,point:p)}
    var body:some View {
        VStack(alignment:.leading,spacing:16){
            HStack{
                Image(systemName:"icloud.and.arrow.down").font(.largeTitle).foregroundStyle(.tint)
                VStack(alignment:.leading,spacing:4){
                    Text("نسخ OneDrive").font(.title2.bold())
                    Text("الاستيراد يحدّث البيانات على هذا الماك فقط.").foregroundStyle(.secondary)
                }
            }
            ForEach(list.points.indices,id:\.self){i in
                row(list.points[i],latest:i==0)
            }.id(refresh)
            if list.points.count==1 && !list.points[0].previous.isEmpty{
                Label("تعذّر التحقق من النسخة السابقة.",systemImage:"exclamationmark.triangle").foregroundStyle(Color.reviewWarning)
            }
            if !message.isEmpty{Text(message).foregroundStyle(.red)}
            Divider()
            HStack{
                Text("يُحفظ تنزيل واحد غير مكتمل. اختيار نسخة أخرى يزيل الجزء السابق.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                Spacer()
                Button("إغلاق",action:close).keyboardShortcut(.cancelAction)
            }
        }.padding(24).frame(width:485).environment(\.layoutDirection,.rightToLeft)
        .confirmationDialog("إزالة الجزء المحفوظ من هذا الماك؟",isPresented:Binding(get:{discard != nil},set:{if !$0{discard=nil}}),titleVisibility:.visible,presenting:discard){p in
            Button("إزالة الجزء",role:.destructive){
                do{try part(p).discard();refresh+=1;message=""}catch{message=error.localizedDescription}
            }
        }message:{_ in Text("تبقى النسخة السحابية والبيانات المفتوحة كما هي.")}
    }
    private func row(_ p:DrivePoint,latest:Bool)->some View {
        let count=p.format==2 ? part(p).count:0
        return VStack(alignment:.leading,spacing:10){
            HStack(spacing:12){
                Image(systemName:"doc.zipper").font(.title2).foregroundStyle(.secondary)
                VStack(alignment:.leading,spacing:4){
                    Text(latest ? "أحدث نسخة":"النسخة السابقة").font(.headline)
                    Text(p.label).foregroundStyle(.secondary)
                }
                Spacer()
                Button(count==0 ? "تنزيل" : count==p.size ? "تحقّق":"استئناف"){select(p)}.deskButtons(primary:true)
            }
            if count>0 {
                ProgressView(value:Double(count),total:Double(p.size)).tint(DeskPalette.teal)
                HStack {
                    Text("\(count*100/p.size)٪ محفوظ  ·  المتبقي "+ByteCountFormatter.string(fromByteCount:p.size-count,countStyle:.file))
                    Spacer()
                    Button("إزالة الجزء",role:.destructive){discard=p}.deskButtons().controlSize(.small)
                }.font(.callout)
            }
        }.padding(14).background(DeskPalette.card,in:RoundedRectangle(cornerRadius:12))
    }
}
