import SwiftUI
import QuickLookThumbnailing

struct AdasaSearchBar:View{
    @ObservedObject var model:AdasaLibrary
    @FocusState var focus:Bool
    var body:some View{
        HStack(spacing:12){
            Image(systemName:"magnifyingglass")
            TextField("ابحث داخل الصور وملفات PDF",text:$model.filter.text)
                .textFieldStyle(.plain).font(.system(size:16)).multilineTextAlignment(.leading).focused($focus)
                .onKeyPress(.downArrow){model.step(1);return .handled}
                .onKeyPress(.upArrow){model.step(-1);return .handled}
            if !model.filter.text.isEmpty{
                Button{model.filter.text="";focus=true}label:{Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary)}.buttonStyle(.plain)
            }
        }.font(.title3).padding(.horizontal,14).frame(height:42)
        .background{DeskGlass(shape:Capsule(),color:DeskPalette.accent)}.onAppear{DispatchQueue.main.async{focus=true}}

    }
}
struct AdasaResultRow:View{
    let item:AdasaHit,selected:Bool
    @SwiftUI.State private var thumbnail:NSImage?
    var body:some View{
        HStack(spacing:12){
            Group{
                if let thumbnail{Image(nsImage:thumbnail).resizable().scaledToFit()}
                else{Image(systemName:item.url.pathExtension.lowercased()=="pdf" ? "doc.richtext":"photo").font(.title)}
            }.frame(width:39,height:49).shadow(radius:1)
            VStack(alignment:.leading,spacing:4){
                Text(item.name).font(.system(size:15,weight:.semibold)).lineLimit(1).truncationMode(.middle)
                Text((item.hits.first?.possible==true ? "قراءة محتملة · ":"")+item.snippet).font(.callout).lineLimit(1).opacity(0.85)
                Label(item.url.deletingLastPathComponent().lastPathComponent,systemImage:"folder").font(.caption).lineLimit(1).opacity(0.75)
            }
            Spacer(minLength:0)
            VStack(alignment:.trailing,spacing:8){
                Text(item.url.pathExtension.uppercased()).font(.caption.bold())
                if !item.hits.isEmpty{Text("التطابقات  \(item.hits.count)").font(.caption)}
            }.opacity(0.8)
        }.padding(.horizontal,13).frame(height:80)
        .foregroundStyle(selected ? Color.white:Color.primary)
        .background(selected ? DeskPalette.solidAccent:Color.clear,in:RoundedRectangle(cornerRadius:18))
        .contentShape(Rectangle()).help("انقر مرتين لإظهار الملف في Finder\n"+item.url.path)
        .task(id:item.stamp){
            thumbnail=nil
            guard let info=AdasaFileInfo(item.url),!info.cloud else{return}
            let request=QLThumbnailGenerator.Request(fileAt:item.url,size:CGSize(width:48,height:54),scale:2,representationTypes:.thumbnail)
            let image=try? await QLThumbnailGenerator.shared.generateBestRepresentation(for:request)
            if !Task.isCancelled{thumbnail=image?.nsImage}
        }
    }
}
struct AdasaMainView:View{
    @ObservedObject var model:AdasaLibrary
    @SwiftUI.State private var details=false
    private func resultButton(_ item:AdasaHit)->some View {
        Button{model.selected=item.id}label:{AdasaResultRow(item:item,selected:model.selected==item.id)}
            .buttonStyle(.plain)
            .simultaneousGesture(TapGesture(count:2).onEnded{
                model.selected=item.id
                model.reveal(item)
            })
            .id(item.id)
            .contextMenu{
                Button("فتح الأصل"){model.open(item)}
                Button("إظهار في Finder"){model.reveal(item)}
            }
    }
    var body:some View{
        HStack(spacing:14){
            VStack(spacing:12){
                HStack{Image(systemName:"text.magnifyingglass");Text("مجلدات البحث").font(.headline);Spacer()
                    Button{model.editing=true}label:{Image(systemName:"gearshape")}.deskButtons().help("إعدادات المجلدات")
                }.padding(.horizontal,8)
                HStack(spacing:6){
                    Menu{
                        Button("كل المجلدات"){model.filter.folder=""}
                        ForEach(model.scope.folders.filter{$0.enabled}){folder in
                            Button(folder.name){model.filter.folder=folder.path}
                        }
                        Divider();Button("إدارة المجلدات…"){model.editing=true}
                    }label:{Label(model.filter.folder.isEmpty ? "نطاق البحث":URL(fileURLWithPath:model.filter.folder).lastPathComponent,systemImage:"folder").lineLimit(1)}
                    Menu{
                        ForEach([0,1,7,30,365],id:\.self){days in
                            Button(days==0 ? "كل التواريخ":"آخر \(days) يوم"){model.filter.days=days}
                        }
                    }label:{Text(model.filter.days==0 ? "التاريخ":"\(model.filter.days) يوم")}
                    Menu{
                        Button("الكل"){model.filter.kind=""}
                        Button("صور"){model.filter.kind="صور"}
                        Button("PDF"){model.filter.kind="PDF"}
                    }label:{Text(model.filter.kind.isEmpty ? "النوع":model.filter.kind)}
                }.menuStyle(.button).deskButtons().help("التصفية حسب المجلد وتاريخ التعديل ونوع الملف")
                HStack{Text(model.filter.text.isEmpty ? "الملفات":"نتائج البحث").bold();Spacer();Text("\(model.items.count) ملف").foregroundStyle(.secondary)}.padding(.horizontal,10)
                ScrollViewReader{proxy in
                    ScrollView{
                        LazyVStack(spacing:4){
                            ForEach(model.items){item in
                                resultButton(item)
                            }
                        }
                    }.onChange(of:model.selected){_,id in if let id{proxy.scrollTo(id)}}
                }
                Divider()
                if model.active {
                    VStack(alignment:.leading,spacing:5){
                        Text("المفهرس  \(model.status.indexed) ملف").font(.callout.bold()).monospacedDigit()
                        if model.status.total>0 && (model.busy || model.paused){
                            Text("تمت معالجة \(model.status.done) من \(model.status.total) · المتبقي \(model.status.total-model.status.done)").monospacedDigit()
                        }
                        if model.status.cloud>0 {
                            Button("تخطّى \(model.status.cloud) من السحابة · نطاق البحث"){model.editing=true}.buttonStyle(.link)
                        }
                        if !model.status.issue.isEmpty{Text(model.status.issue).foregroundStyle(.orange).lineLimit(2)}
                    }.font(.caption).frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,10)
                }
                HStack{
                    Button{details.toggle()}label:{
                        HStack{
                            Image(systemName:model.status.issue.isEmpty ? "externaldrive":"exclamationmark.triangle")
                            VStack(alignment:.leading){
                                Text(model.paused ? "الفهرسة متوقفة مؤقتاً":model.busy ? "فهرسة الملفات":"الفهرس المحلي").bold()
                                Text(model.busy ? model.status.detail:model.storage).lineLimit(1).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }.buttonStyle(.plain).popover(isPresented:$details){
                        VStack(alignment:.leading,spacing:9){
                            Text("الفهرس المحلي").font(.headline)
                            Text(model.storage)
                            if model.status.usingCPU{Text("قراءة النصوص باستخدام المعالج")}
                            Text("ملفات فُهرست في آخر فحص  \(model.status.changed)")
                            Text("عناصر سحابية متخطّاة  \(model.status.cloud)")
                            Text("تعذّرت قراءتها  \(model.status.errors)")
                            if !model.status.issue.isEmpty{Text(model.status.issue).foregroundStyle(.orange)}
                            Text("البحث السريع   ⌃ ⌥ Space")
                        }.padding().frame(width:275)
                    }
                    Spacer()
                    if model.busy && model.status.total>0{
                        let fraction=Double(model.status.done)/Double(model.status.total)
                        ZStack{Circle().stroke(.secondary.opacity(0.2),lineWidth:3);Circle().trim(from:0,to:fraction).stroke(.blue,lineWidth:3).rotationEffect(.degrees(-90));Text("\(Int(fraction*100))٪").font(.caption2)}.frame(width:34,height:34)
                    }
                    Button{if model.busy{model.pause()}else{model.scan()}}label:{Image(systemName:model.busy ? "pause.circle":model.paused ? "play.circle":"arrow.clockwise.circle").font(.title2)}.buttonStyle(.plain).disabled(!model.active).help(model.busy ? "إيقاف مؤقت":"تحديث الفهرس")
                }.padding(8)
            }.padding(10).frame(minWidth:266,idealWidth:305,maxWidth:330).background(DeskPalette.surface,in:RoundedRectangle(cornerRadius:22))
            VStack(spacing:10){
                AdasaSearchBar(model:model).frame(maxWidth:470).padding(.horizontal,36)
                if let hit=model.current{
                    AdasaPreview(model:model,hit:hit).id(hit.id)
                }else{
                    Spacer()
                    if model.active{
                        ContentUnavailableView(model.busy ? "جارٍ تجهيز الفهرس":model.status.errors>0 ? "تعذّرت الفهرسة":"لا توجد نتائج",systemImage:"text.magnifyingglass",description:Text(model.status.issue.isEmpty ? "راجع البحث والمجلدات أو نزّل الملفات السحابية في Finder.":model.status.issue))
                    }else{
                        Image(systemName:"text.magnifyingglass").font(.system(size:58)).foregroundStyle(.teal)
                        Text("ابحث داخل صورك ومستنداتك").font(.title.bold())
                        Text("اختر مجلدات OneDrive من Finder. تبقى الفهرسة على هذا الماك.").foregroundStyle(.secondary)
                        Button("اختيار المجلدات"){model.editing=true}.deskButtons(primary:true).controlSize(.large)
                    }
                    Spacer()
                }
            }.padding(.vertical,14).frame(maxWidth:.infinity,maxHeight:.infinity)
        }.padding(10)
        .background(DeskPalette.paper)
        .sheet(isPresented:$model.editing){AdasaScopeView(model:model,draft:model.scope)}
        .alert("عدسة",isPresented:Binding(get:{!model.warning.isEmpty},set:{if !$0{model.warning=""}})){Button("حسناً"){model.warning=""}}message:{Text(model.warning)}
    }
}
