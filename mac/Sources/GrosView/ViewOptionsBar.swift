import SwiftUI

enum ViewMode: String {
    case thumbnails, details, list
}

/// UserDefaults keys and limits for the content view options, shared by the grid and its bottom bar.
enum ViewOption {
    static let mode = "viewMode"
    static let thumbnailSize = "thumbnailSize"
    static let lockGrid = "lockGrid"
    static let tiles = "tiles"
    static let thumbnailOnly = "thumbnailOnly"
    static let spacing = "gridSpacing"

    static let sizeRange: ClosedRange<Double> = 64...320
    static let defaultSize = 140.0
    static let spacingRange: ClosedRange<Double> = 0...64
    static let defaultSpacing = 8.0
}

/// Bottom bar of the content area: item count, thumbnail size, grid lock, view mode, spacing and display options.
struct ViewOptionsBar: View {
    let browser: Browser
    @AppStorage(ViewOption.mode) private var mode = ViewMode.thumbnails
    @AppStorage(ViewOption.thumbnailSize) private var size = ViewOption.defaultSize
    @AppStorage(ViewOption.lockGrid) private var lockGrid = false
    @AppStorage(ViewOption.tiles) private var tiles = false
    @AppStorage(ViewOption.thumbnailOnly) private var thumbnailOnly = false
    @AppStorage(ViewOption.spacing) private var spacing = ViewOption.defaultSpacing

    /// On a narrow window the sliders shrink and the count is cut short; nothing wraps.
    var body: some View {
        HStack(spacing: 10) {
            if let notice = browser.notice {
                Label(notice, systemImage: "exclamationmark.triangle.fill")
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(.orange)
                    .lineLimit(1)
            } else {
                Text(summary)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            Spacer(minLength: 0)

            Group {
                Button("Reducir miniaturas", systemImage: "minus") { resize(by: -24) }
                Slider(value: $size, in: ViewOption.sizeRange)
                    .frame(minWidth: 50, maxWidth: 140)
                Button("Ampliar miniaturas", systemImage: "plus") { resize(by: 24) }
            }
            .buttonStyle(.borderless)
            .disabled(mode == .list)

            separator

            Toggle(isOn: $lockGrid) {
                Label("Bloquear cuadrícula", systemImage: "squareshape.split.3x3")
            }
            .toggleStyle(.button)
            .help("Bloquear cuadrícula: columnas completas que llenan el ancho")
            .disabled(mode == .list)

            separator

            Picker("Vista", selection: $mode) {
                Label("Miniaturas", systemImage: "square.grid.3x2.fill").tag(ViewMode.thumbnails)
                Label("Detalles", systemImage: "rectangle.grid.1x2.fill").tag(ViewMode.details)
                Label("Lista", systemImage: "list.bullet").tag(ViewMode.list)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            separator

            Group {
                Button("Reducir espaciado", systemImage: "arrow.right.and.line.vertical.and.arrow.left") {
                    spacing = step(spacing, by: -8, in: ViewOption.spacingRange)
                }
                Slider(value: $spacing, in: ViewOption.spacingRange)
                    .frame(minWidth: 40, maxWidth: 90)
                Button("Aumentar espaciado", systemImage: "arrow.left.and.line.vertical.and.arrow.right") {
                    spacing = step(spacing, by: 8, in: ViewOption.spacingRange)
                }
            }
            .buttonStyle(.borderless)
            .help("Espaciado entre elementos: deja hueco para seleccionar arrastrando entre ellos")
            .disabled(mode == .list)

            separator

            Toggle("Azulejos", isOn: $tiles)
                .disabled(mode == .list)
                .fixedSize()
            Toggle("Solo miniatura", isOn: $thumbnailOnly)
                .disabled(mode != .thumbnails)
                .fixedSize()
        }
        .labelStyle(.iconOnly)
        .toggleStyle(.checkbox)
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private var summary: String {
        let total = browser.items.count
        let selected = browser.selection.count
        if selected > 1 { return String(localized: "\(selected) de \(total) seleccionados") }
        return total == 1 ? String(localized: "1 elemento") : String(localized: "\(total) elementos")
    }

    private var separator: some View {
        Divider().frame(height: 16)
    }

    private func resize(by delta: Double) {
        size = step(size, by: delta, in: ViewOption.sizeRange)
    }

    private func step(_ value: Double, by delta: Double, in range: ClosedRange<Double>) -> Double {
        min(max(value + delta, range.lowerBound), range.upperBound)
    }
}
