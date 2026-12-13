import SwiftUI

struct LetterDesk:View {
    let revision:LocalRevision?
    let month,query:String
    let saved:(LocalSession,Bool)->Void
    @Binding var builtins:Bool
    @LocalState private var session:LetterSession?
    @LocalState private var library:LetterLibrary?
    private struct Opening:Identifiable {
        let selection:LetterSelection
        let preview:Bool
        var id:UUID {selection.id}
    }
    @LocalState private var edit:Opening?
    @LocalState private var pending:LetterDraft?
    @LocalState private var busy=false
    @LocalState private var failure:String?
    @LocalState private var loadError:String?
    @LocalState private var retry=0
    @FocusState private var focused:UUID?
    private func matches(_ text:String)->Bool {
        query.isEmpty || PayrollSnapshot.key(text).contains(PayrollSnapshot.key(query))
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14){
            HStack(spacing:12){
                Picker("مكتبة الكتب",selection:$builtins){
                    Text("كتبي المخصصة").tag(false)
                    Text("القوالب الأساسية").tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(maxWidth:320)
                Spacer()
                if busy {ProgressView().controlSize(.small)}
                Button {
                    guard var draft=library?.blank else{return}
                    draft.id=UUID()
                    present(draft,preview:false)
                }label:{Label("كتاب جديد",systemImage:"plus")}.buttonStyle(.borderedProminent).disabled(library==nil)
            }
            if let library {
                let custom=library.custom.filter{matches([$0.title,$0.recipient,$0.subject,$0.number,$0.body].joined(separator:" "))}
                let standard=library.builtin.filter{matches($0.label+" "+$0.template.title)}
                if builtins ? standard.isEmpty:custom.isEmpty {
                    ContentUnavailableView(query.isEmpty ? "أنشئ أول كتاب مخصص":"لا توجد قوالب مطابقة",systemImage:"doc.badge.plus",description:Text(query.isEmpty ? "ابدأ بكتاب جديد أو انتقل إلى القوالب الأساسية.":"جرّب اسماً أو موضوعاً آخر."))
                }else{
                    ScrollView {
                        LazyVGrid(columns:[GridItem(.adaptive(minimum:275),spacing:14)],spacing:14){
                            if builtins {
                                ForEach(standard,id:\.kind){item in
                                    card(item.template,label:item.label,builtin:true){open(item.kind)}
                                        .focusable().onKeyPress(.return){open(item.kind);return .handled}
                                        .contextMenu{Button("معاينة الكتاب"){open(item.kind)}}
                                }
                            }else{
                                ForEach(custom){book in
                                    card(book,label:book.title,builtin:false){present(book,preview:true)}
                                        .focusable().focused($focused,equals:book.id)
                                        .onKeyPress(.return){present(book,preview:true);return .handled}
                                        .onTapGesture{focused=book.id}
                                        .contextMenu{actions(book)}
                                }
                            }
                        }.padding(4)
                    }
                }
            }else if let loadError {
                ContentUnavailableView {
                    Label("تعذّر فتح مكتبة الكتب",systemImage:"doc.badge.ellipsis")
                }description:{Text(loadError)}actions:{Button("إعادة المحاولة"){retry+=1}}
            }else{ProgressView("جارٍ فتح القوالب…").frame(maxWidth:.infinity,maxHeight:.infinity)}
        }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
        .background {
            if !builtins,let selected=library?.custom.first(where:{$0.id==focused && matches([$0.title,$0.recipient,$0.subject,$0.number,$0.body].joined(separator:" "))}){
                Button("معاينة الكتاب المحدد"){present(selected,preview:true)}.keyboardShortcut("p").hidden()
            }
        }
        .disabled(busy)
        .task(id:retry){
            loadError=nil
            do{
                let (work,books)=try await letterTask { [month,revision] in
                    let work=try LetterSession(month:month,revision:revision)
                    return (work,try work.list())
                }
                if !Task.isCancelled {session=work;library=books}
            }catch{if !Task.isCancelled {loadError=error.localizedDescription}}
        }
        .sheet(item:$edit){opening in
            let selection=opening.selection
            if let session,let library{
                LetterEditor(selection:selection,session:session,accounts:library.accounts,showPreview:opening.preview){next in saved(next,selection.kind != "custom")}
            }
        }
        .alert("حذف الكتاب المخصص؟",isPresented:Binding(get:{pending != nil},set:{if !$0{pending=nil}}),presenting:pending){book in
            Button("إلغاء",role:.cancel){}
            Button("حذف القالب",role:.destructive){remove(book)}
        }message:{book in Text("سيُحذف «"+book.title+"» من النسخة المحلية.")}
        .alert("تعذّرت العملية",isPresented:Binding(get:{failure != nil},set:{if !$0{failure=nil}})){
            Button("موافق"){}
        }message:{Text(failure ?? "")}
    }
    private func card(_ book:LetterDraft,label:String,builtin:Bool,activate:@escaping()->Void)->some View{
        VStack(alignment:.leading,spacing:10){
            HStack{
                Image(systemName:builtin ? "building.columns":"doc.richtext").font(.title2).foregroundStyle(.teal)
                    .frame(width:34,height:34).background(.teal.opacity(0.1),in:RoundedRectangle(cornerRadius:9))
                Text(label).font(.headline).lineLimit(2)
                Spacer()
                if !builtin {Menu{actions(book)}label:{Image(systemName:"ellipsis.circle")}.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("خيارات الكتاب")}
            }
            Text(book.recipient).foregroundStyle(.secondary).lineLimit(1)
            Text(book.subject).lineLimit(1)
            Divider()
            HStack {
                Button(action:activate){Label("معاينة الكتاب",systemImage:"doc.viewfinder")}
                Spacer()
            }
        }.padding(15).background(.regularMaterial,in:RoundedRectangle(cornerRadius:15))
        .overlay(RoundedRectangle(cornerRadius:15).stroke(.quaternary)).contentShape(Rectangle()).onTapGesture(count:2,perform:activate)
    }
    @ViewBuilder private func actions(_ book:LetterDraft)->some View{
        Button("معاينة الكتاب"){present(book,preview:true)}
        Button("نسخ الكتاب"){var copy=book;copy.id=UUID();copy.title+=" (نسخة)";present(copy,preview:false)}
        Divider()
        Button("حذف الكتاب",role:.destructive){pending=book}.disabled(revision==nil)
    }
    private func present(_ book:LetterDraft,preview:Bool){edit=Opening(selection:LetterSelection(draft:book),preview:preview)}
    private func open(_ kind:String){
        guard let session,!busy else{return}
        busy=true
        Task { @MainActor in
            defer {busy=false}
            do{edit=Opening(selection:try await letterTask {try session.open(kind)},preview:true)}
            catch{failure=error.localizedDescription}
        }
    }
    private func remove(_ book:LetterDraft){
        guard let session,!busy else{return}
        busy=true
        Task { @MainActor in
            defer {busy=false}
            do{saved(try await letterTask{try session.commit(book,kind:"custom",delete:true)},false)}
            catch{failure=error.localizedDescription}
        }
    }
}
