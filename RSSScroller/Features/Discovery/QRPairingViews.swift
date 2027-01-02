import Combine
import CoreImage
import CoreImage.CIFilterBuiltins
import RSSScrollerCore
import SwiftUI
import UniformTypeIdentifiers

#if os(iOS)
import AVFoundation
import UIKit
#elseif os(macOS)
import AppKit
import Vision
#endif

// MARK: - QR Code Rendering

struct QRCodeImageView: View {
    let payload: String
    var size: CGFloat = 230

    var body: some View {
        Group {
            if let image = generateQRImage(from: payload) {
                Image(platformImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(width: size, height: size)
            } else {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.secondary.opacity(0.15))
                    .frame(width: size, height: size)
                    .overlay {
                        Image(systemName: "qrcode")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                    }
            }
        }
        .padding(16)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
    }

    private func generateQRImage(from string: String) -> PlatformImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let outputImage = filter.outputImage else { return nil }
        let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        let context = CIContext()
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        #if os(iOS)
        return UIImage(cgImage: cgImage)
        #else
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        #endif
    }
}

// MARK: - Clipboard Helper

enum PairingClipboard {
    static func copy(_ text: String) {
        #if os(iOS)
        UIPasteboard.general.string = text
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }

    static func pasteString() -> String? {
        #if os(iOS)
        return UIPasteboard.general.string
        #else
        return NSPasteboard.general.string(forType: .string)
        #endif
    }
}

// MARK: - QR Scanner Sheet

struct QRScannerSheet: View {
    @Environment(\.classicPalette) private var palette
    @Environment(\.dismiss) private var dismiss

    let onScan: (String) -> Void

    @State private var manualLink: String = ""
    @State private var scanError: String?
    @State private var hasDeliveredResult = false

    #if os(iOS)
    @State private var cameraState: CameraPermissionState = .checking
    #elseif os(macOS)
    @State private var isImportingImage = false
    #endif

    var body: some View {
        NavigationStack {
            Group {
                #if os(iOS)
                iosScannerContent
                #else
                macPairingContent
                #endif
            }
            .navigationTitle("Scan Setup QR")
            .inlineNavigationBarTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        #if os(iOS)
        .task {
            await checkCameraPermission()
        }
        #endif
    }

    private func deliver(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !hasDeliveredResult else { return }
        hasDeliveredResult = true
        Haptics.markAllSuccess()
        dismiss()
        onScan(trimmed)
    }

    #if os(iOS)
    private enum CameraPermissionState {
        case checking
        case authorized
        case denied
        case unavailable
    }

    private var iosScannerContent: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            switch cameraState {
            case .checking:
                ProgressView("Starting camera…")
                    .tint(.white)
                    .foregroundStyle(.white)
            case .authorized:
                CameraQRPreview { code in
                    deliver(code)
                }
                .ignoresSafeArea()

                VStack {
                    Spacer()
                    ViewfinderFrame(accent: palette.accent)
                        .frame(width: 240, height: 240)
                    Text("Point at the RSS Scroller setup QR code")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(.black.opacity(0.6), in: Capsule())
                        .padding(.top, 20)
                    Spacer()
                    bottomPasteBar
                }
            case .denied:
                VStack(spacing: 16) {
                    Image(systemName: "camera.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(.white.opacity(0.85))
                    Text("Camera Access Needed")
                        .font(.title3.bold())
                        .foregroundStyle(.white)
                    Text("Allow camera access in Settings to scan your setup QR code, or paste a pairing link below.")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.75))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(palette.accent)
                    bottomPasteBar
                }
                .padding(.bottom, 20)
            case .unavailable:
                VStack(spacing: 16) {
                    Image(systemName: "qrcode.viewfinder")
                        .font(.system(size: 42))
                        .foregroundStyle(.white.opacity(0.85))
                    Text("Camera Not Available")
                        .font(.title3.bold())
                        .foregroundStyle(.white)
                    Text("Paste your pairing link or one-time code to sign in.")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.75))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                    bottomPasteBar
                }
            }
        }
    }

    private var bottomPasteBar: some View {
        VStack(spacing: 10) {
            if let scanError {
                Text(scanError)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.red)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(.black.opacity(0.7), in: Capsule())
            }
            Button {
                if let pasted = PairingClipboard.pasteString()?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !pasted.isEmpty {
                    deliver(pasted)
                } else {
                    scanError = "Clipboard doesn’t contain a pairing link."
                }
            } label: {
                Label("Paste Pairing Link", systemImage: "doc.on.clipboard")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .background(.ultraThinMaterial, in: Capsule())
            }
        }
        .padding(.bottom, 32)
    }

    private func checkCameraPermission() async {
        guard AVCaptureDevice.default(for: .video) != nil else {
            cameraState = .unavailable
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            cameraState = .authorized
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            cameraState = granted ? .authorized : .denied
        case .denied, .restricted:
            cameraState = .denied
        @unknown default:
            cameraState = .unavailable
        }
    }
    #endif

    #if os(macOS)
    private var macPairingContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Label("Pair This Mac", systemImage: "qrcode")
                    .font(.title3.bold())
                    .foregroundStyle(palette.titleUnread)
                Text("Paste a one-time pairing link from your server or iPhone, or import a screenshot of the QR code.")
                    .font(.subheadline)
                    .foregroundStyle(palette.snippet)
            }

            HStack(spacing: 12) {
                Button {
                    if let pasted = PairingClipboard.pasteString()?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !pasted.isEmpty {
                        deliver(pasted)
                    } else {
                        scanError = "Clipboard doesn’t contain a pairing link or code."
                    }
                } label: {
                    Label("Paste Pairing Link from Clipboard", systemImage: "doc.on.clipboard")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(palette.accent)

                Button {
                    isImportingImage = true
                } label: {
                    Label("Import QR Image…", systemImage: "photo")
                }
                .buttonStyle(.bordered)
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("OR PASTE LINK / CODE")
                    .font(.system(size: 11, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(palette.metadata)
                HStack(spacing: 8) {
                    TextField("rssscroller://pair?… or https://…/open/pair?…", text: $manualLink)
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                    Button("Pair") {
                        deliver(manualLink)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(palette.accent)
                    .disabled(manualLink.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            if let scanError {
                Text(scanError)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.red)
            }

            Spacer()
        }
        .padding(24)
        .frame(minWidth: 480, minHeight: 280)
        .background(palette.background)
        .fileImporter(
            isPresented: $isImportingImage,
            allowedContentTypes: [.image],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                decodeQRCode(from: url)
            case .failure(let error):
                scanError = error.localizedDescription
            }
        }
    }

    private func decodeQRCode(from url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard let nsImage = NSImage(contentsOf: url),
              let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            scanError = "Could not open that image."
            return
        }
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
            if let payload = request.results?.first?.payloadStringValue, !payload.isEmpty {
                deliver(payload)
            } else {
                scanError = "No QR code found in that image."
            }
        } catch {
            scanError = error.localizedDescription
        }
    }
    #endif
}

#if os(iOS)
private struct ViewfinderFrame: View {
    let accent: Color

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(accent.opacity(0.9), lineWidth: 3)
        }
    }
}

private struct CameraQRPreview: UIViewControllerRepresentable {
    let onCodeDetected: (String) -> Void

    func makeUIViewController(context: Context) -> CameraQRViewController {
        let vc = CameraQRViewController()
        vc.onCodeDetected = onCodeDetected
        return vc
    }

    func updateUIViewController(_ uiViewController: CameraQRViewController, context: Context) {
        uiViewController.onCodeDetected = onCodeDetected
    }
}

private final class CameraSessionBox: @unchecked Sendable {
    let session = AVCaptureSession()
}

private final class CameraQRViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCodeDetected: ((String) -> Void)?

    private let sessionBox = CameraSessionBox()
    private let sessionQueue = DispatchQueue(label: "com.rohanpandula.rssscroller.qr-camera", qos: .userInitiated)
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var didConfigure = false
    private var didEmit = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        let layer = AVCaptureVideoPreviewLayer(session: sessionBox.session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.addSublayer(layer)
        previewLayer = layer

        configureAndStart()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        guard didConfigure else { return }
        let box = sessionBox
        sessionQueue.async {
            if !box.session.isRunning {
                box.session.startRunning()
            }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        let box = sessionBox
        sessionQueue.async {
            if box.session.isRunning {
                box.session.stopRunning()
            }
        }
    }

    private func configureAndStart() {
        guard !didConfigure else { return }
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device) else {
            return
        }
        let session = sessionBox.session
        session.beginConfiguration()
        if session.canAddInput(input) {
            session.addInput(input)
        }
        let output = AVCaptureMetadataOutput()
        if session.canAddOutput(output) {
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: sessionQueue)
            if output.availableMetadataObjectTypes.contains(.qr) {
                output.metadataObjectTypes = [.qr]
            }
        }
        session.commitConfiguration()
        didConfigure = true

        let box = sessionBox
        sessionQueue.async {
            box.session.startRunning()
        }
    }

    nonisolated func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard let readable = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              readable.type == .qr,
              let value = readable.stringValue,
              !value.isEmpty else {
            return
        }
        let box = sessionBox
        Task { @MainActor [weak self] in
            guard let self, !self.didEmit else { return }
            self.didEmit = true
            self.sessionQueue.async {
                if box.session.isRunning {
                    box.session.stopRunning()
                }
            }
            self.onCodeDetected?(value)
        }
    }
}
#endif

// MARK: - Pair Another Device Sheet (Settings)

struct PairDeviceSheet: View {
    @Environment(ScrollerStore.self) private var store
    @Environment(\.classicPalette) private var palette
    @Environment(\.dismiss) private var dismiss

    @State private var pairingCode: PairingCodeResponse?
    @State private var expiresDate: Date?
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var copied = false
    @State private var now = Date()

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                if isLoading && pairingCode == nil {
                    Spacer()
                    ProgressView("Generating one-time QR code…")
                    Spacer()
                } else if let pairingCode {
                    Spacer(minLength: 8)
                    QRCodeImageView(payload: pairingCode.webLink, size: 230)

                    VStack(spacing: 6) {
                        Text("Scan with your iPhone, iPad, or Mac")
                            .font(.headline)
                            .foregroundStyle(palette.titleUnread)
                        Text("Single-use code · \(countdownText)")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(isExpired ? .red : palette.metadata)
                    }

                    Text("The code expires automatically and can only be redeemed once. Your permanent API keys never appear in the QR code.")
                        .font(.footnote)
                        .foregroundStyle(palette.snippet)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)

                    HStack(spacing: 12) {
                        Button {
                            PairingClipboard.copy(pairingCode.webLink)
                            copied = true
                            Task {
                                try? await Task.sleep(for: .seconds(2))
                                copied = false
                            }
                        } label: {
                            Label(copied ? "Copied" : "Copy Pairing Link", systemImage: copied ? "checkmark" : "doc.on.doc")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(palette.accent)
                        .disabled(isExpired)

                        Button {
                            Task { await generateCode() }
                        } label: {
                            Label("Refresh", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(.bordered)
                        .disabled(isLoading)
                    }
                    .padding(.horizontal, 24)
                    Spacer()
                } else {
                    Spacer()
                    VStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.largeTitle)
                            .foregroundStyle(.orange)
                        Text(errorMessage ?? "Unable to create a pairing code.")
                            .font(.subheadline)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(palette.snippet)
                        Button("Try Again") {
                            Task { await generateCode() }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(palette.accent)
                    }
                    .padding(24)
                    Spacer()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(palette.background)
            .navigationTitle("Pair Another Device")
            .inlineNavigationBarTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                if pairingCode == nil {
                    await generateCode()
                }
            }
            .onReceive(timer) { tick in
                now = tick
            }
        }
    }

    private var remainingSeconds: Int {
        guard let expiresDate else { return 0 }
        return max(0, Int(expiresDate.timeIntervalSince(now)))
    }

    private var isExpired: Bool {
        expiresDate != nil && remainingSeconds == 0
    }

    private var countdownText: String {
        if isExpired { return "Expired" }
        let m = remainingSeconds / 60
        let s = remainingSeconds % 60
        return String(format: "Expires in %d:%02d", m, s)
    }

    private func generateCode() async {
        isLoading = true
        errorMessage = nil
        copied = false
        defer { isLoading = false }
        do {
            let response = try await store.createPairingCode(ttlSeconds: 600)
            pairingCode = response
            let iso = ISO8601DateFormatter()
            expiresDate = iso.date(from: response.expiresAt) ?? Date().addingTimeInterval(TimeInterval(response.ttlSeconds))
            now = Date()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
