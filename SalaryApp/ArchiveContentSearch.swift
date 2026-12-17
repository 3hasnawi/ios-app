import Foundation
import Observation

@Observable @MainActor final class ArchiveContentSearch {
    private(set) var progress = ""
    private(set) var failure = ""
    private(set) var ready: [UUID:String] = [:]
    private(set) var hits: [ArchivePageHit] = []
    private(set) var term = ""
    private(set) var searching = false
    private var session = UUID()
    private var request = UUID()

    func index(_ books: [OfficialBook]) async {
        let generation = UUID()
        session = generation
        ready = [:]
        failure = ""
        progress = books.isEmpty ? "" : tr("تجهيز فهرس الصفحات…","Preparing page index…")
        let worker = Task.detached(priority:.utility) {
            let index = try ArchivePageIndex()
            try Task.checkCancellation()
            try index.prune(keeping:Set(books.map(\.id)))
            for book in books {
                try Task.checkCancellation()
                do {
                    let digest = try await ArchivePageReader.prepare(book,index:index) { n,count in
                        await MainActor.run {
                            guard self.session == generation else { return }
                            self.progress = "\(book.title) · \(tr("فهرسة الصفحة", "Indexing page")) \(Num.format(n)) / \(Num.format(count))"
                        }
                    }
                    try Task.checkCancellation()
                    await MainActor.run { if self.session == generation { self.ready[book.id] = digest } }
                } catch is CancellationError { throw CancellationError() }
                catch {
                    let message = book.title + " · " + error.localizedDescription
                    await MainActor.run { if self.session == generation { self.failure = tr("تعذّرت الفهرسة", "Could not index") + " · " + message } }
                }
            }
        }
        do { try await withTaskCancellationHandler(operation:{try await worker.value},onCancel:{worker.cancel()}) }
        catch { if session == generation && !Task.isCancelled { failure = error.localizedDescription } }
        if session == generation { progress = "" }
    }

    func find(_ input: String, books: [OfficialBook]) async {
        let generation = UUID()
        request = generation
        if term != input { hits = [] }
        term = input
        searching = !input.isEmpty
        guard !input.isEmpty else { return }
        let worker = Task.detached(priority:.userInitiated) {
            try await Task.sleep(for:.milliseconds(160))
            var metadata = [UUID:String]()
            if ArchivePageIndex.terms(input).count > 1 {
                for book in books {
                    try Task.checkCancellation()
                    metadata[book.id] = ArchivePageIndex.fold(book.searchFields.joined(separator:" "))
                }
            }
            return try ArchivePageIndex().search(input, metadata:metadata)
        }
        do {
            let result = try await withTaskCancellationHandler(operation:{try await worker.value},onCancel:{worker.cancel()})
            if request == generation && !Task.isCancelled { hits = result }
        } catch { if request == generation && !Task.isCancelled { failure = error.localizedDescription } }
        if request == generation { searching = false }
    }
}
