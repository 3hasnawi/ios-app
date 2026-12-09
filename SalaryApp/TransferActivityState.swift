import ActivityKit
import Foundation

struct TransferActivityState: ActivityAttributes {
    enum Operation: String, Codable, Hashable { case upload, download, sync }
    enum Stage: String, Codable, Hashable {
        case preparing, uploading, downloading, network, checking, restoring, waiting, review, done, failed

        func label(english: Bool) -> String {
            switch self {
            case .preparing: english ? "Preparing backup" : "تجهيز النسخة"
            case .uploading: english ? "Uploading backup" : "رفع النسخة"
            case .downloading: english ? "Downloading backup" : "تنزيل النسخة"
            case .network: english ? "Waiting for connection" : "بانتظار الاتصال"
            case .checking: english ? "Verifying backup" : "التحقق من النسخة"
            case .restoring: english ? "Restoring data" : "استرجاع البيانات"
            case .waiting: english ? "Waiting to resume" : "بانتظار الاستئناف"
            case .review: english ? "Review local changes" : "مراجعة التعديلات المحلية"
            case .done: english ? "Completed" : "اكتملت العملية"
            case .failed: english ? "Transfer failed" : "تعذّر إكمال العملية"
            }
        }
    }
    struct ContentState: Codable, Hashable {
        var stage: Stage
        var bytes: Int64 = 0
        var total: Int64 = 0
        var restoreFraction: Double?
        var fraction: Double? {
            if let restoreFraction { return restoreFraction }
            guard total > 0, stage == .uploading || stage == .downloading else { return nil }
            return min(1, max(0, Double(bytes) / Double(total)))
        }
        var symbol: String {
            switch stage {
            case .done: "checkmark"
            case .failed: "xmark"
            case .network, .waiting: "pause.fill"
            case .review: "exclamationmark"
            case .uploading: "arrow.up"
            case .downloading: "arrow.down"
            case .restoring: "arrow.counterclockwise"
            case .checking: "checkmark.shield"
            case .preparing: "ellipsis"
            }
        }
    }
    let id: UUID
    let operation: Operation
    let english: Bool
    var title: String {
        switch operation {
        case .upload: english ? "Backup upload" : "رفع نسخة احتياطية"
        case .download: english ? "Backup restore" : "استرجاع نسخة احتياطية"
        case .sync: english ? "OneDrive sync" : "مزامنة OneDrive"
        }
    }
}
