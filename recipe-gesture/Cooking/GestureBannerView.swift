import SwiftUI

/// Pill-shaped confirmation shown briefly after a gesture ("Next step →").
struct GestureBannerView: View {
    let banner: CookingBanner

    var body: some View {
        Label(banner.text, systemImage: banner.systemImage)
            .font(.title2.bold())
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
            .foregroundStyle(banner.isPositive ? Color.white : Color.primary)
            .background(
                Capsule().fill(banner.isPositive ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.regularMaterial))
            )
            .shadow(radius: 8, y: 4)
            .accessibilityAddTraits(.isStaticText)
    }
}

#Preview {
    VStack(spacing: 20) {
        GestureBannerView(banner: CookingBanner(text: "Next step →", systemImage: "arrow.right.circle.fill", isPositive: true))
        GestureBannerView(banner: CookingBanner(text: "That's the last step", systemImage: "flag.checkered", isPositive: false))
    }
}
