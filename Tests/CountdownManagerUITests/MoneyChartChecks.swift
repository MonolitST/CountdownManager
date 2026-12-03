import CountdownManagerUI
import Foundation

func testMoneyChartScale() {
    precondition(MoneyChartScale(maximum: 0).ticks == [300, 200, 100, 0])
    for amount in [1, 2, 3, 8, 100] as [Int64] {
        let scale = MoneyChartScale(maximum: amount)
        precondition(scale.ticks == scale.ticks.map { $0.rounded() }, "ticks must be whole kopecks")
        precondition(Set(scale.ticks).count == 4 && scale.fraction(for: amount) <= 1)
    }
    let scale = MoneyChartScale(maximum: 3_000_000)
    precondition(scale.fraction(for: 300_000) == 0.1)
    precondition(scale.fraction(for: 3_000_000) == 1)
    print("PASS money charts: distinct whole-kopeck ticks and proportional marks")
}
