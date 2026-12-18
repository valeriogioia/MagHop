// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CoreGraphics
import ImageIO
import MessengerCore
import SwiftUI

/// Crop Photo (`mvp-profile-photo-*`, `mvp-profile-edit-*`): the picked photo in a square with a
/// circular mask. Drag to pan, pinch or use the slider to zoom, the arrow buttons move the photo
/// a step, Reset returns to the largest centered crop. The circle always stays covered (see
/// `ProfilePhotoCrop`). Cancel changes nothing; Use Photo commits the crop.
///
/// VoiceOver: the photo is one adjustable element (swipe up or down to zoom) with Move left,
/// Move right, Move up, Move down and Reset actions; the buttons are named too.
struct ProfilePhotoCropView: View {
    /// The upright, private source.
    let source: ProfilePhotoSource
    /// Cancel: nothing changes.
    let onCancel: () -> Void
    /// Use Photo, with the crop.
    let onUse: (ProfilePhotoCrop) -> Void

    /// The committed crop.
    @ViewState private var crop: ProfilePhotoCrop
    /// The crop at the start of the current gesture.
    @ViewState private var gestureStart: ProfilePhotoCrop?
    /// The decoded source, once.
    @ViewState private var image: CGImage?

    /// Inset of the circle inside the square.
    private static let circleInset: CGFloat = 20

    /// Creates the screen with a starting crop (Reset for a new photo, the saved one for Adjust Crop).
    init(source: ProfilePhotoSource, crop: ProfilePhotoCrop, onCancel: @escaping () -> Void, onUse: @escaping (ProfilePhotoCrop) -> Void) {
        self.source = source
        self.onCancel = onCancel
        self.onUse = onUse
        _crop = ViewState(initialValue: crop.clamped(to: source.pixelSize))
        let decoded = CGImageSourceCreateWithData(source.data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
        _image = ViewState(initialValue: decoded)
    }

    /// The bar, the photo, and the controls.
    var body: some View {
        VStack(spacing: 0) {
            bar
            ScrollView {
                VStack(spacing: 22) {
                    photo
                    controls
                }
                .padding(.bottom, 24)
            }
        }
        .background(MagHopSurface.background.ignoresSafeArea())
    }

    // MARK: - Bar

    /// Cancel, the title, and Use Photo.
    private var bar: some View {
        HStack {
            Button("Cancel", action: onCancel)
                .font(.body)
            Spacer()
            Text("Crop Photo")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button("Use Photo") {
                onUse(crop)
            }
            .font(.body.weight(.semibold))
        }
        .foregroundStyle(MagHopThemedStyle.accent)
        .padding(.horizontal, 20)
        .frame(minHeight: 52)
    }

    // MARK: - Photo

    /// The square with the photo, the dimmed corners and the circle.
    private var photo: some View {
        GeometryReader { geometry in
            let side = geometry.size.width
            let diameter = max(1, side - 2 * Self.circleInset)
            Color.black
                .overlay(alignment: .topLeading) {
                    if let image {
                        placed(image, side: side, diameter: diameter)
                    }
                }
                .overlay {
                    Rectangle()
                        .fill(Color.black.opacity(0.35))
                        .mask {
                            Rectangle()
                                .overlay {
                                    Circle()
                                        .frame(width: diameter, height: diameter)
                                        .blendMode(.destinationOut)
                                }
                                .compositingGroup()
                        }
                }
                .overlay {
                    Circle()
                        .strokeBorder(Color.white.opacity(0.9), lineWidth: 1.5)
                        .frame(width: diameter, height: diameter)
                }
            .frame(width: side, height: side)
            .clipped()
            .contentShape(Rectangle())
            .gesture(dragGesture(diameter: diameter))
            .simultaneousGesture(zoomGesture)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Photo position")
            .accessibilityValue("Zoom \(Int((crop.zoom * 100).rounded())) percent")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: setZoom(crop.zoom + ProfilePhotoCrop.zoomStep)
                case .decrement: setZoom(crop.zoom - ProfilePhotoCrop.zoomStep)
                @unknown default: break
                }
            }
            .accessibilityAction(named: "Move left") { move(.left) }
            .accessibilityAction(named: "Move right") { move(.right) }
            .accessibilityAction(named: "Move up") { move(.up) }
            .accessibilityAction(named: "Move down") { move(.down) }
            .accessibilityAction(named: "Reset") { reset() }
        }
        .aspectRatio(1, contentMode: .fit)
    }

    /// The photo scaled so that the crop square fills the circle.
    private func placed(_ image: CGImage, side: CGFloat, diameter: CGFloat) -> some View {
        let rect = crop.rect(in: source.pixelSize)
        let scale = diameter / max(rect.width, 1)
        let origin = (side - diameter) / 2
        return Image(decorative: image, scale: 1)
            .resizable()
            .interpolation(.high)
            .frame(width: source.pixelSize.width * scale, height: source.pixelSize.height * scale)
            .offset(x: origin - rect.minX * scale, y: origin - rect.minY * scale)
    }

    /// Drag to pan: the photo follows the finger.
    private func dragGesture(diameter: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                let start = gestureStart ?? crop
                gestureStart = start
                crop = start.panned(by: value.translation, diameter: Double(diameter), in: source.pixelSize)
            }
            .onEnded { _ in
                gestureStart = nil
            }
    }

    /// Pinch to zoom around the same center.
    private var zoomGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                let start = gestureStart ?? crop
                gestureStart = start
                crop = start.zoomed(to: start.zoom * value.magnification, in: source.pixelSize)
            }
            .onEnded { _ in
                gestureStart = nil
            }
    }

    // MARK: - Controls

    /// The hint, the zoom slider, the arrows, and Reset.
    private var controls: some View {
        VStack(spacing: 18) {
            Text("Drag to position your photo inside the circle.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Image(systemName: "minus")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Slider(value: Binding(
                    get: { crop.zoomFraction },
                    set: { setZoom(1 + $0 * (ProfilePhotoCrop.maximumZoom - 1)) }
                ), in: 0...1)
                .accessibilityLabel("Zoom")
                .accessibilityValue("\(Int((crop.zoom * 100).rounded())) percent")
                Image(systemName: "plus")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            HStack(spacing: 10) {
                arrow(.left, symbol: "arrow.left", label: "Move photo left")
                arrow(.up, symbol: "arrow.up", label: "Move photo up")
                arrow(.down, symbol: "arrow.down", label: "Move photo down")
                arrow(.right, symbol: "arrow.right", label: "Move photo right")
            }
            Button("Reset", action: reset)
                .font(.body.weight(.semibold))
                .foregroundStyle(MagHopThemedStyle.accent)
                .frame(minHeight: MagHopStyle.minimumTarget)
        }
        .padding(.horizontal, MagHopStyle.screenInset)
    }

    /// A round position button.
    private func arrow(_ direction: ProfilePhotoCrop.Direction, symbol: String, label: String) -> some View {
        Button {
            move(direction)
        } label: {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
                .background(MagHopSurface.group, in: Circle())
                .overlay(Circle().strokeBorder(Color.secondary.opacity(0.25), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    // MARK: - Actions

    /// Moves the photo one step.
    private func move(_ direction: ProfilePhotoCrop.Direction) {
        crop = crop.moved(direction, in: source.pixelSize)
    }

    /// Sets the zoom, within range.
    private func setZoom(_ zoom: Double) {
        crop = crop.zoomed(to: zoom, in: source.pixelSize)
    }

    /// The largest centered crop.
    private func reset() {
        crop = ProfilePhotoCrop.initial.clamped(to: source.pixelSize)
    }
}
