import DesignSystem
import SwiftUI

/// The gallery's one window: the demos down the side, how they play along the top, the picked demo
/// under it.
struct GalleryWindow: View {
    @State private var demo = Demo.timings
    @State private var speed = Motion.Playback.speed
    @State private var reduced = false
    @State private var look = Look.system
    @Namespace private var sidebarSpace

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Palette.hairline.frame(width: 1)
            VStack(spacing: 0) {
                controls
                Palette.hairline.frame(height: 1)
                ScrollView {
                    demo.view
                        .padding(Metrics.inset)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                // Drawn again when the speed or Reduce Motion changes: a view keeps the timing it asked for.
                .id(Run(demo: demo, speed: speed, reduced: reduced))
            }
            .background(Palette.background)
        }
        .frame(minWidth: 820, minHeight: 480)
        .preferredColorScheme(look.scheme)
        .onAppear {
            reduced = Motion.Playback.isReduced
            Motion.Playback.reducedOverride = reduced
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            Highlight(demo) { lit in
                ForEach(Demo.allCases) { item in
                    GalleryRow(title: item.title, selected: item == lit, color: Palette.sidebarSelected) { demo = item }
                }
            }
        }
        .selectionHost(sidebarSpace)
        .padding(8)
        .frame(width: 200)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Palette.sidebar)
    }

    private var controls: some View {
        HStack(spacing: Space.medium) {
            Text(demo.title)
                .textRole(.title)
                .foregroundStyle(Palette.text)
                .lineLimit(1)
            Spacer(minLength: Space.small)
            Segmented(selection: speedChoice, options: [1, 0.5, 0.25, 0.1]) { Self.speedTitle($0) }
            Segmented(selection: reducedChoice, options: [false, true]) {
                $0 ? tr("Reduced", "줄임") : tr("Full motion", "전체 동작")
            }
            Segmented(selection: $look, options: Look.allCases) { $0.title }
        }
        .padding(.horizontal, Metrics.inset)
        .frame(height: Metrics.band)
    }

    /// Sets the run's speed before the demo is drawn again, so the new one asks for its timings at it.
    private var speedChoice: Binding<Double> {
        Binding {
            speed
        } set: { new in
            Motion.Playback.speed = new
            speed = new
        }
    }

    /// The gallery always answers for Reduce Motion itself, so both ways can be seen on any Mac. This
    /// switches Tact's own code. What SwiftUI reduces by itself still follows the Mac's setting.
    private var reducedChoice: Binding<Bool> {
        Binding {
            reduced
        } set: { new in
            Motion.Playback.reducedOverride = new
            reduced = new
        }
    }

    private static func speedTitle(_ speed: Double) -> String {
        speed == 1 ? "1×" : "1/\(Int((1 / speed).rounded()))"
    }
}

/// What the picked demo is drawn for: another demo, speed or Reduce Motion is another drawing.
private struct Run: Hashable {
    let demo: Demo
    let speed: Double
    let reduced: Bool
}

/// The window in the Mac's appearance, or held light or dark.
enum Look: CaseIterable {
    case system, light, dark

    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    var title: String {
        switch self {
        case .system: tr("Auto", "자동")
        case .light: tr("Light", "밝게")
        case .dark: tr("Dark", "어둡게")
        }
    }
}

/// A list row as the app's lists draw one: the shade under the pointer, the press, and the picked row's
/// background, which `Highlight` slides. It stands in for the app's own row until that is a shared part.
struct GalleryRow: View {
    let title: String
    let selected: Bool
    let color: Color
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .textRole(.body)
                .foregroundStyle(Palette.text)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: Metrics.row)
                .background {
                    if selected {
                        SelectionBackground(color, radius: Radius.row)
                            .transition(.identity)
                    } else {
                        RoundedRectangle(cornerRadius: Radius.row).fill(hovering ? Palette.rowHover : .clear)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle(radius: Radius.row))
        .onHover { hovering = $0 }
        .animation(Motion.hovering(hovering), value: hovering)
        // Under the other rows, so the highlight doesn't cover the names it slides past.
        .zIndex(selected ? -1 : 0)
    }
}
