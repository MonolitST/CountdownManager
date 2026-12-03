import CountdownCore
import CountdownManagerUI
import Foundation

@MainActor
func testMoneyStorePersistenceAndRecovery(in directory: URL) async throws {
    let files = FileManager.default
    let url = directory.appendingPathComponent("money.json")
    let now = Date()
    let today = Day(now)
    let store = MoneyStore(fileURL: url, now: { now })
    precondition(store.isLoading && !store.canMutate && store.operations.isEmpty)
    await store.load()
    precondition(!store.isLoading && !store.isUnavailable && store.canMutate)
    precondition(!files.fileExists(atPath: url.path), "Loading a new ledger must not create the file")

    let expense = try MoneyOperation(kind: .expense, day: today, amount: 1_550, note: "Кофе")
    let income = try MoneyOperation(kind: .income, day: today, amount: 3_000, note: "Возврат")
    let tomorrow = MoneyLedger.adjacentDay(today, by: 1)!
    let future = try MoneyOperation(kind: .income, day: tomorrow, amount: 3_000)
    let rejectedFuture = await store.insert(future)?.value ?? false
    precondition(!rejectedFuture && store.operations.isEmpty && store.error == AppText.string("money.error.futureDate"))
    store.clearError()
    precondition(store.error == nil)
    let insert = store.insert(expense)
    precondition(insert != nil && store.isSaving && !store.canMutate && store.operations.isEmpty,
                 "Insert must reserve its write before the accepting interaction returns")
    precondition(store.insert(income) == nil, "A second write must not overtake admission")
    let inserted = await insert?.value ?? false
    let rejectedDuplicate = await store.insert(expense)?.value ?? false
    precondition(inserted && !rejectedDuplicate && store.operations == [expense])
    let rejectedMissing = await store.update(income, replacing: income)?.value ?? false
    precondition(!rejectedMissing && store.operations == [expense], "An edit must never create a deleted or missing identity")
    let savedIncome = await store.insert(income)?.value ?? false
    precondition(savedIncome && store.operations == [income, expense])

    let changed = try MoneyOperation(id: expense.id, kind: .expense, day: today, amount: 1_555, note: "Чай")
    let edit = store.update(changed, replacing: expense)
    precondition(edit != nil && store.isSaving && store.operations == [income, expense],
                 "Edit must be pending immediately, with the last committed rows still visible")
    let didEdit = await edit?.value ?? false
    precondition(didEdit && store.operations == [income, changed])
    let snapshot = MoneyRepository(fileURL: url)
    let durableOperations = try await snapshot.load()
    precondition(durableOperations == [income, changed])

    let externalEdit = try MoneyOperation(id: changed.id, kind: changed.kind, day: changed.day,
                                          amount: 1_650, note: "Другой редактор")
    try await snapshot.save([income, externalEdit])
    let staleDraft = try MoneyOperation(id: changed.id, kind: changed.kind, day: changed.day,
                                        amount: 1_750, note: "Старый черновик")
    let rejectedSave = await store.update(staleDraft, replacing: changed)?.value ?? false
    precondition(!rejectedSave && store.operations == [income, changed])
    precondition(store.isUnavailable && !store.canMutate && store.error == AppText.string("money.error.changed"))
    store.clearError()
    precondition(store.error != nil, "Dismissal must not hide the unavailability warning")
    await store.load()
    precondition(store.canMutate && store.operations == [income, externalEdit] && store.error == nil)
    let rejectedRetry = await store.update(staleDraft, replacing: changed)?.value ?? false
    let rejectedStaleDeletion = await store.remove(changed)?.value ?? false
    let rejectedDifferentID = await store.update(income, replacing: externalEdit)?.value ?? false
    precondition(!rejectedRetry && !rejectedStaleDeletion && !rejectedDifferentID)
    precondition(store.operations == [income, externalEdit] && store.error == AppText.string("money.error.operationChanged"))
    let unchangedExternalSnapshot = try await snapshot.load()
    precondition(unchangedExternalSnapshot == [income, externalEdit])

    let movedSnapshot = directory.appendingPathComponent("money.original.json")
    try files.moveItem(at: url, to: movedSnapshot)
    try files.createDirectory(at: url, withIntermediateDirectories: false)
    let witness = url.appendingPathComponent("original.txt")
    let witnessBytes = Data("Existing directory contents".utf8)
    try witnessBytes.write(to: witness)
    let rejectedDirectory = await store.remove(externalEdit)?.value ?? false
    precondition(!rejectedDirectory && store.operations == [income, externalEdit])
    precondition(store.isUnavailable && !store.canMutate && store.error == AppText.string("money.error.read"))
    let retainedWitness = try Data(contentsOf: witness)
    precondition(retainedWitness == witnessBytes, "A failed inspection must preserve all contents of the replacement")
    try files.moveItem(at: url, to: directory.appendingPathComponent("replacement"))
    try files.moveItem(at: movedSnapshot, to: url)
    await store.load()
    precondition(store.canMutate && store.operations == [income, externalEdit] && store.error == nil)

    let corruptBytes = Data("broken money file".utf8)
    try corruptBytes.write(to: url, options: .atomic)
    await store.load()
    precondition(store.isUnavailable && store.error == AppText.string("money.error.read"))
    let rejectedUnreadable = await store.insert(expense)?.value ?? false
    let retainedBytes = try Data(contentsOf: url)
    precondition(!rejectedUnreadable && retainedBytes == corruptBytes && store.operations == [income, externalEdit])

    let restoredBytes = try JSONEncoder().encode([externalEdit])
    try restoredBytes.write(to: url, options: .atomic)
    await store.load()
    let deletion = store.remove(externalEdit)
    precondition(deletion != nil && store.isSaving && !store.canMutate && store.operations == [externalEdit],
                 "Quit must see a confirmed deletion before its write task runs")
    let removed = await deletion?.value ?? false
    precondition(removed && store.operations.isEmpty && !store.isSaving)

    try await testMoneyWriteFailureCanRetry(in: directory.appendingPathComponent("retry"), operation: expense, now: now)
    print("PASS money store: committed state, exact identities, future-date guard, read safety and write retry")
}

@MainActor
private func testMoneyWriteFailureCanRetry(in directory: URL, operation: MoneyOperation, now: Date) async throws {
    let files = FileManager.default
    let path = directory.appendingPathComponent("money.json")
    let store = MoneyStore(fileURL: path, now: { now })
    await store.load()
    try Data("Blocks the ledger directory".utf8).write(to: directory)
    let rejected = await store.insert(operation)?.value ?? false
    precondition(!rejected && store.operations.isEmpty && store.canMutate && !store.isSaving)
    precondition(store.error == AppText.string("money.error.write"))
    try files.removeItem(at: directory)
    let committed = await store.insert(operation)?.value ?? false
    precondition(committed && store.operations == [operation] && store.error == nil)
}
