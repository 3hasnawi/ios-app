import SwiftUI
struct AdasaPreview:View {
    @ObservedObject var model:AdasaLibrary
    let hit:AdasaHit
    @SwiftUI.State private var image:CGImage?
    @SwiftUI.State private var error=""
    @SwiftUI.State private var zoom:CGFloat=1

    @SwiftUI.State private var initialZoom:CGFloat?
    private var magnify:some Gesture {
        MagnifyGesture(minimumScaleDelta:0.005)
            .onChanged { value in
                if initialZoom == nil { initialZoom=zoom }
                zoom=min(5,max(1,(initialZoom ?? 1)*value.magnification))
            }.onEnded { _ in initialZoom=nil }
    }
    var match:AdasaMatch{hit.hits.indices.contains(model.position) ? hit.hits[model.position]:AdasaMatch(page:0,rects:[])}
    var body:some View{
        VStack{
            HStack{
                Text(hit.url.lastPathComponent).font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button{model.reveal(hit)}label:{Image(systemName:"folder")}.help("إظهار في Finder").deskButtons()
                Button{model.open(hit)}label:{Label("فتح الأصل",systemImage:"arrow.up.forward.square")}.deskButtons(primary:true)
            }.padding(.horizontal,12)
            if match.possible{
                Label("قراءة محتملة · راجع الكتاب الأصلي",systemImage:"pencil.and.outline").foregroundStyle(.orange)
            }
            if let image{
                GeometryReader{g in
                    let w=CGFloat(image.width),h=CGFloat(image.height)
                    let fit=max(0,min((g.size.width-12)/w,(g.size.height-12)/h))
                    let ratio=fit*zoom
                    ScrollView([.horizontal,.vertical]){
                        Image(decorative:image,scale:1).resizable()
                            .frame(width:w*ratio,height:h*ratio)
                            .overlay(alignment:.topLeading){
                                ForEach(match.rects.indices,id:\.self){i in
                                    let rect=match.rects[i]
                                    RoundedRectangle(cornerRadius:3).fill(.yellow.opacity(0.38))
                                        .overlay(RoundedRectangle(cornerRadius:3).stroke(.orange,lineWidth:1))
                                        .frame(width:rect.width*ratio+4,height:rect.height*ratio+4)
                                        .offset(x:rect.minX*ratio-2,y:(h-rect.maxY)*ratio-2)
                                }
                            }.shadow(color:.black.opacity(0.15),radius:4,y:2)
                            .contentShape(Rectangle())
                            .simultaneousGesture(TapGesture(count:2).onEnded{model.reveal(hit)})
                            .help("قرّب أو باعد بين إصبعين للتكبير والتصغير، وانقر مرتين لإظهار الملف في Finder")
                            .frame(minWidth:g.size.width,minHeight:g.size.height)
                    }


                    .simultaneousGesture(magnify)

                    .environment(\.layoutDirection,.leftToRight)
                }
            }else if !error.isEmpty{ContentUnavailableView(error,systemImage:"doc.questionmark")}
            else{Spacer();ProgressView();Spacer()}
            HStack{
                if !hit.hits.isEmpty{
                    HStack(spacing:12){
                        Button{model.position=max(0,model.position-1)}label:{Image(systemName:"chevron.backward")}.disabled(model.position==0)
                        Text("\(model.position+1) من \(hit.hits.count) · ص \(match.page+1)")
                        Button{model.position+=1}label:{Image(systemName:"chevron.forward")}.disabled(model.position+1>=hit.hits.count)
                    }.padding(.horizontal,14).frame(height:40).background(.thinMaterial,in:Capsule())
                }
                Spacer()
                HStack(spacing:13){
                    Button{zoom=min(5,zoom+0.25)}label:{Image(systemName:"plus.magnifyingglass")}
                    Button{zoom=1}label:{Text("\(Int((zoom*100).rounded()))٪")}.monospacedDigit().help("ملاءمة للنافذة")
                    Button{zoom=max(1,zoom-0.25)}label:{Image(systemName:"minus.magnifyingglass")}
                }.padding(.horizontal,16).frame(height:40).background(.thinMaterial,in:Capsule())
            }.buttonStyle(.plain).monospacedDigit().padding(.horizontal,8)
        }.task(id:"\(hit.stamp)-\(match.page)-\(model.scope.localOnly)"){
            image=nil;error="";zoom=1;initialZoom=nil
            let url=hit.url,n=match.page,local=model.scope.localOnly,stamp=hit.stamp
            do{
                let result=try await Task.detached(priority:.userInitiated){
                    guard let info=AdasaFileInfo(url),!info.directory,info.matchesContent(stamp) else{throw AdasaArchiveFailure("تغيّر الملف، حدّث الفهرس")}
                    guard !local || !info.cloud else{throw AdasaArchiveFailure("نزّل الملف من Finder للمعاينة")}
                    return try AdasaReader.preview(url,n)
                }.value
                try Task.checkCancellation()
                image=result
            }catch{if !Task.isCancelled{self.error=error.localizedDescription}}
        }
    }
}
