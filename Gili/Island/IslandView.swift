import SwiftUI

/// The island itself: a black notch-shaped surface hanging from the top of the screen.
struct IslandView: View {
    let geometry: NotchGeometry

    var body: some View {
        let size = IslandMetrics.closedSize(for: geometry)
        NotchShape(topRadius: IslandMetrics.flare, bottomRadius: IslandMetrics.closedBottomRadius)
            .fill(.black)
            .frame(width: size.width, height: size.height)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}
