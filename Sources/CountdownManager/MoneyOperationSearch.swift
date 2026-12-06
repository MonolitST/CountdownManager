import CountdownCore
import Foundation

package struct MoneyOperationSearch {
    private let query: String
    private let amount: (value: Int64, kind: MoneyOperation.Kind?)?

    package var isActive: Bool { !query.isEmpty }

    package init(_ query: String, locale: Locale = AppText.language.locale) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        self.query = trimmed
        amount = Self.parseAmount(trimmed, locale: locale)
    }

    package func matches(in operations: [MoneyOperation], kind: MoneyOperation.Kind?) -> [MoneyOperation] {
        guard isActive else { return [] }
        return operations.filter { operation in
            guard kind == nil || kind == operation.kind else { return false }
            if operation.note.localizedCaseInsensitiveContains(query) { return true }
            guard let amount else { return false }
            return amount.value == operation.amount && (amount.kind == nil || amount.kind == operation.kind)
        }
    }

    private static func parseAmount(_ query: String, locale: Locale) -> (value: Int64, kind: MoneyOperation.Kind?)? {
        var number = query[...]
        let kind: MoneyOperation.Kind?
        switch number.first {
        case "-", "−":
            kind = .expense
            number = number.dropFirst()
        case "+":
            kind = .income
            number = number.dropFirst()
        default:
            kind = nil
        }

        let trimmed = number.trimmingCharacters(in: .whitespaces)
        let digits = stripCurrency(trimmed).trimmingCharacters(in: .whitespaces)
        if let value = MoneyAmount.parse(digits) { return (value, kind) }

        // English currency formatting uses commas to group thousands. Try that syntax
        // after the editor's ordinary comma-decimal syntax, with the same grouping validation.
        guard locale.groupingSeparator == ",", digits.contains(","), !digits.hasPrefix(","), !digits.hasSuffix(","),
              !digits.contains(where: \.isWhitespace),
              let value = MoneyAmount.parse(digits.replacingOccurrences(of: ",", with: " ")) else { return nil }
        return (value, kind)
    }

    private static func stripCurrency(_ text: String) -> Substring {
        if text.hasSuffix("₽") { return text.dropLast() }
        if text.uppercased().hasPrefix("RUB") { return text.dropFirst(3) }
        return text[...]
    }
}
