@preconcurrency import AVFoundation
import AtelierCore
import SwiftUI

/// Scanning the pairing QR code. Links opened from outside (`atelier://pair…`) take the same path through the
/// router.
struct ScannerScreen: View {
    @Binding var path: [Router.PairingRoute]
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var access = CameraAccess.current
    @State private var notice: String?
    @State private var noticeTask: Task<Void, Never>?
    @State private var scanned = 0
    @State private var lastRejected: String?

    enum CameraAccess {
        case unavailable, notDetermined, denied, authorized

        static var current: CameraAccess {
            guard AVCaptureDevice.default(for: .video) != nil else { return .unavailable }
            return switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: .authorized
            case .notDetermined: .notDetermined
            default: .denied
            }
        }
    }

    var body: some View {
        ZStack {
            if access == .authorized { Aurora.bg0.ignoresSafeArea() } else { AuroraBackground() }
            switch access {
            case .authorized:
                QRScannerView(onCode: handle)
                    .ignoresSafeArea()
                Viewfinder()
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                overlay
            case .notDetermined:
                BrandSpinner()
                    .task {
                        _ = await AVCaptureDevice.requestAccess(for: .video)
                        access = .current
                    }
            case .denied:
                MessageView(symbol: "camera.fill", title: "Camera access is off",
                            message: "Allow the camera for Atelier in Settings to scan the code, or type it instead.") {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    enterCodeButton
                }
            case .unavailable:
                MessageView(symbol: "camera.metering.unknown", title: "No camera here",
                            message: "Scanning needs a camera. Type the code instead, or open the pairing link on this device.") {
                    enterCodeButton
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("scanner-unavailable")
            }
        }
        .navigationTitle("Scan QR code")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .sensoryFeedback(.success, trigger: scanned)
    }

    private var overlay: some View {
        VStack {
            if let notice {
                Pill(tint: Aurora.error) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text(notice)
                }
                .padding(.top, 12)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
            Spacer()
            VStack(spacing: 14) {
                Text("Point at the QR code in Atelier's pairing sheet.")
                    .font(AuroraFont.ui(17, .medium, relativeTo: .body))
                    .foregroundStyle(Aurora.text)
                    .multilineTextAlignment(.center)
                enterCodeButton
            }
            .padding(18)
            .background(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous).fill(.ultraThinMaterial))
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
        }
        .animation(Aurora.medium, value: notice)
    }

    private var enterCodeButton: some View {
        Button("Enter code instead") {
            path.removeAll { $0 == .scanner }
            path.append(.enterCode)
        }
        .buttonStyle(QuietButtonStyle())
    }

    private func handle(_ string: String) {
        guard model.pairing == nil || path.last == .scanner else { return }
        do {
            let invite = try PairingInvite.parse(string, policy: model.environment.relayPolicy)
            scanned += 1
            model.beginPairing(PairingRequest(invite: invite))
            path.removeAll { $0 == .scanner }
            path.append(.pairing)
        } catch {
            guard string != lastRejected else { return }
            lastRejected = string
            let message = error.message
            noticeTask?.cancel()
            notice = message
            noticeTask = Task {
                try? await Task.sleep(for: .seconds(3))
                if !Task.isCancelled { notice = nil }
            }
        }
    }
}

/// The dimmed camera with a clear rounded square and brand-gradient corners.
private struct Viewfinder: View {
    @State private var pulse = false

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width * 0.68, 300)
            let rect = CGRect(x: (geometry.size.width - side) / 2, y: (geometry.size.height - side) / 2 - 40,
                              width: side, height: side)
            ZStack {
                Path { path in
                    path.addRect(CGRect(origin: .zero, size: geometry.size))
                    path.addRoundedRect(in: rect, cornerSize: CGSize(width: 28, height: 28), style: .continuous)
                }
                .fill(Aurora.bg0.opacity(0.62), style: FillStyle(eoFill: true))
                Corners()
                    .stroke(Aurora.brand, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)
                    .shadow(color: Aurora.pink.opacity(0.5), radius: 10)
                    .scaleEffect(pulse ? 1.02 : 1)
            }
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 1.4).repeatForever()) { pulse = true }
        }
    }

    private struct Corners: Shape {
        func path(in rect: CGRect) -> Path {
            let length: CGFloat = 34
            let radius: CGFloat = 28
            var path = Path()
            // Each corner: a short straight, the arc, a short straight.
            path.move(to: CGPoint(x: rect.minX, y: rect.minY + radius + length))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + radius))
            path.addArc(center: CGPoint(x: rect.minX + radius, y: rect.minY + radius), radius: radius,
                        startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
            path.addLine(to: CGPoint(x: rect.minX + radius + length, y: rect.minY))
            path.move(to: CGPoint(x: rect.maxX - radius - length, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX - radius, y: rect.minY))
            path.addArc(center: CGPoint(x: rect.maxX - radius, y: rect.minY + radius), radius: radius,
                        startAngle: .degrees(270), endAngle: .degrees(0), clockwise: false)
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + radius + length))
            path.move(to: CGPoint(x: rect.maxX, y: rect.maxY - radius - length))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - radius))
            path.addArc(center: CGPoint(x: rect.maxX - radius, y: rect.maxY - radius), radius: radius,
                        startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
            path.addLine(to: CGPoint(x: rect.maxX - radius - length, y: rect.maxY))
            path.move(to: CGPoint(x: rect.minX + radius + length, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX + radius, y: rect.maxY))
            path.addArc(center: CGPoint(x: rect.minX + radius, y: rect.maxY - radius), radius: radius,
                        startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - radius - length))
            return path
        }
    }
}

/// The camera feed, reporting QR code strings.
struct QRScannerView: UIViewControllerRepresentable {
    let onCode: (String) -> Void

    func makeUIViewController(context: Context) -> QRScannerController {
        let controller = QRScannerController()
        controller.onCode = onCode
        return controller
    }

    func updateUIViewController(_ controller: QRScannerController, context: Context) {
        controller.onCode = onCode
    }
}

final class QRScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCode: ((String) -> Void)?
    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "dev.useatelier.ios.camera")
    private var preview: AVCaptureVideoPreviewLayer?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(hex: 0x08080F)
        guard let camera = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) else { return }
        session.beginConfiguration()
        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        if session.canAddOutput(output) {
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
            output.metadataObjectTypes = [.qr]
        }
        session.commitConfiguration()
        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspectFill
        view.layer.addSublayer(preview)
        self.preview = preview
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview?.frame = view.bounds
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        let session = session
        // startRunning blocks until the camera is up: never on the main thread.
        sessionQueue.async { if !session.isRunning { session.startRunning() } }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        let session = session
        sessionQueue.async { if session.isRunning { session.stopRunning() } }
    }

    nonisolated func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject],
                                    from connection: AVCaptureConnection) {
        let value = objects.compactMap { ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }.first
        // Delivered on the main queue (set above).
        MainActor.assumeIsolated {
            if let value { onCode?(value) }
        }
    }
}
