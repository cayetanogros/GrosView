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

    private var title: LocalizedStringKey {
        let (total, done, place) = (progress.total, progress.succeeded, progress.place)
        if !progress.isFinished {
            return switch progress.kind {
            case .move: "Moviendo a \(place)…"
            case .copy: "Copiando a \(place)…"
            case .putBack: "Devolviendo a \(place)…"
            }
        }
        if done == total {
            return switch progress.kind {
            case .move: total == 1 ? "1 elemento movido a \(place)" : "\(total) elementos movidos a \(place)"
            case .copy: total == 1 ? "1 elemento copiado a \(place)" : "\(total) elementos copiados a \(place)"
            case .putBack: total == 1 ? "1 elemento devuelto a \(place)" : "\(total) elementos devueltos a \(place)"
            }
        }
        return switch progress.kind {
        case .move: total == 1 ? "Elemento no movido" : "\(done) de \(total) elementos movidos"
        case .copy: total == 1 ? "Elemento no copiado" : "\(done) de \(total) elementos copiados"
        case .putBack: total == 1 ? "Elemento no devuelto" : "\(done) de \(total) elementos devueltos"
        }
    }
}
