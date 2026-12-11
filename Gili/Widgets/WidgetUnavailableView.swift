import SwiftUI

/// The shared page state for a widget whose source is down or missing.
struct WidgetUnavailableView: View {
    var title = "Unavailable"
    var message: String
    var symbol = "exclamationmark.triangle"

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(.secondary)
            Text(title)
                .font(.headline)
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
