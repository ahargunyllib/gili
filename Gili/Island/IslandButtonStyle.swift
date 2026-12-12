import SwiftUI

/// Buttons on the island: a capsule that sits well on the black panel.
/// The open panel and pops set `.island` for every button inside them. A page uses
/// `.islandProminent` for its main action, which fills with the tint.
struct IslandButtonStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        IslandButton(configuration: configuration, prominent: prominent)
    }
}

extension ButtonStyle where Self == IslandButtonStyle {
    static var island: Self { IslandButtonStyle() }
    static var islandProminent: Self { IslandButtonStyle(prominent: true) }
}

private struct IslandButton: View {
    let configuration: ButtonStyleConfiguration
    let prominent: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var controlSize

    var body: some View {
        let small = controlSize == .small || controlSize == .mini
        configuration.label
            .font(.system(size: small ? 11 : 12, weight: .semibold))
            .lineLimit(1)
            .padding(.horizontal, small ? 10 : 12)
            .frame(height: small ? 22 : 26)
            .foregroundStyle(prominent ? Color.black : Color.white)
            .background(prominent ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.white.opacity(0.12)), in: Capsule())
            .contentShape(Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.35)
    }
}
