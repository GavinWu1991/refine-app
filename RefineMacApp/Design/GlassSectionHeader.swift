import SwiftUI

/// Standard page or card header used across Settings, FloatingPanel, and History views.
struct GlassSectionHeader<Accessory: View>: View {
    var title: String
    var subtitle: String?
    var prominent: Bool = false
    @ViewBuilder var accessory: Accessory

    init(
        _ title: String,
        subtitle: String? = nil,
        prominent: Bool = false,
        @ViewBuilder accessory: () -> Accessory
    ) {
        self.title = title
        self.subtitle = subtitle
        self.prominent = prominent
        self.accessory = accessory()
    }

    var body: some View {
        HStack(alignment: .center, spacing: GlassMetrics.controlSpacing) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(prominent ? .title3.weight(.semibold) : .subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(prominent ? .callout : .caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            accessory
        }
    }
}

extension GlassSectionHeader where Accessory == EmptyView {
    init(_ title: String, subtitle: String? = nil, prominent: Bool = false) {
        self.init(title, subtitle: subtitle, prominent: prominent) {
            EmptyView()
        }
    }
}
