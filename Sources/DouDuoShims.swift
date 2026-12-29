// Compatibility shims for the whole-file DouDuo ports in DouDuoPort/.
// Snippets marked "extracted" are copied from DouDuo (GPL-3.0,
// Copyright (C) DouDuo contributors); the rest are small local stand-ins
// for Douyin-only services (logging, Duo hardware, emoji store, chat
// image cache) with the same call surface the ported files expect.
import SwiftUI
import UIKit
import Combine

// MARK: - Local stand-ins (no Douyin service behind them)

/// DouDuo's diagnostic logger; here it is a no-op sink.
enum DYLiveModel {
    static func log(_ message: String) {}
}

/// Status-bar policy shared with HUD/more-bubble windows. This app never
/// hides the status bar, so it always reports visible.
@MainActor final class DDStatusBarPolicy {
    static let shared = DDStatusBarPolicy()
    var hidden: Bool { false }
}

/// Duo foldable metrics; this app targets slab iPhones only.
enum DYDuoMetrics {
    static let isDuoHardware = false
    static let windowBottomInset: CGFloat = 0
    static let windowRightInset: CGFloat = 0
    static let windowSafeTop: CGFloat = 0
}

/// Cache-directory reset used by CachedAsyncImage.clear().
enum DYStorageFiles {
    static func resetCacheDirectory(_ dir: URL) -> Bool {
        let fm = FileManager.default
        try? fm.removeItem(at: dir)
        return (try? fm.createDirectory(at: dir, withIntermediateDirectories: true)) != nil
    }
}

/// Douyin official-emoji store. Kuaishou comments have no [name] emoji
/// images, so the store stays empty and danmaku renders plain text.
@MainActor final class DYEmojiStore: ObservableObject {
    static let shared = DYEmojiStore()
    @Published private(set) var images: [String: UIImage] = [:]
    @Published private(set) var names: [String] = []
}

/// Chat-image cache surface used by DYPhotoViewer: in-memory only,
/// originalURL is identity (no Douyin thumbnail rewriting).
final class DYChatImageCache {
    static let shared = DYChatImageCache()
    private var store: [String: Data] = [:]
    private let lock = NSLock()
    static func originalURL(_ s: String) -> String? { s }
    func cachedData(for key: String) -> Data? { lock.withLock { store[key] } }
    func store(_ data: Data, for key: String) { lock.withLock { store[key] = data } }
}

/// Perf A/B switches (env-gated in DouDuo); always off here.
enum DDPerfExperiment {
    static func off(_ name: String) -> Bool { false }
    static func on(_ name: String) -> Bool { false }
}

/// Bottom-panel height preference + drag-to-dismiss used by
/// DYVideoOptionsPanel. Dismiss is the sheet's own drag; the modifier
/// is a pass-through so the panel keeps its upstream layout code.
struct DYBottomPanelContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
struct DYPanelDismissGesture: ViewModifier {
    var isAtTop: Bool = true
    let onClose: () -> Void
    func body(content: Content) -> some View { content }
}

extension View {
    /// Concept-mode rail backing; this app's rail is the default-mode
    /// glass capsule, so concept styling falls back to the same glass.
    func ddConceptRailBackground() -> some View { ddMediaGlassCapsule() }
}


// Extracted from DouDuo DouyinFeedView.swift (GPL-3.0).
enum DYTab: CaseIterable { case follow, recommend, live
    var symbol: String {
        switch self {
        case .follow: "heart.fill"
        case .recommend: "play.rectangle"
        case .live: "dot.radiowaves.left.and.right"
        }
    }

    var title: String {
        switch self {
        case .follow: "关注"
        case .recommend: "推荐"
        case .live: "直播"
        }
    }
}


// Extracted from DouDuo DouyinFeedView.swift (GPL-3.0).
struct DYFitCornerGlyph: Shape {
    var inward: Bool
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let a = rect.width * 0.17, b = rect.width * 0.83
        let leg = rect.width * 0.29
        if inward {
            p.move(to: CGPoint(x: a, y: a + leg)); p.addLine(to: CGPoint(x: a + leg, y: a + leg)); p.addLine(to: CGPoint(x: a + leg, y: a))
            p.move(to: CGPoint(x: b, y: b - leg)); p.addLine(to: CGPoint(x: b - leg, y: b - leg)); p.addLine(to: CGPoint(x: b - leg, y: b))
        } else {
            p.move(to: CGPoint(x: a, y: a + leg)); p.addLine(to: CGPoint(x: a, y: a)); p.addLine(to: CGPoint(x: a + leg, y: a))
            p.move(to: CGPoint(x: b - leg, y: b)); p.addLine(to: CGPoint(x: b, y: b)); p.addLine(to: CGPoint(x: b, y: b - leg))
        }
        return p
    }
}


// Extracted from DouDuo DYConceptChrome.swift (GPL-3.0): metrics + more-item.
enum DYConceptMetrics {
    /// 概念简洁转发对话框的显示比例：原尺寸的 0.9
    static let forwardBubbleScale: CGFloat = 0.9
    /// 两根胶囊同宽，与简洁模式的按钮胶囊一致
    static var width: CGFloat { DYRailCapsule.width } // KS adaptation: capsule scale fixed 1
    /// 离屏幕右缘、底缘：底边要高过屏幕右下角圆弧，否则胶囊下端被圆角切掉
    static let edge: CGFloat = 6
    static let bottom: CGFloat = 34
    /// 作者头像与按钮胶囊顶端圆弧同心：头像直径 = 胶囊宽 - 2 × 这个边距
    static var avatarInset: CGFloat { 4 }
    static var avatarDiameter: CGFloat { width - avatarInset * 2 }
    static var navItemHeight: CGFloat { 36 }
    static var navPadding: CGFloat { 4 }
    static let railSpacing: CGFloat = 2
    /// 「更多」面板每格宽度
    static let moreTile: CGFloat = 70
    /// 对话框尖角伸出的长度，以及尖角中心离面板底边的距离
    static let bubbleTail: CGFloat = 12
    static let bubbleTailBottom: CGFloat = 34
    /// 按钮图标默认为简洁模式的 80%（实际尺寸见 DYConceptRailLayout，按屏幕高度在 95%～60% 之间取）
    static let railGlyphScale: CGFloat = 0.8
    /// 两根胶囊之间的缝
    static let gap: CGFloat = 8
    /// 导航胶囊高度：概念简洁 5 格（推荐/直播/信息/我的/更多）；概念 3 格（信息/我的/更多，频道回到顶栏）
    static func navHeight(items: Int) -> CGFloat { navItemHeight * CGFloat(items) + navPadding * 2 }
    /// 按钮列底边离屏幕底缘：坐在导航胶囊正上方
    static func railBottom(items: Int) -> CGFloat { bottom + navHeight(items: items) + gap }
    /// 概念模式按钮列底边离屏幕底缘：列中心对齐屏幕中心；放不下时坐在导航胶囊（5 格）正上方，绝不压住它
    static func centeredRailBottom(screenHeight h: CGFloat, railHeight: CGFloat) -> CGFloat {
        max(railBottom(items: 5), (h - railHeight) / 2)
    }
    /// 导航胶囊的黑色玻璃着色（调浅一点，背后画面能透出来）
    static let navTint: Double = 0.45
    /// 设置「按钮胶囊」：关掉时右侧按钮列只留图标，不画玻璃胶囊底（导航胶囊不受影响）
    static let railGlassKey = "douyin_concept_rail_glass_v1"
    /// 设置「胶囊靠左」：概念模式的两根胶囊从右缘换到左缘（默认靠右）
    static let capsuleLeftKey = "douyin_concept_capsule_left_v1"
    /// 简介文字、进度条给右侧这一列让出的宽度
    static var trailingReserve: CGFloat { width + edge + 8 }
}


/// 「更多」面板的一格：isOn 为 nil 是普通动作，非 nil 是开关（开着时用主题色高亮）
struct DYConceptMoreItem: Identifiable {
    let id: String
    let title: String
    let icon: String
    var isOn: Bool? = nil
    /// 点完收起面板（跳页类动作收；开关类留着方便连着调）
    var closes = true
    let action: () -> Void
    /// 自己会弹提示的格子（倍速报档位、屏幕方向报锁定状态），不再补一句「已开启 / 已关闭」
    static let selfAnnouncing: Set<String> = ["ks.concept.speed", "ks.quick.speed"] // KS adaptation
}

// Extracted from DouDuo DYConceptChrome.swift (GPL-3.0).
struct DYSpeechBubble: Shape {
    var radius: CGFloat
    var tail: CGFloat
    /// 尖角中心离底边的距离
    var tailBottom: CGFloat
    /// 尖角在左边（胶囊靠左时面板长在胶囊右侧，尖角朝左指向胶囊）
    var tailOnLeading = false

    func path(in rect: CGRect) -> Path {
        let body = CGRect(x: rect.minX, y: rect.minY, width: rect.width - tail, height: rect.height)
        let r = min(radius, body.height / 2, body.width / 2)
        let cy = min(max(rect.maxY - tailBottom, body.minY + r + 10), body.maxY - r - 10)
        let half: CGFloat = 10
        var p = Path()
        p.move(to: CGPoint(x: body.minX + r, y: body.minY))
        p.addLine(to: CGPoint(x: body.maxX - r, y: body.minY))
        p.addArc(center: CGPoint(x: body.maxX - r, y: body.minY + r), radius: r,
                 startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
        p.addLine(to: CGPoint(x: body.maxX, y: cy - half))
        // 尖角：上沿微凹、下沿微凸，像手画的对话框
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: cy + 3), control: CGPoint(x: body.maxX + tail * 0.45, y: cy - 2))
        p.addQuadCurve(to: CGPoint(x: body.maxX, y: cy + half), control: CGPoint(x: body.maxX + tail * 0.35, y: cy + half - 1))
        p.addLine(to: CGPoint(x: body.maxX, y: body.maxY - r))
        p.addArc(center: CGPoint(x: body.maxX - r, y: body.maxY - r), radius: r,
                 startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        p.addLine(to: CGPoint(x: body.minX + r, y: body.maxY))
        p.addArc(center: CGPoint(x: body.minX + r, y: body.maxY - r), radius: r,
                 startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        p.addLine(to: CGPoint(x: body.minX, y: body.minY + r))
        p.addArc(center: CGPoint(x: body.minX + r, y: body.minY + r), radius: r,
                 startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        p.closeSubpath()
        guard tailOnLeading else { return p }
        // 左右镜像：尖角换到左缘，圆角矩形位置不变
        return p.applying(CGAffineTransform(scaleX: -1, y: 1)
            .concatenating(CGAffineTransform(translationX: rect.width, y: 0)))
    }
}


// Extracted from DouDuo DYConceptChrome.swift (GPL-3.0).

/// 玻璃边彩虹反光进度：很细、很淡的角向彩虹（低饱和，缓慢流转）+ 一层极淡的柔光；
/// 底下一圈几乎看不见的白色描边当玻璃边。从胶囊顶端正中出发，顺时针绕一圈。
final class DYRainbowCapsuleView: UIView {
    private let track = CAShapeLayer()
    private let lineBox = CALayer(), lineGradient = CAGradientLayer(), lineMask = CAShapeLayer()
    private let glowBox = CALayer(), glowGradient = CAGradientLayer(), glowMask = CAShapeLayer()
    private var last: Double = -1
    private var lineWidth: CGFloat = 1.2
    // 仅加粗已播放的彩线，底轨和柔光保持原宽，避免跟深色胶囊的描边混在一起。
    private var progressScale: CGFloat = 1.5

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        backgroundColor = .clear
        track.fillColor = UIColor.clear.cgColor
        track.strokeColor = UIColor.white.withAlphaComponent(0.07).cgColor
        layer.addSublayer(track)
        // 彩虹：饱和但不刺眼，首尾同色让角向渐变接缝看不出来
        let hues: [CGFloat] = [0.0, 0.08, 0.15, 0.33, 0.5, 0.6, 0.75, 0.88, 1.0]
        let colors = hues.map { UIColor(hue: $0.truncatingRemainder(dividingBy: 1), saturation: 0.45, brightness: 1, alpha: 1).cgColor }
        for (box, gradient, mask) in [(glowBox, glowGradient, glowMask), (lineBox, lineGradient, lineMask)] {
            gradient.type = .conic
            gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
            gradient.endPoint = CGPoint(x: 0.5, y: 0)
            gradient.colors = colors
            box.addSublayer(gradient)
            mask.fillColor = UIColor.clear.cgColor
            mask.strokeColor = UIColor.black.cgColor
            mask.lineCap = .round
            mask.strokeStart = 0
            mask.strokeEnd = 0
            box.mask = mask
            layer.addSublayer(box)
        }
        lineBox.opacity = lineOpacity
        glowBox.opacity = glowOpacity
    }
    required init?(coder: NSCoder) { fatalError() }
    private var lineOpacity: Float = 0.42
    private var glowOpacity: Float = 0.12
    private var baseWidth: CGFloat = 1.2

    /// 灵动岛外圈用：更粗、更亮（导航胶囊外圈保持默认的淡反光）
    func setStyle(width: CGFloat, line: Float, glow: Float, track trackAlpha: CGFloat) {
        progressScale = 1
        baseWidth = width; lineWidth = width
        lineOpacity = line; glowOpacity = glow
        lineBox.opacity = line; glowBox.opacity = glow
        track.strokeColor = UIColor.white.withAlphaComponent(trackAlpha).cgColor
        setNeedsLayout()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        spin()
    }

    /// 彩虹缓慢转圈：进度头的颜色一直在变，像流光。开了「减弱动态效果」就不转。
    private func spin() {
        guard window != nil, !UIAccessibility.isReduceMotionEnabled else { return }
        for g in [lineGradient, glowGradient] where g.animation(forKey: "spin") == nil {
            let a = CABasicAnimation(keyPath: "transform.rotation.z")
            a.fromValue = 0
            a.toValue = 2 * Double.pi
            a.duration = 8
            a.repeatCount = .infinity
            a.isRemovedOnCompletion = false
            g.add(a, forKey: "spin")
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let progressWidth = lineWidth * progressScale
        let path = Self.capsulePath(bounds.insetBy(dx: progressWidth / 2, dy: progressWidth / 2))
        // 渐变层做成覆盖整块的正方形，转起来不露角
        let side = hypot(bounds.width, bounds.height) + 24
        let square = CGRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side)
        track.frame = bounds; track.path = path; track.lineWidth = lineWidth
        for (box, gradient, mask, width) in [(lineBox, lineGradient, lineMask, progressWidth), (glowBox, glowGradient, glowMask, lineWidth * 3.5)] {
            box.frame = bounds
            gradient.frame = square
            mask.frame = bounds
            mask.path = path
            mask.lineWidth = width
        }
        CATransaction.commit()
        spin()
    }

    /// 胶囊：顶端正中出发，顺时针一圈（横着的灵动岛走横胶囊；方形即圆）
    static func capsulePath(_ r: CGRect) -> CGPath {
        let radius = min(r.width, r.height) / 2
        let p = UIBezierPath()
        p.move(to: CGPoint(x: r.midX, y: r.minY))
        if r.width > r.height {
            p.addLine(to: CGPoint(x: r.maxX - radius, y: r.minY))
            p.addArc(withCenter: CGPoint(x: r.maxX - radius, y: r.midY), radius: radius,
                     startAngle: -.pi / 2, endAngle: .pi / 2, clockwise: true)
            p.addLine(to: CGPoint(x: r.minX + radius, y: r.maxY))
            p.addArc(withCenter: CGPoint(x: r.minX + radius, y: r.midY), radius: radius,
                     startAngle: .pi / 2, endAngle: 1.5 * .pi, clockwise: true)
            p.close()
            return p.cgPath
        }
        p.addArc(withCenter: CGPoint(x: r.midX, y: r.minY + radius), radius: radius,
                 startAngle: -.pi / 2, endAngle: 0, clockwise: true)
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - radius))
        p.addArc(withCenter: CGPoint(x: r.midX, y: r.maxY - radius), radius: radius,
                 startAngle: 0, endAngle: .pi, clockwise: true)
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + radius))
        p.addArc(withCenter: CGPoint(x: r.midX, y: r.minY + radius), radius: radius,
                 startAngle: .pi, endAngle: 1.5 * .pi, clockwise: true)
        return p.cgPath
    }

    /// 拖动进度时稍粗稍亮，方便看清位置；松手回到淡淡的反光
    func setSeeking(_ on: Bool) {
        let w: CGFloat = on ? max(2.5, baseWidth + 1) : baseWidth
        guard w != lineWidth else { return }
        lineWidth = w
        lineBox.opacity = on ? max(0.9, lineOpacity) : lineOpacity
        glowBox.opacity = on ? max(0.35, glowOpacity) : glowOpacity
        setNeedsLayout()
    }

    func set(_ f: Double) {
        let v = CGFloat(max(0, min(1, f)))
        guard Double(v) != last else { return }
        // 往回跳（换条 / 拖动 / 循环）直接到位；往前走 0.25s 线性补间（跟进度更新间隔一致）
        let back = last >= 0 && Double(v) < last
        last = Double(v)
        CATransaction.begin()
        if back { CATransaction.setDisableActions(true) }
        else { CATransaction.setAnimationDuration(0.25); CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .linear)) }
        lineMask.strokeEnd = v
        glowMask.strokeEnd = v
        CATransaction.commit()
    }
}


// Extracted from DouDuo ShortVideoPlayer.swift (GPL-3.0), router hook removed.
/// 极简模式：播放进度画在圆形模块入口的外圈。播放器页把当前进度写进来，屏幕层读。
/// 只有「当前页」会写（isActive），所以不会被相邻预加载页的进度干扰。
@MainActor final class DDRailProgress: ObservableObject {
    static let shared = DDRailProgress()
    @Published var fraction: Double = 0
    @Published var seeking = false
    var ownerID = ""
    func update(id: String, fraction: Double, seeking: Bool) {
        ownerID = id
        let f = fraction.isFinite ? max(0, min(1, fraction)) : 0
        // 0.5% 以内的变化不发布，避免每 0.25s 都重绘整个屏幕层
        if abs(f - self.fraction) > 0.005 || f == 0 || f == 1 { self.fraction = f }
        if self.seeking != seeking { self.seeking = seeking }
    }
}

/// 右侧按钮/作者区也要能长按加速：这些控件盖在手势层上面，触摸到不了手势层，
/// 所以由 PlayerPage 把「加速开始/结束」交给这个对象，外层控件按住时直接调用。
@MainActor final class DYBoostControl: ObservableObject {
    /// 正在加速：外层据此淡出按钮和状态图标。
    @Published var boosting = false {
    }
    var press: (Bool) -> Void = { _ in }
    private var held = false
    private var lastEnd = Date.distantPast
    /// 按住或刚松手的一小段时间内，按钮自己的点击要忽略（否则长按加速后松手会变成点赞/评论）。
    var blocksTap: Bool { held || Date().timeIntervalSince(lastEnd) < 0.8 }
    func begin() {
        guard !held else { return }
        held = true
        #if DEBUG
        DYGestureDiagnostics.shared.boostStarts += 1
        #endif
        press(true)
    }
    func end() { guard held else { return }; held = false; lastEnd = Date(); press(false) }
}

/// 长按加速的触发时长。原来 0.5 秒，用户反馈比抖音原版慢、不跟手（issue #4），改 0.3。
enum DYBoostTiming {
    static let holdSeconds: Double = 0.3
}

// Extracted from DouDuo ShortVideoPlayer.swift (GPL-3.0).
struct DYHoldBoost: ViewModifier {
    let control: DYBoostControl
    @GestureState private var holding = false
    func body(content: Content) -> some View {
        content
            .simultaneousGesture(
                LongPressGesture(minimumDuration: DYBoostTiming.holdSeconds)
                    .sequenced(before: DragGesture(minimumDistance: 0))
                    .updating($holding) { value, state, _ in
                        if case .second(true, _) = value { state = true }
                    })
            .onChange(of: holding) { _, now in now ? control.begin() : control.end() }
    }
}


// Extracted from DouDuo DouyinExtras.swift (GPL-3.0).
struct DYDanmaku: Identifiable, Decodable, Equatable {
    let id: String
    let text: String
    let offset: Double      // 秒
}
extension DYDanmaku {
    /// 合并分窗拉到的弹幕：按 id 去重，按时间排序
    static func merged(_ a: [DYDanmaku], _ b: [DYDanmaku]) -> [DYDanmaku] {
        var seen = Set<String>()
        var out: [DYDanmaku] = []
        for d in a + b where seen.insert(d.id).inserted { out.append(d) }
        return out.sorted { $0.offset < $1.offset }
    }
}

// Extracted from DouDuo DouyinExtras.swift (GPL-3.0): danmaku policy + clock.
// MARK: - 弹幕调度策略

/// 仅影响视频滚动弹幕：上方三分之一、密度限流与短时间相同内容去重。
enum DYDanmakuPolicy {
    static let laneHeight: CGFloat = 28
    static let gap: CGFloat = 28
    static let densityKey = "ks_video_danmaku_density_v1" // KS adaptation
    /// 10 秒内重复弹幕去重：固定开
    static let deduplicate = true

    enum Density: Int, CaseIterable, Identifiable {
        case sparse = 0, standard = 1, dense = 2
        var id: Int { rawValue }
        var title: String {
            switch self { case .sparse: "稀疏"; case .standard: "标准"; case .dense: "密集" }
        }
        var maxLanes: Int {
            switch self { case .sparse: 2; case .standard: 4; case .dense: 6 }
        }
        var maxPerSecond: Int {
            switch self { case .sparse: 1; case .standard: 2; case .dense: 4 }
        }
    }
    struct Region { let top: CGFloat; let bottom: CGFloat; let lanes: Int }
    struct Placed { let d: DYDanmaku; let lane: Int; let width: CGFloat; let dur: Double; let start: Double }

    static func region(height: CGFloat, topInset: CGFloat, density: Density) -> Region {
        guard height.isFinite, height >= 0, topInset.isFinite else { return Region(top: 0, bottom: 0, lanes: 0) }
        let bottom = height / 3
        let top = max(0, topInset) + 100
        let available = max(0, ((bottom - top) / laneHeight).rounded(.down))
        return Region(top: top, bottom: bottom, lanes: Int(min(CGFloat(density.maxLanes), available)))
    }

    static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "zh_CN"))
            .split(whereSeparator: { $0.isWhitespace }).joined()
    }

    static func layout(_ items: [DYDanmaku], w: CGFloat, lanes: Int, speed: CGFloat,
                       density: Density, deduplicate: Bool) -> [Placed] {
        guard w.isFinite, w > 0, speed.isFinite, speed > 0, lanes > 0 else { return [] }
        let laneCount = min(lanes, density.maxLanes)
        var free = Array(repeating: -Double.infinity, count: laneCount)
        var out: [Placed] = []
        var seenIDs = Set<String>(), lastShown: [String: Double] = [:]
        // 源数据一扎堆就只放前几条、后面直接丢，视觉上会「一片一片」。
        // 改成：能放就放在原时刻；轨道都占着就顺延（最多 2.5 秒），把成团的弹幕摊成连续流。
        let maxDelay = 2.5
        let sorted = items.enumerated().filter { $0.element.offset.isFinite && $0.element.offset >= 0 }
            .sorted { $0.element.offset == $1.element.offset ? $0.offset < $1.offset : $0.element.offset < $1.element.offset }
        for entry in sorted {
            let d = entry.element
            let text = normalized(d.text)
            guard !d.id.isEmpty, !text.isEmpty, !seenIDs.contains(d.id) else { continue }
            if deduplicate, let last = lastShown[text], d.offset - last < 10 { continue }
            let width = d.text.unicodeScalars.reduce(CGFloat(6)) { $0 + ($1.value < 0x2E80 ? 9 : 16) }
            // 选最早空出来的轨道
            var lane = -1
            var start = Double.infinity
            for (i, f) in free.enumerated() {
                let candidate = max(d.offset, f)
                if candidate < start { start = candidate; lane = i }
            }
            guard lane >= 0, start - d.offset <= maxDelay else { continue }
            free[lane] = start + Double((width + gap) / speed)
            out.append(Placed(d: d, lane: lane, width: width, dur: Double((w + width) / speed), start: start))
            seenIDs.insert(d.id); lastShown[text] = d.offset
        }
        return out
    }
}

// MARK: - 弹幕层（视频）

/// 弹幕时钟：播放器每 0.25 秒报一次进度，弹幕按帧插值出「现在」的视频时间，否则位置一跳一跳。
/// 播放器报一次就校准一次（锚点 = 报的时间 + 报的时刻），中间按播放速率往前推。
struct DYDanmakuClock {
    var anchorTime: Double = 0
    var anchorDate = Date()
    var rate: Double = 1
    var playing = false
    /// 微调速率（±8%）：跟播放器对不上时不再把位置往回拽，而是让弹幕稍快/稍慢一点点追上。
    /// 原来每 0.25 秒把锚点拉回一次 → 弹幕每秒往回抖 4 下（实测平稳时偏差 20～90ms），看着不顺。
    var slew: Double = 0
    /// 快进/拖动后的「冷静期」：播放器在重建音频、缓冲，报上来的时间与暂停状态在抖，只做平滑追赶不硬跳
    var settleUntil = Date.distantPast
    /// 用户每跳转一次 +1：弹幕层看到变化就清屏、从新位置重新出（抖音同款）
    var epoch = 0

    func now(_ d: Date) -> Double {
        playing ? anchorTime + d.timeIntervalSince(anchorDate) * rate * (1 + slew) : anchorTime
    }

    /// 用户主动跳转（拖进度、快进/快退）：直接对齐到目标，并进入冷静期
    mutating func seek(_ t: Double, playing p: Bool, rate r: Double) {
        anchorTime = t; anchorDate = Date(); playing = p; rate = r; slew = 0
        settleUntil = Date().addingTimeInterval(2.5)
        epoch += 1
    }

    /// 用户点了暂停/播放：立刻生效
    mutating func userToggle(_ t: Double, playing p: Bool, rate r: Double) {
        settleUntil = .distantPast
        anchorTime = t; anchorDate = Date(); playing = p; rate = r; slew = 0
    }

    /// 诊断：每次校准时预测值与播放器报告值的偏差（秒）
    static var errSamples: [Double] = []

    mutating func sync(_ t: Double, playing p: Bool, rate r: Double) {
        let now = Date()
        let predicted = self.now(now)
        let err = t - predicted
        let settling = now < settleUntil
        if p, playing {
            Self.errSamples.append(err)
            if Self.errSamples.count >= 40 {
                let e = Self.errSamples
                let absMax = e.map { abs($0) }.max() ?? 0
                let mean = e.reduce(0, +) / Double(e.count)
                DYLiveModel.log("DDDMCLOCK n=\(e.count) mean=\(String(format: "%+.3f", mean))s maxAbs=\(String(format: "%.3f", absMax))s over50ms=\(e.filter { abs($0) > 0.05 }.count)")
                Self.errSamples.removeAll()
            }
        }
        // 冷静期里播放器短暂报「暂停」（缓冲）不跟着停；其余情况状态/倍速变了就硬对齐
        let pausedBlip = settling && !p && playing
        let stateChanged = !pausedBlip && (p != playing || r != rate)
        let hardLimit = settling ? 1.5 : 0.35
        if stateChanged || !playing || abs(err) > hardLimit {
            anchorTime = t; anchorDate = now; slew = 0
            if !pausedBlip { playing = p }
            rate = r
            return
        }
        // 连续：位置不跳，只在 1 秒内用 ±8% 的速率把偏差追平
        anchorTime = predicted; anchorDate = now
        slew = max(-0.08, min(0.08, err / max(rate, 0.25)))
        if settling, abs(err) < 0.1 { settleUntil = .distantPast }
        rate = r
    }
}

/// 抖音同款滚动弹幕：所有弹幕同一速度从右往左飘（同速 → 同一轨道里后面的永远追不上前面的）。

// Extracted from DouDuo TVKit/DTVSupport.swift (GPL-3.0) as DDSettingRow
// (DouDuo aliases DDSettingRow = DTVSettingRow); text colors adapted to
// this app's dark canvas.
struct DDSettingRow<Trailing: View>: View {
    let icon: String
    let tint: Color
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 29, height: 29)
                .background(tint.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body).foregroundStyle(.white).layoutPriority(1)
                if let subtitle { Text(subtitle).font(.footnote).foregroundStyle(.white.opacity(0.55)) }
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.vertical, 2)
    }
}

// Extracted from DouDuo DYSettingsScreen.swift (GPL-3.0).
enum DDSettingTint {
    static let gray = Color(uiColor: .systemGray)
    static let blue = Color(uiColor: .systemBlue)
    static let orange = Color(uiColor: .systemOrange)
    static let green = Color(uiColor: .systemGreen)
    static let red = Color(uiColor: .systemRed)
}
