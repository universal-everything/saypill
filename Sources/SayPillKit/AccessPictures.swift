import AppKit
import SwiftUI

/// Small drawings of the macOS windows someone meets while giving access. What to click has a green ring.
/// Drawn rather than photographed: a real capture shows the person's photos and apps.
struct AccessPicture: View {
    enum Window: CaseIterable { case addKey, addApp, choose, warning }
    let window: Window
    static let width: CGFloat = 252

    var body: some View {
        Group {
            switch window {
            case .addKey: addKey
            case .addApp: addApp
            case .choose: choose
            case .warning: warning
            }
        }
        .font(.system(size: 9)).lineLimit(1).frame(width: Self.width)
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.primary.opacity(0.18), lineWidth: 1))
        .accessibilityHidden(true)  // the step beside it says the same in words
    }

    /// The end of the list, with the + below it.
    private var addKey: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 4).fill(.primary.opacity(0.14)).frame(width: 14, height: 14)
                line(80)
                Spacer()
                Capsule().fill(.primary.opacity(0.14)).frame(width: 20, height: 11)
            }
            Divider()
            HStack(spacing: 7) {
                Image(systemName: "plus").font(.system(size: 11, weight: .medium)).frame(width: 20, height: 18).modifier(ClickHere())
                Divider().frame(height: 14)
                Image(systemName: "minus").font(.system(size: 11)).foregroundStyle(.tertiary)
                Spacer()
            }
        }.padding(9)
    }

    private var addApp: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                Image(systemName: "plus").font(.system(size: 11, weight: .medium)).frame(width: 20, height: 18).modifier(ClickHere())
                Divider().frame(height: 14)
                Image(systemName: "minus").font(.system(size: 11)).foregroundStyle(.tertiary)
                Spacer()
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("Choose App…").padding(.leading, 5)
                Divider()
                Text("Recently Requested").fontWeight(.semibold).foregroundStyle(.secondary).padding(.leading, 5)
                HStack(spacing: 5) { icon(13); Text("SayPill"); Spacer() }.padding(.horizontal, 5).padding(.vertical, 3).modifier(ClickHere())
            }.padding(7).frame(width: 136).background(RoundedRectangle(cornerRadius: 8).fill(.primary.opacity(0.07)))
        }.padding(9).frame(maxWidth: .infinity, alignment: .leading)
    }

    private var choose: some View {
        VStack(spacing: 6) {
            icon(24)
            Text("Choose Apps for “SayPill” to Control").font(.system(size: 9.5, weight: .bold))
            lines([170, 130])
            Divider().padding(.top, 2)
            HStack(spacing: 5) {
                button("Override System Protections").modifier(ClickHere())
                Spacer(minLength: 0)
                button("Cancel")
                button("Choose Apps", fill: .accentColor, text: .white)
            }.font(.system(size: 7.5)).padding(.horizontal, 9)
        }.padding(.vertical, 9)
    }

    private var warning: some View {
        VStack(spacing: 6) {
            Image(systemName: "exclamationmark.octagon.fill").font(.system(size: 20)).foregroundStyle(.white, .red)
            Text("Your Mac will not be able to protect\nyour data from “SayPill”.").font(.system(size: 9.5, weight: .bold)).lineLimit(2).multilineTextAlignment(.center)
            VStack(spacing: 4) {
                ForEach([110, 90] as [CGFloat], id: \.self) { width in
                    HStack(spacing: 7) {
                        Image(systemName: "lock.fill").foregroundStyle(.secondary)
                        line(width)
                        Spacer()
                        button("OK").modifier(ClickHere())
                    }.padding(.horizontal, 7).padding(.vertical, 4).background(RoundedRectangle(cornerRadius: 6).fill(.primary.opacity(0.05)))
                }
            }.padding(.horizontal, 8)
            Divider().padding(.top, 2)
            HStack {
                button("Allow System & App Protection Override", text: .red).modifier(ClickHere())
                Spacer(minLength: 0)
                button("Cancel")
            }.font(.system(size: 8)).padding(.horizontal, 8)
        }.padding(.vertical, 9)
    }

    private func icon(_ size: CGFloat) -> some View { Image(nsImage: NSApplication.shared.applicationIconImage).resizable().frame(width: size, height: size) }
    private func button(_ title: String, fill: Color = .primary.opacity(0.1), text: Color = .primary) -> some View {
        Text(title).fixedSize().foregroundStyle(text).padding(.horizontal, 6).padding(.vertical, 3).background(RoundedRectangle(cornerRadius: 4).fill(fill))
    }
    private func line(_ width: CGFloat) -> some View { Capsule().fill(.primary.opacity(0.14)).frame(width: width, height: 4) }
    private func lines(_ widths: [CGFloat]) -> some View { VStack(spacing: 4) { ForEach(widths, id: \.self) { line($0) } } }
}

private struct ClickHere: ViewModifier {
    func body(content: Content) -> some View {
        content.overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.green, lineWidth: 2).padding(-2.5))
    }
}
