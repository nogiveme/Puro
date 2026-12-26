import SwiftUI

struct ConvertedAmountHint: View {
    @Environment(\.displayCurrency) private var money
    let cny: Double?

    var body: some View {
        if money.currency != .cny, let cny, cny.isFinite {
            Text("≈ \(money.formatted(cny))")
                .appNumber(13, weight: .regular)
                .foregroundStyle(Color.appSecondaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }
}
