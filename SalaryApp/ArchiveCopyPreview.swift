import SwiftUI
import PDFKit

/// المستطيل يحدّد الموضع على الصفحة المعروضة حتى بعد التكبير أو التمرير.
struct ArchiveCopyPreview: View {
    let url: URL
    let initialPage: Int?
    private final class Viewer { weak var pdf: PDFView? }
    @State private var viewer = Viewer()
    @State private var selecting = false
    @State private var selection = CGRect.zero
    @State private var reviewing = false
    @State private var text = ""
    @State private var message = ""
    @State private var reading = false
    @State private var worker: Task<Void,Never>?

    var body: some View {
        PDFPreview(url:url,initialPage:initialPage,onCreate:{ viewer.pdf = $0 })
            .overlay {
                if selecting {
                    GeometryReader { frame in
                        ZStack(alignment:.topLeading) {
                            Color.clear
                            Rectangle().fill(.blue.opacity(0.15)).border(.blue,width:2)
                                .frame(width:selection.width,height:selection.height)
                                .offset(x:selection.minX,y:selection.minY)
                        }
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance:1).onChanged { drag in
                            selection = CGRect(x:min(drag.startLocation.x,drag.location.x),y:min(drag.startLocation.y,drag.location.y),
                                               width:abs(drag.translation.width),height:abs(drag.translation.height))
                                .intersection(CGRect(origin:.zero,size:frame.size))
                        }.onEnded { drag in
                            read(at:drag.startLocation)
                        })
                    }
                    .environment(\.layoutDirection,.leftToRight)
                }
            }
            .safeAreaInset(edge:.bottom) {
                if selecting {
                    Text(tr("اسحب حول النص أو الرقم لنسخه", "Drag around the text or number to copy"))
                        .font(.callout).padding(8).background(.regularMaterial,in:Capsule())
                }
            }
            .toolbar {
                ToolbarItem(placement:.topBarLeading) {
                    Button(selecting ? tr("إلغاء","Cancel") : tr("نسخ من الصفحة","Copy from page"),
                           systemImage:selecting ? "xmark" : "text.viewfinder") {
                        selection = .zero
                        selecting.toggle()
                    }
                }
            }
            .sheet(isPresented:$reviewing,onDismiss:{ worker?.cancel() }) {
                NavigationStack {
                    Form {
                        if reading { ProgressView(tr("قراءة التحديد…","Reading selection…")) }
                        else {
                            Section {
                                TextField(tr("النص أو الرقم","Text or number"),text:$text,axis:.vertical)
                                    .lineLimit(1...6)
                            } footer: {
                                Text(message.isEmpty ? tr("راجع النص قبل نسخه.","Review the text before copying.") : message)
                            }
                        }
                    }
                    .navigationTitle(tr("نسخ التحديد","Copy selection"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement:.cancellationAction) { Button(tr("إلغاء","Cancel")) { reviewing = false } }
                        ToolbarItem(placement:.confirmationAction) {
                            Button(tr("نسخ","Copy")) { UIPasteboard.general.string = text; reviewing = false }
                                .disabled(reading || text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                        }
                    }
                }.presentationDetents([.medium,.large])
            }
            .onDisappear { worker?.cancel() }
    }

    private func read(at point: CGPoint) {
        guard selection.width >= 4, selection.height >= 4, let pdf = viewer.pdf,
              let page = pdf.page(for:point,nearest:false), let document = pdf.document else { selection = .zero; return }
        let rect = pdf.convert(selection,to:page).intersection(page.bounds(for:pdf.displayBox))
        guard !rect.isEmpty else { selection = .zero; return }
        let index = document.index(for:page)
        selecting = false; text = ""; message = ""; reading = true; reviewing = true
        worker?.cancel()
        let file = url
        worker = Task {
            do {
                let result = try await Task.detached(priority:.userInitiated) {
                    try ArchivePageReader.selectedText(url:file,page:index,region:rect)
                }.value
                guard !Task.isCancelled else { return }
                text = result
                if result.isEmpty { message = tr("تعذّرت قراءة التحديد. يمكنك إدخال الرقم يدوياً.","Could not read this selection. You can enter the number manually.") }
            } catch {
                guard !Task.isCancelled else { return }
                message = error.localizedDescription
            }
            reading = false
        }
    }
}
