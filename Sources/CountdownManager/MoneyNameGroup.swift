import CountdownCore
import Foundation

/// A read-only projection of the operations in one day or period.
package struct MoneyNameGroup: Identifiable, Equatable {
    package struct ID: Hashable {
        package let kind: MoneyOperation.Kind
        package let normalizedName: String

        package init(_ operation: MoneyOperation) {
            self.init(kind: operation.kind, name: cleaned(operation.note))
        }

        fileprivate init(kind: MoneyOperation.Kind, name: String) {
            self.kind = kind
            normalizedName = name.folding(options: .caseInsensitive, locale: nil)
        }
    }

    package let id: ID
    package let title: String
    package let amount: Int64
    package let operations: [MoneyOperation]
    package let share: Double
    package var kind: MoneyOperation.Kind { id.kind }

    package static func groups(_ operations: [MoneyOperation]) -> [MoneyNameGroup] {
        let totals = MoneyTotals(operations)
        var order: [ID] = []
        var rows: [ID: [MoneyOperation]] = [:]
        for operation in operations {
            let key = ID(operation)
            if rows[key] == nil { order.append(key) }
            rows[key, default: []].append(operation)
        }
        let unnamed = AppText.string("money.spending.unnamed")
        return order.compactMap { key in
            guard let members = rows[key], let first = members.first else { return nil }
            let amount = members.reduce(Int64.zero) { $0 + $1.amount }
            let total = key.kind == .expense ? totals.expenses : totals.income
            var title = key.normalizedName.isEmpty ? unnamed : displayName(first, members: members)
            if key == ID(kind: key.kind, name: unnamed), rows[ID(kind: key.kind, name: "")] != nil {
                let locale = AppText.language.locale
                // A user may also have typed a quoted version of the placeholder.
                repeat {
                    title = (locale.quotationBeginDelimiter ?? "\"") + title + (locale.quotationEndDelimiter ?? "\"")
                } while rows[ID(kind: key.kind, name: title)] != nil
            }
            return MoneyNameGroup(id: key, title: title, amount: amount,
                                  operations: members, share: Double(amount) / Double(total))
        }
    }

    package func percentage(locale: Locale) -> String {
        let style = FloatingPointFormatStyle<Double>.Percent().precision(.fractionLength(0...1)).locale(locale)
        if share < 0.001 { return "<" + 0.001.formatted(style) }
        if share > 0.999 && share < 1 { return ">" + 0.999.formatted(style) }
        return share.formatted(style)
    }

    private static func cleaned(_ note: String) -> String {
        note.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func displayName(_ first: MoneyOperation, members: [MoneyOperation]) -> String {
        let name = cleaned(first.note)
        // Preserve deliberate spellings such as iPhone or IKEA when everyone uses the same case.
        if members.dropFirst().allSatisfy({ cleaned($0.note) == name }) { return name }
        let lower = name.lowercased()
        let proposed = lower.prefix(1).uppercased() + lower.dropFirst()
        // Uppercasing a dotless ı, for example, can point to another group.
        return ID(kind: first.kind, name: proposed) == ID(first) ? proposed : name
    }
}
