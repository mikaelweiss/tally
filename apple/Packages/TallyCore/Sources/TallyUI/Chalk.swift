import SwiftUI

/// A chalk drawing with one colored stroke.
public struct ChalkIcon: View {
    public enum Drawing: String, Sendable {
        case time, reports, invoices, projects, team, settings

        fileprivate var asset: String {
            self == .time ? "tally-small" : "nav-\(rawValue)"
        }
    }

    private let drawing: Drawing
    private let size: CGFloat
    private let tint: Color?

    /// - Parameter tint: The colored stroke. Pass `nil` to draw every stroke in the foreground style.
    public init(_ drawing: Drawing, size: CGFloat = 17, tint: Color? = .tallyAccent) {
        self.drawing = drawing
        self.size = size
        self.tint = tint
    }

    public var body: some View {
        ZStack {
            ChalkImage(drawing.asset)
            if let tint {
                ChalkImage("\(drawing.asset)-tint").foregroundStyle(tint)
            } else {
                ChalkImage("\(drawing.asset)-tint")
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The five marks on their own, for empty screens.
public struct TallyDrawing: View {
    private let height: CGFloat

    public init(height: CGFloat = 52) {
        self.height = height
    }

    public var body: some View {
        ZStack {
            ChalkImage("tally-large").foregroundStyle(Color.tallyTertiary)
            ChalkImage("tally-large-tint").foregroundStyle(Color.tallyAccent)
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// One chalk mark for each hour. Every fifth crosses the four before it, and the hour in progress is a faint mark that fills up.
public struct HourMarks: View {
    private let minutes: Int64
    private let height: CGFloat
    private let tint: Color

    public init(minutes: Int64, height: CGFloat = 20, tint: Color = .tallyAccent) {
        self.minutes = minutes
        self.height = height
        self.tint = tint
    }

    public var body: some View {
        HStack(spacing: height * 0.38) {
            ForEach(Array(MarkGroup.groups(minutes: minutes).enumerated()), id: \.offset) { _, group in
                MarkGroupView(group: group, height: height, tint: tint)
            }
        }
        .frame(height: height, alignment: .leading)
        .accessibilityHidden(true)
    }
}

struct MarkGroup: Equatable {
    /// Marks in this group, 1 through 5.
    let count: Int
    /// How much of the last mark is drawn, 0 through 1.
    let lastFraction: Double

    static func groups(minutes: Int64) -> [MarkGroup] {
        guard minutes > 0 else { return [] }
        let full = Int(minutes / 300)
        let rest = minutes % 300
        var groups = Array(repeating: MarkGroup(count: 5, lastFraction: 1), count: full)
        if rest > 0 {
            let partial = rest % 60
            groups.append(MarkGroup(
                count: Int((rest + 59) / 60),
                lastFraction: partial == 0 ? 1 : Double(partial) / 60
            ))
        }
        return groups
    }
}

private struct MarkGroupView: View {
    let group: MarkGroup
    let height: CGFloat
    let tint: Color

    /// The artwork is drawn on a 52 by 40 board with 5.5 of margin for the slash, and marks 10.5 apart.
    private var scale: CGFloat {
        height / 40
    }

    private var inkWidth: CGFloat {
        group.count >= 4 ? 41 : CGFloat(group.count - 1) * 10.5 + 9.6
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(1 ... group.count, id: \.self) { index in
                let drawn = index == group.count ? max(0.12, group.lastFraction) : 1
                ZStack {
                    if drawn < 1 {
                        mark(index).opacity(0.3)
                    }
                    mark(index).mask(alignment : index == 5 ? .leading : .bottom) {
                        Rectangle().frame(
                            width: index == 5 ? 52 * scale * drawn: nil,
                            height: index == 5 ? nil : height * drawn
                        )
                    }
                }
                .foregroundStyle(index == 5 ? AnyShapeStyle(tint) : AnyShapeStyle(.foreground))
            }
        }
        .offset(x: -5.5 * scale)
        .frame(width: inkWidth * scale, height: height, alignment: .topLeading)
    }

    /// Small marks are drawn twice, slightly apart, because the chalk texture gets too thin to see.
    private func mark(_ index: Int) -> some View {
        let image = ChalkImage("mark-\(index)").frame(width: 52 * scale, height: height)
        return ZStack {
            image
            if height < 30 {
                image.offset(x: index == 5 ? 0 : 0.5, y: index == 5 ? 0.5 : 0)
            }
        }
    }
}

struct ChalkImage: View {
    private let name: String

    init(_ name: String) {
        self.name = name
    }

    var body: some View {
        Image(name, bundle: .module)
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
    }
}

#if os(macOS)
    @MainActor
    public extension NSImage {
        /// The menu bar symbol. macOS tints it to match the menu bar.
        static let tallyMenuBar: NSImage = {
            let size = NSSize(width: 20, height: 15)
            let image = NSImage(size: size, flipped: false) { rect in
                for name in ["tally-small", "tally-small-tint"] {
                    Bundle.module.image(forResource: name)?.draw(in: rect)
                }
                return true
            }
            image.isTemplate = true
            image.accessibilityDescription = "Tally"
            return image
        }()
    }
#endif

#if os(iOS)
    @MainActor
    public extension ChalkIcon {
        /// A tab bar can only show images, so the selected one is drawn with its color already in place.
        static func tabImage(_ drawing: Drawing, isSelected: Bool, scheme: ColorScheme) -> Image {
            let renderer = ImageRenderer(
                content: ChalkIcon(drawing, size: 24, tint: isSelected ? .tallyAccent : nil)
                    .foregroundStyle(isSelected ? Color.tallyText : .tallySecondary)
                    .environment(\.colorScheme, scheme)
            )
            renderer.scale = 3
            guard let image = renderer.uiImage else { return Image(systemName: "circle") }
            return Image(uiImage: image.withRenderingMode(isSelected ? .alwaysOriginal : .alwaysTemplate))
        }
    }

    /// The app icon, for screens inside the app.
    public struct AppIconDrawing: View {
        private let size: CGFloat

        public init(size: CGFloat) {
            self.size = size
        }

        public var body: some View {
            ZStack {
                ChalkImage("tally-large").foregroundStyle(Color(light: 0xF5F8FC, dark: 0xF5F8FC))
                ChalkImage("tally-large-tint").foregroundStyle(Color(light: 0x8CC4FF, dark: 0x8CC4FF))
            }
            .frame(width: size * 0.72)
            .frame(width: size, height: size)
            .background(
                LinearGradient(colors: [Color(light: 0x2A5B99, dark: 0x2A5B99), Color(light: 0x173356, dark: 0x173356)], startPoint: .top, endPoint: .bottom),
                in: RoundedRectangle(cornerRadius: size * 0.2237, style: .continuous)
            )
            .accessibilityHidden(true)
        }
    }
#endif
