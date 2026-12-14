import SwiftUI
import UIKit
import AVFoundation
import PhotosUI
import CoreImage
import Vision

extension SupportSealShards {
    static let views: [UInt8] = [0x4B, 0x91, 0x2F, 0xE4, 0x6A, 0x1D, 0x83, 0xB2]
}

// ==============================================================================
// MARK: - QT SUPPORT APP ENTRY & UNIVERSAL KEYBOARD DISMISS
// ==============================================================================

final class SupportKeyboardObserver: ObservableObject {
    static let shared = SupportKeyboardObserver()
    @Published var isVisible: Bool = false
    @Published var keyboardMinY: CGFloat = UIScreen.main.bounds.height
    @Published var suppressFloatingDismissPill: Bool = false

    private init() {
        let nc = NotificationCenter.default
        nc.addObserver(forName: UIResponder.keyboardWillShowNotification, object: nil, queue: .main) { [weak self] note in
            self?.handleNotification(note, forceHidden: false)
        }
        nc.addObserver(forName: UIResponder.keyboardDidShowNotification, object: nil, queue: .main) { [weak self] note in
            self?.handleNotification(note, forceHidden: false)
        }
        nc.addObserver(forName: UIResponder.keyboardWillChangeFrameNotification, object: nil, queue: .main) { [weak self] note in
            self?.handleNotification(note, forceHidden: false)
        }
        nc.addObserver(forName: UIResponder.keyboardWillHideNotification, object: nil, queue: .main) { [weak self] note in
            self?.handleNotification(note, forceHidden: true)
        }
        nc.addObserver(forName: UIResponder.keyboardDidHideNotification, object: nil, queue: .main) { [weak self] note in
            self?.handleNotification(note, forceHidden: true)
        }
    }

    private func handleNotification(_ note: Notification, forceHidden: Bool) {
        let rawDur = (note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.22
        let animDur = min(0.32, max(0.12, rawDur.isFinite ? rawDur : 0.22))

        if forceHidden {
            let fullH = Self.activeWindowHeight()
            guard isVisible || abs(keyboardMinY - fullH) > 0.5 else { return }
            withAnimation(.easeOut(duration: animDur)) {
                self.isVisible = false
                self.keyboardMinY = fullH
            }
            return
        }

        guard let endRect = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let activeScene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        let keyWindow = activeScene?.windows.first(where: { $0.isKeyWindow }) ?? activeScene?.windows.first
        let windowBounds = keyWindow?.bounds ?? UIScreen.main.bounds
        let frameInWindow = keyWindow?.convert(endRect, from: nil) ?? endRect
        let rawOverlap = max(0, windowBounds.maxY - frameInWindow.minY)
        let vis = rawOverlap > 44 && frameInWindow.height > 44
        let minY = vis ? max(0, frameInWindow.minY) : windowBounds.maxY
        if self.isVisible != vis || abs(self.keyboardMinY - minY) > 0.5 {
            withAnimation(.easeOut(duration: animDur)) {
                self.isVisible = vis
                self.keyboardMinY = minY
            }
        }
    }

    private static func activeWindowHeight() -> CGFloat {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let activeScene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        let keyWindow = activeScene?.windows.first(where: { $0.isKeyWindow }) ?? activeScene?.windows.first
        return keyWindow?.bounds.maxY ?? UIScreen.main.bounds.height
    }

    func bottomOverlap(for viewMaxYInGlobal: CGFloat) -> CGFloat {
        guard isVisible, viewMaxYInGlobal.isFinite, keyboardMinY.isFinite, viewMaxYInGlobal > 100 else {
            return 0
        }
        return max(0, viewMaxYInGlobal - keyboardMinY)
    }

    static func hide(haptic: Bool = true) {
        if haptic {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

struct SupportKeyboardDismissOverlay: ViewModifier {
    @ObservedObject private var kb = SupportKeyboardObserver.shared

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottomTrailing) {
            if kb.isVisible && !kb.suppressFloatingDismissPill {
                Button {
                    SupportKeyboardObserver.hide()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "keyboard.chevron.compact.down")
                            .font(.system(size: 13.5, weight: .bold))
                        Text("Ẩn phím")
                            .font(.system(size: 12, weight: .heavy, design: .rounded))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        LinearGradient(colors: [.teal, .indigo], startPoint: .leading, endPoint: .trailing),
                        in: Capsule()
                    )
                    .shadow(color: .black.opacity(0.28), radius: 8, y: 3)
                }
                .buttonStyle(.plain)
                .padding(.trailing, 14)
                .padding(.bottom, 60)
            }
        }
    }
}

extension View {
    func supportDismissKeyboard() -> some View {
        modifier(SupportKeyboardDismissOverlay())
    }
}

@main
struct QTSupportApp: App {
    @UIApplicationDelegateAdaptor(SupportAppDelegate.self) private var appDelegate
    @StateObject private var store = SupportAgentStore.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            Group {
                switch store.authState {
                case .checking:
                    ZStack {
                        Color(red: 0.04, green: 0.06, blue: 0.12).ignoresSafeArea()
                        VStack(spacing: 14) {
                            ProgressView().scaleEffect(1.3).tint(.cyan)
                            Text("Đang xác thực Key Support với Cloudflare...")
                                .font(.subheadline.bold())
                                .foregroundColor(.white.opacity(0.85))
                        }
                    }
                case .locked(let reason):
                    SupportLoginGateView(initialReason: reason)
                        .environmentObject(store)
                case .authenticated:
                    SupportMainShellView()
                        .environmentObject(store)
                }
            }
            .supportDismissKeyboard()
            .overlay {
                if scenePhase != .active && store.authState == .authenticated {
                    ZStack {
                        Color(red: 0.04, green: 0.06, blue: 0.12)
                            .opacity(0.96)
                            .ignoresSafeArea()
                        VStack(spacing: 12) {
                            Image(systemName: "lock.shield.fill")
                                .font(.system(size: 46))
                                .foregroundColor(.cyan)
                            Text("QT Support • Bảo Mật 5 Lớp")
                                .font(.headline.bold())
                                .foregroundColor(.white)
                            Text("Nội dung được che tự động khi chuyển ứng dụng")
                                .font(.caption)
                                .foregroundColor(.white.opacity(0.7))
                        }
                    }
                    .transition(.opacity)
                }
            }
            .onChange(of: scenePhase) { phase in
                if phase == .active && store.authState == .authenticated {
                    store.verifyOnForegroundResume()
                    Task {
                        await store.loadTickets(showLoading: false)
                    }
                } else if phase == .background && store.authState == .authenticated && store.backgroundSentinelOn {
                    SupportBackgroundSentinel.shared.scheduleNextBGAppRefresh()
                    SupportBackgroundSentinel.shared.ensureAudioAlive()
                }
            }
        }
    }
}

// ==============================================================================
// MARK: - QR DECODER & IMAGE PICKERS FOR QT SUPPORT APP
// ==============================================================================

enum SupportQRScannerHelper {
    static func extractKey(from raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let regex = try? NSRegularExpression(pattern: "\\b[A-Za-z0-9]{2,8}(?:-[A-Za-z0-9]{3,10}){2,6}\\b") {
            let ns = trimmed as NSString
            if let m = regex.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)) {
                return ns.substring(with: m.range).uppercased()
            }
        }
        if trimmed.count >= 6 && trimmed.count <= 64 && !trimmed.contains(" ") {
            return trimmed.uppercased()
        }
        return nil
    }

    static func decodeKey(from image: UIImage) -> String? {
        guard let cg = image.cgImage else { return nil }
        if let det = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]) {
            for case let qr as CIQRCodeFeature in det.features(in: CIImage(cgImage: cg)) {
                if let msg = qr.messageString, let k = extractKey(from: msg) { return k }
            }
        }
        var found: String? = nil
        let req = VNDetectBarcodesRequest { r, _ in
            guard let list = r.results as? [VNBarcodeObservation] else { return }
            for item in list {
                if let p = item.payloadStringValue, let k = extractKey(from: p) {
                    found = k
                    break
                }
            }
        }
        req.symbologies = [.qr]
        try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([req])
        return found
    }
}

struct SupportSingleImagePicker: UIViewControllerRepresentable {
    let onPickImage: (UIImage) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPickImage: onPickImage) }

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var cfg = PHPickerConfiguration()
        cfg.filter = .images
        cfg.selectionLimit = 1
        let vc = PHPickerViewController(configuration: cfg)
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let onPickImage: (UIImage) -> Void
        init(onPickImage: @escaping (UIImage) -> Void) { self.onPickImage = onPickImage }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)
            guard let prov = results.first?.itemProvider, prov.canLoadObject(ofClass: UIImage.self) else { return }
            prov.loadObject(ofClass: UIImage.self) { obj, _ in
                if let img = obj as? UIImage {
                    DispatchQueue.main.async { self.onPickImage(img) }
                }
            }
        }
    }
}

final class SupportCameraQRVC: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onFound: ((String) -> Void)?
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "QT.SupportQR")
    private var preview: AVCaptureVideoPreviewLayer?
    private var delivered = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        AVCaptureDevice.requestAccess(for: .video) { [weak self] ok in
            guard ok, let self = self else { return }
            self.queue.async {
                guard let dev = AVCaptureDevice.default(for: .video),
                      let inp = try? AVCaptureDeviceInput(device: dev) else { return }
                self.session.beginConfiguration()
                if self.session.canAddInput(inp) { self.session.addInput(inp) }
                let out = AVCaptureMetadataOutput()
                if self.session.canAddOutput(out) {
                    self.session.addOutput(out)
                    out.setMetadataObjectsDelegate(self, queue: .main)
                    if out.availableMetadataObjectTypes.contains(.qr) {
                        out.metadataObjectTypes = [.qr]
                    }
                }
                self.session.commitConfiguration()
                DispatchQueue.main.async {
                    let layer = AVCaptureVideoPreviewLayer(session: self.session)
                    layer.videoGravity = .resizeAspectFill
                    layer.frame = self.view.bounds
                    self.view.layer.addSublayer(layer)
                    self.preview = layer
                }
                self.session.startRunning()
            }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview?.frame = view.bounds
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        queue.async { if self.session.isRunning { self.session.stopRunning() } }
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard !delivered else { return }
        for case let m as AVMetadataMachineReadableCodeObject in metadataObjects {
            if let s = m.stringValue, let k = SupportQRScannerHelper.extractKey(from: s) {
                delivered = true
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                onFound?(k)
                break
            }
        }
    }
}

struct SupportCameraQRSheet: UIViewControllerRepresentable {
    let onDetected: (String) -> Void
    func makeUIViewController(context: Context) -> SupportCameraQRVC {
        let vc = SupportCameraQRVC()
        vc.onFound = onDetected
        return vc
    }
    func updateUIViewController(_ uiViewController: SupportCameraQRVC, context: Context) {}
}

// ==============================================================================
// MARK: - SUPPORT LOGIN GATE (YÊU CẦU KEY SUPPORT TẠO TRONG ADMIN)
// ==============================================================================

struct SupportLoginGateView: View {
    @EnvironmentObject private var store: SupportAgentStore
    let initialReason: String?

    private enum LoginModal: String, Identifiable {
        case camQR, photoQR
        var id: String { rawValue }
    }

    @State private var keyInput: String = ""
    @State private var localError: String? = nil
    @State private var modal: LoginModal? = nil

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.03, green: 0.06, blue: 0.14), Color(red: 0.07, green: 0.14, blue: 0.24)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(spacing: 22) {
                    Spacer(minLength: 28)

                    ZStack {
                        RoundedRectangle(cornerRadius: 26, style: .continuous)
                            .fill(LinearGradient(colors: [.cyan, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 84, height: 84)
                            .shadow(color: Color.cyan.opacity(0.45), radius: 18, y: 8)
                        Image(systemName: "headphones.circle.fill")
                            .font(.system(size: 44, weight: .bold))
                            .foregroundColor(.white)
                    }

                    VStack(spacing: 6) {
                        Text("QT SUPPORT CONSOLE")
                            .font(.system(size: 24, weight: .black, design: .rounded))
                            .foregroundColor(.white)
                        Text("Ứng dụng dành riêng cho Đội Ngũ Hỗ Trợ • Báo đơn 24/7")
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.68))
                            .multilineTextAlignment(.center)
                    }

                    VStack(alignment: .leading, spacing: 14) {
                        Text("NHẬP KEY SUPPORT (TẠO TỪ ADMIN)")
                            .font(.system(size: 11, weight: .heavy))
                            .foregroundColor(.cyan)

                        HStack(spacing: 8) {
                            Image(systemName: "key.fill").foregroundColor(.cyan)
                            TextField("SUP-XXXXX-XXXXX-XXXXX", text: $keyInput)
                                .textInputAutocapitalization(.characters)
                                .autocorrectionDisabled()
                                .font(.system(.body, design: .monospaced))
                                .foregroundColor(.white)
                            if !keyInput.isEmpty {
                                Button { keyInput = "" } label: {
                                    Image(systemName: "xmark.circle.fill").foregroundColor(.white.opacity(0.5))
                                }
                            } else {
                                Button {
                                    if let p = UIPasteboard.general.string {
                                        keyInput = p.trimmingCharacters(in: .whitespacesAndNewlines)
                                    }
                                } label: {
                                    Text("Dán")
                                        .font(.caption.bold())
                                        .foregroundColor(.cyan)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(Color.cyan.opacity(0.2), in: Capsule())
                                }
                            }
                        }
                        .padding(14)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                        HStack(spacing: 10) {
                            Button {
                                SupportKeyboardObserver.hide()
                                modal = .camQR
                            } label: {
                                Label("Quét Cam QR", systemImage: "qrcode.viewfinder")
                                    .font(.system(size: 13, weight: .bold, design: .rounded))
                                    .foregroundColor(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 11)
                                    .background(Color.cyan.opacity(0.24), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }

                            Button {
                                SupportKeyboardObserver.hide()
                                modal = .photoQR
                            } label: {
                                Label("Chọn Ảnh QR", systemImage: "photo.on.rectangle")
                                    .font(.system(size: 13, weight: .bold, design: .rounded))
                                    .foregroundColor(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 11)
                                    .background(Color.indigo.opacity(0.28), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                        }

                        if let err = localError ?? initialReason, !err.isEmpty {
                            Text("⚠️ \(err)")
                                .font(.caption.bold())
                                .foregroundColor(.red)
                                .frame(maxWidth: .infinity, alignment: .center)
                        }

                        Button {
                            SupportKeyboardObserver.hide()
                            localError = nil
                            Task { await store.validateOrActivate(key: keyInput) }
                        } label: {
                            HStack(spacing: 8) {
                                if store.isAuthenticating { ProgressView().tint(.white) }
                                Image(systemName: "checkmark.shield.fill")
                                Text(store.isAuthenticating ? "ĐANG XÁC THỰC..." : "ĐĂNG NHẬP ĐỘI SUPPORT")
                                    .font(.system(size: 15, weight: .heavy, design: .rounded))
                            }
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 15)
                            .background(
                                LinearGradient(colors: [.cyan, .indigo], startPoint: .leading, endPoint: .trailing),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                            )
                        }
                        .disabled(keyInput.trimmingCharacters(in: .whitespaces).isEmpty || store.isAuthenticating)
                    }
                    .padding(18)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .padding(.horizontal, 20)
                }
                .padding(.bottom, 40)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .onAppear {
            if keyInput.isEmpty && !store.supportKey.isEmpty {
                keyInput = store.supportKey
            }
        }
        .sheet(item: $modal) { m in
            switch m {
            case .camQR:
                NavigationStack {
                    SupportCameraQRSheet { code in
                        modal = nil
                        keyInput = code
                        Task {
                            try? await Task.sleep(nanoseconds: 350_000_000)
                            await store.validateOrActivate(key: code)
                        }
                    }
                    .ignoresSafeArea()
                    .navigationTitle("Quét QR Key Support")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Đóng") { modal = nil } }
                    }
                }
            case .photoQR:
                SupportSingleImagePicker { img in
                    if let decoded = SupportQRScannerHelper.decodeKey(from: img) {
                        keyInput = decoded
                        Task { await store.validateOrActivate(key: decoded) }
                    } else {
                        localError = "Không tìm thấy mã QR hợp lệ trong ảnh đã chọn."
                    }
                }
            }
        }
    }
}

// ==============================================================================
// MARK: - MAIN 3-TAB SHELL FOR SUPPORT TEAM APP
// ==============================================================================

struct SupportMainShellView: View {
    @EnvironmentObject private var store: SupportAgentStore
    @State private var selectedTab: Int = 0

    var body: some View {
        ZStack {
            if let room = store.selectedTicket {
                SupportAgentChatRoomView(ticket: room)
                    .transition(.move(edge: .trailing))
            } else {
                TabView(selection: $selectedTab) {
                    SupportTicketsQueueTab()
                        .tabItem {
                            Label("Đơn Hỗ Trợ", systemImage: "tray.full.fill")
                        }
                        .badge(store.waitingCount + store.unreadTicketsCount)
                        .tag(0)

                    SupportKeyLookupTab()
                        .tabItem {
                            Label("Check Key Khách", systemImage: "key.viewfinder")
                        }
                        .tag(1)

                    SupportCreateUserKeyTab()
                        .tabItem {
                            Label("Key Của Tôi", systemImage: store.permissions.canCreateKeys ? "key.fill" : "folder.fill")
                        }
                        .tag(2)

                    SupportProfileAndSentinelTab()
                        .tabItem {
                            Label("Trực 24/7", systemImage: "bell.badge.fill")
                        }
                        .tag(3)
                }
                .tint(.cyan)
            }
        }
    }
}

// ==============================================================================
// MARK: - TAB 1: DANH SÁCH ĐƠN HỖ TRỢ (NHẬN ĐƠN & VÀO HỖ TRỢ)
// ==============================================================================

struct SupportTicketsQueueTab: View {
    @EnvironmentObject private var store: SupportAgentStore

    private let filters: [(id: String, label: String)] = [
        ("all", "Tất cả"),
        ("waiting", "🆘 Chờ nhận"),
        ("active", "🟢 Đang hỗ trợ"),
        ("closed", "🔒 Đã đóng")
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    queueStatTile(title: "CHỜ NHẬN", value: "\(store.waitingCount)", color: .orange)
                    queueStatTile(title: "TIN MỚI", value: "\(store.unreadTicketsCount)", color: .red)
                    queueStatTile(title: "TRỰC 24/7", value: store.backgroundSentinelOn ? "BẬT" : "TẮT", color: store.backgroundSentinelOn ? .green : .gray)
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(filters, id: \.id) { f in
                            let sel = (store.statusFilter == f.id)
                            Button {
                                store.statusFilter = f.id
                                Task { await store.loadTickets(showLoading: true) }
                            } label: {
                                Text(f.label)
                                    .font(.system(size: 12.5, weight: .bold, design: .rounded))
                                    .padding(.horizontal, 13)
                                    .padding(.vertical, 8)
                                    .background(sel ? Color.cyan : Color(UIColor.secondarySystemGroupedBackground), in: Capsule())
                                    .foregroundColor(sel ? .white : .primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }

                if store.isLoadingTickets && store.tickets.isEmpty {
                    Spacer()
                    ProgressView("Đang tải danh sách đơn hỗ trợ...")
                    Spacer()
                } else if store.tickets.isEmpty {
                    Spacer()
                    VStack(spacing: 10) {
                        Image(systemName: "tray")
                            .font(.system(size: 38))
                            .foregroundStyle(.secondary)
                        Text("Chưa có đơn hỗ trợ nào ở mục này")
                            .font(.headline)
                        Text("Khi khách gửi yêu cầu mới, điện thoại của bạn sẽ tự động đổ chuông thông báo ngay cả khi đóng màn hình.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                    }
                    Spacer()
                } else {
                    ScrollView(showsIndicators: false) {
                        LazyVStack(spacing: 10) {
                            ForEach(store.tickets) { tk in
                                ticketRowCard(tk)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 24)
                    }
                    .refreshable {
                        await store.loadTickets(showLoading: false)
                    }
                }
            }
            .background(Color(UIColor.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("🎧 Đội Support • \(store.effectiveAgentName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task { await store.loadTickets(showLoading: true) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
        }
    }

    private func queueStatTile(title: String, value: String, color: Color) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 18, weight: .black, design: .rounded))
                .foregroundColor(color)
            Text(title)
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 9)
        .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    }

    private func ticketRowCard(_ tk: AgentTicketSummaryDTO) -> some View {
        let isWaiting = (tk.status == "waiting")
        let isActive = (tk.status == "active")
        let badgeColor: Color = isWaiting ? .orange : (isActive ? .green : .secondary)
        let badgeText = isWaiting
            ? "🆘 CHỜ SUPPORT NHẬN"
            : (isActive ? "🟢 \(tk.assigned_agent_name ?? "ĐANG HỖ TRỢ")" : "🔒 ĐÓNG BỞI \(tk.closed_by_name ?? "SUPPORT")")

        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(tk.user_label ?? tk.user_key ?? "Khách hàng")
                    .font(.system(size: 14.5, weight: .bold, design: .rounded))
                    .lineLimit(1)
                Spacer()
                if let unread = tk.unread_agent, unread > 0 && tk.status != "closed" {
                    Text("\(unread) mới")
                        .font(.system(size: 10, weight: .black))
                        .foregroundColor(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Color.red, in: Capsule())
                }
                Text(badgeText)
                    .font(.system(size: 9.5, weight: .black, design: .rounded))
                    .foregroundColor(badgeColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(badgeColor.opacity(0.14), in: Capsule())
            }

            Text(tk.subject ?? "Yêu cầu hỗ trợ")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(.cyan)

            if let prev = tk.last_msg_preview, !prev.isEmpty {
                Text(prev)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            HStack {
                Text("Key: \(tk.user_key ?? "-")")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(SupportAgentStore.fmtTimeShort(tk.updated_at ?? tk.created_at))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                if tk.status != "closed" {
                    Button {
                        Task { await store.joinAndOpenTicket(tk) }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: isWaiting ? "person.badge.plus" : "bubble.left.and.bubble.right.fill")
                            Text(isWaiting ? "Nhận Đơn & Vào Hỗ Trợ" : "Vào Phòng Chat")
                        }
                        .font(.system(size: 12.5, weight: .heavy, design: .rounded))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(
                            LinearGradient(
                                colors: isWaiting ? [.orange, .red] : [.cyan, .indigo],
                                startPoint: .leading,
                                endPoint: .trailing
                            ),
                            in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        Task { await store.openTicketById(tk.ticket_id) }
                    } label: {
                        Text("Xem Lịch Sử Đoạn Chat")
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .foregroundColor(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(13)
        .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(isWaiting ? Color.orange.opacity(0.45) : Color.primary.opacity(0.06), lineWidth: isWaiting ? 1.5 : 1)
        )
    }
}

// ==============================================================================
// MARK: - PHÒNG CHAT ĐỘI SUPPORT (CÓ CHECK KEY KHÁCH + ĐÓNG CHAT ĐỘC QUYỀN!)
// ==============================================================================

struct SupportAgentChatRoomView: View {
    @EnvironmentObject private var store: SupportAgentStore
    @ObservedObject private var kb = SupportKeyboardObserver.shared
    let ticket: AgentTicketSummaryDTO

    private enum RoomModal: Identifiable {
        case pickPhoto
        case customerKeySheet
        case closeConfirmSheet
        case viewImage(String)

        var id: String {
            switch self {
            case .pickPhoto: return "photo"
            case .customerKeySheet: return "keySheet"
            case .closeConfirmSheet: return "closeSheet"
            case .viewImage(let u): return "img_\(u)"
            }
        }
    }

    @State private var modal: RoomModal? = nil
    @State private var draft: String = ""
    @State private var attachedPhoto: UIImage? = nil
    @State private var replyingTo: AgentMessageDTO? = nil
    @State private var reactingMsgId: String? = nil
    @State private var showEmojiDrawer: Bool = false
    @State private var selectedPackId: String = "smileys"
    @State private var closeReasonInput: String = ""

    var body: some View {
        GeometryReader { geo in
            let kbOverlap = kb.bottomOverlap(for: geo.frame(in: .global).maxY)
            VStack(spacing: 0) {
                roomTopBar

                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        LazyVStack(spacing: 10) {
                            ForEach(store.activeMessages) { msg in
                                AgentChatBubbleView(
                                    msg: msg,
                                    isMe: msg.sender_role == "agent",
                                    quickReactions: store.quickReactions,
                                    showReactBar: reactingMsgId == msg.msg_id,
                                    onToggleReactBar: {
                                        withAnimation(.easeInOut(duration: 0.15)) {
                                            reactingMsgId = (reactingMsgId == msg.msg_id) ? nil : msg.msg_id
                                        }
                                    },
                                    onSelectReaction: { em in
                                        reactingMsgId = nil
                                        Task { await store.toggleReaction(msgId: msg.msg_id, emoji: em) }
                                    },
                                    onReply: { replyingTo = msg },
                                    onTapImage: { u in modal = .viewImage(u) }
                                )
                                .id(msg.msg_id)
                            }

                            if store.peerTyping {
                                AgentTypingWaveRow(name: store.peerTypingName)
                                    .id("agent_peer_typing")
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: store.activeMessages.count) { _ in
                        if let last = store.activeMessages.last?.msg_id {
                            withAnimation(.easeOut(duration: 0.2)) {
                                proxy.scrollTo(last, anchor: .bottom)
                            }
                        }
                    }
                    .onChange(of: store.peerTyping) { typing in
                        if typing {
                            withAnimation(.easeOut(duration: 0.2)) {
                                proxy.scrollTo("agent_peer_typing", anchor: .bottom)
                            }
                        }
                    }
                    .onChange(of: kb.isVisible) { vis in
                        if vis, let last = store.activeMessages.last?.msg_id {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                                withAnimation(.easeOut(duration: 0.2)) {
                                    proxy.scrollTo(last, anchor: .bottom)
                                }
                            }
                        }
                    }
                }

                if (store.selectedTicket?.status ?? ticket.status) == "closed" {
                    HStack(spacing: 8) {
                        Image(systemName: "lock.fill").foregroundColor(.orange)
                        Text("Đoạn chat đã được đóng bởi \(store.selectedTicket?.closed_by_name ?? "Support").")
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(14)
                    .background(Color(UIColor.secondarySystemGroupedBackground))
                } else {
                    agentComposerBar
                        .padding(.bottom, kb.isVisible ? (kbOverlap + 4) : 0)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background(Color(UIColor.systemGroupedBackground).ignoresSafeArea())
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .onAppear { kb.suppressFloatingDismissPill = true }
        .onDisappear { kb.suppressFloatingDismissPill = false }
        .onChange(of: kb.isVisible) { vis in
            if vis && showEmojiDrawer {
                showEmojiDrawer = false
            }
        }
        .sheet(item: $modal) { item in
            switch item {
            case .pickPhoto:
                SupportSingleImagePicker { img in attachedPhoto = img }
            case .customerKeySheet:
                NavigationStack {
                    ScrollView {
                        VStack(spacing: 14) {
                            if let info = store.activeTicketCustomerKeyInfo {
                                CustomerKeyDiagnosticCardView(
                                    info: info,
                                    activeTicketId: (store.selectedTicket ?? ticket).ticket_id
                                )
                            } else {
                                ProgressView("Đang tải thông tin Key của khách...")
                                    .padding(30)
                            }
                        }
                        .padding(16)
                    }
                    .navigationTitle("Thông Tin Key Khách")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Đóng") { modal = nil } }
                    }
                }
            case .closeConfirmSheet:
                NavigationStack {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Chỉ Đội Support mới có quyền đóng đoạn chat này. Sau khi đóng, khách hàng sẽ nhận thông báo phiên hỗ trợ kết thúc kèm tên của bạn (\(store.effectiveAgentName)).")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)

                        TextField("Ghi chú đóng đơn (tùy chọn, VD: Đã xử lý xong)", text: $closeReasonInput)
                            .padding(12)
                            .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                        Button(role: .destructive) {
                            let note = closeReasonInput
                            modal = nil
                            Task {
                                _ = await store.closeActiveTicket(reason: note)
                                closeReasonInput = ""
                            }
                        } label: {
                            HStack {
                                Image(systemName: "lock.fill")
                                Text("XÁC NHẬN ĐÓNG ĐOẠN CHAT SUPPORT")
                                    .font(.system(size: 14, weight: .heavy, design: .rounded))
                            }
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Color.red, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        }

                        Spacer()
                    }
                    .padding(18)
                    .navigationTitle("Đóng Phiên Hỗ Trợ")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Huỷ") { modal = nil } }
                    }
                }
                .supportDismissKeyboard()
            case .viewImage(let urlStr):
                NavigationStack {
                    ZStack {
                        Color.black.ignoresSafeArea()
                        if let u = URL(string: urlStr) {
                            AsyncImage(url: u) { phase in
                                if case .success(let img) = phase {
                                    img.resizable().scaledToFit().padding(8)
                                } else {
                                    ProgressView().tint(.white)
                                }
                            }
                        }
                    }
                    .navigationTitle("Ảnh Đính Kèm")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Đóng") { modal = nil } }
                    }
                }
            }
        }
    }

    private var roomTopBar: some View {
        let cur = store.selectedTicket ?? ticket
        return HStack(spacing: 10) {
            Button {
                SupportKeyboardObserver.hide()
                store.exitRoomView()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.cyan)
                    .frame(width: 36, height: 36)
                    .background(Color.cyan.opacity(0.14), in: Circle())
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 2) {
                Text(cur.user_label ?? cur.user_key ?? "Khách hàng")
                    .font(.system(size: 14.5, weight: .bold, design: .rounded))
                    .lineLimit(1)
                Text("\(cur.subject ?? "Hỗ trợ") • \(cur.ticket_id)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if kb.isVisible {
                Button {
                    SupportKeyboardObserver.hide()
                } label: {
                    Image(systemName: "keyboard.chevron.compact.down")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(LinearGradient(colors: [.teal, .indigo], startPoint: .leading, endPoint: .trailing), in: Capsule())
                }
                .buttonStyle(.plain)
            }

            Button {
                modal = .customerKeySheet
                if let k = cur.user_key {
                    Task {
                        await store.inspectUserKey(k)
                        if let detailed = store.inspectedCustomerKey {
                            store.activeTicketCustomerKeyInfo = detailed
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "key.viewfinder")
                    Text("Key")
                }
                .font(.caption.bold())
                .foregroundColor(.cyan)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.cyan.opacity(0.14), in: Capsule())
            }
            .buttonStyle(.plain)

            if cur.status != "closed" {
                Button {
                    modal = .closeConfirmSheet
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "lock.fill")
                        Text("Đóng")
                    }
                    .font(.caption.bold())
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.red, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color(UIColor.secondarySystemGroupedBackground))
    }

    private var agentComposerBar: some View {
        VStack(spacing: 6) {
            if let rep = replyingTo {
                HStack(spacing: 8) {
                    Rectangle().fill(Color.cyan).frame(width: 3, height: 26)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Trả lời \(rep.sender_name ?? "Khách")")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(.cyan)
                        Text((rep.content?.isEmpty == false) ? rep.content! : "📷 Hình ảnh")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button { replyingTo = nil } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.horizontal, 12)
            }

            if let img = attachedPhoto {
                HStack(spacing: 10) {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 46, height: 46)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    Text("Ảnh đính kèm sẵn sàng gửi")
                        .font(.caption.bold())
                    Spacer()
                    Button { attachedPhoto = nil } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                }
                .padding(8)
                .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.horizontal, 12)
            }

            if let err = store.chatError {
                Text("⚠️ \(err)").font(.caption2.bold()).foregroundColor(.red)
            }

            HStack(alignment: .bottom, spacing: 8) {
                Button { modal = .pickPhoto } label: {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(.cyan)
                        .frame(width: 38, height: 38)
                        .background(Color.cyan.opacity(0.14), in: Circle())
                }
                .buttonStyle(.plain)

                Button {
                    if !showEmojiDrawer && kb.isVisible {
                        SupportKeyboardObserver.hide(haptic: false)
                    }
                    withAnimation(.easeInOut(duration: 0.18)) { showEmojiDrawer.toggle() }
                } label: {
                    Image(systemName: showEmojiDrawer ? "keyboard" : "face.smiling.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(.orange)
                        .frame(width: 38, height: 38)
                        .background(Color.orange.opacity(0.14), in: Circle())
                }
                .buttonStyle(.plain)

                TextField("Nhập phản hồi hỗ trợ...", text: $draft, axis: .vertical)
                    .lineLimit(1...4)
                    .font(.system(size: 14))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .onChange(of: draft) { val in
                        store.notifyTyping(isTyping: !val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                let canSend = (!draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || attachedPhoto != nil) && !store.isSendingMsg
                Button {
                    let txt = draft
                    let img = attachedPhoto
                    let rep = replyingTo
                    draft = ""
                    attachedPhoto = nil
                    replyingTo = nil
                    Task {
                        let ok = await store.sendAgentMessage(content: txt, image: img, replyTo: rep)
                        if !ok && draft.isEmpty {
                            draft = txt
                            attachedPhoto = img
                        }
                    }
                } label: {
                    ZStack {
                        Circle()
                            .fill(canSend ? Color.cyan : Color.gray.opacity(0.35))
                            .frame(width: 38, height: 38)
                        if store.isSendingMsg || store.isUploadingPhoto {
                            ProgressView().scaleEffect(0.75).tint(.white)
                        } else {
                            Image(systemName: "paperplane.fill")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundColor(.white)
                        }
                    }
                }
                .disabled(!canSend)
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color(UIColor.secondarySystemGroupedBackground))

            if showEmojiDrawer {
                AgentEmojiDrawerView(
                    packs: store.emojiPacks,
                    selectedPackId: $selectedPackId,
                    onSelect: { em in
                        draft += em
                        store.notifyTyping(isTyping: true)
                    }
                )
            }
        }
    }
}

struct AgentChatBubbleView: View {
    let msg: AgentMessageDTO
    let isMe: Bool
    let quickReactions: [String]
    let showReactBar: Bool
    let onToggleReactBar: () -> Void
    let onSelectReaction: (String) -> Void
    let onReply: () -> Void
    let onTapImage: (String) -> Void

    var body: some View {
        if msg.sender_role == "system" {
            let tint: Color = msg.msg_type == "event_join" ? .green : (msg.msg_type == "event_close" ? .orange : .indigo)
            HStack {
                Spacer()
                Text(msg.content ?? "")
                    .font(.system(size: 11.5, weight: .bold, design: .rounded))
                    .multilineTextAlignment(.center)
                    .foregroundColor(tint)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(tint.opacity(0.14), in: Capsule())
                Spacer()
            }
        } else {
            VStack(alignment: isMe ? .trailing : .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(msg.sender_name ?? (isMe ? "Support" : "Khách"))
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(.secondary)
                    Text(SupportAgentStore.fmtTimeShort(msg.created_at))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary.opacity(0.75))
                }

                if showReactBar {
                    HStack(spacing: 6) {
                        ForEach(quickReactions, id: \.self) { em in
                            Button { onSelectReaction(em) } label: {
                                Text(em).font(.system(size: 20))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                }

                HStack(alignment: .bottom, spacing: 6) {
                    if isMe {
                        Spacer(minLength: 36)
                        actionBtns
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        if let rp = msg.reply_preview, !rp.isEmpty {
                            HStack(spacing: 6) {
                                Rectangle()
                                    .fill(isMe ? Color.white.opacity(0.85) : Color.cyan)
                                    .frame(width: 2.5, height: 24)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(msg.reply_sender ?? "Trả lời")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundColor(isMe ? .white : .cyan)
                                    Text(rp)
                                        .font(.system(size: 10.5))
                                        .foregroundColor(isMe ? .white.opacity(0.85) : .secondary)
                                        .lineLimit(1)
                                }
                            }
                            .padding(7)
                            .background((isMe ? Color.black.opacity(0.16) : Color.primary.opacity(0.06)), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }

                        if let imgStr = msg.image_url, !imgStr.isEmpty, let u = URL(string: imgStr) {
                            Button { onTapImage(imgStr) } label: {
                                AsyncImage(url: u) { phase in
                                    switch phase {
                                    case .success(let image):
                                        image.resizable()
                                            .scaledToFill()
                                            .frame(maxWidth: 220, maxHeight: 220)
                                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    case .failure:
                                        Label("Lỗi tải ảnh", systemImage: "photo").font(.caption).padding(8)
                                    default:
                                        ProgressView().frame(width: 130, height: 90)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }

                        if let txt = msg.content, !txt.isEmpty {
                            Text(txt)
                                .font(.system(size: 14.5))
                                .foregroundColor(isMe ? .white : .primary)
                        }
                    }
                    .padding(.horizontal, 13)
                    .padding(.vertical, 9)
                    .background(
                        isMe
                            ? AnyShapeStyle(LinearGradient(colors: [.cyan, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing))
                            : AnyShapeStyle(Color(UIColor.secondarySystemGroupedBackground)),
                        in: RoundedRectangle(cornerRadius: 17, style: .continuous)
                    )
                    .contextMenu {
                        Button { onReply() } label: { Label("Trả lời", systemImage: "arrowshape.turn.up.left") }
                        Button { onToggleReactBar() } label: { Label("Thả cảm xúc", systemImage: "face.smiling") }
                        if let t = msg.content, !t.isEmpty {
                            Button { UIPasteboard.general.string = t } label: { Label("Copy nội dung", systemImage: "doc.on.doc") }
                        }
                    }

                    if !isMe {
                        actionBtns
                        Spacer(minLength: 36)
                    }
                }

                if let reactions = msg.reactions, !reactions.isEmpty {
                    HStack(spacing: 5) {
                        ForEach(reactions.keys.sorted(), id: \.self) { em in
                            let arr = reactions[em] ?? []
                            if !arr.isEmpty {
                                Button { onSelectReaction(em) } label: {
                                    HStack(spacing: 3) {
                                        Text(em).font(.system(size: 12))
                                        Text("\(arr.count)").font(.system(size: 10.5, weight: .bold))
                                    }
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Color(UIColor.secondarySystemGroupedBackground), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
    }

    private var actionBtns: some View {
        HStack(spacing: 4) {
            Button(action: onReply) {
                Image(systemName: "arrowshape.turn.up.left.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .background(Color.primary.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)

            Button(action: onToggleReactBar) {
                Image(systemName: "face.smiling")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .background(Color.primary.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)
        }
    }
}

struct AgentTypingWaveRow: View {
    let name: String
    @State private var step = 0
    private let timer = Timer.publish(every: 0.36, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { i in
                    Circle()
                        .fill(Color.cyan)
                        .frame(width: 6, height: 6)
                        .scaleEffect(step == i ? 1.25 : 0.75)
                        .animation(.easeInOut(duration: 0.28), value: step)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color(UIColor.secondarySystemGroupedBackground), in: Capsule())

            Text("\(name) đang nhập tin nhắn...")
                .font(.caption.bold())
                .foregroundStyle(.secondary)
            Spacer()
        }
        .onReceive(timer) { _ in step = (step + 1) % 3 }
    }
}

struct AgentEmojiDrawerView: View {
    let packs: [AgentEmojiPackDTO]
    @Binding var selectedPackId: String
    let onSelect: (String) -> Void

    private var fallback: [AgentEmojiPackDTO] {
        [AgentEmojiPackDTO(id: "smileys", title: "Emoji", icon: "face.smiling.fill", emojis: ["😀","😂","🤣","😊","😍","😎","👍","🙏","❤️","🔥","🎉","✅","🔑","🎧","📱","⚡"])]
    }
    private var list: [AgentEmojiPackDTO] { packs.isEmpty ? fallback : packs }
    private var current: AgentEmojiPackDTO { list.first(where: { $0.id == selectedPackId }) ?? list[0] }

    var body: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(list) { p in
                        let sel = (p.id == current.id)
                        Button { selectedPackId = p.id } label: {
                            Text(p.title)
                                .font(.system(size: 11.5, weight: .bold, design: .rounded))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(sel ? Color.cyan : Color(UIColor.tertiarySystemGroupedBackground), in: Capsule())
                                .foregroundColor(sel ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
            }

            ScrollView(showsIndicators: false) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 8), spacing: 8) {
                    ForEach(current.emojis, id: \.self) { em in
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            onSelect(em)
                        } label: {
                            Text(em).font(.system(size: 24))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
            }
            .frame(height: 150)
        }
        .padding(.vertical, 8)
        .background(Color(UIColor.secondarySystemGroupedBackground))
    }
}

// ==============================================================================
// MARK: - TAB 2: TRA CỨU THÔNG TIN KEY, THỜI GIAN DÙNG & TRẠNG THÁI KEY KHÁCH
// ==============================================================================

struct SupportKeyLookupTab: View {
    @EnvironmentObject private var store: SupportAgentStore

    private enum LookupModal: String, Identifiable {
        case camQR, photoQR
        var id: String { rawValue }
    }

    @State private var queryKey: String = ""
    @State private var modal: LookupModal? = nil

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("NHẬP HOẶC QUÉT QR KEY NGƯỜI DÙNG")
                            .font(.system(size: 11, weight: .heavy))
                            .foregroundStyle(.secondary)

                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                            TextField("QT-XXXXX-XXXXX-XXXXX", text: $queryKey)
                                .textInputAutocapitalization(.characters)
                                .autocorrectionDisabled()
                                .font(.system(.subheadline, design: .monospaced))
                            if !queryKey.isEmpty {
                                Button { queryKey = "" } label: {
                                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                                }
                            } else {
                                Button {
                                    if let p = UIPasteboard.general.string {
                                        queryKey = p.trimmingCharacters(in: .whitespacesAndNewlines)
                                    }
                                } label: {
                                    Text("Dán")
                                        .font(.caption.bold())
                                        .foregroundColor(.cyan)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .background(Color.cyan.opacity(0.14), in: Capsule())
                                }
                            }
                        }
                        .padding(12)
                        .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                        HStack(spacing: 8) {
                            Button { modal = .camQR } label: {
                                Label("Quét Cam QR", systemImage: "qrcode.viewfinder")
                                    .font(.caption.bold())
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(Color.cyan.opacity(0.14), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                                    .foregroundColor(.cyan)
                            }
                            .buttonStyle(.plain)

                            Button { modal = .photoQR } label: {
                                Label("Ảnh QR", systemImage: "photo")
                                    .font(.caption.bold())
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(Color.indigo.opacity(0.14), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                                    .foregroundColor(.indigo)
                            }
                            .buttonStyle(.plain)
                        }

                        Button {
                            SupportKeyboardObserver.hide()
                            Task { await store.inspectUserKey(queryKey) }
                        } label: {
                            HStack(spacing: 8) {
                                if store.isInspectingKey { ProgressView().tint(.white) }
                                Image(systemName: "key.viewfinder")
                                Text("KIỂM TRA THÔNG TIN & THỜI GIAN KEY")
                                    .font(.system(size: 13.5, weight: .heavy, design: .rounded))
                            }
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(
                                LinearGradient(colors: [.cyan, .indigo], startPoint: .leading, endPoint: .trailing),
                                in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                            )
                        }
                        .disabled(queryKey.trimmingCharacters(in: .whitespaces).isEmpty || store.isInspectingKey)

                        if let err = store.inspectKeyError {
                            Text("⚠️ \(err)")
                                .font(.caption.bold())
                                .foregroundColor(.red)
                        }
                    }
                    .padding(16)
                    .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                    if let info = store.inspectedCustomerKey {
                        CustomerKeyDiagnosticCardView(info: info)
                    }
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(UIColor.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("🔍 Tra Cứu Key Khách")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $modal) { m in
                switch m {
                case .camQR:
                    NavigationStack {
                        SupportCameraQRSheet { k in
                            modal = nil
                            queryKey = k
                            Task { await store.inspectUserKey(k) }
                        }
                        .ignoresSafeArea()
                        .navigationTitle("Quét QR Key Khách")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Đóng") { modal = nil } }
                        }
                    }
                case .photoQR:
                    SupportSingleImagePicker { img in
                        if let k = SupportQRScannerHelper.decodeKey(from: img) {
                            queryKey = k
                            Task { await store.inspectUserKey(k) }
                        } else {
                            store.inspectKeyError = "Không đọc được mã QR từ ảnh đã chọn."
                        }
                    }
                }
            }
        }
    }
}

struct CustomerKeyDiagnosticCardView: View {
    @EnvironmentObject private var store: SupportAgentStore
    let info: CustomerKeyDiagnosticDTO
    var activeTicketId: String? = nil

    @State private var showFeatureEditor: Bool = false
    @State private var editIsFull: Bool = true
    @State private var editSelectedIds: Set<String> = []

    private func loadEditorFromInfo() {
        let af = info.allowed_features ?? ["all"]
        if af.isEmpty || af.contains("all") {
            editIsFull = true
            editSelectedIds = Set(store.featureCatalog.map { $0.id })
        } else {
            editIsFull = false
            editSelectedIds = Set(af)
        }
    }

    var body: some View {
        let isOk = (info.status_code == "active")
        let statusColor: Color = isOk ? .green : (info.status_code == "waiting_activation" ? .cyan : .red)

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(info.key ?? "---")
                    .font(.system(size: 15, weight: .black, design: .monospaced))
                Spacer()
                Text(info.status_label ?? "Không xác định")
                    .font(.system(size: 10.5, weight: .black, design: .rounded))
                    .foregroundColor(statusColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(statusColor.opacity(0.15), in: Capsule())
            }

            HStack(spacing: 10) {
                diagMetric(title: "THỜI GIAN ĐÃ DÙNG", value: SupportAgentStore.fmtDuration(info.used_ms), color: .indigo)
                diagMetric(title: "THỜI GIAN CÒN LẠI", value: SupportAgentStore.fmtDuration(info.remaining_ms), color: .green)
            }

            // Quyền chức năng đang mở trên Key của khách
            VStack(alignment: .leading, spacing: 6) {
                Text("CHỨC NĂNG ĐANG ĐƯỢC MỞ TRÊN KEY NÀY")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.secondary)
                Text(info.allowed_features_label ?? "🌟 Full Tất Cả Chức Năng")
                    .font(.system(size: 13, weight: .heavy, design: .rounded))
                    .foregroundColor(.cyan)

                if let strikes = info.violation_strikes, strikes > 0 {
                    Text("🚨 Cảnh báo vượt quyền / thử mở tính năng khóa: \(strikes) lần")
                        .font(.caption2.bold())
                        .foregroundColor(.orange)
                }
                if let reason = info.lock_reason, !reason.isEmpty {
                    Text("🔒 Lý do khóa: \(reason)")
                        .font(.caption2.bold())
                        .foregroundColor(.red)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(Color.cyan.opacity(0.09), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            // Bộ nút mở khóa chức năng cho khách (khi Key Support có quyền can_unlock_features)
            if let targetKey = info.key, !targetKey.isEmpty {
                if store.permissions.canUnlockFeatures {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            if !showFeatureEditor { loadEditorFromInfo() }
                            showFeatureEditor.toggle()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: showFeatureEditor ? "chevron.up.circle.fill" : "lock.open.fill")
                            Text(showFeatureEditor ? "Thu Gọn Bảng Chỉnh Chức Năng" : "🔓 Mở Khóa / Sửa Chức Năng Cho Key Này")
                                .font(.system(size: 12.5, weight: .heavy, design: .rounded))
                        }
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(
                            LinearGradient(colors: [.teal, .indigo], startPoint: .leading, endPoint: .trailing),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)

                    if showFeatureEditor {
                        VStack(alignment: .leading, spacing: 9) {
                            Toggle(isOn: $editIsFull) {
                                Text("🌟 Mở Full Tất Cả Chức Năng")
                                    .font(.system(size: 13, weight: .bold, design: .rounded))
                            }
                            .tint(.green)

                            if !editIsFull {
                                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                                    ForEach(store.featureCatalog) { feat in
                                        let isOn = editSelectedIds.contains(feat.id)
                                        Button {
                                            if isOn { editSelectedIds.remove(feat.id) }
                                            else { editSelectedIds.insert(feat.id) }
                                        } label: {
                                            HStack(spacing: 6) {
                                                Image(systemName: isOn ? "checkmark.square.fill" : "square")
                                                    .foregroundColor(isOn ? .green : .secondary)
                                                Text(feat.short_label ?? feat.label)
                                                    .font(.system(size: 12, weight: .bold, design: .rounded))
                                                    .foregroundStyle(.primary)
                                                    .lineLimit(1)
                                                Spacer(minLength: 0)
                                            }
                                            .padding(.horizontal, 9)
                                            .padding(.vertical, 8)
                                            .background((isOn ? Color.green.opacity(0.14) : Color(UIColor.tertiarySystemGroupedBackground)), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }

                            Button {
                                let payload = editIsFull ? ["all"] : Array(editSelectedIds).sorted()
                                guard editIsFull || !payload.isEmpty else {
                                    store.featureActionMessage = "Vui lòng chọn ít nhất 1 chức năng."
                                    return
                                }
                                Task {
                                    let ok = await store.updateCustomerKeyFeatures(
                                        targetKey: targetKey,
                                        allowedFeatures: payload,
                                        ticketId: activeTicketId
                                    )
                                    if ok { showFeatureEditor = false }
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    if store.isUpdatingFeatures { ProgressView().tint(.white).scaleEffect(0.8) }
                                    Image(systemName: "checkmark.seal.fill")
                                    Text(store.isUpdatingFeatures ? "ĐANG CẬP NHẬT..." : "XÁC NHẬN MỞ KHÓA CHỨC NĂNG")
                                        .font(.system(size: 12.5, weight: .black, design: .rounded))
                                }
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .background(Color.green, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                            }
                            .disabled(store.isUpdatingFeatures)
                            .buttonStyle(.plain)
                        }
                        .padding(11)
                        .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    }
                } else {
                    Text("🔒 Key Support của bạn chưa có quyền Mở Khóa Chức Năng cho khách.")
                        .font(.caption2.bold())
                        .foregroundStyle(.secondary)
                }

                if store.permissions.canManageKeys {
                    HStack(spacing: 8) {
                        Button {
                            Task { _ = await store.resetOrUnlockCustomerKey(targetKey: targetKey, resetHwid: true, unlockKey: false) }
                        } label: {
                            Label("Reset HWID", systemImage: "iphone.slash")
                                .font(.caption.bold())
                                .foregroundColor(.orange)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        if info.disabled == true {
                            Button {
                                Task { _ = await store.resetOrUnlockCustomerKey(targetKey: targetKey, resetHwid: false, unlockKey: true) }
                            } label: {
                                Label("Mở Khóa Key", systemImage: "lock.open.fill")
                                    .font(.caption.bold())
                                    .foregroundColor(.green)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 9)
                                    .background(Color.green.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if let msg = store.featureActionMessage, !msg.isEmpty {
                    Text(msg)
                        .font(.caption.bold())
                        .foregroundColor(msg.hasPrefix("✅") ? .green : .red)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                detailRow(k: "Tổng thời hạn gói", v: SupportAgentStore.fmtDuration(info.duration_ms))
                detailRow(k: "Tạo lúc", v: SupportAgentStore.fmtDate(info.created_at))
                detailRow(k: "Kích hoạt lần đầu", v: SupportAgentStore.fmtDate(info.activated_at))
                detailRow(k: "Hết hạn lúc", v: info.expires_at != nil ? SupportAgentStore.fmtDate(info.expires_at) : "Đếm khi nhập key")
                detailRow(k: "Số thiết bị đã gắn", v: "\(info.used_devices ?? 0) / \(info.max_devices ?? 1) máy")
                if let note = info.note, !note.isEmpty {
                    detailRow(k: "Ghi chú / Khách", v: note)
                }
            }

            if (info.live_tokens ?? 0) + (info.die_tokens ?? 0) + (info.cracked_tokens ?? 0) > 0 {
                Divider()
                HStack(spacing: 8) {
                    Text("Token đồng bộ:")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("🟢 \(info.live_tokens ?? 0) Live")
                        .font(.caption.bold()).foregroundColor(.green)
                    Text("🔴 \(info.die_tokens ?? 0) Die")
                        .font(.caption.bold()).foregroundColor(.orange)
                    if (info.cracked_tokens ?? 0) > 0 {
                        Text("🚨 \(info.cracked_tokens ?? 0) Crack")
                            .font(.caption.bold()).foregroundColor(.red)
                    }
                }
            }

            if let recent = info.recent_tickets, !recent.isEmpty {
                Divider()
                Text("LỊCH SỬ ĐƠN HỖ TRỢ CỦA KEY NÀY (\(recent.count))")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.secondary)
                ForEach(recent) { tk in
                    HStack {
                        Text("\(tk.ticket_id) • \(tk.subject ?? "Hỗ trợ")")
                            .font(.caption.bold())
                            .lineLimit(1)
                        Spacer()
                        Text(tk.status == "closed" ? "Đã đóng (\(tk.closed_by_name ?? "Support"))" : (tk.status ?? ""))
                            .font(.caption2.bold())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(16)
        .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func diagMetric(title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 13, weight: .heavy, design: .rounded))
                .foregroundColor(color)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(color.opacity(0.11), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func detailRow(k: String, v: String) -> some View {
        HStack {
            Text(k).font(.caption).foregroundStyle(.secondary)
            Spacer()
            Text(v).font(.caption.bold()).multilineTextAlignment(.trailing)
        }
    }
}

// ==============================================================================
// MARK: - TAB 3: TẠO KEY KHÁCH HÀNG TRONG APP SUPPORT (CHỈ KHI KEY SUPPORT ĐỦ QUYỀN)
// ==============================================================================

struct SupportCreateUserKeyTab: View {
    @EnvironmentObject private var store: SupportAgentStore

    private enum KeySubTab: Int { case create = 0, manage = 1 }
    private enum ManageModal: Identifiable {
        case qr(String)
        case editFeatures(CustomerKeyDiagnosticDTO)
        case extend(CustomerKeyDiagnosticDTO)

        var id: String {
            switch self {
            case .qr(let k): return "qr_\(k)"
            case .editFeatures(let d): return "feat_\(d.key ?? "")"
            case .extend(let d): return "ext_\(d.key ?? "")"
            }
        }
    }

    @State private var subTab: KeySubTab = .create
    @State private var daysStr: String = "1"
    @State private var hoursStr: String = "0"
    @State private var qtyStr: String = "1"
    @State private var maxDevStr: String = "1"
    @State private var prefixStr: String = "QT"
    @State private var noteStr: String = ""
    @State private var startOnActivate: Bool = true
    @State private var isFullFeatures: Bool = true
    @State private var selectedFeatureIds: Set<String> = ["spam"]
    @State private var copiedKeyToast: String? = nil

    // Manage My Created Keys state
    @State private var searchMyKey: String = ""
    @State private var modal: ManageModal? = nil
    @State private var editIsFull: Bool = true
    @State private var editFeatSet: Set<String> = []
    @State private var extendHoursInput: String = "24"
    @State private var keyToDeleteConfirm: String? = nil

    private let presets: [(label: String, d: Int, h: Int)] = [
        ("1 Giờ", 0, 1), ("3 Giờ", 0, 3), ("6 Giờ", 0, 6), ("12 Giờ", 0, 12),
        ("1 Ngày", 1, 0), ("3 Ngày", 3, 0), ("7 Ngày", 7, 0), ("1 Tháng", 30, 0), ("1 Năm", 365, 0)
    ]

    private func isPresetAllowed(_ p: (label: String, d: Int, h: Int)) -> Bool {
        guard store.maxCreatableMs > 0 else { return true }
        let ms = Double((p.d * 24 + p.h) * 3600) * 1000.0
        return ms <= store.maxCreatableMs
    }

    private var filteredMyKeys: [CustomerKeyDiagnosticDTO] {
        let q = searchMyKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return store.myCreatedKeys }
        return store.myCreatedKeys.filter { item in
            (item.key ?? "").lowercased().contains(q)
                || (item.note ?? "").lowercased().contains(q)
                || (item.allowed_features_label ?? "").lowercased().contains(q)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Thanh chuyển đổi: Tạo Key Mới <-> Quản Lý Key Đã Tạo
                HStack(spacing: 6) {
                    subTabBtn(.create, title: "⚡ Tạo Key Mới")
                    subTabBtn(.manage, title: "🗂️ Key Đã Tạo (\(store.myCreatedKeys.count))")
                }
                .padding(4)
                .background(Color(UIColor.secondarySystemGroupedBackground), in: Capsule())
                .padding(.horizontal, 16)
                .padding(.vertical, 8)

                if subTab == .manage {
                    myCreatedKeysBody
                } else if !store.permissions.canCreateKeys {
                    VStack(spacing: 16) {
                        Spacer()
                        Image(systemName: "lock.shield.fill")
                            .font(.system(size: 52))
                            .foregroundColor(.orange)
                        Text("Chưa Đủ Quyền Tạo Key Khách")
                            .font(.title3.bold())
                        Text("Key Support của bạn hiện chưa được Admin cấp quyền Tạo Key trong Web Admin.\nHãy liên hệ Admin bật quyền '⚡ Tạo Key Khách Mới' cho Key Support của bạn.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 28)
                        Button {
                            Task { await store.pollAlertsOnce() }
                        } label: {
                            Label("Kiểm Tra Lại Quyền Từ Cloudflare", systemImage: "arrow.clockwise")
                                .font(.caption.bold())
                                .foregroundColor(.white)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 11)
                                .background(Color.cyan, in: Capsule())
                        }
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    createKeyFormBody
                }
            }
            .background(Color(UIColor.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("🔑 Tạo & Quản Lý Key")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task { await store.loadMyCreatedKeys(showLoading: true) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .onAppear {
                Task { await store.loadMyCreatedKeys(showLoading: store.myCreatedKeys.isEmpty) }
                if !store.permissions.canCreateKeys && !store.myCreatedKeys.isEmpty {
                    subTab = .manage
                }
            }
            .alert("Xóa vĩnh viễn Key?", isPresented: Binding(
                get: { keyToDeleteConfirm != nil },
                set: { if !$0 { keyToDeleteConfirm = nil } }
            )) {
                Button("Hủy", role: .cancel) { keyToDeleteConfirm = nil }
                Button("Xóa Vĩnh Viễn", role: .destructive) {
                    if let k = keyToDeleteConfirm {
                        keyToDeleteConfirm = nil
                        Task { _ = await store.manageMyCreatedKey(targetKey: k, action: "delete") }
                    }
                }
            } message: {
                Text("Key \(keyToDeleteConfirm ?? "") sẽ bị xóa khỏi hệ thống ngay lập tức.")
            }
            .sheet(item: $modal) { m in
                switch m {
                case .qr(let keyCode):
                    NavigationStack {
                        VStack(spacing: 16) {
                            Spacer()
                            if let qr = SupportAgentStore.generateQRImage(from: keyCode) {
                                Image(uiImage: qr)
                                    .interpolation(.none)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 230, height: 230)
                                    .padding(14)
                                    .background(Color.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                                    .shadow(radius: 10)
                            }
                            Text(keyCode)
                                .font(.system(size: 16, weight: .black, design: .monospaced))
                            Button {
                                UIPasteboard.general.string = keyCode
                                copiedKeyToast = keyCode
                            } label: {
                                Label(copiedKeyToast == keyCode ? "Đã Copy Mã Key!" : "Copy Mã Key", systemImage: "doc.on.doc")
                                    .font(.subheadline.bold())
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 24)
                                    .padding(.vertical, 12)
                                    .background(Color.indigo, in: Capsule())
                            }
                            Spacer()
                        }
                        .padding(20)
                        .navigationTitle("Mã QR Kích Hoạt")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Đóng") { modal = nil } }
                        }
                    }

                case .editFeatures(let item):
                    NavigationStack {
                        VStack(alignment: .leading, spacing: 14) {
                            Text("Key: \(item.key ?? "")")
                                .font(.system(size: 14, weight: .black, design: .monospaced))
                                .foregroundColor(.cyan)

                            Toggle("🌟 Mở Full Tất Cả Chức Năng", isOn: $editIsFull)
                                .font(.subheadline.bold())
                                .tint(.green)

                            if !editIsFull {
                                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                                    ForEach(store.featureCatalog) { feat in
                                        let on = editFeatSet.contains(feat.id)
                                        Button {
                                            if on { editFeatSet.remove(feat.id) }
                                            else { editFeatSet.insert(feat.id) }
                                        } label: {
                                            HStack(spacing: 6) {
                                                Image(systemName: on ? "checkmark.square.fill" : "square")
                                                    .foregroundColor(on ? .green : .secondary)
                                                Text(feat.short_label ?? feat.label)
                                                    .font(.caption.bold())
                                                    .foregroundStyle(.primary)
                                                    .lineLimit(1)
                                                Spacer(minLength: 0)
                                            }
                                            .padding(10)
                                            .background(on ? Color.green.opacity(0.14) : Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }

                            Button {
                                let k = item.key ?? ""
                                let feats = editIsFull ? ["all"] : Array(editFeatSet).sorted()
                                guard editIsFull || !feats.isEmpty else { return }
                                modal = nil
                                Task { _ = await store.manageMyCreatedKey(targetKey: k, action: "update_features", allowedFeatures: feats) }
                            } label: {
                                Text("Lưu Chức Năng Cho Key")
                                    .font(.subheadline.bold())
                                    .foregroundColor(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 14)
                                    .background(Color.green, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                            }
                            Spacer()
                        }
                        .padding(18)
                        .navigationTitle("🔓 Sửa Chức Năng Key")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Hủy") { modal = nil } }
                        }
                    }

                case .extend(let item):
                    NavigationStack {
                        VStack(alignment: .leading, spacing: 14) {
                            Text("Gia hạn thêm giờ cho Key: \(item.key ?? "")")
                                .font(.subheadline.bold())
                            Text("⏳ Tổng hạn Key sau gia hạn không được vượt quá trần tối đa cho phép (\(store.maxCreatableLabel)).")
                                .font(.caption)
                                .foregroundColor(.orange)
                            TextField("Số giờ cộng thêm (VD: 24 = 1 ngày)", text: $extendHoursInput)
                                .keyboardType(.decimalPad)
                                .padding(12)
                                .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            Button {
                                let k = item.key ?? ""
                                let hrs = Double(extendHoursInput) ?? 0
                                guard hrs > 0 else { return }
                                modal = nil
                                Task { _ = await store.manageMyCreatedKey(targetKey: k, action: "extend", extendHours: hrs) }
                            } label: {
                                Text("Xác Nhận Gia Hạn")
                                    .font(.subheadline.bold())
                                    .foregroundColor(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 14)
                                    .background(Color.indigo, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                            }
                            Spacer()
                        }
                        .padding(18)
                        .navigationTitle("+ Gia Hạn Key")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Hủy") { modal = nil } }
                        }
                    }
                }
            }
        }
    }

    private func subTabBtn(_ target: KeySubTab, title: String) -> some View {
        let sel = (subTab == target)
        return Button {
            withAnimation(.easeInOut(duration: 0.18)) { subTab = target }
            if target == .manage {
                Task { await store.loadMyCreatedKeys(showLoading: store.myCreatedKeys.isEmpty) }
            }
        } label: {
            Text(title)
                .font(.system(size: 12.5, weight: .bold, design: .rounded))
                .foregroundColor(sel ? .white : .secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(sel ? Color.cyan : Color.clear, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var myCreatedKeysBody: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Tìm mã Key, ghi chú hoặc chức năng...", text: $searchMyKey)
                    .font(.subheadline)
                if !searchMyKey.isEmpty {
                    Button { searchMyKey = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                }
            }
            .padding(11)
            .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.horizontal, 16)

            if let toast = store.myKeysToast {
                Text(toast)
                    .font(.caption.bold())
                    .foregroundColor(toast.hasPrefix("⚠️") ? .red : .green)
                    .padding(.horizontal, 16)
            }

            if store.isLoadingMyKeys && store.myCreatedKeys.isEmpty {
                Spacer()
                ProgressView("Đang tải danh sách Key bạn đã tạo...")
                Spacer()
            } else if filteredMyKeys.isEmpty {
                Spacer()
                VStack(spacing: 10) {
                    Image(systemName: "key.slash")
                        .font(.system(size: 38))
                        .foregroundStyle(.secondary)
                    Text("Bạn chưa tạo Key khách nào")
                        .font(.headline)
                    Text("Mọi Key do bạn tạo sẽ hiển thị tại đây để quản lý, và chỉ riêng bạn nhận được yêu cầu hỗ trợ từ những Key này.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                }
                Spacer()
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 10) {
                        ForEach(filteredMyKeys, id: \.stableId) { item in
                            myKeyCard(item)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 24)
                }
                .refreshable {
                    await store.loadMyCreatedKeys(showLoading: false)
                }
            }
        }
    }

    private func myKeyCard(_ item: CustomerKeyDiagnosticDTO) -> some View {
        let keyCode = item.key ?? "---"
        let isOk = (item.status_code == "active")
        let stColor: Color = isOk ? .green : (item.status_code == "waiting_activation" ? .cyan : .red)

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(keyCode)
                    .font(.system(size: 13.5, weight: .black, design: .monospaced))
                Spacer()
                Text(item.status_label ?? "")
                    .font(.system(size: 9.5, weight: .black, design: .rounded))
                    .foregroundColor(stColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(stColor.opacity(0.14), in: Capsule())
            }

            Text("🧩 \(item.allowed_features_label ?? "🌟 Full Tất Cả Chức Năng")")
                .font(.caption.bold())
                .foregroundColor(.cyan)

            HStack {
                Text("⏱ Còn: \(SupportAgentStore.fmtDuration(item.remaining_ms))")
                Spacer()
                Text("📱 Máy: \(item.used_devices ?? 0)/\(item.max_devices ?? 1)")
            }
            .font(.caption2)
            .foregroundStyle(.secondary)

            if let note = item.note, !note.isEmpty {
                Text("👤 \(note)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    miniKeyBtn("📱 QR", color: .green) { modal = .qr(keyCode) }
                    miniKeyBtn(copiedKeyToast == keyCode ? "✅ Copy" : "Copy", color: .indigo) {
                        UIPasteboard.general.string = keyCode
                        copiedKeyToast = keyCode
                    }
                    miniKeyBtn("🔓 Chức năng", color: .teal) {
                        let af = item.allowed_features ?? ["all"]
                        editIsFull = af.isEmpty || af.contains("all")
                        editFeatSet = editIsFull ? Set(store.featureCatalog.map { $0.id }) : Set(af)
                        modal = .editFeatures(item)
                    }
                    miniKeyBtn("+ Gia hạn", color: .blue) {
                        extendHoursInput = "24"
                        modal = .extend(item)
                    }
                    miniKeyBtn("Reset HWID", color: .orange) {
                        Task { _ = await store.manageMyCreatedKey(targetKey: keyCode, action: "reset_hwid") }
                    }
                    miniKeyBtn(item.disabled == true ? "Mở khóa" : "Khóa", color: item.disabled == true ? .green : .red) {
                        Task { _ = await store.manageMyCreatedKey(targetKey: keyCode, action: "toggle") }
                    }
                    miniKeyBtn("Xóa", color: .red) {
                        keyToDeleteConfirm = keyCode
                    }
                }
            }
        }
        .padding(13)
        .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
    }

    private func miniKeyBtn(_ title: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundColor(color)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(color.opacity(0.14), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var supportQuotaCard: some View {
        let exhausted = store.isQuotaExhausted
        let accent: Color = exhausted ? .red : (store.hasKeyCountQuota && store.quotaProgressRatio >= 0.8 ? .orange : .cyan)
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label(
                    store.hasKeyCountQuota
                        ? "Hạn Mức: Đã tạo \(store.createdKeysUsed)/\(store.maxCreatedKeys) Key"
                        : "Hạn Mức: Không giới hạn (Đã tạo \(store.createdKeysUsed) Key)",
                    systemImage: exhausted ? "exclamationmark.octagon.fill" : "speedometer"
                )
                .font(.system(size: 12.5, weight: .heavy, design: .rounded))
                .foregroundColor(accent)
                Spacer()
                if store.hasKeyCountQuota {
                    Text(exhausted ? "HẾT LƯỢT" : "Còn \(max(0, store.remainingCreatableKeys))")
                        .font(.system(size: 10, weight: .black, design: .rounded))
                        .foregroundColor(accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(accent.opacity(0.16), in: Capsule())
                }
            }

            if store.hasKeyCountQuota {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.secondary.opacity(0.18))
                        Capsule()
                            .fill(accent)
                            .frame(width: max(0, geo.size.width * CGFloat(store.quotaProgressRatio)))
                    }
                }
                .frame(height: 7)
            }

            HStack(spacing: 6) {
                Image(systemName: "clock.fill")
                    .font(.caption)
                    .foregroundColor(.orange)
                Text("Thời hạn tối đa mỗi Key: \(store.maxCreatableLabel) • Chỉ riêng bạn nhận đơn hỗ trợ từ Key bạn tạo.")
                    .font(.caption2.bold())
                    .foregroundColor(.orange)
            }

            if exhausted {
                Text("⛔ Key Support đã dùng hết hạn mức tạo Key (xóa Key cũ không cộng lại lượt). Liên hệ Admin để cấp thêm.")
                    .font(.caption2.bold())
                    .foregroundColor(.red)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(accent.opacity(0.28), lineWidth: 1)
        )
    }

    private var createKeyFormBody: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 14) {
                supportQuotaCard

                VStack(alignment: .leading, spacing: 12) {
                    Text("CHỌN NHANH THỜI HẠN KEY (TỐI ĐA ≤ \(store.maxCreatableLabel))")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.secondary)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 7) {
                            ForEach(presets, id: \.label) { p in
                                let okPreset = isPresetAllowed(p)
                                Button {
                                    guard okPreset else { return }
                                    daysStr = "\(p.d)"
                                    hoursStr = "\(p.h)"
                                } label: {
                                    HStack(spacing: 4) {
                                        if !okPreset {
                                            Image(systemName: "lock.fill").font(.system(size: 9))
                                        }
                                        Text(p.label)
                                            .font(.system(size: 12, weight: .bold, design: .rounded))
                                    }
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 7)
                                    .background((okPreset ? Color.cyan : Color.gray).opacity(0.15), in: Capsule())
                                    .foregroundColor(okPreset ? .cyan : .secondary)
                                }
                                .buttonStyle(.plain)
                                .disabled(!okPreset)
                            }
                        }
                    }

                    HStack(spacing: 8) {
                        labeledInput("Ngày", text: $daysStr, isNum: true)
                        labeledInput("Giờ", text: $hoursStr, isNum: true)
                        labeledInput("Số Key", text: $qtyStr, isNum: true)
                        labeledInput("Số Máy", text: $maxDevStr, isNum: true)
                    }

                    HStack(spacing: 8) {
                        labeledInput("Tiền tố", text: $prefixStr, isNum: false)
                        labeledInput("Ghi chú khách hàng", text: $noteStr, isNum: false)
                    }

                    Toggle("Đếm giờ khi khách kích hoạt lần đầu", isOn: $startOnActivate)
                        .font(.caption.bold())
                        .tint(.cyan)
                }
                .padding(14)
                .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                VStack(alignment: .leading, spacing: 10) {
                    Toggle(isOn: $isFullFeatures) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("🌟 Full Tất Cả Chức Năng")
                                .font(.subheadline.bold())
                            Text("Tắt để tạo Key lẻ chỉ chạy các chức năng được tick bên dưới")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .tint(.green)

                    if !isFullFeatures {
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                            ForEach(store.featureCatalog) { feat in
                                let sel = selectedFeatureIds.contains(feat.id)
                                Button {
                                    if sel { selectedFeatureIds.remove(feat.id) }
                                    else { selectedFeatureIds.insert(feat.id) }
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: sel ? "checkmark.circle.fill" : "circle")
                                            .foregroundColor(sel ? .green : .secondary)
                                        Text(feat.short_label ?? feat.label)
                                            .font(.system(size: 12, weight: .bold, design: .rounded))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 9)
                                    .background(sel ? Color.green.opacity(0.14) : Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(14)
                .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                if let err = store.createKeyError {
                    Text("⚠️ \(err)")
                        .font(.caption.bold())
                        .foregroundColor(.red)
                }

                Button {
                    SupportKeyboardObserver.hide()
                    if store.isQuotaExhausted {
                        store.createKeyError = "⛔ Bạn đã dùng hết hạn mức tạo Key (\(store.createdKeysUsed)/\(store.maxCreatedKeys) Key)!"
                        return
                    }
                    let d = max(0, Int(daysStr) ?? 0)
                    let h = max(0, Int(hoursStr) ?? 0)
                    let q = min(20, max(1, Int(qtyStr) ?? 1))
                    let mDev = min(20, max(1, Int(maxDevStr) ?? 1))
                    if store.hasKeyCountQuota && q > store.remainingCreatableKeys {
                        store.createKeyError = "⛔ Bạn chỉ còn được tạo tối đa \(max(0, store.remainingCreatableKeys)) Key nữa (đã dùng \(store.createdKeysUsed)/\(store.maxCreatedKeys))!"
                        return
                    }
                    let features = isFullFeatures ? ["all"] : Array(selectedFeatureIds).sorted()
                    guard isFullFeatures || !features.isEmpty else {
                        store.createKeyError = "Vui lòng chọn ít nhất 1 chức năng cho Key lẻ!"
                        return
                    }
                    let reqMs = Double((d * 24 + h) * 3600) * 1000.0
                    if reqMs <= 0 {
                        store.createKeyError = "Thời hạn Key phải lớn hơn 0 (nhập Ngày hoặc Giờ)!"
                        return
                    }
                    if store.maxCreatableMs > 0 && reqMs > store.maxCreatableMs {
                        store.createKeyError = "⛔ Thời hạn mỗi Key không được vượt quá mức cho phép (tối đa \(store.maxCreatableLabel))!"
                        return
                    }
                    Task {
                        _ = await store.createCustomerKeys(
                            days: d,
                            hours: h,
                            minutes: 0,
                            quantity: q,
                            maxDevices: mDev,
                            prefix: prefixStr.isEmpty ? "QT" : prefixStr,
                            note: noteStr,
                            startOnActivate: startOnActivate,
                            allowedFeatures: features
                        )
                    }
                } label: {
                    HStack(spacing: 8) {
                        if store.isCreatingKeys { ProgressView().tint(.white) }
                        else { Image(systemName: store.isQuotaExhausted ? "lock.fill" : "plus.circle.fill") }
                        Text(
                            store.isCreatingKeys
                                ? "ĐANG TẠO KEY..."
                                : (store.isQuotaExhausted ? "ĐÃ HẾT HẠN MỨC TẠO KEY" : "TẠO KEY KHÁCH & XUẤT MÃ QR")
                        )
                            .font(.system(size: 14.5, weight: .black, design: .rounded))
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .background(
                        LinearGradient(
                            colors: store.isQuotaExhausted ? [.gray, .secondary] : [.cyan, .indigo],
                            startPoint: .leading,
                            endPoint: .trailing
                        ),
                        in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                    )
                }
                .disabled(store.isCreatingKeys || store.isQuotaExhausted)

                if let res = store.lastCreatedKeysResult, let keys = res.keys, !keys.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("🎉 Đã tạo \(keys.count) Key • \(res.duration_label ?? "")")
                            .font(.subheadline.bold())
                            .foregroundColor(.green)
                        Text("Chức năng: \(res.allowed_features_label ?? "Full")")
                            .font(.caption.bold())
                            .foregroundColor(.cyan)

                        if let first = keys.first, let qrImg = SupportAgentStore.generateQRImage(from: first) {
                            HStack {
                                Spacer()
                                Image(uiImage: qrImg)
                                    .interpolation(.none)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 170, height: 170)
                                    .padding(10)
                                    .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                Spacer()
                            }
                        }

                        ForEach(keys, id: \.self) { k in
                            HStack {
                                Text(k)
                                    .font(.system(size: 13, weight: .heavy, design: .monospaced))
                                Spacer()
                                Button {
                                    UIPasteboard.general.string = k
                                    copiedKeyToast = k
                                } label: {
                                    Text(copiedKeyToast == k ? "Đã Copy" : "Copy")
                                        .font(.caption2.bold())
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(copiedKeyToast == k ? Color.green : Color.indigo, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(10)
                            .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                    .padding(14)
                    .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color(UIColor.systemGroupedBackground).ignoresSafeArea())
    }

    private func labeledInput(_ title: String, text: Binding<String>, isNum: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.secondary)
            TextField(title, text: text)
                .keyboardType(isNum ? .numberPad : .default)
                .font(.subheadline)
                .padding(9)
                .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
}

// ==============================================================================
// MARK: - TAB 4: CÀI ĐẶT TRỰC NGẦM 24/7 & THÔNG TIN KEY SUPPORT
// ==============================================================================

struct SupportProfileAndSentinelTab: View {
    @EnvironmentObject private var store: SupportAgentStore
    @State private var nameInput: String = ""
    @State private var pushUrlInput: String = ""
    @State private var savedToast: Bool = false

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("Thông Tin Key Support Của Bạn", systemImage: "person.badge.shield.checkmark.fill")
                                .font(.system(size: 15, weight: .bold, design: .rounded))
                                .foregroundColor(.cyan)
                            Spacer()
                            Text("ACTIVE")
                                .font(.system(size: 9.5, weight: .black))
                                .foregroundColor(.green)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.green.opacity(0.14), in: Capsule())
                        }

                        Text(store.supportKey)
                            .font(.system(size: 13.5, weight: .heavy, design: .monospaced))
                        Text("Tên gốc Admin cấp: \(store.agentName)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("Thời hạn còn lại: \(SupportAgentStore.fmtDuration(store.keyRemainingMs))")
                            .font(.caption.bold())
                            .foregroundColor(.green)

                        HStack(spacing: 6) {
                            permPill("🔓 Mở chức năng", active: store.permissions.canUnlockFeatures)
                            permPill("⚡ Tạo Key", active: store.permissions.canCreateKeys)
                            permPill("🛠️ Reset/Mở Key", active: store.permissions.canManageKeys)
                        }
                        .padding(.top, 4)

                        Divider().padding(.vertical, 2)

                        HStack {
                            Text("📦 Hạn mức tạo Key:")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(store.hasKeyCountQuota ? "\(store.createdKeysUsed)/\(store.maxCreatedKeys) Key" : "\(store.createdKeysUsed) / Không giới hạn")
                                .font(.caption.bold())
                                .foregroundColor(store.isQuotaExhausted ? .red : .cyan)
                        }

                        HStack {
                            Text("⏳ Thời hạn tối đa / Key:")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(store.maxCreatableLabel)
                                .font(.caption.bold())
                                .foregroundColor(.orange)
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                    supportSecurityShieldCard

                    VStack(alignment: .leading, spacing: 12) {
                        Toggle(isOn: $store.backgroundSentinelOn) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("🔔 Trực Thông Báo Ngầm 24/7")
                                    .font(.subheadline.bold())
                                Text("Tự động báo chuông về điện thoại ngay cả khi khóa màn hình hoặc đang dùng app khác (không ảnh hưởng nhạc Spotify/TikTok).")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .tint(.green)

                        Button {
                            SupportBackgroundSentinel.shared.fireImmediatePhoneAlert(
                                id: "test_\(UUID().uuidString.prefix(6))",
                                title: "🔔 Chuông Thử QT Support Hoạt Động Tốt!",
                                body: "Khi khách gửi đơn hỗ trợ mới, điện thoại sẽ nổ thông báo như thế này kể cả khi bạn tắt màn hình.",
                                ticketId: nil,
                                badge: store.waitingCount + store.unreadTicketsCount
                            )
                        } label: {
                            Label("Bấm Thử Chuông Thông Báo Trên iPhone", systemImage: "bell.and.waves.left.and.right.fill")
                                .font(.caption.bold())
                                .foregroundColor(.cyan)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(Color.cyan.opacity(0.14), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(16)
                    .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                    VStack(alignment: .leading, spacing: 10) {
                        Text("TÙY CHỈNH TÊN HIỂN THỊ & LINK PUSH BARK / NTFY")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(.secondary)

                        TextField("Tên hiển thị khi vào phòng chat (VD: Support Phú Hào)", text: $nameInput)
                            .font(.subheadline)
                            .padding(11)
                            .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 11, style: .continuous))

                        TextField("Link Bark / ntfy dự phòng khi vuốt tắt hẳn app (tùy chọn)", text: $pushUrlInput)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .font(.system(size: 12.5, design: .monospaced))
                            .padding(11)
                            .background(Color(UIColor.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 11, style: .continuous))

                        Button {
                            SupportKeyboardObserver.hide()
                            store.saveCustomDisplayName(nameInput)
                            Task {
                                _ = await store.savePersonalPushUrlToServer(pushUrlInput)
                                savedToast = true
                                try? await Task.sleep(nanoseconds: 2_000_000_000)
                                savedToast = false
                            }
                        } label: {
                            Text(savedToast ? "✅ Đã lưu cài đặt lên Cloudflare!" : "Lưu Tên Hiển Thị & Cấu Hình Push")
                                .font(.system(size: 13.5, weight: .bold, design: .rounded))
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(Color.indigo, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                    .padding(16)
                    .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                    Button(role: .destructive) {
                        store.logout()
                    } label: {
                        Label("Đăng Xuất / Đổi Key Support", systemImage: "rectangle.portrait.and.arrow.right")
                            .font(.subheadline.bold())
                            .foregroundColor(.red)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(UIColor.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("⚙️ Trực 24/7 & Hồ Sơ")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                if nameInput.isEmpty { nameInput = store.customDisplayName.isEmpty ? store.agentName : store.customDisplayName }
                if pushUrlInput.isEmpty { pushUrlInput = store.personalPushUrl }
            }
        }
    }

    private var supportSecurityShieldCard: some View {
        let sealShort = String(SupportIntegrityAuditor.shared.computeSupportCodeSeal().prefix(12)).uppercased()
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Khiên Bảo Mật Tối Đa", systemImage: "checkmark.shield.fill")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundColor(.green)
                Spacer()
                Text(store.securityLevelBadge)
                    .font(.system(size: 9.5, weight: .black, design: .monospaced))
                    .foregroundColor(.green)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.green.opacity(0.15), in: Capsule())
            }
            Text("• Keychain AES-256-GCM ThisDeviceOnly (Zero Plaintext)\n• Mã hóa AES-GCM + HMAC + X-QT-Proof + X-QT-Seal (Lớp 5)\n• Anti-Debug / Anti-Frida / Anti-MITM Proxy / Anti-Clock-Skew\n• Màn chắn bảo mật tự động che nội dung khi chuyển ứng dụng")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("Code Seal Fingerprint: \(sealShort)…")
                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                .foregroundColor(.cyan)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func permPill(_ label: String, active: Bool) -> some View {
        Text(label)
            .font(.system(size: 10, weight: .bold, design: .rounded))
            .foregroundColor(active ? .green : .secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background((active ? Color.green : Color.gray).opacity(0.14), in: Capsule())
    }
}
