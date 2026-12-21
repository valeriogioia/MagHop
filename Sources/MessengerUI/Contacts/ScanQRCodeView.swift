// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import RNSKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// "Scan QR code" (`mvp-add` second screen, `mvp-save` unsupported QR and camera access off).
///
/// Camera access is requested when the screen opens. A code with an LXMF address (see
/// `ContactQRCode`) pauses scanning and opens Review contact, which shows the full address for
/// confirmation; scanning resumes on return. Any other code is inert: a notice asks for another
/// code and the scanner keeps running. With the camera denied the screen offers iOS Settings,
/// Find by name, and Enter LXMF address; without a camera (simulator, Mac) only the last two.
struct ScanQRCodeView: View {
    let contacts: ContactsModel
    /// Opens the conversation with a destination.
    let onOpenConversation: (Data) -> Void

    @ViewState private var access = CameraAccess.current
    @ViewState private var notice: String?
    @ViewState private var lastPayload: String?
    @ViewState private var reviewing: Data?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    /// The scanner, or the screen that explains why it cannot run.
    var body: some View {
        Group {
            switch access {
            case .undetermined, .granted:
                scanner
            case .denied:
                cameraOff
            case .unavailable:
                cameraUnavailable
            }
        }
        .task {
            access = await CameraAccess.request()
        }
        .onChange(of: scenePhase) { _, phase in
            // Returning from iOS Settings: pick up a changed permission without asking again.
            if phase == .active, access != .undetermined {
                access = CameraAccess.current
            }
        }
        .navigationDestination(item: $reviewing) { destination in
            ReviewContactView(contacts: contacts, destination: destination, onOpenConversation: onOpenConversation)
        }
    }

    // MARK: - States

    /// The viewfinder with the notice of an unsupported code.
    private var scanner: some View {
        ContactScreen(title: "Scan QR code", message: "Place one LXMF code inside the frame.") {
            viewfinder
            if let notice {
                ContactCallout(systemImage: "exclamationmark.triangle", text: notice)
            }
        } footer: {
            NavigationLink {
                EnterAddressView(contacts: contacts, purpose: .reviewContact, onOpenConversation: onOpenConversation)
            } label: {
                QuietButtonLabel(title: "Enter address instead")
            }
            .buttonStyle(.plain)
        }
    }

    /// Camera access denied: Settings, and the two other ways to add a contact.
    private var cameraOff: some View {
        ContactScreen(
            title: "Camera access is off",
            message: "Allow camera access in iOS Settings to scan a contact’s QR code.",
            hero: "qrcode.viewfinder"
        ) {
            alternatives
        } footer: {
            MagHopPrimaryButton(title: "Open Settings") {
                openSettings()
            }
        }
    }

    #if os(macOS)
    /// The Mac: no camera scanning; a picture or screenshot of the code instead (audit 13).
    private var cameraUnavailable: some View {
        ContactScreen(
            title: "Open QR image",
            message: "Choose a picture or screenshot of an LXMF code. You’ll review the address before saving it.",
            hero: "qrcode",
            barTitle: "Open QR image"
        ) {
            if let notice {
                ContactCallout(systemImage: "exclamationmark.triangle", text: notice)
            }
            alternatives
        } footer: {
            MagHopPrimaryButton(title: "Open QR Image…") {
                Task { await openImage() }
            }
        }
    }

    /// Reads the chosen picture's code into the same review as a scan.
    private func openImage() async {
        switch await MacFileSaver.chooseQRImage() {
        case .payload(let payload):
            lastPayload = nil
            handle(payload)
        case .noCode:
            lastPayload = nil
            show("This picture has no readable QR code. Try another picture.", for: "")
        case .cancelled:
            break
        }
    }
    #else
    /// No camera on this device: the two other ways to add a contact.
    private var cameraUnavailable: some View {
        ContactScreen(
            title: "Camera not available",
            message: "This device cannot scan QR codes. Find the contact by name or enter their LXMF address.",
            hero: "qrcode.viewfinder",
            barTitle: "Scan QR code"
        ) {
            alternatives
        }
    }
    #endif

    /// Find by name and Enter LXMF address.
    private var alternatives: some View {
        RowGroup {
            NavigationLink {
                FindByNameView(contacts: contacts, onOpenConversation: onOpenConversation)
            } label: {
                ContactRow(systemImage: "magnifyingglass", title: "Find by name")
            }
            .buttonStyle(.plain)
            ContactRowDivider()
            NavigationLink {
                EnterAddressView(contacts: contacts, purpose: .reviewContact, onOpenConversation: onOpenConversation)
            } label: {
                ContactRow(systemImage: "at", title: "Enter LXMF address")
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Viewfinder

    /// The square camera preview with the frame corners.
    private var viewfinder: some View {
        ZStack {
            LinearGradient(
                colors: [Color(white: 0.45), Color(white: 0.22)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            #if os(iOS)
            if access == .granted {
                QRScannerView(isActive: isScanning) { payload in
                    handle(payload)
                }
            }
            #endif
            ViewfinderCorners()
                .stroke(Color.white, style: StrokeStyle(lineWidth: 3, lineCap: .square))
                .padding(52)
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Camera viewfinder")
        .accessibilityHint(access == .granted ? "Point the camera at an LXMF QR code." : "Waiting for camera access.")
    }

    /// Whether the camera runs: allowed, on screen, and no code under review.
    private var isScanning: Bool {
        access == .granted && reviewing == nil && scenePhase == .active
    }

    // MARK: - Actions

    /// Reviews a valid address; explains, once per code, why another code was not used.
    private func handle(_ payload: String) {
        guard reviewing == nil else { return }
        switch contacts.scan(payload) {
        case .destination(let destination):
            notice = nil
            lastPayload = nil
            AccessibilityNotification.Announcement("LXMF address found.").post()
            reviewing = destination
        case .ownAddress:
            show("This code contains your own address. Scan someone else’s code.", for: payload)
        case .unsupported:
            show("This code does not contain a valid LXMF address. Try another code.", for: payload)
        }
    }

    /// Shows and announces a notice unless it is for the code seen last.
    private func show(_ text: String, for payload: String) {
        guard payload != lastPayload else { return }
        lastPayload = payload
        notice = text
        AccessibilityNotification.Announcement(text).post()
    }

    /// Opens the app's page in iOS Settings, where Camera can be turned on.
    private func openSettings() {
        #if canImport(UIKit)
        if let url = URL(string: UIApplication.openSettingsURLString) {
            openURL(url)
        }
        #endif
    }
}

/// The four corner marks of the scanner frame.
struct ViewfinderCorners: Shape {
    /// Length of each mark as a fraction of the side.
    var fraction: CGFloat = 0.13

    /// The eight segments of the corners.
    func path(in rect: CGRect) -> Path {
        let length = min(rect.width, rect.height) * fraction
        var path = Path()
        let corners: [(CGPoint, CGFloat, CGFloat)] = [
            (CGPoint(x: rect.minX, y: rect.minY), 1, 1),
            (CGPoint(x: rect.maxX, y: rect.minY), -1, 1),
            (CGPoint(x: rect.minX, y: rect.maxY), 1, -1),
            (CGPoint(x: rect.maxX, y: rect.maxY), -1, -1),
        ]
        for (point, dx, dy) in corners {
            path.move(to: CGPoint(x: point.x + dx * length, y: point.y))
            path.addLine(to: point)
            path.addLine(to: CGPoint(x: point.x, y: point.y + dy * length))
        }
        return path
    }
}

/// The words of the QR entry points: a camera scan on iOS, a picture of the code on the Mac,
/// which has no camera scanning (audit 13).
enum QRText {
    #if os(macOS)
    /// The row or link that opens the QR screen.
    static let entry = "Open QR image"
    /// The row's subtitle.
    static let entrySubtitle = "Choose a picture of their code"
    /// The row's symbol.
    static let symbol = "qrcode"
    #else
    /// The row or link that opens the QR screen.
    static let entry = "Scan QR code"
    /// The row's subtitle.
    static let entrySubtitle = "Use your device’s camera"
    /// The row's symbol.
    static let symbol = "qrcode.viewfinder"
    #endif
}
