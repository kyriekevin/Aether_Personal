import SwiftUI

struct AdaptiveRow<Leading: View, Trailing: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private let horizontalAlignment: VerticalAlignment
    private let horizontalSpacing: CGFloat
    private let verticalSpacing: CGFloat
    private let leading: Leading
    private let trailing: Trailing

    init(
        horizontalAlignment: VerticalAlignment = .center,
        horizontalSpacing: CGFloat = 12,
        verticalSpacing: CGFloat = 10,
        @ViewBuilder leading: () -> Leading,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.horizontalAlignment = horizontalAlignment
        self.horizontalSpacing = horizontalSpacing
        self.verticalSpacing = verticalSpacing
        self.leading = leading()
        self.trailing = trailing()
    }

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: verticalSpacing) {
                leading
                trailing
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(alignment: horizontalAlignment, spacing: horizontalSpacing) {
                leading
                Spacer(minLength: 8)
                trailing
            }
        }
    }
}
