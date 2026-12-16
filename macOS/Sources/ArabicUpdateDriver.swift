import SwiftUI
import Sparkle

/// Sparkle manages verification and installation. This window owns the Arabic copy
/// and the one-shot response for the current step, independent of the Mac's language.
@MainActor
final class ArabicUpdateDriver: NSObject, SPUUserDriver, NSWindowDelegate {
    private typealias Action = (title: String, run: () -> Void)
    private var primary: Action?
    private var secondary: Action?
    private var skip: (() -> Void)?
    private var received: UInt64 = 0
    private var expected: UInt64 = 0
    private var downloading = false
    private var installedVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    private lazy var window: NSWindow = {
        let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 258),
                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.title = "تحديث محاسبي"
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.center()
        return panel
    }()

    private let progress = UpdateProgress()

    private func present(_ title: String, _ detail: String, symbol: String = "arrow.down.circle.fill",
                         busy: Bool = false, accept: Action? = nil, cancel: Action? = nil, skip: (() -> Void)? = nil) {
        downloading = false
        primary = accept
        secondary = cancel
        self.skip = skip
        progress.fraction = nil
        progress.amount = ""
        window.standardWindowButton(.closeButton)?.isEnabled = cancel != nil
        window.contentView = NSHostingView(rootView: UpdateCard(
            title: title, detail: detail, symbol: symbol, busy: busy, progress: progress,
            accept: accept?.title, cancel: cancel?.title,
            respond: { [weak self] in self?.respond($0) },
            skip: skip == nil ? nil : { [weak self] in
                guard let self, let action = self.skip else { return }
                self.dismissUpdateInstallation()
                action()
            }
        ).deskButtons())
        window.makeKeyAndOrderFront(nil)
    }

    private func respond(_ accepted: Bool) {
        guard let action = accepted ? primary : secondary else { return }
        dismissUpdateInstallation()
        action.run()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        respond(false)
        return false
    }

    func bringForward() -> Bool {
        guard window.isVisible else { return false }
        window.makeKeyAndOrderFront(nil)
        return true
    }

    func dismissUpdateInstallation() {
        primary = nil
        secondary = nil
        skip = nil
        downloading = false
        window.orderOut(nil)
    }

    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        present("فحص التحديثات تلقائياً؟", "يبحث محاسبي عن إصدار جديد كل يوم. يمكنك تغيير هذا الخيار من الإعدادات.",
                accept: ("تفعيل", { reply(.init(automaticUpdateChecks: true, sendSystemProfile: false)) }),
                cancel: ("ليس الآن", { reply(.init(automaticUpdateChecks: false, sendSystemProfile: false)) }))
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        present("جارٍ فحص التحديثات", "الإصدار المثبّت \(installedVersion)", busy: true, cancel: ("إلغاء", cancellation))
    }

    func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState,
                         reply: @escaping (SPUUserUpdateChoice) -> Void) {
        let title = "يتوفر محاسبي \(item.displayVersionString)"
        if item.isInformationOnlyUpdate {
            present(title, "هذا الإصدار غير متاح للتنزيل المباشر.", cancel: ("تم", { reply(.dismiss) }))
            return
        }
        let size = item.contentLength > 0 ? " • \(Self.size(item.contentLength))" : ""
        let ready = state.stage == .installing
        let action = ready ? "تثبيت وإعادة التشغيل" : (state.stage == .downloaded ? "متابعة التحديث" : "تنزيل التحديث")
        present(title, ready ? "احفظ عملك قبل إعادة تشغيل محاسبي." : "الإصدار المثبّت \(installedVersion)\(size)",
                accept: (action, { reply(.install) }), cancel: ("لاحقاً", { reply(.dismiss) }),
                skip: state.stage == .notDownloaded ? { reply(.skip) } : nil)
    }

    // The signed feed contains version and size only. Never render remote HTML in the panel.
    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {}

    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
        let value = (error as NSError).userInfo[SPUNoUpdateFoundReasonKey] as? NSNumber
        let reason = value.flatMap { SPUNoUpdateFoundReason(rawValue: $0.int32Value) }
        let title: String
        switch reason {
        case .onLatestVersion: title = "لديك أحدث إصدار من محاسبي"
        case .systemIsTooOld: title = "يتطلب التحديث إصداراً أحدث من نظام الماك"
        case .systemIsTooNew, .hardwareDoesNotSupportARM64: title = "لا يتوفر تحديث متوافق مع جهازك"
        default: title = "لا توجد تحديثات متاحة حالياً"
        }
        present(title, "الإصدار المثبّت \(installedVersion)", symbol: "checkmark.circle.fill", cancel: ("تم", acknowledgement))
    }

    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        let e = error as NSError
        let message: String
        switch e.domain == SUSparkleErrorDomain ? SUError(rawValue: Int32(clamping: e.code)) : nil {
        case .runningFromDiskImageError, .runningTranslocated:
            message = "انقل محاسبي إلى مجلد التطبيقات وافتحه من هناك، ثم حاول مجدداً."
        case .appcastError, .downloadError:
            message = "تعذّر تنزيل بيانات التحديث. تحقّق من اتصال الإنترنت ثم أعد المحاولة."
        case .signatureError, .validationError, .notValidUpdateError, .downgradeError:
            message = "تعذّر التحقق من سلامة التحديث. أوقف محاسبي التثبيت لحماية جهازك."
        case .appcastParseError: message = "تعذّرت قراءة قائمة الإصدارات. حاول لاحقاً."
        case .temporaryDirectoryError, .fileCopyFailure:
            message = "تعذّر حفظ ملفات التحديث. تحقّق من المساحة المتاحة وصلاحيات الكتابة."
        case .unarchivingError: message = "تعذّر فك حزمة التحديث. أعد تنزيلها."
        case .installationWriteNoPermissionError, .authenticationFailure:
            message = "لا توجد صلاحية كافية لاستبدال التطبيق. تحقّق من صلاحيات مجلد التطبيقات."
        case .relaunchError: message = "تعذّرت إعادة التشغيل. افتح محاسبي من مجلد التطبيقات."
        case .installationCanceledError, .installationAuthorizeLaterError:
            message = "لم يكتمل التثبيت. يمكنك المحاولة لاحقاً."
        default: message = e.domain == NSURLErrorDomain ? "تحقّق من اتصال الإنترنت وأعد المحاولة." : "أعد المحاولة لاحقاً. رمز الخطأ \(e.code)"
        }
        present("تعذّر إكمال التحديث", message, symbol: "exclamationmark.triangle.fill", cancel: ("تم", acknowledgement))
    }

    private static func size(_ bytes: UInt64) -> String {
        let mb = Double(bytes) / 1_000_000
        return mb < 1 ? "\(bytes / 1000) كيلوبايت" : String(format: "%.1f ميغابايت", mb)
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        expected = 0
        received = 0
        present("جارٍ تنزيل التحديث", "سيتم التحقق من توقيع الحزمة قبل التثبيت.", busy: true, cancel: ("إلغاء التنزيل", cancellation))
        downloading = true
    }

    func showDownloadDidReceiveExpectedContentLength(_ length: UInt64) {
        expected = length
        showDownloadDidReceiveData(ofLength: 0)
    }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
        guard downloading else { return }
        received += length
        if expected > 0 && received <= expected {
            let fraction = Double(received) / Double(expected)
            progress.fraction = fraction
            progress.amount = "\(Int(fraction * 100))٪  •  \(Self.size(received)) من \(Self.size(expected))"
        } else {
            progress.fraction = nil
            progress.amount = "تم تنزيل \(Self.size(received))"
        }
    }

    func showDownloadDidStartExtractingUpdate() {
        present("جارٍ تجهيز التحديث", "يتحقق محاسبي من الحزمة ويفكّ ملفاتها.", busy: true)
    }

    func showExtractionReceivedProgress(_ value: Double) {
        if value.isFinite { progress.fraction = min(1, max(0, value)) }
    }

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        present("التحديث جاهز للتثبيت", "احفظ عملك قبل إعادة التشغيل. إذا اخترت «لاحقاً»، قد يكتمل التثبيت عند إغلاق محاسبي.",
                accept: ("تثبيت وإعادة التشغيل", { reply(.install) }), cancel: ("لاحقاً", { reply(.dismiss) }))
    }

    func showInstallingUpdate(withApplicationTerminated terminated: Bool, retryTerminatingApplication retry: @escaping () -> Void) {
        present("جارٍ تثبيت التحديث", "سيُفتح محاسبي تلقائياً بعد اكتمال التثبيت.", busy: true)
    }

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        present("تم تحديث محاسبي", relaunched ? "اكتمل التثبيت وأُعيد فتح التطبيق." : "يمكنك الآن فتح الإصدار الجديد.",
                symbol: "checkmark.circle.fill", cancel: ("تم", acknowledgement))
    }
}

@MainActor private final class UpdateProgress: ObservableObject {
    @Published var fraction: Double?
    @Published var amount = ""
}

private struct UpdateCard: View {
    let title: String
    let detail: String
    let symbol: String
    let busy: Bool
    @ObservedObject var progress: UpdateProgress
    let accept: String?
    let cancel: String?
    let respond: (Bool) -> Void
    let skip: (() -> Void)?

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 36)).foregroundStyle(.tint).accessibilityHidden(true)
            Text(title).font(.title3.bold())
            Text(detail).foregroundStyle(.secondary)
            if busy {
                ProgressView(value: progress.fraction).progressViewStyle(.linear)
                if !progress.amount.isEmpty { Text(progress.amount).font(.caption.monospacedDigit()) }
            }
            HStack {
                if let skip {
                    Button("تخطّي هذا الإصدار", action: skip).deskButtons().controlSize(.small)
                    Spacer()
                }
                if let cancel {
                    Button(cancel) { respond(false) }
                        .keyboardShortcut(.cancelAction)
                }
                if let accept {
                    Button(accept) { respond(true) }
                        .deskButtons(primary:true).keyboardShortcut(.defaultAction)
                }
            }
        }
        .multilineTextAlignment(.center)
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.layoutDirection, .rightToLeft)
        .environment(\.locale, Locale(identifier: "ar_IQ"))
    }
}
