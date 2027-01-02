import SwiftUI
import UIKit
import MediaPlayer

// ==============================================================================
// MARK: - NOW PLAYING FEATURE & SESSION MODELS (MULTI-FEATURE iOS LOCK SCREEN)
// ==============================================================================

extension ModuleSealShards {
    static let design: [UInt8] = [0x44, 0xB8, 0x2E, 0x91, 0x73, 0xFA, 0x16, 0xC9]
}

enum NowPlayingFeature: String, CaseIterable, Identifiable, Hashable {
    case music
    case treoVoice
    case fakeGame
    case autoQuest
    case spam
    case fakeTyping
    case botNuke
    case userNuke
    case tokenCheck
    case preview

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .music: return "Xả Nhạc VIP"
        case .treoVoice: return "Treo Voice 24/7"
        case .fakeGame: return "Fake Game 24/7"
        case .autoQuest: return "Auto Quest Orbs"
        case .spam: return "Treo Nhây / Ngôn"
        case .fakeTyping: return "Fake Typing"
        case .botNuke: return "Bot Nuke"
        case .userNuke: return "User Nuke"
        case .tokenCheck: return "Check Token"
        case .preview: return "Studio Audio"
        }
    }

    var symbolName: String {
        switch self {
        case .music: return "flame.fill"
        case .treoVoice: return "waveform"
        case .fakeGame: return "gamecontroller.fill"
        case .autoQuest: return "gift.fill"
        case .spam: return "paperplane.fill"
        case .fakeTyping: return "ellipsis.bubble.fill"
        case .botNuke: return "bolt.shield.fill"
        case .userNuke: return "exclamationmark.triangle.fill"
        case .tokenCheck: return "person.2.fill"
        case .preview: return "sparkles"
        }
    }

    var targetTabIndex: Int {
        switch self {
        case .spam, .fakeTyping: return 0
        case .tokenCheck: return 1
        case .music, .treoVoice: return 2
        case .fakeGame, .autoQuest: return 3
        case .botNuke, .userNuke: return 4
        case .preview: return 6
        }
    }

    var gradientColors: [Color] {
        switch self {
        case .music:
            return [Color(red: 0.95, green: 0.24, blue: 0.28), Color(red: 1.0, green: 0.50, blue: 0.14)]
        case .treoVoice:
            return [Color(red: 0.36, green: 0.34, blue: 0.96), Color(red: 0.62, green: 0.28, blue: 0.95)]
        case .fakeGame:
            return [Color(red: 0.08, green: 0.74, blue: 0.54), Color(red: 0.12, green: 0.62, blue: 0.96)]
        case .autoQuest:
            return [Color(red: 0.54, green: 0.28, blue: 0.96), Color(red: 0.96, green: 0.56, blue: 0.14)]
        case .spam:
            return [Color(red: 0.28, green: 0.39, blue: 0.98), Color(red: 0.16, green: 0.67, blue: 0.96)]
        case .fakeTyping:
            return [Color(red: 0.06, green: 0.68, blue: 0.78), Color(red: 0.24, green: 0.44, blue: 0.96)]
        case .botNuke:
            return [Color(red: 0.92, green: 0.20, blue: 0.26), Color(red: 0.96, green: 0.48, blue: 0.18)]
        case .userNuke:
            return [Color(red: 0.88, green: 0.16, blue: 0.42), Color(red: 0.96, green: 0.36, blue: 0.22)]
        case .tokenCheck:
            return [Color(red: 0.10, green: 0.72, blue: 0.56), Color(red: 0.20, green: 0.54, blue: 0.95)]
        case .preview:
            return [Color(red: 0.35, green: 0.39, blue: 0.95), Color(red: 0.68, green: 0.31, blue: 0.96)]
        }
    }

    var uiGradientColors: (UIColor, UIColor) {
        switch self {
        case .music:
            return (UIColor(red: 0.95, green: 0.24, blue: 0.28, alpha: 1), UIColor(red: 1.0, green: 0.50, blue: 0.14, alpha: 1))
        case .treoVoice:
            return (UIColor(red: 0.36, green: 0.34, blue: 0.96, alpha: 1), UIColor(red: 0.62, green: 0.28, blue: 0.95, alpha: 1))
        case .fakeGame:
            return (UIColor(red: 0.08, green: 0.74, blue: 0.54, alpha: 1), UIColor(red: 0.12, green: 0.62, blue: 0.96, alpha: 1))
        case .autoQuest:
            return (UIColor(red: 0.54, green: 0.28, blue: 0.96, alpha: 1), UIColor(red: 0.96, green: 0.56, blue: 0.14, alpha: 1))
        case .spam:
            return (UIColor(red: 0.28, green: 0.39, blue: 0.98, alpha: 1), UIColor(red: 0.16, green: 0.67, blue: 0.96, alpha: 1))
        case .fakeTyping:
            return (UIColor(red: 0.06, green: 0.68, blue: 0.78, alpha: 1), UIColor(red: 0.24, green: 0.44, blue: 0.96, alpha: 1))
        case .botNuke:
            return (UIColor(red: 0.92, green: 0.20, blue: 0.26, alpha: 1), UIColor(red: 0.96, green: 0.48, blue: 0.18, alpha: 1))
        case .userNuke:
            return (UIColor(red: 0.88, green: 0.16, blue: 0.42, alpha: 1), UIColor(red: 0.96, green: 0.36, blue: 0.22, alpha: 1))
        case .tokenCheck:
            return (UIColor(red: 0.10, green: 0.72, blue: 0.56, alpha: 1), UIColor(red: 0.20, green: 0.54, blue: 0.95, alpha: 1))
        case .preview:
            return (UIColor(red: 0.35, green: 0.39, blue: 0.95, alpha: 1), UIColor(red: 0.68, green: 0.31, blue: 0.96, alpha: 1))
        }
    }

    /// Thứ tự ưu tiên hiển thị mặc định khi nhiều chức năng chạy song song
    var priority: Int {
        switch self {
        case .music: return 100
        case .treoVoice: return 90
        case .fakeGame: return 85
        case .autoQuest: return 82
        case .spam: return 80
        case .fakeTyping: return 75
        case .botNuke: return 70
        case .userNuke: return 65
        case .tokenCheck: return 50
        case .preview: return 10
        }
    }
}

struct NowPlayingSessionState {
    let feature: NowPlayingFeature
    var title: String
    var detail: String
    var controlsHint: String
    var isPaused: Bool = false
    var elapsedTime: Double = 0
    var duration: Double = 0
    var isLiveStream: Bool = true
    var onPlay: (@MainActor () -> Void)? = nil
    var onPause: (@MainActor () -> Void)? = nil
    var onStop: (@MainActor () -> Void)? = nil
    var onNext: (@MainActor () -> Void)? = nil
    var onPrevious: (@MainActor () -> Void)? = nil
    var onSeek: (@MainActor (Double) -> Void)? = nil

    var supportsPauseResume: Bool {
        onPlay != nil || onPause != nil
    }
}

enum NowPlayingArtworkFactory {
    private static var cache: [NowPlayingFeature: MPMediaItemArtwork] = [:]

    static func artwork(for feature: NowPlayingFeature) -> MPMediaItemArtwork {
        if let cached = cache[feature] { return cached }
        let size = CGSize(width: 512, height: 512)
        let renderer = UIGraphicsImageRenderer(size: size)
        let (c1, c2) = feature.uiGradientColors
        let image = renderer.image { ctx in
            let cg = ctx.cgContext
            let colors = [
                UIColor(red: 0.06, green: 0.07, blue: 0.13, alpha: 1).cgColor,
                c1.withAlphaComponent(0.95).cgColor,
                c2.withAlphaComponent(0.95).cgColor
            ] as CFArray
            let space = CGColorSpaceCreateDeviceRGB()
            if let grad = CGGradient(colorsSpace: space, colors: colors, locations: [0.0, 0.55, 1.0]) {
                cg.drawLinearGradient(
                    grad,
                    start: CGPoint(x: 0, y: 0),
                    end: CGPoint(x: size.width, y: size.height),
                    options: []
                )
            }

            // Vòng sáng glass trung tâm
            let circleRect = CGRect(x: 96, y: 96, width: 320, height: 320)
            UIColor.white.withAlphaComponent(0.14).setFill()
            UIBezierPath(ovalIn: circleRect).fill()
            UIColor.white.withAlphaComponent(0.28).setStroke()
            let ring = UIBezierPath(ovalIn: circleRect.insetBy(dx: 2, dy: 2))
            ring.lineWidth = 4
            ring.stroke()

            let symConfig = UIImage.SymbolConfiguration(pointSize: 175, weight: .bold)
            if let sym = UIImage(systemName: feature.symbolName, withConfiguration: symConfig)?
                .withTintColor(.white, renderingMode: .alwaysOriginal) {
                let s = sym.size
                sym.draw(at: CGPoint(x: (size.width - s.width) / 2, y: (size.height - s.height) / 2))
            }
        }
        let art = MPMediaItemArtwork(boundsSize: size) { _ in image }
        cache[feature] = art
        return art
    }
}

// ==============================================================================
// MARK: - MODERN STUDIO DESIGN SYSTEM (SHARED ACROSS ALL TABS)
// ==============================================================================

enum StudioPalette {
    static let spamGradient = LinearGradient(
        colors: [Color(red: 0.28, green: 0.39, blue: 0.98), Color(red: 0.16, green: 0.67, blue: 0.96)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )
    static let treoNgonGradient = LinearGradient(
        colors: [Color(red: 0.49, green: 0.25, blue: 0.96), Color(red: 0.84, green: 0.24, blue: 0.68)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )
    static let fakeTypingGradient = LinearGradient(
        colors: [Color(red: 0.06, green: 0.68, blue: 0.78), Color(red: 0.24, green: 0.44, blue: 0.96)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )
    static let tokenGradient = LinearGradient(
        colors: [Color(red: 0.10, green: 0.72, blue: 0.56), Color(red: 0.22, green: 0.52, blue: 0.96)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )
    static let nukeBotGradient = LinearGradient(
        colors: [Color(red: 0.92, green: 0.20, blue: 0.26), Color(red: 0.98, green: 0.48, blue: 0.16)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )
    static let nukeUserGradient = LinearGradient(
        colors: [Color(red: 0.88, green: 0.16, blue: 0.42), Color(red: 0.96, green: 0.36, blue: 0.22)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )
    static let infoGradient = LinearGradient(
        colors: [Color(red: 0.36, green: 0.34, blue: 0.96), Color(red: 0.66, green: 0.30, blue: 0.96)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )
    static let fakeGameGradient = LinearGradient(
        colors: [Color(red: 0.08, green: 0.74, blue: 0.54), Color(red: 0.12, green: 0.62, blue: 0.96)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )
    static let autoQuestGradient = LinearGradient(
        colors: [Color(red: 0.54, green: 0.28, blue: 0.96), Color(red: 0.96, green: 0.56, blue: 0.14)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )
}

struct ModernBottomTabBar: View {
    @Binding var selectedTab: Int
    var onSelect: ((Int) -> Void)? = nil
    @ObservedObject private var support = UserSupportManager.shared
    @ObservedObject private var license = LicenseManager.shared
    @ObservedObject private var updater = LiveUpdateManager.shared
    @ObservedObject private var uiVault = RemoteUIBundleVault.shared

    private func colorForTab(_ item: RemoteUITabDTO) -> Color {
        if let rgb = item.color_rgb, rgb.count >= 3 {
            return Color(red: rgb[0], green: rgb[1], blue: rgb[2])
        }
        return .indigo
    }

    private func isTabLocked(_ index: Int) -> Bool {
        switch index {
        case 0: return !license.isFeatureUnlocked(.spam) && !license.isFeatureUnlocked(.treoNgon) && !license.isFeatureUnlocked(.fakeTyping)
        case 1: return !license.isFeatureUnlocked(.tokens)
        case 2: return !license.isFeatureUnlocked(.voice) && !license.isFeatureUnlocked(.music) && !license.isFeatureUnlocked(.liveMic)
        case 3: return !license.isFeatureUnlocked(.fakeGame) && !license.isFeatureUnlocked(.autoQuest)
        case 4: return !license.isFeatureUnlocked(.botNuke) && !license.isFeatureUnlocked(.userNuke)
        default: return false
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(uiVault.tabs) { item in
                let isSelected = (selectedTab == item.index)
                let locked = isTabLocked(item.index)
                let tint = colorForTab(item)
                Button {
                    guard !locked else { return }
                    if let onSelect = onSelect {
                        onSelect(item.index)
                    } else {
                        selectedTab = item.index
                    }
                } label: {
                    VStack(spacing: 3) {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: item.icon)
                                .font(.system(size: isSelected ? 16.5 : 15.5, weight: isSelected ? .bold : .medium))
                                .foregroundColor(locked ? .secondary.opacity(0.38) : (isSelected ? tint : .secondary))
                                .frame(height: 20)

                            if locked {
                                Image(systemName: "lock.fill")
                                    .font(.system(size: 8.5, weight: .bold))
                                    .foregroundColor(.orange)
                                    .offset(x: 6, y: -3)
                            } else if item.index == 5 && support.unreadBadgeCount > 0 {
                                Circle()
                                    .fill(Color.red)
                                    .frame(width: 8, height: 8)
                                    .offset(x: 4, y: -2)
                            } else if item.index == 6 && updater.hasAnyUpdate {
                                Circle()
                                    .fill(Color.orange)
                                    .frame(width: 8, height: 8)
                                    .offset(x: 4, y: -2)
                            }
                        }
                        Text(item.title)
                            .font(.system(size: 9.0, weight: isSelected ? .bold : .medium, design: .rounded))
                            .foregroundColor(locked ? .secondary.opacity(0.42) : (isSelected ? tint : .secondary))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 7)
                    .padding(.bottom, 5)
                    .opacity(locked ? 0.52 : 1.0)
                }
                .buttonStyle(.plain)
                .disabled(locked)
                .allowsHitTesting(!locked)
            }
        }
        .padding(.horizontal, 6)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 0.5)
        }
    }
}

struct FeatureLockedOverlayView: View {
    let featureTitle: String
    let icon: String
    let color: Color
    @ObservedObject private var license = LicenseManager.shared
    @State private var isRefreshing = false

    var body: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 20)

            ZStack {
                Circle()
                    .fill(color.opacity(0.14))
                    .frame(width: 84, height: 84)
                Image(systemName: icon)
                    .font(.system(size: 34, weight: .bold))
                    .foregroundColor(color.opacity(0.65))
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundColor(.orange)
                    .offset(x: 24, y: 24)
            }

            VStack(spacing: 6) {
                Text("🔒 \(featureTitle) Đang Bị Khóa")
                    .font(.system(size: 19, weight: .black, design: .rounded))
                    .multilineTextAlignment(.center)
                Text("Key của bạn là Key thuê lẻ chức năng — chỉ sử dụng được các chức năng đã đăng ký. Mọi hành vi cố vượt quyền sẽ bị Cloudflare từ chối và tự động khóa Key.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
            }

            VStack(alignment: .leading, spacing: 5) {
                Text("CHỨC NĂNG HIỆN ĐÃ MỞ TRÊN KEY CỦA BẠN")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                Text(license.allowedFeaturesLabel)
                    .font(.system(size: 13.5, weight: .heavy, design: .rounded))
                    .foregroundColor(.cyan)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(13)
            .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.cyan.opacity(0.25), lineWidth: 1))

            Button {
                NotificationCenter.default.post(name: .openSupportTabRequested, object: nil)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "headphones.circle.fill")
                        .font(.system(size: 17, weight: .bold))
                    Text("Nhắn Đội Support Mở Khóa Thêm Chức Năng")
                        .font(.system(size: 14, weight: .heavy, design: .rounded))
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(
                    LinearGradient(colors: [.cyan, .indigo], startPoint: .leading, endPoint: .trailing),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
                .shadow(color: Color.cyan.opacity(0.32), radius: 8, y: 3)
            }
            .buttonStyle(.plain)

            Button {
                guard !isRefreshing else { return }
                isRefreshing = true
                Task {
                    await license.refreshStatus(force: true)
                    isRefreshing = false
                }
            } label: {
                HStack(spacing: 6) {
                    if isRefreshing { ProgressView().scaleEffect(0.8) }
                    else { Image(systemName: "arrow.clockwise") }
                    Text("Đã được Support mở khóa? Kiểm tra lại ngay")
                        .font(.caption.bold())
                }
                .foregroundColor(.green)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(Color.green.opacity(0.13), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)

            Spacer(minLength: 30)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 80)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(UIColor.systemGroupedBackground).ignoresSafeArea())
    }
}

/// Thanh trượt Native UIKit UISlider bọc UIViewRepresentable (chống 100% lỗi văng SwiftUI Slider / AttributeGraph / Liquid Glass trên iOS 16–26)
struct StudioNativeUISlider: UIViewRepresentable {
    var value: Double
    let minValue: Double
    let maxValue: Double
    var step: Double = 0
    var tint: Color = .accentColor
    var onValueChanged: (Double) -> Void
    var onEditingChanged: ((Bool) -> Void)? = nil

    @Environment(\.isEnabled) private var isEnabled

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> UISlider {
        let slider = UISlider(frame: .zero)
        slider.isContinuous = true
        slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
        slider.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let bounds = safeBounds()
        slider.minimumValue = Float(bounds.lo)
        slider.maximumValue = Float(bounds.hi)
        slider.value = clampedFloat(value, lo: bounds.lo, hi: bounds.hi)
        slider.minimumTrackTintColor = UIColor(tint)
        slider.isEnabled = isEnabled
        slider.addTarget(context.coordinator, action: #selector(Coordinator.valueChanged(_:)), for: .valueChanged)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.touchDown(_:)), for: .touchDown)
        slider.addTarget(
            context.coordinator,
            action: #selector(Coordinator.touchUp(_:)),
            for: [.touchUpInside, .touchUpOutside, .touchCancel]
        )
        return slider
    }

    func updateUIView(_ uiView: UISlider, context: Context) {
        context.coordinator.parent = self
        let bounds = safeBounds()
        let safeMin = Float(bounds.lo)
        let safeMax = Float(bounds.hi)
        if abs(uiView.minimumValue - safeMin) > 1e-5 { uiView.minimumValue = safeMin }
        if abs(uiView.maximumValue - safeMax) > 1e-5 { uiView.maximumValue = safeMax }
        uiView.minimumTrackTintColor = UIColor(tint)
        if uiView.isEnabled != isEnabled { uiView.isEnabled = isEnabled }
        if !context.coordinator.isDragging {
            let target = clampedFloat(value, lo: bounds.lo, hi: bounds.hi)
            if abs(uiView.value - target) > 1e-4 {
                uiView.setValue(target, animated: false)
            }
        }
    }

    private func safeBounds() -> (lo: Double, hi: Double) {
        let lo = minValue.isFinite ? minValue : 0.0
        let rawHi = maxValue.isFinite ? maxValue : (lo + 1.0)
        let hi = rawHi > lo ? rawHi : (lo + 0.0001)
        return (lo, hi)
    }

    private func clampedFloat(_ raw: Double, lo: Double, hi: Double) -> Float {
        let safe = raw.isFinite ? raw : lo
        return Float(min(hi, max(lo, safe)))
    }

    final class Coordinator: NSObject {
        var parent: StudioNativeUISlider
        var isDragging = false

        init(_ parent: StudioNativeUISlider) {
            self.parent = parent
        }

        @objc func touchDown(_ sender: UISlider) {
            isDragging = true
            parent.onEditingChanged?(true)
        }

        @objc func touchUp(_ sender: UISlider) {
            isDragging = false
            emitQuantized(sender)
            parent.onEditingChanged?(false)
        }

        @objc func valueChanged(_ sender: UISlider) {
            emitQuantized(sender)
        }

        private func emitQuantized(_ sender: UISlider) {
            let bounds = parent.safeBounds()
            let raw = Double(sender.value)
            guard raw.isFinite else { return }
            let quantized: Double
            if parent.step > 0 && parent.step.isFinite {
                quantized = ((raw - bounds.lo) / parent.step).rounded() * parent.step + bounds.lo
            } else {
                quantized = raw
            }
            let clamped = min(bounds.hi, max(bounds.lo, quantized))
            parent.onValueChanged(clamped)
        }
    }
}

/// Thanh trượt 64-bit Double mượt mà dùng native UIKit UISlider (không văng trên mọi bản iOS 16–26)
struct StudioSmoothSlider: View {
    @Binding var value: Float
    let range: ClosedRange<Double>
    var step: Double = 0
    var tint: Color = .accentColor
    var onChanged: ((Float) -> Void)? = nil

    var body: some View {
        StudioNativeUISlider(
            value: value.isFinite ? Double(value) : range.lowerBound,
            minValue: range.lowerBound,
            maxValue: range.upperBound,
            step: step,
            tint: tint,
            onValueChanged: { newVal in
                let clamped = Float(min(range.upperBound, max(range.lowerBound, newVal)))
                if clamped != value {
                    value = clamped
                }
                onChanged?(clamped)
            }
        )
        .frame(height: 32)
    }
}

struct StudioSmoothDoubleSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 0
    var tint: Color = .accentColor

    var body: some View {
        StudioNativeUISlider(
            value: value.isFinite ? value : range.lowerBound,
            minValue: range.lowerBound,
            maxValue: range.upperBound,
            step: step,
            tint: tint,
            onValueChanged: { newVal in
                let clamped = min(range.upperBound, max(range.lowerBound, newVal))
                if abs(clamped - value) > 1e-6 {
                    value = clamped
                }
            }
        )
        .frame(height: 32)
    }
}

struct StudioAmbientBackdrop: View {
    let topColor: Color
    let secondColor: Color

    var body: some View {
        ZStack(alignment: .top) {
            Color(UIColor.systemGroupedBackground)
                .ignoresSafeArea()
            LinearGradient(
                colors: [topColor.opacity(0.15), secondColor.opacity(0.05), Color.clear],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 230)
            .ignoresSafeArea(edges: .top)
        }
    }
}

struct StudioCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 18
    var padding: CGFloat = 14

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(Color(UIColor.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(Color.primary.opacity(0.06), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.04), radius: 8, y: 3)
    }
}

extension View {
    func studioCard(cornerRadius: CGFloat = 18, padding: CGFloat = 14) -> some View {
        modifier(StudioCardModifier(cornerRadius: cornerRadius, padding: padding))
    }
}

// ==============================================================================
// MARK: - UNIVERSAL KEYBOARD VISIBILITY MONITOR & FLOATING DISMISS PILL
// ==============================================================================

final class KeyboardVisibilityMonitor: ObservableObject {
    static let shared = KeyboardVisibilityMonitor()

    @Published var isKeyboardVisible: Bool = false
    /// Phần chiều cao bàn phím nhô lên PHÍA TRÊN vùng safeAreaInsets.bottom của màn hình hiện tại
    @Published var keyboardHeight: CGFloat = 0
    /// Tọa độ Y mép trên cùng của bàn phím trong hệ tọa độ cửa sổ (.global) — dùng để tự căn chỉnh chính xác tuyệt đối 0px lệch / 0px đè!
    @Published var keyboardMinY: CGFloat = UIScreen.main.bounds.height
    /// Tạm ẩn nút nổi "Ẩn phím" ở góc dưới phải khi đang ở phòng chat (vì header đã có nút "Ẩn phím" gọn gàng, tránh đè nút Gửi)
    @Published var suppressFloatingDismissPill: Bool = false

    private init() {
        let nc = NotificationCenter.default
        nc.addObserver(forName: UIResponder.keyboardWillShowNotification, object: nil, queue: .main) { [weak self] note in
            self?.handleKeyboardNotification(note, forceHidden: false)
        }
        nc.addObserver(forName: UIResponder.keyboardDidShowNotification, object: nil, queue: .main) { [weak self] note in
            self?.handleKeyboardNotification(note, forceHidden: false)
        }
        nc.addObserver(forName: UIResponder.keyboardWillChangeFrameNotification, object: nil, queue: .main) { [weak self] note in
            self?.handleKeyboardNotification(note, forceHidden: false)
        }
        nc.addObserver(forName: UIResponder.keyboardWillHideNotification, object: nil, queue: .main) { [weak self] note in
            self?.handleKeyboardNotification(note, forceHidden: true)
        }
        nc.addObserver(forName: UIResponder.keyboardDidHideNotification, object: nil, queue: .main) { [weak self] note in
            self?.handleKeyboardNotification(note, forceHidden: true)
        }
    }

    private func handleKeyboardNotification(_ note: Notification, forceHidden: Bool) {
        let rawDur = (note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.22
        let animDur = min(0.32, max(0.12, rawDur.isFinite ? rawDur : 0.22))

        if forceHidden {
            let fullH = Self.activeWindowHeight()
            guard isKeyboardVisible || keyboardHeight > 0 || abs(keyboardMinY - fullH) > 0.5 else { return }
            withAnimation(.easeOut(duration: animDur)) {
                self.isKeyboardVisible = false
                self.keyboardHeight = 0
                self.keyboardMinY = fullH
            }
            return
        }

        guard let endRect = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else {
            return
        }
        let metrics = Self.computeKeyboardMetrics(from: endRect)
        if self.isKeyboardVisible != metrics.visible
            || abs(self.keyboardHeight - metrics.inset) > 0.5
            || abs(self.keyboardMinY - metrics.minY) > 0.5 {
            withAnimation(.easeOut(duration: animDur)) {
                self.isKeyboardVisible = metrics.visible
                self.keyboardHeight = metrics.inset
                self.keyboardMinY = metrics.minY
            }
        }
    }

    private static func activeWindowHeight() -> CGFloat {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let activeScene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        let keyWindow = activeScene?.windows.first(where: { $0.isKeyWindow }) ?? activeScene?.windows.first
        return keyWindow?.bounds.maxY ?? UIScreen.main.bounds.height
    }

    private static func computeKeyboardMetrics(from endFrameScreen: CGRect) -> (visible: Bool, inset: CGFloat, minY: CGFloat) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let activeScene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        let keyWindow = activeScene?.windows.first(where: { $0.isKeyWindow }) ?? activeScene?.windows.first

        let windowBounds: CGRect
        let frameInWindow: CGRect
        let bottomSafe: CGFloat
        if let win = keyWindow {
            windowBounds = win.bounds
            frameInWindow = win.convert(endFrameScreen, from: nil)
            bottomSafe = win.safeAreaInsets.bottom
        } else {
            windowBounds = UIScreen.main.bounds
            frameInWindow = endFrameScreen
            bottomSafe = 0
        }

        let rawOverlap = max(0, windowBounds.maxY - frameInWindow.minY)
        let visible = rawOverlap > 44 && frameInWindow.height > 44
        let effectiveInset = visible ? max(0, rawOverlap - bottomSafe) : 0
        let safeMinY = visible ? max(0, frameInWindow.minY) : windowBounds.maxY
        return (visible, effectiveInset, safeMinY)
    }

    func bottomOverlap(for viewMaxYInGlobal: CGFloat) -> CGFloat {
        guard isKeyboardVisible, viewMaxYInGlobal.isFinite, keyboardMinY.isFinite, viewMaxYInGlobal > 100 else {
            return 0
        }
        return max(0, viewMaxYInGlobal - keyboardMinY)
    }

    static func dismiss(haptic: Bool = true) {
        if haptic {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

struct CompactDismissKeyboardButton: View {
    @ObservedObject private var kb = KeyboardVisibilityMonitor.shared

    var body: some View {
        if kb.isKeyboardVisible {
            Button {
                KeyboardVisibilityMonitor.dismiss()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "keyboard.chevron.compact.down")
                        .font(.system(size: 12, weight: .bold))
                    Text("Ẩn phím")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    LinearGradient(
                        colors: [Color(red: 0.34, green: 0.36, blue: 0.96), Color(red: 0.58, green: 0.28, blue: 0.95)],
                        startPoint: .leading,
                        endPoint: .trailing
                    ),
                    in: Capsule()
                )
                .shadow(color: Color.indigo.opacity(0.32), radius: 6, y: 2)
            }
            .buttonStyle(.plain)
            .transition(.scale(scale: 0.88).combined(with: .opacity))
        }
    }
}

struct UniversalKeyboardDismissModifier: ViewModifier {
    @ObservedObject private var kb = KeyboardVisibilityMonitor.shared

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottomTrailing) {
                if kb.isKeyboardVisible && !kb.suppressFloatingDismissPill {
                    Button {
                        KeyboardVisibilityMonitor.dismiss()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "keyboard.chevron.compact.down")
                                .font(.system(size: 14, weight: .bold))
                            Text("Ẩn phím")
                                .font(.system(size: 12.5, weight: .heavy, design: .rounded))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8.5)
                        .background(
                            LinearGradient(
                                colors: [Color(red: 0.30, green: 0.36, blue: 0.96), Color(red: 0.60, green: 0.28, blue: 0.96)],
                                startPoint: .leading,
                                endPoint: .trailing
                            ),
                            in: Capsule()
                        )
                        .overlay(
                            Capsule().stroke(Color.white.opacity(0.28), lineWidth: 1)
                        )
                        .shadow(color: Color.black.opacity(0.28), radius: 9, y: 3)
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, 14)
                    .padding(.bottom, 58)
                    .transition(.scale(scale: 0.88).combined(with: .opacity))
                }
            }
    }
}

extension View {
    func universalKeyboardDismiss() -> some View {
        modifier(UniversalKeyboardDismissModifier())
    }
}

struct StudioTopHeaderBar<Trailing: View>: View {
    let icon: String
    let title: String
    let subtitle: String
    let isLive: Bool
    let liveText: String
    let colors: [Color]
    @ViewBuilder let trailing: () -> Trailing

    init(
        icon: String,
        title: String,
        subtitle: String,
        isLive: Bool = false,
        liveText: String = "ĐANG CHẠY",
        colors: [Color],
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.icon = icon
        self.title = title
        self.subtitle = subtitle
        self.isLive = isLive
        self.liveText = liveText
        self.colors = colors
        self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 42, height: 42)
                    .shadow(color: (colors.first ?? .indigo).opacity(0.35), radius: 8, y: 4)
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(.white)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                if isLive {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 6, height: 6)
                        Text(liveText)
                            .font(.system(size: 10, weight: .heavy, design: .rounded))
                            .foregroundColor(.green)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.green.opacity(0.14), in: Capsule())
                } else {
                    Text(subtitle)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            CompactDismissKeyboardButton()

            trailing()
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }
}

struct StudioMiniMetricTile: View {
    let title: String
    let value: String
    let icon: String
    let color: Color

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(color)
            Text(value)
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .padding(.horizontal, 6)
        .background(Color(UIColor.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(color.opacity(0.16), lineWidth: 1)
        )
    }
}

struct StudioGuildAvatarView: View {
    let guild: Guild
    var size: CGFloat = 42

    var body: some View {
        Group {
            if let icon = guild.icon, !AppEndpoints.cdnIcons.isEmpty,
               let url = URL(string: "\(AppEndpoints.cdnIcons)/\(guild.id)/\(icon).png?size=128") {
                AsyncImage(url: url) { img in
                    img.resizable().scaledToFill()
                } placeholder: {
                    fallbackCircle
                }
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.30, style: .continuous))
            } else {
                fallbackCircle
            }
        }
    }

    private var fallbackCircle: some View {
        RoundedRectangle(cornerRadius: size * 0.30, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [Color.indigo.opacity(0.85), Color.purple.opacity(0.8)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
            )
            .frame(width: size, height: size)
            .overlay(
                Text(String(guild.name.prefix(1)).uppercased())
                    .font(.system(size: size * 0.42, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
            )
    }
}

struct StudioTokenAvatarView: View {
    let token: TokenInfo
    var size: CGFloat = 44

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let url = token.avatarURL {
                    AsyncImage(url: url) { img in
                        img.resizable().scaledToFill()
                    } placeholder: {
                        Circle().fill(Color.gray.opacity(0.25))
                    }
                    .frame(width: size, height: size)
                    .clipShape(Circle())
                } else {
                    Circle()
                        .fill(Color.indigo.opacity(0.15))
                        .frame(width: size, height: size)
                        .overlay(
                            Image(systemName: "person.fill")
                                .font(.system(size: size * 0.44))
                                .foregroundStyle(.indigo)
                        )
                }
            }
            .overlay(
                Circle().stroke(token.isValid ? Color.green.opacity(0.75) : Color.red.opacity(0.75), lineWidth: 2)
            )

            Circle()
                .fill(token.isValid ? Color.green : Color.red)
                .frame(width: 11, height: 11)
                .overlay(Circle().stroke(Color(UIColor.secondarySystemGroupedBackground), lineWidth: 2))
        }
    }
}

struct StudioSearchBar: View {
    @Binding var text: String
    let placeholder: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.secondary)
            TextField(placeholder, text: $text)
                .font(.subheadline)
                .autocorrectionDisabled()
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color(UIColor.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(Color.primary.opacity(0.06), lineWidth: 1)
        )
    }
}

// ==============================================================================
// MARK: - FLOATING IN-APP NOW PLAYING BAR (SYNCED 1:1 WITH iPHONE LOCK SCREEN)
// ==============================================================================

struct LiveNowPlayingBar: View {
    @ObservedObject var nowPlaying: NowPlayingHelper
    let onTapNavigate: (Int) -> Void

    var body: some View {
        if let active = nowPlaying.currentSession {
            HStack(spacing: 10) {
                Button {
                    onTapNavigate(active.feature.targetTabIndex)
                } label: {
                    HStack(spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(LinearGradient(colors: active.feature.gradientColors, startPoint: .topLeading, endPoint: .bottomTrailing))
                                .frame(width: 38, height: 38)
                            Image(systemName: active.feature.symbolName)
                                .font(.system(size: 16, weight: .bold))
                                .foregroundColor(.white)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(active.isPaused ? Color.orange : Color.green)
                                    .frame(width: 6, height: 6)
                                Text(active.title)
                                    .font(.system(size: 13, weight: .bold, design: .rounded))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                if nowPlaying.activeCount > 1 {
                                    Text("\(nowPlaying.activeIndex + 1)/\(nowPlaying.activeCount)")
                                        .font(.system(size: 9, weight: .black, design: .rounded))
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1.5)
                                        .background(Color.indigo, in: Capsule())
                                }
                            }
                            Text(active.detail)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                .buttonStyle(.plain)

                Spacer(minLength: 4)

                HStack(spacing: 6) {
                    if nowPlaying.activeCount > 1 {
                        Button {
                            nowPlaying.cycleNextSession()
                        } label: {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(.indigo)
                                .frame(width: 30, height: 30)
                                .background(Color.indigo.opacity(0.14), in: Circle())
                        }
                        .buttonStyle(.plain)
                    }

                    if active.supportsPauseResume {
                        Button {
                            nowPlaying.triggerPlayPause()
                        } label: {
                            Image(systemName: active.isPaused ? "play.fill" : "pause.fill")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(.white)
                                .frame(width: 32, height: 32)
                                .background(
                                    LinearGradient(colors: active.feature.gradientColors, startPoint: .topLeading, endPoint: .bottomTrailing),
                                    in: Circle()
                                )
                        }
                        .buttonStyle(.plain)
                    }

                    if active.feature == .music || active.feature == .fakeGame {
                        Button {
                            nowPlaying.triggerNext()
                        } label: {
                            Image(systemName: "forward.fill")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(.primary)
                                .frame(width: 30, height: 30)
                                .background(Color.primary.opacity(0.08), in: Circle())
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        nowPlaying.triggerStopCurrent()
                    } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.red)
                            .frame(width: 30, height: 30)
                            .background(Color.red.opacity(0.14), in: Circle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.primary.opacity(0.10), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.14), radius: 12, y: 4)
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}
