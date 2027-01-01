import SwiftUI

/// iOS 15 兼容的键值行（替代 iOS 16 的 LabeledContent）
struct InfoRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label)
                .font(.footnote)
                .foregroundStyle(.secondary)

            Spacer(minLength: 12)

            Text(value)
                .font(.footnote)
                .multilineTextAlignment(.trailing)
        }
    }
}
