// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(iOS)
import AVFoundation
import SwiftUI
import UIKit
#endif

/// Whether the camera can be used to scan, as the scanner screen needs to know.
enum CameraAccess: Equatable {
    /// The user was not asked yet.
    case undetermined
    /// The user allowed the camera.
    case granted
    /// The user denied the camera, or it is restricted on this device.
    case denied
    /// The device has no camera (for example the simulator or a Mac).
    case unavailable

    /// The current state.
    @MainActor
    static var current: CameraAccess {
        #if os(iOS)
        guard AVCaptureDevice.default(for: .video) != nil else { return .unavailable }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return .granted
        case .notDetermined: return .undetermined
        case .denied, .restricted: return .denied
        @unknown default: return .denied
        }
        #else
        return .unavailable
        #endif
    }

    /// Asks the user for the camera when they were not asked yet; returns the resulting state.
    @MainActor
    static func request() async -> CameraAccess {
        #if os(iOS)
        guard current == .undetermined else { return current }
        let granted = await AVCaptureDevice.requestAccess(for: .video)
        return granted ? .granted : current
        #else
        return .unavailable
        #endif
    }
}

#if os(iOS)
/// The camera preview that reports the text of the QR codes it sees, built on
/// `AVCaptureMetadataOutput`. It runs while `isActive` is true and stops otherwise, so a
/// detected code pauses scanning until the screen resumes it.
struct QRScannerView: UIViewRepresentable {
    /// Whether the camera runs and codes are reported.
    let isActive: Bool
    /// Called on the main actor with the text of each QR code seen.
    let onCode: @MainActor (String) -> Void

    /// Creates the controller that owns the capture session.
    func makeCoordinator() -> QRCaptureController {
        QRCaptureController()
    }

    /// Creates the preview view attached to the capture session.
    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = context.coordinator.session
        view.previewLayer.videoGravity = .resizeAspectFill
        view.backgroundColor = .black
        return view
    }

    /// Passes the callback and starts or stops the session.
    func updateUIView(_ view: PreviewView, context: Context) {
        let controller = context.coordinator
        controller.onCode = onCode
        controller.isReporting = isActive
        if isActive {
            controller.start()
        } else {
            controller.stop()
        }
    }

    /// Stops the session when the view goes away.
    static func dismantleUIView(_ view: PreviewView, coordinator: QRCaptureController) {
        coordinator.isReporting = false
        coordinator.stop()
    }

    /// A view whose layer is the camera preview.
    final class PreviewView: UIView {
        /// Makes the layer an `AVCaptureVideoPreviewLayer`.
        override class var layerClass: AnyClass {
            AVCaptureVideoPreviewLayer.self
        }

        /// The layer as a preview layer.
        var previewLayer: AVCaptureVideoPreviewLayer {
            // The layer class is set above, so the cast cannot fail.
            layer as! AVCaptureVideoPreviewLayer
        }
    }
}

/// Owns the capture session of the scanner. The session is configured, started, and stopped on
/// a private serial queue; detected codes arrive on the main queue.
final class QRCaptureController: NSObject, AVCaptureMetadataOutputObjectsDelegate, @unchecked Sendable {
    /// The capture session shown by the preview.
    let session = AVCaptureSession()
    /// Called with the text of each QR code seen while reporting. Main actor only.
    var onCode: (@MainActor (String) -> Void)?
    /// Whether detected codes are passed on. Main actor only.
    var isReporting = false

    private let queue = DispatchQueue(label: "MagHop.QRScanner")
    /// Whether the session has its input and output. Session queue only.
    private var isConfigured = false

    /// Configures the session when needed and starts it.
    func start() {
        queue.async {
            if !self.isConfigured {
                self.isConfigured = self.configure()
            }
            if self.isConfigured, !self.session.isRunning {
                self.session.startRunning()
            }
        }
    }

    /// Stops the session.
    func stop() {
        queue.async {
            if self.session.isRunning {
                self.session.stopRunning()
            }
        }
    }

    /// Adds the camera input and the QR metadata output; false when the camera cannot be used.
    private func configure() -> Bool {
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device) else { return false }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        guard session.canAddInput(input) else { return false }
        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else { return false }
        session.addOutput(output)
        guard output.availableMetadataObjectTypes.contains(.qr) else { return false }
        output.metadataObjectTypes = [.qr]
        output.setMetadataObjectsDelegate(self, queue: .main)
        return true
    }

    /// Passes on the text of the first readable QR code; delivered on the main queue.
    func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        let texts = metadataObjects.compactMap { ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }
        guard let text = texts.first else { return }
        MainActor.assumeIsolated {
            guard self.isReporting else { return }
            self.onCode?(text)
        }
    }
}
#endif
