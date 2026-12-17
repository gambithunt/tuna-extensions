import SwiftUI

/// Centered Liquid Glass confirmation ("Copied") shared by the TunaTools windows.
public struct GlassNotice: Equatable, Sendable {
    public let id: UUID
    public let title: String
    public let label: String
    public let value: String
    public let isSuccess: Bool

    public init(title: String, label: String, value: String, isSuccess: Bool) {
        self.id = UUID()
        self.title = title
        self.label = label
        self.value = value
        self.isSuccess = isSuccess
    }
}

struct GlassNoticeView: View {
    let notice: GlassNotice
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: notice.isSuccess ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(notice.isSuccess ? Color.green : Color.orange)
                .rotationEffect(.degrees(appeared || reduceMotion ? 0 : -180))
                .scaleEffect(appeared || reduceMotion ? 1 : 0.4)
            Text(notice.title)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
            Text("\(notice.label) · \(notice.value)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
        .frame(maxWidth: 360)
        .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 22))
        .allowsHitTesting(false)
        .onAppear { withAnimation(.spring(response: 0.45, dampingFraction: 0.62)) { appeared = true } }
        .accessibilityElement(children: .combine)
    }
}
