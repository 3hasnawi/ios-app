import SwiftUI

enum AccountRoute: Identifiable {
    case editor(String), tool(String)
    var id:String {
        switch self {
        case .editor(let name): "edit:"+name
        case .tool(let op): "tool:"+op
        }
    }
}

struct AccountBadge:View {
    let icon:String
    var body:some View {
        Image(systemName:icon).font(.system(size:20,weight:.medium)).foregroundStyle(.white)
            .frame(width:42,height:42).background(DeskPalette.action,in:RoundedRectangle(cornerRadius:12))
    }
}

struct AccountEditor:View {
    let entity:String
    let revision:LocalRevision?
    @Binding var latest:LocalSession?
    @Environment(\.dismiss) private var dismiss
    @State private var values:[String:String]=[:]
    @State private var save:FinanceCommand?
    @State private var preview:FinancePage?
    @State private var busy=false
    @State private var error=""
    @FocusState private var focus:String?
    private var ready:Bool {
        func entered(_ key:String)->Bool { !(values[key] ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }
        return save != nil && entered("entity") && (entered("iban") || entered("local"))
    }
    private func run(_ command:FinanceCommand) async {
        guard !busy else{return}
        busy=true;error=""
        defer{busy=false}
        do {
            let call=FinanceCall(revision:revision,month:"",page:"accounts",command:command,fields:values)
            let reply=try await letterTask{try call.run()}
            if let session=reply.session {
                latest=session
                dismiss()
                return
            }
            if command.op=="reviewAccount" {
                guard reply.page.actions.first?.op=="saveAccount" else { throw StoreProblem.damaged }
                preview=reply.page
                return
            }
            guard let action=reply.page.actions.first(where:{$0.id==entity && (entity.isEmpty ? $0.op=="saveAccount" && $0.mode=="write" : $0.op=="reviewAccount")}) else{throw StoreProblem.damaged}
            values=Dictionary(uniqueKeysWithValues:reply.page.fields.map{($0.key,$0.value)})
            save=action
            focus="entity"
        }catch{self.error=error.localizedDescription}
    }
    private func field(_ key:String,_ title:String,_ placeholder:String,latin:Bool=false)->some View {
        VStack(alignment:.leading,spacing:6){
            Text(title).fontWeight(.medium)
            TextField(placeholder,text:Binding(get:{values[key] ?? ""},set:{values[key]=$0}))
                .textFieldStyle(.plain).accessibilityLabel(title)
                .font(latin ? .system(size:15,design:.monospaced):.system(size:15))
                .environment(\.layoutDirection,latin ? .leftToRight:.rightToLeft)
                .focused($focus,equals:key)
                .padding(11).background(Color(nsColor:.controlBackgroundColor),in:RoundedRectangle(cornerRadius:9))
                .overlay(RoundedRectangle(cornerRadius:9).stroke(focus==key ? DeskPalette.accent:Color.primary.opacity(0.12)))
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:16){
            HStack(spacing:12){
                AccountBadge(icon:entity.isEmpty ? "plus":"pencil")
                VStack(alignment:.leading,spacing:2){
                    Text(entity.isEmpty ? "إضافة حساب":"تعديل الحساب").font(.title2.bold())
                    Text(entity.isEmpty ? "حساب جديد لجهة مستفيدة":entity).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if busy {ProgressView().controlSize(.small)}
            }
            Divider()
            VStack(spacing:16){
                field("entity","اسم الجهة","اسم الجهة المستفيدة")
                field("branch","المصرف والفرع","اسم المصرف / الفرع")
                field("iban","رقم الآيبان","IQ…",latin:true)
                HStack(spacing:16){
                    field("swift","رمز المصرف","SWIFT",latin:true)
                    field("local","الحساب المحلي","000000000000000",latin:true)
                }
            }.disabled(save==nil)
            if !error.isEmpty {
                FittingScrollPanel(limit:60){Text(error).foregroundStyle(.red).textSelection(.enabled)}
            }
            Divider()
            HStack{
                Text("أدخل اسم الجهة والآيبان أو الحساب المحلي.").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("إلغاء"){dismiss()}.keyboardShortcut(.cancelAction)
                if let save {
                    Button(entity.isEmpty ? "إضافة الحساب":"مراجعة التغييرات"){Task{await run(save)}}
                        .keyboardShortcut(.defaultAction).deskButtons(primary:true).disabled(!ready)
                } else if !busy {
                    Button("إعادة المحاولة"){Task{await run(FinanceCommand("account",id:entity))}}
                }
            }.controlSize(.large)
        }.padding(24).frame(width:550).background(DeskPalette.paper).disabled(busy).interactiveDismissDisabled(busy)
        .sheet(isPresented:Binding(get:{preview != nil},set:{if !$0 {preview=nil}})){
            if let page=preview,let action=page.actions.first {
                VStack(alignment:.leading,spacing:16) {
                    Text(page.title).font(.title2.bold())
                    Text(page.info).textSelection(.enabled).privacySensitive()
                    Divider()
                    ScrollView {
                        VStack(alignment:.leading,spacing:10) {
                            ForEach(page.rows.indices,id:\.self){ i in Text(page.rows[i].title) }
                        }.frame(maxWidth:.infinity,alignment:.leading)
                    }.frame(height:165)
                    ForEach(page.warnings,id:\.self){Text($0).foregroundStyle(.orange)}
                    HStack {
                        Button("رجوع"){preview=nil}.keyboardShortcut(.cancelAction)
                        Spacer()
                        Button(action.title){preview=nil;Task{await run(action)}}.deskButtons(primary:true)
                    }
                }.padding(24).frame(width:560)
            }
        }
        .task{await run(FinanceCommand("account",id:entity))}
    }
}
