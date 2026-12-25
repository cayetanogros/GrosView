import SwiftUI

/// Progress of a move or copy, centered over the window. It never takes clicks: work goes on under it.
struct TransferPanel: View {
    let progress: TransferProgress

    var body: some View {
        VStack(spacing: 12) {
            Label(title, systemImage: symbol)
                .font(.headline)
                .lineLimit(2)
                .multilineTextAlignment(.center)
            if progress.total == 1, !progress.isFinished {
                // One item has no steps to count.
                ProgressView().progressViewStyle(.linear)
            } else {
                ProgressView(value: progress.fraction)
                HStack {
                    Text("\(progress.processed) de \(progress.total)")
                    Spacer()
                    Text(progress.fraction, format: .percent.precision(.fractionLength(0)))
                }
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            }
        }
        .padding(20)
        .frame(width: 320)
        .background(.regularMaterial, in: .rect(cornerRadius: 14))
        .shadow(color: .black.opacity(0.3), radius: 20, y: 6)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        if !progress.isFinished { return "folder" }
        return progress.succeeded == progress.total ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
    }

    private var title: String {
        guard progress.isFinished else {
            return switch progress.kind {
            case .move: "Moviendo a \(progress.place)…"
            case .copy: "Copiando a \(progress.place)…"
            case .putBack: "Devolviendo a \(progress.place)…"
            }
        }
        let one = progress.total == 1
        let verb = switch progress.kind {
        case .move: one ? "movido" : "movidos"
        case .copy: one ? "copiado" : "copiados"
        case .putBack: one ? "devuelto" : "devueltos"
        }
        if progress.succeeded < progress.total {
            return one ? "Elemento no \(verb)" : "\(progress.succeeded) de \(progress.total) elementos \(verb)"
        }
        return "\(progress.total) \(one ? "elemento" : "elementos") \(verb) a \(progress.place)"
    }
}
