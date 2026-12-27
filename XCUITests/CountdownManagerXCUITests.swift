import AppKit
import XCTest
import Carbon
import Darwin
import PDFKit

final class CountdownManagerXCUITests: XCTestCase {
    private let eventID = "11111111-1111-1111-1111-111111111111"
    private let activeSubtaskID = "22222222-2222-2222-2222-222222222222"
    private let completedSubtaskID = "33333333-3333-3333-3333-333333333333"
    private var app: XCUIApplication!
    private var testHome: URL!
    private var defaultsSuiteName: String!
    private var originalPathInputSource: String?

    override func setUpWithError() throws {
        continueAfterFailure = false
        testHome = FileManager.default.temporaryDirectory
            .appendingPathComponent("countdown-xcui-\(UUID().uuidString)", isDirectory: true)
        defaultsSuiteName = [
            "local.countdownmanager.ui-smoke",
            testHome.deletingLastPathComponent().lastPathComponent,
            testHome.lastPathComponent
        ].joined(separator: ".")
        UserDefaults().removePersistentDomain(forName: defaultsSuiteName)
        try FileManager.default.createDirectory(at: testHome, withIntermediateDirectories: true)
        FileManager.default.createFile(
            atPath: testHome.appendingPathComponent(".countdown-xcui-test-environment").path,
            contents: Data()
        )
        try writeFixture()

        app = XCUIApplication()
        app.launchArguments = ["--xcui-testing", "-CountdownLaunchLanguage", "ru", "-AppleLanguages", "(ru)"]
        app.launchEnvironment = ["COUNTDOWN_MANAGER_TEST_HOME": testHome.path]
    }

    override func tearDownWithError() throws {
        try restorePathInputSourceIfNeeded()
        if let app, app.state != .notRunning {
            if testRun?.hasSucceeded == false {
                let snapshot = XCTAttachment(screenshot: app.screenshot())
                snapshot.name = "Failed user scenario"
                snapshot.lifetime = .keepAlways
                add(snapshot)
            }
            app.terminate()
        }
        if testRun?.hasSucceeded == false, let testHome {
            let logURL = testHome.appendingPathComponent("Application Support/CountdownManager/Logs/countdown.log")
            if let log = try? String(contentsOf: logURL, encoding: .utf8) {
                let lifecycle = log.split(separator: "\n").filter {
                    $0.contains("shell.lifecycle") || $0.contains("desktop.")
                }.joined(separator: "\n")
                let trace = XCTAttachment(string: lifecycle)
                trace.name = "Failed scenario lifecycle"
                trace.lifetime = .keepAlways
                add(trace)
            }
        }
        if let defaultsSuiteName {
            UserDefaults().removePersistentDomain(forName: defaultsSuiteName)
        }
        if let testHome {
            try? FileManager.default.removeItem(at: testHome)
        }
        app = nil
        testHome = nil
        defaultsSuiteName = nil
    }

    func testMiniRecordsDraftCancelSaveAndCrossSurfaceEdit() throws {
        // Digits exercise real typing without depending on the owner's active keyboard layout.
        let savedTitle = "202"
        let savedNote = "303"
        let updatedTitle = "404"
        let temporaryTitle = "505"
        try writeItems(persistedItems(), primaryID: nil)
        let eventBytes = try Data(contentsOf: dataURL)
        app.launch()

        let panel = app.windows["main.panel"]
        let recordsTab = panel.radioButtons["Записи"]
        let create = panel.buttons["panel.record.create"]
        XCTAssertTrue(recordsTab.waitForExistence(timeout: 4))
        XCTAssertFalse(create.exists, "The inactive Records section must not expose its empty action")
        recordsTab.click()
        XCTAssertTrue(create.waitForExistence(timeout: 3))
        XCTAssertTrue(panel.staticTexts["Пока нет записей"].exists)
        XCTAssertTrue(waitForAbsence(panel.buttons["event.add"]))

        create.click()
        let title = app.textFields["editor.title"]
        let note = app.textViews["editor.note"]
        let save = app.buttons["editor.save"]
        let cancel = app.buttons["editor.cancel"]
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        XCTAssertFalse(save.isEnabled, "A new record needs a title")
        XCTAssertFalse(app.descendants(matching: .any)["editor.date"].exists)
        XCTAssertFalse(app.checkBoxes["editor.weather"].exists)
        XCTAssertFalse(app.checkBoxes["editor.keep"].exists)
        replace(title, with: "101")
        XCTAssertTrue(note.waitForExistence(timeout: 3))
        replace(note, with: "102")
        cancel.click()
        XCTAssertTrue(waitForAbsence(title))
        XCTAssertTrue(create.waitForExistence(timeout: 3))
        XCTAssertFalse(FileManager.default.fileExists(atPath: recordsURL.path))

        create.click()
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        XCTAssertEqual(title.value as? String, "")
        XCTAssertEqual(note.value as? String, "")
        replace(title, with: savedTitle)
        replace(note, with: savedNote)
        save.click()
        XCTAssertTrue(waitForRecordTitles([savedTitle]))
        let saved = try XCTUnwrap(persistedRecords().first)
        let recordID = try XCTUnwrap(saved["id"] as? String)
        XCTAssertEqual(saved["note"] as? String, savedNote)
        XCTAssertNil(saved["date"])

        let miniEdit = panel.buttons["panel.record.edit.\(recordID)"]
        XCTAssertTrue(miniEdit.waitForExistence(timeout: 3))
        panel.buttons["desktop.open"].click()
        let desktop = app.windows["desktop.window"]
        XCTAssertTrue(desktop.waitForExistence(timeout: 4))
        desktop.radioButtons["Записи"].click()
        let record = desktop.buttons["desktop.record.\(recordID)"]
        XCTAssertTrue(record.waitForExistence(timeout: 3))
        XCTAssertTrue(record.isSelected, "The desktop should select the sole synchronized record")
        let desktopEdit = desktop.buttons["Редактировать запись"]
        XCTAssertTrue(desktopEdit.waitForExistence(timeout: 3))
        desktopEdit.click()
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        XCTAssertEqual(title.value as? String, savedTitle)
        XCTAssertEqual(note.value as? String, savedNote)
        replace(title, with: updatedTitle)
        assertEscapeCancelsRecordDeletion(keeping: updatedTitle, title: title)
        save.click()
        XCTAssertTrue(waitForRecordTitles([updatedTitle]))
        XCTAssertTrue(waitForAbsence(title))

        desktop.buttons["desktop.panel"].click()
        XCTAssertTrue(panel.waitForExistence(timeout: 4))
        clickVisibleMiniControl(miniEdit)
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        XCTAssertEqual(title.value as? String, updatedTitle)
        XCTAssertEqual(note.value as? String, savedNote)
        replace(title, with: temporaryTitle)
        assertEscapeCancelsRecordDeletion(keeping: temporaryTitle, title: title)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(waitForAbsence(title))
        XCTAssertTrue(waitForRecordTitles([updatedTitle]))
        XCTAssertEqual(try Data(contentsOf: dataURL), eventBytes)
    }

    private func assertEscapeCancelsRecordDeletion(keeping draft: String, title: XCUIElement) {
        let delete = app.buttons["record.delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 3))
        delete.click()
        let confirmation = app.buttons["Не удалять"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 3))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(waitForAbsence(confirmation))
        XCTAssertTrue(title.exists, "Escape must dismiss only the delete confirmation")
        XCTAssertEqual(title.value as? String, draft)
    }

    func testDragRecordCardsSharesPersistedOrderBetweenSurfaces() throws {
        let firstID = "42000000-0000-0000-0000-000000000001"
        let secondID = "42000000-0000-0000-0000-000000000002"
        let records: [[String: Any]] = [
            ["id": firstID, "title": "First record", "subtasks": [], "attachments": [], "links": []],
            ["id": secondID, "title": "Second record", "subtasks": [], "attachments": [], "links": []]
        ]
        try JSONSerialization.data(withJSONObject: records).write(to: recordsURL, options: .atomic)
        let eventBytes = try Data(contentsOf: dataURL)
        app.launch()

        let panel = app.windows["main.panel"]
        let openDesktop = panel.buttons["desktop.open"]
        XCTAssertTrue(openDesktop.waitForExistence(timeout: 4))
        openDesktop.click()
        let desktop = app.windows["desktop.window"]
        let desktopRecords = desktop.radioButtons["Записи"]
        XCTAssertTrue(desktopRecords.waitForExistence(timeout: 4))
        desktopRecords.click()
        let firstCard = desktop.buttons["desktop.record.\(firstID)"]
        let secondCard = desktop.buttons["desktop.record.\(secondID)"]
        XCTAssertTrue(secondCard.waitForExistence(timeout: 3))
        dragRecordCard(from: secondCard, to: firstCard)
        XCTAssertTrue(waitForRecordTitles(["Second record", "First record"]), "Desktop drag must persist the new order")

        desktop.buttons["desktop.panel"].click()
        let miniRecords = panel.radioButtons["Записи"]
        XCTAssertTrue(miniRecords.waitForExistence(timeout: 4))
        miniRecords.click()
        let firstTitle = panel.staticTexts["panel.record.title.\(firstID)"]
        let secondTitle = panel.staticTexts["panel.record.title.\(secondID)"]
        XCTAssertTrue(firstTitle.waitForExistence(timeout: 3))
        XCTAssertLessThan(secondTitle.frame.minY, firstTitle.frame.minY)
        dragRecordCard(from: firstTitle, to: secondTitle)
        XCTAssertTrue(waitForRecordTitles(["First record", "Second record"]), "Mini-panel drag must persist the new order")
        XCTAssertLessThan(firstTitle.frame.minY, secondTitle.frame.minY)
        XCTAssertEqual(try persistedRecords() as NSArray, records as NSArray)
        XCTAssertEqual(try Data(contentsOf: dataURL), eventBytes)
    }

    private func dragRecordCard(from source: XCUIElement, to target: XCUIElement) {
        let center = CGVector(dx: 0.5, dy: 0.5)
        source.coordinate(withNormalizedOffset: center).click(
            forDuration: 0.15, thenDragTo: target.coordinate(withNormalizedOffset: center),
            withVelocity: .slow, thenHoldForDuration: 0.2
        )
    }

    func testDesktopRecordsSectionQueriesAndDeleteConfirmation() throws {
        let alphaID = "41000000-0000-0000-0000-000000000001"
        let betaID = "41000000-0000-0000-0000-000000000002"
        let records: [[String: Any]] = [
            ["id": alphaID, "title": "Alpha", "note": "Newer", "subtasks": [], "attachments": [], "links": []],
            ["id": betaID, "title": "Beta", "note": "Older", "subtasks": [], "attachments": [], "links": []]
        ]
        try JSONSerialization.data(withJSONObject: records).write(to: recordsURL, options: .atomic)
        try writeItems(persistedItems(), primaryID: nil)
        let eventBytes = try Data(contentsOf: dataURL)
        let recordBytes = try Data(contentsOf: recordsURL)
        try configureDesktopPreview()
        app.launch()

        let desktop = app.windows["desktop.window"]
        XCTAssertTrue(desktop.waitForExistence(timeout: 4))
        let recordsTab = desktop.radioButtons["Записи"]
        let eventsTab = desktop.radioButtons["События"]
        let search = desktop.textFields["desktop.search"]
        let alpha = desktop.buttons["desktop.record.\(alphaID)"]
        let beta = desktop.buttons["desktop.record.\(betaID)"]
        let betaDetail = desktop.descendants(matching: .any)["desktop.record.detail.\(betaID)"]
        let event = desktop.buttons["desktop.event.\(eventID)"]
        XCTAssertTrue(recordsTab.waitForExistence(timeout: 3))
        recordsTab.click()
        XCTAssertTrue(beta.waitForExistence(timeout: 3))
        XCTAssertTrue(alpha.exists)
        XCTAssertTrue(waitForAbsence(event))
        let center = CGVector(dx: 0.5, dy: 0.5)
        beta.coordinate(withNormalizedOffset: center).click()
        XCTAssertTrue(betaDetail.waitForExistence(timeout: 3))
        replace(search, with: "Beta")
        XCTAssertTrue(waitForAbsence(alpha))
        XCTAssertTrue(betaDetail.exists)

        eventsTab.click()
        XCTAssertTrue(event.waitForExistence(timeout: 3))
        XCTAssertTrue(waitForAbsence(beta))
        XCTAssertTrue(waitForValue(search, equals: ""))
        replace(search, with: "XCUITest Event")
        XCTAssertTrue(event.exists)

        recordsTab.click()
        XCTAssertTrue(waitForValue(search, equals: "Beta"))
        XCTAssertTrue(betaDetail.waitForExistence(timeout: 3))
        XCTAssertTrue(waitForAbsence(alpha))
        replace(search, with: "XCUITest Event")
        let reset = desktop.buttons["Показать все записи"]
        XCTAssertTrue(reset.waitForExistence(timeout: 3), "An event title must not match the record search")
        XCTAssertTrue(waitForAbsence(beta))
        reset.coordinate(withNormalizedOffset: center).click()
        XCTAssertTrue(beta.waitForExistence(timeout: 3))
        beta.coordinate(withNormalizedOffset: center).click()

        let remove = desktop.buttons["Удалить запись: Beta"]
        let cancel = desktop.buttons["Не удалять"]
        let confirm = desktop.buttons["Удалить запись"]
        let confirmationTitle = desktop.staticTexts["Удалить запись «Beta»?"]
        XCTAssertTrue(remove.waitForExistence(timeout: 3))
        remove.coordinate(withNormalizedOffset: center).click()
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        XCTAssertEqual(confirmationTitle.label, "Удалить запись «Beta»?")
        cancel.coordinate(withNormalizedOffset: center).click()
        XCTAssertTrue(waitForAbsence(confirm))
        XCTAssertEqual(try Data(contentsOf: recordsURL), recordBytes)
        remove.coordinate(withNormalizedOffset: center).click()
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        confirm.coordinate(withNormalizedOffset: center).click()
        XCTAssertTrue(waitForRecordTitles(["Alpha"]))
        XCTAssertTrue(waitForAbsence(beta))
        XCTAssertTrue(alpha.exists)

        eventsTab.click()
        XCTAssertTrue(waitForValue(search, equals: "XCUITest Event"))
        XCTAssertTrue(event.waitForExistence(timeout: 3))
        XCTAssertEqual(try Data(contentsOf: dataURL), eventBytes)
    }

    func testMoneyNativeAmountEntryAndExactRowDeletionAcrossSurfaces() throws {
        let neighborID = "74000000-0000-0000-0000-000000000001"
        try writeMoneyFixture(id: neighborID, note: "701", amount: 2_500)
        try writeItems(persistedItems(), primaryID: nil)
        let eventBytes = try Data(contentsOf: dataURL)
        try configureDesktopPreview()
        let panel = launchMoneyMonkeyPanel()
        panel.buttons["panel.money.add"].click()

        let amount = app.textFields["money.editor.amount"]
        let save = app.buttons["money.editor.save"]
        XCTAssertTrue(amount.waitForExistence(timeout: 3))
        XCTAssertFalse(save.isEnabled)
        // Type into the initial focus without clicking the field.
        app.typeText("x-0")
        XCTAssertTrue(waitForValue(amount, equals: "0"))
        XCTAssertFalse(save.isEnabled, "Zero must remain unsavable")
        app.typeKey(.delete, modifierFlags: [])
        app.typeText("37,5.6x9")
        XCTAssertTrue(waitForValue(amount, equals: "37,56"), "Reject a second separator, letters and excess precision")
        XCTAssertTrue(save.isEnabled)
        replace(app.textFields["money.editor.note"], with: "702")
        save.click()
        XCTAssertTrue(waitForAbsence(amount))

        let created = try XCTUnwrap(persistedMoney().first { $0["note"] as? String == "702" })
        let createdID = try XCTUnwrap(created["id"] as? String)
        let day = moneyDayFields()
        let chartPointID = "desktop.money.chart.day.\(day["year", default: 0])-\(day["month", default: 0])-\(day["day", default: 0])"
        XCTAssertEqual(created["amount"] as? Int, 3_756)
        XCTAssertEqual(created["kind"] as? String, "expense")
        XCTAssertEqual(created["day"] as? [String: Int], day)
        XCTAssertTrue(waitForValue(panel.staticTexts["panel.money.spent"], equals: "62,56 ₽"))
        assertMoneyRowActions(in: panel, prefix: "panel.money", id: createdID, title: "702")
        let savedBytes = try Data(contentsOf: moneyURL)

        let desktop = openDesktopMoney(from: panel)
        assertMoneyRowActions(in: desktop, prefix: "desktop.money", id: createdID, title: "702")
        let chartPoint = desktop.buttons[chartPointID]
        XCTAssertTrue(waitForValue(chartPoint, equals: moneyChartAccessibilityValue(expenses: 6_256, income: 0)))
        XCTAssertTrue(desktop.buttons["desktop.money.edit.\(neighborID)"].exists)
        desktop.buttons["desktop.money.delete.\(createdID)"].click()
        let desktopConfirmation = "desktop.money.deletion"
        assertMoneyDeletionPrompt(in: desktop, prefix: desktopConfirmation, title: "702", amount: "37,56")
        desktop.buttons["\(desktopConfirmation).cancel"].click()
        XCTAssertTrue(waitForAbsence(desktop.buttons["\(desktopConfirmation).confirm"]))
        XCTAssertEqual(try Data(contentsOf: moneyURL), savedBytes)

        desktop.buttons["desktop.panel"].click()
        let delete = panel.buttons["panel.money.delete.\(createdID)"]
        XCTAssertTrue(delete.waitForExistence(timeout: 4))
        delete.click()
        let miniConfirmation = "panel.money.deletion"
        assertMoneyDeletionPrompt(in: panel, prefix: miniConfirmation, title: "702", amount: "37,56")
        panel.buttons["\(miniConfirmation).confirm"].click()
        XCTAssertTrue(waitForAbsence(delete))
        XCTAssertTrue(panel.buttons["panel.money.edit.\(neighborID)"].exists)
        XCTAssertTrue(waitForValue(panel.staticTexts["panel.money.spent"], equals: "25 ₽"))
        XCTAssertEqual(try persistedMoney().compactMap { $0["id"] as? String }, [neighborID])
        XCTAssertEqual(try Data(contentsOf: dataURL), eventBytes)

        _ = openDesktopMoney(from: panel)
        XCTAssertTrue(waitForValue(desktop.staticTexts["desktop.money.day.spent"], equals: "25 ₽"))
        XCTAssertTrue(waitForValue(chartPoint, equals: moneyChartAccessibilityValue(expenses: 2_500, income: 0)))
        XCTAssertFalse(desktop.buttons["desktop.money.edit.\(createdID)"].exists)
    }

    func testMoneyTodayChartSelectsOperationsWithoutWritingTheJournal() throws {
        let expense = MoneyMonkeyOperation(id: moneyMonkeyFixtureID(41), kind: "expense",
                                          day: moneyDayFields(), amount: 14_502, note: "")
        let income = MoneyMonkeyOperation(id: moneyMonkeyFixtureID(42), kind: "income",
                                         day: expense.day, amount: 31_000, note: "Введённая подпись")
        let bytes = try JSONEncoder().encode([expense, income])
        try bytes.write(to: moneyURL, options: .atomic)
        try configureDesktopPreview()
        let desktop = launchDesktopMoney()
        let today = desktop.radioButtons["Сегодня"]
        let scale = desktop.descendants(matching: .any)["desktop.money.today.chart"].firstMatch
        let expenseAmount = desktop.buttons["desktop.money.today.chart.operation.\(expense.id.uuidString)"]
        let incomeAmount = desktop.buttons["desktop.money.today.chart.operation.\(income.id.uuidString)"]
        XCTAssertFalse(scale.exists, "Money opens in the ordinary 7-day view")
        today.click()
        XCTAssertTrue(scale.waitForExistence(timeout: 4))
        XCTAssertTrue(waitForValue(expenseAmount, equals: "-" + moneyCurrency(expense.amount)))
        XCTAssertTrue(waitForValue(incomeAmount, equals: "+" + moneyCurrency(income.amount)))
        XCTAssertTrue(waitForLabel(expenseAmount, containing: "Расход"))
        XCTAssertTrue(waitForLabel(incomeAmount, containing: income.note))
        XCTAssertFalse(expenseAmount.isSelected)

        expenseAmount.click()
        XCTAssertTrue(expenseAmount.isSelected)
        XCTAssertFalse(incomeAmount.isSelected)
        incomeAmount.click()
        XCTAssertTrue(incomeAmount.isSelected)
        XCTAssertFalse(expenseAmount.isSelected)
        incomeAmount.click()
        XCTAssertFalse(incomeAmount.isSelected)
        XCTAssertTrue(desktop.buttons["desktop.money.edit.\(income.id.uuidString)"].exists)
        XCTAssertEqual(try Data(contentsOf: moneyURL), bytes)

        desktop.radioButtons["30 дней"].click()
        XCTAssertTrue(waitForAbsence(scale))
        let day = expense.day
        let dayKey = "\(day["year", default: 0])-\(day["month", default: 0])-\(day["day", default: 0])"
        let dayPoint = desktop.buttons["desktop.money.chart.day.\(dayKey)"]
        XCTAssertTrue(waitForValue(dayPoint, equals: moneyChartAccessibilityValue(expenses: expense.amount, income: income.amount)))
        today.click()
        XCTAssertTrue(expenseAmount.waitForExistence(timeout: 4))
        XCTAssertFalse(expenseAmount.isSelected)
        XCTAssertFalse(incomeAmount.isSelected)
        XCTAssertEqual(try Data(contentsOf: moneyURL), bytes)
    }

    func testMoneySearchKeyboardFiltersAndEditsHistoricalOperation() throws {
        let oldDate = try XCTUnwrap(Calendar(identifier: .gregorian).date(byAdding: .day, value: -40, to: .now))
        let expense = MoneyMonkeyOperation(id: moneyMonkeyFixtureID(81), kind: "expense",
                                          day: moneyDayFields(for: oldDate), amount: 350_000, note: "Шиномонтаж 704")
        let income = MoneyMonkeyOperation(id: moneyMonkeyFixtureID(82), kind: "income",
                                         day: moneyDayFields(), amount: 350_000, note: "")
        let larger = MoneyMonkeyOperation(id: moneyMonkeyFixtureID(83), kind: "expense",
                                         day: income.day, amount: 3_500_000, note: "Соседняя операция")
        let originalBytes = try JSONEncoder().encode([income, larger, expense])
        try originalBytes.write(to: moneyURL, options: .atomic)
        try writeItems(persistedItems(), primaryID: nil)
        let eventBytes = try Data(contentsOf: dataURL)
        try configureDesktopPreview()
        let desktop = launchDesktopMoney()
        let prefix = "desktop.money.search"
        let search = desktop.textFields[prefix]
        let clear = desktop.buttons["\(prefix).clear"]
        let expenseResult = desktop.buttons["\(prefix).edit.\(expense.id.uuidString)"]
        let incomeResult = desktop.buttons["\(prefix).edit.\(income.id.uuidString)"]
        let largerResult = desktop.buttons["\(prefix).edit.\(larger.id.uuidString)"]
        let dailyIncome = desktop.buttons["desktop.money.edit.\(income.id.uuidString)"]
        XCTAssertTrue(dailyIncome.waitForExistence(timeout: 4))
        XCTAssertFalse(expenseResult.exists)
        desktop.radioButtons["Сегодня"].click()
        let todayChart = desktop.descendants(matching: .any)["desktop.money.today.chart"].firstMatch
        XCTAssertTrue(todayChart.waitForExistence(timeout: 4))

        replace(search, with: "704")
        XCTAssertTrue(expenseResult.waitForExistence(timeout: 3), "A partial note finds an expense outside the chart period")
        XCTAssertFalse(incomeResult.exists)
        XCTAssertTrue(todayChart.exists)
        replace(search, with: "3500")
        XCTAssertTrue(incomeResult.waitForExistence(timeout: 3), "An exact amount finds the operation without a note")
        XCTAssertTrue(expenseResult.exists)
        XCTAssertTrue(incomeResult.isHittable && expenseResult.isHittable)
        XCTAssertFalse(largerResult.exists, "The amount must match exactly")
        XCTAssertLessThan(incomeResult.frame.minY, expenseResult.frame.minY, "The most recent result appears first")
        XCTAssertTrue(desktop.staticTexts["\(prefix).date.\(expense.id.uuidString)"].exists)

        chooseMoneySearchScope("Траты", in: desktop)
        XCTAssertTrue(waitForAbsence(incomeResult))
        XCTAssertTrue(expenseResult.exists)
        chooseMoneySearchScope("Поступления", in: desktop)
        XCTAssertTrue(waitForAbsence(expenseResult))
        XCTAssertTrue(incomeResult.exists)
        clear.click()
        XCTAssertTrue(waitForValue(search, equals: ""))
        XCTAssertTrue(dailyIncome.waitForExistence(timeout: 3))
        XCTAssertTrue(todayChart.exists)
        XCTAssertEqual(try Data(contentsOf: moneyURL), originalBytes)

        replace(search, with: "3500")
        XCTAssertTrue(expenseResult.waitForExistence(timeout: 3))
        XCTAssertTrue(incomeResult.exists, "Clearing the field resets the scope")
        expenseResult.click()
        let amount = app.textFields["money.editor.amount"]
        let note = app.textFields["money.editor.note"]
        XCTAssertTrue(amount.waitForExistence(timeout: 3))
        XCTAssertEqual(note.value as? String, expense.note)
        replace(amount, with: "3501")
        app.buttons["money.editor.cancel"].click()
        XCTAssertTrue(waitForAbsence(amount))
        XCTAssertTrue(waitForValue(search, equals: "3500"))
        XCTAssertTrue(expenseResult.exists)
        XCTAssertEqual(try Data(contentsOf: moneyURL), originalBytes, "Cancel must preserve the exact persisted journal")
        app.typeKey(.rightArrow, modifierFlags: .command)
        app.typeText("0")
        XCTAssertTrue(waitForValue(search, equals: "35000"), "Focus returns to the search field after Cancel")
        replace(search, with: "3500")

        expenseResult.click()
        XCTAssertTrue(amount.waitForExistence(timeout: 3))
        replace(amount, with: "3501")
        app.buttons["money.editor.save"].click()
        XCTAssertTrue(waitForAbsence(amount))
        XCTAssertTrue(waitForAbsence(expenseResult), "A saved amount that no longer matches disappears from the result list")
        XCTAssertTrue(incomeResult.exists)
        XCTAssertTrue(todayChart.exists, "Editing a historical match preserves the selected chart period")
        app.typeKey(.rightArrow, modifierFlags: .command)
        app.typeText("0")
        XCTAssertTrue(waitForValue(search, equals: "35000"), "Focus returns to the search field after Save")
        XCTAssertTrue(largerResult.waitForExistence(timeout: 3))

        let saved = try JSONDecoder().decode([MoneyMonkeyOperation].self, from: Data(contentsOf: moneyURL))
        let updated = MoneyMonkeyOperation(id: expense.id, kind: expense.kind, day: expense.day,
                                          amount: 350_100, note: expense.note)
        XCTAssertEqual(saved.sorted { $0.id.uuidString < $1.id.uuidString }, [updated, income, larger])
        XCTAssertEqual(try Data(contentsOf: dataURL), eventBytes)
    }

    private func chooseMoneySearchScope(_ title: String, in desktop: XCUIElement) {
        let segment = desktop.radioButtons[title]
        if segment.isHittable {
            segment.click()
            return
        }
        let picker = desktop.popUpButtons["desktop.money.search.scope"]
        XCTAssertTrue(picker.waitForExistence(timeout: 3))
        picker.click()
        app.menuItems[title].firstMatch.click()
    }

    func testMoneyMonthlyHistoryShowsDailyTotalsAndSupportsKeyboardNavigation() throws {
        let calendar = Calendar(identifier: .gregorian)
        let today = calendar.startOfDay(for: .now)
        let currentMonth = try XCTUnwrap(calendar.dateInterval(of: .month, for: today)?.start)
        let oldMonth = try XCTUnwrap(calendar.date(byAdding: .month, value: -7, to: currentMonth))
        let oldDate = try XCTUnwrap(calendar.date(byAdding: .day, value: 11, to: oldMonth))
        let oldDay = moneyDayFields(for: oldDate)
        let monthKey = "\(oldDay["year", default: 0])-\(oldDay["month", default: 0])"
        let dayKey = "\(monthKey)-\(oldDay["day", default: 0])"
        let journal = [
            MoneyMonkeyOperation(id: moneyMonkeyFixtureID(1), kind: "expense", day: moneyDayFields(for: today), amount: 14_000, note: "711"),
            MoneyMonkeyOperation(id: moneyMonkeyFixtureID(2), kind: "income", day: oldDay, amount: 9_350, note: "712"),
            MoneyMonkeyOperation(id: moneyMonkeyFixtureID(3), kind: "income", day: moneyDayFields(for: oldMonth), amount: 7_100, note: "713")
        ]
        let bytes = try JSONEncoder().encode(journal)
        try bytes.write(to: moneyURL, options: .atomic)
        try configureDesktopPreview()
        let desktop = launchDesktopMoney()
        let date = desktop.staticTexts["desktop.money.day.date"]
        let dateFormat = Date.FormatStyle(locale: Locale(identifier: "ru_RU")).year().month(.wide).day()
        let oldDayLabel = oldDate.formatted(dateFormat)
        let flow = desktop.radioButtons["Поступления и расходы"]
        let history = desktop.radioButtons["История"]
        let plot = desktop.descendants(matching: .any)["desktop.money.history.plot"].firstMatch
        let inspector = desktop.descendants(matching: .any)["desktop.money.history.inspector"].firstMatch
        let oldestEdit = desktop.buttons["desktop.money.edit.\(journal[2].id)"]
        let laterEdit = desktop.buttons["desktop.money.edit.\(journal[1].id)"]
        let earlyRow = "desktop.money.history.day.\(monthKey)-1"
        let laterRow = "desktop.money.history.day.\(dayKey)"
        let earlySummary = desktop.descendants(matching: .any)[earlyRow].firstMatch
        let laterSummary = desktop.descendants(matching: .any)[laterRow].firstMatch
        let expenses = desktop.staticTexts["desktop.money.history.selected.expenses"]
        let income = desktop.staticTexts["desktop.money.history.selected.income"]

        desktop.radioButtons["12 мес."].click()
        let month = desktop.buttons["desktop.money.chart.month.\(monthKey)"]
        XCTAssertTrue(waitForValue(month, equals: moneyChartAccessibilityValue(expenses: 0, income: 16_450)))
        month.click()
        let oldPoint = desktop.buttons["desktop.money.chart.day.\(dayKey)"]
        let oldAmounts = moneyChartAccessibilityValue(expenses: 0, income: 9_350)
        XCTAssertTrue(waitForValue(oldPoint, equals: oldAmounts))
        XCTAssertTrue(waitForValue(date, equals: oldDayLabel))

        history.click()
        XCTAssertTrue(plot.waitForExistence(timeout: 3))
        XCTAssertTrue(inspector.exists)
        XCTAssertTrue(waitForAbsence(date))
        XCTAssertTrue(laterSummary.waitForExistence(timeout: 3))
        XCTAssertTrue(earlySummary.exists)
        XCTAssertFalse(oldestEdit.exists)
        XCTAssertFalse(laterEdit.exists)
        XCTAssertFalse(desktop.datePickers["desktop.money.day.picker"].exists)
        XCTAssertTrue(waitForValue(expenses, equals: moneyCurrency(0)))
        XCTAssertTrue(waitForValue(income, equals: moneyCurrency(16_450)))
        assertMoneyHistoryDay(in: desktop, row: laterRow, spending: 0, income: 9_350)
        assertMoneyHistoryDay(in: desktop, row: earlyRow, spending: 0, income: 7_100)
        XCTAssertLessThan(laterSummary.frame.midY, earlySummary.frame.midY)
        laterSummary.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        XCTAssertFalse(laterEdit.exists, "A summary row must not expand when clicked")
        XCTAssertFalse(oldestEdit.exists)
        flow.click()
        XCTAssertTrue(waitForValue(oldPoint, equals: oldAmounts))
        XCTAssertTrue(waitForValue(date, equals: oldDayLabel))
        XCTAssertTrue(laterEdit.exists, "Cash flow still exposes editing for the selected day")
        XCTAssertFalse(oldestEdit.exists)
        history.click()
        XCTAssertTrue(plot.waitForExistence(timeout: 3))

        // All eight calendar months have a target, even when no operation occurred in that month.
        plot.coordinate(withNormalizedOffset: CGVector(dx: 0.5 / 8, dy: 0.5)).click()
        app.typeKey(.rightArrow, modifierFlags: [])
        let empty = desktop.staticTexts["desktop.money.history.inspector.empty"]
        XCTAssertTrue(empty.waitForExistence(timeout: 3))
        XCTAssertFalse(laterSummary.exists)
        XCTAssertTrue(waitForValue(income, equals: moneyCurrency(0)))
        app.typeKey(.leftArrow, modifierFlags: [])
        XCTAssertTrue(laterSummary.waitForExistence(timeout: 3))
        XCTAssertFalse(laterEdit.exists)
        XCTAssertFalse(oldestEdit.exists)
        XCTAssertTrue(waitForValue(income, equals: moneyCurrency(16_450)))
        plot.coordinate(withNormalizedOffset: CGVector(dx: 0.5 / 8, dy: 0.5)).click()
        assertMoneyHistoryDay(in: desktop, row: laterRow, spending: 0, income: 9_350)
        XCTAssertFalse(laterEdit.exists)

        let expenseSeries = desktop.buttons["desktop.money.history.expenses"]
        let incomeSeries = desktop.buttons["desktop.money.history.income"]
        expenseSeries.click()
        XCTAssertTrue(waitForAbsence(expenses))
        XCTAssertTrue(waitForValue(income, equals: moneyCurrency(16_450)))
        incomeSeries.click()
        XCTAssertTrue(waitForAbsence(income))
        expenseSeries.click()
        XCTAssertTrue(waitForValue(expenses, equals: moneyCurrency(0)))
        XCTAssertFalse(income.exists)
        incomeSeries.click()
        XCTAssertTrue(waitForValue(income, equals: moneyCurrency(16_450)))
        desktop.radioButtons["3 мес."].click()
        XCTAssertTrue(waitForValue(expenses, equals: moneyCurrency(14_000)))
        XCTAssertTrue(waitForValue(income, equals: moneyCurrency(0)))
        let todayDay = moneyDayFields(for: today)
        let todayKey = "\(todayDay["year", default: 0])-\(todayDay["month", default: 0])-\(todayDay["day", default: 0])"
        let todayRow = "desktop.money.history.day.\(todayKey)"
        let todaySummary = desktop.descendants(matching: .any)[todayRow].firstMatch
        let todayEdit = desktop.buttons["desktop.money.edit.\(journal[0].id)"]
        assertMoneyHistoryDay(in: desktop, row: todayRow, spending: 14_000, income: 0)
        XCTAssertFalse(todayEdit.exists)

        desktop.radioButtons["12 мес."].click()
        plot.coordinate(withNormalizedOffset: CGVector(dx: 0.5 / 8, dy: 0.5)).click()
        XCTAssertTrue(laterSummary.waitForExistence(timeout: 3))
        desktop.radioButtons["Всё"].click()
        plot.coordinate(withNormalizedOffset: CGVector(dx: 0.5 / 8, dy: 0.5)).click()
        XCTAssertTrue(laterSummary.waitForExistence(timeout: 3))
        let search = desktop.textFields["desktop.money.search"]
        let result = desktop.buttons["desktop.money.search.edit.\(journal[1].id)"]
        replace(search, with: "712")
        XCTAssertTrue(result.waitForExistence(timeout: 3))
        XCTAssertTrue(waitForAbsence(laterSummary))
        desktop.radioButtons["6 мес."].click()
        flow.click()
        XCTAssertTrue(result.exists)
        XCTAssertFalse(date.exists)
        history.click()
        XCTAssertTrue(result.exists)
        desktop.buttons["desktop.money.search.clear"].click()
        XCTAssertTrue(waitForAbsence(result))
        XCTAssertTrue(todaySummary.waitForExistence(timeout: 3))
        XCTAssertFalse(laterSummary.exists)
        XCTAssertFalse(todayEdit.exists)
        XCTAssertFalse(date.exists)

        flow.click()
        for period in ["7 дней", "30 дней", "Сегодня"] {
            desktop.radioButtons[period].click()
            XCTAssertTrue(waitForValue(date, equals: today.formatted(dateFormat)))
            XCTAssertTrue(todayEdit.exists)
            XCTAssertFalse(laterEdit.exists)
            XCTAssertFalse(todaySummary.exists)
        }
        XCTAssertEqual(try Data(contentsOf: moneyURL), bytes)
    }

    func testMoneyFirstChartClickLeavesNativeDateEditor() throws {
        let calendar = Calendar(identifier: .gregorian)
        let today = calendar.startOfDay(for: .now)
        let yesterday = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: today))
        let fields = moneyDayFields(for: today)
        let dayKey = "\(fields["year", default: 0])-\(fields["month", default: 0])-\(fields["day", default: 0])"
        let journal = [MoneyMonkeyOperation(id: moneyMonkeyFixtureID(90), kind: "expense",
                                            day: fields, amount: 240_000, note: "Native chart click")]
        let original = try JSONEncoder().encode(journal)
        try original.write(to: moneyURL, options: .atomic)
        try configureDesktopPreview()
        let desktop = launchDesktopMoney()
        let picker = desktop.datePickers["desktop.money.day.picker"]
        let selectedDate = desktop.staticTexts["desktop.money.day.date"]
        let chartDay = desktop.buttons["desktop.money.chart.day.\(dayKey)"]
        let dateFormat = Date.FormatStyle(locale: Locale(identifier: "ru_RU")).year().month(.wide).day()
        XCTAssertTrue(picker.waitForExistence(timeout: 4))
        XCTAssertTrue(chartDay.waitForExistence(timeout: 4))
        let chartFrame = chartDay.frame
        let windowFrame = desktop.frame
        let chartClick = CGPoint(x: chartFrame.midX, y: chartFrame.minY + chartFrame.height / 4)
        XCTAssertTrue(windowFrame.contains(chartClick))
        let chartCoordinate = desktop.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: chartClick.x - windowFrame.minX, dy: chartClick.y - windowFrame.minY))

        for _ in 0..<3 {
            picker.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
                .withOffset(CGVector(dx: 10, dy: 0)).click()
            app.typeKey(.downArrow, modifierFlags: [])
            XCTAssertTrue(waitForValue(selectedDate, equals: yesterday.formatted(dateFormat)),
                          "The native date segment must be editing before the chart click")
            chartCoordinate.click()
            XCTAssertTrue(waitForValue(selectedDate, equals: today.formatted(dateFormat)),
                          "One pointer click should select the chart day while the date editor is focused")
            app.typeKey(.downArrow, modifierFlags: [])
            XCTAssertEqual(selectedDate.value as? String, today.formatted(dateFormat),
                           "The focused date field must stop interpreting the arrow after the chart click")
        }
        XCTAssertEqual(try Data(contentsOf: moneyURL), original)
    }

    func testMoneyNameMapSelectsOnlyMatchingRows() throws {
        let now = Date()
        let today = moneyDayFields(for: now)
        let yesterday = try XCTUnwrap(Calendar(identifier: .gregorian).date(byAdding: .day, value: -1, to: now))
        let first = MoneyMonkeyOperation(id: moneyMonkeyFixtureID(231), kind: "expense", day: moneyDayFields(for: yesterday),
                                         amount: 18_798, note: "Еда")
        let second = MoneyMonkeyOperation(id: moneyMonkeyFixtureID(232), kind: "expense", day: today,
                                          amount: 13_999, note: "еДА")
        let income = MoneyMonkeyOperation(id: moneyMonkeyFixtureID(233), kind: "income", day: today,
                                          amount: 32_797, note: "Еда")
        let bytes = try JSONEncoder().encode([first, second, income])
        try bytes.write(to: moneyURL, options: .atomic)
        try configureDesktopPreview()
        let desktop = launchDesktopMoney()
        let names = desktop.radioButtons["По названиям"]
        XCTAssertTrue(names.waitForExistence(timeout: 4))
        let overview = desktop.scrollViews.containing(.radioButton, identifier: "По названиям").firstMatch
        XCTAssertTrue(overview.waitForExistence(timeout: 3))
        overview.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).scroll(byDeltaX: 0, deltaY: -700)
        XCTAssertTrue(names.wait(for: \.isHittable, toEqual: true, timeout: 3))
        names.click()
        let prefix = "desktop.money.spending.operation."
        let expense = desktop.buttons[prefix + first.id.uuidString]
        XCTAssertTrue(expense.waitForExistence(timeout: 3))
        XCTAssertFalse(desktop.buttons[prefix + second.id.uuidString].exists)
        let value = try XCTUnwrap(expense.value as? String)
        XCTAssertTrue(value.contains("327,97") && value.contains("2 операции") && value.contains("100"))
        let back = desktop.buttons["desktop.money.group.back"]
        let edit = "desktop.money.group.edit."
        for inset in [CGFloat(3), expense.frame.width - 3] {
            let frame = expense.frame
            let viewport = overview.frame.intersection(desktop.frame)
            let visible = frame.intersection(viewport)
            XCTAssertGreaterThan(visible.height, 20)
            let point = CGVector(dx: frame.minX + inset - overview.frame.minX, dy: visible.midY - overview.frame.minY)
            overview.coordinate(withNormalizedOffset: .zero).withOffset(point).click()
            XCTAssertTrue(back.waitForExistence(timeout: 3))
            XCTAssertTrue(desktop.buttons[edit + first.id.uuidString].exists)
            XCTAssertTrue(desktop.buttons[edit + second.id.uuidString].exists)
            XCTAssertLessThan(desktop.buttons[edit + second.id.uuidString].frame.midY,
                              desktop.buttons[edit + first.id.uuidString].frame.midY,
                              "The newer member must appear first even when saved second")
            XCTAssertFalse(desktop.buttons[edit + income.id.uuidString].exists)
            back.click()
            XCTAssertTrue(waitForAbsence(back))
        }
        clickSpendingTile(desktop.buttons[prefix + income.id.uuidString], in: desktop)
        XCTAssertTrue(desktop.buttons[edit + income.id.uuidString].waitForExistence(timeout: 3))
        XCTAssertFalse(desktop.buttons[edit + first.id.uuidString].exists)
        desktop.radioButtons["По датам"].click()
        XCTAssertTrue(waitForAbsence(back))
        XCTAssertTrue(desktop.datePickers["desktop.money.day.picker"].exists)
        XCTAssertEqual(try Data(contentsOf: moneyURL), bytes)

        names.click()
        clickSpendingTile(expense, in: desktop)
        let member = desktop.buttons[edit + first.id.uuidString]
        XCTAssertTrue(member.waitForExistence(timeout: 3))
        member.click()
        let amount = app.textFields["money.editor.amount"]
        let note = app.textFields["money.editor.note"]
        XCTAssertTrue(amount.waitForExistence(timeout: 3))
        XCTAssertEqual(amount.value as? String, "187,98")
        XCTAssertEqual(note.value as? String, first.note)
        replace(note, with: "901")
        app.buttons["money.editor.save"].click()
        XCTAssertTrue(waitForAbsence(amount))
        XCTAssertTrue(waitForAbsence(member))
        XCTAssertTrue(desktop.buttons[edit + second.id.uuidString].exists)
        XCTAssertTrue(waitForLabel(expense, containing: "901"))
        let remaining = desktop.buttons[prefix + second.id.uuidString]
        XCTAssertTrue(remaining.waitForExistence(timeout: 3))
        XCTAssertTrue(try XCTUnwrap(remaining.value as? String).contains("139,99"))
        let renamed = MoneyMonkeyOperation(id: first.id, kind: first.kind, day: first.day, amount: first.amount, note: "901")
        let saved = try JSONDecoder().decode([MoneyMonkeyOperation].self, from: Data(contentsOf: moneyURL))
        XCTAssertEqual(saved, [renamed, second, income])

        let panel = app.windows["main.panel"]
        moneyMonkeyReturnToPanel(desktop: desktop, panel: panel)
        let calendar = Calendar(identifier: .gregorian)
        let month = try XCTUnwrap(calendar.dateInterval(of: .month, for: now)?.start)
        let previous = try XCTUnwrap(calendar.date(byAdding: .month, value: -1, to: month))
        let id = try saveHistoricalMoneyFromMini(panel, day: moneyDayFields(for: previous),
                                               daysBackBeforeMonth: calendar.component(.day, from: now) - 1, note: "902")
        XCTAssertTrue(desktop.buttons["desktop.money.edit." + id].waitForExistence(timeout: 4))
        XCTAssertFalse(back.exists, "A dated handoff must leave the selected period group")
    }

    func testMoneyNameMapFullTitleAndKeyboardSelection() throws {
        let title = String(repeating: "Широкая ", count: 9) + "подпись"
        let first = MoneyMonkeyOperation(id: moneyMonkeyFixtureID(234), kind: "expense", day: moneyDayFields(),
                                         amount: 5_000, note: title)
        let second = MoneyMonkeyOperation(id: moneyMonkeyFixtureID(235), kind: "expense", day: first.day,
                                          amount: 5_000, note: title.lowercased())
        let other = MoneyMonkeyOperation(id: moneyMonkeyFixtureID(236), kind: "expense", day: first.day,
                                         amount: 10_000, note: "Такси")
        let bytes = try JSONEncoder().encode([first, second, other])
        try bytes.write(to: moneyURL, options: .atomic)
        try configureDesktopPreview()
        let desktop = launchDesktopMoney()
        let overview = desktop.scrollViews.containing(.radioButton, identifier: "По названиям").firstMatch
        XCTAssertTrue(overview.waitForExistence(timeout: 3))
        overview.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).scroll(byDeltaX: 0, deltaY: -700)
        desktop.radioButtons["По названиям"].click()
        let key = "desktop.money.spending.operation." + first.id.uuidString
        let tile = desktop.buttons[key]
        let row = desktop.buttons[key + ".amounts"]
        XCTAssertTrue(tile.waitForExistence(timeout: 3))
        XCTAssertGreaterThan(tile.frame.width, 170, "The short amount and count must fit on the main tile")
        XCTAssertFalse(row.exists)
        clickSpendingTile(desktop.buttons["desktop.money.spending.small"], in: desktop)
        XCTAssertTrue(row.waitForExistence(timeout: 3))
        XCTAssertTrue(row.label.contains("подпись"))
        XCTAssertEqual(row.value as? String, tile.value as? String)
        overview.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).scroll(byDeltaX: 0, deltaY: -700)
        let neighbor = desktop.buttons["desktop.money.spending.operation." + other.id.uuidString]
        try assertNameHover(tile: tile, row: row, neighbor: neighbor)
        clickSpendingTile(row, in: desktop)
        let edit = "desktop.money.group.edit."
        XCTAssertTrue(desktop.buttons[edit + first.id.uuidString].waitForExistence(timeout: 3))
        XCTAssertTrue(desktop.buttons[edit + second.id.uuidString].exists)
        XCTAssertFalse(desktop.buttons[edit + other.id.uuidString].exists)
        desktop.buttons[edit + first.id.uuidString].click()
        let amount = app.textFields["money.editor.amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 3))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(waitForAbsence(amount))
        let back = desktop.buttons["desktop.money.group.back"]
        back.click()
        XCTAssertTrue(waitForAbsence(back))
        try assertNameHover(tile: tile, row: row, neighbor: neighbor)
        for _ in 0..<32 {
            app.typeKey(.tab, modifierFlags: [])
            if keyboardFocus.contains(where: { $0.contains(key) && !$0.contains(".amounts") }) { break }
        }
        XCTAssertTrue(keyboardFocus.contains { $0.contains(key) && !$0.contains(".amounts") },
                      "The period tile must accept keyboard focus")
        app.typeKey(.space, modifierFlags: [])
        XCTAssertTrue(desktop.buttons[edit + first.id.uuidString].waitForExistence(timeout: 3))
        XCTAssertTrue(desktop.buttons[edit + second.id.uuidString].exists)
        XCTAssertFalse(desktop.buttons[edit + other.id.uuidString].exists)
        XCTAssertEqual(try Data(contentsOf: moneyURL), bytes)
    }

    private func assertNameHover(tile: XCUIElement, row: XCUIElement, neighbor: XCUIElement,
                                 file: StaticString = #filePath, line: UInt = #line) throws {
        // Sample the row padding and tile stroke away from the text and pointer.
        func red(_ element: XCUIElement, inset: CGFloat) throws -> CGFloat {
            let image = try XCTUnwrap(NSBitmapImageRep(data: element.screenshot().pngRepresentation))
            let x = Int(inset * CGFloat(image.pixelsWide) / element.frame.width)
            let color = try XCTUnwrap(image.colorAt(x: x, y: image.pixelsHigh / 2)?.usingColorSpace(.sRGB))
            return color.redComponent
        }
        neighbor.hover()
        let frames = [tile.frame, row.frame]
        let baseline = try red(row, inset: 3)
        let border = try red(tile, inset: 1.5)
        tile.hover()
        let active = try red(row, inset: 3)
        neighbor.hover()
        let resting = try red(row, inset: 3)
        XCTAssertGreaterThan(abs(active - baseline), 0.025, "Hover must tint the linked row", file: file, line: line)
        XCTAssertEqual(resting, baseline, accuracy: 0.01, "Leaving must clear the tint", file: file, line: line)
        row.hover()
        let outlined = try red(tile, inset: 1.5)
        XCTAssertGreaterThan(abs(outlined - border), 0.1, "Hover must outline the linked tile", file: file, line: line)
        XCTAssertEqual([tile.frame, row.frame], frames, file: file, line: line)
        neighbor.hover()
        XCTAssertEqual(try red(tile, inset: 1.5), border, accuracy: 0.01, "Leaving must clear the outline", file: file, line: line)
    }

    func testMoneyNameSelectionDoesNotReturnAfterJournalConflict() throws {
        let existing = MoneyMonkeyOperation(id: moneyMonkeyFixtureID(237), kind: "expense", day: moneyDayFields(),
                                            amount: 5_000, note: "907")
        try JSONEncoder().encode([existing]).write(to: moneyURL, options: .atomic)
        try configureDesktopPreview()
        let desktop = launchDesktopMoney()
        let overview = desktop.scrollViews.containing(.radioButton, identifier: "По названиям").firstMatch
        XCTAssertTrue(overview.waitForExistence(timeout: 3))
        overview.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).scroll(byDeltaX: 0, deltaY: -700)
        desktop.radioButtons["По названиям"].click()
        clickSpendingTile(desktop.buttons["desktop.money.spending.operation." + existing.id.uuidString], in: desktop)
        let delete = desktop.buttons["desktop.money.group.delete." + existing.id.uuidString]
        XCTAssertTrue(delete.waitForExistence(timeout: 3))
        delete.click()
        let confirm = desktop.buttons["desktop.money.group.deletion.confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        let replacement = MoneyMonkeyOperation(id: moneyMonkeyFixtureID(238), kind: "expense", day: existing.day,
                                               amount: 2_500, note: "908")
        let bytes = try JSONEncoder().encode([replacement])
        try bytes.write(to: moneyURL, options: .atomic)
        confirm.click()
        let retry = desktop.buttons["Повторить"]
        XCTAssertTrue(retry.waitForExistence(timeout: 4))
        XCTAssertEqual(try Data(contentsOf: moneyURL), bytes)
        retry.click()
        let survivingRow = desktop.buttons["desktop.money.edit." + replacement.id.uuidString]
        XCTAssertTrue(survivingRow.waitForExistence(timeout: 4))
        desktop.buttons["desktop.money.add"].click()
        let amount = app.textFields["money.editor.amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 3))
        app.typeText("51")
        replace(app.textFields["money.editor.note"], with: existing.note)
        app.buttons["money.editor.save"].click()
        XCTAssertTrue(waitForAbsence(amount))
        let saved = try JSONDecoder().decode([MoneyMonkeyOperation].self, from: Data(contentsOf: moneyURL))
        XCTAssertEqual(saved.count, 2)
        XCTAssertEqual(saved.last, replacement)
        let added = try XCTUnwrap(saved.first)
        XCTAssertEqual(added.note, existing.note)
        XCTAssertNotEqual(added.id, existing.id)
        XCTAssertTrue(desktop.buttons["desktop.money.edit." + added.id.uuidString].waitForExistence(timeout: 3),
                      "A new transaction with the former name must not revive a stale selection")
        XCTAssertTrue(survivingRow.exists)
        XCTAssertFalse(desktop.buttons["desktop.money.group.back"].exists)
    }

    func testMoneySpendingTilesScrollDrillDownAndKeepSearch() throws {
        let calendar = Calendar(identifier: .gregorian)
        let today = calendar.startOfDay(for: .now)
        let currentMonth = try XCTUnwrap(calendar.dateInterval(of: .month, for: today)?.start)
        let historicalMonth = try XCTUnwrap(calendar.date(byAdding: .month, value: -2, to: currentMonth))
        let historicalDate = try XCTUnwrap(calendar.date(byAdding: .day, value: 12, to: historicalMonth))
        let laterDate = try XCTUnwrap(calendar.date(byAdding: .day, value: 3, to: historicalDate))
        let editedDate = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: laterDate))
        let tinyDate = try XCTUnwrap(calendar.date(byAdding: .day, value: -3, to: historicalDate))
        let fields = moneyDayFields(for: historicalDate)
        let monthKey = String(format: "%04d-%02d", fields["year", default: 0], fields["month", default: 0])
        let dayKey = monthKey + String(format: "-%02d", fields["day", default: 0])
        let expenses = (200..<218).map {
            MoneyMonkeyOperation(id: moneyMonkeyFixtureID($0), kind: "expense", day: fields, amount: 84_050, note: "740")
        }
        let first = try XCTUnwrap(expenses.first)
        let income = MoneyMonkeyOperation(id: moneyMonkeyFixtureID(218), kind: "income", day: fields, amount: 9_000_000, note: "741")
        let later = MoneyMonkeyOperation(id: moneyMonkeyFixtureID(219), kind: "expense",
                                        day: moneyDayFields(for: laterDate), amount: 1_200_000, note: "742")
        let searchMatch = MoneyMonkeyOperation(id: moneyMonkeyFixtureID(220), kind: "expense",
                                              day: moneyDayFields(for: today), amount: 12_300, note: "743")
        let tiny = MoneyMonkeyOperation(id: moneyMonkeyFixtureID(221), kind: "expense",
                                        day: moneyDayFields(for: tinyDate), amount: 5_000, note: "744")
        let bytes = try JSONEncoder().encode(expenses + [income, later, searchMatch, tiny])
        try bytes.write(to: moneyURL, options: .atomic)
        try configureDesktopPreview()
        let desktop = launchDesktopMoney()
        let prefix = "desktop.money.spending"
        let date = desktop.staticTexts["desktop.money.day.date"]
        let dateFormat = Date.FormatStyle(locale: Locale(identifier: "ru_RU")).year().month(.wide).day()

        desktop.radioButtons["12 мес."].click()
        let monthID = "\(prefix).month.\(monthKey)"
        let month = desktop.buttons[monthID + ".group"]
        func mapCurrency(_ cents: Int) -> String {
            (Decimal(cents) / 100).formatted(
                .currency(code: "RUB").precision(.fractionLength(cents.isMultiple(of: 100) ? 0 : 2))
                    .locale(Locale(identifier: "ru_RU"))
            )
        }
        func assertGroupedAmounts(_ target: XCUIElement, id: String, spent: Int, received: Int) {
            let incomeValue = "Приход " + (received == 0 ? "" : "+") + mapCurrency(received)
            let bothAmounts = NSPredicate(format: "value CONTAINS %@ AND value CONTAINS %@",
                                          mapCurrency(-spent), incomeValue)
            let rendered = XCTNSPredicateExpectation(predicate: bothAmounts, object: target)
            XCTAssertEqual(XCTWaiter.wait(for: [rendered], timeout: 3), .completed,
                           "One period target must expose separate signed amounts for both directions")
            XCTAssertFalse(desktop.buttons[id].exists)
            XCTAssertFalse(desktop.buttons[id + ".income"].exists)
        }
        assertGroupedAmounts(month, id: monthID, spent: expenses.count * first.amount + later.amount + tiny.amount, received: income.amount)
        let overview = desktop.scrollViews.containing(.button, identifier: month.identifier).firstMatch
        XCTAssertTrue(overview.waitForExistence(timeout: 3))
        let initialMonthFrame = month.frame
        overview.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).scroll(byDeltaX: 0, deltaY: -250)
        let moved = NSPredicate { _, _ in month.exists && month.frame != initialMonthFrame }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: moved, object: nil)], timeout: 3), .completed,
                       "A wheel event in the Money overview must scroll its spending tiles")
        clickSpendingTile(month, in: desktop)
        XCTAssertTrue(waitForValue(date, equals: laterDate.formatted(dateFormat)))

        let picker = desktop.datePickers["desktop.money.day.picker"]
        let dayID = "\(prefix).day.\(dayKey)"
        let day = desktop.buttons[dayID + ".group"]
        assertGroupedAmounts(day, id: dayID, spent: expenses.count * first.amount, received: income.amount)
        picker.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(CGVector(dx: 10, dy: 0)).click()
        app.typeKey(.downArrow, modifierFlags: [])
        XCTAssertTrue(waitForValue(date, equals: editedDate.formatted(dateFormat)))
        clickSpendingTile(day, in: desktop)
        XCTAssertTrue(waitForValue(date, equals: historicalDate.formatted(dateFormat)),
                      "The first tile click must open the day while the native date segment is editing")
        app.typeKey(.downArrow, modifierFlags: [])
        XCTAssertEqual(date.value as? String, historicalDate.formatted(dateFormat),
                       "The tile click must end date editing before the next key")

        let search = desktop.textFields["desktop.money.search"]
        let searchResult = desktop.buttons["desktop.money.search.edit.\(searchMatch.id.uuidString)"]
        let expenseTileID = "\(prefix).operation.\(first.id.uuidString)"
        let expenseTile = desktop.descendants(matching: .any).matching(identifier: expenseTileID).firstMatch
        let incomeTileID = "\(prefix).operation.\(income.id.uuidString)"
        let incomeTile = desktop.descendants(matching: .any).matching(identifier: incomeTileID).firstMatch
        XCTAssertTrue(expenseTile.waitForExistence(timeout: 3))
        XCTAssertTrue(incomeTile.waitForExistence(timeout: 3))
        XCTAssertFalse(desktop.descendants(matching: .any).matching(identifier: "\(prefix).kind").firstMatch.exists)
        XCTAssertFalse(desktop.buttons[expenseTileID].exists)
        XCTAssertFalse(desktop.buttons[incomeTileID].exists)
        replace(search, with: "123")
        XCTAssertTrue(searchResult.waitForExistence(timeout: 3))
        XCTAssertTrue(incomeTile.exists)
        clickSpendingTile(desktop.buttons["\(prefix).back"], in: desktop)
        let laterFields = moneyDayFields(for: laterDate)
        let laterDayKey = monthKey + String(format: "-%02d", laterFields["day", default: 0])
        let laterDayID = "\(prefix).day.\(laterDayKey)"
        let laterGroup = desktop.buttons[laterDayID + ".group"]
        assertGroupedAmounts(laterGroup, id: laterDayID, spent: later.amount, received: 0)
        clickSpendingTile(laterGroup, in: desktop)
        XCTAssertTrue(waitForValue(search, equals: "123"))
        XCTAssertTrue(searchResult.exists, "Browsing the tiles must keep the search inspector visible")
        desktop.buttons["desktop.money.search.clear"].click()
        XCTAssertTrue(waitForAbsence(searchResult))
        XCTAssertTrue(waitForValue(date, equals: laterDate.formatted(dateFormat)))
        XCTAssertTrue(desktop.buttons["desktop.money.edit.\(later.id.uuidString)"].waitForExistence(timeout: 3))

        clickSpendingTile(desktop.buttons["\(prefix).back"], in: desktop)
        clickSpendingTile(desktop.buttons["\(prefix).small"], in: desktop)
        let tinyDayKey = monthKey + String(format: "-%02d", moneyDayFields(for: tinyDate)["day", default: 0])
        let tinyDayID = "\(prefix).day.\(tinyDayKey)"
        let tinyRow = desktop.buttons[tinyDayID + ".group.amounts"]
        assertGroupedAmounts(tinyRow, id: tinyDayID, spent: tiny.amount, received: 0)
        XCTAssertFalse(desktop.buttons[tinyDayID + ".group"].exists, "The passive canvas group must not duplicate the fallback button")
        clickSpendingTile(tinyRow, in: desktop)
        XCTAssertTrue(waitForValue(date, equals: tinyDate.formatted(dateFormat)))
        XCTAssertTrue(desktop.buttons["desktop.money.edit.\(tiny.id.uuidString)"].waitForExistence(timeout: 3))
        XCTAssertEqual(try Data(contentsOf: moneyURL), bytes)
    }

    private func clickSpendingTile(_ tile: XCUIElement, in desktop: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        guard tile.waitForExistence(timeout: 3) else {
            XCTFail("Missing mosaic target: \(tile)", file: file, line: line)
            return
        }
        let id = tile.identifier
        let overview = desktop.scrollViews.containing(.button, identifier: id).firstMatch
        guard overview.waitForExistence(timeout: 3) else {
            XCTFail("Missing scroll view containing \(id)", file: file, line: line)
            return
        }
        for attempt in 0...4 {
            let scrollFrame = overview.frame
            let viewport = scrollFrame.intersection(desktop.frame)
            let target = tile.frame
            let visible = target.intersection(viewport)
            if visible.width >= 12, visible.height >= 12 {
                // Deliver a pointer event where the user can see the group, independent of its AX hit point.
                overview.coordinate(withNormalizedOffset: .zero).withOffset(
                    CGVector(dx: visible.midX - scrollFrame.minX, dy: visible.midY - scrollFrame.minY)
                ).click()
                return
            }
            guard attempt < 4, !target.isEmpty, !viewport.isEmpty else {
                XCTFail("\(id) lacks a visible click area. Target \(target), viewport \(viewport), intersection \(visible)",
                        file: file, line: line)
                return
            }
            overview.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .scroll(byDeltaX: 0, deltaY: target.minY < viewport.minY ? 180 : -180)
            let moved = NSPredicate { _, _ in tile.exists && tile.frame != target }
            _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: moved, object: nil)], timeout: 1)
        }
    }

    private func assertMoneyHistoryDay(in desktop: XCUIElement, row: String, spending: Int, income: Int) {
        XCTAssertFalse(desktop.buttons[row].exists, "A History summary cannot be a button")
        let spent = desktop.staticTexts[row + ".spent"]
        let received = desktop.staticTexts[row + ".received"]
        XCTAssertTrue(waitForValue(spent, equals: moneyCurrency(spending)))
        XCTAssertTrue(waitForValue(received, equals: moneyCurrency(income)))
    }

    func testMoneyHistoricalMiniHandoffOpensCashFlowDayWithoutReplayingRequest() throws {
        let calendar = Calendar(identifier: .gregorian)
        let today = calendar.startOfDay(for: .now)
        let currentMonth = try XCTUnwrap(calendar.dateInterval(of: .month, for: today)?.start)
        let historicalDate = try XCTUnwrap(calendar.date(byAdding: .month, value: -1, to: currentMonth))
        let daysBackBeforeMonth = calendar.component(.day, from: today) - 1
        let historicalDay = moneyDayFields(for: historicalDate)
        let dayKey = "\(historicalDay["year", default: 0])-\(historicalDay["month", default: 0])-\(historicalDay["day", default: 0])"
        let newestDate = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: currentMonth))
        let newestDay = moneyDayFields(for: newestDate)
        let newestKey = "\(newestDay["year", default: 0])-\(newestDay["month", default: 0])-\(newestDay["day", default: 0])"
        let existing = MoneyMonkeyOperation(id: moneyMonkeyFixtureID(44), kind: "expense",
                                            day: historicalDay, amount: 2_500, note: "741")
        let current = MoneyMonkeyOperation(id: moneyMonkeyFixtureID(45), kind: "income",
                                           day: moneyDayFields(for: today), amount: 3_000, note: "742")
        let laterOperations = (2...calendar.component(.day, from: newestDate)).map { day in
            var fields = historicalDay
            fields["day"] = day
            return MoneyMonkeyOperation(id: moneyMonkeyFixtureID(100 + day), kind: "expense",
                                        day: fields, amount: 1_000, note: "")
        }
        let original = [existing, current] + laterOperations
        try JSONEncoder().encode(original).write(to: moneyURL, options: .atomic)
        try configureDesktopPreview()
        let desktop = launchDesktopMoney()
        let panel = app.windows["main.panel"]
        let history = desktop.radioButtons["История"]
        let date = desktop.staticTexts["desktop.money.day.date"]
        let dateFormat = Date.FormatStyle(locale: Locale(identifier: "ru_RU")).year().month(.wide).day()
        let expectedDate = historicalDate.formatted(dateFormat)
        let oldSummary = desktop.descendants(matching: .any)["desktop.money.history.day.\(dayKey)"].firstMatch
        let newestSummary = desktop.descendants(matching: .any)["desktop.money.history.day.\(newestKey)"].firstMatch
        let existingEdit = desktop.buttons["desktop.money.edit.\(existing.id.uuidString)"]
        history.click()
        XCTAssertTrue(desktop.descendants(matching: .any)["desktop.money.history.inspector"].firstMatch.waitForExistence(timeout: 3))
        XCTAssertFalse(existingEdit.exists)
        let search = desktop.textFields["desktop.money.search"]
        let result = desktop.buttons["desktop.money.search.edit.\(current.id.uuidString)"]
        replace(search, with: current.note)
        XCTAssertTrue(result.waitForExistence(timeout: 3))

        moneyMonkeyReturnToPanel(desktop: desktop, panel: panel)
        XCTAssertFalse(panel.textFields["desktop.money.search"].exists)
        let firstID = try saveHistoricalMoneyFromMini(
            panel, day: historicalDay, daysBackBeforeMonth: daysBackBeforeMonth, note: "743"
        )
        let firstEdit = desktop.buttons["desktop.money.edit.\(firstID)"]
        XCTAssertTrue(waitForValue(date, equals: expectedDate), "The dated handoff must select the saved date in cash flow")
        XCTAssertTrue(waitForValue(search, equals: ""), "The dated handoff clears the retained desktop search")
        XCTAssertFalse(result.exists)
        XCTAssertTrue(firstEdit.waitForExistence(timeout: 4))
        XCTAssertTrue(firstEdit.isHittable, "The operation must be directly editable after historical handoff")
        XCTAssertTrue(existingEdit.exists)

        let afterFirstSave = try Data(contentsOf: moneyURL)
        history.click()
        XCTAssertTrue(newestSummary.waitForExistence(timeout: 3))
        XCTAssertTrue(newestSummary.isHittable)
        XCTAssertFalse(oldSummary.isHittable, "History starts with the latest days and does not replay a dated request")
        XCTAssertFalse(firstEdit.exists, "Recreating the History panel replayed an already handled day request")
        moneyMonkeyReturnToPanel(desktop: desktop, panel: panel)
        _ = openDesktopMoney(from: panel)
        XCTAssertTrue(newestSummary.waitForExistence(timeout: 3))
        XCTAssertFalse(firstEdit.exists, "An ordinary panel handoff replayed the earlier historical date")
        XCTAssertEqual(try Data(contentsOf: moneyURL), afterFirstSave)

        moneyMonkeyReturnToPanel(desktop: desktop, panel: panel)
        let secondID = try saveHistoricalMoneyFromMini(
            panel, day: historicalDay, daysBackBeforeMonth: daysBackBeforeMonth, note: "744"
        )
        let secondEdit = desktop.buttons["desktop.money.edit.\(secondID)"]
        XCTAssertTrue(waitForValue(date, equals: expectedDate))
        XCTAssertTrue(secondEdit.waitForExistence(timeout: 4), "A new request for the same civil date must reopen it")
        XCTAssertTrue(secondEdit.isHittable)
        XCTAssertTrue(firstEdit.exists)
        XCTAssertTrue(existingEdit.exists)
        XCTAssertEqual(try persistedMoney().count, original.count + 2)
    }

    func testMoneyHistoricalMiniHandoffOpensFirstDesktopOnSavedDay() throws {
        let calendar = Calendar(identifier: .gregorian)
        let today = calendar.startOfDay(for: .now)
        let currentMonth = try XCTUnwrap(calendar.dateInterval(of: .month, for: today)?.start)
        let historicalDate = try XCTUnwrap(calendar.date(byAdding: .month, value: -1, to: currentMonth))
        app.launch()
        let panel = app.windows["main.panel"]
        let money = panel.radioButtons["Деньги"]
        if !money.waitForExistence(timeout: 4) {
            let statusItem = app.statusItems.matching(NSPredicate(format: "label == %@", "Countdown Manager")).firstMatch
            XCTAssertTrue(statusItem.waitForExistence(timeout: 4))
            statusItem.click()
            XCTAssertTrue(money.waitForExistence(timeout: 4))
        }
        money.click()
        XCTAssertTrue(panel.buttons["panel.money.add"].waitForExistence(timeout: 3))
        let desktop = app.windows["desktop.window"]
        XCTAssertFalse(desktop.exists)

        let savedID = try saveHistoricalMoneyFromMini(
            panel, day: moneyDayFields(for: historicalDate),
            daysBackBeforeMonth: calendar.component(.day, from: today) - 1, note: "745"
        )
        let operation = desktop.buttons["desktop.money.edit.\(savedID)"]
        XCTAssertTrue(operation.waitForExistence(timeout: 4))
        XCTAssertTrue(operation.isHittable)
        let dateFormat = Date.FormatStyle(locale: Locale(identifier: "ru_RU")).year().month(.wide).day()
        XCTAssertTrue(waitForValue(desktop.staticTexts["desktop.money.day.date"], equals: historicalDate.formatted(dateFormat)))
    }

    func testMoneyDesktopUnsetBalanceOpensNativeEditorAndCancels() throws {
        try configureDesktopPreview()
        let desktop = launchDesktopMoney()
        let setBalance = desktop.buttons["desktop.money.balance.edit"]
        let currentBalance = desktop.staticTexts["desktop.money.balance.current"]
        let amount = app.textFields["money.balance.editor.amount"]
        XCTAssertTrue(setBalance.waitForExistence(timeout: 3))
        XCTAssertFalse(currentBalance.exists)
        XCTAssertGreaterThanOrEqual(setBalance.frame.height, 44)
        setBalance.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).click()
        XCTAssertTrue(amount.waitForExistence(timeout: 3))
        app.typeText("500")
        XCTAssertTrue(waitForValue(amount, equals: "500"))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(waitForAbsence(amount))
        XCTAssertFalse(currentBalance.exists)
        XCTAssertTrue(setBalance.isEnabled)
        XCTAssertTrue(desktop.radioButtons["История"].isEnabled)
        app.typeKey(.space, modifierFlags: [])
        XCTAssertTrue(amount.waitForExistence(timeout: 3), "Cancel restores keyboard focus to Set balance")
        app.buttons["money.balance.editor.cancel"].click()
        XCTAssertTrue(waitForAbsence(amount))
    }

    func testMoneyBalanceSetupAdjustmentAndRelaunchAcrossSurfaces() throws {
        let panel = launchMiniMoney()
        let miniEdit = panel.buttons["panel.money.balance.edit"]
        let miniBalance = panel.staticTexts["panel.money.balance.current"]
        let field = app.textFields["money.balance.editor.amount"]
        let save = app.buttons["money.balance.editor.save"]
        let cancel = app.buttons["money.balance.editor.cancel"]
        XCTAssertTrue(miniEdit.waitForExistence(timeout: 3))
        XCTAssertFalse(miniBalance.exists)
        XCTAssertGreaterThanOrEqual(miniEdit.frame.width, 44)
        XCTAssertGreaterThanOrEqual(miniEdit.frame.height, 44)
        miniEdit.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).click()
        XCTAssertTrue(field.waitForExistence(timeout: 3), "The balance action needs a hit area beyond its title")
        XCTAssertFalse(save.isEnabled)
        app.typeText("500")
        XCTAssertTrue(waitForValue(field, equals: "500"), "First input belongs to the focused native field")
        save.click()
        XCTAssertTrue(waitForValue(miniBalance, equals: moneyCurrency(50_000)))

        panel.buttons["panel.money.add"].click()
        let operationAmount = app.textFields["money.editor.amount"]
        XCTAssertTrue(operationAmount.waitForExistence(timeout: 3))
        app.typeText("51,25")
        app.buttons["money.editor.save"].click()
        XCTAssertTrue(waitForValue(miniBalance, equals: moneyCurrency(44_875)))
        let journal = try Data(contentsOf: moneyURL)

        let desktop = openDesktopMoney(from: panel)
        let desktopBalance = desktop.staticTexts["desktop.money.balance.current"]
        let desktopEdit = desktop.buttons["desktop.money.balance.edit"]
        XCTAssertTrue(waitForValue(desktopBalance, equals: moneyCurrency(44_875)))
        desktop.radioButtons["История"].click()
        let history = desktop.descendants(matching: .any)["desktop.money.history.inspector"].firstMatch
        XCTAssertTrue(history.waitForExistence(timeout: 3))
        XCTAssertTrue(waitForValue(desktopBalance, equals: moneyCurrency(44_875)))
        XCTAssertGreaterThanOrEqual(desktopEdit.frame.width, 44)
        XCTAssertGreaterThanOrEqual(desktopEdit.frame.height, 44)
        desktopEdit.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).click()
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        replace(field, with: "3")
        cancel.click()
        XCTAssertTrue(waitForAbsence(field))
        XCTAssertTrue(history.exists)
        XCTAssertTrue(waitForValue(desktopBalance, equals: moneyCurrency(44_875)))
        desktopEdit.click()
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        replace(field, with: "0")
        save.click()
        XCTAssertTrue(waitForValue(desktopBalance, equals: moneyCurrency(0)))
        moneyMonkeyReturnToPanel(desktop: desktop, panel: panel)
        XCTAssertTrue(waitForValue(miniBalance, equals: moneyCurrency(0)))
        XCTAssertEqual(try Data(contentsOf: moneyURL), journal)

        app.terminate()
        let relaunched = launchMiniMoney()
        XCTAssertTrue(waitForValue(relaunched.staticTexts["panel.money.balance.current"], equals: moneyCurrency(0)))
        XCTAssertEqual(try Data(contentsOf: moneyURL), journal)
    }

    private func saveHistoricalMoneyFromMini(
        _ panel: XCUIElement, day: [String: Int], daysBackBeforeMonth: Int, note: String
    ) throws -> String {
        panel.buttons["panel.money.add"].click()
        let amount = app.textFields["money.editor.amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 3))
        app.typeText("51,25")
        let picker = app.datePickers["money.editor.date"]
        XCTAssertTrue(picker.waitForExistence(timeout: 3))
        picker.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
            .withOffset(CGVector(dx: 10, dy: 0)).click()
        for _ in 0..<daysBackBeforeMonth {
            app.typeKey(.downArrow, modifierFlags: [])
        }
        app.typeKey(.rightArrow, modifierFlags: [])
        app.typeKey(.downArrow, modifierFlags: [])
        let calendarPopup = app.buttons["Предыдущий месяц"]
        if calendarPopup.exists {
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(waitForAbsence(calendarPopup))
            XCTAssertTrue(amount.exists, "Closing the calendar must keep the transaction draft open")
        }
        replace(app.textFields["money.editor.note"], with: note)
        app.buttons["money.editor.save"].click()
        XCTAssertTrue(waitForAbsence(amount))
        let row = try XCTUnwrap(persistedMoney().first { $0["note"] as? String == note })
        XCTAssertEqual(row["day"] as? [String: Int], day, "The native mini date field must save the chosen historical day")
        let id = try XCTUnwrap(row["id"] as? String)
        let historicalLink = panel.buttons["panel.money.historical.open"]
        XCTAssertTrue(historicalLink.waitForExistence(timeout: 4))
        historicalLink.click()
        return id
    }

    func testMoneyMonkeySeed417() throws {
        try runMoneyMonkey(seed: 417)
    }

    func testMoneyMonkeySeed826() throws {
        try runMoneyMonkey(seed: 826)
    }

    func testMoneyDesktopEditDeletionEscapeAndRelaunch() throws {
        let id = "74000000-0000-0000-0000-000000000002"
        try writeMoneyFixture(id: id, note: "801", amount: 3_200)
        try writeItems(persistedItems(), primaryID: nil)
        let savedBytes = try Data(contentsOf: moneyURL)
        try configureDesktopPreview()
        let desktop = launchDesktopMoney()
        let edit = desktop.buttons["desktop.money.edit.\(id)"]
        XCTAssertTrue(edit.waitForExistence(timeout: 3))
        edit.click()

        let amount = app.textFields["money.editor.amount"]
        let note = app.textFields["money.editor.note"]
        XCTAssertTrue(amount.waitForExistence(timeout: 3))
        XCTAssertEqual(amount.value as? String, "32")
        XCTAssertEqual(note.value as? String, "801")
        replace(amount, with: "71.9")
        replace(note, with: "802")
        app.buttons["money.editor.delete"].click()
        let confirmation = "money.editor.deletion"
        assertMoneyDeletionPrompt(in: app, prefix: confirmation, title: "801", amount: "32")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(waitForAbsence(app.buttons["\(confirmation).confirm"]))
        XCTAssertTrue(waitForValue(amount, equals: "71.9"))
        XCTAssertEqual(note.value as? String, "802")
        XCTAssertEqual(try Data(contentsOf: moneyURL), savedBytes)

        app.buttons["money.editor.save"].click()
        XCTAssertTrue(waitForAbsence(amount))
        XCTAssertTrue(waitForLabel(edit, containing: "802"))
        XCTAssertTrue(waitForValue(desktop.staticTexts["desktop.money.day.spent"], equals: "71,90 ₽"))
        let updated = try XCTUnwrap(persistedMoney().first)
        XCTAssertEqual(updated["id"] as? String, id)
        XCTAssertEqual(updated["amount"] as? Int, 7_190)
        XCTAssertEqual(updated["note"] as? String, "802")

        app.terminate()
        _ = launchDesktopMoney()
        XCTAssertTrue(waitForLabel(edit, containing: "802"))
        edit.click()
        XCTAssertTrue(waitForValue(amount, equals: "71,90"))
        XCTAssertEqual(note.value as? String, "802")
    }

    func testMoneyNativeMonthlyPDFCancelAndSave() throws {
        let calendar = Calendar(identifier: .gregorian)
        let priorMonth = try XCTUnwrap(calendar.date(byAdding: .month, value: -1, to: Date.now))
        let monthFields = moneyDayFields(for: priorMonth)
        let note = "Проверка PDF 704"
        try writeMoneyFixture(id: "74000000-0000-0000-0000-000000000003", note: note, amount: 4_450, date: priorMonth)
        try writeItems(persistedItems(), primaryID: nil)
        let savedJournal = try Data(contentsOf: moneyURL)
        let folder = testHome.appendingPathComponent("Money-PDF-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        try Data().write(to: folder.appendingPathComponent(".countdown-money-pdf-xcui-environment"))
        let stem = String(format: "Countdown-Report-%04d-%02d", monthFields["year", default: 0], monthFields["month", default: 0])
        let destination = folder.appendingPathComponent(stem + ".pdf")
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "ru_RU")
        dateFormatter.setLocalizedDateFormatFromTemplate("LLLL y")
        let month = dateFormatter.string(from: priorMonth)

        let desktop = openDesktopMoney(from: launchMiniMoney())
        let report = desktop.buttons["desktop.money.report"]
        XCTAssertTrue(report.waitForExistence(timeout: 4))
        report.click()
        let monthPicker = app.popUpButtons["money.report.month"]
        XCTAssertTrue(monthPicker.waitForExistence(timeout: 3))
        XCTAssertNotEqual(monthPicker.value as? String, month)
        monthPicker.click()
        let monthItem = app.menuItems[month].firstMatch
        XCTAssertTrue(monthItem.waitForExistence(timeout: 3))
        monthItem.click()
        XCTAssertTrue(waitForValue(monthPicker, equals: month))

        let export = app.buttons["money.report.save"]
        let panel = app.sheets["save-panel"]
        export.click()
        XCTAssertTrue(panel.waitForExistence(timeout: 3), "The native save panel must be reachable from the report sheet")
        panel.buttons["CancelButton"].click()
        XCTAssertTrue(waitForAbsence(panel))
        XCTAssertTrue(waitForValue(monthPicker, equals: month))
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        XCTAssertEqual(try Data(contentsOf: moneyURL), savedJournal)

        export.click()
        XCTAssertTrue(panel.waitForExistence(timeout: 3))
        let filename = panel.textFields["saveAsNameTextField"]
        XCTAssertTrue(filename.waitForExistence(timeout: 3))
        XCTAssertTrue([stem, stem + ".pdf"].contains(filename.value as? String ?? ""))
        try navigateMoneySavePanel(panel, to: folder)
        panel.buttons["OKButton"].click()
        XCTAssertTrue(waitForAbsence(panel))
        XCTAssertTrue(waitForAbsence(export), "A successful export should close the report sheet")
        XCTAssertTrue(waitForAttachmentFile(destination, exists: true))
        let pdf = try XCTUnwrap(PDFDocument(url: destination))
        let content = try XCTUnwrap(pdf.string)
        let textWithoutWhitespace = content.filter { !$0.isWhitespace }
        XCTAssertEqual(pdf.pageCount, 1)
        XCTAssertTrue(textWithoutWhitespace.contains(month.filter { !$0.isWhitespace }),
                      "Expected the selected month in PDF text: \(content)")
        XCTAssertTrue(textWithoutWhitespace.contains(note.filter { !$0.isWhitespace }))
        XCTAssertTrue(content.contains("44,50"))
        XCTAssertEqual(try Data(contentsOf: moneyURL), savedJournal)
    }

    func testMoneyQuitWaitsForAcceptedJournalWrite() throws {
        let removedID = "74000000-0000-0000-0000-000000000004"
        let retainedID = "74000000-0000-0000-0000-000000000005"
        let day = moneyDayFields()
        let fixture: [[String: Any]] = [
            ["id": removedID, "kind": "expense", "day": day, "amount": 1_234, "note": "705"],
            ["id": retainedID, "kind": "expense", "day": day, "amount": 950, "note": "706"]
        ]
        try JSONSerialization.data(withJSONObject: fixture).write(to: moneyURL, options: .atomic)
        try writeItems(persistedItems(), primaryID: nil)
        let savedJournal = try Data(contentsOf: moneyURL)
        try configureDesktopPreview()
        let desktop = launchDesktopMoney()
        let trash = desktop.buttons["desktop.money.delete.\(removedID)"]
        XCTAssertTrue(trash.waitForExistence(timeout: 3))
        trash.click()
        let confirm = desktop.buttons["desktop.money.deletion.confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))

        let directory = moneyURL.deletingLastPathComponent()
        let descriptor = open(directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        XCTAssertGreaterThanOrEqual(descriptor, 0)
        defer { close(descriptor) }
        XCTAssertEqual(flock(descriptor, LOCK_EX | LOCK_NB), 0)
        XCTAssertTrue(confirm.isEnabled)
        confirm.click()
        XCTAssertFalse(confirm.isEnabled, "The row should acknowledge the confirmed write while its journal is locked")
        let appMenu = app.menuBars.menuBarItems["Countdown Manager"]
        XCTAssertTrue(appMenu.waitForExistence(timeout: 3))
        appMenu.click()
        let quit = app.menuItems["Выйти из Countdown Manager"].firstMatch
        XCTAssertTrue(quit.waitForExistence(timeout: 3))
        XCTAssertTrue(quit.isEnabled)
        quit.click()
        let exited = NSPredicate { _, _ in self.app.state == .notRunning }
        let prematureExit = XCTNSPredicateExpectation(predicate: exited, object: nil)
        prematureExit.isInverted = true
        XCTAssertEqual(XCTWaiter.wait(for: [prematureExit], timeout: 1), .completed)
        XCTAssertEqual(try Data(contentsOf: moneyURL), savedJournal)

        XCTAssertEqual(flock(descriptor, LOCK_UN), 0)
        let written = NSPredicate { _, _ in
            (try? self.persistedMoney().compactMap { $0["id"] as? String }) == [retainedID]
        }
        let committed = XCTNSPredicateExpectation(predicate: written, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [committed], timeout: 5), .completed)
        let finished = XCTNSPredicateExpectation(predicate: exited, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [finished], timeout: 5), .completed, "Quit should finish after the durable write")
        let operations = try persistedMoney()
        XCTAssertEqual(operations.compactMap { $0["id"] as? String }, [retainedID])
        XCTAssertEqual(operations.first?["amount"] as? Int, 950)
    }

    private func navigateMoneySavePanel(_ panel: XCUIElement, to directory: URL) throws {
        let destinationPath = directory.resolvingSymlinksInPath().path
        panel.textFields["saveAsNameTextField"].click()
        activateForKeyboardInput()
        try beginNativePathTyping()
        app.typeKey(try currentLayoutShortcutKey("g"), modifierFlags: [.command, .shift])
        let goTo = app.sheets["GoToWindow"]
        XCTAssertTrue(goTo.waitForExistence(timeout: 3))
        let path = goTo.textFields["PathTextField"]
        path.click()
        path.typeKey(try currentLayoutShortcutKey("a"), modifierFlags: .command)
        path.typeKey(.delete, modifierFlags: [])
        XCTAssertEqual(path.value as? String, "")
        recordKeyboardInputSources(phase: "native money PDF destination before ordinary typing")
        path.typeText(destinationPath)
        XCTAssertEqual(path.value as? String, destinationPath)
        path.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(waitForAbsence(goTo))
        try restorePathInputSourceIfNeeded()
        let displaysDestination = NSPredicate { _, _ in
            panel.popUpButtons.allElementsBoundByIndex.contains {
                $0.value as? String == directory.lastPathComponent || $0.label == directory.lastPathComponent
            }
        }
        let selected = XCTNSPredicateExpectation(predicate: displaysDestination, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 3), .completed,
                      "Save is allowed only after the native dialog displays the isolated destination")
    }

    private func configureDesktopPreview() throws {
        try Data().write(to: testHome.appendingPathComponent(".countdown-visual-preview-environment"))
        app.launchArguments = ["--visual-preview", "--desktop-preview", "-CountdownLaunchLanguage", "ru", "-AppleLanguages", "(ru)"]
    }

    private func launchMiniThroughDesktop() {
        app.launch()
        let handoff = app.windows["desktop.window"].buttons["desktop.panel"]
        XCTAssertTrue(handoff.waitForExistence(timeout: 5))
        handoff.click()
        XCTAssertTrue(app.windows["main.panel"].waitForExistence(timeout: 4))
    }

    private func clickVisibleMiniControl(_ control: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let panel = app.windows["main.panel"]
        XCTAssertTrue(control.waitForExistence(timeout: 3), file: file, line: line)
        let target = control.frame
        let window = panel.frame
        guard control.isEnabled, !target.isEmpty, window.contains(target) else {
            XCTFail("Expected enabled control entirely inside the mini-panel: \(control.identifier)", file: file, line: line)
            return
        }
        // On a floating mini-panel XCUI's scroll-to-hit can fail on an already visible control.
        // Dispatch a physical click at its current AX frame and assert the resulting UI separately.
        panel.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: target.midX - window.minX, dy: target.midY - window.minY))
            .click()
    }

    private func openVisibleMiniEventEditor() {
        clickVisibleMiniControl(app.buttons["event.edit.\(eventID)"])
        XCTAssertTrue(app.textFields["editor.title"].waitForExistence(timeout: 3))
    }

    private func clickMiniEditorControl(_ control: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let panel = app.windows["main.panel"]
        let scroll = panel.scrollViews["editor.scroll"]
        XCTAssertTrue(scroll.waitForExistence(timeout: 3), file: file, line: line)
        XCTAssertTrue(control.waitForExistence(timeout: 3), file: file, line: line)
        for _ in 0..<6 {
            let window = panel.frame
            let viewport = scroll.frame.intersection(window)
            let target = control.frame
            guard !viewport.isEmpty, !target.isEmpty else { break }
            if viewport.contains(target) {
                clickVisibleMiniControl(control, file: file, line: line)
                return
            }
            let point = panel.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: viewport.midX - window.minX, dy: viewport.midY - window.minY))
            point.scroll(byDeltaX: 0, deltaY: target.minY < viewport.minY ? 180 : -180)
            let moved = NSPredicate { _, _ in control.exists && control.frame != target }
            if XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: moved, object: nil)], timeout: 2) != .completed {
                break
            }
        }
        XCTFail("Expected fully visible editor control after scrolling: \(control.identifier)", file: file, line: line)
    }

    private func launchMiniMoney() -> XCUIElement {
        app.launch()
        let panel = app.windows["main.panel"]
        let money = panel.radioButtons["Деньги"]
        XCTAssertTrue(money.waitForExistence(timeout: 4))
        money.click()
        XCTAssertTrue(panel.buttons["panel.money.add"].waitForExistence(timeout: 3))
        return panel
    }

    private func openDesktopMoney(from panel: XCUIElement) -> XCUIElement {
        panel.buttons["desktop.open"].click()
        let desktop = app.windows["desktop.window"]
        XCTAssertTrue(desktop.buttons["desktop.money.add"].waitForExistence(timeout: 4),
                      "The panel footer should bring forward the desktop Money section")
        assertMoneyDesktopOnScreen(desktop)
        return desktop
    }

    private func launchDesktopMoney() -> XCUIElement {
        app.launch()
        let desktop = app.windows["desktop.window"]
        let money = desktop.radioButtons["Деньги"]
        XCTAssertTrue(money.waitForExistence(timeout: 4))
        activateForKeyboardInput()
        assertMoneyDesktopOnScreen(desktop)
        money.click()
        return desktop
    }

    private func assertMoneyDesktopOnScreen(_ desktop: XCUIElement) {
        let screens = NSScreen.screens
        guard let primary = screens.first else {
            XCTFail("Desktop acceptance requires an active display")
            return
        }
        let visibleFrames = screens.map { screen in
            let visible = screen.visibleFrame
            return CGRect(x: visible.minX, y: primary.frame.maxY - visible.maxY, width: visible.width, height: visible.height)
        }
        let frame = desktop.frame
        XCTAssertTrue(!frame.isEmpty && visibleFrames.contains { $0.contains(frame) },
                      "The displayed desktop frame \(frame) must fit inside a visible display frame: \(visibleFrames)")
    }

    private func assertMoneyRowActions(in window: XCUIElement, prefix: String, id: String, title: String) {
        let pencil = window.buttons["\(prefix).edit.\(id)"]
        let trash = window.buttons["\(prefix).delete.\(id)"]
        XCTAssertTrue(pencil.waitForExistence(timeout: 3))
        XCTAssertTrue(pencil.isHittable)
        XCTAssertTrue(trash.isHittable)
        XCTAssertTrue(pencil.label.contains(title))
        XCTAssertTrue(trash.label.contains(title))
        guard let rowName = window.staticTexts.allElementsBoundByIndex.first(where: { ($0.value as? String) == title }) else {
            XCTFail("The operation's title is missing from the visible list")
            return
        }
        XCTAssertLessThan(rowName.frame.maxX, pencil.frame.minX)
        XCTAssertLessThanOrEqual(pencil.frame.maxX, trash.frame.minX)
        XCTAssertTrue(pencil.frame.minY...pencil.frame.maxY ~= rowName.frame.midY)
        XCTAssertTrue(trash.frame.minY...trash.frame.maxY ~= rowName.frame.midY)
    }

    private func assertMoneyDeletionPrompt(in surface: XCUIElement, prefix: String, title: String, amount: String) {
        let confirm = surface.buttons["\(prefix).confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        XCTAssertEqual(surface.staticTexts["\(prefix).title"].label, "Удалить «\(title)»?")
        let explanation = surface.staticTexts["\(prefix).explanation"].value as? String ?? ""
        XCTAssertTrue(explanation.contains("\(amount) ₽"), "Unexpected confirmation details: \(explanation)")
        let locale = Locale(identifier: "ru_RU")
        let date = Date.now.formatted(Date.FormatStyle(locale: locale).year().month(.wide).day())
        XCTAssertTrue(explanation.contains(date), "Unexpected confirmation details: \(explanation)")
    }

    private var moneyURL: URL { dataURL.deletingLastPathComponent().appendingPathComponent("money.json") }

    private func persistedMoney() throws -> [[String: Any]] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: moneyURL)) as? [[String: Any]])
    }

    private func writeMoneyFixture(id: String, note: String, amount: Int, date: Date = .now) throws {
        let operation: [String: Any] = [
            "id": id, "kind": "expense", "day": moneyDayFields(for: date), "amount": amount, "note": note
        ]
        try JSONSerialization.data(withJSONObject: [operation]).write(to: moneyURL, options: .atomic)
    }

    private func moneyDayFields(for date: Date = .now) -> [String: Int] {
        let fields = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return ["year": fields.year ?? 0, "month": fields.month ?? 0, "day": fields.day ?? 0]
    }

    private struct MoneyMonkeyOperation: Codable, Equatable {
        let id: UUID
        let kind: String
        let day: [String: Int]
        let amount: Int
        let note: String
    }

    private struct MoneyMonkeyJournal {
        let seed: Int
        let eventBytes: Data
        let recordBytes: Data
        var expected: [MoneyMonkeyOperation]
        var previousBytes: Data
        var step = 0
    }

    private struct MonkeyGenerator: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1
            return state
        }
    }

    private func runMoneyMonkey(seed: Int) throws {
        let calendar = Calendar(identifier: .gregorian)
        let now = calendar.startOfDay(for: .now)
        let recent = try XCTUnwrap(calendar.date(byAdding: .day, value: -2, to: now))
        let monthStart = try XCTUnwrap(calendar.dateInterval(of: .month, for: now)).start
        let previousMonth = try XCTUnwrap(calendar.date(byAdding: .month, value: -1, to: monthStart))
        let today = moneyDayFields(for: now)
        let recentDay = moneyDayFields(for: recent)
        let historicalDay = moneyDayFields(for: previousMonth)
        let startsInMini = !seed.isMultiple(of: 2)
        let draftDay = startsInMini ? today : recentDay
        let duplicateAmount = 2_000 + seed % 100
        let fixtures = [
            MoneyMonkeyOperation(id: moneyMonkeyFixtureID(1), kind: "expense", day: today, amount: duplicateAmount, note: "501"),
            MoneyMonkeyOperation(id: moneyMonkeyFixtureID(2), kind: "expense", day: today, amount: duplicateAmount, note: "501"),
            MoneyMonkeyOperation(id: moneyMonkeyFixtureID(3), kind: "expense", day: recentDay, amount: 405, note: "502"),
            MoneyMonkeyOperation(id: moneyMonkeyFixtureID(4), kind: "expense", day: historicalDay, amount: 4_097, note: "503"),
            MoneyMonkeyOperation(id: moneyMonkeyFixtureID(5), kind: "income", day: historicalDay, amount: 8_012, note: "504")
        ]
        let removed = fixtures[startsInMini ? 1 : 0]
        let retained = fixtures[startsInMini ? 0 : 1]
        let fixtureBytes = try JSONEncoder().encode(fixtures)
        try fixtureBytes.write(to: moneyURL, options: .atomic)
        try writeItems(persistedItems(), primaryID: nil)
        let recordID = moneyMonkeyFixtureID(6).uuidString
        let record: [[String: Any]] = [
            ["id": recordID, "title": "Adjacent record", "subtasks": [], "attachments": [], "links": []]
        ]
        let recordBytes = try JSONSerialization.data(withJSONObject: record)
        try recordBytes.write(to: recordsURL, options: .atomic)
        var journal = MoneyMonkeyJournal(seed: seed, eventBytes: try Data(contentsOf: dataURL),
                                         recordBytes: recordBytes, expected: fixtures, previousBytes: fixtureBytes)

        try configureDesktopPreview()
        let panel = launchMoneyMonkeyPanel()
        try moneyMonkeyCheckpoint("opened mini Money from the desktop footer", journal: &journal)
        checkMoneyMonkeyMini(panel, day: today, journal: journal)
        let desktop = app.windows["desktop.window"]
        if !startsInMini {
            _ = openDesktopMoney(from: panel)
            moneyMonkeyOpenChartDay(recentDay, desktop: desktop, journal: journal)
        }

        let creationWindow = startsInMini ? panel : desktop
        let creationPrefix = startsInMini ? "panel.money" : "desktop.money"
        let created = try moneyMonkeyAdd(in: creationWindow, prefix: creationPrefix, day: draftDay, seed: seed)
        journal.expected.append(created)
        try moneyMonkeyCheckpoint("filtered invalid input, then saved expense from \(creationPrefix)", journal: &journal, wrote: true)
        if startsInMini {
            checkMoneyMonkeyMini(panel, day: today, journal: journal)
            _ = openDesktopMoney(from: panel)
        } else {
            checkMoneyMonkeyDesktopDay(desktop, day: draftDay, journal: journal)
        }

        let alternateWindow = startsInMini ? desktop : panel
        let alternatePrefix = startsInMini ? "desktop.money" : "panel.money"
        if !startsInMini { moneyMonkeyReturnToPanel(desktop: desktop, panel: panel) }
        try moneyMonkeyCancelDraft(in: alternateWindow, prefix: alternatePrefix, operation: retained, journal: &journal)
        try moneyMonkeyDelete(in: alternateWindow, prefix: alternatePrefix, operation: removed, confirm: false, journal: &journal)
        if !startsInMini {
            _ = openDesktopMoney(from: panel)
            moneyMonkeyOpenChartDay(recentDay, desktop: desktop, journal: journal)
        }

        try moneyMonkeyEdit(created, in: desktop, journal: &journal)
        checkMoneyMonkeyDesktopDay(desktop, day: draftDay, journal: journal)

        if startsInMini {
            try moneyMonkeyExploreYear(on: desktop, day: historicalDay, after: previousMonth, journal: &journal)
            moneyMonkeyReturnToPanel(desktop: desktop, panel: panel)
        } else {
            moneyMonkeyOpenChartDay(today, desktop: desktop, journal: journal)
        }
        try moneyMonkeyDelete(in: creationWindow, prefix: creationPrefix, operation: removed, confirm: true, journal: &journal)
        XCTAssertTrue(creationWindow.buttons["\(creationPrefix).edit.\(retained.id.uuidString)"].exists)
        if startsInMini {
            checkMoneyMonkeyMini(panel, day: today, journal: journal)
            _ = openDesktopMoney(from: panel)
        } else {
            checkMoneyMonkeyDesktopDay(desktop, day: today, journal: journal)
            try moneyMonkeyExploreYear(on: desktop, day: historicalDay, after: previousMonth, journal: &journal)
        }
        moneyMonkeyOpenChartDay(today, desktop: desktop, journal: journal)
        try moneyMonkeyCheckpoint("returned to today's chart and verified surviving IDs", journal: &journal)
        XCTAssertFalse(desktop.buttons["desktop.money.edit.\(removed.id.uuidString)"].exists)
        XCTAssertTrue(desktop.buttons["desktop.money.edit.\(retained.id.uuidString)"].exists)

        desktop.radioButtons["События"].click()
        XCTAssertTrue(desktop.buttons["desktop.event.\(eventID)"].waitForExistence(timeout: 3))
        desktop.radioButtons["Записи"].click()
        XCTAssertTrue(desktop.buttons["desktop.record.\(recordID)"].waitForExistence(timeout: 3))
        desktop.radioButtons["Деньги"].click()
        checkMoneyMonkeyDesktopDay(desktop, day: today, journal: journal)
        try moneyMonkeyCheckpoint("checked adjacent sections and returned to Money", journal: &journal)

        app.terminate()
        let relaunched = launchMoneyMonkeyPanel()
        checkMoneyMonkeyMini(relaunched, day: today, journal: journal)
        try moneyMonkeyCheckpoint("relaunched and read the same journal", journal: &journal)
    }

    private func moneyMonkeyFixtureID(_ index: Int) -> UUID {
        // Fixed fixture IDs make it possible to reproduce selection between identical rows.
        UUID(uuid: (0x74, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, UInt8(index)))
    }

    private func moneyMonkeyAdd(in window: XCUIElement, prefix: String, day: [String: Int], seed: Int) throws -> MoneyMonkeyOperation {
        window.buttons["\(prefix).add"].click()
        let amount = app.textFields["money.editor.amount"]
        let save = app.buttons["money.editor.save"]
        XCTAssertTrue(amount.waitForExistence(timeout: 3))
        XCTAssertFalse(save.isEnabled)
        let separator = seed.isMultiple(of: 2) ? "." : ","
        var generator = MonkeyGenerator(state: UInt64(seed))
        let invalid = ["0", "1 2", "4\(separator)"].shuffled(using: &generator)
        print("Money monkey seed=\(seed) invalid amount schedule: \(invalid)")
        for value in invalid {
            replace(amount, with: value)
            XCTAssertFalse(save.isEnabled, "Seed \(seed) accepted invalid amount \(value)")
        }
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(amount.exists, "Seed \(seed) committed an invalid amount from the keyboard")
        let rubles = 10 + seed % 50
        let cents = 10 + seed % 80
        let valid = "\(rubles)\(separator)\(cents)"
        replace(amount, with: valid)
        app.typeText(".x9")
        XCTAssertTrue(waitForValue(amount, equals: valid), "Extra separator, letter and precision must preserve the valid value")
        let note = String(seed)
        replace(app.textFields["money.editor.note"], with: note)
        XCTAssertTrue(save.isEnabled)
        save.click()
        XCTAssertTrue(waitForAbsence(amount))

        // The generated ID is the only field obtained from the implementation under test.
        let savedRows = try moneyMonkeyRead()
        let generated = try XCTUnwrap(savedRows.first { $0.note == note })
        return MoneyMonkeyOperation(id: generated.id, kind: "expense", day: day, amount: rubles * 100 + cents, note: note)
    }

    private func moneyMonkeyCancelDraft(in window: XCUIElement, prefix: String, operation: MoneyMonkeyOperation,
                                        journal: inout MoneyMonkeyJournal) throws {
        let pencil = window.buttons["\(prefix).edit.\(operation.id.uuidString)"]
        XCTAssertTrue(pencil.waitForExistence(timeout: 4))
        pencil.click()
        let amount = app.textFields["money.editor.amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 3))
        replace(amount, with: "91.09")
        let note = app.textFields["money.editor.note"]
        replace(note, with: "901")
        app.buttons["money.editor.delete"].click()
        assertMoneyDeletionPrompt(in: app, prefix: "money.editor.deletion", title: operation.note,
                                  amount: moneyCurrency(operation.amount).replacingOccurrences(of: " ₽", with: ""))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(waitForAbsence(app.buttons["money.editor.deletion.confirm"]))
        XCTAssertTrue(waitForValue(amount, equals: "91.09"))
        XCTAssertTrue(waitForValue(note, equals: "901"))
        app.buttons["money.editor.cancel"].click()
        XCTAssertTrue(waitForAbsence(amount))
        try moneyMonkeyCheckpoint("escaped editor deletion and canceled a dirty draft in \(prefix)", journal: &journal)
    }

    private func moneyMonkeyEdit(_ operation: MoneyMonkeyOperation, in desktop: XCUIElement,
                                 journal: inout MoneyMonkeyJournal) throws {
        let pencil = desktop.buttons["desktop.money.edit.\(operation.id.uuidString)"]
        XCTAssertTrue(pencil.waitForExistence(timeout: 4))
        pencil.click()
        let amount = app.textFields["money.editor.amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 3))
        let income = app.radioButtons["Приход"]
        XCTAssertTrue(income.waitForExistence(timeout: 3))
        income.click()
        replace(amount, with: "83,07")
        let note = String(journal.seed * 10 + 1)
        replace(app.textFields["money.editor.note"], with: note)
        app.buttons["money.editor.save"].click()
        XCTAssertTrue(waitForAbsence(amount))
        let index = try XCTUnwrap(journal.expected.firstIndex { $0.id == operation.id })
        journal.expected[index] = MoneyMonkeyOperation(id: operation.id, kind: "income", day: operation.day, amount: 8_307, note: note)
        try moneyMonkeyCheckpoint("desktop edit converts expense to income and keeps ID", journal: &journal, wrote: true)
    }

    private func moneyMonkeyDelete(in window: XCUIElement, prefix: String, operation: MoneyMonkeyOperation,
                                   confirm: Bool, journal: inout MoneyMonkeyJournal) throws {
        let trash = window.buttons["\(prefix).delete.\(operation.id.uuidString)"]
        XCTAssertTrue(trash.waitForExistence(timeout: 4))
        trash.click()
        let confirmation = "\(prefix).deletion"
        assertMoneyDeletionPrompt(in: window, prefix: confirmation, title: operation.note,
                                  amount: moneyCurrency(operation.amount).replacingOccurrences(of: " ₽", with: ""))
        let action = confirm ? "confirm" : "cancel"
        window.buttons["\(confirmation).\(action)"].click()
        XCTAssertTrue(waitForAbsence(window.buttons["\(confirmation).confirm"]))
        if confirm { journal.expected.removeAll { $0.id == operation.id } }
        XCTAssertEqual(trash.exists, !confirm)
        try moneyMonkeyCheckpoint("\(action) inline deletion in \(prefix) for \(operation.id)", journal: &journal, wrote: confirm)
    }

    private func moneyMonkeyExploreYear(on desktop: XCUIElement, day: [String: Int], after date: Date,
                                        journal: inout MoneyMonkeyJournal) throws {
        let year = desktop.radioButtons["12 мес."]
        XCTAssertTrue(year.waitForExistence(timeout: 3))
        year.click()
        let monthKey = "\(day["year", default: 0])-\(day["month", default: 0])"
        let monthPoint = desktop.buttons["desktop.money.chart.month.\(monthKey)"]
        let monthRows = journal.expected.filter { $0.day["year"] == day["year"] && $0.day["month"] == day["month"] }
        moneyMonkeyChartPoint(monthPoint, rows: monthRows, journal: journal)
        monthPoint.click()
        moneyMonkeyOpenChartDay(day, desktop: desktop, journal: journal)
        desktop.buttons["desktop.money.day.next"].click()
        let next = try XCTUnwrap(Calendar(identifier: .gregorian).date(byAdding: .day, value: 1, to: date))
        checkMoneyMonkeyDesktopDay(desktop, day: moneyDayFields(for: next), journal: journal)
        desktop.buttons["desktop.money.day.previous"].click()
        checkMoneyMonkeyDesktopDay(desktop, day: day, journal: journal)
        desktop.buttons["desktop.money.chart.back"].click()
        moneyMonkeyChartPoint(monthPoint, rows: monthRows, journal: journal)
        desktop.radioButtons["7 дней"].click()
        try moneyMonkeyCheckpoint("annual chart, month drill-down, day arrows and return to week", journal: &journal)
    }

    private func moneyMonkeyOpenChartDay(_ day: [String: Int], desktop: XCUIElement, journal: MoneyMonkeyJournal) {
        let key = "\(day["year", default: 0])-\(day["month", default: 0])-\(day["day", default: 0])"
        let point = desktop.buttons["desktop.money.chart.day.\(key)"]
        moneyMonkeyChartPoint(point, rows: journal.expected.filter { $0.day == day }, journal: journal)
        point.click()
        checkMoneyMonkeyDesktopDay(desktop, day: day, journal: journal)
    }

    private func moneyMonkeyReturnToPanel(desktop: XCUIElement, panel: XCUIElement) {
        desktop.buttons["desktop.panel"].click()
        XCTAssertTrue(panel.buttons["panel.money.add"].waitForExistence(timeout: 4), "Desktop footer must restore mini Money")
    }

    private func launchMoneyMonkeyPanel() -> XCUIElement {
        // Start on an active desktop, then enter the mini-panel using its real handoff.
        let desktop = launchDesktopMoney()
        let panel = app.windows["main.panel"]
        moneyMonkeyReturnToPanel(desktop: desktop, panel: panel)
        return panel
    }

    private func checkMoneyMonkeyMini(_ panel: XCUIElement, day: [String: Int], journal: MoneyMonkeyJournal) {
        let rows = journal.expected.filter { $0.day == day }
        moneyMonkeyMetric(panel.staticTexts["panel.money.spent"], equals: moneyMonkeyTotal(rows, kind: "expense"), journal: journal)
        moneyMonkeyMetric(panel.staticTexts["panel.money.received"], equals: moneyMonkeyTotal(rows, kind: "income"), journal: journal)
    }

    private func checkMoneyMonkeyDesktopDay(_ desktop: XCUIElement, day: [String: Int], journal: MoneyMonkeyJournal) {
        let calendar = Calendar(identifier: .gregorian)
        let fields = DateComponents(year: day["year"], month: day["month"], day: day["day"])
        if let date = calendar.date(from: fields) {
            let expectedDate = date.formatted(Date.FormatStyle(locale: Locale(identifier: "ru_RU")).year().month(.wide).day())
            XCTAssertTrue(waitForValue(desktop.staticTexts["desktop.money.day.date"], equals: expectedDate))
        } else {
            XCTFail("Seed \(journal.seed) expected a valid day at step \(journal.step)")
        }
        let rows = journal.expected.filter { $0.day == day }
        moneyMonkeyMetric(desktop.staticTexts["desktop.money.day.spent"], equals: moneyMonkeyTotal(rows, kind: "expense"), journal: journal)
        moneyMonkeyMetric(desktop.staticTexts["desktop.money.day.received"], equals: moneyMonkeyTotal(rows, kind: "income"), journal: journal)
        for row in rows {
            XCTAssertTrue(waitForLabel(desktop.buttons["desktop.money.edit.\(row.id.uuidString)"], containing: row.note))
        }
        if rows.isEmpty { XCTAssertTrue(desktop.staticTexts["desktop.money.empty"].exists, "Selected day must have no rows") }
    }

    private func moneyMonkeyTotal(_ rows: [MoneyMonkeyOperation], kind: String) -> Int {
        rows.filter { $0.kind == kind }.reduce(0) { $0 + $1.amount }
    }

    private func moneyCurrency(_ cents: Int) -> String {
        let rubles = cents / 100
        let fraction = cents % 100
        let number = fraction == 0 ? String(rubles) : String(format: "%d,%02d", rubles, fraction)
        return number + " ₽"
    }

    private func moneyChartAccessibilityValue(expenses: Int, income: Int) -> String {
        "Потрачено \(moneyCurrency(expenses)), поступило \(moneyCurrency(income))"
    }

    private func moneyMonkeyChartPoint(_ point: XCUIElement, rows: [MoneyMonkeyOperation], journal: MoneyMonkeyJournal) {
        let expected = moneyChartAccessibilityValue(expenses: moneyMonkeyTotal(rows, kind: "expense"),
                                                    income: moneyMonkeyTotal(rows, kind: "income"))
        moneyMonkeyValue(point, equals: expected, journal: journal)
    }

    private func moneyMonkeyMetric(_ element: XCUIElement, equals cents: Int, journal: MoneyMonkeyJournal) {
        moneyMonkeyValue(element, equals: moneyCurrency(cents), journal: journal)
    }

    private func moneyMonkeyValue(_ element: XCUIElement, equals expected: String, journal: MoneyMonkeyJournal) {
        let matched = waitForValue(element, equals: expected)
        let actual = element.value as? String ?? "missing"
        let trace = "Money monkey seed=\(journal.seed) step=\(journal.step) AX \(element.identifier)=\(actual) expected=\(expected)"
        print(trace)
        XCTAssertTrue(matched, trace)
    }

    private func moneyMonkeyRead() throws -> [MoneyMonkeyOperation] {
        try JSONDecoder().decode([MoneyMonkeyOperation].self, from: Data(contentsOf: moneyURL))
    }

    private func moneyMonkeyCheckpoint(_ action: String, journal: inout MoneyMonkeyJournal, wrote: Bool = false) throws {
        journal.step += 1
        let actual = try moneyMonkeyRead().sorted { $0.id.uuidString < $1.id.uuidString }
        let expected = journal.expected.sorted { $0.id.uuidString < $1.id.uuidString }
        let trace = "Money monkey seed=\(journal.seed) step=\(journal.step) \(action) rows=\(actual.count) "
            + "expense=\(moneyMonkeyTotal(actual, kind: "expense")) income=\(moneyMonkeyTotal(actual, kind: "income")) cents"
        let attachment = XCTAttachment(string: trace)
        attachment.name = trace
        attachment.lifetime = .keepAlways
        add(attachment)
        print(trace)
        XCTAssertEqual(actual, expected, trace)
        let bytes = try Data(contentsOf: moneyURL)
        XCTAssertEqual(bytes == journal.previousBytes, !wrote, trace)
        XCTAssertEqual(try Data(contentsOf: dataURL), journal.eventBytes, "\(trace) changed neighboring events")
        XCTAssertEqual(try Data(contentsOf: recordsURL), journal.recordBytes, "\(trace) changed neighboring records")
        journal.previousBytes = bytes
    }

    func testDesktopEventNoteAtConfiguredBoundary() throws {
        try configureDesktopPreview()
        let main = app.windows["desktop.window"]
        for limit in [300, 17] {
            if limit == 17 {
                let config = dataURL.deletingLastPathComponent().appendingPathComponent("config.yaml")
                try Data("version: 1\nlimits: {event_note_characters: 17}\n".utf8).write(to: config, options: .atomic)
                try writeFixture()
            }
            app.launch()
            XCTAssertTrue(main.waitForExistence(timeout: 5))
            let edit = main.buttons.matching(NSPredicate(format: "label == %@", "Редактировать событие")).firstMatch
            XCTAssertTrue(edit.waitForExistence(timeout: 4))
            edit.click()
            let note = app.textViews["editor.note"]
            XCTAssertTrue(note.waitForExistence(timeout: 4))
            let text = String(repeating: "7", count: limit)
            note.click()
            note.typeKey(try currentLayoutShortcutKey("a"), modifierFlags: .command)
            note.typeText(text)
            XCTAssertTrue(waitForValue(note, equals: text))
            let save = app.buttons["editor.save"]
            XCTAssertTrue(save.isEnabled)
            note.typeText("8")
            XCTAssertTrue(waitForValue(note, equals: text + "8"))
            XCTAssertFalse(save.isEnabled)
            note.typeKey(.delete, modifierFlags: [])
            XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 3))
            save.click()
            XCTAssertTrue(waitForAbsence(note))
            XCTAssertEqual(try persistedItems().first?["note"] as? String, text)
            app.terminate()
        }
    }

    func testNewNoteOverflowAndNativeFocus() throws {
        try checkNewNoteLimit(titleText: "New limit")
    }

    func testCyrillicNewNoteOverflowAndNativeFocus() throws {
        try checkNewNoteLimit(titleText: "Проверка лимита", noteTokens: ["а", "б", "в"],
                              titleSuffix: " заголовок")
    }

    private func checkNewNoteLimit(titleText: String, noteTokens: [String] = ["a", "b", "c"],
                                   titleSuffix: String = " title") throws {
        try configureDesktopPreview()
        launchMiniThroughDesktop()
        let add = app.buttons["event.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 3))
        add.click()
        let title = app.textFields["editor.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        XCTAssertEqual(title.value as? String, "")
        if noteTokens.first == "a" { try beginNativePathTyping() }
        recordKeyboardInputSources(phase: "new-note before title typing")
        title.typeText(titleText)
        XCTAssertEqual(title.value as? String, titleText)
        recordKeyboardInputSources(phase: "new-note after title typing")
        let note = app.textViews["editor.note"]
        XCTAssertTrue(note.waitForExistence(timeout: 3))
        waitForInputSourceHUDToDisappear()
        note.click()
        let initialNote = String(repeating: noteTokens[0], count: 299)
        note.typeText(initialNote)
        XCTAssertEqual((note.value as? String)?.count, 299)
        note.typeText(noteTokens[1])
        XCTAssertEqual((note.value as? String)?.count, 300)
        note.typeText(noteTokens[2])
        XCTAssertEqual(note.value as? String, initialNote + noteTokens[1] + noteTokens[2])
        XCTAssertFalse(app.buttons["editor.save"].isEnabled)
        title.click()
        title.typeText(titleSuffix)
        XCTAssertEqual(title.value as? String, titleText + titleSuffix)
        waitForInputSourceHUDToDisappear()
        note.click()
        note.typeKey(.delete, modifierFlags: [])
        XCTAssertEqual((note.value as? String)?.count, 300)
        XCTAssertTrue(app.buttons["editor.save"].isEnabled)
        note.typeKey(try currentLayoutUndoKey(), modifierFlags: .command)
        XCTAssertEqual((note.value as? String)?.count, 301)
        XCTAssertFalse(app.buttons["editor.save"].isEnabled)
        app.buttons["editor.cancel"].click()
        XCTAssertEqual(try persistedItems().count, 1)
    }

    func testNewEventCancelDoesNotLeakDraft() throws {
        app.launch()
        let add = app.buttons["event.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 3))
        add.click()
        let title = app.textFields["editor.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        title.typeText("Новый черновик")
        app.buttons["editor.cancel"].click()
        XCTAssertTrue(add.waitForExistence(timeout: 3))
        add.click()
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        XCTAssertEqual(title.value as? String, "")
        XCTAssertEqual(try persistedItems().count, 1)
    }

    func testAccessibilityDescribesPrimaryAndCurrentEmoji() throws {
        app.launch()
        let primary = app.buttons["event.primary.\(eventID)"]
        XCTAssertTrue(primary.waitForExistence(timeout: 3))
        XCTAssertEqual(primary.label, "Снять основное событие: XCUITest Event")
        XCTAssertEqual(primary.value as? String, "Выбрано")

        openEditor()
        let currentEmoji = app.buttons["editor.emoji.toggle"]
        let toggleButtonExists = currentEmoji.waitForExistence(timeout: 3)
        if !toggleButtonExists {
            print("Missing emoji toggle Button. Full accessibility hierarchy:\n\(app.debugDescription)")
            let anyToggle = app.descendants(matching: .any).matching(identifier: "editor.emoji.toggle").firstMatch
            if anyToggle.exists {
                print("Emoji toggle exact identifier: role=\(anyToggle.elementType), label=\(anyToggle.label), "
                      + "value=\(String(describing: anyToggle.value)), frame=\(anyToggle.frame), "
                      + "hittable=\(anyToggle.isHittable)")
            } else {
                print("Emoji toggle exact identifier is absent from all accessibility roles.")
            }
        }
        XCTAssertTrue(toggleButtonExists)
        XCTAssertEqual(currentEmoji.label, "Изменить значок: 🎉")

        openEmojiPresets()
        let selectedPreset = app.buttons["editor.emoji.preset.1f389"]
        XCTAssertTrue(selectedPreset.waitForExistence(timeout: 3))
        XCTAssertEqual(selectedPreset.label, "Emoji: 🎉")
        XCTAssertEqual(selectedPreset.value as? String, "Выбрано")

        app.buttons["editor.emoji.more"].click()
        app.scrollViews["editor.scroll"].swipeUp()
        let secondPageDot = app.buttons["editor.emoji.page.dot.2"]
        XCTAssertTrue(secondPageDot.waitForExistence(timeout: 3))
        XCTAssertTrue(secondPageDot.isHittable)
        let secondPageOption = app.buttons["editor.emoji.option.page.2.row.1.column.1.1f476"]
        let inactivePageOptionIsAbsent = waitForAbsence(secondPageOption)
        if !inactivePageOptionIsAbsent {
            print("Inactive emoji page remains accessible before selecting page 2:\n\(app.debugDescription)")
            let category = app.descendants(matching: .any).matching(identifier: "editor.emoji.category").firstMatch
            if category.exists {
                print("Emoji category: role=\(category.elementType), label=\(category.label), "
                      + "value=\(String(describing: category.value)), frame=\(category.frame)")
            } else {
                print("Emoji category identifier is absent from all accessibility roles.")
            }
            print("Page 2 selector: label=\(secondPageDot.label), value=\(String(describing: secondPageDot.value))")
            let offPage = app.descendants(matching: .any)
                .matching(identifier: "editor.emoji.option.page.2.row.1.column.1.1f476").firstMatch
            if offPage.exists {
                print("Page 2 option: role=\(offPage.elementType), label=\(offPage.label), "
                      + "value=\(String(describing: offPage.value)), frame=\(offPage.frame), "
                      + "hittable=\(offPage.isHittable), enabled=\(offPage.isEnabled)")
            }
        }
        XCTAssertTrue(inactivePageOptionIsAbsent)
        secondPageDot.click()
        XCTAssertTrue(secondPageOption.waitForExistence(timeout: 3))
        revealInEditor(secondPageOption, fullyInViewport: true)
        XCTAssertTrue(secondPageOption.isEnabled)
        secondPageOption.click()
        XCTAssertTrue(waitForLabel(app.buttons["editor.emoji.toggle"], containing: "👶"))
        XCTAssertTrue(waitForAbsence(secondPageOption))
        XCTAssertTrue(waitForAbsence(selectedPreset))
        XCTAssertTrue(waitForAbsence(app.buttons["editor.emoji.more"]))
    }

    func testUtilityChromeAndKeyboardClose() throws {
        app.launch()
        openEditor()
        let title = app.textFields["editor.title"]
        replace(title, with: "Сохранённый черновик")
        XCTAssertTrue(root.waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons[XCUIIdentifierCloseWindow].exists)
        activateForKeyboardInput()
        waitForInputSourceHUDToDisappear()
        recordKeyboardInputSources(phase: "utility before native Command-W")
        app.typeKey(try currentLayoutShortcutKey("w"), modifierFlags: .command)
        XCTAssertTrue(waitForAbsence(root))
    }

    func testNativeStatusItemClosesAndReopensRetainedPanel() throws {
        guard #available(macOS 27.0, *) else { throw XCTSkip("Native status-item sessions require macOS 27") }
        try writeItems([], primaryID: nil)
        try Data().write(to: testHome.appendingPathComponent(".countdown-visual-preview-environment"))
        app.launchArguments = ["--visual-preview", "-CountdownLaunchLanguage", "ru", "-AppleLanguages", "(ru)"]
        app.launch()

        let panel = app.windows["main.panel"]
        XCTAssertTrue(panel.waitForExistence(timeout: 4))
        let item = app.statusItems.matching(NSPredicate(format: "label == %@", "Countdown Manager")).firstMatch
        try XCTSkipUnless(item.waitForExistence(timeout: 2) && item.isHittable,
                          "The test app's status item must be visible in the system menu bar")
        item.click()
        XCTAssertTrue(waitForAbsence(panel), "Clicking the status item must close the directly opened panel")

        item.click()
        XCTAssertTrue(panel.waitForExistence(timeout: 4), "A new click must open a native status-item session")
        item.click()
        XCTAssertTrue(waitForAbsence(panel), "A closing click must not open the panel again")

        item.click()
        XCTAssertTrue(panel.waitForExistence(timeout: 4), "The following click must still open the retained panel")

        XCUIApplication(bundleIdentifier: "com.apple.finder").activate()
        XCTAssertTrue(waitForAbsence(panel), "Switching to Finder must close the native session")
        item.click()
        XCTAssertTrue(panel.waitForExistence(timeout: 4), "The first click after leaving the app must open again")
    }

    func testStatusItemStillTogglesAfterReturningFromDesktop() throws {
        guard #available(macOS 27.0, *) else { throw XCTSkip("Requires the macOS 27 status-item handoff") }
        try writeItems([], primaryID: nil)
        try Data().write(to: testHome.appendingPathComponent(".countdown-visual-preview-environment"))
        app.launchArguments = ["--visual-preview", "-CountdownLaunchLanguage", "ru", "-AppleLanguages", "(ru)"]
        app.launch()

        let panel = app.windows["main.panel"]
        let desktop = app.windows["desktop.window"]
        let item = app.statusItems.matching(NSPredicate(format: "label == %@", "Countdown Manager")).firstMatch
        XCTAssertTrue(panel.waitForExistence(timeout: 4))
        try XCTSkipUnless(item.waitForExistence(timeout: 2) && item.isHittable,
                          "The test app's status item must be visible in the system menu bar")
        item.click()
        XCTAssertTrue(waitForAbsence(panel))
        item.click()
        XCTAssertTrue(panel.waitForExistence(timeout: 4))

        app.buttons["desktop.open"].click()
        XCTAssertTrue(desktop.waitForExistence(timeout: 4))
        XCTAssertTrue(waitForAbsence(panel))
        app.buttons["desktop.panel"].click()
        XCTAssertTrue(panel.waitForExistence(timeout: 4))
        XCTAssertTrue(waitForAbsence(desktop))
        try XCTSkipUnless(item.isHittable, "The test app's icon is hidden in menu-bar overflow after returning")

        item.click()
        XCTAssertTrue(waitForAbsence(panel), "The first click after returning must close the panel")
        item.click()
        XCTAssertTrue(panel.waitForExistence(timeout: 4), "The next click must reopen the panel")
        item.click()
        XCTAssertTrue(waitForAbsence(panel), "The subsequent click must still close the panel")

        item.click()
        XCTAssertTrue(panel.waitForExistence(timeout: 4))
        XCUIApplication(bundleIdentifier: "com.apple.finder").activate()
        XCTAssertTrue(waitForAbsence(panel), "Switching apps must still dismiss the panel after returning from desktop")
        item.click()
        XCTAssertTrue(panel.waitForExistence(timeout: 4), "The first click after leaving must open again in Dock mode")
    }

    func testFirstEventWithoutIconOrFavoriteRemainsNearestAfterRelaunch() throws {
        try writeItems([], primaryID: nil)
        app.launch()
        let add = app.buttons["event.empty.tomorrow"]
        XCTAssertTrue(add.waitForExistence(timeout: 3))
        add.click()
        let title = app.textFields["editor.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        replace(title, with: "Без значка и звезды")
        app.scrollViews["editor.scroll"].swipeUp()
        let noIcon = app.buttons["editor.emoji.none"]
        XCTAssertFalse(noIcon.exists)
        XCTAssertFalse(app.buttons["editor.emoji.preset.1f389"].exists)
        XCTAssertTrue(app.buttons["editor.emoji.toggle"].exists)
        XCTAssertTrue(app.checkBoxes["editor.primary"].isEnabled)
        app.buttons["editor.save"].click()
        XCTAssertTrue(waitForAbsence(add))
        let item = try XCTUnwrap(try persistedItems().first)
        let savedID = try XCTUnwrap(item["id"] as? String)
        XCTAssertEqual(item["emoji"] as? String, "")
        XCTAssertTrue(waitForFavorite(nil))
        let star = app.buttons["event.primary.\(savedID)"]
        XCTAssertTrue(star.waitForExistence(timeout: 3))
        XCTAssertEqual(star.value as? String, "Не выбрано")
        let heading = app.staticTexts["event.featured.label.\(savedID)"]
        assertNoFeaturedHeading(heading)
        app.terminate()
        app.launch()
        XCTAssertTrue(star.waitForExistence(timeout: 3))
        XCTAssertEqual(star.value as? String, "Не выбрано")
        assertNoFeaturedHeading(heading)
        XCTAssertTrue(waitForFavorite(nil))
    }

    func testOptionalIconClearCancelAndSavePreserveStoredChoice() throws {
        app.launch()
        openEditor()
        let scroll = app.scrollViews["editor.scroll"]
        scroll.swipeUp()
        app.buttons["editor.emoji.none"].click()
        XCTAssertEqual(app.buttons["editor.emoji.toggle"].label, "Выбрать значок")
        XCTAssertTrue(waitForAbsence(app.buttons["editor.emoji.none"]))
        openEmojiPresets()
        app.buttons["editor.emoji.preset.1f680"].click()
        app.buttons["editor.cancel"].click()
        XCTAssertTrue(app.buttons["event.edit.\(eventID)"].waitForExistence(timeout: 3))
        XCTAssertEqual(try persistedItems().first?["emoji"] as? String, "🎉")
        openEditor()
        scroll.swipeUp()
        XCTAssertEqual(app.buttons["editor.emoji.toggle"].label, "Изменить значок: 🎉")
        app.buttons["editor.emoji.none"].click()
        app.buttons["editor.save"].click()
        XCTAssertTrue(app.buttons["event.edit.\(eventID)"].waitForExistence(timeout: 3))
        XCTAssertEqual(try persistedItems().first?["emoji"] as? String, "")
        XCTAssertTrue(waitForFavorite(eventID))
        openEditor()
        scroll.swipeUp()
        openEmojiPresets()
        app.buttons["editor.emoji.preset.1f680"].click()
        app.buttons["editor.save"].click()
        XCTAssertTrue(app.buttons["event.edit.\(eventID)"].waitForExistence(timeout: 3))
        XCTAssertEqual(try persistedItems().first?["emoji"] as? String, "🚀")
    }

    func testFavoriteCanBeClearedFromListAndEditor() throws {
        app.launch()
        let star = app.buttons["event.primary.\(eventID)"]
        XCTAssertTrue(star.waitForExistence(timeout: 3))
        star.click()
        XCTAssertTrue(waitForValue(star, equals: "Не выбрано"))
        XCTAssertTrue(waitForFavorite(nil))
        let heading = app.staticTexts["event.featured.label.\(eventID)"]
        assertNoFeaturedHeading(heading)
        star.click()
        XCTAssertTrue(waitForValue(star, equals: "Выбрано"))
        XCTAssertTrue(waitForFavorite(eventID))
        openEditor()
        app.scrollViews["editor.scroll"].swipeUp()
        let editorPrimary = app.checkBoxes["editor.primary"]
        XCTAssertTrue(editorPrimary.waitForExistence(timeout: 3))
        XCTAssertTrue(editorPrimary.isEnabled)
        editorPrimary.click()
        app.buttons["editor.cancel"].click()
        XCTAssertTrue(star.waitForExistence(timeout: 3))
        XCTAssertEqual(star.value as? String, "Выбрано")
        XCTAssertTrue(waitForFavorite(eventID))
        openEditor()
        app.scrollViews["editor.scroll"].swipeUp()
        editorPrimary.click()
        app.buttons["editor.save"].click()
        XCTAssertTrue(waitForValue(star, equals: "Не выбрано"))
        XCTAssertTrue(waitForFavorite(nil))
        assertNoFeaturedHeading(heading)
        app.terminate()
        app.launch()
        XCTAssertTrue(star.waitForExistence(timeout: 3))
        XCTAssertEqual(star.value as? String, "Не выбрано")
        XCTAssertTrue(waitForFavorite(nil))
    }

    func testEmojiDisclosurePreservesDraftAndHidesInactiveControls() throws {
        let originalJSON = try Data(contentsOf: dataURL)
        app.launch()
        openEditor()
        let title = app.textFields["editor.title"]
        let note = app.textViews["editor.note"]
        replace(title, with: "Черновик со значком")
        replace(note, with: "Заметка остаётся")
        let task = app.textFields["editor.subtask.\(activeSubtaskID)"]
        revealInEditor(task)
        replace(task, with: "Подзадача остаётся")
        let primary = app.checkBoxes["editor.primary"]
        revealInEditor(primary)
        primary.click()
        let favoriteValue = primary.value as? String

        let preset = app.buttons["editor.emoji.preset.1f680"]
        let more = app.buttons["editor.emoji.more"]
        XCTAssertFalse(preset.exists)
        XCTAssertFalse(more.exists)
        openEmojiPresets()
        XCTAssertTrue(more.waitForExistence(timeout: 3))
        more.click()
        let option = app.buttons["editor.emoji.option.page.2.row.1.column.1.1f476"]
        XCTAssertTrue(waitForAbsence(option), "Inactive catalogue pages must stay outside accessibility")
        let secondPage = app.buttons["editor.emoji.page.dot.2"]
        revealInEditor(secondPage)
        secondPage.click()
        XCTAssertTrue(option.waitForExistence(timeout: 3))
        revealInEditor(option, fullyInViewport: true)
        XCTAssertTrue(option.isEnabled)
        option.click()
        XCTAssertTrue(waitForLabel(app.buttons["editor.emoji.toggle"], containing: "👶"))
        XCTAssertTrue(waitForAbsence(option))
        XCTAssertTrue(waitForAbsence(preset))
        XCTAssertTrue(waitForAbsence(more))
        let clear = app.buttons["editor.emoji.none"]
        revealInEditor(clear)
        clear.click()
        XCTAssertTrue(waitForAbsence(app.buttons["editor.emoji.none"]))
        XCTAssertEqual(app.buttons["editor.emoji.toggle"].label, "Выбрать значок")
        XCTAssertEqual(title.value as? String, "Черновик со значком")
        XCTAssertEqual(note.value as? String, "Заметка остаётся")
        XCTAssertEqual(task.value as? String, "Подзадача остаётся")
        XCTAssertEqual(primary.value as? String, favoriteValue)
        XCTAssertEqual(try Data(contentsOf: dataURL), originalJSON)
        app.buttons["editor.cancel"].click()
        XCTAssertTrue(app.buttons["event.edit.\(eventID)"].waitForExistence(timeout: 3))
        XCTAssertEqual(try Data(contentsOf: dataURL), originalJSON)
    }

    func testLongListPositionSurvivesEditorCancel() throws {
        var items = try persistedItems()
        // A Debug-config XCU launch materializes the whole non-lazy list in the
        // accessibility tree; a long-but-modest fixture keeps that affordable.
        let lastScrollFixture = 18
        for number in 1...lastScrollFixture {
            items.append(["id": scrollFixtureID(number), "title": "Scroll fixture \(number)",
                          "date": ["year": 2099, "month": 12, "day": 31], "emoji": "📅", "subtasks": []])
        }
        try writeItems(items, primaryID: eventID)
        app.launch()
        let list = app.scrollViews["event.list"]
        XCTAssertTrue(list.waitForExistence(timeout: 15))
        let anchor = app.buttons["event.edit.\(scrollFixtureID(lastScrollFixture))"]
        for _ in 0..<12 where !anchor.isHittable {
            list.swipeUp()
        }
        XCTAssertTrue(anchor.isHittable, "Known scroll fixture did not become hittable")
        let frame = anchor.frame
        anchor.click()
        XCTAssertTrue(app.textFields["editor.title"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["event.add"].isHittable)
        app.buttons["editor.cancel"].click()
        XCTAssertTrue(list.waitForExistence(timeout: 3))
        XCTAssertEqual(anchor.frame.minY, frame.minY, accuracy: 1)
    }

    private func scrollFixtureID(_ number: Int) -> String {
        String(format: "90000000-0000-0000-0000-%012d", number)
    }

    func testWholeSubtaskRowHitAreasAndDisclosureIsolation() throws {
        app.launch()
        let toggle = app.checkBoxes["subtask.toggle.\(activeSubtaskID)"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 3))
        var completed = false
        for x in [0.02, 0.25, 0.95, 0.95, 0.25, 0.02] {
            XCTAssertGreaterThan(toggle.frame.width, 260, "Checkbox accessibility/hit area must include the full row")
            toggle.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.5)).click()
            completed.toggle()
            XCTAssertTrue(waitForSubtaskCompletion(activeSubtaskID, equals: completed),
                          "Row click at \(x) did not persist exactly one completion change")
            let tasks = try XCTUnwrap(try persistedItems().first?["subtasks"] as? [[String: Any]])
            XCTAssertEqual(tasks.first { $0["id"] as? String == completedSubtaskID }?["isCompleted"] as? Bool, true)
        }
        let checkedToggle = app.checkBoxes["subtask.toggle.\(completedSubtaskID)"]
        XCTAssertTrue(checkedToggle.waitForExistence(timeout: 3))
        checkedToggle.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5)).click()
        XCTAssertTrue(waitForSubtaskCompletion(completedSubtaskID, equals: false),
                      "The only completed row still responds to a checkbox click")
        checkedToggle.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).click()
        XCTAssertTrue(waitForSubtaskCompletion(completedSubtaskID, equals: true),
                      "The same row responds to a label click after changing groups")
        let beforeDisclosure = try Data(contentsOf: dataURL)
        let disclosure = app.buttons["subtasks.disclosure.\(eventID)"]
        disclosure.click()
        XCTAssertTrue(waitForLabel(disclosure, containing: "раскрыть"))
        XCTAssertFalse(toggle.isHittable)
        XCTAssertEqual(try Data(contentsOf: dataURL), beforeDisclosure)
        disclosure.click()
        XCTAssertTrue(waitForLabel(disclosure, containing: "свернуть"))
        XCTAssertEqual(try Data(contentsOf: dataURL), beforeDisclosure)
    }

    private func waitForSubtaskCompletion(_ id: String, equals completed: Bool) -> Bool {
        let condition = NSPredicate { _, _ in
            guard let tasks = try? self.persistedItems().first?["subtasks"] as? [[String: Any]] else { return false }
            return tasks.first { $0["id"] as? String == id }?["isCompleted"] as? Bool == completed
        }
        return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: condition, object: nil)], timeout: 3) == .completed
    }

    func testSubtaskEditCancelSaveAndCompletion() throws {
        try configureDesktopPreview()
        launchMiniThroughDesktop()
        let disclosure = app.buttons["subtasks.disclosure.\(eventID)"]
        clickVisibleMiniControl(disclosure)
        XCTAssertTrue(waitForLabel(disclosure, containing: "раскрыть"))
        clickVisibleMiniControl(disclosure)
        XCTAssertTrue(waitForLabel(disclosure, containing: "свернуть"))
        let toggle = app.checkBoxes["subtask.toggle.\(activeSubtaskID)"]
        clickVisibleMiniControl(toggle)
        XCTAssertTrue(waitForSubtaskCompletion(activeSubtaskID, equals: true))
        let edit = app.buttons["event.edit.\(eventID)"]
        clickVisibleMiniControl(edit)
        XCTAssertTrue(app.textFields["editor.title"].waitForExistence(timeout: 3))
        let field = app.textFields["editor.subtask.\(activeSubtaskID)"]
        let scroll = app.scrollViews["editor.scroll"]
        scroll.swipeUp()
        XCTAssertTrue(field.waitForExistence(timeout: 2))
        replace(field, with: "Отменённая подзадача")
        app.buttons["editor.cancel"].click()
        clickVisibleMiniControl(edit)
        XCTAssertTrue(app.textFields["editor.title"].waitForExistence(timeout: 3))
        scroll.swipeUp()
        XCTAssertEqual(field.value as? String, "Active fixture subtask")
        replace(field, with: "Сохранённая подзадача")
        app.buttons["editor.save"].click()
        XCTAssertTrue(app.buttons["event.edit.\(eventID)"].waitForExistence(timeout: 3))
        let tasks = try XCTUnwrap(try persistedItems().first?["subtasks"] as? [[String: Any]])
        let task = try XCTUnwrap(tasks.first { $0["id"] as? String == activeSubtaskID })
        XCTAssertEqual(task["text"] as? String, "Сохранённая подзадача")
        XCTAssertEqual(task["isCompleted"] as? Bool, true)
    }

    func testMiniLinksDisclosureAtZeroOneAndTenPreservesData() throws {
        for count in [0, 1, 10] {
            var items = try persistedItems()
            let links: [[String: Any]] = (0..<count).map { index in
                ["id": String(format: "55555555-5555-5555-5555-%012d", index + 1),
                 "name": "Ссылка \(index + 1)", "address": "https://example.com/\(index + 1)"]
            }
            items[0]["links"] = links
            try writeItems(items, primaryID: eventID)
            let before = try Data(contentsOf: dataURL)
            app.launch()
            XCTAssertTrue(app.buttons["event.edit.\(eventID)"].waitForExistence(timeout: 3))
            let toggle = app.buttons["panel.links.toggle.\(eventID)"]
            if count == 0 {
                XCTAssertFalse(toggle.exists)
            } else {
                XCTAssertTrue(toggle.waitForExistence(timeout: 3))
                XCTAssertTrue(toggle.label.contains(String(count)))
                let first = app.buttons["panel.links.open.55555555-5555-5555-5555-000000000001"]
                XCTAssertFalse(first.exists)
                toggle.click()
                XCTAssertTrue(first.waitForExistence(timeout: 3))
                toggle.click()
                XCTAssertTrue(waitForAbsence(first))
                toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).click()
                XCTAssertTrue(first.waitForExistence(timeout: 3))
                toggle.click()
                XCTAssertTrue(waitForAbsence(first))
            }
            XCTAssertEqual(try Data(contentsOf: dataURL), before)
            if count != 10 { app.terminate() }
        }
    }

    func testFinderFileDropTargetsUnselectedEventAndPersists() throws {
        let bytes = try XCTUnwrap(Data(base64Encoded: "UEsFBgAAAAAAAAAAAAAAAAAAAAAAAA=="))
        try checkFinderFileDrop(name: "Backup 100%.zip", bytes: bytes)
    }

    func testFinderImageDropPreservesFilenameAndBytes() throws {
        let bytes = try XCTUnwrap(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII="))
        try checkFinderFileDrop(name: "Original screenshot.png", bytes: bytes)
    }

    func testFinderFileDropTargetsUnselectedRecordAndPersists() throws {
        let selectedID = "81000000-0000-0000-0000-000000000001"
        let recipientID = "81000000-0000-0000-0000-000000000002"
        let selected: [String: Any] = ["id": selectedID, "title": "Selected record", "subtasks": [], "attachments": [], "links": []]
        let recipient: [String: Any] = ["id": recipientID, "title": "Drop recipient", "subtasks": [], "attachments": [], "links": []]
        try JSONSerialization.data(withJSONObject: [selected, recipient]).write(to: recordsURL, options: .atomic)
        let eventBytes = try Data(contentsOf: dataURL)
        let pdf = try XCTUnwrap(CFDataCreateMutable(nil, 0))
        let consumer = try XCTUnwrap(CGDataConsumer(data: pdf))
        var mediaBox = CGRect(x: 0, y: 0, width: 100, height: 100)
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &mediaBox, nil))
        context.beginPDFPage(nil)
        context.fill(CGRect(x: 10, y: 10, width: 20, height: 20))
        context.endPDFPage()
        context.closePDF()
        let bytes = pdf as Data
        let file = try makeFinderDropFile(name: "Отчёт #1.pdf", bytes: bytes)
        try launchDesktopMaterialDropFixture()
        let desktop = app.windows["desktop.window"]
        desktop.radioButtons["Записи"].click()
        let selectedCard = desktop.buttons["desktop.record.\(selectedID)"]
        XCTAssertTrue(selectedCard.waitForExistence(timeout: 5))
        selectedCard.click()
        try tileMaterialTestWindow(app, side: "Слева")
        let target = desktop.buttons["desktop.record.\(recipientID)"]
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        XCTAssertTrue(selectedCard.isSelected)
        try dragFinderFile(file, to: target, finderSide: "Справа")
        let added = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard let records = try? self.persistedRecords(),
                  let record = records.first(where: { $0["id"] as? String == recipientID }),
                  let attachments = record["attachments"] as? [[String: Any]] else { return false }
            return attachments.count == 1 && attachments.first?["name"] as? String == file.lastPathComponent
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [added], timeout: 8), .completed)
        app.activate()
        XCTAssertTrue(selectedCard.isSelected)
        let records = try persistedRecords()
        XCTAssertEqual(records.compactMap { $0["id"] as? String }, [selectedID, recipientID])
        let savedNeighbor = try XCTUnwrap(records.first { $0["id"] as? String == selectedID })
        XCTAssertEqual(savedNeighbor as NSDictionary, selected as NSDictionary)
        let dropTarget = try XCTUnwrap(records.first { $0["id"] as? String == recipientID })
        let attachment = try XCTUnwrap((dropTarget["attachments"] as? [[String: Any]])?.first)
        let identity = try XCTUnwrap(attachment["id"] as? String)
        let owned = recordsURL.deletingLastPathComponent().appendingPathComponent("RecordAttachments/\(identity)/\(file.lastPathComponent)")
        XCTAssertEqual(try Data(contentsOf: owned), bytes)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertEqual(try Data(contentsOf: dataURL), eventBytes)
    }

    func testFinderFileDropOnMiniRecordPersists() throws {
        let recipientID = "81000000-0000-0000-0000-000000000003"
        let record: [String: Any] = ["id": recipientID, "title": "Mini drop recipient", "subtasks": [], "attachments": [], "links": []]
        try JSONSerialization.data(withJSONObject: [record]).write(to: recordsURL, options: .atomic)
        let eventBytes = try Data(contentsOf: dataURL)
        let bytes = Data("Finder file for a mini-panel record\n".utf8)
        let file = try makeFinderDropFile(name: "Mini record drop.txt", bytes: bytes)
        app.launch()
        let panel = app.windows["main.panel"]
        let recordsTab = panel.radioButtons["Записи"]
        waitForMaterialPanelControl(recordsTab)
        recordsTab.click()
        let target = panel.staticTexts["Mini drop recipient"]
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        try dragFinderFile(file, to: target)
        let added = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard let record = try? self.persistedRecords().first,
                  let attachments = record["attachments"] as? [[String: Any]] else { return false }
            return record["id"] as? String == recipientID && attachments.count == 1
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [added], timeout: 8), .completed)
        let saved = try XCTUnwrap(persistedRecords().first)
        let attachment = try XCTUnwrap((saved["attachments"] as? [[String: Any]])?.first)
        let identity = try XCTUnwrap(attachment["id"] as? String)
        XCTAssertEqual(attachment["name"] as? String, file.lastPathComponent)
        let owned = recordsURL.deletingLastPathComponent().appendingPathComponent("RecordAttachments/\(identity)/\(file.lastPathComponent)")
        XCTAssertEqual(try Data(contentsOf: owned), bytes)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertEqual(try Data(contentsOf: dataURL), eventBytes)
    }

    private func waitForMaterialPanelControl(_ control: XCUIElement) {
        if !control.waitForExistence(timeout: 5) {
            let item = app.statusItems.matching(NSPredicate(format: "label == %@", "Countdown Manager")).firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 5))
            item.click()
            XCTAssertTrue(control.waitForExistence(timeout: 5))
        }
    }

    private func checkFinderFileDrop(name filename: String, bytes: Data) throws {
        let recipientID = "77777777-7777-7777-7777-777777777777"
        var fixture = try persistedItems()
        var recipient = fixture[0]
        recipient["id"] = recipientID
        recipient["title"] = "Drop recipient"
        recipient["subtasks"] = []
        fixture.append(recipient)
        try writeItems(fixture, primaryID: nil)
        let file = try makeFinderDropFile(name: filename, bytes: bytes)
        try launchDesktopMaterialDropFixture()
        try tileMaterialTestWindow(app, side: "Слева")
        let target = app.buttons["desktop.event.\(recipientID)"]
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["desktop.event.\(eventID)"].isSelected)
        try dragFinderFile(file, to: target, finderSide: "Справа")
        let added = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let items = try? self.persistedItems()
            return (items?.first(where: { $0["id"] as? String == recipientID })?["attachments"] as? [[String: Any]])?.count == 1
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [added], timeout: 8), .completed)
        app.activate()
        XCTAssertTrue(app.buttons["desktop.event.\(eventID)"].isSelected, "Drop target must not become a different owner")
        let saved = try XCTUnwrap(try persistedItems().first { $0["id"] as? String == recipientID })
        let attachments = try XCTUnwrap(saved["attachments"] as? [[String: Any]])
        let attachment = try XCTUnwrap(attachments.first)
        let identity = try XCTUnwrap(attachment["id"] as? String)
        let name = try XCTUnwrap(attachment["name"] as? String)
        XCTAssertEqual(name, filename, "An existing Finder file must retain its original name")
        let copy = dataURL.deletingLastPathComponent().appendingPathComponent("Attachments/\(identity)/\(name)")
        XCTAssertEqual(try Data(contentsOf: copy), bytes)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "Actual Finder drop into unselected event"
        capture.lifetime = .keepAlways
        add(capture)
        XCTAssertFalse(app.buttons["materials.undo"].exists)
        XCTAssertFalse(app.staticTexts["materials.status"].exists)
        app.terminate()
        app.launch()
        let restored = try XCTUnwrap(try persistedItems().first { $0["id"] as? String == recipientID })
        XCTAssertEqual((restored["attachments"] as? [[String: Any]])?.count, 1)
        XCTAssertEqual(try Data(contentsOf: copy), bytes)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    private func launchDesktopMaterialDropFixture() throws {
        try Data().write(to: testHome.appendingPathComponent(".countdown-visual-preview-environment"))
        app.launchArguments = ["--visual-preview", "--desktop-preview", "-CountdownLaunchLanguage", "ru", "-AppleLanguages", "(ru)"]
        app.launch()
        XCTAssertTrue(app.windows["desktop.window"].waitForExistence(timeout: 5))
    }

    private func makeFinderDropFile(name: String, bytes: Data) throws -> URL {
        let folder = testHome.appendingPathComponent("DragFixture-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(name)
        try bytes.write(to: file)
        return file
    }

    private func dragFinderFile(_ file: URL, to target: XCUIElement, finderSide: String = "Слева") throws {
        let folder = file.deletingLastPathComponent()
        XCTAssertTrue(NSWorkspace.shared.open(folder))
        let finder = XCUIApplication(bundleIdentifier: "com.apple.finder")
        finder.activate()
        let sourceWindow = finder.windows[folder.lastPathComponent]
        XCTAssertTrue(sourceWindow.waitForExistence(timeout: 5))
        addTeardownBlock {
            if sourceWindow.exists {
                let close = sourceWindow.buttons[XCUIIdentifierCloseWindow]
                if close.exists { close.click() }
            }
        }
        try tileMaterialTestWindow(finder, side: finderSide)
        let source = sourceWindow.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", file.lastPathComponent)).firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 5), sourceWindow.debugDescription)
        XCTAssertTrue(source.isHittable)
        XCTAssertTrue(target.isHittable, "The drop target must remain visible beside the Finder window")
        source.click()
        source.click(forDuration: 0.3, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 0.5)
    }

    func testSafariLinkDropCreatesOnlyWebLink() throws {
        let marker = "MaterialDragBrowserFixture-" + UUID().uuidString
        let html = testHome.appendingPathComponent(marker + ".html")
        let address = "https://example.com/material-drag"
        try "<!doctype html><html><head><title>\(marker)</title></head><body><a href='\(address)' style='display:block;padding:60px;font-size:24px'>Drag material URL</a></body></html>"
            .write(to: html, atomically: true, encoding: .utf8)
        app.launch()
        let openDesktop = app.buttons["desktop.open"]
        waitForMaterialPanelControl(openDesktop)
        openDesktop.click()
        try tileMaterialTestWindow(app, side: "Справа")
        let target = app.buttons["desktop.event.\(eventID)"]
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        let safari = XCUIApplication(bundleIdentifier: "com.apple.Safari")
        safari.activate()
        let existingWindowIDs = Set(safari.windows.allElementsBoundByIndex.map(\.identifier))
        safari.typeKey(try currentLayoutShortcutKey("n"), modifierFlags: .command)
        let newWindow = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            safari.windows.allElementsBoundByIndex.contains { !existingWindowIDs.contains($0.identifier) }
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [newWindow], timeout: 5), .completed)
        let windowID = try XCTUnwrap(safari.windows.allElementsBoundByIndex
            .first { !existingWindowIDs.contains($0.identifier) }?.identifier)
        XCTAssertFalse(windowID.isEmpty, "The new fixture window must have an accessible identifier")
        let sourceWindow = safari.windows[windowID]
        defer {
            if sourceWindow.exists {
                let close = sourceWindow.buttons[XCUIIdentifierCloseWindow]
                if close.exists { close.click() }
            }
        }
        safari.typeKey(try currentLayoutShortcutKey("l"), modifierFlags: .command)
        let addressField = sourceWindow.textFields["WEB_BROWSER_ADDRESS_AND_SEARCH_FIELD"]
        XCTAssertTrue(addressField.waitForExistence(timeout: 5))
        addressField.typeText(html.absoluteString)
        XCTAssertTrue((addressField.value as? String)?.contains(marker) == true)
        addressField.typeKey(.return, modifierFlags: [])
        let link = sourceWindow.links["Drag material URL"]
        XCTAssertTrue(link.waitForExistence(timeout: 8))
        sourceWindow.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.02)).click()
        try tileMaterialTestWindow(safari, side: "Слева")
        app.activate()
        sourceWindow.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.02)).click()
        let desktop = app.windows["desktop.window"]
        let windowFrame = desktop.frame
        let card = target.frame
        XCTAssertFalse(sourceWindow.frame.intersects(card), "The Safari fixture must stay beside the drop target")
        XCTAssertTrue(windowFrame.contains(card), "The drop card must be fully visible in its own window")
        XCTAssertTrue(target.isHittable, "Another browser window covers the drop target")
        let point = desktop.coordinate(withNormalizedOffset: CGVector(
            dx: (card.midX - windowFrame.minX) / windowFrame.width,
            dy: (card.midY - windowFrame.minY) / windowFrame.height
        ))
        link.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5))
            .click(forDuration: 0.3, thenDragTo: point, withVelocity: .slow, thenHoldForDuration: 0.5)
        let added = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard let item = try? self.persistedItems().first else { return false }
            return (item["links"] as? [[String: Any]])?.first?["address"] as? String == address
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [added], timeout: 8), .completed)
        let item = try XCTUnwrap(try persistedItems().first)
        XCTAssertTrue((item["attachments"] as? [[String: Any]] ?? []).isEmpty)
        app.activate()
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "Actual Safari URL drop"
        capture.lifetime = .keepAlways
        add(capture)
        XCTAssertFalse(app.buttons["materials.undo"].exists)
        XCTAssertFalse(app.staticTexts["materials.status"].exists)
        app.terminate()
        app.launch()
        let restored = try XCTUnwrap(try persistedItems().first)
        XCTAssertEqual((restored["links"] as? [[String: Any]])?.first?["address"] as? String, address)
    }

    private func tileMaterialTestWindow(_ application: XCUIApplication, side: String) throws {
        application.activate()
        let menu = application.menuBars.menuBarItems["Окно"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        menu.click()
        let resize = application.menuItems["Переместить и изменить размер"]
        XCTAssertTrue(resize.waitForExistence(timeout: 3))
        resize.hover()
        let command = application.menuItems.matching(NSPredicate(format: "title == %@ OR label == %@", side, side)).firstMatch
        XCTAssertTrue(command.waitForExistence(timeout: 3))
        command.click()
    }

    func testDesktopEventLinkCancelReopenAndSave() throws {
        let linkID = "44444444-4444-4444-4444-444444444444"
        var items = try persistedItems()
        items[0]["links"] = [["id": linkID, "name": "Маршрут", "address": "https://example.com/route"]]
        try writeItems(items, primaryID: eventID)
        try configureDesktopPreview()
        app.launch()
        let desktop = app.windows["desktop.window"]
        XCTAssertTrue(desktop.waitForExistence(timeout: 4))
        let edit = desktop.buttons.matching(NSPredicate(format: "label == %@", "Редактировать событие")).firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 3))
        edit.click()
        let name = app.textFields["editor.links.name.\(linkID)"]
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        revealInEditor(name, fullyInViewport: true)
        replace(name, with: "Черновик")
        app.buttons["editor.cancel"].click()
        XCTAssertTrue(edit.waitForExistence(timeout: 3))
        XCTAssertTrue(edit.isEnabled)
        edit.click()
        let reopened = app.textFields["editor.links.name.\(linkID)"]
        XCTAssertTrue(reopened.waitForExistence(timeout: 3))
        XCTAssertEqual(reopened.value as? String, "Маршрут")
        revealInEditor(reopened, fullyInViewport: true)
        replace(reopened, with: "Новый маршрут")
        app.buttons["editor.save"].click()
        XCTAssertTrue(app.buttons["desktop.links.open.\(linkID)"].waitForExistence(timeout: 3))
        let links = try XCTUnwrap(try persistedItems().first?["links"] as? [[String: Any]])
        XCTAssertEqual(links.first?["name"] as? String, "Новый маршрут")
    }

    func testEventLinksEditorSaveCancelValidationAndRelaunch() throws {
        app.launch()
        openEditor()
        let add = app.buttons["editor.links.add"]
        revealInEditor(add, fullyInViewport: true)
        add.click()
        let addresses = app.textFields.matching(NSPredicate(format: "identifier BEGINSWITH %@", "editor.links.address."))
        XCTAssertEqual(addresses.count, 1)
        let address = addresses.element(boundBy: 0)
        let suffix = String(address.identifier.dropFirst("editor.links.address.".count))
        revealInEditor(address, fullyInViewport: true)
        replace(address, with: "file:///tmp/test")
        let name = app.textFields["editor.links.name.\(suffix)"]
        name.click()
        XCTAssertFalse(app.buttons["editor.save"].isEnabled)
        XCTAssertTrue(app.staticTexts["editor.links.error.\(suffix)"].exists)
        replace(name, with: "Маршрут")
        replace(address, with: "https://example.com/route")
        XCTAssertTrue(app.buttons["editor.save"].isEnabled)
        app.buttons["editor.save"].click()
        let disclosure = app.buttons["panel.links.toggle.\(eventID)"]
        XCTAssertTrue(disclosure.waitForExistence(timeout: 3))
        let open = app.buttons["panel.links.open.\(suffix)"]
        XCTAssertFalse(open.exists)
        disclosure.click()
        XCTAssertTrue(open.waitForExistence(timeout: 3))
        disclosure.click()
        XCTAssertTrue(waitForAbsence(open))
        disclosure.click()
        XCTAssertTrue(open.waitForExistence(timeout: 3))
        let links = try XCTUnwrap(try persistedItems().first?["links"] as? [[String: Any]])
        XCTAssertEqual(links.first?["address"] as? String, "https://example.com/route")
        XCTAssertEqual(links.first?["name"] as? String, "Маршрут")
        openEditor()
        let reopened = app.textFields["editor.links.address.\(suffix)"]
        revealInEditor(reopened, fullyInViewport: true)
        replace(reopened, with: "https://example.com/discard")
        app.buttons["editor.cancel"].click()
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["panel.links.toggle.\(eventID)"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["panel.links.open.\(suffix)"].exists)
        app.buttons["panel.links.toggle.\(eventID)"].click()
        XCTAssertTrue(app.buttons["panel.links.open.\(suffix)"].waitForExistence(timeout: 3))
        openEditor()
        let restored = app.textFields["editor.links.address.\(suffix)"]
        XCTAssertTrue(restored.waitForExistence(timeout: 3))
        XCTAssertEqual(restored.value as? String, "https://example.com/route")
        let remove = app.buttons["editor.links.remove.\(suffix)"]
        revealInEditor(remove, fullyInViewport: true)
        remove.click()
        app.buttons["editor.save"].click()
        XCTAssertTrue(app.buttons["event.edit.\(eventID)"].waitForExistence(timeout: 3))
        XCTAssertTrue(waitForAbsence(app.buttons["panel.links.open.\(suffix)"]))
        XCTAssertNil(try persistedItems().first?["links"])
    }

    func testMiniEventDeletesNewLinkImmediatelyAfterAdding() throws {
        let originalBytes = try Data(contentsOf: dataURL)
        app.launch()
        openEditor()

        try addAndImmediatelyDeleteLink()

        XCTAssertEqual(try Data(contentsOf: dataURL), originalBytes)
        app.buttons["editor.save"].click()
        XCTAssertTrue(waitForAbsence(app.textFields["editor.title"]))
        XCTAssertNil(try persistedItems().first?["links"])
    }

    func testDesktopRecordDeletesNewLinkImmediatelyAfterAdding() throws {
        let recordID = "41000000-0000-0000-0000-000000000001"
        let linkID = "44444444-4444-4444-4444-444444444444"
        let link = ["id": linkID, "name": "Маршрут", "address": "https://example.com/route"]
        let record: [String: Any] = [
            "id": recordID, "title": "Record", "subtasks": [], "attachments": [], "links": [link]
        ]
        try JSONSerialization.data(withJSONObject: [record]).write(to: recordsURL, options: .atomic)
        let originalRecordBytes = try Data(contentsOf: recordsURL)
        let originalEventBytes = try Data(contentsOf: dataURL)
        app.launch()

        app.buttons["desktop.open"].click()
        let desktop = app.windows["desktop.window"]
        XCTAssertTrue(desktop.waitForExistence(timeout: 4))
        desktop.radioButtons["Записи"].click()
        let card = desktop.buttons["desktop.record.\(recordID)"]
        XCTAssertTrue(card.waitForExistence(timeout: 3))
        card.click()
        let edit = desktop.buttons["Редактировать запись"]
        XCTAssertTrue(edit.waitForExistence(timeout: 3))
        edit.click()

        try addAndImmediatelyDeleteLink()

        let retainedAddress = app.textFields["editor.links.address.\(linkID)"]
        let originalAddress = try XCTUnwrap(link["address"])
        XCTAssertEqual(retainedAddress.value as? String, originalAddress)
        XCTAssertEqual(try Data(contentsOf: recordsURL), originalRecordBytes)
        revealInEditor(retainedAddress, fullyInViewport: true)
        retainedAddress.click()
        retainedAddress.typeKey(.rightArrow, modifierFlags: .command)
        retainedAddress.typeText("42")
        let updatedAddress = originalAddress + "42"
        XCTAssertEqual(retainedAddress.value as? String, updatedAddress)
        app.buttons["editor.save"].click()
        XCTAssertTrue(waitForAbsence(app.textFields["editor.title"]))
        var updatedLink = link
        updatedLink["address"] = updatedAddress
        XCTAssertEqual(try persistedRecords().first?["links"] as? [[String: String]], [updatedLink])
        XCTAssertEqual(try Data(contentsOf: dataURL), originalEventBytes)
    }

    private func addAndImmediatelyDeleteLink() throws {
        let add = app.buttons["editor.links.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 3))
        revealInEditor(add, fullyInViewport: true)
        let prefix = "editor.links.address."
        let addresses = app.textFields.matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix))
        let existing = Set(addresses.allElementsBoundByIndex.map(\.identifier))
        add.click()
        XCTAssertFalse(app.buttons["editor.save"].isEnabled, "An empty link must block Save")
        let added = try XCTUnwrap(addresses.allElementsBoundByIndex.first { !existing.contains($0.identifier) })
        let remove = app.buttons["editor.links.remove.\(added.identifier.dropFirst(prefix.count))"]
        revealInEditor(remove, fullyInViewport: true)
        remove.click()
        XCTAssertTrue(app.textFields["editor.title"].exists, "Removing the focused link must keep the editor open")
        XCTAssertTrue(waitForAbsence(remove))
        XCTAssertTrue(app.buttons["editor.save"].isEnabled)
    }

    func testAddedSubtaskDeletePreservesNeighborTextOnSave() throws {
        app.launch()
        openEditor()
        let active = app.textFields["editor.subtask.\(activeSubtaskID)"]
        revealInEditor(active, fullyInViewport: true)
        replace(active, with: "Сохранённая исходная строка")
        let temporaryID = try addEditorSubtask()
        let retainedID = try addEditorSubtask()
        let retained = app.textFields[retainedID]
        revealInEditor(retained, fullyInViewport: true)
        replace(retained, with: "Новая строка остаётся")
        XCTAssertFalse(app.buttons["editor.save"].isEnabled, "An empty temporary subtask must keep Save unavailable")
        let temporary = app.textFields[temporaryID]
        let suffix = temporaryID.dropFirst("editor.subtask.".count)
        let delete = app.buttons["editor.subtask.delete.\(suffix)"]
        revealInEditor(delete, fullyInViewport: true)
        delete.click()
        XCTAssertTrue(waitForAbsence(temporary), "A deleted row must leave the interactive accessibility tree")
        XCTAssertEqual(retained.value as? String, "Новая строка остаётся")
        XCTAssertEqual(active.value as? String, "Сохранённая исходная строка")
        XCTAssertTrue(app.buttons["editor.save"].isEnabled)
        app.buttons["editor.save"].click()
        XCTAssertTrue(app.buttons["event.edit.\(eventID)"].waitForExistence(timeout: 3))
        let item = try XCTUnwrap(try persistedItems().first)
        let tasks = try XCTUnwrap(item["subtasks"] as? [[String: Any]])
        let retainedUUID = String(retainedID.dropFirst("editor.subtask.".count))
        XCTAssertEqual(tasks.compactMap { $0["id"] as? String }, [activeSubtaskID, completedSubtaskID, retainedUUID])
        XCTAssertEqual(tasks[0]["text"] as? String, "Сохранённая исходная строка")
        XCTAssertEqual(tasks[0]["isCompleted"] as? Bool, false)
        XCTAssertEqual(tasks[1]["text"] as? String, "Completed fixture subtask")
        XCTAssertEqual(tasks[1]["isCompleted"] as? Bool, true)
        XCTAssertEqual(tasks[2]["text"] as? String, "Новая строка остаётся")
        XCTAssertEqual(tasks[2]["isCompleted"] as? Bool, false)
        XCTAssertEqual(item["note"] as? String, "Isolated fixture")
        XCTAssertTrue(waitForFavorite(eventID))
    }

    func testNewEventTypingAfterFocusedSubtaskDeletionCancelAndSave() throws {
        let originalBytes = try Data(contentsOf: dataURL)
        app.launch()
        openNewEditor()
        let title = app.textFields["editor.title"]
        replace(title, with: "Отменяемое событие")
        let removedID = try addEditorSubtask()
        let retainedID = try addEditorSubtask()
        let retained = app.textFields[retainedID]
        revealInEditor(retained, fullyInViewport: true)
        replace(retained, with: "Оставшаяся строка")
        let removed = app.textFields[removedID]
        revealInEditor(removed, fullyInViewport: true)
        replace(removed, with: "Фокус перед удалением")
        let delete = app.buttons["editor.subtask.delete.\(removedID.dropFirst("editor.subtask.".count))"]
        revealInEditor(delete, fullyInViewport: true)
        delete.click()
        XCTAssertTrue(waitForAbsence(removed))
        appendThroughKeyboard(retained, text: " после удаления", expecting: "Оставшаяся строка после удаления")
        appendThroughKeyboard(title, text: " изменено", expecting: "Отменяемое событие изменено")
        let note = app.textViews["editor.note"]
        revealInEditor(note, fullyInViewport: true)
        note.click()
        app.typeText("Первая строка\nВторая строка")
        XCTAssertTrue(waitForValue(note, equals: "Первая строка\nВторая строка"))
        XCTAssertTrue(waitForValue(retained, equals: "Оставшаяся строка после удаления"))
        app.buttons["editor.cancel"].click()
        XCTAssertTrue(app.buttons["event.add"].waitForExistence(timeout: 3))
        XCTAssertEqual(try Data(contentsOf: dataURL), originalBytes)

        openNewEditor()
        XCTAssertEqual(title.value as? String, "")
        XCTAssertEqual(note.value as? String, "")
        XCTAssertFalse(app.textFields[removedID].exists)
        XCTAssertFalse(retained.exists)
        let subtaskFields = app.textFields.matching(NSPredicate(format: "identifier BEGINSWITH %@", "editor.subtask."))
        XCTAssertEqual(subtaskFields.count, 0, "Cancel must discard every added subtask")
        replace(title, with: "Сохранённое новое событие")
        let savedFieldID = try addEditorSubtask()
        let savedField = app.textFields[savedFieldID]
        revealInEditor(savedField, fullyInViewport: true)
        replace(savedField, with: "Новая сохранённая строка")
        revealInEditor(note, fullyInViewport: true)
        note.click()
        app.typeText("Новая заметка")
        XCTAssertTrue(waitForValue(note, equals: "Новая заметка"))
        app.buttons["editor.save"].click()
        XCTAssertTrue(app.buttons["event.add"].waitForExistence(timeout: 3))
        let items = try persistedItems()
        XCTAssertEqual(items.count, 2)
        let item = try XCTUnwrap(items.first { $0["id"] as? String != eventID })
        let savedID = try XCTUnwrap(item["id"] as? String)
        XCTAssertEqual(item["title"] as? String, "Сохранённое новое событие")
        XCTAssertEqual(item["note"] as? String, "Новая заметка")
        let tasks = try XCTUnwrap(item["subtasks"] as? [[String: Any]])
        XCTAssertEqual(tasks.count, 1)
        XCTAssertEqual(tasks[0]["id"] as? String, String(savedFieldID.dropFirst("editor.subtask.".count)))
        XCTAssertEqual(tasks[0]["text"] as? String, "Новая сохранённая строка")
        XCTAssertEqual(tasks[0]["isCompleted"] as? Bool, false)
        XCTAssertTrue(waitForFavorite(eventID))
        openEditor(savedID)
        XCTAssertEqual(title.value as? String, "Сохранённое новое событие")
        XCTAssertEqual(note.value as? String, "Новая заметка")
        revealInEditor(savedField, fullyInViewport: true)
        XCTAssertEqual(savedField.value as? String, "Новая сохранённая строка")
        app.buttons["editor.cancel"].click()
    }

    func testExistingEventTypingAfterFocusedRowDeletionSurvivesSaveAndReopen() throws {
        app.launch()
        openEditor()
        let title = app.textFields["editor.title"]
        replace(title, with: "Событие после удаления строки")
        let active = app.textFields["editor.subtask.\(activeSubtaskID)"]
        revealInEditor(active, fullyInViewport: true)
        replace(active, with: "Удаляется из фокуса")
        let delete = app.buttons["editor.subtask.delete.\(activeSubtaskID)"]
        revealInEditor(delete, fullyInViewport: true)
        delete.click()
        XCTAssertTrue(waitForAbsence(active))
        let completed = app.textFields["editor.subtask.\(completedSubtaskID)"]
        appendThroughKeyboard(completed, text: " дописано", expecting: "Completed fixture subtask дописано")
        let note = app.textViews["editor.note"]
        appendThroughKeyboard(note, text: " и новая заметка", expecting: "Isolated fixture и новая заметка")
        appendThroughKeyboard(title, text: " готово", expecting: "Событие после удаления строки готово")
        XCTAssertTrue(waitForValue(completed, equals: "Completed fixture subtask дописано"))
        app.buttons["editor.save"].click()
        XCTAssertTrue(app.buttons["event.edit.\(eventID)"].waitForExistence(timeout: 3))
        let item = try XCTUnwrap(try persistedItems().first)
        XCTAssertEqual(item["title"] as? String, "Событие после удаления строки готово")
        XCTAssertEqual(item["note"] as? String, "Isolated fixture и новая заметка")
        let tasks = try XCTUnwrap(item["subtasks"] as? [[String: Any]])
        XCTAssertEqual(tasks.count, 1)
        XCTAssertEqual(tasks[0]["id"] as? String, completedSubtaskID)
        XCTAssertEqual(tasks[0]["text"] as? String, "Completed fixture subtask дописано")
        XCTAssertEqual(tasks[0]["isCompleted"] as? Bool, true)
        XCTAssertTrue(waitForFavorite(eventID))
        openEditor()
        XCTAssertEqual(title.value as? String, "Событие после удаления строки готово")
        XCTAssertEqual(note.value as? String, "Isolated fixture и новая заметка")
        revealInEditor(completed, fullyInViewport: true)
        XCTAssertEqual(completed.value as? String, "Completed fixture subtask дописано")
        XCTAssertFalse(active.exists)
        app.buttons["editor.cancel"].click()
    }

    func testCustomTitleDigitEditAndNativeUndo() throws {
        var fixture = try persistedItems()
        fixture[0]["title"] = "Четверг"
        try writeItems(fixture, primaryID: eventID)
        let originalBytes = try Data(contentsOf: dataURL)
        app.launch()
        openEditor()
        let title = app.textFields["editor.title"]
        XCTAssertTrue(waitForValue(title, equals: "Четверг"))
        XCTAssertTrue(app.buttons["editor.title.automatic"].exists, "An ordinary title edit must remain in custom mode")
        title.click()
        title.typeKey(.rightArrow, modifierFlags: .command)
        title.typeText("1")
        assertNativeTitleValue(title, expected: "Четверг1", context: "ordinary custom input")
        title.typeKey(try currentLayoutUndoKey(), modifierFlags: .command)
        assertNativeTitleValue(title, expected: "Четверг", context: "native Undo of ordinary custom input")
        XCTAssertTrue(app.buttons["editor.title.automatic"].exists, "Undoing custom text must keep custom mode")
        app.buttons["editor.cancel"].click()
        XCTAssertTrue(app.buttons["event.edit.\(eventID)"].waitForExistence(timeout: 3))
        XCTAssertEqual(try Data(contentsOf: dataURL), originalBytes)
    }

    func testAutomaticTitleResetCancelSaveAndNativeUndo() throws {
        let originalBytes = try Data(contentsOf: dataURL)
        app.launch()
        openEditor()
        let title = app.textFields["editor.title"]
        let note = app.textViews["editor.note"]
        let automatic = app.buttons["editor.title.automatic"]
        activateAutomaticTitle()
        XCTAssertTrue(waitForValue(title, equals: "Четверг"))
        XCTAssertEqual(note.value as? String, "Isolated fixture")
        app.buttons["editor.cancel"].click()
        XCTAssertTrue(app.buttons["event.edit.\(eventID)"].waitForExistence(timeout: 3))
        XCTAssertEqual(try Data(contentsOf: dataURL), originalBytes, "Reset followed by Cancel must preserve the legacy event")

        openEditor()
        XCTAssertEqual(title.value as? String, "XCUITest Event")
        activateAutomaticTitle()
        app.buttons["editor.save"].click()
        XCTAssertTrue(app.buttons["event.edit.\(eventID)"].waitForExistence(timeout: 3))
        let saved = try XCTUnwrap(try persistedItems().first)
        XCTAssertEqual(saved["title"] as? String, "Четверг")
        XCTAssertEqual(saved["usesAutomaticTitle"] as? Bool, true)
        XCTAssertEqual(saved["note"] as? String, "Isolated fixture")
        let tasks = try XCTUnwrap(saved["subtasks"] as? [[String: Any]])
        XCTAssertEqual(tasks.map { $0["id"] as? String }, [activeSubtaskID, completedSubtaskID])
        XCTAssertEqual(tasks.map { $0["isCompleted"] as? Bool }, [false, true])
        XCTAssertTrue(waitForFavorite(eventID))

        openEditor()
        XCTAssertTrue(waitForValue(title, equals: "Четверг"))
        XCTAssertFalse(automatic.exists, "Saved automatic mode must survive reopening")
        title.click()
        title.typeKey(.rightArrow, modifierFlags: .command)
        title.typeText("1")
        assertNativeTitleValue(title, expected: "Четверг1", context: "saved automatic mode")
        XCTAssertTrue(automatic.waitForExistence(timeout: 3))
        title.typeKey(try currentLayoutUndoKey(), modifierFlags: .command)
        assertNativeTitleValue(title, expected: "Четверг", context: "native Undo after leaving automatic mode")
        XCTAssertTrue(automatic.exists, "Undoing text must not silently restore automatic mode")
        app.buttons["editor.save"].click()
        XCTAssertTrue(app.buttons["event.edit.\(eventID)"].waitForExistence(timeout: 3))
        let afterUndo = try XCTUnwrap(try persistedItems().first)
        XCTAssertEqual(afterUndo["title"] as? String, "Четверг")
        XCTAssertFalse(afterUndo["usesAutomaticTitle"] as? Bool ?? false)
        XCTAssertEqual(afterUndo["note"] as? String, "Isolated fixture")
        let customBytes = try Data(contentsOf: dataURL)
        openEditor()
        XCTAssertTrue(automatic.waitForExistence(timeout: 3))
        activateAutomaticTitle()
        app.buttons["editor.cancel"].click()
        XCTAssertTrue(app.buttons["event.edit.\(eventID)"].waitForExistence(timeout: 3))
        XCTAssertEqual(try Data(contentsOf: dataURL), customBytes)
    }

    func testRepeatedAutomaticTitleCyclesPreserveNewDraftFields() throws {
        let originalBytes = try Data(contentsOf: dataURL)
        app.launch()
        openNewEditor()
        let title = app.textFields["editor.title"]
        let note = app.textViews["editor.note"]
        activateAutomaticTitle()
        let generatedTitle = try XCTUnwrap(title.value as? String)
        XCTAssertFalse(generatedTitle.isEmpty)
        revealInEditor(note, fullyInViewport: true)
        note.click()
        note.typeText("Заметка после смены названия")
        let taskID = try addEditorSubtask()
        let task = app.textFields[taskID]
        revealInEditor(task, fullyInViewport: true)
        replace(task, with: "Не потерять эту подзадачу")
        for index in 1...3 {
            revealInEditor(title, fullyInViewport: true)
            replace(title, with: "Своё название \(index)")
            activateAutomaticTitle()
            XCTAssertTrue(waitForValue(title, equals: generatedTitle))
            XCTAssertEqual(note.value as? String, "Заметка после смены названия")
            XCTAssertEqual(task.value as? String, "Не потерять эту подзадачу")
            XCTAssertEqual(try Data(contentsOf: dataURL), originalBytes, "Mode changes must remain draft-only")
        }
        app.buttons["editor.save"].click()
        XCTAssertTrue(app.buttons["event.add"].waitForExistence(timeout: 3))
        let item = try XCTUnwrap(try persistedItems().first { $0["id"] as? String != eventID })
        let savedID = try XCTUnwrap(item["id"] as? String)
        XCTAssertEqual(item["usesAutomaticTitle"] as? Bool, true)
        XCTAssertEqual(item["title"] as? String, generatedTitle)
        XCTAssertEqual(item["note"] as? String, "Заметка после смены названия")
        let tasks = try XCTUnwrap(item["subtasks"] as? [[String: Any]])
        XCTAssertEqual(tasks.count, 1)
        XCTAssertEqual(tasks[0]["id"] as? String, String(taskID.dropFirst("editor.subtask.".count)))
        XCTAssertEqual(tasks[0]["text"] as? String, "Не потерять эту подзадачу")
        XCTAssertEqual(tasks[0]["isCompleted"] as? Bool, false)
        XCTAssertTrue(waitForFavorite(eventID))
        openEditor(savedID)
        XCTAssertTrue(waitForValue(title, equals: generatedTitle))
        XCTAssertFalse(app.buttons["editor.title.automatic"].exists)
        XCTAssertEqual(note.value as? String, "Заметка после смены названия")
        revealInEditor(task, fullyInViewport: true)
        XCTAssertEqual(task.value as? String, "Не потерять эту подзадачу")
        app.buttons["editor.cancel"].click()
    }

    private func assertNativeTitleValue(
        _ title: XCUIElement, expected: String, context: String,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let appended = waitForValue(title, equals: expected)
        let actual = title.value as? String
        if !appended {
            let scalars = actual?.unicodeScalars.map { $0.value }
            let mode = app.staticTexts["editor.title.mode"]
            let automatic = app.buttons["editor.title.automatic"]
            let diagnostic = "Native title value failed (\(context)): expected=\(expected) actual=\(String(describing: actual)) "
                + "unicodeScalars=\(String(describing: scalars)) "
                + "mode=\(mode.exists ? String(describing: mode.value) : "missing") "
                + "automaticActionExists=\(automatic.exists)\n"
                + "Title attributes (including keyboard focus):\n\(title.debugDescription)\n"
                + "Application hierarchy:\n\(app.debugDescription)"
            print(diagnostic)
            let details = XCTAttachment(string: diagnostic)
            details.name = "Native title value and focus — \(context)"
            details.lifetime = .keepAlways
            add(details)
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = "Native title value failure — \(context)"
            screenshot.lifetime = .keepAlways
            add(screenshot)
        }
        XCTAssertTrue(appended, "Expected \(expected) after \(context); actual=\(String(describing: actual))", file: file, line: line)
    }

    private func currentLayoutUndoKey() throws -> String {
        try currentLayoutShortcutKey("z")
    }

    private func currentInputSourceIdentifier() throws -> String {
        let source = try XCTUnwrap(TISCopyCurrentKeyboardInputSource()?.takeRetainedValue())
        let raw = try XCTUnwrap(TISGetInputSourceProperty(source, kTISPropertyInputSourceID))
        return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
    }

    private func selectInputSource(_ accepts: @escaping (String) -> Bool) throws {
        if accepts(try currentInputSourceIdentifier()) { return }
        let filter = [kTISPropertyInputSourceIsEnabled: true, kTISPropertyInputSourceIsSelectCapable: true] as CFDictionary
        let enabled = try XCTUnwrap(TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource])
        let source = try XCTUnwrap(enabled.first {
            guard let raw = TISGetInputSourceProperty($0, kTISPropertyInputSourceID) else { return false }
            return accepts(Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String)
        }, "The required keyboard layout must already be enabled")
        XCTAssertEqual(TISSelectInputSource(source), noErr, "Select an existing macOS input source for the test")
        let selected = NSPredicate { _, _ in (try? self.currentInputSourceIdentifier()).map(accepts) == true }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: selected, object: nil)], timeout: 3),
                       .completed, "Verify the active macOS input source after selection")
    }

    private func beginNativePathTyping() throws {
        let current = try currentInputSourceIdentifier()
        let latinLayouts = ["com.apple.keylayout.ABC", "com.apple.keylayout.US"]
        guard !latinLayouts.contains(current) else { return }
        originalPathInputSource = current
        try selectInputSource { latinLayouts.contains($0) }
    }

    private func restorePathInputSourceIfNeeded() throws {
        guard let originalPathInputSource else { return }
        try selectInputSource { $0 == originalPathInputSource }
        self.originalPathInputSource = nil
    }

    private func recordKeyboardInputSources(phase: String) {
        func identifier(_ source: TISInputSource?) -> String {
            guard let source, let value = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else {
                return "unavailable"
            }
            return Unmanaged<CFString>.fromOpaque(value).takeUnretainedValue() as String
        }
        let current = identifier(TISCopyCurrentKeyboardInputSource()?.takeRetainedValue())
        let layout = identifier(TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue())
        let ascii = identifier(TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue())
        let observation = "phase=\(phase) active=\(current) layout=\(layout) ascii=\(ascii)"
        print("Native keyboard source: \(observation)")
        let attachment = XCTAttachment(string: observation)
        attachment.name = "Native keyboard source — \(phase)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func waitForInputSourceHUDToDisappear() {
        // A normal active editor has no dialogs. Observe the transient system InputSource HUD
        // without clicking it or sending Escape, which could instead cancel the editor.
        let dialog = app.dialogs.firstMatch
        if dialog.exists {
            let window = app.windows.firstMatch
            let details = window.exists ? window.debugDescription : "An input dialog is present without an AX editor window."
            let observation = XCTAttachment(string: details)
            observation.name = "Native editor before input-source HUD settles"
            observation.lifetime = .keepAlways
            add(observation)
        }
        XCTAssertTrue(waitForAbsence(dialog),
                      "The transient system InputSource dialog must disappear before editor interaction")
    }

    private func currentLayoutShortcutKey(_ asciiKey: String) throws -> String {
        func data(for source: TISInputSource) throws -> CFData {
            let pointer = try XCTUnwrap(TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData),
                                       "The keyboard layout must expose Unicode translation data for native shortcuts")
            return Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue()
        }
        func character(for code: UInt16, layoutData: CFData) -> String? {
            guard let bytes = CFDataGetBytePtr(layoutData) else { return nil }
            let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
            var deadKeys: UInt32 = 0
            var length = 0
            var characters = [UniChar](repeating: 0, count: 8)
            let status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), 0, UInt32(LMGetKbdType()),
                                        OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeys,
                                        characters.count, &length, &characters)
            guard status == noErr, length > 0 else { return nil }
            return String(utf16CodeUnits: characters, count: length)
        }
        let current = try XCTUnwrap(TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue())
        let currentData = try data(for: current)
        if (0..<128).contains(where: { character(for: UInt16($0), layoutData: currentData) == asciiKey }) {
            return asciiKey
        }
        let ascii = try XCTUnwrap(TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue())
        let asciiData = try data(for: ascii)
        let code = try XCTUnwrap((0..<128).first { character(for: UInt16($0), layoutData: asciiData) == asciiKey },
                                "The ASCII keyboard layout must supply the native shortcut key")
        let mapped = try XCTUnwrap(character(for: UInt16(code), layoutData: currentData),
                                  "The active keyboard layout must translate the native shortcut key")
        XCTAssertEqual(mapped.count, 1, "XCUI needs one current-layout character for the shortcut key")
        print("Native shortcut current-layout key=\(mapped), ASCII \(asciiKey) virtualKey=\(code)")
        return mapped
    }

    private func activateAutomaticTitle() {
        let automatic = app.buttons["editor.title.automatic"]
        XCTAssertTrue(automatic.waitForExistence(timeout: 3))
        revealInEditor(automatic, fullyInViewport: true)
        automatic.click()
        XCTAssertTrue(waitForAbsence(automatic), "Explicit reset must immediately switch the draft into date mode")
    }

    private func openNewEditor() {
        let add = app.buttons["event.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 3))
        add.click()
        XCTAssertTrue(app.textFields["editor.title"].waitForExistence(timeout: 3))
    }

    private func appendThroughKeyboard(_ field: XCUIElement, text: String, expecting value: String) {
        revealInEditor(field, fullyInViewport: true)
        field.click()
        field.typeKey(.rightArrow, modifierFlags: .command)
        app.typeText(text)
        XCTAssertTrue(waitForValue(field, equals: value), "Keyboard input must reach the selected editor field")
    }

    private func addEditorSubtask() throws -> String {
        let prefix = "editor.subtask."
        let query = app.textFields.matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix))
        let previous = Set(query.allElementsBoundByIndex.map(\.identifier))
        let add = app.buttons["editor.subtask.add"]
        revealInEditor(add, fullyInViewport: true)
        add.click()
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            Set(query.allElementsBoundByIndex.map(\.identifier)).subtracting(previous).count == 1
        }, object: nil)
        let result = XCTWaiter.wait(for: [expectation], timeout: 3)
        if result != .completed {
            print("Subtask Add failed to expose exactly one new text field. Initial IDs=\(previous.sorted())")
            let fresh = app.textFields.matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix))
            print("Fresh text field IDs=\(fresh.allElementsBoundByIndex.map(\.identifier))")
            for (name, element) in [("Add", add), ("Scroll", app.scrollViews["editor.scroll"]),
                                    ("Save", app.buttons["editor.save"])] {
                if element.exists {
                    print("\(name): frame=\(element.frame), hittable=\(element.isHittable), enabled=\(element.isEnabled)")
                } else {
                    print("\(name): absent")
                }
            }
            print("Subtask Add accessibility hierarchy:\n\(String(app.debugDescription.prefix(20_000)))")
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = "Subtask Add failure"
            screenshot.lifetime = .keepAlways
            self.add(screenshot)
        }
        XCTAssertEqual(result, .completed)
        return try XCTUnwrap(Set(query.allElementsBoundByIndex.map(\.identifier)).subtracting(previous).first)
    }

    func testDeleteConfirmationCancelAndConfirm() throws {
        let before = try Data(contentsOf: dataURL)
        app.launch()
        openEditor()
        let title = app.textFields["editor.title"]
        let trash = app.buttons["event.delete"]
        let confirm = app.buttons["event.delete.confirm"]
        let heading = app.staticTexts["event.delete.title"]
        replace(title, with: "707")
        XCTAssertFalse(confirm.exists)
        XCTAssertFalse(heading.exists)
        trash.click()
        XCTAssertTrue(app.buttons["event.delete.cancel"].waitForExistence(timeout: 2))
        XCTAssertEqual(heading.label, "Удалить событие «XCUITest Event»?")
        assertSpaceCancelsDeletion(confirm)
        XCTAssertEqual(title.value as? String, "707")
        XCTAssertEqual(try Data(contentsOf: dataURL), before)
        app.typeKey(.space, modifierFlags: [])
        XCTAssertTrue(confirm.waitForExistence(timeout: 3), "Cancel should return keyboard focus to the trash button")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(waitForAbsence(confirm))
        XCTAssertEqual(title.value as? String, "707")
        trash.click()
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        XCTAssertTrue(confirm.isHittable)
        confirm.click()
        XCTAssertTrue(app.buttons["event.empty.today"].waitForExistence(timeout: 3))
        XCTAssertFalse(title.exists)
        XCTAssertTrue(try persistedItems().isEmpty)
    }

    private var allControlsNavigation: Bool {
        UserDefaults.standard.integer(forKey: "AppleKeyboardUIMode") & 2 != 0
    }

    private var keyboardFocus: [Substring] {
        app.debugDescription.split(separator: "\n").filter { $0.contains("Keyboard Focused") }
    }

    private func launchDesktopWithRecord() throws -> XCUIElement {
        let record: [String: Any] = [
            "id": "41000000-0000-0000-0000-000000000001", "title": "Tab Record", "note": "Test",
            "subtasks": [], "attachments": [], "links": []
        ]
        try JSONSerialization.data(withJSONObject: [record]).write(to: recordsURL, options: .atomic)
        try configureDesktopPreview()
        app.launch()
        let desktop = app.windows["desktop.window"]
        XCTAssertTrue(desktop.textFields["desktop.search"].waitForExistence(timeout: 5))
        return desktop
    }

    func testDesktopSearchTabSkipsDetailTrash() throws {
        try XCTSkipIf(allControlsNavigation, "All-controls keyboard navigation includes action buttons")
        let desktop = try launchDesktopWithRecord()
        let search = desktop.textFields["desktop.search"]
        for section in ["События", "Записи"] {
            if section == "Записи" { desktop.radioButtons[section].click() }
            let label = section == "События" ? "Удалить событие: XCUITest Event" : "Удалить запись: Tab Record"
            XCTAssertTrue(desktop.buttons[label].waitForExistence(timeout: 3))
            XCTAssertFalse(keyboardFocus.contains { $0.contains(label) })
            search.click()
            for modifiers: XCUIElement.KeyModifierFlags in [[], [], .shift, .shift] {
                app.typeKey(.tab, modifierFlags: modifiers)
                let focused = keyboardFocus
                XCTAssertFalse(focused.contains { $0.contains(label) }, "Tab reached the trash button in \(section)")
                XCTAssertTrue(focused.contains { $0.contains("desktop.search") }, "Focus in \(section): \(focused)")
            }
        }
    }

    func testDesktopRecordEditorTabFromTitleToDescription() throws {
        try XCTSkipIf(allControlsNavigation, "All-controls keyboard navigation includes action buttons")
        let desktop = try launchDesktopWithRecord()
        let recordsBefore = try Data(contentsOf: recordsURL)
        desktop.radioButtons["Записи"].click()
        let edit = desktop.buttons["Редактировать запись"]
        XCTAssertTrue(edit.waitForExistence(timeout: 3))
        edit.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        let title = app.textFields["editor.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        title.click()
        app.typeKey(.tab, modifierFlags: [])
        XCTAssertTrue(keyboardFocus.contains { $0.contains("editor.note") })
        app.buttons["editor.cancel"].click()
        XCTAssertTrue(waitForAbsence(title))
        XCTAssertEqual(try Data(contentsOf: recordsURL), recordsBefore)
    }

    func testMoneySearchBackTabSkipsOperationTrash() throws {
        try XCTSkipIf(allControlsNavigation, "All-controls keyboard navigation includes action buttons")
        let operationID = "74000000-0000-0000-0000-000000000001"
        try writeMoneyFixture(id: operationID, note: "Tab fixture", amount: 12500)
        let moneyBefore = try Data(contentsOf: moneyURL)
        try configureDesktopPreview()
        let desktop = launchDesktopMoney()
        let search = desktop.textFields["desktop.money.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 3))
        XCTAssertTrue(desktop.buttons["desktop.money.delete.\(operationID)"].waitForExistence(timeout: 3))
        search.click()
        app.typeKey(.tab, modifierFlags: .shift)
        let previous = keyboardFocus
        XCTAssertTrue(previous.contains { $0.contains("desktop.money.day.picker") }, "Shift-Tab reached \(previous)")
        for prefix in ["desktop", "panel"] {
            if prefix == "panel" { desktop.buttons["desktop.panel"].click() }
            let trash = app.buttons["\(prefix).money.delete.\(operationID)"]
            XCTAssertTrue(trash.waitForExistence(timeout: 3))
            trash.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
            let confirm = app.buttons["\(prefix).money.deletion.confirm"]
            XCTAssertTrue(confirm.waitForExistence(timeout: 3))
            assertSpaceCancelsDeletion(confirm)
            XCTAssertFalse(keyboardFocus.contains { $0.contains("\(prefix).money.delete.") })
        }
        XCTAssertEqual(try Data(contentsOf: moneyURL), moneyBefore)
    }

    func testDesktopDeletionConfirmKeyboardFocusAndEscape() throws {
        let desktop = try launchDesktopWithRecord()
        let before = try Data(contentsOf: dataURL)
        let recordsBefore = try Data(contentsOf: recordsURL)
        checkDesktopDeletionFocus(desktop, name: "XCUITest Event", action: "Удалить событие")
        desktop.radioButtons["Записи"].click()
        checkDesktopDeletionFocus(desktop, name: "Tab Record", action: "Удалить запись")
        XCTAssertEqual(try Data(contentsOf: dataURL), before)
        XCTAssertEqual(try Data(contentsOf: recordsURL), recordsBefore)
    }

    private func checkDesktopDeletionFocus(_ desktop: XCUIElement, name: String, action: String) {
        let label = "\(action): \(name)"
        let trash = desktop.buttons[label]
        let confirm = desktop.buttons[action]
        let heading = desktop.staticTexts["\(action) «\(name)»?"]
        let search = desktop.textFields["desktop.search"]
        let center = CGVector(dx: 0.5, dy: 0.5)
        XCTAssertTrue(trash.waitForExistence(timeout: 3))
        XCTAssertFalse(confirm.exists)
        XCTAssertFalse(heading.exists)
        trash.coordinate(withNormalizedOffset: center).click()
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        XCTAssertTrue(heading.exists)
        let focused = keyboardFocus
        XCTAssertTrue(focused.contains { $0.contains("Не удалять") }, "Expected safe focus, got \(focused)")
        assertSpaceCancelsDeletion(confirm)
        if allControlsNavigation {
            app.typeKey(.space, modifierFlags: [])
        } else {
            XCTAssertFalse(keyboardFocus.contains { $0.contains(label) })
            app.typeKey(.tab, modifierFlags: [])
            XCTAssertTrue(keyboardFocus.contains { $0.contains("desktop.search") })
            trash.coordinate(withNormalizedOffset: center).click()
        }
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        search.click()
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(waitForAbsence(confirm), "Escape should cancel from the focused desktop search field")
        if !allControlsNavigation {
            XCTAssertTrue(keyboardFocus.contains { $0.contains("desktop.search") })
        }
    }

    private func assertSpaceCancelsDeletion(_ confirmation: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let focus = app.debugDescription.split(separator: "\n")
            .filter { $0.contains("Keyboard Focused") }
            .map { $0.trimmingCharacters(in: .whitespaces) }
        app.typeKey(.space, modifierFlags: [])
        XCTAssertTrue(waitForAbsence(confirmation),
                       "Space did not activate the safe action. Keyboard focus before Space: \(focus)", file: file, line: line)
    }

    func testRetentionCheckboxCancelSaveAndReopen() throws {
        let original = try Data(contentsOf: dataURL)
        app.launch()
        openEditor()
        let keep = app.checkBoxes["editor.keep"]
        XCTAssertTrue(keep.waitForExistence(timeout: 3))
        revealInEditor(keep, fullyInViewport: true)
        XCTAssertEqual(keep.value as? String, "0", "Legacy events must start without retention")
        XCTAssertLessThan(app.checkBoxes["editor.weather"].frame.minY, app.checkBoxes["editor.primary"].frame.minY)
        XCTAssertLessThan(app.checkBoxes["editor.primary"].frame.minY, keep.frame.minY)
        keep.click()
        XCTAssertEqual(keep.value as? String, "1")
        app.buttons["editor.cancel"].click()
        XCTAssertTrue(app.buttons["event.edit.\(eventID)"].waitForExistence(timeout: 3))
        XCTAssertEqual(try Data(contentsOf: dataURL), original, "Cancel must not persist the new option")

        openEditor()
        revealInEditor(keep, fullyInViewport: true)
        XCTAssertEqual(keep.value as? String, "0")
        keep.click()
        app.buttons["editor.save"].click()
        XCTAssertTrue(app.buttons["event.edit.\(eventID)"].waitForExistence(timeout: 3))
        let saved = try XCTUnwrap(try persistedItems().first)
        XCTAssertEqual(saved["keepsAfterDate"] as? Bool, true)
        XCTAssertEqual(saved["title"] as? String, "XCUITest Event")
        XCTAssertTrue(waitForFavorite(eventID), "Retention must not change the favorite")

        app.terminate()
        app.launch()
        openEditor()
        revealInEditor(keep, fullyInViewport: true)
        XCTAssertEqual(keep.value as? String, "1", "The checkbox must survive a fresh application load")
        keep.click()
        app.buttons["editor.save"].click()
        XCTAssertTrue(app.buttons["event.edit.\(eventID)"].waitForExistence(timeout: 3))
        XCTAssertNil(try persistedItems().first?["keepsAfterDate"], "Disabling future retention must keep the event")
        XCTAssertTrue(waitForFavorite(eventID))
    }

    func testPastRetentionUncheckConfirmsDeletionAndPreservesFilesOnCancel() throws {
        let files = try writeQuickPreviewFixture()
        var items = try persistedItems()
        items[0]["date"] = ["year": 2001, "month": 1, "day": 2]
        items[0]["keepsAfterDate"] = true
        try writeItems(items, primaryID: eventID)
        let original = try Data(contentsOf: dataURL)
        app.launch()
        openEditor()
        let title = app.textFields["editor.title"]
        replace(title, with: "Черновик сохранённого события")
        let keep = app.checkBoxes["editor.keep"]
        revealInEditor(keep, fullyInViewport: true)
        XCTAssertTrue(waitForCheckboxValue(keep, equals: "1"))
        keep.click()
        XCTAssertTrue(app.buttons["editor.save"].isEnabled)
        app.buttons["editor.save"].click()
        let explanation = app.staticTexts["event.delete.explanation"]
        XCTAssertTrue(explanation.waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["event.delete.cancel"].isHittable)
        XCTAssertEqual(try Data(contentsOf: dataURL), original, "Requesting confirmation must not delete or save")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(waitForAbsence(explanation))
        XCTAssertEqual(title.value as? String, "Черновик сохранённого события")
        revealInEditor(keep, fullyInViewport: true)
        XCTAssertTrue(waitForCheckboxValue(keep, equals: "1"), "Cancel must restore retention and keep the rest of the draft")
        XCTAssertEqual(try Data(contentsOf: dataURL), original)
        for file in files {
            XCTAssertEqual(try Data(contentsOf: file.copy), file.bytes)
            XCTAssertEqual(try Data(contentsOf: file.source), file.bytes)
        }

        keep.click()
        app.buttons["editor.save"].click()
        XCTAssertTrue(app.buttons["event.delete.confirm"].waitForExistence(timeout: 3))
        app.buttons["event.delete.confirm"].click()
        XCTAssertTrue(app.buttons["event.empty.today"].waitForExistence(timeout: 3))
        XCTAssertTrue(try persistedItems().isEmpty)
        for file in files {
            XCTAssertTrue(waitForAttachmentFile(file.copy, exists: false), "Confirmed deletion must clean the owned copy")
            XCTAssertEqual(try Data(contentsOf: file.source), file.bytes, "Original files must remain unchanged")
        }
    }

    func testDesktopEditorHidesBackgroundCardsWithStableStyle() throws {
        let originalBytes = try Data(contentsOf: dataURL)
        app.launch()
        let openDesktop = app.buttons["desktop.open"]
        XCTAssertTrue(openDesktop.waitForExistence(timeout: 3))
        openDesktop.click()
        let main = app.windows["desktop.window"]
        XCTAssertTrue(main.waitForExistence(timeout: 3))
        let card = app.buttons["desktop.event.\(eventID)"]
        XCTAssertTrue(card.waitForExistence(timeout: 3), "Whole-application AX must expose the baseline desktop card")
        let selectedDetail = main.descendants(matching: .any).matching(identifier: "desktop.detail.\(eventID)").firstMatch
        XCTAssertTrue(selectedDetail.waitForExistence(timeout: 3))
        let edit = main.buttons.matching(NSPredicate(format: "label == %@", "Редактировать событие")).firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 3))
        XCTAssertTrue(edit.isHittable)
        edit.click()
        let title = app.textFields["editor.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        XCTAssertEqual(title.value as? String, "XCUITest Event")
        XCTAssertTrue(waitForAbsence(card), "The whole-application AX query must hide background cards while the editor is active")
        let modalAX = XCTAttachment(string: app.debugDescription)
        modalAX.name = "Whole-application AX during ordinary desktop editing"
        modalAX.lifetime = .keepAlways
        add(modalAX)
        let cancel = app.buttons["editor.cancel"]
        XCTAssertTrue(cancel.isHittable)
        cancel.click()
        XCTAssertTrue(waitForAbsence(title))
        XCTAssertTrue(card.waitForExistence(timeout: 3))
        XCTAssertTrue(selectedDetail.waitForExistence(timeout: 3), "Cancel must restore the same selected event")
        XCTAssertEqual(try Data(contentsOf: dataURL), originalBytes)
    }

    func testMiniEventActionMenuUsesFullSlot() throws {
        let ordinaryID = "44444444-4444-4444-8444-444444444444"
        var events = try persistedItems()
        events.append([
            "id": ordinaryID, "title": "Ordinary event", "date": ["year": 2099, "month": 12, "day": 31],
            "emoji": "", "subtasks": []
        ])
        try writeItems(events, primaryID: eventID)
        let unchanged = try Data(contentsOf: dataURL)
        try Data().write(to: testHome.appendingPathComponent(".countdown-visual-preview-environment"))
        app.launchArguments = ["--visual-preview", "-CountdownLaunchLanguage", "ru", "-AppleLanguages", "(ru)"]
        app.launch()
        let panel = app.windows["main.panel"]
        let export = app.menuItems["Сохранить в PDF…"]
        let duplicate = app.menuItems["Создать копию…"]
        if !panel.waitForExistence(timeout: 4) {
            let status = app.statusItems["Countdown Manager"]
            XCTAssertTrue(status.isHittable)
            status.click()
        }
        XCTAssertTrue(panel.waitForExistence(timeout: 4))

        for id in [ordinaryID, eventID] {
            let edit = panel.buttons["event.edit.\(id)"]
            XCTAssertTrue(edit.waitForExistence(timeout: 4))
            // The menu's own AX frame can be smaller than the slot offered by the card.
            let slot = edit.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0))
            let target = CGRect(origin: .zero, size: edit.frame.size)
            let corners = target.insetBy(dx: 3, dy: 3)
            let points = [CGVector(dx: corners.minX, dy: corners.minY), CGVector(dx: corners.maxX, dy: corners.minY),
                          CGVector(dx: corners.minX, dy: corners.maxY), CGVector(dx: corners.maxX, dy: corners.maxY),
                          CGVector(dx: target.midX, dy: target.midY)]
            for offset in points {
                slot.withOffset(offset).click()
                XCTAssertTrue(export.waitForExistence(timeout: 2), "Menu did not open at \(offset) for \(id)")
                XCTAssertTrue(duplicate.exists)
                app.typeKey(.escape, modifierFlags: [])
                XCTAssertTrue(waitForAbsence(export))
            }
            slot.withOffset(CGVector(dx: target.maxX + 2, dy: target.midY)).click()
            XCTAssertFalse(export.exists, "Click past the menu slot opened the menu")
            XCTAssertFalse(panel.textFields["editor.title"].exists)
        }

        let pencil = panel.buttons["event.edit.\(ordinaryID)"]
        pencil.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        XCTAssertTrue(panel.textFields["editor.title"].waitForExistence(timeout: 3))
        XCTAssertFalse(export.exists)
        panel.buttons["editor.cancel"].click()
        XCTAssertEqual(try Data(contentsOf: dataURL), unchanged)
    }

    func testEventPDFNativeMenuAndSave() throws {
        let ordinaryID = "44444444-4444-4444-8444-444444444444"
        var events = try persistedItems()
        events.append([
            "id": ordinaryID, "title": "Ordinary PDF event", "note": "Ordinary PDF note",
            "date": ["year": 2099, "month": 12, "day": 31], "emoji": "", "subtasks": []
        ])
        try writeItems(events, primaryID: nil)
        try Data().write(to: testHome.appendingPathComponent(".countdown-visual-preview-environment"))
        app.launchArguments = ["--visual-preview", "-CountdownLaunchLanguage", "ru", "-AppleLanguages", "(ru)"]
        app.launch()

        let mini = app.windows["main.panel"]
        XCTAssertTrue(mini.waitForExistence(timeout: 4))
        let status = app.statusItems["Countdown Manager"]
        try XCTSkipUnless(status.isHittable, "The isolated app's status item must be visible")
        status.click()
        XCTAssertTrue(waitForAbsence(mini))
        status.click()
        XCTAssertTrue(mini.waitForExistence(timeout: 4))

        let ordinaryMenu = app.menuButtons["event.actions.\(ordinaryID)"]
        XCTAssertTrue(ordinaryMenu.waitForExistence(timeout: 4))
        let center = CGVector(dx: 0.5, dy: 0.5)
        ordinaryMenu.coordinate(withNormalizedOffset: center).click()
        let export = app.menuItems["Сохранить в PDF…"]
        XCTAssertTrue(export.waitForExistence(timeout: 3))
        XCTAssertTrue(app.menuItems["Создать копию…"].exists)
        export.click()
        cancelEventPDF(in: mini, expectedName: "2099-12-31 — Ordinary PDF event")
        XCTAssertTrue(ordinaryMenu.exists)
        ordinaryMenu.coordinate(withNormalizedOffset: center).click()
        app.menuItems["Создать копию…"].click()
        let title = mini.textFields["editor.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        XCTAssertEqual(title.value as? String, "Ordinary PDF event")
        mini.buttons["editor.cancel"].click()
        XCTAssertTrue(waitForAbsence(title))

        mini.buttons["event.primary.\(eventID)"].coordinate(withNormalizedOffset: center).click()
        let favoriteMenu = app.menuButtons["event.actions.\(eventID)"]
        XCTAssertTrue(favoriteMenu.waitForExistence(timeout: 4))
        let canExport = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in favoriteMenu.isEnabled }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [canExport], timeout: 4), .completed)
        let savedEvents = try Data(contentsOf: dataURL)
        favoriteMenu.coordinate(withNormalizedOffset: center).click()
        export.click()
        cancelEventPDF(in: mini, expectedName: "2099-12-31 — XCUITest Event")
        favoriteMenu.coordinate(withNormalizedOffset: center).click()
        export.click()
        let renamed = try saveEventPDF(in: mini, filename: "731")
        XCTAssertTrue(renamed.contains("XCUITest Event") && renamed.contains("Isolated fixture"))

        mini.buttons["desktop.open"].coordinate(withNormalizedOffset: center).click()
        let desktop = app.windows["desktop.window"]
        let desktopExport = desktop.buttons["Сохранить в PDF…"]
        XCTAssertTrue(desktopExport.waitForExistence(timeout: 4))
        desktopExport.coordinate(withNormalizedOffset: center).click()
        cancelEventPDF(in: desktop, expectedName: "2099-12-31 — XCUITest Event")
        XCTAssertTrue(desktopExport.exists)
        desktopExport.coordinate(withNormalizedOffset: center).click()
        let text = try saveEventPDF(in: desktop)
        XCTAssertTrue(text.contains("XCUITest Event") && text.contains("Isolated fixture"))
        XCTAssertTrue(text.contains("Active fixture subtask") && text.contains("Completed fixture subtask"))
        XCTAssertEqual(try Data(contentsOf: dataURL), savedEvents)
    }

    private func saveEventPDF(in host: XCUIElement, filename: String? = nil) throws -> String {
        let sheet = host.sheets["save-panel"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 4))
        let name = sheet.textFields["saveAsNameTextField"]
        if let filename {
            name.click()
            name.typeKey(try currentLayoutShortcutKey("a"), modifierFlags: .command)
            name.typeText(filename)
            XCTAssertEqual(name.value as? String, filename)
        }
        name.click()
        try beginNativePathTyping()
        app.typeKey(try currentLayoutShortcutKey("g"), modifierFlags: [.command, .shift])
        let folderSheet = app.sheets["GoToWindow"]
        let folder = folderSheet.textFields["PathTextField"]
        XCTAssertTrue(folder.waitForExistence(timeout: 3))
        folder.click()
        folder.typeKey(try currentLayoutShortcutKey("a"), modifierFlags: .command)
        folder.typeKey(.delete, modifierFlags: [])
        folder.typeText(testHome.path)
        XCTAssertEqual(folder.value as? String, testHome.path)
        folder.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(waitForAbsence(folderSheet))
        try restorePathInputSourceIfNeeded()
        sheet.buttons["OKButton"].click()
        XCTAssertTrue(waitForAbsence(sheet))
        let destination = testHome.appendingPathComponent((filename ?? "2099-12-31 — XCUITest Event") + ".pdf")
        let written = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            FileManager.default.fileExists(atPath: destination.path)
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [written], timeout: 5), .completed)
        return try XCTUnwrap(PDFDocument(url: destination)?.string)
    }

    private func cancelEventPDF(in host: XCUIElement, expectedName: String) {
        let sheet = host.sheets["save-panel"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 4), "The export chooser must belong to the invoking window")
        let name = sheet.textFields["saveAsNameTextField"]
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        XCTAssertTrue([expectedName, expectedName + ".pdf"].contains(name.value as? String ?? ""))
        sheet.buttons["CancelButton"].click()
        XCTAssertTrue(waitForAbsence(sheet))
        XCTAssertTrue(host.exists, "Cancel must leave the invoking window visible")
    }

    func testDesktopWeekCreationNativeMenuCancelSaveAndRepeat() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        let today = calendar.startOfDay(for: Date())
        let weekday = calendar.component(.weekday, from: today)
        let reviewedCount = weekday == 1 ? 7 : 8 - weekday
        let dates = try (1...reviewedCount).map { offset in
            try XCTUnwrap(calendar.date(byAdding: .day, value: offset, to: today))
        }
        let ordinaryID = "44444444-4444-4444-4444-444444444444"
        var baseline = try persistedItems()
        baseline.append([
            "id": ordinaryID, "title": "Ordinary on week date", "note": "Preserve ordinary event",
            "date": try weekDateFields(XCTUnwrap(dates.first), calendar: calendar),
            "emoji": "", "subtasks": [["id": "55555555-5555-4555-8555-555555555555",
                                        "text": "Preserve the existing checklist", "isCompleted": true]], "isDay": false
        ])
        try writeItems(baseline, primaryID: eventID)
        let originalBytes = try Data(contentsOf: dataURL)
        let command = weekday == 1 ? "На следующую неделю…" : "До конца недели…"
        let missingDates = Array(dates.dropFirst())
        let expectedCount = missingDates.count
        let noun = expectedCount == 1 ? "день" : ((2...4).contains(expectedCount) ? "дня" : "дней")
        app.launch()
        let openDesktop = app.buttons["desktop.open"]
        XCTAssertTrue(openDesktop.waitForExistence(timeout: 3))
        openDesktop.click()
        let main = app.windows["desktop.window"]
        XCTAssertTrue(main.waitForExistence(timeout: 3))
        let menu = main.descendants(matching: .any).matching(identifier: "desktop.create-day").firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 3))
        XCTAssertTrue(menu.isHittable)
        menu.click()
        let weekItem = app.menuItems[command]
        XCTAssertTrue(weekItem.waitForExistence(timeout: 3), "The actual native menu must expose the week command")
        XCTAssertTrue(weekItem.isEnabled)
        attachDesktopMotionSnapshot("Native Create day menu with week command")
        weekItem.click()
        let sheet = main.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 3))
        XCTAssertEqual(sheet.frame.width, 430, accuracy: 2)
        XCTAssertEqual(sheet.frame.height, 560, accuracy: 2)
        let confirm = sheet.buttons["creation.week.confirm"]
        let cancel = sheet.buttons["creation.week.cancel"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        XCTAssertTrue(cancel.waitForExistence(timeout: 3))
        if expectedCount > 0 {
            XCTAssertTrue(confirm.isHittable, "The native confirmation must be reachable in the settled sheet")
        }
        XCTAssertTrue(cancel.isHittable, "The native cancellation must be reachable in the settled sheet")
        XCTAssertEqual(confirm.label, expectedCount == 0 ? "Нет новых дней" : "Создать \(expectedCount) \(noun)")
        XCTAssertEqual(confirm.isEnabled, expectedCount > 0, "Confirmation creates only days on unoccupied dates")
        let dateFormatter = DateFormatter()
        dateFormatter.calendar = calendar
        dateFormatter.timeZone = calendar.timeZone
        dateFormatter.locale = Locale(identifier: "ru_RU")
        dateFormatter.dateFormat = "d MMMM yyyy"
        let previewAccessibility = XCTAttachment(string: sheet.debugDescription)
        previewAccessibility.name = "Native week preview accessibility before date assertions"
        previewAccessibility.lifetime = .keepAlways
        add(previewAccessibility)
        for (index, date) in dates.enumerated() {
            let row = sheet.descendants(matching: .any).matching(identifier: "creation.week.row.\(index)").firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 3))
            let expectedDate = dateFormatter.string(from: date)
            let actualValue = row.value as? String
            let actualText = [row.label, actualValue ?? ""].filter { !$0.isEmpty }.joined(separator: "\n")
            if index == 0 {
                print("Week first-row AX: expectedDate=\(expectedDate.debugDescription) actualValue=\(actualValue.debugDescription) "
                      + "actualLabel=\(row.label.debugDescription)\n\(row.debugDescription)")
            }
            XCTAssertTrue(actualText.contains(expectedDate),
                          "Preview must show each actual civil date: expected=\(expectedDate.debugDescription) "
                          + "actualValue=\(actualValue.debugDescription) actualText=\(actualText.debugDescription)\n\(row.debugDescription)")
            XCTAssertTrue(actualText.contains(index == 0 ? "Уже есть" : "Будет создан"),
                          "An ordinary event on the first date must be marked as existing")
        }
        attachDesktopMotionSnapshot("Native week preview before explicit confirmation")
        XCTAssertTrue(cancel.isHittable)
        cancel.click()
        XCTAssertTrue(waitForAbsence(sheet))
        XCTAssertEqual(try Data(contentsOf: dataURL), originalBytes, "Cancel must leave the isolated durable bytes unchanged")
        guard !missingDates.isEmpty else {
            XCTAssertEqual(calendar.startOfDay(for: Date()), today)
            return
        }
        menu.click()
        XCTAssertTrue(weekItem.waitForExistence(timeout: 3))
        weekItem.click()
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        XCTAssertTrue(confirm.isHittable)
        XCTAssertTrue(cancel.isHittable)
        confirm.click()
        XCTAssertTrue(waitForAbsence(sheet), "A successful batch must close its native sheet")
        let saved = try persistedItems()
        XCTAssertEqual(saved.count, baseline.count + expectedCount)
        XCTAssertEqual(Set(saved.compactMap { $0["id"] as? String }).count, saved.count)
        for original in baseline {
            var expected = original
            expected["isDay"] = false
            let actual = try XCTUnwrap(saved.first { $0["id"] as? String == original["id"] as? String })
            XCTAssertEqual(NSDictionary(dictionary: actual), NSDictionary(dictionary: expected),
                           "Creating days must preserve ordinary events and their existing content")
        }
        let originalIDs = Set(baseline.compactMap { $0["id"] as? String })
        let created = saved.filter { !originalIDs.contains($0["id"] as? String ?? "") }
        let weekdayTitles = ["Воскресенье", "Понедельник", "Вторник", "Среда", "Четверг", "Пятница", "Суббота"]
        for (item, date) in zip(created, missingDates) {
            XCTAssertEqual(item["date"] as? [String: Int], try weekDateFields(date, calendar: calendar))
            XCTAssertEqual(item["title"] as? String, weekdayTitles[calendar.component(.weekday, from: date) - 1])
            XCTAssertEqual(item["isDay"] as? Bool, true)
            XCTAssertEqual(item["usesAutomaticTitle"] as? Bool, true)
            XCTAssertEqual(item["showsWeather"] as? Bool, true)
            XCTAssertFalse(item["keepsAfterDate"] as? Bool ?? false)
            XCTAssertEqual(item["emoji"] as? String, "")
            XCTAssertNil(item["note"])
            XCTAssertTrue((item["subtasks"] as? [[String: Any]] ?? []).isEmpty)
            XCTAssertTrue((item["attachments"] as? [[String: Any]] ?? []).isEmpty)
            XCTAssertTrue((item["links"] as? [[String: Any]] ?? []).isEmpty)
        }
        XCTAssertTrue(waitForFavorite(eventID), "Bulk creation must preserve the user's explicit favorite")
        let savedBytes = try Data(contentsOf: dataURL)
        menu.click()
        XCTAssertTrue(weekItem.waitForExistence(timeout: 3))
        weekItem.click()
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        XCTAssertEqual(confirm.label, "Нет новых дней")
        XCTAssertFalse(confirm.isEnabled, "Repeating the same native command must not create duplicate day cards")
        XCTAssertTrue(cancel.isHittable)
        cancel.click()
        XCTAssertTrue(waitForAbsence(sheet))
        XCTAssertEqual(try Data(contentsOf: dataURL), savedBytes)
        XCTAssertEqual(calendar.startOfDay(for: Date()), today,
                       "The live-clock external scenario must stay on one civil day; midnight is covered by controlled native checks")
    }

    private func weekDateFields(_ date: Date, calendar: Calendar) throws -> [String: Int] {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return ["year": try XCTUnwrap(components.year), "month": try XCTUnwrap(components.month),
                "day": try XCTUnwrap(components.day)]
    }

    func testLanguageMenuAppliesSelectionImmediately() throws {
        app.launchArguments = ["--visual-preview", "--desktop-preview", "-AppleLanguages", "(ru)"]
        try Data().write(to: testHome.appendingPathComponent(".countdown-visual-preview-environment"))
        var items = try persistedItems()
        items[0]["usesAutomaticTitle"] = true
        try writeItems(items, primaryID: nil)
        let original = try Data(contentsOf: dataURL)

        app.launch()
        let main = app.windows["desktop.window"]
        let desktopSettings = app.buttons["desktop.settings"]
        let card = app.buttons["desktop.event.\(eventID)"]
        let edit = main.buttons.matching(NSPredicate(format: "label == %@", "Редактировать событие")).firstMatch
        let picker = app.popUpButtons["settings.language"]
        XCTAssertTrue(card.waitForExistence(timeout: 3))
        card.click()
        XCTAssertTrue(waitForLabel(card, containing: "Thursday"))
        desktopSettings.click()
        let sheet = main.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Settings"].waitForExistence(timeout: 3))
        XCTAssertTrue(waitForValue(picker, equals: "English"))
        XCTAssertEqual(picker.label, "Language")

        chooseLanguage("Русский", in: picker)
        XCTAssertTrue(sheet.exists)
        XCTAssertTrue(sheet.staticTexts["Настройки"].waitForExistence(timeout: 3))
        XCTAssertEqual(picker.label, "Язык")
        let close = sheet.buttons.matching(NSPredicate(format: "label == %@", "Закрыть настройки")).firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 3))
        close.click()
        XCTAssertTrue(waitForAbsence(sheet))
        XCTAssertTrue(waitForLabel(card, containing: "Четверг"))
        XCTAssertTrue(card.isSelected)
        XCTAssertTrue(edit.waitForExistence(timeout: 3))

        app.buttons["desktop.panel"].click()
        let settings = app.buttons["settings.open"]
        XCTAssertTrue(settings.waitForExistence(timeout: 3))
        let start = app.buttons["timer.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 3))
        XCTAssertEqual(start.label, "Запустить таймер")
        start.click()
        let running = app.staticTexts["timer.running"]
        XCTAssertTrue(running.waitForExistence(timeout: 3))
        settings.click()
        XCTAssertTrue(app.staticTexts["Настройки"].waitForExistence(timeout: 3))
        XCTAssertTrue(waitForValue(picker, equals: "Русский"))

        chooseLanguage("English", in: picker)
        XCTAssertTrue(app.staticTexts["Settings"].waitForExistence(timeout: 3))
        XCTAssertEqual(picker.label, "Language")
        XCTAssertTrue(running.exists, "Switching language must retain the running timer")
        XCTAssertEqual(app.buttons["timer.delete"].label, "Remove Timer")
        XCTAssertTrue(app.buttons["Back"].exists)
        chooseLanguage("Русский", in: picker)
        XCTAssertTrue(app.staticTexts["Настройки"].waitForExistence(timeout: 3))
        XCTAssertEqual(try Data(contentsOf: dataURL), original)

        app.terminate()
        app.launch()
        XCTAssertTrue(desktopSettings.waitForExistence(timeout: 3))
        desktopSettings.click()
        XCTAssertTrue(app.staticTexts["Настройки"].waitForExistence(timeout: 3))
        XCTAssertTrue(waitForValue(picker, equals: "Русский"))
        XCTAssertEqual(picker.label, "Язык")
        XCTAssertEqual(try Data(contentsOf: dataURL), original)
    }

    private func chooseLanguage(_ language: String, in picker: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        picker.click()
        let item = app.menuItems[language]
        XCTAssertTrue(item.waitForExistence(timeout: 3), file: file, line: line)
        item.click()
        XCTAssertTrue(waitForValue(picker, equals: language), file: file, line: line)
    }

    func testWeatherCityMenuSupportsNativeSelection() throws {
        app.launch()
        app.buttons["settings.open"].click()
        let enabled = app.checkBoxes["settings.weather.enabled"]
        XCTAssertTrue(enabled.waitForExistence(timeout: 3))
        let picker = app.popUpButtons["settings.weather.location"]
        XCTAssertTrue(picker.waitForExistence(timeout: 3))
        XCTAssertFalse(picker.isEnabled)
        enabled.click()
        let available = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: picker)
        XCTAssertEqual(XCTWaiter.wait(for: [available], timeout: 3), .completed)
        picker.click()
        let cities = ["Автоматически", "Москва", "Санкт-Петербург", "Казань", "Грозный", "Нижний Новгород",
                      "Екатеринбург", "Новосибирск", "Самара", "Ростов-на-Дону", "Краснодар"]
        for city in cities {
            XCTAssertTrue(app.menuItems[city].waitForExistence(timeout: 3), "Native menu is missing \(city)")
        }
        app.menuItems["Москва"].click()
        XCTAssertTrue(waitForValue(picker, equals: "Москва"))
        enabled.click()
        XCTAssertFalse(picker.isEnabled)
        enabled.click()
        XCTAssertTrue(waitForValue(picker, equals: "Москва"))
    }

    func testDesktopChecklistGroupsIncompleteBeforeCompleted() throws {
        app.launch()
        let original = try XCTUnwrap(try persistedItems().first?["subtasks"] as? [[String: Any]])
        app.buttons["desktop.open"].click()
        let unfinished = app.checkBoxes["desktop.subtask.toggle.\(activeSubtaskID)"]
        let finished = app.checkBoxes["desktop.subtask.toggle.\(completedSubtaskID)"]
        XCTAssertTrue(unfinished.waitForExistence(timeout: 3))
        XCTAssertTrue(finished.waitForExistence(timeout: 3))
        XCTAssertLessThan(unfinished.frame.minY, finished.frame.minY)
        unfinished.click()
        XCTAssertTrue(waitForSubtaskCompletion(activeSubtaskID, equals: true))
        finished.click()
        XCTAssertTrue(waitForSubtaskCompletion(completedSubtaskID, equals: false))
        let regrouped = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            finished.frame.minY < unfinished.frame.minY
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [regrouped], timeout: 3), .completed)
        let saved = try XCTUnwrap(try persistedItems().first?["subtasks"] as? [[String: Any]])
        XCTAssertEqual(saved.compactMap { $0["id"] as? String }, original.compactMap { $0["id"] as? String })
        XCTAssertEqual(saved.first?["isCompleted"] as? Bool, true)
        XCTAssertEqual(saved.last?["isCompleted"] as? Bool, false)
    }

    func testDesktopDividerHoverAndDragAcrossSections() throws {
        try configureDesktopPreview()
        let desktop = launchDesktopMoney()
        let resizeCursor: NSCursor
        if #available(macOS 15, *) { resizeCursor = .columnResize }
        else { resizeCursor = .resizeLeftRight }
        let resizeImage = try XCTUnwrap(resizeCursor.image.tiffRepresentation)
        var plannerDividerX: CGFloat?

        for section in ["Записи", "Деньги", "События"] {
            desktop.radioButtons[section].click()
            let splitIdentifier = section == "Деньги" ? "desktop.money.split" : "desktop.planner.split"
            let splitter = desktop.splitGroups[splitIdentifier].splitters.firstMatch
            XCTAssertTrue(splitter.waitForExistence(timeout: 3), "Missing divider in \(section)")
            if section == "Деньги", let plannerDividerX {
                let frame = desktop.frame
                XCTAssertGreaterThan(abs(splitter.frame.midX - plannerDividerX), 12,
                                     "The fixture must have distinct planner and Money divider positions")
                let hiddenDivider = desktop.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(
                    dx: plannerDividerX - frame.minX, dy: splitter.frame.midY - frame.minY
                ))
                hiddenDivider.hover()
                assertSystemCursor(resizeImage, matches: false, section: section, coordinate: hiddenDivider)
            }

            // Start outside the divider on each side so the window server delivers both entries.
            for side in [-1.0, 1.0] {
                let mid = splitter.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                let outside = mid.withOffset(CGVector(dx: 18 * side, dy: 0))
                outside.hover()
                assertSystemCursor(resizeImage, matches: false, section: section, coordinate: outside)
                let inside = mid.withOffset(CGVector(dx: 5 * side, dy: 0))
                inside.hover()
                assertSystemCursor(resizeImage, matches: true, section: section, coordinate: inside)
                outside.hover()
                assertSystemCursor(resizeImage, matches: false, section: section, coordinate: outside)
            }

            let originalX = splitter.frame.midX
            let dragDistance = originalX > desktop.frame.midX ? -36.0 : 36.0
            let start = splitter.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .withOffset(CGVector(dx: 5, dy: 0))
            start.click(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: dragDistance, dy: 0)))
            let moved = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                abs(splitter.frame.midX - originalX) > 20
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [moved], timeout: 3), .completed,
                           "Dragging from the expanded hit band did not resize \(section)")
            if section == "Записи" { plannerDividerX = splitter.frame.midX }
        }
    }

    private func assertSystemCursor(_ image: Data, matches: Bool, section: String, coordinate: XCUICoordinate,
                                    file: StaticString = #filePath, line: UInt = #line) {
        let target = coordinate.screenPoint
        let cursorSettled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard let position = CGEvent(source: nil)?.location,
                  abs(position.x - target.x) <= 1, abs(position.y - target.y) <= 1,
                  let data = NSCursor.currentSystem?.image.tiffRepresentation else { return false }
            return (data == image) == matches
        }, object: nil)
        if XCTWaiter.wait(for: [cursorSettled], timeout: 2) != .completed {
            let actual = NSCursor.currentSystem
            XCTFail("Incorrect divider cursor in \(section) at target \(target) "
                    + "with system pointer \(CGEvent(source: nil)?.location ?? .zero), "
                    + "cursor size \(actual?.image.size ?? .zero), hotspot \(actual?.hotSpot ?? .zero)",
                    file: file, line: line)
        }
    }

    func testDesktopGridListTransitionRetainsSelectionAndSplit() throws {
        let identifiers = try writeDesktopMotionFixture()
        let original = try Data(contentsOf: dataURL)
        app.launch()
        app.buttons["desktop.open"].click()
        let first = app.buttons["desktop.event.\(identifiers[0])"]
        let second = app.buttons["desktop.event.\(identifiers[1])"]
        XCTAssertTrue(first.waitForExistence(timeout: 3))
        XCTAssertTrue(second.waitForExistence(timeout: 3))
        let detail = app.descendants(matching: .any).matching(identifier: "desktop.detail.\(identifiers[0])").firstMatch
        XCTAssertTrue(detail.waitForExistence(timeout: 3))
        let splitter = app.splitters.firstMatch
        XCTAssertTrue(splitter.exists)
        let origin = splitter.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        origin.press(forDuration: 0.1, thenDragTo: origin.withOffset(CGVector(dx: 55, dy: 0)))
        let inspectorX = detail.frame.minX
        let grid = app.radioButtons["Коллекция"]
        let list = app.radioButtons["Лента"]
        XCTAssertTrue(grid.exists)
        XCTAssertTrue(list.exists)
        XCTAssertTrue(waitForDesktopArrangement(first: first, second: second, grid: true))
        attachDesktopMotionSnapshot("Desktop grid before transition")

        list.click()
        XCTAssertTrue(waitForDesktopArrangement(first: first, second: second, grid: false))
        XCTAssertTrue(detail.exists)
        XCTAssertEqual(detail.frame.minX, inspectorX, accuracy: 2)
        attachDesktopMotionSnapshot("Desktop list after transition")
        grid.click()
        XCTAssertTrue(waitForDesktopArrangement(first: first, second: second, grid: true))
        XCTAssertTrue(detail.exists)
        XCTAssertEqual(detail.frame.minX, inspectorX, accuracy: 2)
        attachDesktopMotionSnapshot("Desktop grid after reverse transition")

        for _ in 0..<3 {
            list.click()
            grid.click()
        }
        list.click()
        XCTAssertTrue(waitForDesktopArrangement(first: first, second: second, grid: false))
        let ordered = identifiers.map { app.buttons["desktop.event.\($0)"] }
        for pair in zip(ordered, ordered.dropFirst()) {
            XCTAssertLessThan(pair.0.frame.minY, pair.1.frame.minY)
        }
        let november = app.staticTexts["desktop.month.25199"]
        let december = app.staticTexts["desktop.month.25200"]
        XCTAssertTrue(november.exists)
        XCTAssertTrue(december.exists)
        XCTAssertLessThan(november.frame.minY, december.frame.minY)
        let browser = app.scrollViews.containing(.button, identifier: "desktop.event.\(identifiers[0])").firstMatch
        XCTAssertTrue(browser.exists)
        let last = try XCTUnwrap(ordered.last)
        for _ in 0..<8 where !last.isHittable { browser.swipeUp() }
        XCTAssertTrue(last.isHittable)
        attachDesktopMotionSnapshot("Desktop final month at list end")
        XCTAssertTrue(detail.exists)
        XCTAssertEqual(detail.frame.minX, inspectorX, accuracy: 2)
        XCTAssertEqual(try Data(contentsOf: dataURL), original)
    }

    func testDesktopChecklistMiddleRowReordersAndReturnsWithoutChangingIdentities() throws {
        var items = try persistedItems()
        let identifiers = (1...8).map { "55555555-5555-5555-5555-" + String(format: "%012d", $0) }
        let labels = ["Подготовить документы", "Проверить маршрут",
                      "Собрать вещи и проверить необходимое снаряжение",
                      "Зарядить устройства", "Проверить время встречи",
                      "Купить билеты", "Подтвердить бронь", "Сохранить адрес"]
        let tasks: [[String: Any]] = identifiers.enumerated().map { index, identifier in
            ["id": identifier, "text": labels[index], "isCompleted": index >= 5]
        }
        items[0]["subtasks"] = tasks
        try writeItems(items, primaryID: eventID)
        app.launch()
        app.buttons["desktop.open"].click()
        let target = app.checkBoxes.matching(NSPredicate(format: "label == %@", labels[2])).firstMatch
        let following = app.checkBoxes.matching(NSPredicate(format: "label == %@", labels[3])).firstMatch
        let lastActive = app.checkBoxes.matching(NSPredicate(format: "label == %@", labels[4])).firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 3))
        XCTAssertTrue(following.exists)
        XCTAssertLessThan(target.frame.maxY, following.frame.minY)
        attachDesktopMotionSnapshot("Checklist eight rows before completion")
        target.click()
        XCTAssertTrue(waitForSubtaskCompletion(identifiers[2], equals: true))
        let completedPosition = NSPredicate { _, _ in target.frame.minY > lastActive.frame.maxY }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: completedPosition, object: nil)], timeout: 3), .completed)
        attachDesktopMotionSnapshot("Checklist middle row completed below unfinished rows")
        target.click()
        XCTAssertTrue(waitForSubtaskCompletion(identifiers[2], equals: false))
        let restoredPosition = NSPredicate { _, _ in target.frame.maxY < following.frame.minY }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: restoredPosition, object: nil)], timeout: 3), .completed)
        attachDesktopMotionSnapshot("Checklist reopened row restored to original position")
        let saved = try XCTUnwrap(try persistedItems().first?["subtasks"] as? [[String: Any]])
        XCTAssertEqual(saved.compactMap { $0["id"] as? String }, identifiers)
        XCTAssertEqual(saved.compactMap { $0["text"] as? String }, labels)
        XCTAssertEqual(saved.compactMap { $0["isCompleted"] as? Bool }, tasks.compactMap { $0["isCompleted"] as? Bool })
        XCTAssertTrue(waitForFavorite(eventID))
    }

    func testDesktopSettingsBackdropCloseAndEscapePreserveEventsAndEditor() throws {
        let identifiers = try writeDesktopMotionFixture()
        let original = try Data(contentsOf: dataURL)
        app.launch()
        app.buttons["desktop.open"].click()
        let main = app.windows["desktop.window"]
        XCTAssertTrue(main.waitForExistence(timeout: 3))
        let open = main.buttons.matching(NSPredicate(format: "label == %@", "Настройки")).firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 3))
        let selected = main.descendants(matching: .any).matching(identifier: "desktop.detail.\(identifiers[0])").firstMatch
        XCTAssertTrue(selected.exists)
        let inspectorX = selected.frame.minX
        let candidateOffsets = identifiers.dropFirst().compactMap { identifier -> (String, CGVector)? in
            let event = main.buttons["desktop.event.\(identifier)"]
            guard event.exists && event.isHittable else { return nil }
            return (identifier, CGVector(dx: event.frame.midX - main.frame.minX,
                                         dy: event.frame.midY - main.frame.minY))
        }
        open.click()
        let sheet = main.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 3), "Settings must attach as a native sheet to the main window")
        XCTAssertEqual(main.sheets.count, 1)
        let pane = sheet
        XCTAssertEqual(pane.frame.width, 430, accuracy: 2)
        XCTAssertEqual(pane.frame.height, 560, accuracy: 2)
        let alternative = try XCTUnwrap(candidateOffsets.first { candidate in
            let point = CGPoint(x: main.frame.minX + candidate.1.dx, y: main.frame.minY + candidate.1.dy)
            return main.frame.insetBy(dx: 4, dy: 40).contains(point)
                && !pane.frame.insetBy(dx: -12, dy: -12).contains(point)
        }, "A visible ordinary event outside the actual native settings pane is required")
        let backgroundEvent = main.coordinate(withNormalizedOffset: .zero).withOffset(alternative.1)
        let close = sheet.buttons.matching(NSPredicate(format: "label == %@", "Закрыть настройки")).firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 3))
        XCTAssertLessThanOrEqual(close.frame.width, 44)
        XCTAssertLessThanOrEqual(close.frame.height, 44)
        XCTAssertFalse(main.buttons.matching(NSPredicate(format: "label == %@", "Назад")).firstMatch.exists)
        XCTAssertFalse(app.windows["settings.window"].exists)
        XCTAssertFalse(selected.exists, "Settings must hide underlying event controls from accessibility")
        let weather = sheet.checkBoxes.matching(NSPredicate(format: "label == %@", "Показывать погоду в днях")).firstMatch
        let initialWeather = try XCTUnwrap(checkboxValue(weather))
        XCTAssertTrue(["0", "1"].contains(initialWeather))
        pane.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: pane.frame.width * 0.5, dy: 24)).click()
        XCTAssertTrue(close.exists, "Clicking blank settings header space must not dismiss the pane")
        pane.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: pane.frame.width - 3, dy: 180)).click()
        XCTAssertTrue(close.exists, "Clicking blank settings body space must not dismiss the pane")
        XCTAssertTrue(waitForCheckboxValue(weather, equals: initialWeather),
                      "Blank interior clicks must not activate a settings control")
        weather.click()
        XCTAssertTrue(waitForCheckboxValue(weather, equals: initialWeather == "1" ? "0" : "1"))
        attachDesktopMotionSnapshot("Native desktop settings sheet")
        backgroundEvent.click()
        XCTAssertTrue(waitForAbsence(close))
        XCTAssertTrue(waitForAbsence(sheet), "Backdrop dismissal must detach the native sheet")
        XCTAssertTrue(selected.waitForExistence(timeout: 3))
        XCTAssertFalse(main.descendants(matching: .any).matching(identifier: "desktop.detail.\(alternative.0)").firstMatch.exists,
                       "The dismissal click must not select the event under the backdrop")
        XCTAssertEqual(selected.frame.minX, inspectorX, accuracy: 2)
        XCTAssertEqual(try Data(contentsOf: dataURL), original)
        open.click()
        XCTAssertTrue(close.waitForExistence(timeout: 3))
        XCTAssertTrue(waitForCheckboxValue(weather, equals: initialWeather == "1" ? "0" : "1"))
        close.click()
        XCTAssertTrue(waitForAbsence(close))
        XCTAssertTrue(waitForAbsence(sheet))
        open.click()
        XCTAssertTrue(close.waitForExistence(timeout: 3))
        activateForKeyboardInput()
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(waitForAbsence(close))
        XCTAssertTrue(waitForAbsence(sheet))
        XCTAssertTrue(selected.waitForExistence(timeout: 3))
        XCTAssertEqual(selected.frame.minX, inspectorX, accuracy: 2)
        let edit = main.buttons.matching(NSPredicate(format: "label == %@", "Редактировать событие")).firstMatch
        XCTAssertTrue(edit.isEnabled)
        edit.click()
        let title = app.textFields["editor.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        activateForKeyboardInput()
        replace(title, with: "Черновик после настроек")
        main.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.35)).click()
        XCTAssertEqual(title.value as? String, "Черновик после настроек",
                       "Clicking outside the editor sheet must not discard its draft")
        activateForKeyboardInput()
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(waitForAbsence(title))
        XCTAssertEqual(try Data(contentsOf: dataURL), original)
        XCTAssertTrue(main.exists)
    }

    private func checkboxValue(_ checkbox: XCUIElement) -> String? {
        (checkbox.value as? NSNumber)?.stringValue ?? checkbox.value as? String
    }

    private func activateForKeyboardInput() {
        app.activate()
        let foreground = NSPredicate { _, _ in self.app.state == .runningForeground }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: foreground, object: nil)], timeout: 3), .completed)
    }

    private func waitForCheckboxValue(_ checkbox: XCUIElement, equals value: String) -> Bool {
        let predicate = NSPredicate { _, _ in self.checkboxValue(checkbox) == value }
        return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: nil)], timeout: 3) == .completed
    }

    private func waitForDesktopArrangement(first: XCUIElement, second: XCUIElement, grid: Bool) -> Bool {
        let predicate = NSPredicate { _, _ in
            let firstFrame = first.frame
            let secondFrame = second.frame
            if grid {
                return abs(firstFrame.minY - secondFrame.minY) < 2 && secondFrame.minX > firstFrame.maxX
            }
            return abs(firstFrame.minX - secondFrame.minX) < 2 && secondFrame.minY > firstFrame.maxY
        }
        return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: nil)], timeout: 3) == .completed
    }

    private func attachDesktopMotionSnapshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func writeDesktopMotionFixture() throws -> [String] {
        let identifiers = (1...9).map { "44444444-4444-4444-4444-" + String(format: "%012d", $0) }
        let items: [[String: Any]] = identifiers.enumerated().map { index, identifier in
            [
                "id": identifier,
                "title": index == 2 ? "Очень длинное название события для проверки переноса текста между сеткой и списком" : "Событие \(index + 1)",
                "note": "Изолированная проверка перехода",
                "date": ["year": 2099, "month": index < 7 ? 11 : 12, "day": index < 7 ? index + 1 : index - 6],
                "emoji": index == 2 ? "🎂" : "",
                "subtasks": index == 0 ? [
                    ["id": activeSubtaskID, "text": "Незавершённое дело", "isCompleted": false],
                    ["id": completedSubtaskID, "text": "Завершённое дело", "isCompleted": true]
                ] : []
            ]
        }
        try writeItems(items, primaryID: nil)
        return identifiers
    }

    func testAttachmentsNativePickerSaveCancelAndSharedSurfaces() throws {
        let source = testHome.appendingPathComponent("Attachment-fixture.txt")
        let bytes = Data("Isolated attachment contents\n".utf8)
        try bytes.write(to: source)
        let originalEvents = try Data(contentsOf: dataURL)
        try configureDesktopPreview()
        launchMiniThroughDesktop()
        openVisibleMiniEventEditor()
        let add = app.buttons["editor.attachments.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 3), "The editor must expose its attachment Add action separately from the section")
        clickMiniEditorControl(add)
        let picker = app.sheets["open-panel"]
        XCTAssertTrue(picker.waitForExistence(timeout: 3), "A real native open sheet must appear")
        picker.buttons["CancelButton"].click()
        XCTAssertTrue(waitForAbsence(picker))
        XCTAssertTrue(app.textFields["editor.title"].exists, "Picker Cancel must retain the editor")
        XCTAssertEqual(try Data(contentsOf: dataURL), originalEvents)

        try selectNativeAttachment(source)
        let pendingRemove = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "editor.attachments.remove.")).firstMatch
        XCTAssertTrue(pendingRemove.waitForExistence(timeout: 3))
        let pendingID = String(pendingRemove.identifier.dropFirst("editor.attachments.remove.".count))
        let pendingCopy = attachmentCopyURL(id: pendingID, name: source.lastPathComponent)
        XCTAssertNotEqual(pendingCopy.standardizedFileURL, source.standardizedFileURL)
        XCTAssertEqual(try Data(contentsOf: pendingCopy), bytes)
        XCTAssertEqual(try Data(contentsOf: dataURL), originalEvents, "Import must remain draft-only")
        app.buttons["editor.cancel"].click()
        XCTAssertTrue(app.buttons["event.edit.\(eventID)"].waitForExistence(timeout: 3))
        XCTAssertTrue(waitForAttachmentFile(pendingCopy, exists: false), "Cancelled imported copy must be cleaned up")
        XCTAssertEqual(try Data(contentsOf: source), bytes)
        XCTAssertEqual(try Data(contentsOf: dataURL), originalEvents)

        openVisibleMiniEventEditor()
        try selectNativeAttachment(source)
        XCTAssertTrue(pendingRemove.waitForExistence(timeout: 3))
        app.buttons["editor.save"].click()
        XCTAssertTrue(app.buttons["event.edit.\(eventID)"].waitForExistence(timeout: 3))
        let metadata = try XCTUnwrap(try persistedItems().first?["attachments"] as? [[String: Any]])
        XCTAssertEqual(metadata.count, 1)
        let saved = try XCTUnwrap(metadata.first)
        let savedID = try XCTUnwrap(saved["id"] as? String)
        XCTAssertEqual(saved["name"] as? String, source.lastPathComponent)
        XCTAssertEqual((saved["byteCount"] as? NSNumber)?.int64Value, Int64(bytes.count))
        let savedCopy = attachmentCopyURL(id: savedID, name: source.lastPathComponent)
        XCTAssertEqual(try Data(contentsOf: savedCopy), bytes)
        XCTAssertEqual(try Data(contentsOf: source), bytes)

        app.buttons["desktop.open"].click()
        let desktopSection = app.descendants(matching: .any).matching(identifier: "desktop.attachments.\(eventID)").firstMatch
        XCTAssertTrue(desktopSection.waitForExistence(timeout: 3))
        XCTAssertTrue(desktopSection.staticTexts["Вложения"].exists)
        let countText = "Вложения: 1"
        let attachmentCount = desktopSection.descendants(matching: .any)
            .matching(NSPredicate(format: "label ENDSWITH %@ OR value ENDSWITH %@", countText, countText)).firstMatch
        XCTAssertTrue(attachmentCount.exists, "The desktop attachment summary must report one saved file")
        let openID = "attachments.open.\(eventID).\(savedID)"
        XCTAssertTrue(app.buttons[openID].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons[openID].label.contains(source.lastPathComponent))
        app.buttons["desktop.panel"].click()
        let disclosure = app.buttons["panel.attachments.toggle.\(eventID)"]
        XCTAssertTrue(disclosure.waitForExistence(timeout: 3))
        XCTAssertTrue(disclosure.label.contains("1"))
        clickVisibleMiniControl(disclosure)
        XCTAssertTrue(app.buttons[openID].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons[openID].label.contains(source.lastPathComponent))

        openVisibleMiniEventEditor()
        let remove = app.buttons["editor.attachments.remove.\(savedID)"]
        clickMiniEditorControl(remove)
        XCTAssertTrue(waitForAbsence(remove))
        app.buttons["editor.cancel"].click()
        XCTAssertTrue(app.buttons["event.edit.\(eventID)"].waitForExistence(timeout: 3))
        XCTAssertEqual(try persistedItems().first?["attachments"] as? NSArray, metadata as NSArray)
        XCTAssertEqual(try Data(contentsOf: savedCopy), bytes, "Cancelled removal must retain the saved copy")

        openVisibleMiniEventEditor()
        clickMiniEditorControl(remove)
        app.buttons["editor.save"].click()
        XCTAssertTrue(app.buttons["event.edit.\(eventID)"].waitForExistence(timeout: 3))
        XCTAssertTrue((try persistedItems().first?["attachments"] as? [[String: Any]] ?? []).isEmpty)
        XCTAssertTrue(waitForAttachmentFile(savedCopy, exists: false), "Saved removal must delete the owned copy")
        XCTAssertEqual(try Data(contentsOf: source), bytes, "Every operation must preserve the original")
    }

    func testDesktopAttachmentReaderClicksEscapeAndFilteredNavigation() throws {
        let files = try writeQuickPreviewFixture()
        let before = try Data(contentsOf: dataURL)
        app.launch()
        app.buttons["desktop.open"].click()
        let main = app.windows["desktop.window"]
        XCTAssertTrue(main.waitForExistence(timeout: 3))
        let selected = main.descendants(matching: .any).matching(identifier: "desktop.detail.\(eventID)").firstMatch
        XCTAssertTrue(selected.waitForExistence(timeout: 3))
        let inspectorX = selected.frame.minX
        let tile = app.buttons["attachments.open.\(eventID).\(files[0].id)"]
        XCTAssertTrue(tile.waitForExistence(timeout: 3))
        let detailScroll = app.scrollViews.containing(.button, identifier: tile.identifier).firstMatch
        for _ in 0..<4 where !tile.isHittable { detailScroll.swipeUp() }
        XCTAssertTrue(tile.isHittable)
        tile.click()

        let prefix = "desktop.attachment.preview"
        let document = "desktop.attachment.document"
        let reader = main.descendants(matching: .any).matching(identifier: "desktop.attachments.reader").firstMatch
        let title = reader.staticTexts[prefix + ".name"]
        let back = reader.buttons[prefix + ".back"]
        let previous = reader.buttons[prefix + ".previous"]
        let next = reader.buttons[prefix + ".next"]
        let sidebar = reader.buttons[prefix + ".sidebar"]
        let search = reader.textFields["desktop.attachments.list.search.\(eventID)"]
        XCTAssertTrue(back.waitForExistence(timeout: 3))
        XCTAssertTrue(reader.exists)
        XCTAssertGreaterThan(reader.frame.width, main.frame.width * 0.92)
        XCTAssertGreaterThan(reader.frame.height, main.frame.height * 0.80)
        XCTAssertEqual(title.label, files[0].name)
        XCTAssertFalse(previous.isEnabled)
        XCTAssertFalse(selected.exists, "The retained browser must be absent from accessibility while reading")

        let actualSize = reader.buttons[document + ".actual-size"]
        XCTAssertTrue(actualSize.waitForExistence(timeout: 4))
        actualSize.click()
        next.click()
        XCTAssertEqual(title.label, files[1].name)
        let zoomIn = reader.buttons[document + ".zoom-in"]
        XCTAssertTrue(zoomIn.waitForExistence(timeout: 4))
        zoomIn.click()
        reader.buttons[document + ".fit-width"].click()
        attachQuickPreviewScreenshot("Desktop attachment reader with PDF", element: reader)
        XCTAssertTrue(search.exists, "Filename search remains available alongside the document")
        sidebar.click()
        XCTAssertTrue(waitForAbsence(search))
        XCTAssertEqual(title.label, files[1].name, "Hiding the sidebar must preserve the chosen document")
        sidebar.click()
        XCTAssertTrue(search.waitForExistence(timeout: 3))

        activateForKeyboardInput()
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(waitForAbsence(back))
        XCTAssertTrue(selected.waitForExistence(timeout: 3))
        XCTAssertEqual(selected.frame.minX, inspectorX, accuracy: 2)
        XCTAssertTrue(tile.isHittable, "Returning must preserve the attachment detail's scrolling context")
        XCTAssertEqual(try Data(contentsOf: dataURL), before)

        let all = app.buttons["desktop.attachments.all.\(eventID)"]
        XCTAssertTrue(all.waitForExistence(timeout: 3))
        for _ in 0..<4 where !all.isHittable { detailScroll.swipeUp() }
        all.click()
        XCTAssertTrue(search.waitForExistence(timeout: 3))
        XCTAssertEqual(title.label, files[0].name, "Show All opens the first file in the same desktop reader")
        replace(search, with: "06")
        let filteredFile = reader.buttons["desktop.attachments.list.open.\(eventID).\(files[5].id)"]
        XCTAssertTrue(filteredFile.waitForExistence(timeout: 3))
        filteredFile.click()
        XCTAssertEqual(title.label, files[5].name)
        XCTAssertFalse(next.isEnabled)
        XCTAssertTrue(search.exists, "The selected file and its filtered list must be visible together")
        XCTAssertEqual(search.value as? String, "06")
        activateForKeyboardInput()
        app.typeKey(.rightArrow, modifierFlags: [])
        XCTAssertEqual(title.label, files[5].name, "Right at the last file must not wrap")
        app.typeKey(.leftArrow, modifierFlags: [])
        XCTAssertEqual(title.label, files[4].name, "When a file row has focus, Left browses the full saved order")
        XCTAssertEqual(search.value as? String, "06")
        XCTAssertTrue(filteredFile.exists)
        XCTAssertFalse(reader.buttons["desktop.attachments.list.open.\(eventID).\(files[4].id)"].exists)
        attachQuickPreviewAXSnapshot("Desktop reader and filtered sidebar", element: reader)

        search.click()
        app.typeKey(.rightArrow, modifierFlags: .command)
        app.typeKey(.leftArrow, modifierFlags: [])
        search.typeText("x")
        XCTAssertEqual(search.value as? String, "0x6", "The file filter must retain its native insertion point")
        XCTAssertEqual(title.label, files[4].name, "Left in the search field must edit text, not choose another file")
        back.click()
        XCTAssertTrue(waitForAbsence(reader))
        XCTAssertTrue(selected.waitForExistence(timeout: 3))
        XCTAssertEqual(selected.frame.minX, inspectorX, accuracy: 2)
        XCTAssertEqual(try Data(contentsOf: dataURL), before)
        try requireQuickPreviewFilesUnchanged(files)
    }

    func testDesktopTXTFindKeyboardShortcuts() throws {
        let files = try writeQuickPreviewFixture()
        app.launch()
        app.buttons["desktop.open"].click()
        let main = app.windows["desktop.window"]
        XCTAssertTrue(main.waitForExistence(timeout: 3))
        let tile = main.buttons["attachments.open.\(eventID).\(files[2].id)"]
        XCTAssertTrue(tile.waitForExistence(timeout: 3))
        let detailScroll = main.scrollViews.containing(.button, identifier: tile.identifier).firstMatch
        for _ in 0..<4 where !tile.isHittable { detailScroll.swipeUp() }
        XCTAssertTrue(tile.isHittable)
        tile.click()

        let document = "desktop.attachment.document"
        let textSearch = main.textFields[document + ".text-search"]
        let status = main.staticTexts[document + ".match-status"]
        let sidebarSearch = main.textFields["desktop.attachments.list.search.\(eventID)"]
        XCTAssertTrue(textSearch.waitForExistence(timeout: 3))
        activateForKeyboardInput()
        app.typeKey("f", modifierFlags: .command)
        app.typeText("preview")
        XCTAssertTrue(waitForValue(textSearch, equals: "preview"), "Command-F must focus in-file search")
        XCTAssertTrue(waitForLabel(status, containing: "1 из 3"))

        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(waitForLabel(status, containing: "2 из 3"), "Return must move forward")
        app.typeKey(.return, modifierFlags: .shift)
        XCTAssertTrue(waitForLabel(status, containing: "1 из 3"), "Shift-Return must move backward")

        sidebarSearch.click()
        app.typeKey("f", modifierFlags: .command)
        app.typeText("original")
        XCTAssertTrue(waitForValue(textSearch, equals: "original"), "Command-F must select and replace the existing query")
        XCTAssertTrue(waitForLabel(status, containing: "1 из 3"))
        try requireQuickPreviewFilesUnchanged(files)
    }

    func testMiniAttachmentPreviewBackAndMissingCopyRecovery() throws {
        let files = try writeQuickPreviewFixture()
        let before = try Data(contentsOf: dataURL)
        try FileManager.default.removeItem(at: files[0].copy)
        app.launch()
        let disclosure = app.buttons["panel.attachments.toggle.\(eventID)"]
        XCTAssertTrue(disclosure.waitForExistence(timeout: 3))
        for _ in 0..<4 where !disclosure.isHittable { app.scrollViews["event.list"].swipeUp() }
        disclosure.click()
        let first = app.buttons["attachments.open.\(eventID).\(files[0].id)"]
        XCTAssertTrue(first.waitForExistence(timeout: 3))
        for _ in 0..<4 where !first.isHittable { app.scrollViews["event.list"].swipeUp() }
        first.click()
        let prefix = "panel.attachment.preview"
        let preview = app.descendants(matching: .any).matching(identifier: prefix).firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 3))
        XCTAssertTrue(preview.staticTexts[files[0].name].exists)
        XCTAssertTrue(preview.staticTexts["Копия недоступна"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons[prefix + ".external"].isEnabled)
        activateForKeyboardInput()
        app.typeKey(.leftArrow, modifierFlags: [])
        XCTAssertTrue(preview.staticTexts["1 из 6"].exists)
        app.typeKey(.rightArrow, modifierFlags: [])
        XCTAssertTrue(preview.staticTexts[files[1].name].waitForExistence(timeout: 3))
        app.typeKey(.leftArrow, modifierFlags: [])
        XCTAssertTrue(preview.staticTexts["Копия недоступна"].waitForExistence(timeout: 3))
        app.buttons[prefix + ".next"].click()
        XCTAssertTrue(preview.staticTexts[files[1].name].waitForExistence(timeout: 3))
        try checkPreviewKeysAfterContentClick(preview: preview, files: files, index: 1)
        attachQuickPreviewScreenshot("Mini quick preview 1.18.1", element: preview)
        app.buttons[prefix + ".back"].click()
        XCTAssertTrue(waitForAbsence(preview))
        XCTAssertTrue(first.waitForExistence(timeout: 3))
        let all = app.buttons["panel.attachments.all.\(eventID)"]
        for _ in 0..<4 where !all.isHittable { app.scrollViews["event.list"].swipeUp() }
        all.click()
        let search = app.textFields["panel.attachments.list.search.\(eventID)"]
        XCTAssertTrue(search.waitForExistence(timeout: 3))
        replace(search, with: "06")
        attachQuickPreviewAXSnapshot("Mini library before filtered-file click", element: app.windows["main.panel"])
        app.buttons["panel.attachments.list.open.\(eventID).\(files[5].id)"].click()
        let openedFromLibrary = app.buttons[prefix + ".back"].waitForExistence(timeout: 3)
        if !openedFromLibrary {
            attachQuickPreviewAXSnapshot("Mini library after failed preview activation", element: app.windows["main.panel"])
        }
        XCTAssertTrue(openedFromLibrary, "Clicking the filtered saved file must expose preview navigation")
        attachQuickPreviewAXSnapshot("Mini preview with retained filtered library", element: app.windows["main.panel"])
        XCTAssertFalse(search.exists, "The retained mini library search must leave accessibility while hidden")
        XCTAssertTrue(preview.staticTexts["6 из 6"].exists)
        activateForKeyboardInput()
        app.typeKey(.rightArrow, modifierFlags: [])
        XCTAssertTrue(preview.staticTexts["6 из 6"].exists)
        app.typeKey(.leftArrow, modifierFlags: [])
        XCTAssertTrue(preview.staticTexts[files[4].name].waitForExistence(timeout: 3))
        app.buttons[prefix + ".back"].click()
        XCTAssertTrue(search.waitForExistence(timeout: 3))
        XCTAssertEqual(search.value as? String, "06")
        app.buttons["panel.attachments.list.back.\(eventID)"].click()
        XCTAssertTrue(waitForAbsence(search))
        XCTAssertTrue(disclosure.waitForExistence(timeout: 3))
        XCTAssertEqual(try Data(contentsOf: dataURL), before)
        try requireQuickPreviewFilesUnchanged(files, missingIndex: 0)
    }

    private func attachQuickPreviewAXSnapshot(_ name: String, element: XCUIElement) {
        let snapshot = XCTAttachment(string: element.debugDescription)
        snapshot.name = name
        snapshot.lifetime = .keepAlways
        add(snapshot)
    }

    private func checkPreviewKeysAfterContentClick(preview: XCUIElement, files: [QuickPreviewFile], index: Int) throws {
        // The middle of the observed preview is content, below its filename and above navigation.
        preview.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        app.typeKey(.rightArrow, modifierFlags: [])
        XCTAssertTrue(preview.staticTexts[files[index + 1].name].waitForExistence(timeout: 3),
                      "Right must change files after clicking inside the rendered document")
        preview.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        app.typeKey(.leftArrow, modifierFlags: [])
        XCTAssertTrue(preview.staticTexts[files[index].name].waitForExistence(timeout: 3),
                      "Left must change files after clicking inside the rendered document")
    }

    private func attachQuickPreviewScreenshot(_ name: String, element: XCUIElement) {
        let snapshot = XCTAttachment(screenshot: element.screenshot())
        snapshot.name = name
        snapshot.lifetime = .keepAlways
        add(snapshot)
    }

    private struct QuickPreviewFile {
        let id: String
        let name: String
        let source: URL
        let copy: URL
        let bytes: Data
    }

    private func writeQuickPreviewFixture() throws -> [QuickPreviewFile] {
        var items = try persistedItems()
        var metadata: [[String: Any]] = []
        let sourceFolder = testHome.appendingPathComponent("QuickPreviewOriginals")
        try FileManager.default.createDirectory(at: sourceFolder, withIntermediateDirectories: true)
        let files = try (1...6).map { number in
            let identifier = "88888888-8888-8888-8888-" + String(format: "%012d", number)
            let content = try quickPreviewFixtureContent(number: number)
            let name = String(format: "%02d", number) + "-preview." + content.fileExtension
            let bytes = content.bytes
            let source = sourceFolder.appendingPathComponent(name)
            let copy = attachmentCopyURL(id: identifier, name: name)
            try bytes.write(to: source)
            try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: source, to: copy)
            let record: [String: Any] = ["id": identifier, "name": name, "byteCount": bytes.count]
            try JSONSerialization.data(withJSONObject: record)
                .write(to: copy.deletingLastPathComponent().appendingPathComponent(".countdown-attachment-" + identifier))
            metadata.append(record)
            return QuickPreviewFile(id: identifier, name: name, source: source, copy: copy, bytes: bytes)
        }
        items[0]["attachments"] = metadata
        try writeItems(items, primaryID: eventID)
        return files
    }

    private func quickPreviewFixtureContent(number: Int) throws -> (fileExtension: String, bytes: Data) {
        if number == 3 {
            let text = """
                Synthetic preview file 3. Original contents stay intact.
                An original phrase follows the preview.
                The final preview leaves original content intact.
                """
            return ("txt", Data(text.utf8))
        }
        guard number <= 2 else {
            return ("txt", Data("Synthetic preview file \(number). Original contents stay intact.\n".utf8))
        }
        let image = NSImage(size: NSSize(width: 600, height: 400))
        image.lockFocus()
        NSColor(calibratedRed: 0.9, green: 0.76, blue: 0.53, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: 600, height: 400).fill()
        ("Countdown • Keyboard preview" as NSString).draw(at: NSPoint(x: 35, y: 300), withAttributes: [
            .font: NSFont.systemFont(ofSize: 28), .foregroundColor: NSColor.black
        ])
        ("Synthetic file \(number) — ← / →" as NSString).draw(at: NSPoint(x: 35, y: 230), withAttributes: [
            .font: NSFont.systemFont(ofSize: 22), .foregroundColor: NSColor.black
        ])
        image.unlockFocus()
        if number == 2 {
            let view = NSImageView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
            view.image = image
            return ("pdf", view.dataWithPDF(inside: view.bounds))
        }
        let tiff = try XCTUnwrap(image.tiffRepresentation)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: tiff))
        return ("png", try XCTUnwrap(bitmap.representation(using: .png, properties: [:])))
    }

    private func requireQuickPreviewFilesUnchanged(_ files: [QuickPreviewFile], missingIndex: Int? = nil) throws {
        for (index, file) in files.enumerated() {
            XCTAssertEqual(try Data(contentsOf: file.source), file.bytes, "Preview must preserve source originals")
            if index == missingIndex {
                XCTAssertFalse(FileManager.default.fileExists(atPath: file.copy.path))
            } else {
                XCTAssertEqual(try Data(contentsOf: file.copy), file.bytes, "Read-only preview must preserve owned copies")
            }
        }
    }

    private func selectNativeAttachment(_ source: URL) throws {
        let add = app.buttons["editor.attachments.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 3))
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in add.isEnabled }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 3), .completed)
        clickMiniEditorControl(add)
        let picker = app.sheets["open-panel"]
        XCTAssertTrue(picker.waitForExistence(timeout: 3), "The native picker must reopen after Cancel")
        activateForKeyboardInput()
        try beginNativePathTyping()
        app.typeKey(try currentLayoutShortcutKey("g"), modifierFlags: [.command, .shift])
        let goToFolder = app.sheets["GoToWindow"]
        XCTAssertTrue(goToFolder.waitForExistence(timeout: 3))
        let path = goToFolder.textFields["PathTextField"]
        XCTAssertTrue(path.waitForExistence(timeout: 3))
        path.click()
        path.typeKey(try currentLayoutShortcutKey("a"), modifierFlags: .command)
        path.typeKey(.delete, modifierFlags: [])
        recordKeyboardInputSources(phase: "native attachment path before ordinary typing")
        path.typeText(source.path)
        XCTAssertEqual(path.value as? String, source.path)
        path.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(waitForAbsence(goToFolder))
        try restorePathInputSourceIfNeeded()
        let choose = picker.buttons["OKButton"]
        let chooseEnabled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in choose.isEnabled }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [chooseEnabled], timeout: 3), .completed)
        choose.click()
        XCTAssertTrue(waitForAbsence(picker))
    }

    private func attachmentCopyURL(id: String, name: String) -> URL {
        dataURL.deletingLastPathComponent().appendingPathComponent("Attachments", isDirectory: true)
            .appendingPathComponent(id, isDirectory: true).appendingPathComponent(name)
    }

    private func waitForAttachmentFile(_ url: URL, exists: Bool) -> Bool {
        let predicate = NSPredicate { _, _ in FileManager.default.fileExists(atPath: url.path) == exists }
        return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: nil)], timeout: 5) == .completed
    }

    func testConfigurationRelaunchPreservesLocalFileAndRunningTimer() throws {
        let file = dataURL.deletingLastPathComponent().appendingPathComponent("config.yaml")
        let personal = Data("""
            # Written before this app launch
            version: 1
            limits:
              subtasks_per_item: 1
            timer:
              presets_minutes: [7, 2]
              default_minutes: 2
            """.utf8)
        try personal.write(to: file)
        let previousModification = Date(timeIntervalSince1970: 1_000_000)
        try FileManager.default.setAttributes([.modificationDate: previousModification], ofItemAtPath: file.path)
        let existingEvents = try Data(contentsOf: dataURL)
        try configureDesktopPreview()
        let panel = app.windows["main.panel"]
        launchMiniThroughDesktop()
        let seven = panel.buttons["timer.duration.7"]
        let two = panel.buttons["timer.duration.2"]
        XCTAssertTrue(seven.waitForExistence(timeout: 4))
        XCTAssertTrue(two.exists)
        XCTAssertLessThan(seven.frame.minX, two.frame.minX)
        XCTAssertFalse(panel.buttons["timer.duration.30"].exists)
        XCTAssertEqual(try Data(contentsOf: file), personal)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date,
                       previousModification)

        panel.buttons["timer.start"].click()
        XCTAssertTrue(app.staticTexts["timer.running"].waitForExistence(timeout: 4))
        let quit = panel.buttons["Выйти"]
        XCTAssertTrue(quit.exists)
        quit.click()
        let stopped = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in self.app.state == .notRunning },
                                                object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [stopped], timeout: 5), .completed)
        let invalid = Data("timer: [\n".utf8)
        try invalid.write(to: file)
        launchMiniThroughDesktop()
        XCTAssertTrue(app.staticTexts["timer.running"].waitForExistence(timeout: 4))
        panel.buttons["timer.delete"].click()
        XCTAssertTrue(panel.buttons["timer.duration.3"].waitForExistence(timeout: 4))
        XCTAssertFalse(panel.buttons["timer.duration.7"].exists)
        panel.buttons["settings.open"].click()
        XCTAssertTrue(app.staticTexts["settings.configuration.issue"].waitForExistence(timeout: 4))
        XCTAssertEqual(try Data(contentsOf: file), invalid)
        XCTAssertEqual(try Data(contentsOf: dataURL), existingEvents)
    }

    func testArchiveMonkeySeed713() throws {
        try runArchiveMonkey(seed: 713)
    }

    func testArchiveMonkeySeed924() throws {
        try runArchiveMonkey(seed: 924)
    }

    // Keep the random input inside the isolated app. Every seed exercises every
    // action family, including a real replacement and the reverse transaction.
    private func runArchiveMonkey(seed: UInt64) throws {
        var random = MonkeyGenerator(state: seed)
        let files = try writeQuickPreviewFixture()
        let original = try Data(contentsOf: dataURL)
        try writeMoneyFixture(id: UUID().uuidString, note: "Trip", amount: 3021)
        let money = try Data(contentsOf: moneyURL)
        let record: [String: Any] = ["id": UUID().uuidString, "title": "Unrelated", "links": [],
                                     "subtasks": [], "attachments": []]
        let records = try JSONSerialization.data(withJSONObject: [record])
        try records.write(to: recordsURL)
        try configureDesktopPreview()
        app.launch()
        let desktop = app.windows["desktop.window"]
        XCTAssertTrue(desktop.waitForExistence(timeout: 5))
        let archive = try exportMonkeyArchive(in: desktop, seed: seed)
        let exported = try Data(contentsOf: archive)
        let damaged = testHome.appendingPathComponent("Broken-\(seed).countdown")
        try exported.dropLast(10).write(to: damaged)
        let root = dataURL.deletingLastPathComponent()
        let config = root.appendingPathComponent("config.yaml")
        let yaml = try Data(contentsOf: config)
        let receipt = root.appendingPathComponent(".countdown-undo.json")
        let confirm = app.buttons["Восстановить и выйти"]
        let undoConfirm = app.buttons["Отменить восстановление и выйти"]
        let undo = app.buttons["settings.archive.undo"]
        let checkbox = app.checkBoxes["archive.acknowledge"]

        func checkpoint(_ name: String, events: Data, safety: Data? = nil) throws {
            XCTAssertEqual(try Data(contentsOf: dataURL), events, name)
            XCTAssertEqual(try Data(contentsOf: recordsURL), records, name)
            XCTAssertEqual(try Data(contentsOf: moneyURL), money, name)
            XCTAssertEqual(try Data(contentsOf: config), yaml, name)
            XCTAssertEqual(try Data(contentsOf: archive), exported, name)
            try requireQuickPreviewFilesUnchanged(files)
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(".countdown-restore.json").path))
            XCTAssertEqual(FileManager.default.fileExists(atPath: receipt.path), safety != nil, name)
            if let safety {
                XCTAssertEqual(try singleArchiveBackup(), safety, name)
            } else {
                XCTAssertFalse(FileManager.default.fileExists(atPath: archiveBackupsDirectory.path), name)
            }
            print("Archive monkey \(seed) checkpoint \(name)")
        }

        try checkpoint("export", events: original)
        let edit = desktop.buttons.matching(NSPredicate(format: "label == %@", "Редактировать событие")).firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 4))
        edit.click()
        let title = app.textFields["editor.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 4))
        let draft = String(repeating: String(seed), count: 6)
        replace(title, with: draft)
        try openArchiveFromFinder(archive)
        try dismissMonkeyAlert(containing: "Сейчас нельзя открыть архив")
        XCTAssertTrue(waitForValue(title, equals: draft))
        try checkpoint("draft survived incoming open", events: original)
        app.buttons["editor.save"].click()
        XCTAssertTrue(waitForAbsence(title))
        XCTAssertEqual(try persistedItems().first?["title"] as? String, draft)
        let edited = try Data(contentsOf: dataURL)
        XCTAssertNotEqual(edited, original)

        for attempt in ["corrupt", "replace-after-review", "cancel"].shuffled(using: &random) {
            print("Archive monkey \(seed) attempt \(attempt)")
            switch attempt {
            case "corrupt":
                try openArchiveFromFinder(damaged)
                try dismissMonkeyAlert(containing: "Не удалось завершить операцию")
            case "replace-after-review":
                let moving = testHome.appendingPathComponent("Changed-\(seed).countdown")
                try exported.write(to: moving)
                try openArchiveFromFinder(moving)
                try requireFreshArchiveConsent(confirm)
                toggleArchiveAcknowledgement(confirm, expectEnabled: true)
                try exported.dropLast(1).write(to: moving, options: .atomic)
                confirm.click()
                try dismissMonkeyAlert(containing: "Не удалось завершить операцию")
            default:
                try openArchiveFromFinder(archive)
                try disturbArchiveConfirmation(confirm, duplicate: damaged, random: &random)
                app.typeKey(seed.isMultiple(of: 2) ? .escape : .return, modifierFlags: [])
                XCTAssertTrue(waitForAbsence(checkbox))
            }
            XCTAssertFalse(checkbox.exists)
            try checkpoint(attempt, events: edited)
        }

        // Recover via the mini-panel after the errors. Do not trust a success alert
        // alone: compare the entire profile, then use the other surface to reverse it.
        desktop.buttons["desktop.panel"].click()
        let mini = app.windows["main.panel"]
        XCTAssertTrue(mini.waitForExistence(timeout: 4))
        mini.buttons["settings.open"].click()
        try revealArchiveActions()
        try chooseArchiveForRestore(archive)
        try requireFreshArchiveConsent(confirm)
        try checkpoint("new preview", events: edited)
        let safety = try confirmArchiveAndRelaunch(confirm)
        try checkpoint("restored", events: original, safety: safety)
        let savedReceipt = try Data(contentsOf: receipt)
        desktop.buttons["desktop.settings"].click()
        try revealArchiveActions(expectingUndo: true)
        undo.doubleClick()
        try disturbArchiveConfirmation(undoConfirm, duplicate: archive, random: &random)
        app.typeKey(seed.isMultiple(of: 2) ? .return : .escape, modifierFlags: [])
        XCTAssertTrue(waitForAbsence(checkbox))
        XCTAssertTrue(undo.wait(for: \.isEnabled, toEqual: true, timeout: 4))
        try checkpoint("undo canceled", events: original, safety: safety)
        XCTAssertEqual(try Data(contentsOf: receipt), savedReceipt)
        undo.click()
        try requireFreshArchiveConsent(undoConfirm)
        let inverse = try confirmArchiveAndRelaunch(undoConfirm)
        XCTAssertNotEqual(inverse, safety)
        XCTAssertNotEqual(try Data(contentsOf: receipt), savedReceipt)
        try checkpoint("undo committed", events: edited, safety: inverse)
    }

    private func exportMonkeyArchive(in desktop: XCUIElement, seed: UInt64) throws -> URL {
        desktop.buttons["desktop.settings"].click()
        try revealArchiveActions()
        let create = app.buttons["settings.archive.create"]
        create.doubleClick()
        let field = app.textFields["saveAsNameTextField"]
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        let dialog = app.descendants(matching: .any).matching(identifier: "save-panel").firstMatch
        try navigateMoneySavePanel(dialog, to: testHome)
        let burst = String(repeating: String(seed), count: 12)
        field.click()
        field.typeText(burst)
        XCTAssertTrue((field.value as? String)?.contains(burst) == true)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(waitForAbsence(field))
        XCTAssertTrue(create.wait(for: \.isEnabled, toEqual: true, timeout: 4))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: testHome.path).allSatisfy { !$0.hasSuffix(".countdown") })
        create.click()
        XCTAssertTrue(dialog.waitForExistence(timeout: 5))
        try navigateMoneySavePanel(dialog, to: testHome)
        dialog.buttons["OKButton"].click()
        let reveal = app.buttons["Показать в Finder"]
        XCTAssertTrue(reveal.waitForExistence(timeout: 10))
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(waitForAbsence(reveal))
        let saved = try FileManager.default.contentsOfDirectory(at: testHome, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "countdown" }
        XCTAssertEqual(saved.count, 1)
        desktop.sheets.firstMatch.buttons.matching(NSPredicate(format: "label == %@", "Закрыть настройки")).firstMatch.click()
        XCTAssertTrue(waitForAbsence(desktop.sheets.firstMatch))
        return try XCTUnwrap(saved.first)
    }

    private func dismissMonkeyAlert(containing text: String) throws {
        let alert = app.staticTexts.matching(NSPredicate(format: "value CONTAINS %@", text)).firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 6), text)
        XCTAssertFalse(app.checkBoxes["archive.acknowledge"].exists)
        app.buttons["Понятно"].firstMatch.click()
        XCTAssertTrue(waitForAbsence(alert))
    }

    private func requireFreshArchiveConsent(_ action: XCUIElement) throws {
        XCTAssertTrue(action.waitForExistence(timeout: 6))
        XCTAssertFalse(action.isEnabled)
        XCTAssertEqual(app.checkBoxes.matching(identifier: "archive.acknowledge").count, 1)
        XCTAssertEqual(checkboxValue(app.checkBoxes["archive.acknowledge"]), "0")
    }

    private func switchAwayFromArchive() throws {
        let targets = NSRunningApplication.runningApplications(withBundleIdentifier: "local.countdownmanager.ui-test")
        XCTAssertEqual(targets.count, 1)
        let target = try XCTUnwrap(targets.first)
        let finder = try XCTUnwrap(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first)
        // Activation can return before a Space transition completes. No input until
        // the requested process has stayed in front through the transition.
        func foreground(_ application: XCUIApplication, _ process: NSRunningApplication) {
            application.activate()
            var since: TimeInterval?
            let stable = NSPredicate { _, _ in
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == process.processIdentifier,
                      application.state == .runningForeground else {
                    since = nil
                    return false
                }
                let now = ProcessInfo.processInfo.systemUptime
                if since == nil { since = now }
                return now - (since ?? now) >= 0.5
            }
            let ready = XCTNSPredicateExpectation(predicate: stable, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 8), .completed)
            XCTAssertEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier, process.processIdentifier)
            print("Archive monkey foreground \(process.bundleIdentifier ?? "") pid \(process.processIdentifier)")
        }
        foreground(XCUIApplication(bundleIdentifier: "com.apple.finder"), finder)
        foreground(app, target)
        XCTAssertTrue(app.checkBoxes["archive.acknowledge"].isHittable)
    }

    private func disturbArchiveConfirmation(_ action: XCUIElement, duplicate: URL,
                                            random: inout MonkeyGenerator) throws {
        try requireFreshArchiveConsent(action)
        let box = app.checkBoxes["archive.acknowledge"]
        let warning = app.staticTexts["archive.warning"]
        // Deliberate double click on the disabled action must never close the dialog.
        action.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).doubleClick()
        try requireFreshArchiveConsent(action)
        for step in ["jitter", "toggle", "keys", "switch", "second file", "double toggle"].shuffled(using: &random) {
            print("Archive monkey input \(step)")
            let before = checkboxValue(box)
            switch step {
            case "jitter":
                for _ in 0..<3 {
                    let offset = CGVector(dx: CGFloat.random(in: 0.05...0.95, using: &random),
                                          dy: CGFloat.random(in: 0.2...0.8, using: &random))
                    warning.coordinate(withNormalizedOffset: offset).click()
                }
            case "toggle":
                let offset = CGVector(dx: CGFloat.random(in: 0.1...0.85, using: &random), dy: 0.5)
                box.coordinate(withNormalizedOffset: offset).click()
            case "keys":
                for _ in 0..<6 {
                    app.typeKey(.tab, modifierFlags: Bool.random(using: &random) ? [] : .shift)
                }
            case "switch":
                try switchAwayFromArchive()
            case "second file":
                try openArchiveFromFinder(duplicate)
            default:
                box.doubleClick()
            }
            XCTAssertTrue(action.exists, step)
            XCTAssertEqual(app.checkBoxes.matching(identifier: "archive.acknowledge").count, 1)
            let expected = step == "toggle" ? "1" : before
            XCTAssertEqual(checkboxValue(box), expected, step)
            XCTAssertEqual(action.isEnabled, expected == "1", step)
        }
        XCTAssertTrue(action.isEnabled)
    }

    func testArchivePanelKeepsEscapeAfterClickingSettings() throws {
        let original = try Data(contentsOf: dataURL)
        try configureDesktopPreview()
        app.launch()
        let desktop = app.windows["desktop.window"]
        XCTAssertTrue(desktop.waitForExistence(timeout: 5))
        desktop.buttons["desktop.settings"].click()
        try revealArchiveActions()
        let sheet = desktop.sheets.firstMatch
        let settings = sheet.frame
        let origin = desktop.frame.origin
        let restore = app.buttons["settings.archive.restore"]
        let row = restore.frame
        let create = app.buttons["settings.archive.create"]
        create.click()
        let name = app.textFields["saveAsNameTextField"]
        XCTAssertTrue(name.waitForExistence(timeout: 6))
        let dialog = app.descendants(matching: .any).matching(identifier: "save-panel").firstMatch
        XCTAssertTrue(dialog.waitForExistence(timeout: 4))
        let bounds = dialog.frame.insetBy(dx: -4, dy: -4)
        let points = [CGPoint(x: row.midX, y: row.midY),
                      CGPoint(x: settings.midX, y: settings.maxY - 10),
                      CGPoint(x: settings.midX, y: settings.minY + 10)]
        let point = try XCTUnwrap(points.first { settings.contains($0) && !bounds.contains($0) })
        desktop.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: point.x - origin.x, dy: point.y - origin.y)).click()
        XCTAssertTrue(name.exists)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(waitForAbsence(name))
        XCTAssertTrue(sheet.exists)
        XCTAssertTrue(restore.wait(for: \.isEnabled, toEqual: true, timeout: 4))
        XCTAssertTrue(create.isHittable)
        XCTAssertEqual(try Data(contentsOf: dataURL), original)
    }

    private func archiveMiniLevel(_ frame: CGRect) throws -> Int {
        let instances = NSRunningApplication.runningApplications(withBundleIdentifier: "local.countdownmanager.ui-test")
        XCTAssertEqual(instances.count, 1)
        let pid = try XCTUnwrap(instances.first?.processIdentifier)
        let windows = try XCTUnwrap(CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]])
        let window = try XCTUnwrap(windows.first { item in
            guard item[kCGWindowOwnerPID as String] as? Int32 == pid,
                  let bounds = item[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return false }
            return abs(rect.width - frame.width) < 2 && abs(rect.height - frame.height) < 2
        })
        return try XCTUnwrap(window[kCGWindowLayer as String] as? Int)
    }

    func testCountdownArchiveSettingsAndRestore() throws {
        let files = try writeQuickPreviewFixture()
        let original = try Data(contentsOf: dataURL)
        let originalCounts = ["events": 1, "records": 0, "tasks": 2, "links": 0,
                              "attachments": files.count, "photos": 1, "operations": 0]
        try configureDesktopPreview()
        launchMiniThroughDesktop()
        let mini = app.buttons["settings.open"]
        XCTAssertTrue(mini.waitForExistence(timeout: 5))
        mini.click()
        let create = app.buttons["settings.archive.create"]
        let restore = app.buttons["settings.archive.restore"]
        let undo = app.buttons["settings.archive.undo"]
        try revealArchiveActions()
        let miniFrame = app.windows["main.panel"].frame
        let originalLevel = try archiveMiniLevel(miniFrame)
        XCTAssertGreaterThan(originalLevel, NSWindow.Level.modalPanel.rawValue)
        create.click()
        let name = app.textFields["saveAsNameTextField"]
        XCTAssertTrue(name.waitForExistence(timeout: 6))
        XCTAssertLessThan(try archiveMiniLevel(miniFrame), NSWindow.Level.modalPanel.rawValue)
        XCTAssertTrue(app.buttons["CancelButton"].firstMatch.isHittable)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(waitForAbsence(name))
        XCTAssertEqual(try Data(contentsOf: dataURL), original)
        XCTAssertTrue(restore.wait(for: \.isEnabled, toEqual: true, timeout: 4))
        XCTAssertEqual(try archiveMiniLevel(miniFrame), originalLevel)
        restore.click()
        let choose = app.buttons["OKButton"].firstMatch
        XCTAssertTrue(choose.waitForExistence(timeout: 5))
        XCTAssertLessThan(try archiveMiniLevel(miniFrame), NSWindow.Level.modalPanel.rawValue)
        XCTAssertTrue(app.buttons["CancelButton"].firstMatch.isHittable)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(waitForAbsence(choose))
        XCTAssertEqual(try Data(contentsOf: dataURL), original)
        let back = app.windows["main.panel"].buttons["Назад"]
        XCTAssertTrue(back.wait(for: \.isEnabled, toEqual: true, timeout: 3))
        XCTAssertEqual(try archiveMiniLevel(miniFrame), originalLevel)
        back.click()
        app.buttons["desktop.open"].click()
        let desktop = app.windows["desktop.window"]
        XCTAssertTrue(desktop.waitForExistence(timeout: 5))
        desktop.buttons["desktop.settings"].click()
        try revealArchiveActions()
        create.click()
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        let save = app.buttons["OKButton"].firstMatch
        let dialog = app.descendants(matching: .any).matching(identifier: "save-panel").firstMatch
        XCTAssertTrue(dialog.waitForExistence(timeout: 5))
        try navigateMoneySavePanel(dialog, to: testHome)
        XCTAssertTrue(save.isEnabled)
        save.click()
        XCTAssertTrue(waitForAbsence(name))
        let reveal = app.buttons["Показать в Finder"]
        XCTAssertTrue(reveal.waitForExistence(timeout: 10))
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(waitForAbsence(reveal))
        let archive = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: testHome, includingPropertiesForKeys: nil)
            .first { $0.pathExtension == "countdown" })
        XCTAssertEqual(try Data(contentsOf: dataURL), original)
        let exported = try Data(contentsOf: archive)
        XCTAssertEqual(exported.prefix(4), Data([80, 75, 3, 4]))
        app.terminate()

        // Every comparison row must change sides when the user undoes the restore.
        let attachments = dataURL.deletingLastPathComponent().appendingPathComponent("Attachments")
        try FileManager.default.moveItem(at: attachments, to: testHome.appendingPathComponent("Original attachments"))
        let replacement = Data(#"{"items":[]}"#.utf8)
        try replacement.write(to: dataURL, options: .atomic)
        let links = (1...2).map { ["id": UUID().uuidString, "name": "Link \($0)", "address": "https://example.com/\($0)"] }
        let record: [String: Any] = ["id": UUID().uuidString, "title": "Local record", "subtasks": [], "attachments": [], "links": links]
        let records = try JSONSerialization.data(withJSONObject: [record])
        try records.write(to: recordsURL, options: .atomic)
        let operations: [[String: Any]] = (1...3).map {
            ["id": UUID().uuidString, "kind": "expense", "day": moneyDayFields(), "amount": $0 * 100, "note": "Local \($0)"]
        }
        let money = try JSONSerialization.data(withJSONObject: operations)
        try money.write(to: moneyURL, options: .atomic)
        let localCounts = ["events": 0, "records": 1, "tasks": 0, "links": 2,
                           "attachments": 0, "photos": 0, "operations": 3]
        let confirm = app.buttons["Восстановить и выйти"]

        launchMiniThroughDesktop()
        XCTAssertTrue(mini.waitForExistence(timeout: 5))
        mini.click()
        try revealArchiveActions()
        try chooseArchiveForRestore(archive)
        assertArchiveReview(confirm, current: localCounts, incoming: originalCounts)
        toggleArchiveAcknowledgement(confirm, expectEnabled: true)
        toggleArchiveAcknowledgement(confirm, expectEnabled: false)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(waitForAbsence(confirm))
        XCTAssertTrue(back.wait(for: \.isEnabled, toEqual: true, timeout: 3))
        XCTAssertEqual(try Data(contentsOf: dataURL), replacement)
        back.click()
        app.buttons["desktop.open"].click()
        XCTAssertTrue(desktop.waitForExistence(timeout: 5))
        desktop.buttons["desktop.settings"].click()
        try revealArchiveActions()
        try chooseArchiveForRestore(archive)
        assertArchiveReview(confirm, current: localCounts, incoming: originalCounts)
        attachDesktopMotionSnapshot("Restore comparison before acknowledgement")
        toggleArchiveAcknowledgement(confirm, expectEnabled: true)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(waitForAbsence(confirm))
        XCTAssertTrue(restore.wait(for: \.isEnabled, toEqual: true, timeout: 4))
        XCTAssertFalse(undo.exists)
        XCTAssertFalse(FileManager.default.fileExists(atPath: archiveBackupsDirectory.path))
        XCTAssertEqual(try Data(contentsOf: dataURL), replacement)
        XCTAssertEqual(try Data(contentsOf: recordsURL), records)
        XCTAssertEqual(try Data(contentsOf: moneyURL), money)

        try openArchiveFromFinder(archive)
        assertArchiveReview(confirm, current: localCounts, incoming: originalCounts)
        XCTAssertEqual(try Data(contentsOf: dataURL), replacement)
        let safety = try confirmArchiveAndRelaunch(confirm)
        XCTAssertEqual(try Data(contentsOf: dataURL), original)
        XCTAssertTrue(try persistedRecords().isEmpty)
        XCTAssertTrue(try persistedMoney().isEmpty)
        try requireQuickPreviewFilesUnchanged(files)

        let confirmUndo = app.buttons["Отменить восстановление и выйти"]
        desktop.buttons["desktop.settings"].click()
        try revealArchiveActions(expectingUndo: true)
        undo.click()
        assertArchiveReview(confirmUndo, current: originalCounts, incoming: localCounts)
        toggleArchiveAcknowledgement(confirmUndo, expectEnabled: true)
        attachDesktopMotionSnapshot("Undo comparison after acknowledgement")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(waitForAbsence(confirmUndo))
        XCTAssertTrue(undo.wait(for: \.isEnabled, toEqual: true, timeout: 4))
        XCTAssertEqual(try Data(contentsOf: dataURL), original)
        XCTAssertEqual(try singleArchiveBackup(), safety)
        desktop.sheets.firstMatch.buttons.matching(NSPredicate(format: "label == %@", "Закрыть настройки")).firstMatch.click()
        XCTAssertTrue(waitForAbsence(desktop.sheets.firstMatch))

        desktop.buttons["desktop.panel"].click()
        XCTAssertTrue(mini.waitForExistence(timeout: 5))
        mini.click()
        try revealArchiveActions(expectingUndo: true)
        clickVisibleMiniControl(undo)
        assertArchiveReview(confirmUndo, current: originalCounts, incoming: localCounts)
        let inverse = try confirmArchiveAndRelaunch(confirmUndo)
        XCTAssertNotEqual(inverse, safety)
        XCTAssertEqual(try Data(contentsOf: dataURL), replacement)
        XCTAssertEqual(try Data(contentsOf: recordsURL), records)
        XCTAssertEqual(try Data(contentsOf: moneyURL), money)
        for file in files { XCTAssertFalse(FileManager.default.fileExists(atPath: file.copy.path)) }
        XCTAssertEqual(try Data(contentsOf: archive), exported)

        // Undo is itself a restore. Its one safety copy must offer the displaced profile.
        desktop.buttons["desktop.settings"].click()
        try revealArchiveActions(expectingUndo: true)
        undo.click()
        assertArchiveReview(confirmUndo, current: localCounts, incoming: originalCounts)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(waitForAbsence(confirmUndo))
        XCTAssertTrue(undo.wait(for: \.isEnabled, toEqual: true, timeout: 4))
        XCTAssertEqual(try singleArchiveBackup(), inverse)
        XCTAssertEqual(try Data(contentsOf: dataURL), replacement)

        // A user can move the backup in Finder while Settings remains open.
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: archiveBackupsDirectory,
                                                                         includingPropertiesForKeys: nil)
            .first { $0.pathExtension == "countdown" })
        let moved = testHome.appendingPathComponent("Moved.countdown")
        let finder = XCUIApplication(bundleIdentifier: "com.apple.finder")
        finder.activate()
        try FileManager.default.moveItem(at: file, to: moved)
        app.activate()
        XCTAssertTrue(waitForAbsence(undo))
        XCTAssertTrue(restore.isHittable)
        finder.activate()
        try FileManager.default.moveItem(at: moved, to: file)
        app.activate()
        XCTAssertTrue(undo.waitForExistence(timeout: 4))
        XCTAssertEqual(try singleArchiveBackup(), inverse)
    }

    private func chooseArchiveForRestore(_ archive: URL) throws {
        let restore = app.buttons["settings.archive.restore"]
        XCTAssertTrue(restore.wait(for: \.isEnabled, toEqual: true, timeout: 4))
        restore.click()
        // The same name can also appear in Apple > Recent Items after a document-open event.
        let picker = app.descendants(matching: .any).matching(identifier: "open-panel").firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        let open = picker.buttons["OKButton"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 4))
        let file = picker.descendants(matching: .any).matching(identifier: archive.lastPathComponent).firstMatch
        if !file.exists {
            try beginNativePathTyping()
            app.typeKey(try currentLayoutShortcutKey("g"), modifierFlags: [.command, .shift])
            let path = app.textFields["PathTextField"]
            XCTAssertTrue(path.waitForExistence(timeout: 3))
            path.click()
            path.typeKey(try currentLayoutShortcutKey("a"), modifierFlags: .command)
            path.typeKey(.delete, modifierFlags: [])
            path.typeText(archive.deletingLastPathComponent().resolvingSymlinksInPath().path)
            path.typeKey(.return, modifierFlags: [])
            XCTAssertTrue(waitForAbsence(path))
            try restorePathInputSourceIfNeeded()
        }
        XCTAssertTrue(file.waitForExistence(timeout: 4))
        file.click()
        XCTAssertTrue(open.wait(for: \.isEnabled, toEqual: true, timeout: 3))
        open.click()
        XCTAssertTrue(waitForAbsence(picker))
    }

    private func openArchiveFromFinder(_ archive: URL) throws {
        // Deliver the same file-open event as Finder, explicitly targeting the isolated test bundle.
        let instances = NSRunningApplication.runningApplications(withBundleIdentifier: "local.countdownmanager.ui-test")
        XCTAssertEqual(instances.count, 1)
        let bundle = try XCTUnwrap(instances.first?.bundleURL)
        try checkArchiveRegistration(bundle)
        let opened = expectation(description: "Open Countdown Archive in isolated app")
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = app.launchArguments
        configuration.environment = app.launchEnvironment
        NSWorkspace.shared.open([archive], withApplicationAt: bundle, configuration: configuration) { target, error in
            XCTAssertNil(error)
            XCTAssertEqual(target?.processIdentifier, instances.first?.processIdentifier)
            opened.fulfill()
        }
        wait(for: [opened], timeout: 8)
    }

    private func assertArchiveReview(_ confirm: XCUIElement, current: [String: Int], incoming: [String: Int]) {
        XCTAssertTrue(confirm.waitForExistence(timeout: 6))
        XCTAssertFalse(confirm.isEnabled, "Every preview requires fresh acknowledgement")
        let checkbox = app.checkBoxes["archive.acknowledge"]
        XCTAssertTrue(checkbox.wait(for: \.isHittable, toEqual: true, timeout: 3))
        XCTAssertTrue([checkbox.title, checkbox.label].contains("Я понимаю, что текущие данные будут заменены"))
        XCTAssertEqual(checkboxValue(checkbox), "0")
        let warning = app.staticTexts["archive.warning"]
        XCTAssertEqual(warning.value as? String, "Все текущие данные будут заменены данными из копии. Списки не объединятся.")
        for (column, counts) in [("current", current), ("incoming", incoming)] {
            for (row, count) in counts {
                let id = "archive.\(column).\(row)"
                XCTAssertEqual(app.staticTexts[id].value as? String, String(count), id)
            }
        }
    }

    private func toggleArchiveAcknowledgement(_ confirm: XCUIElement, expectEnabled: Bool) {
        let checkbox = app.checkBoxes["archive.acknowledge"]
        checkbox.click()
        XCTAssertTrue(confirm.wait(for: \.isEnabled, toEqual: expectEnabled, timeout: 3))
        XCTAssertEqual(checkboxValue(checkbox), expectEnabled ? "1" : "0")
    }

    private func confirmArchiveAndRelaunch(_ confirm: XCUIElement) throws -> Data {
        toggleArchiveAcknowledgement(confirm, expectEnabled: true)
        confirm.click()
        XCTAssertTrue(app.buttons["Показать в Finder"].waitForExistence(timeout: 10))
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 7))
        let safety = try singleArchiveBackup()
        app.launch()
        XCTAssertTrue(app.windows["desktop.window"].waitForExistence(timeout: 5))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dataURL.deletingLastPathComponent()
            .appendingPathComponent(".countdown-restore.json").path))
        XCTAssertEqual(try singleArchiveBackup(), safety)
        return safety
    }

    private var archiveBackupsDirectory: URL {
        dataURL.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CountdownManager Backups")
    }

    private func singleArchiveBackup() throws -> Data {
        let recovery = try FileManager.default.contentsOfDirectory(at: archiveBackupsDirectory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "countdown" }
        XCTAssertEqual(recovery.count, 1)
        return try Data(contentsOf: XCTUnwrap(recovery.first))
    }

    private func checkArchiveRegistration(_ appURL: URL) throws {
        let bundle = try XCTUnwrap(Bundle(url: appURL))
        let info = try XCTUnwrap(bundle.infoDictionary)
        let exported = try XCTUnwrap(info["UTExportedTypeDeclarations"] as? [[String: Any]])
        let identifier = "local.countdownmanager.archive"
        let type = try XCTUnwrap(exported.first { $0["UTTypeIdentifier"] as? String == identifier })
        let tags = try XCTUnwrap(type["UTTypeTagSpecification"] as? [String: [String]])
        XCTAssertEqual(tags["public.filename-extension"], ["countdown"])
        XCTAssertEqual(type["UTTypeConformsTo"] as? [String], ["public.zip-archive"])
        let handlers = try XCTUnwrap(info["CFBundleDocumentTypes"] as? [[String: Any]])
        let handler = try XCTUnwrap(handlers.first { ($0["LSItemContentTypes"] as? [String])?.contains(identifier) == true })
        XCTAssertEqual(handler["CFBundleTypeRole"] as? String, "Viewer")
        XCTAssertEqual(handler["LSHandlerRank"] as? String, "Owner")
        let icon = try XCTUnwrap(handler["CFBundleTypeIconFile"] as? String)
        XCTAssertEqual(type["UTTypeIconFile"] as? String, icon)
        XCTAssertEqual(icon, "CountdownArchive.icns")
        let resource = try XCTUnwrap(bundle.resourceURL).appendingPathComponent(icon)
        XCTAssertNotNil(NSImage(contentsOf: resource))
    }

    private func revealArchiveActions(expectingUndo: Bool = false) throws {
        let entry = app.buttons["settings.archive.restore"]
        XCTAssertTrue(entry.waitForExistence(timeout: 4))
        let undo = app.buttons["settings.archive.undo"]
        if expectingUndo { XCTAssertTrue(undo.waitForExistence(timeout: 4)) }
        let scroll = app.scrollViews.containing(.button, identifier: "settings.archive.restore").firstMatch
        XCTAssertTrue(scroll.waitForExistence(timeout: 3))
        scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).scroll(byDeltaX: 0, deltaY: -700)
        XCTAssertTrue(entry.wait(for: \.isHittable, toEqual: true, timeout: 3))
        XCTAssertTrue(app.buttons["settings.archive.create"].isHittable)
        if expectingUndo {
            XCTAssertTrue(undo.wait(for: \.isHittable, toEqual: true, timeout: 3))
            XCTAssertTrue([undo.title, undo.label].contains("Отменить последнее восстановление"))
        } else {
            XCTAssertFalse(undo.exists)
        }
    }

    func testSettingsDiagnosticArchiveCancelAndSave() throws {
        let originalEvents = try Data(contentsOf: dataURL)
        let destination = testHome.appendingPathComponent("Countdown-Diagnostics.zip")
        app.launch()
        let settings = app.buttons["settings.open"]
        XCTAssertTrue(settings.waitForExistence(timeout: 3))
        settings.click()
        let export = app.buttons["settings.diagnostics"]
        XCTAssertTrue(export.waitForExistence(timeout: 3))
        export.click()
        let panel = app.sheets["save-panel"]
        XCTAssertTrue(panel.waitForExistence(timeout: 3), "The native save sheet must be accessible")
        panel.buttons["CancelButton"].click()
        XCTAssertTrue(waitForAbsence(panel))
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        XCTAssertEqual(try Data(contentsOf: dataURL), originalEvents)
        let exportEnabled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in export.isEnabled }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [exportEnabled], timeout: 3), .completed)

        export.click()
        XCTAssertTrue(panel.waitForExistence(timeout: 3))
        let filename = panel.textFields["saveAsNameTextField"]
        XCTAssertTrue(filename.waitForExistence(timeout: 3))
        XCTAssertTrue(["Countdown-Diagnostics.zip", "Countdown-Diagnostics"].contains(filename.value as? String ?? ""))
        filename.click()
        activateForKeyboardInput()
        try beginNativePathTyping()
        app.typeKey(try currentLayoutShortcutKey("g"), modifierFlags: [.command, .shift])
        let goToFolder = app.sheets["GoToWindow"]
        XCTAssertTrue(goToFolder.waitForExistence(timeout: 3))
        let folder = goToFolder.textFields["PathTextField"]
        XCTAssertTrue(folder.waitForExistence(timeout: 3), "The native Go to Folder field must be accessible")
        folder.click()
        folder.typeKey(try currentLayoutShortcutKey("a"), modifierFlags: .command)
        folder.typeKey(.delete, modifierFlags: [])
        XCTAssertEqual(folder.value as? String, "",
                       "Native Select All and Delete must clear the entire prior path, including autocomplete text")
        recordKeyboardInputSources(phase: "native diagnostic destination before ordinary typing")
        folder.typeText(testHome.path)
        XCTAssertEqual(folder.value as? String, testHome.path)
        folder.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(waitForAbsence(goToFolder))
        try restorePathInputSourceIfNeeded()
        let save = panel.buttons["OKButton"]
        let saveEnabled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in save.isEnabled }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [saveEnabled], timeout: 3), .completed)
        save.click()
        XCTAssertTrue(waitForAbsence(panel))
        let archiveWritten = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            FileManager.default.fileExists(atPath: destination.path)
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [archiveWritten], timeout: 15), .completed)
        XCTAssertEqual(try Data(contentsOf: dataURL), originalEvents)

        let unpacked = testHome.appendingPathComponent("Exported-Diagnostics", isDirectory: true)
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        unzip.arguments = ["-x", "-k", destination.path, unpacked.path]
        unzip.standardOutput = FileHandle.nullDevice
        unzip.standardError = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        unzip.terminationHandler = { _ in finished.signal() }
        try unzip.run()
        guard finished.wait(timeout: .now() + 5) == .success else {
            unzip.terminate()
            XCTFail("Diagnostic archive extraction exceeded its bounded wait")
            return
        }
        XCTAssertEqual(unzip.terminationStatus, 0)
        let payload = unpacked.appendingPathComponent("Countdown-Diagnostics", isDirectory: true)
        let names = Set(try FileManager.default.contentsOfDirectory(atPath: payload.path))
        XCTAssertTrue(names.isSuperset(of: ["summary.txt", "countdown.log"]))
        XCTAssertTrue(names.isSubset(of: ["summary.txt", "countdown.log", "countdown.previous.log"]))
        for name in names {
            let text = try String(contentsOf: payload.appendingPathComponent(name), encoding: .utf8)
            for secret in ["XCUITest Event", "Isolated fixture", "Active fixture subtask", "Completed fixture subtask", testHome.path] {
                XCTAssertFalse(text.contains(secret), "Private fixture content escaped into \(name)")
            }
        }
        XCTAssertEqual(try Data(contentsOf: dataURL), originalEvents)
        let archiveEvidence = XCTAttachment(data: try Data(contentsOf: destination), uniformTypeIdentifier: "public.zip-archive")
        archiveEvidence.name = "Actual isolated native diagnostic export"
        archiveEvidence.lifetime = .keepAlways
        add(archiveEvidence)
    }

    private var root: XCUIElement {
        app.descendants(matching: .any)["root.window"]
    }

    private func openEditor(_ id: String? = nil) {
        let edit = app.buttons["event.edit.\(id ?? eventID)"]
        XCTAssertTrue(edit.waitForExistence(timeout: 3))
        for _ in 0..<4 where !edit.isHittable { app.scrollViews["event.list"].swipeUp() }
        XCTAssertTrue(edit.isHittable)
        edit.click()
        XCTAssertTrue(app.textFields["editor.title"].waitForExistence(timeout: 3))
    }

    private func openEmojiPresets() {
        let toggle = app.buttons["editor.emoji.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 3))
        revealInEditor(toggle)
        toggle.click()
        XCTAssertTrue(app.buttons["editor.emoji.preset.1f389"].waitForExistence(timeout: 3))
    }

    private func revealInEditor(_ element: XCUIElement, fullyInViewport: Bool = false) {
        waitForInputSourceHUDToDisappear()
        let scroll = app.scrollViews["editor.scroll"]
        if fullyInViewport {
            for _ in 0..<4 {
                let viewport = scroll.frame
                let target = element.frame
                if viewport.contains(target) && element.isHittable { break }
                waitForInputSourceHUDToDisappear()
                if target.minY < viewport.minY {
                    scroll.swipeDown()
                } else {
                    scroll.swipeUp()
                }
            }
            waitForInputSourceHUDToDisappear()
            XCTAssertTrue(scroll.frame.contains(element.frame), "Editor target must be fully inside the scroll viewport before interaction")
            XCTAssertTrue(element.isHittable)
            return
        }
        for _ in 0..<3 where !element.isHittable {
            waitForInputSourceHUDToDisappear()
            scroll.swipeDown()
        }
        for _ in 0..<4 where !element.isHittable {
            waitForInputSourceHUDToDisappear()
            scroll.swipeUp()
        }
        waitForInputSourceHUDToDisappear()
        XCTAssertTrue(element.isHittable)
    }

    private func replace(_ field: XCUIElement, with value: String) {
        field.click()
        field.typeKey(.rightArrow, modifierFlags: .command)
        field.typeKey(.delete, modifierFlags: .command)
        field.typeText(value)
        XCTAssertEqual(field.value as? String, value)
    }

    private func waitForLabel(_ element: XCUIElement, containing text: String) -> Bool {
        XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", text), object: element)], timeout: 3) == .completed
    }

    private func assertNoFeaturedHeading(_ heading: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let absent = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: heading)
        XCTAssertEqual(XCTWaiter.wait(for: [absent], timeout: 3), .completed,
                       "An unfavorited event must not retain the large-card heading", file: file, line: line)
    }

    private func waitForValue(_ element: XCUIElement, equals value: String) -> Bool {
        XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", value), object: element
        )], timeout: 3) == .completed
    }

    private func waitForFavorite(_ expected: String?) -> Bool {
        let predicate = NSPredicate { _, _ in
            guard let bytes = try? Data(contentsOf: self.dataURL),
                  let json = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any] else { return false }
            return json["primaryID"] as? String == expected
        }
        return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: nil)], timeout: 3) == .completed
    }

    private func waitForAbsence(_ element: XCUIElement) -> Bool {
        XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)], timeout: 3) == .completed
    }

    private var dataURL: URL {
        testHome.appendingPathComponent("Application Support/CountdownManager/countdowns.json")
    }

    private var recordsURL: URL { dataURL.deletingLastPathComponent().appendingPathComponent("records.json") }

    private func persistedRecords() throws -> [[String: Any]] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: recordsURL)) as? [[String: Any]])
    }

    private func waitForRecordTitles(_ expected: [String]) -> Bool {
        let predicate = NSPredicate { _, _ in
            guard let bytes = try? Data(contentsOf: self.recordsURL),
                  let records = try? JSONSerialization.jsonObject(with: bytes) as? [[String: Any]] else { return false }
            return records.compactMap { $0["title"] as? String } == expected
        }
        return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: nil)], timeout: 3) == .completed
    }

    private func persistedItems() throws -> [[String: Any]] {
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: dataURL)) as? [String: Any])
        return try XCTUnwrap(json["items"] as? [[String: Any]])
    }

    private func writeItems(_ items: [[String: Any]], primaryID: String?) throws {
        var json: [String: Any] = ["items": items]
        if let primaryID { json["primaryID"] = primaryID }
        try JSONSerialization.data(withJSONObject: json)
            .write(to: dataURL, options: .atomic)
    }

    private func writeFixture() throws {
        let support = testHome.appendingPathComponent("Application Support/CountdownManager", isDirectory: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        let fixture: [String: Any] = [
            "primaryID": eventID,
            "items": [[
                "id": eventID,
                "title": "XCUITest Event",
                "note": "Isolated fixture",
                "date": ["year": 2099, "month": 12, "day": 31],
                "emoji": "🎉",
                "subtasks": [
                    ["id": activeSubtaskID, "text": "Active fixture subtask", "isCompleted": false],
                    ["id": completedSubtaskID, "text": "Completed fixture subtask", "isCompleted": true]
                ]
            ]]
        ]
        let data = try JSONSerialization.data(withJSONObject: fixture, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: support.appendingPathComponent("countdowns.json"), options: .atomic)
    }
}
