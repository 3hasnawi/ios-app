import Foundation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

nonisolated enum OfficialBookImport: Sendable {
    case pdf(Data, String, Int)
    case photos([Data], String)

    static func files(_ urls: [URL]) throws -> Self {
        let ordered = urls.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        guard let first = ordered.first else { throw OfficialBookError.invalidPages }
        let name = first.deletingPathExtension().lastPathComponent
        func read(_ url: URL) throws -> Data {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            return try BoundedFile.read(url, limit: 60_000_000)
        }
        if ordered.count == 1, first.pathExtension.lowercased() == "pdf" {
            return try document(read(first), name: name)
        }
        guard ordered.allSatisfy({ ["jpg", "jpeg"].contains($0.pathExtension.lowercased()) }) else { throw SelectionError() }
        return .photos(try ordered.map { url in try autoreleasepool { try photo(read(url)) } }, name)
    }

    static func library(_ items: [PhotosPickerItem]) async throws -> Self {
        var pages: [Data] = []
        for item in items {
            try Task.checkCancellation()
            guard let bytes = try await item.loadTransferable(type: Data.self) else { throw OfficialBookError.invalidPages }
            pages.append(try photo(bytes))
        }
        guard !pages.isEmpty else { throw OfficialBookError.invalidPages }
        return .photos(pages, "")
    }

    static func dropped(_ providers: [NSItemProvider]) async throws -> Self {
        guard let first = providers.first else { throw OfficialBookError.invalidPages }
        func bytes(_ item: NSItemProvider, _ type: UTType) async throws -> Data {
            try await withCheckedThrowingContinuation { continuation in
                _ = item.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, error in
                    do {
                        if let error { throw error }
                        guard let url else { throw OfficialBookError.missingFile }
                        continuation.resume(returning: try BoundedFile.read(url, limit: 60_000_000))
                    } catch { continuation.resume(throwing: error) }
                }
            }
        }
        let name = ((first.suggestedName ?? "") as NSString).deletingPathExtension
        if providers.count == 1, first.hasItemConformingToTypeIdentifier(UTType.pdf.identifier) {
            return try await document(bytes(first, .pdf), name: name)
        }
        guard providers.allSatisfy({ $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) &&
                                    !$0.hasItemConformingToTypeIdentifier(UTType.pdf.identifier) }) else { throw SelectionError() }
        var pages: [Data] = []
        for provider in providers {
            try Task.checkCancellation()
            pages.append(try await photo(bytes(provider, .image)))
        }
        return .photos(pages, name)
    }

    private static func photo(_ bytes: Data) throws -> Data {
        try autoreleasepool {
            try OfficialBookScanEnhancement.render(bytes, mode: .original, maxPixels: 3000, jpegQuality: 0.94)
        }
    }

    private static func document(_ data: Data, name: String) throws -> Self {
        .pdf(data, name, try OfficialBookPDF.pageCount(data))
    }

    private struct SelectionError: LocalizedError {
        var errorDescription: String? { tr("اختر ملف PDF واحداً أو مجموعة صور لكتاب واحد.", "Choose one PDF or a set of photos for one document.") }
    }
}
