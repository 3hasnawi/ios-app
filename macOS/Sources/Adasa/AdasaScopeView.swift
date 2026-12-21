import SwiftUI

struct AdasaScopeView:View{
    @ObservedObject var model:AdasaLibrary
    @SwiftUI.State var draft:AdasaScope
    @SwiftUI.State private var error=""
    @Environment(\.dismiss) var dismiss
    func pick(){
        let dialog=NSOpenPanel()
        dialog.canChooseFiles=false;dialog.canChooseDirectories=true;dialog.allowsMultipleSelection=true
        dialog.prompt="إضافة";dialog.message="اختر مجلداً أو أكثر من OneDrive في الشريط الجانبي لـ Finder"
        guard dialog.runModal() == .OK else{return}
        for url in dialog.urls{
            do{
                let folder=try AdasaSource(url)
                draft.folders.removeAll{$0.path==folder.path}
                draft.folders.append(folder)
            }catch{self.error="تعذّر حفظ إذن القراءة لهذا المجلد"}
        }
    }
    var body:some View{
        VStack(alignment:.leading,spacing:16){
            HStack(spacing:12){
                Image(systemName:"folder.badge.gearshape").font(.title2)
                VStack(alignment:.leading){
                    Text("نطاق البحث").font(.title2.bold())
                    Text("اختر مجلدات OneDrive من Finder أو أي مجلد محلي.").foregroundStyle(.secondary)
                }
                Spacer()
                Button{dismiss()}label:{Image(systemName:"xmark")}.deskButtons()
            }
            ScrollView{
                VStack(spacing:0){
                    ForEach($draft.folders){$folder in
                        HStack{
                            Toggle(folder.name,isOn:$folder.enabled).labelsHidden().toggleStyle(.checkbox)
                            Image(systemName:"folder.fill").foregroundStyle(.blue).font(.title2)
                            VStack(alignment:.leading){
                                Text(folder.name).bold()
                                Text(folder.path).environment(\.layoutDirection,.leftToRight).lineLimit(1).truncationMode(.middle).font(.caption).foregroundStyle(.secondary)
                            }.help(folder.path)
                            Spacer()
                            Button{let id=folder.id;draft.folders.removeAll{$0.id==id}}label:{Image(systemName:"minus.circle")}.buttonStyle(.plain).help("إزالة من الفهرس فقط")
                        }.padding(12)
                        Divider()
                    }
                }
            }.frame(height:160).background(.quaternary,in:RoundedRectangle(cornerRadius:16))
            .overlay{if draft.folders.isEmpty{Label("لم تُحدّد مجلدات بعد",systemImage:"folder.badge.plus").foregroundStyle(.secondary)}}
            Button{pick()}label:{Label("إضافة مجلد من Finder",systemImage:"plus.circle.fill")}.deskButtons()
            Toggle("تضمين المجلدات الفرعية",isOn:$draft.recursive).toggleStyle(.switch)
            Toggle("الملفات المتاحة على الماك فقط",isOn:$draft.localOnly).toggleStyle(.switch)
            Text(draft.localOnly ? "يتخطى الملفات السحابية غير المنزّلة. إلغاء تحديد مجلد يزيل نصوصه من الفهرس فقط.":"قد ينزّل OneDrive الملفات السحابية تلقائياً، مما يستهلك الإنترنت ومساحة الماك.").font(.callout).foregroundStyle(draft.localOnly ? Color.secondary:Color.orange)
            if !error.isEmpty{Text(error).foregroundStyle(.red)}
            HStack{Spacer();Button("إلغاء"){dismiss()}.keyboardShortcut(.cancelAction)
                Button("اعتماد المجلدات"){model.apply(draft)}.keyboardShortcut(.defaultAction).deskButtons(primary:true)
            }.controlSize(.large)
        }.padding(24).frame(width:540)
    }
}
