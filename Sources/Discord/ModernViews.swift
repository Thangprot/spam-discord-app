import SwiftUI
import UIKit
import UniformTypeIdentifiers
import MediaPlayer
import AVFoundation
import CoreImage
import Vision

// ==============================================================================
// MARK: - MAIN TAB VIEW (MODERN STUDIO SHELL + FLOATING iPHONE NOW PLAYING BAR)
// ==============================================================================

extension ModuleSealShards {
    static let views: [UInt8] = [0x3B, 0x84, 0xD2, 0x17, 0xF5, 0x6A, 0x90, 0x4E]
}
struct MainTabView: View {
    @ObservedObject private var nowPlaying = NowPlayingHelper.shared
    @ObservedObject private var license = LicenseManager.shared
    @ObservedObject private var updater = LiveUpdateManager.shared
    @ObservedObject private var uiVault = RemoteUIBundleVault.shared
    @ObservedObject private var kb = KeyboardVisibilityMonitor.shared
    @ObservedObject private var multiTask = MultiTaskCoordinator.shared
    @State private var selectedTab: Int = 0
    @State private var loadedTabs: Set<Int> = [0]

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

    private func firstUnlockedTab() -> Int {
        for idx in [0, 2, 3, 4, 1, 5] {
            if !isTabLocked(idx) { return idx }
        }
        return 5
    }

    private func selectTabSynchronously(_ target: Int) {
        guard !isTabLocked(target) else { return }
        if selectedTab != target && kb.isKeyboardVisible {
            KeyboardVisibilityMonitor.dismiss(haptic: false)
        }
        kb.suppressFloatingDismissPill = (target == 5)
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) {
            loadedTabs.insert(target)
            selectedTab = target
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            ZStack {
                if loadedTabs.contains(0) {
                    Group {
                        if license.isFeatureUnlocked(.spam) || license.isFeatureUnlocked(.treoNgon) || license.isFeatureUnlocked(.fakeTyping) {
                            SpamView(isActive: selectedTab == 0)
                        } else {
                            FeatureLockedOverlayView(featureTitle: uiVault.tab(index: 0)?.locked_title ?? "", icon: uiVault.tab(index: 0)?.icon ?? "lock.fill", color: .blue)
                        }
                    }
                    .opacity(selectedTab == 0 ? 1 : 0)
                    .allowsHitTesting(selectedTab == 0)
                }

                if loadedTabs.contains(1) {
                    Group {
                        if license.isFeatureUnlocked(.tokens) {
                            TokenListView()
                        } else {
                            FeatureLockedOverlayView(featureTitle: uiVault.tab(index: 1)?.locked_title ?? "", icon: uiVault.tab(index: 1)?.icon ?? "lock.fill", color: .teal)
                        }
                    }
                    .opacity(selectedTab == 1 ? 1 : 0)
                    .allowsHitTesting(selectedTab == 1)
                }

                if loadedTabs.contains(2) {
                    Group {
                        if license.isFeatureUnlocked(.voice) || license.isFeatureUnlocked(.music) || license.isFeatureUnlocked(.liveMic) {
                            VoiceRoomTabView()
                        } else {
                            FeatureLockedOverlayView(featureTitle: uiVault.tab(index: 2)?.locked_title ?? "", icon: uiVault.tab(index: 2)?.icon ?? "lock.fill", color: .purple)
                        }
                    }
                    .opacity(selectedTab == 2 ? 1 : 0)
                    .allowsHitTesting(selectedTab == 2)
                }

                if loadedTabs.contains(3) {
                    Group {
                        if license.isFeatureUnlocked(.fakeGame) || license.isFeatureUnlocked(.autoQuest) {
                            FakeGameTabView()
                        } else {
                            FeatureLockedOverlayView(featureTitle: uiVault.tab(index: 3)?.locked_title ?? "", icon: uiVault.tab(index: 3)?.icon ?? "lock.fill", color: .green)
                        }
                    }
                    .opacity(selectedTab == 3 ? 1 : 0)
                    .allowsHitTesting(selectedTab == 3)
                }

                if loadedTabs.contains(4) {
                    Group {
                        if license.isFeatureUnlocked(.botNuke) || license.isFeatureUnlocked(.userNuke) {
                            NukeTabView()
                        } else {
                            FeatureLockedOverlayView(featureTitle: uiVault.tab(index: 4)?.locked_title ?? "", icon: uiVault.tab(index: 4)?.icon ?? "lock.fill", color: .red)
                        }
                    }
                    .opacity(selectedTab == 4 ? 1 : 0)
                    .allowsHitTesting(selectedTab == 4)
                }

                if loadedTabs.contains(5) {
                    UserSupportTabView()
                        .ignoresSafeArea(.keyboard, edges: .bottom)
                        .opacity(selectedTab == 5 ? 1 : 0)
                        .allowsHitTesting(selectedTab == 5)
                }

                if loadedTabs.contains(6) {
                    AboutView()
                        .opacity(selectedTab == 6 ? 1 : 0)
                        .allowsHitTesting(selectedTab == 6)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if !(selectedTab == 5 && kb.isKeyboardVisible) {
                VStack(spacing: 0) {
                    if let toastMsg = updater.transientToast {
                        HStack(spacing: 8) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(.white)
                            Text(toastMsg)
                                .font(.system(size: 12, weight: .bold, design: .rounded))
                                .foregroundColor(.white)
                                .lineLimit(2)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 13)
                        .padding(.vertical, 9)
                        .background(
                            LinearGradient(colors: [Color(red: 0.38, green: 0.30, blue: 0.96), Color(red: 0.08, green: 0.65, blue: 0.90)], startPoint: .leading, endPoint: .trailing),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                        )
                        .shadow(color: Color.black.opacity(0.22), radius: 8, y: 3)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 6)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }

                    if let ann = updater.activeAnnouncementBanner, !updater.hasAnyUpdate {
                        HStack(spacing: 8) {
                            Image(systemName: "megaphone.fill")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(.yellow)
                            Text(ann)
                                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                                .foregroundColor(.white)
                                .lineLimit(2)
                            Spacer(minLength: 4)
                            Button {
                                withAnimation(.easeOut(duration: 0.2)) {
                                    updater.dismissAnnouncement(ann)
                                }
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 15))
                                    .foregroundColor(.white.opacity(0.75))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color(red: 0.12, green: 0.15, blue: 0.26).opacity(0.95), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(Color.indigo.opacity(0.4), lineWidth: 1))
                        .padding(.horizontal, 14)
                        .padding(.bottom, 6)
                    }

                    if updater.hasAnyUpdate && selectedTab != 6 {
                        HStack(spacing: 9) {
                            Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundColor(.white)

                            VStack(alignment: .leading, spacing: 1) {
                                Text("Bản cập nhật mới \(updater.targetVersionDisplay)")
                                    .font(.system(size: 12.5, weight: .heavy, design: .rounded))
                                    .foregroundColor(.white)
                                Text("Bấm Cập nhật để nâng cấp & sửa lỗi ngay (không xóa app)")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundColor(.white.opacity(0.88))
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)

                            Button {
                                updater.showUpdateSheet = true
                            } label: {
                                Text("Cập nhật")
                                    .font(.system(size: 11.5, weight: .black, design: .rounded))
                                    .foregroundColor(Color(red: 0.16, green: 0.12, blue: 0.38))
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 6)
                                    .background(Color.white, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(
                            LinearGradient(colors: [Color(red: 0.94, green: 0.44, blue: 0.12), Color(red: 0.56, green: 0.26, blue: 0.96)], startPoint: .leading, endPoint: .trailing),
                            in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                        )
                        .shadow(color: Color.orange.opacity(0.32), radius: 10, y: 3)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 6)
                        .onTapGesture {
                            updater.showUpdateSheet = true
                        }
                    }

                    if multiTask.isParallelActive {
                        HStack(spacing: 7) {
                            Image(systemName: "square.stack.3d.up.fill")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(.white)
                            Text("Song song (\(multiTask.activeTasks.count)): \(multiTask.activeSummaryText)")
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                                .foregroundColor(.white)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            LinearGradient(colors: [Color(red: 0.36, green: 0.28, blue: 0.94), Color(red: 0.08, green: 0.68, blue: 0.82)], startPoint: .leading, endPoint: .trailing),
                            in: Capsule()
                        )
                        .shadow(color: Color.indigo.opacity(0.24), radius: 6, y: 2)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 5)
                    }

                    LiveNowPlayingBar(nowPlaying: nowPlaying) { targetTab in
                        selectTabSynchronously(targetTab)
                    }
                    .animation(.spring(response: 0.35, dampingFraction: 0.82), value: nowPlaying.currentSession?.feature)

                    ModernBottomTabBar(selectedTab: $selectedTab) { targetTab in
                        selectTabSynchronously(targetTab)
                    }
                }
                .ignoresSafeArea(.keyboard, edges: .bottom)
            }
        }
        .sheet(isPresented: $updater.showUpdateSheet) {
            LiveUpdateSheetView()
                .interactiveDismissDisabled(updater.isForceUpdateRequired)
        }
        .alert(
            multiTask.blockAlert?.title ?? "Thông báo",
            isPresented: Binding(
                get: { multiTask.blockAlert != nil },
                set: { if !$0 { multiTask.blockAlert = nil } }
            ),
            presenting: multiTask.blockAlert
        ) { alertInfo in
            if alertInfo.isLicenseLocked {
                Button("Mở khóa (Support)") {
                    multiTask.blockAlert = nil
                    selectTabSynchronously(5)
                }
            }
            if !alertInfo.stopTargetGroups.isEmpty {
                Button(alertInfo.stopButtonTitle, role: .destructive) {
                    let targets = alertInfo.stopTargetGroups
                    multiTask.blockAlert = nil
                    multiTask.stopGroups(targets)
                }
            }
            Button("Đóng", role: .cancel) {
                multiTask.blockAlert = nil
            }
        } message: { alertInfo in
            Text(alertInfo.message)
        }
        .onAppear {
            if isTabLocked(selectedTab) {
                selectTabSynchronously(firstUnlockedTab())
            }
            kb.suppressFloatingDismissPill = (selectedTab == 5)
        }
        .onDisappear {
            kb.suppressFloatingDismissPill = false
        }
        .onChange(of: selectedTab) { newTab in
            kb.suppressFloatingDismissPill = (newTab == 5)
        }
        .onChange(of: license.allowedFeatures) { _ in
            if isTabLocked(selectedTab) {
                selectTabSynchronously(firstUnlockedTab())
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .openSupportTabRequested)) { _ in
            selectTabSynchronously(5)
        }
    }
}

// ==============================================================================
// MARK: - QR LICENSE KEY SCANNER (QUÉT CAMERA TRỰC TIẾP + ĐỌC ẢNH QR TỪ THƯ VIỆN)
// ==============================================================================

enum LicenseQRKeyHelper {
    /// Trích xuất chuỗi License Key chuẩn từ nội dung mã QR (hỗ trợ cả mã key thuần, link ?key=..., hoặc văn bản kèm key)
    static func extractKey(from raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let comps = URLComponents(string: trimmed),
           let qKey = comps.queryItems?.first(where: { $0.name.lowercased() == "key" })?.value {
            let cleanQ = qKey.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            if cleanQ.count >= 6 { return cleanQ }
        }

        // Ưu tiên bắt định dạng chuẩn kiểu QT-XXXX-XXXX-XXXX / VIP-XXXX-XXXX
        if let regex = try? NSRegularExpression(pattern: "\\b[A-Za-z0-9]{2,8}(?:-[A-Za-z0-9]{3,10}){2,6}\\b") {
            let ns = trimmed as NSString
            let matches = regex.matches(in: trimmed, range: NSRange(location: 0, length: ns.length))
            if let first = matches.first {
                return ns.substring(with: first.range).uppercased()
            }
        }

        // Hỗ trợ mã key liền mạch không khoảng trắng
        if let plainRegex = try? NSRegularExpression(pattern: "^[A-Za-z0-9_-]{6,64}$") {
            let ns = trimmed as NSString
            if plainRegex.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)) != nil {
                return trimmed.uppercased()
            }
        }
        return nil
    }

    static func decodeKey(from imageURL: URL) -> String? {
        if let data = try? Data(contentsOf: imageURL), let img = UIImage(data: data) {
            return decodeKey(from: img)
        }
        if let img = UIImage(contentsOfFile: imageURL.path) {
            return decodeKey(from: img)
        }
        return nil
    }

    static func decodeKey(from image: UIImage) -> String? {
        let normalized = normalizeOrientation(image)
        guard let cg = normalized.cgImage else { return nil }

        // Lớp 1: CoreImage CIDetector độ chính xác cao
        let ciImage = CIImage(cgImage: cg)
        if let detector = CIDetector(
            ofType: CIDetectorTypeQRCode,
            context: nil,
            options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]
        ) {
            let features = detector.features(in: ciImage)
            for case let qr as CIQRCodeFeature in features {
                if let msg = qr.messageString, let key = extractKey(from: msg) {
                    return key
                }
            }
        }

        // Lớp 2: Apple Vision VNDetectBarcodesRequest (đọc cực nhạy cả ảnh chụp màn hình Discord chứa QR nhỏ)
        var detectedPayloads: [String] = []
        let request = VNDetectBarcodesRequest { req, _ in
            guard let results = req.results as? [VNBarcodeObservation] else { return }
            for item in results {
                if let payload = item.payloadStringValue {
                    detectedPayloads.append(payload)
                }
            }
        }
        request.symbologies = [.qr]
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        try? handler.perform([request])
        for payload in detectedPayloads {
            if let key = extractKey(from: payload) {
                return key
            }
        }
        return nil
    }

    private static func normalizeOrientation(_ img: UIImage) -> UIImage {
        if img.imageOrientation == .up { return img }
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1.0
        let size = CGSize(width: max(2, img.size.width), height: max(2, img.size.height))
        return UIGraphicsImageRenderer(size: size, format: fmt).image { _ in
            img.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

final class QRCameraPreviewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onFoundKey: ((String) -> Void)?
    var onStatusChange: ((String?) -> Void)?

    private let captureSession = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "QT.LicenseQRScannerQueue")
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var isConfigured = false
    private var hasDelivered = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        checkPermissionAndStart()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        setTorch(false)
        sessionQueue.async { [weak self] in
            guard let self = self, self.captureSession.isRunning else { return }
            self.captureSession.stopRunning()
        }
    }

    func toggleTorch() -> Bool {
        guard let dev = AVCaptureDevice.default(for: .video), dev.hasTorch else { return false }
        var newState = false
        do {
            try dev.lockForConfiguration()
            if dev.torchMode == .on {
                dev.torchMode = .off
                newState = false
            } else {
                try dev.setTorchModeOn(level: 0.8)
                newState = true
            }
            dev.unlockForConfiguration()
        } catch {}
        return newState
    }

    private func setTorch(_ on: Bool) {
        guard let dev = AVCaptureDevice.default(for: .video), dev.hasTorch else { return }
        if let _ = try? dev.lockForConfiguration() {
            dev.torchMode = on ? .on : .off
            dev.unlockForConfiguration()
        }
    }

    private func checkPermissionAndStart() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configureAndRunSession()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    if granted {
                        self?.configureAndRunSession()
                    } else {
                        self?.onStatusChange?("Chưa cấp quyền Camera. Hãy bật Camera trong Cài đặt hoặc chọn Ảnh QR từ Thư viện.")
                    }
                }
            }
        case .denied, .restricted:
            onStatusChange?("Quyền Camera đang tắt. Hãy mở Cài đặt iPhone hoặc bấm nút Chọn Ảnh QR bên dưới.")
        @unknown default:
            onStatusChange?("Không thể truy cập Camera trên thiết bị này.")
        }
    }

    private func configureAndRunSession() {
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            if !self.isConfigured {
                self.captureSession.beginConfiguration()
                guard let videoDevice = AVCaptureDevice.default(for: .video),
                      let videoInput = try? AVCaptureDeviceInput(device: videoDevice),
                      self.captureSession.canAddInput(videoInput) else {
                    self.captureSession.commitConfiguration()
                    DispatchQueue.main.async {
                        self.onStatusChange?("Thiết bị không có Camera khả dụng. Bạn có thể chọn Ảnh QR từ Thư viện.")
                    }
                    return
                }
                self.captureSession.addInput(videoInput)

                let metadataOutput = AVCaptureMetadataOutput()
                guard self.captureSession.canAddOutput(metadataOutput) else {
                    self.captureSession.commitConfiguration()
                    DispatchQueue.main.async {
                        self.onStatusChange?("Không thể khởi tạo bộ đọc mã QR.")
                    }
                    return
                }
                self.captureSession.addOutput(metadataOutput)
                metadataOutput.setMetadataObjectsDelegate(self, queue: DispatchQueue.main)
                if metadataOutput.availableMetadataObjectTypes.contains(.qr) {
                    metadataOutput.metadataObjectTypes = [.qr]
                }
                self.captureSession.commitConfiguration()
                self.isConfigured = true

                DispatchQueue.main.async {
                    let layer = AVCaptureVideoPreviewLayer(session: self.captureSession)
                    layer.videoGravity = .resizeAspectFill
                    layer.frame = self.view.bounds
                    self.view.layer.insertSublayer(layer, at: 0)
                    self.previewLayer = layer
                }
            }

            if !self.captureSession.isRunning {
                self.captureSession.startRunning()
            }
        }
    }

    func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard !hasDelivered else { return }
        for obj in metadataObjects {
            guard let readable = obj as? AVMetadataMachineReadableCodeObject,
                  readable.type == .qr,
                  let str = readable.stringValue,
                  let key = LicenseQRKeyHelper.extractKey(from: str) else { continue }

            hasDelivered = true
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            setTorch(false)
            sessionQueue.async { [weak self] in
                self?.captureSession.stopRunning()
            }
            onFoundKey?(key)
            break
        }
    }
}

struct QRCameraRepresentable: UIViewControllerRepresentable {
    @Binding var torchOn: Bool
    let onFoundKey: (String) -> Void
    let onStatusChange: (String?) -> Void

    final class Coordinator {
        weak var controller: QRCameraPreviewController?
        var lastTorch = false
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> QRCameraPreviewController {
        let vc = QRCameraPreviewController()
        vc.onFoundKey = onFoundKey
        vc.onStatusChange = onStatusChange
        context.coordinator.controller = vc
        return vc
    }

    func updateUIViewController(_ uiViewController: QRCameraPreviewController, context: Context) {
        if context.coordinator.lastTorch != torchOn {
            let actual = uiViewController.toggleTorch()
            context.coordinator.lastTorch = actual
        }
    }
}

struct QRKeyCameraScannerSheet: View {
    let onDetectedKey: (String) -> Void
    let onPickFromLibrary: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var torchOn = false
    @State private var cameraWarning: String? = nil

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            QRCameraRepresentable(
                torchOn: $torchOn,
                onFoundKey: { key in
                    onDetectedKey(key)
                },
                onStatusChange: { msg in
                    cameraWarning = msg
                }
            )
            .ignoresSafeArea()

            Color.black.opacity(0.35).ignoresSafeArea()

            VStack(spacing: 20) {
                HStack {
                    Button {
                        dismiss()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "xmark")
                            Text("Đóng")
                        }
                        .font(.subheadline.bold())
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(.ultraThinMaterial, in: Capsule())
                    }

                    Spacer()

                    Button {
                        torchOn.toggle()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: torchOn ? "flashlight.on.fill" : "flashlight.off.fill")
                            Text(torchOn ? "Tắt Đèn" : "Bật Đèn")
                        }
                        .font(.subheadline.bold())
                        .foregroundColor(torchOn ? .yellow : .white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(.ultraThinMaterial, in: Capsule())
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)

                Spacer()

                ZStack {
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .strokeBorder(
                            LinearGradient(colors: [.indigo, .purple, .cyan], startPoint: .topLeading, endPoint: .bottomTrailing),
                            lineWidth: 3.5
                        )
                        .frame(width: 248, height: 248)
                        .shadow(color: Color.indigo.opacity(0.55), radius: 18)

                    if let warn = cameraWarning {
                        VStack(spacing: 12) {
                            Image(systemName: "camera.metering.unknown")
                                .font(.system(size: 36, weight: .bold))
                                .foregroundColor(.orange)
                            Text(warn)
                                .font(.caption.bold())
                                .foregroundColor(.white)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 18)
                            Button {
                                if let url = URL(string: UIApplication.openSettingsURLString) {
                                    UIApplication.shared.open(url)
                                }
                            } label: {
                                Text("Mở Cài Đặt Quyền")
                                    .font(.caption.bold())
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .background(Color.indigo, in: Capsule())
                            }
                        }
                        .frame(width: 230, height: 230)
                        .background(Color.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                    }
                }

                VStack(spacing: 6) {
                    Text("Đưa mã QR License Key vào khung hình")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                    Text("Tự động nhận diện & kích hoạt ngay khi thấy mã QR")
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.72))
                }

                Button {
                    onPickFromLibrary()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "photo.on.rectangle.angled")
                        Text("Chọn Ảnh Mã QR Từ Thư Viện")
                    }
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 13)
                    .background(StudioPalette.infoGradient, in: Capsule())
                    .shadow(color: Color.indigo.opacity(0.45), radius: 12, y: 4)
                }
                .padding(.bottom, 34)

                Spacer(minLength: 10)
            }
        }
    }
}

// ==============================================================================
// MARK: - CRACKED / LOADING / LOCK / ADMIN VIEWS (MODERN OBSIDIAN STUDIO)
// ==============================================================================
struct CrackedView: View {
    enum ActiveSheet: String, Identifiable {
        case cameraQR
        case photoQR
        var id: String { rawValue }
    }

    @EnvironmentObject var license: LicenseManager
    let message: String
    @State private var showInput = false
    @State private var input = ""
    @State private var error: String?
    @State private var activeSheet: ActiveSheet? = nil
    @FocusState private var isKeyFocused: Bool

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.14, green: 0.02, blue: 0.04), Color.black],
                startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(spacing: 22) {
                    Spacer(minLength: 48)

                    ZStack {
                        Circle()
                            .fill(Color.red.opacity(0.18))
                            .frame(width: 112, height: 112)
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 56, weight: .bold))
                            .foregroundStyle(.red)
                            .shadow(color: .red.opacity(0.55), radius: 18)
                    }

                    VStack(spacing: 8) {
                        Text("BẢO MẬT BỊ CAN THIỆP")
                            .font(.system(size: 21, weight: .black, design: .rounded))
                            .foregroundStyle(.white)
                            .tracking(1.2)
                        Text(message)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.68))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                    }

                    if showInput {
                        VStack(spacing: 12) {
                            TextField("Nhập license key...", text: $input)
                                .focused($isKeyFocused)
                                .textInputAutocapitalization(.characters)
                                .autocorrectionDisabled()
                                .submitLabel(.done)
                                .onSubmit { isKeyFocused = false }
                                .font(.system(.body, design: .monospaced))
                                .padding(14)
                                .background(Color.white.opacity(0.08))
                                .foregroundStyle(.white)
                                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                                        .stroke(Color.white.opacity(0.16), lineWidth: 1)
                                )

                            HStack(spacing: 10) {
                                Button {
                                    isKeyFocused = false
                                    activeSheet = .cameraQR
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: "qrcode.viewfinder")
                                        Text("Quét Cam QR")
                                    }
                                    .font(.caption.bold())
                                    .foregroundColor(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                                }

                                Button {
                                    isKeyFocused = false
                                    activeSheet = .photoQR
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: "photo.on.rectangle.angled")
                                        Text("Chọn Ảnh QR")
                                    }
                                    .font(.caption.bold())
                                    .foregroundColor(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                                }
                            }

                            if let e = error {
                                Text(e)
                                    .font(.caption.bold())
                                    .foregroundStyle(.red)
                                    .multilineTextAlignment(.center)
                            }

                            Button {
                                activateKeyString(input)
                            } label: {
                                HStack(spacing: 8) {
                                    if license.isChecking { ProgressView().tint(.white) }
                                    Text(license.isChecking ? "ĐANG XÁC THỰC..." : "KÍCH HOẠT LẠI")
                                        .font(.system(size: 15, weight: .heavy, design: .rounded))
                                }
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(
                                    LinearGradient(colors: [.red, .orange], startPoint: .leading, endPoint: .trailing),
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                                )
                            }
                            .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty || license.isChecking)
                        }
                        .padding(18)
                        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color.white.opacity(0.10), lineWidth: 1))
                        .padding(.horizontal, 22)
                    } else {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) { showInput = true }
                        } label: {
                            Text("Nhập License Key")
                                .font(.subheadline.bold())
                                .foregroundColor(.white)
                                .padding(.horizontal, 22)
                                .padding(.vertical, 11)
                                .background(Color.red.opacity(0.25), in: Capsule())
                                .overlay(Capsule().stroke(Color.red.opacity(0.5), lineWidth: 1))
                        }
                    }

                    Button {
                        Task { await license.refreshStatus() }
                    } label: {
                        Label("Thử xác thực lại", systemImage: "arrow.clockwise")
                            .font(.caption.bold())
                            .foregroundStyle(.white.opacity(0.6))
                    }

                    Spacer(minLength: 20)
                }
            }
        }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .cameraQR:
                QRKeyCameraScannerSheet(
                    onDetectedKey: { scannedKey in
                        input = scannedKey
                        activeSheet = nil
                        activateKeyString(scannedKey, delayAfterSheetDismiss: true)
                    },
                    onPickFromLibrary: {
                        activeSheet = .photoQR
                    }
                )
            case .photoQR:
                PhotoLibraryPicker(filterMode: .imagesOnly) { url, _ in
                    activeSheet = nil
                    if let decoded = LicenseQRKeyHelper.decodeKey(from: url) {
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        input = decoded
                        activateKeyString(decoded, delayAfterSheetDismiss: true)
                    } else {
                        error = "Không tìm thấy mã QR hợp lệ trong ảnh đã chọn."
                    }
                }
            }
        }
    }

    private func activateKeyString(_ rawKey: String, delayAfterSheetDismiss: Bool = false) {
        isKeyFocused = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        let submittedKey = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !submittedKey.isEmpty else { return }
        Task { @MainActor in
            error = nil
            if delayAfterSheetDismiss {
                try? await Task.sleep(nanoseconds: 350_000_000)
            }
            let st = await license.activate(key: submittedKey)
            switch st {
            case .valid: break
            case .cracked(let r): error = r
            case .invalid(let r): error = r
            case .expired(let d): error = "Key hết hạn lúc \(license.formatDate(d))"
            default: error = "Không thể kích hoạt"
            }
        }
    }
}

struct LoadingView: View {
    @EnvironmentObject var license: LicenseManager
    @State private var showRecoveryActions = false

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.06, green: 0.07, blue: 0.16), Color.black],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 18) {
                ZStack {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(StudioPalette.infoGradient)
                        .frame(width: 72, height: 72)
                        .shadow(color: Color.indigo.opacity(0.45), radius: 18, y: 6)
                    Image(systemName: "waveform")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundColor(.white)
                }

                ProgressView()
                    .tint(.white)
                    .scaleEffect(1.2)

                Text("Đang xác thực bản quyền...")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.85))

                if showRecoveryActions {
                    VStack(spacing: 10) {
                        Text("Kết nối máy chủ hơi chậm, bạn có thể thử lại hoặc nhập key mới:")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.55))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)

                        HStack(spacing: 10) {
                            Button {
                                Task { await license.refreshStatus(force: true) }
                            } label: {
                                Label("Thử lại", systemImage: "arrow.clockwise")
                                    .font(.caption.bold())
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 9)
                                    .background(Color.indigo.opacity(0.85), in: Capsule())
                            }

                            Button {
                                license.deactivate()
                            } label: {
                                Label("Nhập Key khác", systemImage: "key.fill")
                                    .font(.caption.bold())
                                    .foregroundColor(.white.opacity(0.9))
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 9)
                                    .background(Color.white.opacity(0.14), in: Capsule())
                            }
                        }
                    }
                    .padding(.top, 8)
                    .transition(.opacity)
                }
            }
        }
        .task {
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            withAnimation(.easeInOut(duration: 0.25)) {
                showRecoveryActions = true
            }
        }
    }
}

struct CloudProvisioningView: View {
    @EnvironmentObject var license: LicenseManager
    @ObservedObject private var uiVault = RemoteUIBundleVault.shared

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.06, green: 0.07, blue: 0.16), Color.black],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 18) {
                ZStack {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(StudioPalette.infoGradient)
                        .frame(width: 78, height: 78)
                        .shadow(color: Color.indigo.opacity(0.45), radius: 20, y: 8)
                    Image(systemName: "icloud.and.arrow.down.fill")
                        .font(.system(size: 32, weight: .bold))
                        .foregroundColor(.white)
                }

                Text("Đang Tải Giao Diện Từ Máy Chủ")
                    .font(.system(size: 18, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)

                VStack(spacing: 8) {
                    ProgressView(value: max(0.08, uiVault.downloadProgress))
                        .tint(.cyan)
                        .frame(maxWidth: 250)

                    Text(uiVault.downloadPhaseText.isEmpty ? "Đang xác thực & nạp giao diện..." : uiVault.downloadPhaseText)
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.78))
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 28)

                Text("Các API & chức năng sẽ tiếp tục được xác thực riêng theo quyền Key mỗi khi sử dụng.")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.48))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 36)

                if let err = uiVault.downloadError {
                    VStack(spacing: 10) {
                        Text("⚠️ \(err)")
                            .font(.caption.bold())
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 26)

                        HStack(spacing: 10) {
                            Button {
                                Task { _ = await uiVault.provisionIfNeeded(force: true) }
                            } label: {
                                Label("Tải lại giao diện", systemImage: "arrow.clockwise")
                                    .font(.caption.bold())
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 9)
                                    .background(Color.indigo, in: Capsule())
                            }

                            Button {
                                license.deactivate()
                            } label: {
                                Label("Đổi Key khác", systemImage: "key.fill")
                                    .font(.caption.bold())
                                    .foregroundColor(.white.opacity(0.9))
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 9)
                                    .background(Color.white.opacity(0.14), in: Capsule())
                            }
                        }
                    }
                    .padding(.top, 6)
                }
            }
        }
        .task {
            _ = await uiVault.provisionIfNeeded(force: false)
        }
    }
}

struct LockView: View {
    enum ActiveSheet: String, Identifiable {
        case cameraQR
        case photoQR
        case adminInfo
        case inviteQuest
        case weeklyTop
        case giftcode
        var id: String { rawValue }
    }

    @EnvironmentObject var license: LicenseManager
    @State private var input = ""
    @State private var error: String? = nil
    @State private var activeSheet: ActiveSheet? = nil
    @State private var logoTapCount = 0
    @FocusState private var isKeyFocused: Bool

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.07, green: 0.08, blue: 0.19), Color(red: 0.03, green: 0.03, blue: 0.07)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(spacing: 26) {
                    Spacer(minLength: 48)

                    VStack(spacing: 14) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 26, style: .continuous)
                                .fill(StudioPalette.infoGradient)
                                .frame(width: 88, height: 88)
                                .shadow(color: Color.indigo.opacity(0.5), radius: 22, y: 8)
                            Image(systemName: "lock.shield.fill")
                                .font(.system(size: 40, weight: .bold))
                                .foregroundColor(.white)
                        }
                        .onTapGesture {
                            logoTapCount += 1
                            if logoTapCount >= 7 { logoTapCount = 0; activeSheet = .adminInfo }
                        }

                        Text("XÁC THỰC TRUY CẬP")
                            .font(.system(size: 23, weight: .black, design: .rounded))
                            .foregroundStyle(.white)
                            .tracking(1.2)

                        Text("NHẬP MÃ KEY ĐỂ TẢI GIAO DIỆN & THÔNG TIN")
                            .font(.system(size: 10.5, weight: .bold, design: .rounded))
                            .foregroundStyle(.indigo.opacity(0.9))
                            .tracking(1.3)
                    }

                    VStack(spacing: 14) {
                        HStack(spacing: 8) {
                            Image(systemName: "key.fill")
                                .foregroundStyle(.indigo)
                            TextField("Nhập license key...", text: $input)
                                .focused($isKeyFocused)
                                .textInputAutocapitalization(.characters)
                                .autocorrectionDisabled()
                                .submitLabel(.done)
                                .onSubmit { isKeyFocused = false }
                                .font(.system(.body, design: .monospaced))
                                .foregroundStyle(.white)
                                .onChange(of: input) { _ in error = nil }

                            if !input.isEmpty {
                                Button { input = "" } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.white.opacity(0.45))
                                }
                            } else {
                                Button {
                                    if let s = UIPasteboard.general.string {
                                        input = s.trimmingCharacters(in: .whitespacesAndNewlines)
                                    }
                                } label: {
                                    Text("Dán")
                                        .font(.caption.bold())
                                        .foregroundColor(.indigo)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 5)
                                        .background(Color.indigo.opacity(0.22), in: Capsule())
                                }
                            }
                        }
                        .padding(14)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(Color.white.opacity(0.14), lineWidth: 1)
                        )

                        HStack(spacing: 10) {
                            Button {
                                isKeyFocused = false
                                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                                activeSheet = .cameraQR
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "qrcode.viewfinder")
                                    Text("Quét Cam QR")
                                }
                                .font(.system(size: 13, weight: .bold, design: .rounded))
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .background(Color.indigo.opacity(0.26), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(Color.indigo.opacity(0.45), lineWidth: 1)
                                )
                            }

                            Button {
                                isKeyFocused = false
                                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                                activeSheet = .photoQR
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "photo.on.rectangle.angled")
                                    Text("Chọn Ảnh QR")
                                }
                                .font(.system(size: 13, weight: .bold, design: .rounded))
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .background(Color.purple.opacity(0.24), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(Color.purple.opacity(0.45), lineWidth: 1)
                                )
                            }
                        }
                        .disabled(license.isChecking)

                        if let e = error {
                            HStack(spacing: 6) {
                                Image(systemName: "exclamationmark.circle.fill")
                                Text(e)
                            }
                            .font(.caption.bold())
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                        }

                        let canActivate = !input.trimmingCharacters(in: .whitespaces).isEmpty && !license.isChecking
                        Button {
                            activateKeyString(input)
                        } label: {
                            HStack(spacing: 8) {
                                if license.isChecking { ProgressView().tint(.white) }
                                Image(systemName: "checkmark.shield.fill")
                                Text(license.isChecking ? "ĐANG KIỂM TRA..." : "KÍCH HOẠT NGAY")
                                    .font(.system(size: 15, weight: .heavy, design: .rounded))
                            }
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 15)
                            .background(
                                canActivate
                                    ? AnyShapeStyle(StudioPalette.infoGradient)
                                    : AnyShapeStyle(Color.gray.opacity(0.45)),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                            )
                            .shadow(color: canActivate ? Color.indigo.opacity(0.45) : .clear, radius: 12, y: 5)
                        }
                        .disabled(!canActivate)
                    }
                    .padding(18)
                    .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Color.white.opacity(0.10), lineWidth: 1))
                    .padding(.horizontal, 22)

                    Button {
                        isKeyFocused = false
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                        activeSheet = .inviteQuest
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "gift.fill")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundColor(.yellow)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Chưa có Key? Làm nhiệm vụ nhận Key 1 giờ")
                                    .font(.system(size: 13.5, weight: .heavy, design: .rounded))
                                    .foregroundColor(.white)
                                Text("Mời 1 bạn vào Server Discord • Tự động gửi Key qua Gmail")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundColor(.white.opacity(0.75))
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.bold())
                                .foregroundColor(.cyan)
                        }
                        .padding(14)
                        .background(
                            LinearGradient(
                                colors: [Color.cyan.opacity(0.22), Color.purple.opacity(0.24)],
                                startPoint: .leading,
                                endPoint: .trailing
                            ),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(Color.cyan.opacity(0.45), lineWidth: 1)
                        )
                    }
                    .padding(.horizontal, 22)

                    HStack(spacing: 10) {
                        Button {
                            isKeyFocused = false
                            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                            activeSheet = .weeklyTop
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "trophy.fill").foregroundColor(.yellow)
                                Text("Top Mời Tuần")
                                    .font(.system(size: 12.5, weight: .heavy, design: .rounded))
                                    .foregroundColor(.white)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Color.yellow.opacity(0.16), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(Color.yellow.opacity(0.4), lineWidth: 1))
                        }

                        Button {
                            isKeyFocused = false
                            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                            activeSheet = .giftcode
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "ticket.fill").foregroundColor(.orange)
                                Text("Nhập Giftcode")
                                    .font(.system(size: 12.5, weight: .heavy, design: .rounded))
                                    .foregroundColor(.white)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Color.orange.opacity(0.18), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(Color.orange.opacity(0.45), lineWidth: 1))
                        }
                    }
                    .padding(.horizontal, 22)

                    if case .expired(let d) = license.status {
                        HStack(spacing: 6) {
                            Image(systemName: "clock.fill")
                            Text("Key trước đó đã hết hạn lúc: \(fmt(d))")
                        }
                        .font(.caption.bold())
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.orange.opacity(0.15), in: Capsule())
                    } else if case .invalid(let reason) = license.status, !reason.isEmpty {
                        VStack(spacing: 10) {
                            HStack(spacing: 6) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                Text(reason)
                                    .multilineTextAlignment(.center)
                            }
                            .font(.caption.bold())
                            .foregroundStyle(.red)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .background(Color.red.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .padding(.horizontal, 22)

                            if let existingKey = license.licenseKey, !existingKey.isEmpty {
                                Button {
                                    Task { await license.refreshStatus(force: true) }
                                } label: {
                                    Label("Thử kiểm tra lại key đã lưu", systemImage: "arrow.clockwise")
                                        .font(.caption.bold())
                                        .foregroundColor(.white.opacity(0.85))
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 8)
                                        .background(Color.white.opacity(0.12), in: Capsule())
                                }
                            }
                        }
                    }

                    Spacer(minLength: 20)
                    Text("Giao diện và dữ liệu chỉ được nạp từ máy chủ sau khi xác thực Key hợp lệ.")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.35))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 30)
                }
                .padding(.vertical, 20)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .cameraQR:
                QRKeyCameraScannerSheet(
                    onDetectedKey: { scannedKey in
                        input = scannedKey
                        activeSheet = nil
                        activateKeyString(scannedKey, delayAfterSheetDismiss: true)
                    },
                    onPickFromLibrary: {
                        activeSheet = .photoQR
                    }
                )
            case .photoQR:
                PhotoLibraryPicker(filterMode: .imagesOnly) { url, _ in
                    activeSheet = nil
                    if let decoded = LicenseQRKeyHelper.decodeKey(from: url) {
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        input = decoded
                        activateKeyString(decoded, delayAfterSheetDismiss: true)
                    } else {
                        error = "Không tìm thấy mã QR hợp lệ trong ảnh đã chọn."
                    }
                }
            case .adminInfo:
                LicenseAdminInfoView().environmentObject(license)
            case .inviteQuest:
                InviteQuestSheetView(isLoggedIn: false, initialTab: 0)
            case .weeklyTop:
                InviteQuestSheetView(isLoggedIn: false, initialTab: 1)
            case .giftcode:
                InviteQuestSheetView(isLoggedIn: false, initialTab: 2)
            }
        }
    }

    private func activateKeyString(_ rawKey: String, delayAfterSheetDismiss: Bool = false) {
        isKeyFocused = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        let submittedKey = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !submittedKey.isEmpty else { return }
        Task { @MainActor in
            error = nil
            if delayAfterSheetDismiss {
                try? await Task.sleep(nanoseconds: 350_000_000)
            }
            let st = await license.activate(key: submittedKey)
            switch st {
            case .valid: error = nil
            case .invalid(let r): error = r
            case .cracked(let r): error = r
            case .expired(let d): error = "Key đã hết hạn lúc \(fmt(d))"
            default: error = "Không thể kích hoạt"
            }
        }
    }

    private func fmt(_ d: Date) -> String {
        let df = DateFormatter()
        df.dateFormat = "dd/MM/yyyy HH:mm:ss"
        df.locale = Locale(identifier: "vi_VN")
        return df.string(from: d)
    }
}

struct LicenseAdminInfoView: View {
    @EnvironmentObject var license: LicenseManager
    @Environment(\.dismiss) var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                StudioAmbientBackdrop(topColor: .indigo, secondColor: .purple)
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("INTEGRITY (__TEXT SHA-256)")
                                .font(.caption2.bold())
                                .foregroundStyle(.secondary)
                            Text(AppIntegrityAuditor.shared.computeTextSectionHash())
                                .font(.system(.caption2, design: .monospaced))
                                .textSelection(.enabled)
                            Text("SOURCE SIG")
                                .font(.caption2.bold())
                                .foregroundStyle(.secondary)
                                .padding(.top, 4)
                            Text(AppIntegrityAuditor.shared.computeSourceSignature())
                                .font(.system(.caption2, design: .monospaced))
                                .textSelection(.enabled)
                            Text("CODE SEAL (LỚP 5)")
                                .font(.caption2.bold())
                                .foregroundStyle(.secondary)
                                .padding(.top, 4)
                            Text(AppIntegrityAuditor.shared.computeMultiModuleCodeSeal())
                                .font(.system(.caption2, design: .monospaced))
                                .textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .studioCard()

                        if let k = license.licenseKey {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("KEY HIỆN TẠI")
                                    .font(.caption2.bold())
                                    .foregroundStyle(.secondary)
                                Text(k)
                                    .font(.system(.caption, design: .monospaced))
                                    .textSelection(.enabled)
                                Text(license.statusText)
                                    .font(.caption2.bold())
                                    .foregroundStyle(.green)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .studioCard()
                        }

                        Button(role: .destructive) {
                            license.deactivate()
                            dismiss()
                        } label: {
                            Label("Xoá key hiện tại", systemImage: "trash.fill")
                                .font(.subheadline.bold())
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                                .background(Color.red.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .foregroundStyle(.red)
                        }
                    }
                    .padding(16)
                }
            }
            .navigationTitle("Admin Info")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Đóng") { dismiss() } }
            }
        }
    }
}

// ==============================================================================
// MARK: - ABOUT / INFO & iPHONE NOW PLAYING STUDIO VIEW
// ==============================================================================
struct AboutView: View {
    @EnvironmentObject var license: LicenseManager
    @ObservedObject private var nowPlaying = NowPlayingHelper.shared
    @ObservedObject private var updater = LiveUpdateManager.shared
    @ObservedObject private var uiVault = RemoteUIBundleVault.shared
    @State private var showFullKey = false
    @State private var copiedAdmin = false
    @State private var showInviteQuestSheet = false
    @State private var inviteQuestInitialTab = 0

    private func legendColor(_ name: String) -> Color {
        switch name.lowercased() {
        case "red": return .red
        case "indigo": return .indigo
        case "green": return .green
        case "blue": return .blue
        case "orange": return .orange
        case "purple": return .purple
        case "cyan": return .cyan
        default: return .indigo
        }
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                StudioAmbientBackdrop(
                    topColor: Color(red: 0.36, green: 0.34, blue: 0.96),
                    secondColor: Color(red: 0.66, green: 0.30, blue: 0.96)
                )

                VStack(spacing: 0) {
                    StudioTopHeaderBar(
                        icon: uiVault.tab(index: 6)?.icon ?? "sparkles",
                        title: uiVault.appName,
                        subtitle: uiVault.appTagline,
                        isLive: nowPlaying.currentSession != nil,
                        liveText: "NOW PLAYING • \(nowPlaying.activeCount) TÁC VỤ",
                        colors: [Color(red: 0.36, green: 0.34, blue: 0.96), Color(red: 0.66, green: 0.30, blue: 0.96)]
                    ) {
                        Text(updater.installedVersionLabel)
                            .font(.system(size: 10, weight: .black, design: .rounded))
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(StudioPalette.infoGradient, in: Capsule())
                    }

                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 16) {
                            inviteQuestStudioCard
                            liveUpdateStudioCard
                            nowPlayingStudioCard
                            licenseCard
                            aboutAppCard
                            adminContactCard
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                        .padding(.bottom, 96)
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showInviteQuestSheet) {
                InviteQuestSheetView(isLoggedIn: true, initialTab: inviteQuestInitialTab)
            }
        }
    }

    private var inviteQuestStudioCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(LinearGradient(colors: [.green, .cyan], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 36, height: 36)
                    Image(systemName: "gift.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(.white)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Nhiệm Vụ, Top Tuần & Giftcode")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                    Text("Mời bạn +1h/người • Đua Top 1–2–3 tuần nhận Giftcode qua Gmail")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            Button {
                inviteQuestInitialTab = 0
                showInviteQuestSheet = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "person.badge.plus")
                    Text("TẠO LINK MỜI & NHẬN +1 GIỜ NGAY")
                        .font(.system(size: 13, weight: .black, design: .rounded))
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(
                    LinearGradient(colors: [.green, .teal, .cyan], startPoint: .leading, endPoint: .trailing),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
            }
            .buttonStyle(.plain)

            HStack(spacing: 8) {
                Button {
                    inviteQuestInitialTab = 1
                    showInviteQuestSheet = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "trophy.fill").foregroundColor(.yellow)
                        Text("Top Mời Tuần")
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .foregroundColor(.primary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(Color.yellow.opacity(0.16), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    inviteQuestInitialTab = 2
                    showInviteQuestSheet = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "ticket.fill").foregroundColor(.orange)
                        Text("Nhập Giftcode")
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .foregroundColor(.primary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(Color.orange.opacity(0.16), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .studioCard()
    }

    private var liveUpdateStudioCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(LinearGradient(
                            colors: updater.hasAnyUpdate ? [.orange, .purple] : [.cyan, .indigo],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ))
                        .frame(width: 36, height: 36)
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(.white)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("Cập Nhật Trực Tiếp (Live OTA)")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                    Text("Phiên bản đang chạy: \(updater.installedVersionLabel) • Bản vá #\(updater.installedPatchRevision)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    Task { await updater.checkForUpdatesManual() }
                } label: {
                    HStack(spacing: 4) {
                        if updater.isCheckingUpdate {
                            ProgressView().scaleEffect(0.7)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                        Text("Kiểm tra")
                    }
                    .font(.caption2.bold())
                    .foregroundColor(.indigo)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.indigo.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(updater.isCheckingUpdate || updater.isApplyingUpdate)
            }

            if updater.hasAnyUpdate {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("🚀 Đã có bản mới: \(updater.targetVersionDisplay) (Bản vá #\(updater.targetRevisionDisplay))")
                            .font(.system(size: 13, weight: .heavy, design: .rounded))
                            .foregroundColor(.orange)
                        Spacer()
                    }

                    if let title = updater.latestManifest?.release_title, !title.isEmpty {
                        Text(title)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary)
                    }

                    ForEach(Array(updater.changelogItems.prefix(4).enumerated()), id: \.offset) { _, line in
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundColor(.green)
                                .padding(.top, 2)
                            Text(line)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                    }

                    if updater.isApplyingUpdate {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(updater.updatePhaseText)
                                .font(.caption2.bold())
                                .foregroundColor(.cyan)
                            ProgressView(value: updater.updateProgress)
                                .tint(.cyan)
                        }
                        .padding(.top, 4)
                    }

                    HStack(spacing: 8) {
                        Button {
                            Task { _ = await updater.applyLiveUpdateNow() }
                        } label: {
                            HStack(spacing: 6) {
                                if updater.isApplyingUpdate {
                                    ProgressView().scaleEffect(0.75).tint(.white)
                                } else {
                                    Image(systemName: "bolt.fill")
                                }
                                Text(updater.isApplyingUpdate ? "ĐANG CẬP NHẬT..." : "CẬP NHẬT NGAY (KHÔNG XÓA APP)")
                                    .font(.system(size: 12.5, weight: .black, design: .rounded))
                            }
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(
                                LinearGradient(colors: [.orange, .purple], startPoint: .leading, endPoint: .trailing),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(updater.isApplyingUpdate)

                        Button {
                            updater.showUpdateSheet = true
                        } label: {
                            Text("Chi tiết")
                                .font(.caption.bold())
                                .foregroundColor(.primary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 12)
                                .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(12)
                .background(Color.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundColor(.green)
                        .font(.system(size: 13))
                    Text(updater.successMessage ?? "Ứng dụng đã ở bản cập nhật mới nhất. Khi có bản sửa lỗi hoặc tính năng mới, bạn chỉ cần bấm Cập Nhật tại đây mà không cần xóa app.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let err = updater.errorMessage {
                Text("⚠️ \(err)")
                    .font(.caption2.bold())
                    .foregroundColor(.red)
            }
        }
        .studioCard()
    }

    private var nowPlayingStudioCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(LinearGradient(colors: [.pink, .purple], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 36, height: 36)
                    Image(systemName: "airplayaudio")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(.white)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Trình Phát Nhạc iPhone (Now Playing)")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                    Text("Tương tác Màn hình khóa, Control Center & Dynamic Island")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            // Live status pill
            HStack(spacing: 10) {
                Circle()
                    .fill(nowPlaying.currentSession != nil ? Color.green : Color.secondary.opacity(0.45))
                    .frame(width: 9, height: 9)
                if let active = nowPlaying.currentSession {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(active.title)
                            .font(.caption.bold())
                            .lineLimit(1)
                        Text(active.controlsHint)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                } else {
                    Text("Chưa có tác vụ đang chạy — bấm nút bên dưới để thử Widget")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(10)
            .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            // Exclusive lock screen toggle
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ưu tiên Widget Màn hình khóa")
                        .font(.subheadline.weight(.semibold))
                    Text("BẬT để iOS luôn hiện thanh nhạc & Dynamic Island cho mọi chức năng. TẮT nếu muốn phát chung với Spotify/YouTube.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("", isOn: $nowPlaying.claimExclusiveNowPlaying)
                    .labelsHidden()
                    .tint(.indigo)
            }
            .padding(11)
            .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            // Controls legend
            VStack(alignment: .leading, spacing: 6) {
                Text("PHÍM TƯƠNG TÁC TRÊN MÀN HÌNH KHÓA / AIRPODS")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                ForEach(Array(uiVault.nowPlayingLegends.enumerated()), id: \.offset) { _, row in
                    nowPlayingLegendRow(icon: row.icon, color: legendColor(row.color), feature: row.feature, desc: row.desc)
                }
            }
            .padding(11)
            .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            let isPreviewing = (nowPlaying.currentSession?.feature == .preview)
            Button {
                if isPreviewing {
                    nowPlaying.stopPreviewSession()
                } else {
                    nowPlaying.startPreviewSession()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: isPreviewing ? "stop.circle.fill" : "play.circle.fill")
                    Text(isPreviewing ? "Tắt thử Widget Màn Hình Khóa" : "Thử Widget Phát Nhạc iPhone ngay")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(
                    isPreviewing
                        ? AnyShapeStyle(Color.red)
                        : AnyShapeStyle(LinearGradient(colors: [.pink, .purple, .indigo], startPoint: .leading, endPoint: .trailing)),
                    in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                )
            }
        }
        .studioCard()
    }

    private func nowPlayingLegendRow(icon: String, color: Color, feature: String, desc: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(color)
                .frame(width: 22, height: 22)
                .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            Text(feature)
                .font(.caption2.bold())
                .frame(width: 88, alignment: .leading)
            Text(desc)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
    }

    private var licenseCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "checkmark.seal.fill")
                    .foregroundStyle(.green)
                Text("Thông Tin Bản Quyền")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                Spacer()
                if case .valid = license.status {
                    Text("ACTIVE")
                        .font(.system(size: 9, weight: .black, design: .rounded))
                        .foregroundColor(.green)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.green.opacity(0.15), in: Capsule())
                }
            }

            HStack {
                Text("License Key").font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Text(maskedKey)
                    .font(.system(.caption, design: .monospaced).bold())
                    .foregroundStyle(.indigo)
                Toggle("", isOn: $showFullKey)
                    .labelsHidden()
                    .tint(.indigo)
                    .scaleEffect(0.8)
            }
            Divider()
            HStack {
                Text("Kích hoạt lúc").font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Text(license.activatedAt != nil ? license.formatDateTime(license.activatedAt!) : "N/A")
                    .font(.caption.bold())
            }
            Divider()
            HStack {
                Text("Hết hạn lúc").font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                if case .valid(let exp) = license.status {
                    Text(license.formatDateTime(exp)).font(.caption.bold()).foregroundStyle(.green)
                } else if case .expired(let exp) = license.status {
                    Text(license.formatDateTime(exp)).font(.caption.bold()).foregroundStyle(.red)
                } else {
                    Text("N/A").font(.caption.bold()).foregroundStyle(.secondary)
                }
            }
            if case .valid(let exp) = license.status {
                Divider()
                HStack {
                    Text("Thời gian còn lại").font(.subheadline).foregroundStyle(.secondary)
                    Spacer()
                    Text(license.timeRemaining(until: exp))
                        .font(.caption.bold())
                        .foregroundColor(.indigo)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.indigo.opacity(0.13), in: Capsule())
                }
            }
        }
        .studioCard()
    }

    private var aboutAppCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "info.circle.fill").foregroundStyle(.blue)
                Text(uiVault.aboutTitle)
                    .font(.system(size: 15, weight: .bold, design: .rounded))
            }
            Text(uiVault.aboutDescription)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioCard()
    }

    private var adminContactCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "crown.fill").foregroundStyle(.orange)
                Text(uiVault.adminSectionTitle)
                    .font(.system(size: 15, weight: .bold, design: .rounded))
            }
            Text(uiVault.adminSectionDesc)
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                Image(systemName: "message.fill").foregroundStyle(.indigo)
                Text(uiVault.adminHandle)
                    .font(.system(.subheadline, design: .monospaced).bold())
                    .foregroundStyle(.indigo)
                    .textSelection(.enabled)
                Spacer()
                Button {
                    UIPasteboard.general.string = uiVault.adminHandle
                    copiedAdmin = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copiedAdmin = false }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: copiedAdmin ? "checkmark" : "doc.on.doc")
                        Text(copiedAdmin ? "Đã copy" : "Copy")
                    }
                    .font(.caption2.bold())
                    .foregroundColor(copiedAdmin ? .green : .indigo)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background((copiedAdmin ? Color.green : Color.indigo).opacity(0.14), in: Capsule())
                }
            }
            .padding(11)
            .background(Color.indigo.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioCard()
    }

    private var maskedKey: String {
        guard let key = license.licenseKey else { return "No Key" }
        if showFullKey { return key }
        let parts = key.split(separator: "-")
        if parts.count == 3 { return "\(parts[0])-***-\(parts[2])" }
        return "\(key.prefix(4))***\(key.suffix(4))"
    }
}

struct LiveUpdateSheetView: View {
    @ObservedObject private var updater = LiveUpdateManager.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    headerHeroCard
                    changelogCard

                    if updater.hasLivePatchUpdate || !updater.hasNativeCoreUpdate {
                        livePatchActionCard
                    }

                    if updater.hasNativeCoreUpdate {
                        nativeInPlaceUpgradeCard(
                            links: updater.latestManifest?.native_links,
                            compat: updater.latestManifest?.ipa_compat
                        )
                    }
                }
                .padding(16)
            }
            .background(Color(UIColor.systemGroupedBackground))
            .navigationTitle("Cập Nhật Ứng Dụng")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !updater.isForceUpdateRequired {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Để sau") {
                            updater.showUpdateSheet = false
                            dismiss()
                        }
                    }
                }
            }
        }
    }

    private var headerHeroCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(LinearGradient(colors: [.orange, .purple], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 52, height: 52)
                    Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundColor(.white)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(updater.targetVersionDisplay)
                            .font(.system(size: 20, weight: .black, design: .rounded))
                        Text("Bản vá #\(updater.targetRevisionDisplay)")
                            .font(.system(size: 11, weight: .heavy, design: .monospaced))
                            .foregroundColor(.orange)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.orange.opacity(0.15), in: Capsule())
                    }
                    Text(updater.latestManifest?.release_title ?? "Bản cập nhật tính năng & sửa lỗi trực tiếp")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 6) {
                Image(systemName: "shield.lefthalf.filled")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(.green)
                Text("Cập nhật trực tiếp giữ nguyên 100% License Key, danh sách Token & cài đặt hiện tại (không cần xóa app).")
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .foregroundColor(.green)
            }
            .padding(10)
            .background(Color.green.opacity(0.10), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .studioCard()
    }

    private var changelogCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Nội Dung Cập Nhật & Sửa Lỗi", systemImage: "list.bullet.rectangle.portrait.fill")
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundColor(.indigo)

            if updater.changelogItems.isEmpty {
                Text("• Tối ưu hiệu năng, độ ổn định kết nối & sửa các lỗi phát sinh.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(updater.changelogItems.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundColor(.green)
                            .padding(.top, 2)
                        Text(item)
                            .font(.system(size: 13.5))
                            .foregroundStyle(.primary)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioCard()
    }

    private var livePatchActionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            if updater.isApplyingUpdate {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        ProgressView().scaleEffect(0.8)
                        Text(updater.updatePhaseText)
                            .font(.caption.bold())
                            .foregroundColor(.cyan)
                        Spacer()
                        Text("\(Int(updater.updateProgress * 100))%")
                            .font(.caption.monospacedDigit().bold())
                            .foregroundColor(.cyan)
                    }
                    ProgressView(value: updater.updateProgress)
                        .tint(.cyan)
                }
            }

            if let ok = updater.successMessage {
                Text("✅ \(ok)")
                    .font(.caption.bold())
                    .foregroundColor(.green)
            }
            if let err = updater.errorMessage {
                Text("⚠️ \(err)")
                    .font(.caption.bold())
                    .foregroundColor(.red)
            }

            Button {
                Task { _ = await updater.applyLiveUpdateNow() }
            } label: {
                HStack(spacing: 8) {
                    if updater.isApplyingUpdate {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "bolt.fill")
                    }
                    Text(updater.isApplyingUpdate ? "ĐANG ÁP DỤNG BẢN CẬP NHẬT..." : "⚡ BẤM CẬP NHẬT NGAY (KHÔNG CẦN XÓA APP)")
                        .font(.system(size: 14, weight: .black, design: .rounded))
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(
                    LinearGradient(colors: [.orange, .purple], startPoint: .leading, endPoint: .trailing),
                    in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                )
                .shadow(color: Color.orange.opacity(0.32), radius: 10, y: 4)
            }
            .buttonStyle(.plain)
            .disabled(updater.isApplyingUpdate)
        }
        .studioCard()
    }

    private func nativeInPlaceUpgradeCard(links: RemoteOtaNativeLinksDTO?, compat: RemoteOtaIpaCompatDTO?) -> some View {
        let canOverwrite = (compat?.can_overwrite_in_place != false)
        let otaUrl = links?.ota_itms_url ?? ""
        let tsUrl = links?.trollstore_url ?? ""

        return VStack(alignment: .leading, spacing: 11) {
            Label("Cài Đè Bản Core Mới (Giữ Nguyên Dữ Liệu)", systemImage: "arrow.down.app.fill")
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundColor(.cyan)

            Text("Bản cập nhật này có nâng cấp nhân gốc mới. Hệ thống chỉ hỗ trợ CÀI ĐÈ TRỰC TIẾP lên ứng dụng hiện tại để giữ nguyên 100% License Key & Token (không cho phép tải file .IPA về máy):")
                .font(.caption)
                .foregroundStyle(.secondary)

            if !canOverwrite, let reason = compat?.conflict_reason, !reason.isEmpty {
                HStack(alignment: .top, spacing: 9) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(.orange)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Không thể cài đè trực tiếp trên bản cài hiện tại")
                            .font(.caption.bold())
                            .foregroundColor(.orange)
                        Text(reason)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(10)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else if !otaUrl.isEmpty {
                installLinkButton(title: "📲 Cài Đè Trực Tiếp Chuẩn iOS OTA", color: .blue, urlStr: otaUrl)
            } else if !tsUrl.isEmpty {
                installLinkButton(title: "⚡ Cài Đè Trực Tiếp 1-Chạm (TrollStore)", color: .indigo, urlStr: tsUrl)
            }

            HStack(spacing: 6) {
                Image(systemName: "lock.shield.fill")
                    .font(.caption2)
                    .foregroundColor(.green)
                Text("Cài đè bảo mật trực tiếp • Khóa hoàn toàn tải file .IPA về thiết bị")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .studioCard()
    }

    private func installLinkButton(title: String, color: Color, urlStr: String) -> some View {
        Button {
            updater.openInPlaceInstallURL(urlStr)
        } label: {
            Text(title)
                .font(.system(size: 12.5, weight: .heavy, design: .rounded))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(color.opacity(0.88), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

// ==============================================================================
// MARK: - EMPTY STATE & STAT CARD (MODERN)
// ==============================================================================
struct EmptyStateView: View {
    let title, systemImage, description: String

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Color.indigo.opacity(0.12))
                    .frame(width: 68, height: 68)
                Image(systemName: systemImage)
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.indigo)
            }
            Text(title)
                .font(.system(size: 18, weight: .bold, design: .rounded))
            Text(description)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.vertical, 36)
    }
}

struct StatCard: View {
    let title: String
    let value: String
    let color: Color

    var body: some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.system(size: 19, weight: .black, design: .rounded))
                .foregroundStyle(color)
                .monospacedDigit()
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 11)
        .padding(.horizontal, 8)
        .background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(color.opacity(0.22), lineWidth: 1)
        )
    }
}

// ==============================================================================
// MARK: - TOKEN MANAGEMENT VIEWS (MODERN STUDIO)
// ==============================================================================
struct TokenListView: View {
    private enum ActiveSheet: Identifiable {
        case addToken
        case manualDiscordLogin
        case importPicker
        case batchImport([String])
        case webRecheck

        var id: String {
            switch self {
            case .addToken: return "addToken"
            case .manualDiscordLogin: return "manualDiscordLogin"
            case .importPicker: return "importPicker"
            case .batchImport(let list): return "batchImport_\(list.count)_\(list.hashValue)"
            case .webRecheck: return "webRecheck"
            }
        }
    }

    @EnvironmentObject var app: AppState
    @State private var activeSheet: ActiveSheet? = nil

    private var liveCount: Int { app.tokens.filter { $0.isValid }.count }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                StudioAmbientBackdrop(
                    topColor: Color(red: 0.10, green: 0.72, blue: 0.56),
                    secondColor: Color(red: 0.22, green: 0.52, blue: 0.96)
                )

                VStack(spacing: 0) {
                    StudioTopHeaderBar(
                        icon: RemoteUIBundleVault.shared.tab(index: 1)?.icon ?? "person.2.fill",
                        title: RemoteUIBundleVault.shared.tab(index: 1)?.header_title ?? "",
                        subtitle: "\(liveCount) live • \(app.selectedTokenIds.count) đang chọn",
                        isLive: app.isCheckingToken,
                        liveText: "ĐANG CHECK TOKEN...",
                        colors: [Color(red: 0.10, green: 0.72, blue: 0.56), Color(red: 0.22, green: 0.52, blue: 0.96)]
                    ) {
                        Menu {
                            Button { activeSheet = .addToken } label: { Label("Thêm bằng Token", systemImage: "key.fill") }
                            Button { activeSheet = .manualDiscordLogin } label: { Label("Đăng nhập Discord (TK/MK)", systemImage: "safari.fill") }
                            Button { activeSheet = .importPicker } label: { Label("Nhập từ file .txt", systemImage: "doc.text") }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "plus")
                                Text("Thêm")
                            }
                            .font(.caption.bold())
                            .foregroundColor(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(StudioPalette.tokenGradient, in: Capsule())
                            .shadow(color: Color.teal.opacity(0.32), radius: 6, y: 2)
                        }
                    }

                    if app.tokens.isEmpty {
                        EmptyStateView(
                            title: "Chưa có Token",
                            systemImage: "key.slash",
                            description: "Bấm nút + Thêm ở góc phải để đăng nhập Token qua Discord thật, đăng nhập TK/MK hoặc nhập từ file .txt."
                        )
                    } else {
                        ScrollView(showsIndicators: false) {
                            VStack(spacing: 14) {
                                if let err = app.lastError, !err.isEmpty {
                                    HStack(spacing: 8) {
                                        Image(systemName: "exclamationmark.triangle.fill")
                                            .foregroundStyle(.red)
                                        Text(err)
                                            .font(.caption.bold())
                                            .foregroundStyle(.red)
                                            .fixedSize(horizontal: false, vertical: true)
                                        Spacer(minLength: 0)
                                    }
                                    .padding(12)
                                    .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .stroke(Color.red.opacity(0.32), lineWidth: 1)
                                    )
                                }

                                // 3-Column Metrics
                                HStack(spacing: 10) {
                                    StudioMiniMetricTile(title: "Tổng Token", value: "\(app.tokens.count)", icon: "key.fill", color: .blue)
                                    StudioMiniMetricTile(title: "Đang Live", value: "\(liveCount)", icon: "checkmark.circle.fill", color: .green)
                                    StudioMiniMetricTile(title: "Đang Chọn", value: "\(app.selectedTokenIds.count)", icon: "person.3.fill", color: .indigo)
                                }

                                // Quick Actions Row
                                HStack(spacing: 8) {
                                    Button { app.selectAllValidTokens() } label: {
                                        Label("Chọn tất cả", systemImage: "checkmark.circle")
                                            .font(.caption.bold())
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 7)
                                            .background(Color.teal.opacity(0.14), in: Capsule())
                                            .foregroundColor(.teal)
                                    }

                                    if !app.selectedTokenIds.isEmpty {
                                        Button { app.clearTokenSelection() } label: {
                                            Label("Bỏ chọn", systemImage: "xmark.circle")
                                                .font(.caption.bold())
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 7)
                                                .background(Color.orange.opacity(0.14), in: Capsule())
                                                .foregroundColor(.orange)
                                        }
                                    }

                                    Spacer()

                                    Button {
                                        activeSheet = .webRecheck
                                    } label: {
                                        Label("Check Live", systemImage: "arrow.triangle.2.circlepath")
                                            .font(.caption.bold())
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 7)
                                            .background(Color.green.opacity(0.14), in: Capsule())
                                            .foregroundColor(.green)
                                    }

                                    Button { activeSheet = .importPicker } label: {
                                        Label("Nhập file", systemImage: "doc.badge.plus")
                                            .font(.caption.bold())
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 7)
                                            .background(Color(UIColor.secondarySystemGroupedBackground), in: Capsule())
                                            .foregroundColor(.primary)
                                    }
                                }

                                // Token Cards
                                LazyVStack(spacing: 10) {
                                    ForEach(app.tokens) { t in
                                        let isSelected = app.selectedTokenIds.contains(t.id)
                                        HStack(spacing: 12) {
                                            StudioTokenAvatarView(token: t, size: 44)

                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(t.username)
                                                    .font(.system(size: 14, weight: .bold, design: .rounded))
                                                    .foregroundColor(t.isValid ? .primary : .red)
                                                    .lineLimit(2)
                                                if !t.isValid, let note = t.statusNote, !note.isEmpty, note != t.username {
                                                    Text(note)
                                                        .font(.system(size: 11, weight: .semibold))
                                                        .foregroundStyle(.red.opacity(0.85))
                                                        .lineLimit(2)
                                                }
                                                HStack(spacing: 6) {
                                                    Text(t.isValid ? "LIVE" : "DIE")
                                                        .font(.system(size: 9, weight: .black, design: .rounded))
                                                        .foregroundColor(t.isValid ? .green : .red)
                                                        .padding(.horizontal, 7)
                                                        .padding(.vertical, 2)
                                                        .background((t.isValid ? Color.green : Color.red).opacity(0.14), in: Capsule())
                                                    if isSelected {
                                                        Text("ĐÃ CHỌN")
                                                            .font(.system(size: 9, weight: .black, design: .rounded))
                                                            .foregroundColor(.indigo)
                                                            .padding(.horizontal, 7)
                                                            .padding(.vertical, 2)
                                                            .background(Color.indigo.opacity(0.14), in: Capsule())
                                                    }
                                                }
                                            }

                                            Spacer()

                                            if t.isValid {
                                                Button {
                                                    withAnimation(.easeInOut(duration: 0.18)) {
                                                        app.toggleTokenSelection(t)
                                                    }
                                                } label: {
                                                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                                        .font(.system(size: 22))
                                                        .foregroundStyle(isSelected ? .indigo : .secondary)
                                                }
                                                .buttonStyle(.plain)
                                            }

                                            Button {
                                                withAnimation { app.removeToken(id: t.id) }
                                            } label: {
                                                Image(systemName: "trash")
                                                    .font(.caption.bold())
                                                    .foregroundStyle(.red)
                                                    .padding(8)
                                                    .background(Color.red.opacity(0.10), in: Circle())
                                            }
                                            .buttonStyle(.plain)
                                        }
                                        .padding(12)
                                        .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                                .stroke(isSelected ? Color.indigo.opacity(0.45) : Color.primary.opacity(0.06), lineWidth: isSelected ? 1.5 : 1)
                                        )
                                        .shadow(color: Color.black.opacity(0.04), radius: 6, y: 2)
                                    }
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.top, 4)
                            .padding(.bottom, 96)
                        }
                        .scrollDismissesKeyboard(.interactively)
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(item: $activeSheet) { sheet in
                switch sheet {
                case .addToken:
                    AddTokenSheet(initialTab: .token)
                case .manualDiscordLogin:
                    AddTokenSheet(initialTab: .manual)
                case .importPicker:
                    DocumentPicker(contentTypes: [.plainText, .text, .item]) { u in
                        let parsed = app.parseTokensFromFile(url: u)
                        activeSheet = nil
                        if !parsed.isEmpty {
                            Task { @MainActor in
                                try? await Task.sleep(nanoseconds: 350_000_000)
                                activeSheet = .batchImport(parsed)
                            }
                        }
                    }
                case .batchImport(let list):
                    DiscordWebBatchImportSheet(rawTokens: list)
                case .webRecheck:
                    DiscordWebRecheckSheet()
                }
            }
            .overlay {
                if app.isCheckingToken && activeSheet == nil {
                    VStack(spacing: 10) {
                        ProgressView().scaleEffect(1.2)
                        Text("Đang kiểm tra token...")
                            .font(.caption.bold())
                    }
                    .padding(18)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
        }
    }
}

struct AddTokenSheet: View {
    enum LoginTab: String, CaseIterable, Identifiable {
        case token = "Dán Token"
        case manual = "Đăng nhập Discord"
        var id: String { rawValue }
    }

    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) var dismiss

    var initialTab: LoginTab = .token

    @State private var selectedTab: LoginTab = .token
    @State private var input = ""
    @State private var isPreparingWeb = false
    @State private var activeWebMode: DiscordWebLoginMode? = nil
    @State private var activeWebURL: URL? = nil
    @State private var webStatusText = "Đang chuẩn bị phiên Discord thật..."
    @State private var reloadNonce = 0
    @State private var webSessionNonce = 0
    @State private var errorMessage: String? = nil
    @State private var didAutoLaunchManual = false

    private var isShowingLiveWeb: Bool {
        activeWebMode != nil && activeWebURL != nil
    }

    var body: some View {
        NavigationStack {
            ZStack {
                StudioAmbientBackdrop(topColor: .teal, secondColor: .blue)

                if isShowingLiveWeb, let mode = activeWebMode, let url = activeWebURL {
                    VStack(spacing: 0) {
                        HStack(spacing: 10) {
                            ProgressView().scaleEffect(0.82)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(mode.isTokenLogin ? "Đang xác thực Token qua Discord thật" : "Đăng nhập Discord trực tiếp")
                                    .font(.system(size: 13, weight: .bold, design: .rounded))
                                    .lineLimit(1)
                                Text(webStatusText)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color(UIColor.secondarySystemGroupedBackground))

                        Divider()

                        DiscordRealWebView(
                            mode: mode,
                            targetURL: url,
                            reloadNonce: reloadNonce,
                            onStatusChange: { txt in
                                webStatusText = txt
                            },
                            onOutcome: { outcome in
                                handleWebOutcome(outcome)
                            }
                        )
                        .id("add_web_\(webSessionNonce)")
                    }
                } else {
                    VStack(spacing: 16) {
                        Picker("Phương thức", selection: $selectedTab) {
                            ForEach(LoginTab.allCases) { tab in
                                Text(tab.rawValue).tag(tab)
                            }
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: selectedTab) { _ in
                            errorMessage = nil
                        }

                        if selectedTab == .token {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Label("Dán Token Discord", systemImage: "key.fill")
                                        .font(.subheadline.bold())
                                        .foregroundStyle(.teal)
                                    Spacer()
                                    Button {
                                        if let str = UIPasteboard.general.string {
                                            input = str.trimmingCharacters(in: .whitespacesAndNewlines)
                                        }
                                    } label: {
                                        Label("Dán Clipboard", systemImage: "doc.on.clipboard")
                                            .font(.caption.bold())
                                            .foregroundColor(.teal)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                            .background(Color.teal.opacity(0.14), in: Capsule())
                                    }
                                }

                                TextField("Nhập hoặc dán token...", text: $input)
                                    .autocorrectionDisabled()
                                    .textInputAutocapitalization(.never)
                                    .font(.system(.subheadline, design: .monospaced))
                                    .padding(12)
                                    .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                                Text("Token sẽ được đăng nhập qua trình duyệt WebKit Discord thật của iPhone (đồng bộ cookie & danh sách Server an toàn trên iOS 16–26).")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .studioCard()

                            if let err = errorMessage, !err.isEmpty {
                                HStack(spacing: 8) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .foregroundStyle(.red)
                                    Text(err)
                                        .font(.caption.bold())
                                        .foregroundStyle(.red)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 0)
                                }
                                .padding(12)
                                .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }

                            Button {
                                startTokenWebLogin()
                            } label: {
                                HStack(spacing: 8) {
                                    if isPreparingWeb { ProgressView().tint(.white) }
                                    Image(systemName: "checkmark.shield.fill")
                                    Text(isPreparingWeb ? "Đang khởi tạo Discord..." : "Đăng nhập & Lưu Token")
                                        .font(.system(size: 15, weight: .bold, design: .rounded))
                                }
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(
                                    (sanitizeDiscordToken(input).isEmpty || isPreparingWeb)
                                        ? AnyShapeStyle(Color.gray.opacity(0.5))
                                        : AnyShapeStyle(StudioPalette.tokenGradient),
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                                )
                            }
                            .disabled(sanitizeDiscordToken(input).isEmpty || isPreparingWeb)
                        } else {
                            VStack(alignment: .leading, spacing: 12) {
                                Label("Đăng nhập bằng tài khoản Discord", systemImage: "safari.fill")
                                    .font(.subheadline.bold())
                                    .foregroundStyle(.teal)
                                Text("Mở thẳng trang đăng nhập chính chủ của Discord trong WebKit để đăng nhập bằng Email/SĐT, Mật khẩu hoặc quét mã QR. App sẽ tự động lưu phiên & cookie thật sau khi đăng nhập xong.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .studioCard()

                            if let err = errorMessage, !err.isEmpty {
                                HStack(spacing: 8) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .foregroundStyle(.red)
                                    Text(err)
                                        .font(.caption.bold())
                                        .foregroundStyle(.red)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 0)
                                }
                                .padding(12)
                                .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }

                            Button {
                                startManualDiscordLogin()
                            } label: {
                                HStack(spacing: 8) {
                                    if isPreparingWeb { ProgressView().tint(.white) }
                                    Image(systemName: "person.badge.key.fill")
                                    Text(isPreparingWeb ? "Đang mở Discord..." : "Mở trang đăng nhập Discord")
                                        .font(.system(size: 15, weight: .bold, design: .rounded))
                                }
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(
                                    isPreparingWeb
                                        ? AnyShapeStyle(Color.gray.opacity(0.5))
                                        : AnyShapeStyle(StudioPalette.tokenGradient),
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                                )
                            }
                            .disabled(isPreparingWeb)
                        }

                        Spacer()
                    }
                    .padding(16)
                }
            }
            .navigationTitle(isShowingLiveWeb ? "Discord Web" : "Thêm Token")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if isShowingLiveWeb {
                        Button("Quay lại") {
                            activeWebMode = nil
                            activeWebURL = nil
                            app.isCheckingToken = false
                        }
                    } else {
                        Button("Huỷ") { dismiss() }
                    }
                }
                if isShowingLiveWeb {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Tải lại") { reloadNonce += 1 }
                    }
                }
            }
            .onAppear {
                selectedTab = initialTab
                if initialTab == .manual && !didAutoLaunchManual {
                    didAutoLaunchManual = true
                    startManualDiscordLogin()
                }
            }
            .onDisappear {
                app.isCheckingToken = false
            }
        }
        .universalKeyboardDismiss()
    }

    private func startTokenWebLogin() {
        let clean = sanitizeDiscordToken(input)
        guard !clean.isEmpty else { return }
        if let existing = app.tokens.first(where: { sanitizeDiscordToken($0.token) == clean }), existing.isValid {
            errorMessage = "Token này đã có sẵn và đang LIVE (\(existing.username))."
            return
        }
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        errorMessage = nil
        isPreparingWeb = true
        app.isCheckingToken = true
        Task { @MainActor in
            let prepared = await app.prepareTokenFeatureAuthForWebSession()
            isPreparingWeb = false
            if let err = prepared.error {
                app.isCheckingToken = false
                errorMessage = err
                return
            }
            guard let appUrl = prepared.appURL else {
                app.isCheckingToken = false
                errorMessage = "Không lấy được đường dẫn Discord từ máy chủ."
                return
            }
            webStatusText = "Đang khởi chạy ứng dụng Discord & đăng nhập Token..."
            webSessionNonce += 1
            activeWebURL = appUrl
            activeWebMode = .tokenLogin(rawToken: clean)
        }
    }

    private func startManualDiscordLogin() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        errorMessage = nil
        isPreparingWeb = true
        app.isCheckingToken = true
        Task { @MainActor in
            let prepared = await app.prepareTokenFeatureAuthForWebSession()
            isPreparingWeb = false
            if let err = prepared.error {
                app.isCheckingToken = false
                errorMessage = err
                return
            }
            guard let loginUrl = prepared.loginURL ?? prepared.appURL else {
                app.isCheckingToken = false
                errorMessage = "Không lấy được đường dẫn đăng nhập Discord từ máy chủ."
                return
            }
            webStatusText = "Đăng nhập tài khoản Discord của bạn tại đây..."
            webSessionNonce += 1
            activeWebURL = loginUrl
            activeWebMode = .manualLogin
        }
    }

    private func handleWebOutcome(_ outcome: DiscordWebLoginOutcome) {
        let currentMode = activeWebMode
        Task { @MainActor in
            switch outcome {
            case .success(let res):
                let err = await app.completeWebLoggedInToken(res)
                app.isCheckingToken = false
                if let err = err {
                    activeWebMode = nil
                    activeWebURL = nil
                    errorMessage = err
                } else {
                    dismiss()
                }

            case .tokenRejected(let statusCode, let message):
                if case .tokenLogin(let rawTok) = currentMode {
                    await app.recordWebRejectedToken(rawTok, statusCode: statusCode, note: message)
                }
                app.isCheckingToken = false
                activeWebMode = nil
                activeWebURL = nil
                errorMessage = message

            case .failed(let message):
                app.isCheckingToken = false
                activeWebMode = nil
                activeWebURL = nil
                errorMessage = message
            }
        }
    }
}

// ==============================================================================
// MARK: - SPAM STUDIO VIEWS (MODERN — TREO NHÂY & TREO NGÔN)
// ==============================================================================
private struct SpamModeSwitcher: View {
    @Binding var mode: SpamMode
    let isSending: Bool
    @ObservedObject private var license = LicenseManager.shared

    var body: some View {
        HStack(spacing: 6) {
            modePill(.treoNhay)
            modePill(.treoNgon)
        }
        .padding(4)
        .background(Color(UIColor.secondarySystemGroupedBackground), in: Capsule())
        .overlay(Capsule().stroke(Color.primary.opacity(0.08), lineWidth: 1))
        .shadow(color: Color.black.opacity(0.06), radius: 8, y: 3)
    }

    private func isModeLocked(_ target: SpamMode) -> Bool {
        switch target {
        case .treoNhay: return !license.isFeatureUnlocked(.spam)
        case .treoNgon: return !license.isFeatureUnlocked(.treoNgon)
        }
    }

    private func modePill(_ target: SpamMode) -> some View {
        let selected = (mode == target)
        let locked = isModeLocked(target)
        return Button {
            if locked {
                LiveUpdateManager.shared.showMaintenanceToast("🔒 Chức năng \(target.displayName) chưa được mở khóa trên Key của bạn. Vào tab Support để mở khóa!")
                return
            }
            withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) {
                mode = target
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: locked ? "lock.fill" : target.symbolName)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(locked ? .orange : (selected ? .white : .secondary))
                Text(target.displayName)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                if isSending && selected && !locked {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 7, height: 7)
                }
            }
            .foregroundColor(locked ? .secondary.opacity(0.55) : (selected ? .white : .secondary))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(
                (selected && !locked)
                    ? AnyShapeStyle(LinearGradient(colors: target.accentColors, startPoint: .leading, endPoint: .trailing))
                    : AnyShapeStyle(Color.clear),
                in: Capsule()
            )
            .opacity(locked ? 0.65 : 1.0)
        }
        .buttonStyle(.plain)
    }
}

struct SpamView: View {
    @EnvironmentObject var app: AppState
    @ObservedObject private var license = LicenseManager.shared
    var isActive: Bool = true
    @State private var searchText = ""

    var displayedGuilds: [Guild] { app.multiGuilds }
    var filtered: [Guild] {
        searchText.isEmpty
            ? displayedGuilds
            : displayedGuilds.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
    }

    private var activeColors: [Color] { app.spamMode.accentColors }
    private var activeTint: Color { app.spamMode.tintColor }

    private var spamHeaderLiveText: String {
        if app.isSending {
            return app.isPausedSending
                ? "TẠM DỪNG • \(app.totalSent) TIN"
                : "\(app.spamMode.displayName.uppercased()) • \(app.totalSent) TIN"
        }
        if app.isStandaloneTyping {
            return app.isPausedTyping
                ? "TẠM DỪNG TYPING"
                : "FAKE TYPING • #\(app.typingChannelName)"
        }
        return ""
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                StudioAmbientBackdrop(
                    topColor: activeColors[0],
                    secondColor: activeColors[1]
                )

                VStack(spacing: 0) {
                    let spamBase = RemoteUIBundleVault.shared.tab(index: 0)?.header_title ?? ""
                    let headerTitle = spamBase.isEmpty ? app.spamMode.displayName : "\(spamBase) • \(app.spamMode.displayName)"

                    StudioTopHeaderBar(
                        icon: app.spamMode == .treoNhay
                            ? (RemoteUIBundleVault.shared.tab(index: 0)?.icon ?? "paperplane.fill")
                            : app.spamMode.symbolName,
                        title: headerTitle,
                        subtitle: "\(app.selectedTokenIds.count) token • \(app.multiGuilds.count) server chung",
                        isLive: app.isSending || app.isStandaloneTyping,
                        liveText: spamHeaderLiveText,
                        colors: activeColors
                    ) {
                        Button {
                            Task { await app.recomputeMultiGuilds(forceRefresh: true) }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(activeTint)
                                .frame(width: 34, height: 34)
                                .background(activeTint.opacity(0.14), in: Circle())
                        }
                    }

                    SpamModeSwitcher(mode: $app.spamMode, isSending: app.isSending)
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                        .padding(.bottom, 10)

                    if app.selectedTokenIds.isEmpty {
                        EmptyStateView(
                            title: "Chưa chọn Token",
                            systemImage: "person.crop.circle.badge.exclamationmark",
                            description: "Vào tab Tokens để chọn 1 hoặc nhiều token Live trước khi chọn Server."
                        )
                    } else if app.isLoading {
                        VStack(spacing: 12) {
                            ProgressView().scaleEffect(1.2)
                            Text("Đang tải danh sách Server...").font(.subheadline).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView(showsIndicators: false) {
                            VStack(spacing: 12) {
                                StudioSearchBar(text: $searchText, placeholder: "Tìm kiếm Server...")

                                if app.spamMode == .treoNgon {
                                    HStack(spacing: 8) {
                                        Image(systemName: "doc.text.fill").foregroundStyle(.purple)
                                        Text("Treo Ngôn • Nhân bản mỗi dòng thành \(app.treoNgonLineCount) dòng và gửi trong 1 tin")
                                            .font(.caption.bold())
                                            .foregroundStyle(.purple)
                                        Spacer()
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 9)
                                    .background(Color.purple.opacity(0.11), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }

                                if app.selectedTokenIds.count >= 2 {
                                    HStack(spacing: 8) {
                                        Image(systemName: "person.3.fill").foregroundStyle(activeTint)
                                        Text("\(app.selectedTokenIds.count) token đồng bộ • \(app.multiGuilds.count) Server chung")
                                            .font(.caption.bold())
                                            .foregroundStyle(activeTint)
                                        Spacer()
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 9)
                                    .background(activeTint.opacity(0.11), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }

                                if filtered.isEmpty {
                                    EmptyStateView(
                                        title: "Không có Server chung",
                                        systemImage: "server.rack",
                                        description: "Các token đang chọn không tham gia cùng Server nào."
                                    )
                                } else {
                                    LazyVStack(spacing: 10) {
                                        ForEach(filtered) { g in
                                            NavigationLink(value: g) {
                                                HStack(spacing: 12) {
                                                    StudioGuildAvatarView(guild: g, size: 42)
                                                    VStack(alignment: .leading, spacing: 2) {
                                                        Text(g.name)
                                                            .font(.system(size: 15, weight: .bold, design: .rounded))
                                                            .foregroundStyle(.primary)
                                                            .lineLimit(1)
                                                        Text("ID: \(g.id)")
                                                            .font(.system(size: 10, design: .monospaced))
                                                            .foregroundStyle(.secondary)
                                                    }
                                                    Spacer()
                                                    Image(systemName: "chevron.right")
                                                        .font(.caption.bold())
                                                        .foregroundStyle(.secondary)
                                                }
                                                .padding(12)
                                                .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                                        .stroke(Color.primary.opacity(0.06), lineWidth: 1)
                                                )
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.top, 4)
                            .padding(.bottom, 96)
                        }
                        .refreshable { await app.recomputeMultiGuilds(forceRefresh: true) }
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Guild.self) { ChannelListView(guild: $0) }
            .onAppear { app.syncAllowedSpamMode() }
            .onChange(of: license.allowedFeatures) { _ in app.syncAllowedSpamMode() }
            .task {
                app.syncAllowedSpamMode()
                if isActive && app.multiGuilds.isEmpty && !app.selectedTokenIds.isEmpty && !app.isLoading {
                    await app.recomputeMultiGuilds()
                }
            }
            .onChange(of: isActive) { active in
                if active && app.multiGuilds.isEmpty && !app.selectedTokenIds.isEmpty && !app.isLoading {
                    Task { await app.recomputeMultiGuilds() }
                }
            }
        }
    }
}

struct ChannelListView: View {
    @EnvironmentObject var app: AppState
    let guild: Guild
    @State private var searchText = ""

    var sections: [(category: Channel?, items: [Channel])] {
        let s = app.groupedChannels()
        if searchText.isEmpty { return s }
        return s.compactMap { sec in
            let f = sec.items.filter { $0.displayName.localizedCaseInsensitiveContains(searchText) }
            return f.isEmpty ? nil : (sec.category, f)
        }
    }

    private var activeColors: [Color] { app.spamMode.accentColors }
    private var activeTint: Color { app.spamMode.tintColor }

    var body: some View {
        ZStack(alignment: .top) {
            StudioAmbientBackdrop(
                topColor: activeColors[0],
                secondColor: activeColors[1]
            )

            if app.isLoading {
                VStack(spacing: 12) {
                    ProgressView().scaleEffect(1.2)
                    Text("Đang tải danh sách kênh...").font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 14) {
                        StudioSearchBar(text: $searchText, placeholder: "Tìm kênh văn bản...")

                        ForEach(Array(sections.enumerated()), id: \.offset) { _, sec in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(sec.category?.displayName.uppercased() ?? "KÊNH CHÍNH")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(.secondary)
                                    .padding(.leading, 4)

                                VStack(spacing: 0) {
                                    ForEach(Array(sec.items.enumerated()), id: \.element.id) { idx, c in
                                        NavigationLink(value: c) {
                                            HStack(spacing: 10) {
                                                Image(systemName: c.type == 5 ? "megaphone.fill" : "number")
                                                    .font(.system(size: 13, weight: .bold))
                                                    .foregroundColor(activeTint)
                                                    .frame(width: 28, height: 28)
                                                    .background(activeTint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                                Text(c.displayName)
                                                    .font(.subheadline.weight(.semibold))
                                                    .foregroundStyle(.primary)
                                                    .lineLimit(1)
                                                Spacer()
                                                Image(systemName: "chevron.right")
                                                    .font(.caption2.bold())
                                                    .foregroundStyle(.secondary)
                                            }
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 10)
                                        }
                                        .buttonStyle(.plain)

                                        if idx < sec.items.count - 1 {
                                            Divider().padding(.leading, 50)
                                        }
                                    }
                                }
                                .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .stroke(Color.primary.opacity(0.06), lineWidth: 1)
                                )
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 96)
                }
            }
        }
        .navigationTitle(guild.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { await app.loadChannels(for: guild) }
        .navigationDestination(for: Channel.self) { SendView(channel: $0) }
    }
}

struct SendView: View {
    @EnvironmentObject var app: AppState
    @ObservedObject private var license = LicenseManager.shared
    let channel: Channel
    @State private var showImport = false
    @State private var lineCountText = "10"
    @FocusState private var isLineCountFocused: Bool

    private var activeColors: [Color] { app.spamMode.accentColors }
    private var activeTint: Color { app.spamMode.tintColor }
    private var activeGradient: LinearGradient {
        app.spamMode == .treoNhay ? StudioPalette.spamGradient : StudioPalette.treoNgonGradient
    }

    private var treoNgonSliderBinding: Binding<Double> {
        Binding(
            get: { Double(min(app.treoNgonSliderMaxLines, max(1, app.treoNgonLineCount))) },
            set: { newVal in
                isLineCountFocused = false
                let rounded = max(1, min(app.treoNgonSliderMaxLines, Int(newVal.rounded())))
                if app.treoNgonLineCount != rounded {
                    app.treoNgonLineCount = rounded
                }
            }
        )
    }

    var body: some View {
        ZStack(alignment: .top) {
            StudioAmbientBackdrop(
                topColor: activeColors[0],
                secondColor: activeColors[1]
            )

            ScrollView(showsIndicators: false) {
                VStack(spacing: 16) {
                    heroChannelCard

                    SpamModeSwitcher(mode: $app.spamMode, isSending: app.isSending)

                    if app.spamMode == .treoNgon && license.isFeatureUnlocked(.treoNgon) {
                        treoNgonConfigCard
                    }

                    fakeTypingCard
                    sendConfigCard
                    messageEditorCard

                    if app.isSending {
                        liveControlCard
                    } else {
                        startActionButton
                    }

                    if let err = app.lastError {
                        Text(err)
                            .font(.caption.bold())
                            .foregroundStyle(.red)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 96)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .navigationTitle(app.spamMode.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            app.syncAllowedSpamMode()
            lineCountText = "\(app.treoNgonLineCount)"
            if app.spamMode == .treoNgon && license.isFeatureUnlocked(.treoNgon) && !RemoteFeatureVault.shared.hasValidPermit(for: .treoNgon) {
                Task { _ = await LicenseManager.shared.authorizeFeature(.treoNgon) }
            }
        }
        .onChange(of: app.spamMode) { newMode in
            if newMode == .treoNgon && license.isFeatureUnlocked(.treoNgon) && !RemoteFeatureVault.shared.hasValidPermit(for: .treoNgon) {
                Task { _ = await LicenseManager.shared.authorizeFeature(.treoNgon) }
            }
        }
        .onChange(of: license.allowedFeatures) { _ in
            app.syncAllowedSpamMode()
        }
        .onChange(of: app.treoNgonLineCount) { newVal in
            if !isLineCountFocused {
                lineCountText = "\(newVal)"
            }
        }
        .onChange(of: isLineCountFocused) { focused in
            if !focused {
                lineCountText = "\(app.treoNgonLineCount)"
            }
        }
        .sheet(isPresented: $showImport) {
            DocumentPicker(contentTypes: [.plainText, .text, .item]) { u in app.parseFile(url: u) }
        }
    }

    private var heroChannelCard: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(activeGradient)
                    .frame(width: 44, height: 44)
                Image(systemName: app.spamMode == .treoNhay ? "number" : "doc.text.fill")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundColor(.white)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(channel.displayName)
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .lineLimit(1)
                Text("\(app.selectedTokenIds.count) token sẵn sàng • Điều khiển được trên Màn hình khóa")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Text(app.spamMode.shortBadge)
                .font(.system(size: 10, weight: .black, design: .rounded))
                .foregroundColor(.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(activeGradient, in: Capsule())
        }
        .studioCard()
    }

    private var treoNgonConfigCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("CẤU HÌNH TREO NGÔN")
                    .font(.caption2.bold())
                    .foregroundStyle(.secondary)
                Spacer()
                Text("1 TIN NHIỀU DÒNG")
                    .font(.system(size: 10, weight: .heavy, design: .rounded))
                    .foregroundColor(.purple)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.purple.opacity(0.14), in: Capsule())
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Label("Số dòng mỗi tin", systemImage: "text.justify.left")
                        .font(.subheadline.weight(.semibold))
                    Spacer()

                    HStack(spacing: 6) {
                        Button {
                            isLineCountFocused = false
                            app.treoNgonLineCount = max(1, app.treoNgonLineCount - 1)
                        } label: {
                            Image(systemName: "minus")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(.purple)
                                .frame(width: 28, height: 28)
                                .background(Color.purple.opacity(0.14), in: Circle())
                        }
                        .buttonStyle(.plain)

                        TextField("", text: $lineCountText)
                            .keyboardType(.numberPad)
                            .focused($isLineCountFocused)
                            .multilineTextAlignment(.center)
                            .font(.system(size: 14, weight: .heavy, design: .monospaced))
                            .foregroundStyle(.purple)
                            .frame(width: 50, height: 30)
                            .background(Color.purple.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .onChange(of: lineCountText) { raw in
                                let digits = raw.filter { $0.isNumber }
                                if digits != raw {
                                    lineCountText = digits
                                    return
                                }
                                if let n = Int(digits), n >= 1 {
                                    let clamped = min(app.treoNgonMaxLinesLimit, n)
                                    if app.treoNgonLineCount != clamped {
                                        app.treoNgonLineCount = clamped
                                    }
                                    if clamped != n {
                                        lineCountText = "\(clamped)"
                                    }
                                }
                            }

                        Button {
                            isLineCountFocused = false
                            app.treoNgonLineCount = min(app.treoNgonMaxLinesLimit, app.treoNgonLineCount + 1)
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(.purple)
                                .frame(width: 28, height: 28)
                                .background(Color.purple.opacity(0.14), in: Circle())
                        }
                        .buttonStyle(.plain)
                    }
                }

                StudioSmoothDoubleSlider(value: treoNgonSliderBinding, range: 1...Double(app.treoNgonSliderMaxLines), step: 1, tint: .purple)

                HStack(spacing: 6) {
                    ForEach(app.treoNgonLinePresets, id: \.self) { count in
                        let active = app.treoNgonLineCount == count
                        Button {
                            isLineCountFocused = false
                            app.treoNgonLineCount = count
                        } label: {
                            Text("\(count)")
                                .font(.caption2.bold())
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .background(active ? Color.purple : Color(UIColor.tertiarySystemGroupedBackground), in: Capsule())
                                .foregroundColor(active ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack(spacing: 10) {
                spamMiniToggle(title: "Lặp liên tục 24/7", isOn: $app.treoNgonLoop, tint: .purple)
                spamMiniToggle(title: "Nitro 4000 ký tự", isOn: $app.treoNgonNitroLimit, tint: .purple)
            }

            Text("Mỗi dòng văn bản nhập bên dưới là 1 tin nhắn riêng — tự nhân bản lên \(app.treoNgonLineCount) dòng và gửi trong 1 lần (tối đa \(app.treoNgonMaxChars) ký tự/tin).")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .studioCard()
    }

    private var fakeTypingCard: some View {
        let unlocked = license.isFeatureUnlocked(.fakeTyping)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("FAKE TYPING (ĐANG NHẬP...)")
                    .font(.caption2.bold())
                    .foregroundStyle(.secondary)
                Spacer()
                if !unlocked {
                    Label("Chưa mở khóa", systemImage: "lock.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.orange)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.orange.opacity(0.14), in: Capsule())
                } else if app.isStandaloneTyping {
                    Text(app.isPausedTyping ? "TẠM DỪNG" : "ĐANG TREO • \(app.typingPulseCount)")
                        .font(.system(size: 10, weight: .heavy, design: .rounded))
                        .foregroundColor(app.isPausedTyping ? .orange : .teal)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background((app.isPausedTyping ? Color.orange : Color.teal).opacity(0.14), in: Capsule())
                } else if app.useFakeTyping {
                    Text("BẬT KÈM SPAM")
                        .font(.system(size: 10, weight: .heavy, design: .rounded))
                        .foregroundColor(.teal)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.teal.opacity(0.14), in: Capsule())
                }
            }

            if unlocked {
                Toggle(isOn: $app.useFakeTyping) {
                    VStack(alignment: .leading, spacing: 2) {
                        Label("Bật Fake Typing khi gửi tin", systemImage: "ellipsis.bubble.fill")
                            .font(.subheadline.weight(.semibold))
                        Text("Tự hiển thị \"Đang nhập...\" trước và giữa các nhịp gửi (bật/tắt trực tiếp kể cả lúc đang chạy)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .tint(.teal)

                if !app.isSending {
                    if app.isStandaloneTyping {
                        HStack(spacing: 8) {
                            Button {
                                if app.isPausedTyping { app.resumeStandaloneTyping() } else { app.pauseStandaloneTyping() }
                            } label: {
                                Label(app.isPausedTyping ? "Tiếp tục" : "Tạm dừng", systemImage: app.isPausedTyping ? "play.fill" : "pause.fill")
                                    .font(.caption.bold())
                                    .foregroundColor(app.isPausedTyping ? .green : .orange)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background((app.isPausedTyping ? Color.green : Color.orange).opacity(0.16), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                            }
                            .buttonStyle(.plain)

                            Button {
                                app.stopStandaloneTyping()
                            } label: {
                                Label("Tắt Fake Typing", systemImage: "stop.fill")
                                    .font(.caption.bold())
                                    .foregroundColor(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(Color.red, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    } else {
                        Button {
                            app.hideKeyboard()
                            app.startStandaloneTyping(channel: channel)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "ellipsis.bubble.fill")
                                Text("Bật Treo Fake Typing Độc Lập (#\(channel.displayName))")
                                    .font(.caption.bold())
                                    .lineLimit(1)
                            }
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(StudioPalette.fakeTypingGradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else {
                HStack(spacing: 10) {
                    Image(systemName: "lock.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.orange)
                    Text("Key hiện tại chưa mở khóa Fake Typing. Nhắn Support để mở khóa ngay.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        NotificationCenter.default.post(name: .openSupportTabRequested, object: nil)
                    } label: {
                        Text("Mở khóa")
                            .font(.caption2.bold())
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.orange, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .studioCard()
    }

    private var sendConfigCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("CẤU HÌNH GỬI TIN")
                .font(.caption2.bold())
                .foregroundStyle(.secondary)

            Toggle(isOn: $app.useTag) {
                Label("Tag User ID", systemImage: "at")
                    .font(.subheadline.weight(.semibold))
            }
            .tint(activeTint)

            if app.useTag {
                HStack(spacing: 8) {
                    Image(systemName: "person.fill").foregroundStyle(.secondary).font(.caption)
                    TextField("Nhập User ID cần tag...", text: $app.targetUserId)
                        .keyboardType(.numberPad)
                        .font(.system(.subheadline, design: .monospaced))
                }
                .padding(11)
                .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 11, style: .continuous))

                if app.spamMode == .treoNgon {
                    spamMiniToggle(
                        title: "Tag ở mỗi dòng (tắt = gắn 1 lần cuối tin)",
                        isOn: $app.treoNgonTagEveryLine,
                        tint: .purple
                    )
                }
            }

            HStack(spacing: 10) {
                spamMiniToggle(title: "Tiền tố '>'", isOn: $app.addPrefix, tint: activeTint)
                spamMiniToggle(title: "Hậu tố '#'", isOn: $app.addSuffix, tint: activeTint)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("Tốc độ Delay", systemImage: "timer")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("\(String(format: "%.1f", app.delaySeconds))s")
                        .font(.system(size: 14, weight: .heavy, design: .monospaced))
                        .foregroundStyle(app.delaySeconds < 1.0 ? .red : activeTint)
                }
                StudioSmoothDoubleSlider(value: $app.delaySeconds, range: 0.1...5.0, step: 0.1, tint: activeTint)
                HStack(spacing: 6) {
                    ForEach([0.5, 1.0, 2.0, 3.0], id: \.self) { val in
                        let active = abs(app.delaySeconds - val) < 0.05
                        Button { app.delaySeconds = val } label: {
                            Text("\(String(format: "%.1f", val))s")
                                .font(.caption2.bold())
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .background(active ? activeTint : Color(UIColor.tertiarySystemGroupedBackground), in: Capsule())
                                .foregroundColor(active ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .studioCard()
    }

    private var messageEditorCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("NỘI DUNG TIN NHẮN")
                    .font(.caption2.bold())
                    .foregroundStyle(.secondary)
                Spacer()
                if !app.messages.isEmpty {
                    Text(app.spamMode == .treoNgon
                         ? "\(app.messages.count) mẫu × \(app.treoNgonLineCount) dòng"
                         : "\(app.messages.count) dòng")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.green)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.green.opacity(0.14), in: Capsule())
                }
                Button { showImport = true } label: {
                    Label("Import", systemImage: "doc.badge.plus")
                        .font(.caption.bold())
                        .foregroundColor(activeTint)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(activeTint.opacity(0.14), in: Capsule())
                }
            }

            ZStack(alignment: .topTrailing) {
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $app.inputText)
                        .scrollContentBackground(.hidden)
                        .frame(height: 110)
                        .padding(10)
                        .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .onChange(of: app.inputText) { _ in app.parseDirectInput() }

                    if app.inputText.isEmpty {
                        Text(app.spamMode == .treoNgon
                             ? "Nhập mỗi dòng là 1 tin nhắn riêng...\nKhi gửi sẽ tự nhân bản thành \(app.treoNgonLineCount) dòng trong 1 tin."
                             : "Nhập mỗi dòng là 1 tin nhắn (hoặc bấm Import file .txt)...")
                            .font(.subheadline)
                            .foregroundStyle(.secondary.opacity(0.65))
                            .padding(.horizontal, 15)
                            .padding(.vertical, 18)
                            .allowsHitTesting(false)
                    }
                }

                if !app.inputText.isEmpty {
                    Button {
                        app.inputText = ""
                        app.parseDirectInput()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                            .padding(12)
                    }
                }
            }

            if app.spamMode == .treoNgon, let firstMsg = app.messages.first {
                treoNgonPreviewBox(firstBody: firstMsg.body)
            }
        }
        .studioCard()
    }

    @ViewBuilder
    private func treoNgonPreviewBox(firstBody: String) -> some View {
        let preview = app.buildOutgoingMessage(for: firstBody, mode: .treoNgon)
        let previewLines = preview.content.components(separatedBy: "\n")
        let maxShown = 5
        let shownText = previewLines.prefix(maxShown).joined(separator: "\n")
        let extraLines = max(0, previewLines.count - maxShown)
        let truncatedCount = countTruncatedTreoNgonTemplates()

        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Xem trước tin #1", systemImage: "eye.fill")
                    .font(.caption2.bold())
                    .foregroundStyle(.purple)
                Spacer()
                Text("\(preview.actualLines) dòng • \(preview.scalarCount)/\(preview.maxChars) ký tự")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(preview.wasTruncated ? .orange : .purple)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background((preview.wasTruncated ? Color.orange : Color.purple).opacity(0.14), in: Capsule())
            }

            Text(extraLines > 0 ? "\(shownText)\n... (+\(extraLines) dòng nữa)" : shownText)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(9)
                .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            if truncatedCount > 0 {
                Text("⚠️ \(truncatedCount)/\(app.messages.count) mẫu vượt giới hạn \(app.treoNgonMaxChars) ký tự của Discord — app sẽ tự tối ưu số dòng vừa đủ để gửi không bị lỗi.")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
        }
        .padding(.top, 2)
    }

    private var liveControlCard: some View {
        VStack(spacing: 14) {
            HStack {
                Circle()
                    .fill(app.isPausedSending ? Color.orange : Color.green)
                    .frame(width: 10, height: 10)
                Text(liveStatusHeadline)
                    .font(.subheadline.bold())
                    .foregroundStyle(app.isPausedSending ? .orange : .green)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer()
                Text("\(app.totalSent) tin")
                    .font(.system(size: 18, weight: .black, design: .rounded))
                    .foregroundStyle(activeTint)
                    .monospacedDigit()
            }

            if !app.currentMessageStr.isEmpty {
                Text(app.currentMessageStr)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(app.spamMode == .treoNgon ? 4 : 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if !app.tokenSendCount.isEmpty {
                VStack(spacing: 6) {
                    ForEach(Array(app.tokenSendCount.keys), id: \.self) { id in
                        if let t = app.tokens.first(where: { $0.id == id }) {
                            HStack {
                                Text(t.username).font(.caption.bold())
                                Spacer()
                                Text("\(app.tokenSendCount[id] ?? 0) tin")
                                    .font(.system(.caption, design: .monospaced).bold())
                                    .foregroundStyle(activeTint)
                            }
                        }
                    }
                }
                .padding(10)
                .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            HStack(spacing: 10) {
                Button {
                    if app.isPausedSending { app.resumeSending() } else { app.pauseSending() }
                } label: {
                    Label(app.isPausedSending ? "Tiếp tục" : "Tạm dừng", systemImage: app.isPausedSending ? "play.fill" : "pause.fill")
                        .font(.subheadline.bold())
                        .foregroundColor(app.isPausedSending ? .green : .orange)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background((app.isPausedSending ? Color.green : Color.orange).opacity(0.16), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                }

                Button(role: .destructive) {
                    app.stopSending()
                } label: {
                    Label("Dừng hẳn", systemImage: "stop.fill")
                        .font(.subheadline.bold())
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(Color.red, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
            }
        }
        .studioCard()
    }

    private var liveStatusHeadline: String {
        if app.isPausedSending {
            return "ĐANG TẠM DỪNG (\(app.spamMode.displayName.uppercased()))"
        }
        if app.spamMode == .treoNgon {
            return app.treoNgonLoop
                ? "ĐANG TREO NGÔN • \(app.treoNgonLineCount) DÒNG/TIN"
                : "ĐANG GỬI NGÔN 1 LƯỢT • \(app.treoNgonLineCount) DÒNG/TIN"
        }
        return "ĐANG TREO NHÂY LIÊN TỤC"
    }

    private var startActionButton: some View {
        let modeUnlocked = (app.spamMode == .treoNgon)
            ? license.isFeatureUnlocked(.treoNgon)
            : license.isFeatureUnlocked(.spam)
        let trimmedTarget = app.targetUserId.trimmingCharacters(in: .whitespacesAndNewlines)
        let canStart = modeUnlocked && !app.messages.isEmpty && !(app.useTag && trimmedTarget.isEmpty)
        let buttonTitle: String = {
            if !modeUnlocked {
                return "CHƯA MỞ KHÓA \(app.spamMode.displayName.uppercased())"
            }
            if app.spamMode == .treoNhay {
                return "BẮT ĐẦU TREO NHÂY"
            }
            return app.treoNgonLoop
                ? "BẮT ĐẦU TREO NGÔN (\(app.treoNgonLineCount) DÒNG)"
                : "GỬI NGÔN 1 LƯỢT (\(app.treoNgonLineCount) DÒNG)"
        }()

        return Button {
            if !modeUnlocked {
                NotificationCenter.default.post(name: .openSupportTabRequested, object: nil)
                return
            }
            isLineCountFocused = false
            app.hideKeyboard()
            app.startSending(channel: channel)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: modeUnlocked ? app.spamMode.symbolName : "lock.fill")
                Text(buttonTitle)
                    .font(.system(size: 15, weight: .heavy, design: .rounded))
            }
            .foregroundColor(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(
                canStart
                    ? AnyShapeStyle(activeGradient)
                    : AnyShapeStyle(modeUnlocked ? Color.gray.opacity(0.5) : Color.orange.opacity(0.85)),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .shadow(color: canStart ? activeTint.opacity(0.35) : .clear, radius: 10, y: 5)
        }
        .disabled(modeUnlocked && !canStart)
    }

    private func countTruncatedTreoNgonTemplates() -> Int {
        let limit = app.treoNgonMaxChars
        let requested = max(1, app.treoNgonLineCount)
        let cleanTarget = app.targetUserId.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasTag = app.useTag && !cleanTarget.isEmpty
        let tagLen = hasTag ? (cleanTarget.unicodeScalars.count + 3) : 0
        let prefixLen = (app.addPrefix ? 2 : 0) + (app.addSuffix ? 2 : 0)
        let trailingLen = (hasTag && !app.treoNgonTagEveryLine) ? (1 + tagLen) : 0
        let perLineExtra = prefixLen + ((hasTag && app.treoNgonTagEveryLine) ? (1 + tagLen) : 0)
        let budget = limit - trailingLen
        guard budget > 0 else { return app.messages.count }

        var count = 0
        for msg in app.messages {
            let lineLen = perLineExtra + msg.body.unicodeScalars.count
            if lineLen > budget {
                count += 1
            } else {
                let maxFit = max(1, (budget + 1) / (lineLen + 1))
                if requested > maxFit { count += 1 }
            }
        }
        return count
    }

    private func spamMiniToggle(title: String, isOn: Binding<Bool>, tint: Color = .indigo) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.18)) { isOn.wrappedValue.toggle() }
        } label: {
            HStack {
                Text(title)
                    .font(.caption.bold())
                    .multilineTextAlignment(.leading)
                Spacer()
                Image(systemName: isOn.wrappedValue ? "checkmark.circle.fill" : "circle")
                    .foregroundColor(isOn.wrappedValue ? tint : .secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(isOn.wrappedValue ? tint.opacity(0.14) : Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(isOn.wrappedValue ? tint.opacity(0.4) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

// ==============================================================================
// MARK: - NUKE STUDIO TAB & VIEWS (MODERN)
// ==============================================================================
struct NukeTabView: View {
    @EnvironmentObject var bot: BotManager
    @EnvironmentObject var userNuke: UserNukeManager
    @ObservedObject private var license = LicenseManager.shared
    @State private var mode: Mode = .bot
    enum Mode { case bot, user }

    private var isRunningAny: Bool { bot.isNuking || userNuke.isNuking }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                StudioAmbientBackdrop(
                    topColor: mode == .bot ? Color(red: 0.92, green: 0.20, blue: 0.26) : Color(red: 0.88, green: 0.16, blue: 0.42),
                    secondColor: Color(red: 0.98, green: 0.48, blue: 0.16)
                )

                VStack(spacing: 0) {
                    let nukeBase = RemoteUIBundleVault.shared.tab(index: 4)?.header_title ?? ""
                    StudioTopHeaderBar(
                        icon: RemoteUIBundleVault.shared.tab(index: 4)?.icon ?? "flame.fill",
                        title: mode == .bot ? "\(nukeBase) • Bot" : "\(nukeBase) • User",
                        subtitle: RemoteUIBundleVault.shared.tab(index: 4)?.header_subtitle ?? "",
                        isLive: isRunningAny,
                        liveText: "ĐANG CHẠY • \(Int((bot.isNuking ? bot.phaseProgress : userNuke.phaseProgress) * 100))%",
                        colors: mode == .bot
                            ? [Color(red: 0.92, green: 0.20, blue: 0.26), Color(red: 0.98, green: 0.48, blue: 0.16)]
                            : [Color(red: 0.88, green: 0.16, blue: 0.42), Color(red: 0.96, green: 0.36, blue: 0.22)]
                    ) {
                        Text(mode == .bot ? "BOT" : "USER")
                            .font(.system(size: 10, weight: .black, design: .rounded))
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(mode == .bot ? StudioPalette.nukeBotGradient : StudioPalette.nukeUserGradient, in: Capsule())
                    }

                    // Floating Capsule Mode Switcher
                    HStack(spacing: 6) {
                        nukeModeButton(target: .bot, title: "Bot Nuke", icon: "bolt.shield.fill", isLive: bot.isNuking, colors: [Color(red: 0.92, green: 0.20, blue: 0.26), Color(red: 0.98, green: 0.48, blue: 0.16)])
                        nukeModeButton(target: .user, title: "User Token", icon: "person.2.fill", isLive: userNuke.isNuking, colors: [Color(red: 0.88, green: 0.16, blue: 0.42), Color(red: 0.96, green: 0.36, blue: 0.22)])
                    }
                    .padding(4)
                    .background(Color(UIColor.secondarySystemGroupedBackground), in: Capsule())
                    .overlay(Capsule().stroke(Color.primary.opacity(0.08), lineWidth: 1))
                    .shadow(color: Color.black.opacity(0.06), radius: 8, y: 3)
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 10)

                    if mode == .bot {
                        if license.isFeatureUnlocked(.botNuke) {
                            BotNukeView()
                        } else {
                            FeatureLockedOverlayView(featureTitle: "Bot Nuke Server", icon: "cpu.fill", color: .red)
                        }
                    } else {
                        if license.isFeatureUnlocked(.userNuke) {
                            UserNukeView()
                        } else {
                            FeatureLockedOverlayView(featureTitle: "User Nuke Server", icon: "flame.fill", color: .pink)
                        }
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .onAppear { syncAllowedNukeMode() }
            .onChange(of: license.allowedFeatures) { _ in syncAllowedNukeMode() }
        }
    }

    private func syncAllowedNukeMode() {
        if mode == .bot && !license.isFeatureUnlocked(.botNuke) && license.isFeatureUnlocked(.userNuke) {
            mode = .user
        } else if mode == .user && !license.isFeatureUnlocked(.userNuke) && license.isFeatureUnlocked(.botNuke) {
            mode = .bot
        }
    }

    private func nukeModeButton(target: Mode, title: String, icon: String, isLive: Bool, colors: [Color]) -> some View {
        let selected = (mode == target)
        let locked = (target == .bot && !license.isFeatureUnlocked(.botNuke)) || (target == .user && !license.isFeatureUnlocked(.userNuke))
        return Button {
            guard !locked else { return }
            withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) { mode = target }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: locked ? "lock.fill" : icon)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(locked ? .orange : (selected ? .white : .secondary))
                Text(title).font(.system(size: 13, weight: .bold, design: .rounded))
                if isLive && !locked {
                    Circle().fill(selected ? Color.white : Color.green).frame(width: 7, height: 7)
                }
            }
            .foregroundColor(locked ? .secondary.opacity(0.45) : (selected ? .white : .secondary))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(
                (selected && !locked)
                    ? AnyShapeStyle(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
                    : AnyShapeStyle(Color.clear),
                in: Capsule()
            )
            .opacity(locked ? 0.55 : 1.0)
        }
        .buttonStyle(.plain)
        .disabled(locked)
        .allowsHitTesting(!locked)
    }
}

struct BotNukeView: View {
    @EnvironmentObject var bot: BotManager
    @State private var showTokenSheet = false
    @State private var tokenInput = ""
    @State private var selectedGuild: Guild?
    @State private var showConfigSheet = false
    @State private var nukeConfig = NukeConfig()
    @State private var copiedLog = false

    var body: some View {
        Group {
            if bot.config == nil {
                VStack(spacing: 18) {
                    EmptyStateView(
                        title: "Chưa cấu hình Bot",
                        systemImage: "key.slash",
                        description: "Nhập Bot Token để tải danh sách Server và thiết lập các bước thực thi."
                    )
                    Button { showTokenSheet = true } label: {
                        Label("Nhập Bot Token", systemImage: "key.fill")
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 15)
                            .background(StudioPalette.nukeBotGradient, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                            .shadow(color: Color.red.opacity(0.32), radius: 10, y: 4)
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 96)
                }
            } else if bot.isNuking {
                nukeLiveDashboard(
                    phase: bot.currentPhase,
                    progress: bot.phaseProgress,
                    banSuccess: bot.banSuccess,
                    banFailed: bot.banFailed,
                    channelsDeleted: bot.channelsDeleted,
                    channelsCreated: bot.channelsCreated,
                    messagesSent: bot.messagesSent,
                    rolesCreated: bot.rolesCreated,
                    logs: bot.nukeLog,
                    copied: $copiedLog,
                    onStop: { bot.stopNuke() }
                )
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 14) {
                        // Bot Profile Card
                        HStack(spacing: 12) {
                            if let url = bot.config?.avatarURL {
                                AsyncImage(url: url) { img in img.resizable().scaledToFill() }
                                placeholder: { Circle().fill(.gray.opacity(0.25)) }
                                .frame(width: 44, height: 44)
                                .clipShape(Circle())
                            } else {
                                Circle().fill(Color.red.opacity(0.15)).frame(width: 44, height: 44)
                                    .overlay(Image(systemName: "bolt.shield.fill").foregroundStyle(.red))
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(bot.config?.displayName ?? "Bot")
                                    .font(.system(size: 16, weight: .bold, design: .rounded))
                                Text("Bot Token • \(bot.botGuilds.count) Server")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button {
                                Task { await bot.loadGuilds() }
                            } label: {
                                Image(systemName: "arrow.clockwise")
                                    .font(.caption.bold())
                                    .foregroundStyle(.indigo)
                                    .padding(8)
                                    .background(Color.indigo.opacity(0.12), in: Circle())
                            }
                            Button(role: .destructive) { bot.removeConfig() } label: {
                                Image(systemName: "trash")
                                    .font(.caption.bold())
                                    .foregroundStyle(.red)
                                    .padding(8)
                                    .background(Color.red.opacity(0.12), in: Circle())
                            }
                        }
                        .studioCard()

                        // Server List
                        VStack(alignment: .leading, spacing: 10) {
                            Text("CHỌN SERVER (\(bot.botGuilds.count))")
                                .font(.caption2.bold())
                                .foregroundStyle(.secondary)

                            if bot.botGuilds.isEmpty {
                                Text("Bot chưa tham gia Server nào.")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .center)
                                    .padding(.vertical, 20)
                            } else {
                                LazyVStack(spacing: 8) {
                                    ForEach(bot.botGuilds) { g in
                                        Button {
                                            selectedGuild = g
                                            showConfigSheet = true
                                        } label: {
                                            HStack(spacing: 12) {
                                                StudioGuildAvatarView(guild: g, size: 38)
                                                Text(g.name)
                                                    .font(.subheadline.bold())
                                                    .foregroundStyle(.primary)
                                                    .lineLimit(1)
                                                Spacer()
                                                Image(systemName: "chevron.right")
                                                    .font(.caption2.bold())
                                                    .foregroundStyle(.secondary)
                                            }
                                            .padding(10)
                                            .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                        .studioCard()
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 96)
                }
                .refreshable { await bot.loadGuilds() }
            }
        }
        .sheet(isPresented: $showTokenSheet) {
            NavigationStack {
                ZStack {
                    StudioAmbientBackdrop(topColor: .red, secondColor: .orange)
                    VStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("DÁN BOT TOKEN")
                                .font(.caption2.bold())
                                .foregroundStyle(.secondary)
                            TextField("Dán bot token...", text: $tokenInput)
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                                .font(.system(.subheadline, design: .monospaced))
                                .padding(12)
                                .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            if let e = bot.tokenError {
                                Text(e).font(.caption.bold()).foregroundStyle(.red)
                            }
                        }
                        .studioCard()

                        Button {
                            Task {
                                await bot.setToken(tokenInput)
                                if bot.config != nil { showTokenSheet = false }
                            }
                        } label: {
                            HStack(spacing: 8) {
                                if bot.isCheckingToken { ProgressView().tint(.white) }
                                Text(bot.isCheckingToken ? "Đang xác thực..." : "Lưu Bot Token")
                                    .font(.system(size: 15, weight: .bold, design: .rounded))
                            }
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(
                                (tokenInput.isEmpty || bot.isCheckingToken)
                                    ? AnyShapeStyle(Color.gray.opacity(0.5))
                                    : AnyShapeStyle(StudioPalette.nukeBotGradient),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                            )
                        }
                        .disabled(tokenInput.isEmpty || bot.isCheckingToken)

                        Spacer()
                    }
                    .padding(16)
                }
                .navigationTitle("Bot Token")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Huỷ") { showTokenSheet = false } }
                }
            }
            .universalKeyboardDismiss()
        }
        .sheet(isPresented: $showConfigSheet) {
            if let g = selectedGuild {
                NukeConfigSheet(guild: g, config: $nukeConfig, title: "Bot Nuke") {
                    Task {
                        showConfigSheet = false
                        await bot.runNuke(guild: g, options: nukeConfig)
                    }
                }
            }
        }
        .task {
            if bot.config != nil && bot.botGuilds.isEmpty {
                await bot.loadGuilds()
            }
        }
    }
}

struct UserNukeView: View {
    @EnvironmentObject var userNuke: UserNukeManager
    @State private var showImport = false
    @State private var showAddManual = false
    @State private var manualToken = ""
    @State private var selectedGuild: Guild?
    @State private var showConfigSheet = false
    @State private var nukeConfig = NukeConfig()
    @State private var copiedLog = false

    var body: some View {
        Group {
            if userNuke.isNuking {
                nukeLiveDashboard(
                    phase: userNuke.currentPhase,
                    progress: userNuke.phaseProgress,
                    banSuccess: userNuke.banSuccess,
                    banFailed: userNuke.banFailed,
                    channelsDeleted: userNuke.channelsDeleted,
                    channelsCreated: userNuke.channelsCreated,
                    messagesSent: userNuke.messagesSent,
                    rolesCreated: userNuke.rolesCreated,
                    logs: userNuke.nukeLog,
                    copied: $copiedLog,
                    onStop: { userNuke.stop() }
                )
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 14) {
                        // Tokens Card
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("TOKENS (\(userNuke.selectedTokenIds.count)/\(userNuke.tokens.count))")
                                    .font(.caption2.bold())
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button { showAddManual = true } label: {
                                    Label("Thêm tay", systemImage: "plus")
                                        .font(.caption2.bold())
                                        .foregroundColor(.pink)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 5)
                                        .background(Color.pink.opacity(0.14), in: Capsule())
                                }
                                Button { showImport = true } label: {
                                    Label("Import", systemImage: "doc.badge.plus")
                                        .font(.caption2.bold())
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 5)
                                        .background(StudioPalette.nukeUserGradient, in: Capsule())
                                }
                            }

                            if userNuke.tokens.isEmpty {
                                Text("Chưa có token — bấm Thêm tay hoặc Import file .txt")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .center)
                                    .padding(.vertical, 16)
                            } else {
                                LazyVStack(spacing: 8) {
                                    ForEach(userNuke.tokens) { t in
                                        let selected = userNuke.selectedTokenIds.contains(t.id)
                                        HStack(spacing: 10) {
                                            StudioTokenAvatarView(token: t, size: 36)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(t.username).font(.subheadline.bold()).lineLimit(1)
                                                Text(t.isValid ? "LIVE" : "DIE")
                                                    .font(.system(size: 9, weight: .black))
                                                    .foregroundStyle(t.isValid ? .green : .red)
                                            }
                                            Spacer()
                                            if t.isValid {
                                                Button { userNuke.toggleSelection(t) } label: {
                                                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                                        .font(.title3)
                                                        .foregroundStyle(selected ? .pink : .secondary)
                                                }
                                                .buttonStyle(.plain)
                                            }
                                            Button(role: .destructive) { userNuke.removeToken(t.id) } label: {
                                                Image(systemName: "trash")
                                                    .font(.caption)
                                                    .foregroundStyle(.red)
                                                    .padding(7)
                                                    .background(Color.red.opacity(0.10), in: Circle())
                                            }
                                            .buttonStyle(.plain)
                                        }
                                        .padding(9)
                                        .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    }
                                }
                            }
                        }
                        .studioCard()

                        // Eligible Guilds Card
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("SERVER PHÙ HỢP (\(userNuke.eligibleGuilds.count))")
                                    .font(.caption2.bold())
                                    .foregroundStyle(.secondary)
                                Spacer()
                                if userNuke.isLoadingGuilds { ProgressView().scaleEffect(0.75) }
                            }

                            if userNuke.selectedTokenIds.isEmpty {
                                Text("Chọn ít nhất 1 token Live ở trên để tải Server.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .padding(.vertical, 10)
                            } else if userNuke.eligibleGuilds.isEmpty && !userNuke.isLoadingGuilds {
                                Text("Không tìm thấy Server có quyền thực thi.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .padding(.vertical, 10)
                            } else {
                                LazyVStack(spacing: 8) {
                                    ForEach(userNuke.eligibleGuilds) { g in
                                        Button {
                                            selectedGuild = g
                                            showConfigSheet = true
                                        } label: {
                                            HStack(spacing: 12) {
                                                StudioGuildAvatarView(guild: g, size: 38)
                                                Text(g.name)
                                                    .font(.subheadline.bold())
                                                    .foregroundStyle(.primary)
                                                    .lineLimit(1)
                                                Spacer()
                                                Image(systemName: "chevron.right")
                                                    .font(.caption2.bold())
                                                    .foregroundStyle(.secondary)
                                            }
                                            .padding(10)
                                            .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                        .studioCard()
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 96)
                }
                .refreshable { await userNuke.loadAllGuildsForSelected() }
            }
        }
        .onChange(of: userNuke.selectedTokenIds) { _ in
            Task { await userNuke.loadAllGuildsForSelected() }
        }
        .sheet(isPresented: $showImport) {
            DocumentPicker(contentTypes: [.plainText, .text, .item]) { u in
                Task { await userNuke.importFromFile(url: u) }
            }
        }
        .sheet(isPresented: $showAddManual) {
            NavigationStack {
                ZStack {
                    StudioAmbientBackdrop(topColor: .pink, secondColor: .red)
                    VStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("USER TOKEN").font(.caption2.bold()).foregroundStyle(.secondary)
                            TextField("Dán user token...", text: $manualToken)
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                                .font(.system(.subheadline, design: .monospaced))
                                .padding(12)
                                .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .studioCard()

                        Button {
                            Task {
                                _ = await userNuke.addTokenManually(manualToken)
                                manualToken = ""
                                showAddManual = false
                            }
                        } label: {
                            Text("Lưu Token")
                                .font(.subheadline.bold())
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(StudioPalette.nukeUserGradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .disabled(manualToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || userNuke.isImporting)
                        Spacer()
                    }
                    .padding(16)
                }
                .navigationTitle("Thêm User Token")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Huỷ") { showAddManual = false } }
                }
            }
            .universalKeyboardDismiss()
        }
        .sheet(isPresented: $showConfigSheet) {
            if let g = selectedGuild {
                NukeConfigSheet(guild: g, config: $nukeConfig, title: "User Nuke") {
                    Task {
                        showConfigSheet = false
                        await userNuke.runNuke(guild: g, options: nukeConfig)
                    }
                }
            }
        }
    }
}

private func nukeLiveDashboard(
    phase: String,
    progress: Double,
    banSuccess: Int,
    banFailed: Int,
    channelsDeleted: Int,
    channelsCreated: Int,
    messagesSent: Int,
    rolesCreated: Int,
    logs: [String],
    copied: Binding<Bool>,
    onStop: @escaping () -> Void
) -> some View {
    ScrollView(showsIndicators: false) {
        VStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    ProgressView().tint(.red)
                    Text(phase.isEmpty ? "Đang xử lý..." : phase)
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                    Spacer()
                    Text("\(Int(min(1.0, max(0.0, progress)) * 100))%")
                        .font(.system(size: 15, weight: .black, design: .monospaced))
                        .foregroundStyle(.red)
                }
                ProgressView(value: min(1.0, max(0.0, progress)))
                    .tint(.red)
            }
            .studioCard()

            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    StudioMiniMetricTile(title: "Ban OK", value: "\(banSuccess)", icon: "checkmark.circle.fill", color: .green)
                    StudioMiniMetricTile(title: "Ban FAIL", value: "\(banFailed)", icon: "xmark.circle.fill", color: .red)
                }
                HStack(spacing: 10) {
                    StudioMiniMetricTile(title: "Xóa kênh", value: "\(channelsDeleted)", icon: "trash.fill", color: .orange)
                    StudioMiniMetricTile(title: "Tạo kênh", value: "\(channelsCreated)", icon: "plus.square.fill", color: .blue)
                }
                HStack(spacing: 10) {
                    StudioMiniMetricTile(title: "Tin nhắn", value: "\(messagesSent)", icon: "paperplane.fill", color: .purple)
                    StudioMiniMetricTile(title: "Role", value: "\(rolesCreated)", icon: "star.fill", color: .pink)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Nhật ký thực thi", systemImage: "terminal.fill")
                        .font(.subheadline.bold())
                    Spacer()
                    Button {
                        UIPasteboard.general.string = logs.joined(separator: "\n")
                        copied.wrappedValue = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied.wrappedValue = false }
                    } label: {
                        Text(copied.wrappedValue ? "Đã copy" : "Copy")
                            .font(.caption2.bold())
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Color.indigo.opacity(0.14), in: Capsule())
                            .foregroundColor(.indigo)
                    }
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(logs.suffix(200).enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundColor(line.contains("Lỗi") || line.contains("FAIL") ? Color(red: 1, green: 0.45, blue: 0.45) : Color(white: 0.85))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                }
                .frame(height: 185)
                .background(Color(red: 0.08, green: 0.09, blue: 0.13), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .studioCard()

            Button(role: .destructive, action: onStop) {
                Label("DỪNG TÁC VỤ", systemImage: "stop.circle.fill")
                    .font(.system(size: 15, weight: .heavy, design: .rounded))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .background(Color.red, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    .shadow(color: Color.red.opacity(0.35), radius: 10, y: 4)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 96)
    }
}

struct NukeConfigSheet: View {
    let guild: Guild
    @Binding var config: NukeConfig
    let title: String
    let onRun: () -> Void
    @Environment(\.dismiss) var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Bước thực hiện") {
                    ForEach(NukeStepType.allCases) { step in
                        Toggle(isOn: Binding(
                            get: { config.enabledSteps.contains(step) },
                            set: { on in
                                if on { config.enabledSteps.insert(step) }
                                else { config.enabledSteps.remove(step) }
                            }
                        )) {
                            Label(step.rawValue, systemImage: step.icon)
                        }
                        .tint(.red)
                    }
                }

                Section("Tuỳ chọn chi tiết") {
                    if config.enabledSteps.contains(.massBan) {
                        TextField("Ban role ID (tuỳ chọn)", text: $config.banRoleId)
                            .keyboardType(.numberPad)
                        HStack {
                            Text("Delay ban")
                            StudioSmoothDoubleSlider(value: $config.banDelay, range: 0.0...1.0, step: 0.01, tint: .red)
                            Text("\(String(format: "%.2f", config.banDelay))s").font(.caption.monospacedDigit())
                        }
                    }
                    if config.enabledSteps.contains(.renameGuild) {
                        TextField("Tên server mới", text: $config.newGuildName)
                    }
                    if config.enabledSteps.contains(.createRoles) {
                        TextField("Tên role", text: $config.roleName)
                        Stepper("Số role: \(config.roleCount)", value: $config.roleCount, in: 1...500)
                    }
                    if config.enabledSteps.contains(.createChannels) {
                        TextField("Tên kênh", text: $config.channelName)
                        Stepper("Số kênh: \(config.channelCount)", value: $config.channelCount, in: 1...500)
                        TextField("Nội dung tin nhắn", text: $config.messageContent, axis: .vertical)
                            .lineLimit(3...6)
                        Toggle("Tag @everyone", isOn: $config.tagEveryone).tint(.red)
                    }
                }
            }
            .navigationTitle("\(title): \(guild.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Huỷ") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("BẮT ĐẦU") {
                        if config.enabledSteps.isEmpty { dismiss(); return }
                        onRun()
                    }
                    .bold()
                    .foregroundStyle(.red)
                    .disabled(config.enabledSteps.isEmpty)
                }
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .universalKeyboardDismiss()
    }
}
