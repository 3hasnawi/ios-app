import SwiftUI

struct LetterDesk:View {
    let revision:LocalRevision?
    let month,query:String
    let saved:(LocalSession,Bool)->Void
    @Binding var builtins:Bool
    @LocalState private var session:LetterSession?
    let snapshot:PayrollSnapshot
    @Binding var library:LetterLibrary?
    @LocalState private var indexed:[DeskLine]?
    private enum Intent { case preview,copy,delete }
    @LocalState private var requested:(Int,Intent)?
    @LocalState private var newPending=false
    private struct Opening:Identifiable {
        let session:LetterSession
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
                DeskTabs("مكتبة الكتب", selection: $builtins, options: [(false,"مسوداتي"), (true,"القوالب الأساسية")]).frame(maxWidth:320)
                Spacer()
                if busy || newPending || requested != nil {ProgressView().controlSize(.small)}
                Button {
                    if let library,session != nil {create(library)}
                    else {newPending=true;if loadError != nil {retry+=1}}
                }label:{Label("مسودة جديدة",systemImage:"plus")}.deskButtons(primary:true).disabled(newPending || requested != nil)
            }
            if let library {
                let custom=library.custom.filter{matches([$0.title,$0.recipient,$0.subject,$0.number,$0.body].joined(separator:" "))}
                let standard=library.builtin.filter{matches($0.label+" "+$0.template.title)}
                if builtins ? standard.isEmpty:custom.isEmpty {
                    ContentUnavailableView(query.isEmpty ? "أنشئ أول مسودة":"لا توجد نتائج مطابقة",systemImage:"doc.badge.plus",description:Text(query.isEmpty ? "ابدأ بمسودة جديدة أو انتقل إلى القوالب الأساسية.":"جرّب اسماً أو موضوعاً آخر."))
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
            }else if !builtins,let indexed {
                indexedCards(indexed)
            }else{ProgressView("جارٍ فتح المكتبة…").frame(maxWidth:.infinity,maxHeight:.infinity)}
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
                if library==nil,!builtins,indexed==nil,revision != nil {
                    let entries=try? await letterTask { [snapshot] in try snapshot.lines(.custom,month:"") }
                    try Task.checkCancellation()
                    indexed=entries
                }
                let (work,books)=try await letterTask { [month,revision,library] in
                    let work=try LetterSession(month:month,revision:revision)
                    if let library {
                        if library.custom.contains(where: { $0.transferLink != nil }) {
                            try work.stageLinkedLibrary()
                        }
                        return (work,library)
                    }
                    return (work,try work.list())
                }
                try Task.checkCancellation()
                session=work
                library=books
                if newPending {newPending=false;create(books)}
                else if let (i,intent)=requested {
                    requested=nil
                    // Never select by title alone. Two templates can have the same name.
                    guard let indexed,indexed.indices.contains(i),books.custom.indices.contains(i),
                          indexed[i].first==books.custom[i].title,indexed[i].third==books.custom[i].recipient,
                          indexed[i].last==books.custom[i].subject,indexed[i].second==books.custom[i].number,
                          indexed[i].note==books.custom[i].body else{
                        failure="تغيّرت قائمة الكتب. اختر الكتاب مرة أخرى."
                        return
                    }
                    act(intent,books.custom[i])
                }
                indexed=nil
            }catch{
                if !Task.isCancelled {requested=nil;newPending=false;loadError=error.localizedDescription}
            }
        }
        .onDisappear { if edit == nil { session = nil } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            session = nil
        }
        .sheet(item:$edit){opening in
            let selection=opening.selection
            if let library{
                LetterEditor(selection:selection,session:opening.session,accounts:library.accounts,showPreview:opening.preview){next in saved(next,selection.kind != "custom")}
            }
        }
        .alert("حذف المسودة؟",isPresented:Binding(get:{pending != nil},set:{if !$0{pending=nil}}),presenting:pending){book in
            Button("إلغاء",role:.cancel){}
            Button("حذف المسودة",role:.destructive){remove(book)}
        }message:{book in Text("سيُحذف «"+book.title+"» من النسخة المحلية.")}
        .alert("تعذّرت العملية",isPresented:Binding(get:{failure != nil},set:{if !$0{failure=nil}})){
            Button("موافق"){}
        }message:{Text(failure ?? "")}
    }
    private func card(_ book:LetterDraft,label:String,builtin:Bool,activate:@escaping()->Void)->some View{
        summary(label,book.recipient,book.subject,builtin:builtin,activate:activate){actions(book)}
    }
    private func summary<Actions:View>(_ label:String,_ recipient:String,_ subject:String,builtin:Bool,activate:@escaping()->Void,@ViewBuilder menu:@escaping()->Actions)->some View{
        VStack(alignment:.leading,spacing:10){
            HStack{
                Image(systemName:builtin ? "building.columns":"doc.richtext").font(.title2).foregroundStyle(DeskPalette.teal)
                    .frame(width:34,height:34).background(DeskPalette.teal.opacity(0.1),in:RoundedRectangle(cornerRadius:9))
                Text(label).font(.headline).lineLimit(2)
                Spacer()
                if !builtin {Menu{menu()}label:{Image(systemName:"ellipsis.circle")}.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("خيارات المسودة")}
            }
            Text(recipient).foregroundStyle(.secondary).lineLimit(1)
            Text(subject).lineLimit(1)
            Divider()
            HStack {
                Button(action:activate){Label("معاينة الكتاب",systemImage:"doc.viewfinder")}
                Spacer()
            }
        }.padding(15).background(.regularMaterial,in:RoundedRectangle(cornerRadius:15))
        .overlay(RoundedRectangle(cornerRadius:15).stroke(.quaternary)).contentShape(Rectangle()).onTapGesture(count:2,perform:activate)
    }
    @ViewBuilder private func indexedCards(_ rows:[DeskLine])->some View {
        let indices=rows.indices.filter{i in
            let row=rows[i]
            return matches([row.first,row.third,row.last,row.second,row.note].joined(separator:" "))
        }
        if indices.isEmpty {
            ContentUnavailableView(query.isEmpty ? "أنشئ أول مسودة":"لا توجد نتائج مطابقة",systemImage:"doc.badge.plus")
        }else{
            ScrollView {
                LazyVGrid(columns:[GridItem(.adaptive(minimum:275),spacing:14)],spacing:14){
                    ForEach(indices,id:\.self){i in
                        let row=rows[i]
                        summary(row.first,row.third,row.last,builtin:false,activate:{requested=(i,.preview)}){
                            options{requested=(i,$0)}
                        }
                        .contextMenu{options{requested=(i,$0)}}
                    }
                }.padding(4)
            }.disabled(requested != nil || newPending)
        }
    }
    private func create(_ books:LetterLibrary){
        var draft=books.blank
        draft.id=UUID()
        present(draft,preview:false)
    }
    @ViewBuilder private func options(_ action:@escaping(Intent)->Void)->some View{
        Button("معاينة الكتاب"){action(.preview)}
        Button("نسخ المسودة"){action(.copy)}
        Divider()
        Button("حذف المسودة",role:.destructive){action(.delete)}.disabled(revision==nil)
    }
    private func actions(_ book:LetterDraft)->some View {options{act($0,book)}}
    private func act(_ intent:Intent,_ book:LetterDraft){
        switch intent {
        case .preview:present(book,preview:true)
        case .copy:var copy=book;copy.id=UUID();copy.title+=" (نسخة)";present(copy,preview:false)
        case .delete:pending=book
        }
    }
    private func present(_ book:LetterDraft,preview:Bool){
        guard let session else{return}
        edit=Opening(session:session,selection:LetterSelection(draft:book,isNewDraft:!preview),preview:preview)
    }
    private func open(_ kind:String){
        guard let session,!busy else{return}
        busy=true
        Task { @MainActor in
            defer {busy=false}
            do{edit=Opening(session:session,selection:try await letterTask {try session.open(kind)},preview:true)}
            catch{failure=error.localizedDescription}
        }
    }
    private func remove(_ book:LetterDraft){
        guard let session,!busy else{return}
        busy=true
        Task { @MainActor in
            defer {busy=false}
            do{saved(try await letterTask{try session.commit(book,kind:"custom",delete:true,original:book)},false)}
            catch{failure=error.localizedDescription}
        }
    }
}
