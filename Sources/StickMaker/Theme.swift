import SwiftUI

enum Appearance: String, CaseIterable {
    case system, light, dark

    var name: String {
        switch self {
        case .system: "Match Mac"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    /// Set on the whole app, so alerts and Settings follow along too.
    @MainActor func apply() {
        NSApplication.shared.appearance =
            switch self {
            case .system: nil
            case .light: NSAppearance(named: .aqua)
            case .dark: NSAppearance(named: .darkAqua)
            }
    }
}

enum Theme: String, CaseIterable {
    case indigo, midnight, ocean, forest, sunset, rose, graphite, plain

    var name: String { rawValue.capitalized }

    /// Deep, main and end colour of the backdrop. Nil means the regular Mac window.
    var palette: Palette? {
        switch self {
        case .indigo: Palette((0.10, 0.12, 0.34), (0.36, 0.27, 0.78), (0.10, 0.42, 0.72))
        case .midnight: Palette((0.03, 0.04, 0.10), (0.08, 0.13, 0.32), (0.16, 0.20, 0.44))
        case .rose: Palette((0.25, 0.07, 0.20), (0.66, 0.24, 0.48), (0.50, 0.30, 0.68))
        case .ocean: Palette((0.03, 0.15, 0.30), (0.05, 0.40, 0.66), (0.06, 0.50, 0.56))
        case .sunset: Palette((0.24, 0.08, 0.28), (0.66, 0.22, 0.42), (0.74, 0.36, 0.20))
        case .forest: Palette((0.04, 0.17, 0.16), (0.12, 0.40, 0.28), (0.36, 0.46, 0.18))
        case .graphite: Palette((0.10, 0.11, 0.13), (0.27, 0.29, 0.34), (0.36, 0.39, 0.44))
        case .plain: nil
        }
    }
}

struct Palette: Equatable {
    let deep, main, end: Color

    init(_ deep: (Double, Double, Double), _ main: (Double, Double, Double), _ end: (Double, Double, Double)) {
        func color(_ rgb: (Double, Double, Double)) -> Color { Color(red: rgb.0, green: rgb.1, blue: rgb.2) }
        (self.deep, self.main, self.end) = (color(deep), color(main), color(end))
    }

    private init(deep: Color, main: Color, end: Color) { (self.deep, self.main, self.end) = (deep, main, end) }

    static let finished = Palette((0.03, 0.22, 0.26), (0.08, 0.48, 0.42), (0.16, 0.52, 0.34))
    static let failed = Palette((0.24, 0.07, 0.18), (0.62, 0.18, 0.26), (0.56, 0.27, 0.14))

    /// Same colours the other way round, so starting work visibly shifts the backdrop.
    var swapped: Palette { Palette(deep: deep, main: end, end: main) }

    /// One diagonal sweep, so no bright spot sits behind the icon.
    func mesh(_ scheme: ColorScheme) -> [Color] {
        if scheme == .light {
            let pale = main.mix(with: .white, by: 0.88)
            let soft = main.mix(with: .white, by: 0.76)
            let mid = main.mix(with: .white, by: 0.62)
            let last = end.mix(with: .white, by: 0.58)
            return [.white, pale, soft, pale, soft, mid, soft, mid, last]
        }
        let dark = deep.mix(with: .black, by: 0.35)
        let soft = deep.mix(with: main, by: 0.45)
        return [dark, deep, soft, deep, soft, main, soft, main, end]
    }
}

struct SettingsView: View {
    @AppStorage("appearance") private var appearance = Appearance.dark
    @AppStorage("theme") private var theme = Theme.indigo

    var body: some View {
        Form {
            Picker("Appearance", selection: $appearance) {
                ForEach(Appearance.allCases, id: \.self) { Text($0.name) }
            }
            .pickerStyle(.segmented)
            Section("Theme") {
                HStack { ForEach(Theme.allCases, id: \.self) { swatch($0).frame(maxWidth: .infinity) } }
                    .padding(.vertical, 6)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func swatch(_ option: Theme) -> some View {
        Button {
            theme = option
        } label: {
            VStack(spacing: 6) {
                Circle()
                    .fill(
                        option.palette.map {
                            AnyShapeStyle(
                                LinearGradient(colors: [$0.deep, $0.main, $0.end], startPoint: .topLeading, endPoint: .bottomTrailing))
                        }
                            ?? AnyShapeStyle(.background)
                    )
                    .overlay { Circle().strokeBorder(.separator) }
                    .frame(width: 34, height: 34)
                    .padding(4)
                    .overlay { if theme == option { Circle().strokeBorder(.primary, lineWidth: 2) } }
                Text(option.name).font(.caption)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(theme == option ? .isSelected : [])
    }
}
