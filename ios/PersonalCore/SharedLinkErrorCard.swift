import SwiftUI
import UIKit

/// Inline error card shared by the review page, the share extension and the saved-links collection.
public struct InlineErrorCard: View {
    public let message: String
    public let accessibilityIdentifier: String

    public init(message: String, accessibilityIdentifier: String) {
        self.message = message
        self.accessibilityIdentifier = accessibilityIdentifier
    }

    public var body: some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(.subheadline)
            .foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(.systemOrange).opacity(0.14))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color(.systemOrange).opacity(0.4), lineWidth: 1)
            )
            .accessibilityIdentifier(accessibilityIdentifier)
    }
}

/// Existing name kept for the share extension and saved-links collection call sites.
public typealias SharedLinkErrorCard = InlineErrorCard
