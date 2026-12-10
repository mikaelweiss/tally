import SwiftUI

public enum Currencies {
    public static let common = ["USD", "EUR", "GBP", "CAD", "AUD", "NZD", "CHF", "SEK", "NOK", "DKK", "JPY", "INR", "MXN", "BRL", "ZAR"]

    public static func name(_ code: String) -> String {
        Locale.current.localizedString(forCurrencyCode: code) ?? code
    }
}

public struct CurrencyPicker: View {
    @Binding private var selection: String

    public init(selection: Binding<String>) {
        _selection = selection
    }

    public var body: some View {
        Picker("Currency", selection: $selection) {
            ForEach(Currencies.common.contains(selection) ? Currencies.common : [selection] + Currencies.common, id: \.self) {
                Text(Currencies.name($0)).tag($0)
            }
        }
    }
}
