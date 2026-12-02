import XCTest

/// اختبار المشاركة من البداية للنهاية: تصدير كشف PDF ثم "حفظ في الملفات" عبر نافذة المشاركة الحقيقية،
/// ثم "نسخ". سير العمل (simulator.yml) يتحقق بعدها أن الملف المحفوظ في "الملفات" سليم (%PDF ونفس الحجم)
/// وأن الحافظة فيها محتوى الملف.
/// يعمل بلغة النظام الإنجليزية حتى تكون أسماء أزرار نافذة المشاركة ونافذة الملفات ثابتة.
final class ShareTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-skipLock", "YES",
                               "-shareTest", "YES", "-tab", "reports", "-reportByEntity", "NO",
                               "-openReport", "YES", "-openReportTitle", "تنفيذ الرمادي"]
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    /// يختار صيغة الملف من المعاينة ثم يفتح نافذة المشاركة.
    private func openShareSheet(_ format: String = "PDF") {
        let preview = element("previewReport")
        XCTAssertTrue(preview.waitForExistence(timeout: 40))
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: preview)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 90), .completed)
        preview.tap()
        XCTAssertTrue(element("reportPDFPreview").waitForExistence(timeout: 90))
        let share = element("previewExport")
        XCTAssertTrue(share.isHittable)
        share.tap()
        let choice = app.buttons[format]
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        choice.tap()
    }

    /// زر في نافذة المشاركة (قد يحتاج تمريراً لقائمة الإجراءات).
    private func shareAction(_ labels: [String]) -> XCUIElement? {
        let predicate = NSPredicate(format: labels.map { _ in "label ==[c] %@ OR identifier ==[c] %@" }.joined(separator: " OR "),
                                    argumentArray: labels.flatMap { [$0, $0] })
        for attempt in 0..<4 {
            let hit = app.descendants(matching: .any).matching(predicate).firstMatch
            if hit.waitForExistence(timeout: 4) { return hit }
            // قائمة الإجراءات أسفل نافذة المشاركة: تكبير النافذة بسحب خفيف من مقبضها.
            if attempt < 3 {
                let sheet = app.otherElements["ActivityListView"].firstMatch
                (sheet.exists ? sheet : app).swipeUp(velocity: .slow)
            }
        }
        print("SHARE-SHEET-TREE\n" + app.debugDescription)
        return nil
    }

    func testSaveToFiles() { saveToFiles("PDF") }

    func testSaveExcelToFiles() { saveToFiles("Excel") }

    private func saveToFiles(_ button: String) {
        app.launch()
        openShareSheet(button)
        guard let save = shareAction(["Save to Files"]) else {
            XCTFail("Save to Files not found in the share sheet")
            return
        }
        save.tap()
        // نافذة الملفات: اختيار "On My iPhone" إن ظهر، ثم "Save".
        let onDevice = app.buttons.matching(NSPredicate(format: "label CONTAINS 'On My'")).firstMatch
        if onDevice.waitForExistence(timeout: 6) { onDevice.tap() }
        let saveButton = app.buttons["Save"].firstMatch
        XCTAssertTrue(saveButton.waitForExistence(timeout: 15), "Save button")
        saveButton.tap()
        // استبدال ملف بنفس الاسم من تشغيل سابق.
        let replace = app.buttons["Replace"].firstMatch
        if replace.waitForExistence(timeout: 3) { replace.tap() }
        sleep(3)
        print("SHARE saved-to-files")
    }

    func testCopy() {
        app.launch()
        openShareSheet()
        guard let copy = shareAction(["Copy"]) else {
            XCTFail("Copy not found in the share sheet")
            return
        }
        copy.tap()
        sleep(3)
        print("SHARE copied")
    }
}
