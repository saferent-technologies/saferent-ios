//
//  CameraPicker.swift
//  SafeRent
//
//  Live camera only (no gallery): property photos, document scans, request / tour videos.
//  Uses the system camera (UIImagePickerController). Asks through our sheet before iOS asks.
//

import SwiftUI
import CoreMedia
import UIKit
import AVFoundation
import UniformTypeIdentifiers

enum CameraPermission {
    static var status: AVAuthorizationStatus { AVCaptureDevice.authorizationStatus(for: .video) }
    static var needsAsk: Bool { status == .notDetermined }
    static var allowed: Bool { status == .authorized }
    static func request() async -> Bool { await AVCaptureDevice.requestAccess(for: .video) }
}

struct CameraPicker: UIViewControllerRepresentable {
    enum Mode { case photo, video(maxSeconds: Int) }
    var mode: Mode = .photo
    let onPhoto: (Data) -> Void
    var onVideo: ((URL, Int) -> Void)? = nil
    let onCancel: () -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let p = UIImagePickerController()
        p.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        p.delegate = context.coordinator
        switch mode {
        case .photo:
            p.mediaTypes = [UTType.image.identifier]
            if p.sourceType == .camera { p.cameraCaptureMode = .photo }
        case .video(let max):
            p.mediaTypes = [UTType.movie.identifier]
            p.videoMaximumDuration = TimeInterval(max)
            p.videoQuality = .typeHigh
            if p.sourceType == .camera { p.cameraCaptureMode = .video }
        }
        return p
    }

    func updateUIViewController(_ vc: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ p: CameraPicker) { parent = p }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let url = info[.mediaURL] as? URL {
                // load(.duration) (the old .duration property is deprecated since iOS 16).
                let onVideo = parent.onVideo
                Task {
                    let d = (try? await AVURLAsset(url: url).load(.duration)) ?? .zero
                    onVideo?(url, Int(CMTimeGetSeconds(d).rounded()))
                }
                return
            }
            if let img = info[.originalImage] as? UIImage, let data = ImageTools.jpeg(img) { parent.onPhoto(data) } else { parent.onCancel() }
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.onCancel() }
    }
}

enum ImageTools {
    /// Longest side ≤ 1920 px, JPEG 0.82.
    static func jpeg(_ image: UIImage, maxSide: CGFloat = 1920, quality: CGFloat = 0.82) -> Data? {
        let s = image.size
        let scale = min(1, maxSide / max(s.width, s.height))
        let target = CGSize(width: (s.width * scale).rounded(), height: (s.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: target, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: target)) }
        return resized.jpegData(compressionQuality: quality)
    }
}

enum VideoTools {
    /// .mov from the camera → .mp4 (H.264), 1080p max. Returns the file data.
    static func mp4(_ url: URL, preset: String = AVAssetExportPreset1920x1080) async -> Data? {
        let asset = AVURLAsset(url: url)
        guard let export = AVAssetExportSession(asset: asset, presetName: preset) else { return try? Data(contentsOf: url) }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("saferent-\(UUID().uuidString).mp4")
        export.outputURL = out
        export.outputFileType = .mp4
        export.shouldOptimizeForNetworkUse = true
        await export.export()
        defer { try? FileManager.default.removeItem(at: out) }
        return export.status == .completed ? try? Data(contentsOf: out) : try? Data(contentsOf: url)
    }
}

/// Opens the camera after our explanation sheet (first time only).
struct CameraGate: ViewModifier {
    @Binding var isPresented: Bool
    var mode: CameraPicker.Mode = .photo
    let onPhoto: (Data) -> Void
    var onVideo: ((URL, Int) -> Void)? = nil
    @State private var ask = false
    @State private var open = false
    @State private var denied = false

    func body(content: Content) -> some View {
        content
            .onChange(of: isPresented) { _, v in
                guard v else { return }
                if CameraPermission.allowed { open = true }
                else if CameraPermission.needsAsk { ask = true }
                else { denied = true; isPresented = false }
            }
            .sheet(isPresented: $ask) {
                PermissionSheet(systemImage: "camera.fill", title: Str.permission_camera_title,
                                message: Str.permission_camera_body,
                                onAllow: {
                                    ask = false
                                    Task { if await CameraPermission.request() { open = true } else { isPresented = false } }
                                },
                                onNotNow: { ask = false; isPresented = false })
            }
            .fullScreenCover(isPresented: $open) {
                CameraPicker(mode: mode,
                             onPhoto: { d in open = false; isPresented = false; onPhoto(d) },
                             onVideo: { u, s in open = false; isPresented = false; onVideo?(u, s) },
                             onCancel: { open = false; isPresented = false })
                    .ignoresSafeArea()
            }
            .alert(Str.camera_unavailable, isPresented: $denied) {
                Button(Str.ok, role: .cancel) {}
                Button("Settings") { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }
            }
    }
}

extension View {
    func camera(isPresented: Binding<Bool>, mode: CameraPicker.Mode = .photo, onPhoto: @escaping (Data) -> Void, onVideo: ((URL, Int) -> Void)? = nil) -> some View {
        modifier(CameraGate(isPresented: isPresented, mode: mode, onPhoto: onPhoto, onVideo: onVideo))
    }
}
