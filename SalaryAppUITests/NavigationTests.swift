import XCTest
import UIKit

/// اختبار تنقّل حقيقي: يضغط الأزرار، يكتب في البحث، يفتح النتائج ويرجع، ويمرّر القوائم.
/// كل خطوة تُطبع بسطر STEP (وقت البداية والنهاية والمدة)، وكل مشكلة بسطر ISSUE،
/// والتطبيق نفسه يسجّل تجمّد الواجهة في Documents/perf.txt (-perfLog YES).
final class NavigationTests: XCTestCase {
    private let app = XCUIApplication()
    private var issues: [String] = []

    override func setUp() {
        continueAfterFailure = true
        // نوافذ النظام (مثل تفعيل الإملاء الصوتي) لا علاقة لها بالتطبيق: تُغلق تلقائياً.
        addUIInterruptionMonitor(withDescription: "System alert") { alert in
            for title in ["Not Now", "ليس الآن", "Cancel", "إلغاء", "OK"] where alert.buttons[title].exists {
                alert.buttons[title].tap()
                return true
            }
            return false
        }
        app.launchArguments = ["-AppleLanguages", "(ar)", "-AppleLocale", "ar_IQ", "-perfLog", "YES"]
    }

    func testLockedScreenHidesPayrollFromAccessibility() {
        app.launchArguments += ["-faceIDLock", "YES", "-lockPreview", "YES"]
        app.launch()
        XCTAssertTrue(element("unlockButton").waitForExistence(timeout: 15))
        XCTAssertFalse(app.tabBars.firstMatch.exists)
        XCTAssertFalse(element("homeNetCard").exists)
    }

    func testPinnedArchiveOpensDirectly() {
        continueAfterFailure = false
        app.launchArguments += ["-skipLock", "YES", "-homePinnedWorkItems", "archive"]
        app.launch()
        let archive = element("pinned-archive")
        XCTAssertTrue(archive.waitForExistence(timeout: 30))
        for _ in 0..<4 where !archive.isHittable { app.swipeUp() }
        XCTAssertTrue(archive.isEnabled)
        archive.tap()
        XCTAssertTrue(app.navigationBars["الأرشيف"].waitForExistence(timeout: 10))
    }

    func testTransfersMoreOpensRefundBatch() {
        continueAfterFailure = false
        app.launchArguments += ["-skipLock", "YES", "-seedReportNavigation", "YES", "-homePinnedWorkItems", "transferFiles"]
        app.launch()
        let pin = element("pinned-transferFiles")
        XCTAssertTrue(pin.waitForExistence(timeout: 30))
        pin.tap()
        let more = element("transferMore")
        XCTAssertTrue(more.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["إعدادات التحويل"].exists)
        more.tap()
        XCTAssertTrue(app.buttons["الكتب المخصصة"].exists)
        let refunds = element("transferRefundBatch")
        XCTAssertTrue(refunds.waitForExistence(timeout: 10))
        refunds.tap()
        XCTAssertTrue(app.navigationBars["إعادة المبالغ"].waitForExistence(timeout: 15))
    }

    func testCSVOptionsAndPayerContextMenu() {
        continueAfterFailure = false
        app.launchArguments += ["-skipLock", "YES", "-homePinnedWorkItems", "bankCSV"]
        app.launch()
        let pin = element("pinned-bankCSV")
        XCTAssertTrue(pin.waitForExistence(timeout: 30))
        for _ in 0..<4 where !pin.isHittable { app.swipeUp() }
        pin.tap()
        let options = app.navigationBars.buttons["bankCSVOptions"]
        XCTAssertTrue(options.waitForExistence(timeout: 10))
        XCTAssertLessThan(options.frame.midX, app.frame.midX)
        options.tap()
        XCTAssertTrue(app.buttons["استيراد ملف Excel"].waitForExistence(timeout: 5))
        app.buttons["بيانات الدافع والحوالة"].tap()
        XCTAssertTrue(app.navigationBars["الدافع والحوالة"].waitForExistence(timeout: 5))
        app.buttons["إلغاء"].tap()
        let payer = element("bankCSVPayerCard")
        XCTAssertTrue(payer.waitForExistence(timeout: 5))
        payer.press(forDuration: 1.0)
        let action = app.buttons["بيانات الدافع والحوالة"]
        XCTAssertTrue(action.waitForExistence(timeout: 5))
        XCTAssertTrue(action.isHittable)
        XCTAssertTrue(app.frame.contains(action.frame))
        // iOS positions the menu according to the available space.
        let outsideY: CGFloat = action.frame.midY < app.frame.midY ? 0.87 : 0.13
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: outsideY)).tap()
        XCTAssertTrue(action.waitForNonExistence(timeout: 5))
        XCTAssertTrue(payer.waitForExistence(timeout: 5))
        payer.press(forDuration: 1.0)
        XCTAssertTrue(action.waitForExistence(timeout: 5))
        action.tap()
        XCTAssertTrue(app.navigationBars["الدافع والحوالة"].waitForExistence(timeout: 5))
    }

    func testBankGroupTotalOpensBeneficiariesAndActions() {
        continueAfterFailure = false
        app.launchArguments += ["-skipLock", "YES", "-seedReportNavigation", "YES", "-homePinnedWorkItems", "transferFiles"]
        app.launch()
        let pin = element("pinned-transferFiles")
        XCTAssertTrue(pin.waitForExistence(timeout: 30))
        pin.tap()
        for category in ["rafidain", "otherBanks"] {
            let group = element("transferGroup-" + category)
            XCTAssertTrue(group.waitForExistence(timeout: 15))
            for _ in 0..<4 where !group.isHittable { app.swipeUp() }
            group.tap()
            let total = element("bankGroupTotal")
            XCTAssertTrue(total.waitForExistence(timeout: 10))
            XCTAssertTrue(app.staticTexts["الشهر"].exists)
            XCTAssertFalse(app.staticTexts["الجهة الدافعة"].exists)
            XCTAssertFalse(app.staticTexts["تدقيق إصدار المجموعة"].exists)
            XCTAssertTrue(app.buttons["تصدير CSV"].exists)
            XCTAssertTrue(element("bankGroupPreview").exists)
            total.tap()
            XCTAssertTrue(app.navigationBars["مبالغ الجهات"].waitForExistence(timeout: 10))
            XCTAssertFalse(app.buttons["تصدير CSV"].exists)
            XCTAssertFalse(element("bankGroupPreview").exists)
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(total.waitForExistence(timeout: 10))
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
    }

    func testTrustAndFundingPinsShareARowAndOpenDirectly() {
        continueAfterFailure = false
        app.launchArguments += ["-skipLock", "YES", "-seedReportNavigation", "YES", "-homePinnedWorkItems", "salaryTrust|fundingExpenses"]
        app.launch()
        let trust = element("pinned-salaryTrust")
        let funding = element("pinned-fundingExpenses")
        XCTAssertTrue(trust.waitForExistence(timeout: 30))
        XCTAssertTrue(funding.exists)
        XCTAssertEqual(trust.frame.minY, funding.frame.minY, accuracy: 2)
        for (button, title) in [(trust, "أمانات الرواتب"), (funding, "المصروفات")] {
            button.tap()
            let detail = app.navigationBars[title]
            XCTAssertTrue(detail.waitForExistence(timeout: 15))
            detail.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.navigationBars["الرئيسية"].waitForExistence(timeout: 8))
        }
    }

    func testHomeReviewReturnsToSameCardWithOneBack() throws {
        func waitUntil(_ timeout: TimeInterval, _ condition: @escaping () -> Bool) -> Bool {
            let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
            return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
        }
        continueAfterFailure = false
        app.launchArguments += ["-skipLock", "YES", "-seedHomeReviewNavigation", "YES", "-selectedMonth", "تشرين الأول 2099"]
        app.launch()
        let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "homeReview-"))
        func current() -> XCUIElement? { cards.allElementsBoundByIndex.first(where: { $0.isHittable }) }
        XCTAssertTrue(waitUntil(40) { current() != nil })
        let initial = try XCTUnwrap(current()).identifier
        XCTAssertTrue(waitUntil(9) { current().map { $0.identifier != initial } ?? false })
        let second = element("homeReview-entity-missing")
        for _ in 0..<16 {
            if second.isHittable { break }
            current()?.swipeRight()
        }
        XCTAssertTrue(second.isHittable)
        second.swipeLeft()
        XCTAssertTrue(waitUntil(2) { !second.isHittable })
        current()?.swipeRight()
        XCTAssertTrue(waitUntil(2) { second.isHittable })
        let position = second.frame.midY
        second.tap()
        let detail = app.navigationBars["جهات غائبة عن الشهر"]
        XCTAssertTrue(detail.waitForExistence(timeout: 20))
        detail.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["الرئيسية"].waitForExistence(timeout: 8))
        XCTAssertTrue(second.isHittable)
        XCTAssertEqual(second.frame.midY, position, accuracy: 5)
    }

    func testReportsBackGestures() {
        app.launchArguments += ["-homePinnedWorkItems", "reports|entities", "-homeHeadlineDeductions", "YES"]
        continueAfterFailure = false
        app.launchArguments += ["-skipLock", "YES", "-seedReportNavigation", "YES"]
        app.launch()
        let home = element("homeNetCard")
        XCTAssertTrue(home.waitForExistence(timeout: 40)); home.tap()
        XCTAssertTrue(app.navigationBars["جهات التنفيذ"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.navigationBars["التقارير"].exists)
        let group = element("reportGroup")
        XCTAssertTrue(group.waitForExistence(timeout: 30)); group.tap()
        XCTAssertTrue(element("previewReport").waitForExistence(timeout: 20))
        func swipeBack() {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5))
            start.press(forDuration: 0.1, thenDragTo: end)
        }
        func backTo(_ title: String) {
            swipeBack()
            let bar = app.navigationBars[title]
            if !bar.waitForExistence(timeout: 8) { swipeBack() }
            XCTAssertTrue(bar.waitForExistence(timeout: 12), "back to \(title): \(app.debugDescription)")
        }
        backTo("جهات التنفيذ")
        backTo("الرئيسية")
    }

    func testExecutionPersonStatementShortcut() {
        continueAfterFailure = false
        app.launchArguments += ["-skipLock", "YES", "-seedReportNavigation", "YES"]
        app.launch()
        let pinned = element("pinned-entities")
        XCTAssertTrue(pinned.waitForExistence(timeout: 30))
        pinned.tap()
        let group = element("reportGroup")
        XCTAssertTrue(group.waitForExistence(timeout: 30))
        group.tap()
        let entries = element("entityEmployeeEntries")
        XCTAssertTrue(entries.waitForExistence(timeout: 30))
        entries.tap()
        let row = element("entityWorklistRow")
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        row.press(forDuration: 1.2)
        app.buttons["كشف استقطاعات المنتسب"].firstMatch.tap()
        XCTAssertTrue(element("deductionSelectedPerson").waitForExistence(timeout: 15))
    }

    func testDeductionComparison() {
        app.launchArguments += ["-tab", "reports", "-compareDeductions", "YES"]
        app.launch()
        guard wait(element("deductionAuditSummary"), "خلاصة مقارنة الاستقطاعات", timeout: 30) else { return }
        let changed = element("deductionTile-changed")
        guard wait(changed, "بطاقة تغيّر المبلغ") else { return }
        changed.tap()
        guard element("deductionChangeList").waitForExistence(timeout: 45) else {
            XCTFail("لم تظهر قائمة تغيّر المبلغ بعد الضغط: \(app.debugDescription)")
            return
        }
        XCTAssertTrue(app.navigationBars["تغيّر المبلغ"].exists || app.staticTexts["تغيّر المبلغ"].exists)
    }

    func testStaffSearchModes() {
        for query in ["فاطمة محمد الدليمي", "١٠٠٠٠٠"] {
            // حتى إذا بقيت إعدادات البحث القديم، تظل الواجهة شاملة وتلقائية.
            app.launchArguments += ["-skipLock", "YES", "-tab", "search", "-fakeStaff", "100", "-unifiedSmartMode", "NO"]
            app.launch()
            guard wait(searchField, "البحث الشامل") else { return }
            XCTAssertFalse(element("searchModeMenu").exists)
            type(query)
            wait(element("resultCard"), "نتيجة البحث التلقائي", timeout: 30)
            app.terminate()
            app.launchArguments = ["-AppleLanguages", "(ar)", "-AppleLocale", "ar_IQ", "-perfLog", "YES"]
        }
    }

    func testRefundFromGlobalSearch() {
        app.launchArguments += ["-skipLock", "YES", "-tab", "search", "-search", "أحمد علي حسين الدليمي"]
        app.launch()
        let card = element("resultCard")
        guard wait(card, "نتيجة المنتسب", timeout: 45) else { return }
        card.press(forDuration: 0.8)
        element("searchRefundAction").tap()
        let field = element("searchRefundAmount")
        guard wait(field, "مبلغ الإعادة") else { return }
        field.tap()
        field.typeText("25000")
        element("saveSearchRefund").tap()
        guard wait(element("viewSearchRefundBatch"), "الدفعة من البحث") else { return }
        card.press(forDuration: 0.8)
        element("searchRefundAction").tap()
        guard wait(field, "تعديل مبلغ موجود") else { return }
        XCTAssertEqual(field.value as? String, "25000")
        element("saveSearchRefund").tap()
        element("viewSearchRefundBatch").tap()
        XCTAssertTrue(app.navigationBars["إعادة المبالغ"].waitForExistence(timeout: 10))
        let inlineAmount = app.textFields["refundRecipientAmount"].firstMatch
        XCTAssertTrue(inlineAmount.waitForExistence(timeout: 10))
        XCTAssertEqual(inlineAmount.value as? String, "25000")
        inlineAmount.tap()
        inlineAmount.typeText("12")
        let entered = inlineAmount.value as? String ?? ""
        XCTAssertEqual(entered.count, 7)
        XCTAssertTrue(entered.contains("12"))
        XCTAssertTrue(app.keyboards.firstMatch.exists)
    }

    func testSalaryTrustGlobalSearch() {
        for query in ["أحمد علي حسين الدليمي", "منتسب أمانات تجريبي فقط"] {
            app.launchArguments += ["-skipLock", "YES", "-tab", "search", "-trustSearchPreview", "YES", "-search", query]
            app.launch()
            guard wait(element("searchTrustSummary"), "ملخص الأمانات في البحث", timeout: 45) else { return }
            XCTAssertFalse(element("searchModeMenu").exists)
            let open = element("searchPersonTrust")
            guard wait(open, "زر عرض الأمانات") else { return }
            open.tap()
            XCTAssertTrue(app.navigationBars["أمانات المنتسب"].waitForExistence(timeout: 15))
            XCTAssertTrue(app.staticTexts["تفاصيل الأشهر"].exists)
            app.terminate()
            app.launchArguments = ["-AppleLanguages", "(ar)", "-AppleLocale", "ar_IQ", "-perfLog", "YES"]
        }
    }

    func testExecutionAccountsMerge() {
        app.launchArguments += ["-skipLock", "YES", "-tab", "settings", "-openAccounts", "YES"]
        app.launch()
        XCTAssertTrue(app.navigationBars["حسابات جهات التنفيذ"].waitForExistence(timeout: 12))
        XCTAssertTrue(app.staticTexts["جهة تجريبية أ"].exists)
        XCTAssertTrue(app.staticTexts["جهة تجريبية ب"].exists) // غابت من الملف الثاني وبقيت محفوظة.
        XCTAssertTrue(app.staticTexts["جهة تجريبية ج"].exists)
        XCTAssertFalse(app.staticTexts["جهة خاطئة"].exists)
    }

    // MARK: - أدوات

    private func step(_ name: String, _ action: () -> Void) {
        let start = Date()
        XCTContext.runActivity(named: name) { _ in action() }
        let end = Date()
        print("STEP \(String(format: "%.3f %.3f", start.timeIntervalSince1970, end.timeIntervalSince1970)) \(Int(end.timeIntervalSince(start) * 1000)) \(name)")
    }

    private func issue(_ text: String) {
        issues.append(text)
        print("ISSUE \(String(format: "%.3f", Date().timeIntervalSince1970)) \(text)")
        if !text.hasPrefix("بطء:") { XCTFail(text) }
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @discardableResult
    private func wait(_ e: XCUIElement, _ what: String, timeout: TimeInterval = 8) -> Bool {
        let start = Date()
        if e.waitForExistence(timeout: timeout) {
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            print("WAIT \(ms) \(what)")
            if ms > 2500 { issue("بطء: \(what) ظهر بعد \(ms)ms") }
            return true
        }
        issue("لم يظهر: \(what)")
        return false
    }

    private var searchTab: XCUIElement {
        let inBar = app.tabBars.buttons["بحث"]
        return inBar.exists ? inBar : app.buttons["بحث"].firstMatch
    }

    private func openGlobalSearch() {
        guard UIDevice.current.userInterfaceIdiom == .phone else { searchTab.tap(); return }
        XCTAssertFalse(app.tabBars.buttons["بحث"].exists)
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.28))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.81))
        for _ in 0..<5 {
            start.press(forDuration: 0.05, thenDragTo: end)
            if searchField.waitForExistence(timeout: 1) { return }
        }
        XCTFail("لم يفتح البحث بالسحب من أعلى الرئيسية")
    }

    private func closeGlobalSearch() {
        guard UIDevice.current.userInterfaceIdiom == .phone else { homeTab.tap(); return }
        let close = app.buttons["closeUnifiedSearch"]
        XCTAssertTrue(close.waitForExistence(timeout: 3))
        close.tap()
        XCTAssertTrue(searchField.waitForNonExistence(timeout: 3))
    }

    private var settingsTab: XCUIElement {
        hideKeyboard()
        let inBar = app.tabBars.buttons["الإعدادات"]
        return inBar.exists ? inBar : app.buttons["الإعدادات"].firstMatch
    }

    private var homeTab: XCUIElement {
        hideKeyboard()
        let inBar = app.tabBars.buttons["الرئيسية"]
        return inBar.exists ? inBar : app.buttons["الرئيسية"].firstMatch
    }

    /// يخفي لوحة المفاتيح قبل الضغط على أزرار الشريط السفلي (حتى لا يقع الضغط على مفاتيحها).
    private func hideKeyboard() {
        guard app.keyboards.firstMatch.exists else { return }
        let list = element("searchList")
        if list.exists { list.swipeDown(velocity: .slow) }
    }

    private var searchField: XCUIElement {
        UIDevice.current.userInterfaceIdiom == .phone ? app.textFields["unifiedSearchField"] : app.searchFields.firstMatch
    }

    private func type(_ text: String) {
        let field = searchField
        guard wait(field, "حقل البحث") else { return }
        field.tap()
        // Allow SwiftUI's search results to settle between words on a loaded simulator.
        let words = text.split(separator: " ", omittingEmptySubsequences: false)
        for (index, word) in words.enumerated() {
            field.typeText((index == 0 ? "" : " ") + word)
            if index + 1 < words.count { usleep(400_000) }
        }
        let value = field.value as? String ?? ""
        if !value.contains(text.trimmingCharacters(in: .whitespaces)) {
            issue("الكتابة في حقل البحث لم تنجح (القيمة: \(value))")
        }
    }

    private func openAndBack(_ index: Int) {
        let cards = app.descendants(matching: .any).matching(identifier: "resultCard")
        guard cards.count > index else { issue("لا توجد نتيجة رقم \(index + 1)"); return }
        step("فتح النتيجة \(index + 1)") {
            cards.element(boundBy: index).tap()
            wait(element("personPartPicker"), "صفحة الشخص")
            if app.tabBars.buttons["المزيد"].exists || app.tabBars.buttons["More"].exists {
                issue("ظهر تبويب المزيد فوق القسيمة وأضيف شريط تنقّل ثانٍ")
            }
            XCTAssertEqual(searchTab.exists, UIDevice.current.userInterfaceIdiom != .phone)
        }
        step("أقسام صفحة الشخص") {
            let picker = element("personPartPicker")
            guard picker.exists else { return }
            for title in ["الأشهر", "الراتب"] where picker.buttons[title].exists {
                picker.buttons[title].tap()
            }
            app.swipeUp()
            app.swipeDown()
        }
        step("رجوع للنتائج") {
            app.navigationBars.buttons.element(boundBy: 0).tap()
            wait(element("resultCard"), "النتائج بعد الرجوع")
        }
    }

    // MARK: - اختيار ملف من نافذة "الملفات" (كما على الجهاز)

    /// يضغط أول عنصر يحتوي أحد النصوص (عناصر نافذة الملفات تختلف حسب اللغة).
    @discardableResult
    private func tapLabel(_ texts: [String], _ what: String, timeout: TimeInterval = 6, in query: XCUIElementQuery? = nil) -> Bool {
        let predicate = NSPredicate(format: texts.map { _ in "label CONTAINS %@" }.joined(separator: " OR "), argumentArray: texts)
        let e = (query ?? app.descendants(matching: .any)).matching(predicate).firstMatch
        guard e.waitForExistence(timeout: timeout) else { print("PICKER missing: \(what)"); return false }
        e.tap()
        return true
    }

    private func pickFile(_ name: String) -> Bool {
        step("فتح الإعدادات للاستيراد") {
            settingsTab.tap()
            let button = element("importFilesButton")
            wait(button, "زر استيراد ملفات")
            if !button.isHittable { issue("زر الاستيراد يحتاج تمريراً: الإعدادات ليست في صفحة واحدة") }
            button.tap()
        }
        var picked = false
        step("اختيار \(name) من نافذة الملفات") {
            // ننتظر نافذة الملفات نفسها (زر "تصفح" في شريطها السفلي) قبل البحث داخلها.
            guard tapLabel(["تصفح", "Browse"], "تبويب تصفح", timeout: 20, in: app.buttons) else { return }
            sleep(1)
            let fileCell = app.cells.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
            if !fileCell.waitForExistence(timeout: 3) {
                tapLabel(["iPhone"], "على iPhone", in: app.cells)
                tapLabel(["الرواتب", "SalaryApp"], "مجلد التطبيق", in: app.cells)
            }
            picked = tapLabel([name], "الملف \(name)", timeout: 8, in: app.cells)
            if picked {
                // زر "فتح" في أعلى النافذة؛ نعيد المحاولة إن لم يُغلق.
                for _ in 0..<3 {
                    let open = app.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", "فتح", "Open")).firstMatch
                    guard open.waitForExistence(timeout: 4) else { break }
                    open.tap()
                    sleep(2)
                    if !open.exists { break }
                }
            }
        }
        return picked
    }

    func testImportThroughPicker() {
        step("تشغيل التطبيق") {
            app.launch()
            wait(app.navigationBars["الرئيسية"], "الشاشة الرئيسية", timeout: 30)
        }
        guard pickFile("رواتب آب 2026") else { issue("تعذّر اختيار الملف من نافذة الملفات (عناصر النافذة لم تُعثر)"); return }
        step("ظهور الفحص أو المراجعة بعد الاختيار") {
            let progress = element("importProgress"), review = element("importAll")
            let start = Date()
            while Date().timeIntervalSince(start) < 25 && !progress.exists && !review.exists { usleep(200_000) }
            if !progress.exists && !review.exists { issue("بعد اختيار الملف لم يظهر شريط الفحص ولا نافذة المراجعة") }
            if review.waitForExistence(timeout: 30) {
                review.tap()
                if app.alerts.firstMatch.waitForExistence(timeout: 30) {
                    print("IMPORT alert: \(app.alerts.firstMatch.label) \(app.alerts.firstMatch.staticTexts.allElementsBoundByIndex.map(\.label))")
                    app.alerts.firstMatch.buttons.firstMatch.tap()
                } else { issue("لم تظهر رسالة نتيجة الاستيراد") }
            } else { issue("لم تظهر نافذة المراجعة") }
        }
        step("انتظار انتهاء النسخ الاحتياطي التلقائي") {
            let progress = element("importProgress")
            let start = Date()
            while progress.exists && Date().timeIntervalSince(start) < 60 { usleep(300_000) }
            sleep(1)
        }
        guard pickFile("ملف غير متوافق") else { issue("تعذّر اختيار الملف غير المتوافق"); return }
        step("تنبيه الملف غير المتوافق") {
            let alert = app.alerts.firstMatch
            if alert.waitForExistence(timeout: 30) {
                let text = alert.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " | ")
                print("REJECT alert: \(text)")
                if !text.contains("غير متوافق") { issue("رسالة الرفض لا تذكر السبب: \(text)") }
                alert.buttons.firstMatch.tap()
            } else { issue("لم يظهر تنبيه للملف غير المتوافق") }
        }
        print("RESULT import issues=\(issues.count)")
    }

    // MARK: - الاختبار

    /// يختبر شريط النظام والبحث والعودة والمشاركة دون فرض مقاس مخصص عليه.
    func testSystemNavigationBar() {
        app.launchArguments += ["-homePinnedWorkItems", "reports|entities"]
        let baseArguments = app.launchArguments
        app.launchArguments = baseArguments + ["-skipLock", "YES", "-tab", "settings", "-openSettings", "NO",
                                               "-search", "", "-openFirst", "NO", "-openPerson", "NO", "-share", "NO"]
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 30))
        XCTAssertTrue(settingsTab.isHittable)
        XCTAssertFalse(app.tabBars.buttons["مشاركة"].exists)
        homeTab.tap()
        element("homeShowAllReports").tap()
        XCTAssertFalse(app.navigationBars["التقارير"].exists)
        element("homeShowAllReports").tap()
        XCTAssertTrue(app.navigationBars["الرئيسية"].waitForExistence(timeout: 8))
        if UIDevice.current.userInterfaceIdiom == .phone {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 26)))
            XCTAssertFalse(searchField.waitForExistence(timeout: 0.6), "فتح البحث من سحبة قصيرة")
        }
        openGlobalSearch()
        XCTAssertTrue(searchField.waitForExistence(timeout: 8))
        type("احمد علي")
        XCTAssertTrue(element("resultCard").waitForExistence(timeout: 10))
        closeGlobalSearch()
        openGlobalSearch()
        XCTAssertTrue(searchField.waitForExistence(timeout: 8))
        app.terminate()
        app.launchArguments = baseArguments + ["-skipLock", "YES", "-tab", "search", "-openSettings", "NO",
                                               "-search", "أحمد علي حسين الدليمي", "-openFirst", "NO", "-openPerson", "NO", "-share", "NO"]
        app.launch()
        // نتائج البحث المرحلية قد تبدأ باسم مشابه ترتيب كلماته مختلف.
        let expectedName = "أحمد علي حسين الدليمي"
        let result = app.buttons.matching(identifier: "resultCard")
            .matching(NSPredicate(format: "label CONTAINS %@", expectedName)).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 20))
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: result)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed)
        result.press(forDuration: 1.2)
        let deductionAction = element("employeeDeductionAction")
        guard deductionAction.waitForExistence(timeout: 10) else {
            XCTFail("لم تظهر خيارات الضغط المطول: \(app.debugDescription)")
            return
        }
        let profile = element("employeeProfileAction")
        XCTAssertTrue(profile.exists)
        profile.tap()
        let profileName = element("profileName")
        XCTAssertTrue(profileName.waitForExistence(timeout: 10))
        XCTAssertTrue(profileName.label.contains(expectedName))
        app.buttons["إغلاق"].tap()
        XCTAssertTrue(profileName.waitForNonExistence(timeout: 10))
        result.press(forDuration: 1.2)
        XCTAssertTrue(deductionAction.waitForExistence(timeout: 10))
        deductionAction.tap()
        let selectedPerson = element("deductionSelectedPerson")
        XCTAssertTrue(selectedPerson.waitForExistence(timeout: 10))
        XCTAssertTrue(selectedPerson.label.contains(expectedName), selectedPerson.label)
        app.buttons["إغلاق"].tap()
        // افحص فتح القسيمة من نتيجة البحث نفسها بعد إغلاق كشف الاستقطاعات.
        guard XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: result)], timeout: 10) == .completed else {
            XCTFail("لم تعد نتيجة البحث بعد إغلاق الكشف: \(app.debugDescription)")
            return
        }
        result.tap()
        let payslip = element("personPayslip")
        guard payslip.waitForExistence(timeout: 20) else {
            XCTFail("لم تظهر قسيمة الراتب بعد فتح الاسم: \(app.debugDescription)")
            return
        }
        XCTAssertFalse(app.tabBars.buttons["مشاركة"].exists)
        XCTAssertFalse(app.tabBars.buttons["المزيد"].exists || app.tabBars.buttons["More"].exists)
        XCTAssertEqual(searchTab.exists, UIDevice.current.userInterfaceIdiom != .phone)
        // The receipt may extend below the screen. Press its visible body, rather
        // than a descendant logo image or the offscreen centre of the full page.
        let window = app.windows.firstMatch.frame
        let top = app.navigationBars.firstMatch.frame.maxY + 12
        let bottom = (app.tabBars.firstMatch.exists ? app.tabBars.firstMatch.frame.minY : window.maxY) - 12
        let viewport = CGRect(x: window.minX + 20, y: top,
                              width: window.width - 40, height: bottom - top)
        let visible = payslip.frame.intersection(viewport)
        print("CONTEXT payslip=\(payslip.frame) visible=\(visible)")
        guard !visible.isNull, visible.width > 40, visible.height > 40 else {
            XCTFail("القسيمة ليست ظاهرة داخل مساحة المحتوى: \(app.debugDescription)")
            return
        }
        XCTAssertFalse(app.buttons["كشف استقطاعات المنتسب"].exists)
        let origin = app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0))
        let receipt = origin.withOffset(CGVector(dx: visible.midX, dy: visible.minY + min(100, visible.height / 2)))
        receipt.press(forDuration: 1.2)
        let image = app.buttons["قسيمة راتب"]
        guard image.waitForExistence(timeout: 10) else {
            XCTFail("لم تظهر قائمة مشاركة القسيمة: \(app.debugDescription)")
            return
        }
        let statementAction = element("payslipDeductionAction")
        XCTAssertTrue(statementAction.waitForExistence(timeout: 5))
        XCTAssertTrue(statementAction.isHittable)
        image.tap()
        XCTAssertTrue(app.navigationBars["قسيمة راتب"].waitForExistence(timeout: 8))
        let copy = app.buttons["copyPayslipImage"]
        XCTAssertTrue(copy.waitForExistence(timeout: 15))
        XCTAssertFalse(element("shareSalaryReport").exists)
        copy.tap()
        XCTAssertEqual(copy.label, "تم النسخ")
        app.buttons["إغلاق"].tap()
        receipt.press(forDuration: 1.2)
        app.buttons["تقرير راتب PDF"].tap()
        XCTAssertTrue(element("shareSalaryReport").waitForExistence(timeout: 20))
        XCTAssertFalse(copy.exists)
        app.buttons["إغلاق"].tap()
        receipt.press(forDuration: 1.2)
        statementAction.tap()
        XCTAssertTrue(selectedPerson.waitForExistence(timeout: 10))
        XCTAssertTrue(selectedPerson.label.contains(expectedName))
    }

    func testReportActions() {
        app.launchArguments += ["-skipLock", "YES", "-tab", "reports", "-reportByEntity", "NO",
                                "-openReport", "YES", "-openReportTitle", "تنفيذ الرمادي"]
        app.launch()
        let preview = element("previewReport")
        XCTAssertTrue(preview.waitForExistence(timeout: 30))
        let entityMonth = element("entityMonthMenu")
        XCTAssertTrue(entityMonth.waitForExistence(timeout: 10))
        entityMonth.tap()
        XCTAssertTrue(app.buttons["أيلول 2026"].waitForExistence(timeout: 5))
        app.buttons["أيلول 2026"].tap()
        XCTAssertFalse(element("exportReport").exists)
        entityMonth.tap()
        XCTAssertTrue(app.buttons["تشرين الاول 2026"].waitForExistence(timeout: 5))
        app.buttons["تشرين الاول 2026"].tap()
        let enabled = expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: preview, handler: nil)
        wait(for: [enabled], timeout: 20)
        XCTAssertTrue(preview.isHittable)
        preview.tap()
        XCTAssertTrue(element("reportPDFPreview").waitForExistence(timeout: 25))
        let previewShare = element("previewExport")
        XCTAssertTrue(previewShare.isHittable)
        previewShare.tap()
        XCTAssertTrue(app.buttons["PDF"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Excel"].isHittable)
        element("reportPDFPreview").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75)).tap()
        app.navigationBars.buttons["إغلاق"].tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 8))
        XCTAssertFalse(element("exportReport").exists)
    }

    func testNavigationFlow() {
        app.launchArguments += ["-homePinnedWorkItems", "reports|entities|transferFiles|fundingExpenses"]
        step("تشغيل التطبيق") {
            app.launch()
            wait(app.navigationBars["الرئيسية"], "الشاشة الرئيسية", timeout: 30)
        }
        step("تمرير الرئيسية") {
            app.swipeUp()
            app.swipeDown()
        }
        step("قائمة الأشهر في الرئيسية") {
            let menu = element("homeMonthMenu")
            guard wait(menu, "زر الأشهر") else { return }
            menu.tap()
            let months = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "2026"))
            if wait(months.firstMatch, "شهر محفوظ في القائمة") {
                let visibleMonths = months.allElementsBoundByIndex.filter { $0.isHittable }
                XCTAssertFalse(visibleMonths.isEmpty, "لا توجد أشهر قابلة للاختيار")
                visibleMonths.last?.tap()
            }
            menu.tap()
            if wait(months.firstMatch, "قائمة الأشهر مرة ثانية") {
                let visibleMonths = months.allElementsBoundByIndex.filter { $0.isHittable }
                XCTAssertFalse(visibleMonths.isEmpty, "لا توجد أشهر قابلة للاختيار")
                visibleMonths.first?.tap()
            }
        }
        step("فتح الإعدادات من الشريط السفلي") {
            settingsTab.tap()
            wait(app.navigationBars["الإعدادات"], "الإعدادات")
        }
        step("الإعدادات في صفحة واحدة") {
            let backup = element("backupRow")
            if wait(backup, "صف النسخ الاحتياطي") {
                for _ in 0..<3 where !backup.isHittable { app.swipeUp() }
                backup.tap()
            }
            XCTAssertFalse(element("backgroundOneDriveSync").exists)
            for id in ["saveBackup", "restoreBackup"] {
                let action = element(id)
                if wait(action, "خيار النسخة") {
                    action.tap()
                    wait(app.buttons["OneDrive"], "مجلد OneDrive")
                    wait(app.buttons["محلي"], "ملف محلي")
                    wait(app.buttons["عبر الواي فاي"], "نقل على الشبكة المحلية")
                    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.78)).tap()
                }
            }
            app.navigationBars.buttons.element(boundBy: 0).tap()
            wait(app.navigationBars["الإعدادات"], "العودة إلى الإعدادات")
            if !app.tabBars.buttons["الرئيسية"].exists && !app.buttons["الرئيسية"].exists {
                app.swipeDown()
            }
        }
        step("الرئيسية: بطاقة جهات التنفيذ ثم المعاينة") {
            homeTab.tap()
            let transfers = element("pinned-transferFiles")
            if wait(transfers, "بطاقة تحويلات مالية") {
                transfers.tap()
                wait(app.navigationBars["تحويلات مالية"], "تحويلات مالية")
                app.navigationBars.buttons.element(boundBy: 0).tap()
            }
            let expenses = element("pinned-fundingExpenses")
            if wait(expenses, "بطاقة المصروفات") {
                if !expenses.isHittable { app.swipeUp() }
                expenses.tap()
                wait(app.navigationBars["المصروفات"], "المصروفات")
                wait(element("expensesPDFPreview"), "معاينة مصروفات الشهر")
                let share = element("fundingExpensesShare")
                if wait(share, "زر مشاركة كشف المصروفات") {
                    share.tap()
                    wait(app.buttons["PDF"], "خيار مشاركة PDF")
                    wait(app.buttons["Excel"], "خيار مشاركة Excel")
                    element("expensesPDFPreview").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75)).tap()
                }
                app.navigationBars.buttons.element(boundBy: 0).tap()
                app.swipeDown()
            }
            let card = element("pinned-entities")
            if wait(card, "بطاقة جهات التنفيذ") {
                card.tap()
                wait(app.navigationBars["جهات التنفيذ"], "صفحة جهات التنفيذ")
                if element("transferFilesButton").isHittable { issue("زر تحويلات مالية لا يزال في جهات التنفيذ") }
                let row = element("reportGroup")
                if wait(row, "قائمة الجهات") {
                    row.tap()
                    let preview = element("previewReport")
                    if wait(preview, "زر معاينة الجدول") {
                        preview.tap()
                        wait(element("reportPDFPreview"), "معاينة الجدول", timeout: 20)
                        app.swipeDown(velocity: .fast)
                    }
                    app.navigationBars.buttons.element(boundBy: 0).tap()
                }
                app.navigationBars.buttons.element(boundBy: 0).tap()
            }
        }
        step("الرئيسية: نافذة التصدير") {
            let card = element("pinned-entities")
            if wait(card, "بطاقة جهات التنفيذ") { card.tap() }
            let export = element("deductionExportButton")
            if wait(export, "زر التصدير") {
                export.tap()
                let field = element("exportSearchField")
                if wait(field, "بحث الجهة في نافذة التصدير") {
                    field.tap()
                    field.typeText("فرع")
                }
                let group = element("exportModePicker")
                if group.exists { group.buttons["مجموعة جهات"].tap() }
                wait(element("exportCategory-directorates"), "خيارات المجموعات")
                app.swipeDown(velocity: .fast)
            }
            if app.navigationBars["جهات التنفيذ"].exists {
                app.navigationBars["جهات التنفيذ"].buttons["BackButton"].tap()
            }
            wait(app.navigationBars["الرئيسية"], "الرئيسية بعد التقارير")
        }

        step("البحث بالسحب") {
            openGlobalSearch()
            wait(searchField, "شريط البحث")
        }
        // عند تفعيل البحث يخفي النظام شريط العنوان؛ نتحقق من زر النوع قبل الكتابة.
        step("البحث الشامل تلقائي") {
            XCTAssertFalse(element("searchModeMenu").exists)
        }
        step("كتابة اسم") {
            type("احمد علي")
            wait(element("resultCard"), "نتائج البحث")
        }
        step("تمرير النتائج") {
            let list = element("searchList")
            for _ in 0..<3 { list.swipeUp(velocity: .fast) }
            for _ in 0..<3 { list.swipeDown(velocity: .fast) }
        }
        for i in 0..<3 { openAndBack(i) }

        step("تضييق البحث") {
            searchField.tap()
            if !app.keyboards.firstMatch.waitForExistence(timeout: 2) { searchField.tap() }
            guard app.keyboards.firstMatch.waitForExistence(timeout: 2) else {
                issue("حقل البحث لم يستقبل التركيز للكتابة بعد إغلاق قائمة نوع البحث")
                return
            }
            searchField.typeText(" حسين")
            wait(element("resultCard"), "النتائج بعد تضييق البحث")
        }

        step("الرجوع للرئيسية") {
            closeGlobalSearch()
            wait(app.navigationBars["الرئيسية"], "الرئيسية")
            XCTAssertFalse(element("homeRecents").exists)
        }
        step("العودة للبحث") {
            openGlobalSearch()
            // المشكلة السابقة: شريط البحث يختفي بعد البحث والخروج.
            if !searchField.waitForExistence(timeout: 3) { issue("شريط البحث اختفى بعد العودة للبحث بالسحب") }
        }
        step("فتح من آخر عمليات البحث") {
            guard wait(app.staticTexts["عمليات البحث الأخيرة"], "سجل البحث داخل البحث الشامل") else { return }
            let recent = app.buttons.matching(NSPredicate(format: "label CONTAINS 'احمد' OR label CONTAINS 'أحمد'")).firstMatch
            if wait(recent, "آخر من بحثت عنهم") {
                recent.tap()
                wait(element("resultCard"), "النتائج من آخر عمليات البحث")
            }
        }
        step("تنقّل سريع بين الرئيسية والبحث") {
            for _ in 0..<5 {
                closeGlobalSearch()
                openGlobalSearch()
            }
            if !searchField.waitForExistence(timeout: 3) { issue("شريط البحث اختفى بعد التنقل السريع") }
        }

        print("RESULT issues=\(issues.count)")
    }
}
