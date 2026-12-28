// Design layer adapted from DouDuo (https://github.com/81199000/DouDuo),
// GPL-3.0. Copyright (C) DouDuo contributors.
// Sources: DouDuo/Theme.swift (DDTheme metrics, glass circle/capsule,
// media shadow), DouDuo/DYRailCapsule.swift (rail capsule geometry),
// DouDuo/DYNavigationDock.swift (DYAuthorFollowMark),
// DouDuo/DouyinExpandableTitle.swift (DYExpandableTitle),
// DouDuo/DouyinExtras.swift (DYUserHeader, DYGrid cell, mine tabs),
// DouDuo/DYSearchPresentation.swift (search tab bar / user row metrics).
// Douyin-specific logic removed; sizes/weights/spacing follow DouDuo's
// default chrome mode.
import SwiftUI

enum KSTheme {
    /// Kuaishou accent (DouDuo uses Douyin red 1.0/0.17/0.33 in the same role).
    static let accent = Color(red: 1.0, green: 0.19, blue: 0.33)
    static let collectYellow = Color(red: 1.0, green: 0.78, blue: 0.15)
    static let sheetCornerRadius: CGFloat = 32

    // Media (over-video) metrics, DouDuo DDTheme.Media.
    static let onMediaSecondary = Color.white.opacity(0.72)
    static let actionGlyphSize: CGFloat = 27
    static let moreGlyphSize: CGFloat = 23
    static let actionItemSpacing: CGFloat = 9
    static let actionGroupSpacing: CGFloat = 12
}

extension View {
    /// DouDuo themeShadow(.mediaLabel): labels floating over video.
    func mediaShadow() -> some View {
        shadow(color: .black.opacity(0.45), radius: 3, y: 1)
    }

    /// DouDuo ddGlassCircle: iOS 26 liquid glass, ultraThinMaterial below.
    /// Scoped to dark so glass over video stays dark in light mode.
    @ViewBuilder
    func ksGlassCircle(_ tint: Color? = nil) -> some View {
        if #available(iOS 26.0, *) {
            if let tint {
                self.foregroundStyle(.primary)
                    .glassEffect(.regular.tint(tint.opacity(0.22)).interactive(),
                                 in: .circle)
                    .environment(\.colorScheme, .dark)
            } else {
                self.foregroundStyle(.primary)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .environment(\.colorScheme, .dark)
            }
        } else {
            self.foregroundStyle(.primary)
                .background(tint.map { $0.opacity(0.22) } ?? .clear, in: Circle())
                .background(.ultraThinMaterial, in: Circle())
                .environment(\.colorScheme, .dark)
        }
    }

    /// DouDuo ddGlassCapsule: vertical liquid-glass capsule (rail backing).
    @ViewBuilder
    func ksGlassCapsule() -> some View {
        if #available(iOS 26.0, *) {
            self.foregroundStyle(.primary)
                .glassEffect(.regular.interactive(), in: .capsule)
                .environment(\.colorScheme, .dark)
        } else {
            self.foregroundStyle(.primary)
                .background(.ultraThinMaterial, in: Capsule())
                .environment(\.colorScheme, .dark)
        }
    }

    /// DouDuo sheet corner radius (DDTheme.sheetCornerRadius = 32).
    @ViewBuilder
    func ksSheetCornerRadius() -> some View {
        if #available(iOS 16.4, *) {
            self.presentationCornerRadius(KSTheme.sheetCornerRadius)
        } else {
            self
        }
    }
}

// MARK: - Right action rail (adapted from DYRailCapsule / DYRailColumn)

struct KSRailSlot: Identifiable {
    let id: String
    let icon: String
    var text: String = ""
    var tint: Color = .white
    let action: () -> Void
}

/// Vertical glass capsule of line-icon actions, count under each icon.
/// Geometry from DouDuo: capsule width 44 in a 54 column, glyph frame 34,
/// slot height 50 with count / 36 without, item spacing 9.
struct KSRailCapsule: View {
    let slots: [KSRailSlot]
    static let columnWidth: CGFloat = 54
    static let width: CGFloat = 44

    var body: some View {
        VStack(spacing: KSTheme.actionItemSpacing) {
            ForEach(slots) { slot in
                Button(action: slot.action) {
                    VStack(spacing: 2) {
                        Image(systemName: slot.icon)
                            .font(.system(size: KSTheme.actionGlyphSize,
                                          weight: .regular, design: .rounded))
                            .foregroundStyle(slot.tint)
                            .frame(width: 34, height: 34)
                        if !slot.text.isEmpty {
                            Text(slot.text)
                                .font(.caption2.weight(.medium).monospacedDigit())
                                .foregroundStyle(KSTheme.onMediaSecondary)
                                .lineLimit(1).minimumScaleFactor(0.7)
                        }
                    }
                    .frame(width: Self.width,
                           height: slot.text.isEmpty ? 36 : 50,
                           alignment: .top)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 8)
        .frame(width: Self.width)
        .ksGlassCapsule()
        .frame(width: Self.columnWidth)
    }
}

/// Standalone glass "more" circle under the rail (DouDuo DYRailMoreLabel).
struct KSRailMoreLabel: View {
    var body: some View {
        Image(systemName: "ellipsis")
            .font(.system(size: KSTheme.moreGlyphSize,
                          weight: .regular, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: KSRailCapsule.width, height: KSRailCapsule.width)
            .contentShape(Circle())
            .ksGlassCircle()
            .frame(width: KSRailCapsule.columnWidth)
    }
}

/// Follow badge on the author avatar (DouDuo DYAuthorFollowMark):
/// red plus = not following, green check = following, diameter 14.
struct KSFollowMark: View {
    let followed: Bool
    var diameter: CGFloat = 14

    var body: some View {
        ZStack {
            Circle().fill(followed ? Color.green : KSTheme.accent)
            Image(systemName: followed ? "checkmark" : "plus")
                .font(.system(size: 8, weight: .heavy))
                .foregroundStyle(.white)
        }
        .frame(width: diameter, height: diameter)
        .overlay(Circle().stroke(.black.opacity(0.35), lineWidth: 0.5))
    }
}

// MARK: - Expandable caption (adapted from DYExpandableTitle)

/// One line collapsed, tap 展开/收起 to expand in place; #话题 bold.
struct KSExpandableCaption: View {
    let text: String
    @State private var expanded = false
    @State private var fullHeight: CGFloat = 0
    @State private var visibleHeight: CGFloat = 0

    private var canExpand: Bool { expanded || fullHeight > visibleHeight + 1 }

    private var caption: AttributedString {
        var result = AttributedString(text)
        // Bold #话题# / #话题 spans, DouDuo hashtag treatment.
        var searchStart = result.startIndex
        while let hash = result[searchStart...].range(of: "#") {
            let afterHash = hash.upperBound
            guard afterHash < result.endIndex else { break }
            let tail = result[afterHash...]
            let end: AttributedString.Index
            if let close = tail.range(of: "#") {
                end = close.upperBound
            } else if let space = tail.range(of: " ") {
                end = space.lowerBound
            } else {
                end = result.endIndex
            }
            if end > afterHash {
                result[hash.lowerBound..<end].font = .subheadline.bold()
            }
            searchStart = end
            if searchStart >= result.endIndex { break }
        }
        return result
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 6) {
            Text(caption)
                .lineLimit(expanded ? nil : 1)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(alignment: .topLeading) {
                    Text(caption)
                        .fixedSize(horizontal: false, vertical: true)
                        .background(GeometryReader { geo in
                            Color.clear.onAppear { fullHeight = geo.size.height }
                                .onChange(of: geo.size.height) { fullHeight = $0 }
                        })
                        .hidden().accessibilityHidden(true)
                }
                .background(GeometryReader { geo in
                    Color.clear.onAppear { visibleHeight = geo.size.height }
                        .onChange(of: geo.size.height) { visibleHeight = $0 }
                })
                .contentShape(Rectangle())
                .onTapGesture {
                    if canExpand { withAnimation(.snappy) { expanded.toggle() } }
                }
            if canExpand {
                Button(expanded ? "收起" : "展开") {
                    withAnimation(.snappy) { expanded.toggle() }
                }
                .font(.caption)
                .foregroundStyle(KSTheme.onMediaSecondary)
                .fixedSize()
                .buttonStyle(.plain)
                .padding(.vertical, 10).padding(.horizontal, 8)
                .contentShape(Rectangle())
                .padding(.vertical, -10).padding(.horizontal, -8)
            }
        }
        .font(.subheadline)
        .foregroundStyle(.white)
        .onChange(of: text) { _ in expanded = false }
    }
}

// MARK: - Profile header (adapted from DYUserHeader)

/// Left-aligned header: 72 avatar + title3 bold name, caption sub-line,
/// stats row (bold number + caption label, spacing 20), footnote signature.
struct KSUserHeader: View {
    let name: String
    let avatarURL: URL?
    var subLine: String = ""
    var stats: [(value: String, label: String)] = []
    var signature: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                AvatarView(url: avatarURL, name: name, size: 72, ring: false)
                VStack(alignment: .leading, spacing: 4) {
                    Text(name)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if !subLine.isEmpty {
                        Text(subLine)
                            .font(.caption.monospaced())
                            .foregroundStyle(.white.opacity(0.55))
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            if !stats.isEmpty {
                HStack(spacing: 20) {
                    ForEach(Array(stats.enumerated()), id: \.offset) { _, stat in
                        HStack(spacing: 4) {
                            Text(stat.value)
                                .font(.subheadline.weight(.bold).monospacedDigit())
                                .foregroundStyle(.white)
                            Text(stat.label)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.6))
                        }
                    }
                }
            }
            if !signature.isEmpty {
                Text(signature)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(3)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Segment tabs (adapted from DYMineScreen tabs / DYSearchTabBar)

/// Left-aligned text tabs, white capsule underline (18x2.5), spacing 22.
struct KSSegmentTabs: View {
    let titles: [String]
    @Binding var selected: Int
    var font: Font = .subheadline

    var body: some View {
        HStack(spacing: 22) {
            ForEach(Array(titles.enumerated()), id: \.offset) { index, title in
                Button {
                    withAnimation(.snappy(duration: 0.2)) { selected = index }
                } label: {
                    VStack(spacing: 5) {
                        Text(title)
                            .font(font.weight(selected == index ? .bold : .medium))
                            .foregroundStyle(.white.opacity(selected == index ? 1 : 0.6))
                        Capsule()
                            .fill(.white)
                            .frame(width: 18, height: 2.5)
                            .opacity(selected == index ? 1 : 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Diagnostic status (result code + raw response, selectable)

/// Per-tab status line: result code + batch count on top; on failure the
/// raw response preview below in a rounded block, selectable for copying.
struct KSDiagnosticView: View {
    let status: String
    var rawPreview: String = ""
    var failed: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !status.isEmpty {
                Text(status)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(failed
                                     ? Color(red: 1.0, green: 0.45, blue: 0.45)
                                     : .white.opacity(0.45))
                    .textSelection(.enabled)
            }
            if failed && !rawPreview.isEmpty {
                Text(rawPreview)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.white.opacity(0.8))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(Color.white.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Empty-state block used by grids/lists.
struct KSEmptyState: View {
    let icon: String
    let text: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 38, weight: .light))
                .foregroundStyle(.white.opacity(0.25))
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.6))
                .multilineTextAlignment(.center)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .tint(KSTheme.accent)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 56)
        .padding(.horizontal, 24)
    }
}
