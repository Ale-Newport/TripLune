import AVFoundation
import ImageIO
import LocalAuthentication
import PassKit
import PDFKit
import QuickLook
import SwiftData
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import Vision
import VisionKit

// MARK: - Kinds

/// Document kinds in the offline vault. Sensitive kinds can be locked behind Face ID / passcode.
nonisolated enum VaultKind: String, CaseIterable, Identifiable, Sendable {
    case boarding_pass, ticket, confirmation, insurance, passport_copy, visa, id_card, receipt, other

    var id: String { rawValue }

    init(raw: String) {
        self = VaultKind(rawValue: raw) ?? (raw == "email" ? .confirmation : .other)
    }

    var label: LocalizedStringKey {
        switch self {
        case .boarding_pass: "Boarding pass"; case .ticket: "Ticket"; case .confirmation: "Confirmation"
        case .insurance: "Insurance"; case .passport_copy: "Passport copy"; case .visa: "Visa"; case .id_card: "ID card"
        case .receipt: "Receipt"; case .other: "Other"
        }
    }

    var symbol: String {
        switch self {
        case .boarding_pass: "airplane.departure"; case .ticket: "ticket.fill"; case .confirmation: "checkmark.seal.fill"
        case .insurance: "cross.case.fill"; case .passport_copy: "person.text.rectangle.fill"; case .visa: "globe.badge.chevron.backward"
        case .id_card: "person.crop.rectangle.fill"; case .receipt: "receipt.fill"; case .other: "doc.fill"
        }
    }

    var tint: Color {
        switch self {
        case .boarding_pass: EventKind.flight.color; case .ticket: EventKind.activity.color; case .confirmation: Lune.lagoon
        case .insurance: Lune.coral; case .passport_copy, .visa, .id_card: Lune.accent; case .receipt: Lune.gold; case .other: .gray
        }
    }

    var isSensitive: Bool { [.passport_copy, .visa, .id_card, .insurance].contains(self) }

    /// Best guess from a file name (the user can change it).
    static func guess(filename: String, contentType: String) -> VaultKind {
        let n = filename.lowercased()
        if contentType == "application/vnd.apple.pkpass" || n.hasSuffix(".pkpass") { return n.contains("board") || n.contains("flight") ? .boarding_pass : .ticket }
        if n.contains("boarding") { return .boarding_pass }
        if n.contains("passport") { return .passport_copy }
        if n.contains("visa") || n.contains("esta") || n.contains("eta") { return .visa }
        if n.contains("insurance") || n.contains("policy") { return .insurance }
        if n.contains("ticket") || n.contains("e-ticket") { return .ticket }
        if n.contains("receipt") || n.contains("invoice") { return .receipt }
        if n.contains("confirm") || n.contains("booking") || n.contains("reservation") { return .confirmation }
        return .other
    }
}

enum VaultFileType {
    static let pkpassMIME = "application/vnd.apple.pkpass"

    static func isPass(_ doc: TripDocument) -> Bool {
        doc.contentType == pkpassMIME || doc.filename.lowercased().hasSuffix(".pkpass")
    }

    static func symbol(for doc: TripDocument) -> String {
        if isPass(doc) { return "wallet.pass.fill" }
        if doc.contentType == "application/pdf" { return "doc.richtext.fill" }
        if doc.contentType.hasPrefix("image/") { return "photo.fill" }
        if doc.contentType == "message/rfc822" { return "envelope.fill" }
        if doc.contentType.hasPrefix("text/") { return "doc.text.fill" }
        return "doc.fill"
    }

    static func mimeType(for url: URL) -> String {
        if url.pathExtension.lowercased() == "pkpass" { return pkpassMIME }
        if url.pathExtension.lowercased() == "eml" { return "message/rfc822" }
        return UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
    }

    /// File name with an extension matching the content type, safe for the file system.
    static func filename(for doc: TripDocument) -> String {
        var base = doc.filename.isEmpty ? doc.title : doc.filename
        base = base.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        if base.isEmpty { base = "Document" }
        if (base as NSString).pathExtension.isEmpty {
            let ext = doc.contentType == pkpassMIME ? "pkpass" : (UTType(mimeType: doc.contentType)?.preferredFilenameExtension ?? "dat")
            base += "." + ext
        }
        return base
    }

    static var importableTypes: [UTType] {
        var types: [UTType] = [.pdf, .image, .plainText, .html, .emailMessage]
        if let pass = UTType("com.apple.pkpass") { types.append(pass) }
        return types
    }
}

// MARK: - Lock

enum VaultLock {
    static let defaultsKey = "vaultLockSensitive"
    static var isEnabled: Bool { UserDefaults.standard.object(forKey: defaultsKey) as? Bool ?? true }

    static func needsUnlock(_ doc: TripDocument) -> Bool { isEnabled && VaultKind(raw: doc.kindRaw).isSensitive }

    enum Outcome { case unlocked, cancelled, noPasscode }

    /// Face ID / Touch ID with passcode fallback. Devices without a passcode can't be protected: they open, with a note.
    static func authenticate(reason: String) async -> Outcome {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { return .noPasscode }
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) ? .unlocked : .cancelled
        } catch {
            return .cancelled
        }
    }

    static var biometryName: LocalizedStringKey {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        default: return "your passcode"
        }
    }
}

// MARK: - Files

enum VaultFiles {
    static var openDirectory: URL { FileManager.default.temporaryDirectory.appendingPathComponent("vault-open", isDirectory: true) }

    /// Writes a protected temporary copy for QuickLook/sharing. Removed when the preview closes.
    static func temporaryCopy(of doc: TripDocument) throws -> URL {
        guard let data = doc.data else { throw CocoaError(.fileNoSuchFile) }
        let folder = openDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(VaultFileType.filename(for: doc))
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }

    static func discard(_ url: URL?) {
        guard let url, url.path.hasPrefix(openDirectory.path) else { return }
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    private static var cleaned = false

    /// Removes temporary copies left behind by a previous launch (e.g. if the app quit while a preview was open).
    static func cleanUpLeftoversOnce() {
        guard !cleaned else { return }
        cleaned = true
        try? FileManager.default.removeItem(at: openDirectory)
    }

    /// Reads a user-picked file (security-scoped URL from the Files picker).
    static func read(_ url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try Data(contentsOf: url)
    }

    static func byteCount(_ doc: TripDocument) -> String? {
        guard let n = doc.data?.count else { return nil }
        return ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file)
    }
}

// MARK: - Images, PDFs and on-device OCR

enum VaultImaging {
    /// One PDF page per scanned image (JPEG-compressed to keep documents small).
    static func pdf(from images: [UIImage]) -> Data {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        return renderer.pdfData { ctx in
            for image in images {
                let scaled = downscaled(image, maxSide: 2000)
                let page = CGRect(origin: .zero, size: scaled.size)
                ctx.beginPage(withBounds: page, pageInfo: [:])
                if let data = scaled.jpegData(compressionQuality: 0.75), let jpeg = UIImage(data: data) {
                    jpeg.draw(in: page)
                } else {
                    scaled.draw(in: page)
                }
            }
        }
    }

    static func downscaled(_ image: UIImage, maxSide: CGFloat) -> UIImage {
        let side = max(image.size.width, image.size.height)
        guard side > maxSide else { return image }
        let scale = maxSide / side
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }

    static func jpeg(_ data: Data, maxSide: CGFloat = 2400) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        return downscaled(image, maxSide: maxSide).jpegData(compressionQuality: 0.8)
    }

    /// Small preview for the vault grid (images and first PDF page).
    static func thumbnail(for doc: TripDocument, side: CGFloat = 160) -> UIImage? {
        guard let data = doc.data else { return nil }
        if doc.contentType.hasPrefix("image/") {
            return UIImage(data: data)?.preparingThumbnail(of: CGSize(width: side * 2, height: side * 2))
        }
        if doc.contentType == "application/pdf", let page = PDFDocument(data: data)?.page(at: 0) {
            return page.thumbnail(of: CGSize(width: side * 2, height: side * 2), for: .mediaBox)
        }
        return nil
    }
}

/// On-device text recognition (Vision). Nothing leaves the phone here; the text is only sent if the user imports it.
nonisolated enum OnDeviceOCR {
    static func recognize(_ images: [Data]) async throws -> String {
        try await Task.detached(priority: .userInitiated) { try recognizeNow(images) }.value
    }

    static func recognizeNow(_ images: [Data]) throws -> String {
        var pages: [String] = []
        for data in images {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { continue }
            let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            let raw = (props?[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value ?? 1
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.automaticallyDetectsLanguage = true
            let handler = VNImageRequestHandler(cgImage: image, orientation: CGImagePropertyOrientation(rawValue: raw) ?? .up)
            try handler.perform([request])
            let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            pages.append(lines.joined(separator: "\n"))
        }
        return pages.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Camera access + document scanner

enum CameraAccess {
    enum State { case allowed, denied, unavailable }

    static func request() async -> State {
        guard VNDocumentCameraViewController.isSupported else { return .unavailable }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return .allowed
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .video) ? .allowed : .denied
        default: return .denied
        }
    }
}

/// VisionKit document camera (auto edge detection, perspective correction, multi-page).
struct VaultDocumentScanner: UIViewControllerRepresentable {
    var onFinish: ([UIImage]) -> Void
    var onCancel: () -> Void

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish, onCancel: onCancel) }

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let onFinish: ([UIImage]) -> Void
        let onCancel: () -> Void

        init(onFinish: @escaping ([UIImage]) -> Void, onCancel: @escaping () -> Void) {
            self.onFinish = onFinish
            self.onCancel = onCancel
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            onFinish((0..<scan.pageCount).map { scan.imageOfPage(at: $0) })
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { onCancel() }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) { onCancel() }
    }
}

// MARK: - Wallet + share sheets

struct VaultPass: Identifiable {
    let id = UUID()
    let pass: PKPass
}

/// Shows a .pkpass with Apple's "Add to Apple Wallet" sheet.
struct VaultAddPassSheet: UIViewControllerRepresentable {
    let pass: PKPass
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIViewController {
        guard let controller = PKAddPassesViewController(pass: pass) else { return UIViewController() }
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator { dismiss() } }

    final class Coordinator: NSObject, PKAddPassesViewControllerDelegate {
        let done: () -> Void
        init(done: @escaping () -> Void) { self.done = done }
        func addPassesViewControllerDidFinish(_ controller: PKAddPassesViewController) { done() }
    }
}

struct VaultShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

/// System share sheet for a temporary copy (deleted afterwards).
struct VaultActivitySheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in VaultFiles.discard(url) }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

// MARK: - Opening documents (QuickLook / Wallet, with the lock)

/// Attach to any screen that opens documents: set the binding to a document and it unlocks (if sensitive) and
/// shows it in QuickLook, or in the Wallet sheet for passes. Works fully offline.
struct VaultOpenModifier: ViewModifier {
    @Binding var request: TripDocument?
    @Environment(AppState.self) private var appState
    @State private var previewURL: URL?
    @State private var pass: VaultPass?

    func body(content: Content) -> some View {
        content
            .quickLookPreview($previewURL)
            .sheet(item: $pass) { item in VaultAddPassSheet(pass: item.pass).ignoresSafeArea() }
            .onChange(of: request) { _, doc in
                guard let doc else { return }
                request = nil
                Task { await open(doc) }
            }
            .onChange(of: previewURL) { old, new in
                if new == nil { VaultFiles.discard(old) }
            }
    }

    private func open(_ doc: TripDocument) async {
        if VaultLock.needsUnlock(doc) {
            switch await VaultLock.authenticate(reason: String(localized: "Unlock “\(doc.title)”")) {
            case .unlocked: break
            case .cancelled: return
            case .noPasscode:
                appState.show(String(localized: "Set a device passcode to protect sensitive documents"), symbol: "lock.open.fill")
            }
        }
        guard doc.data != nil else {
            appState.show(String(localized: "This document isn't stored on this device"), symbol: "icloud.slash", error: true)
            return
        }
        if VaultFileType.isPass(doc), PKAddPassesViewController.canAddPasses(), let data = doc.data, let p = try? PKPass(data: data) {
            pass = VaultPass(pass: p)
            return
        }
        do {
            previewURL = try VaultFiles.temporaryCopy(of: doc)
        } catch {
            appState.show(String(localized: "Couldn't open the document"), symbol: "exclamationmark.triangle.fill", error: true)
        }
    }
}

extension View {
    func vaultOpener(_ request: Binding<TripDocument?>) -> some View { modifier(VaultOpenModifier(request: request)) }
}

/// Small tappable chip for a document linked to a booking/event (one tap opens it offline).
struct VaultDocumentChip: View {
    let document: TripDocument
    let open: (TripDocument) -> Void

    var body: some View {
        let kind = VaultKind(raw: document.kindRaw)
        Button { open(document) } label: {
            HStack(spacing: 6) {
                Image(systemName: VaultLock.needsUnlock(document) ? "lock.fill" : kind.symbol)
                Text(document.title).lineLimit(1)
                if document.data != nil {
                    Image(systemName: "arrow.down.circle.fill").foregroundStyle(Lune.lagoon)
                        .accessibilityHidden(true)
                }
            }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10).padding(.vertical, 6)
            .foregroundStyle(kind.tint)
            .background(kind.tint.opacity(0.12), in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Open \(document.title)"))
        .accessibilityValue(document.data != nil ? Text("Available offline") : Text("Not on this device"))
    }
}

/// "Available offline" badge.
struct OfflineBadge: View {
    var body: some View {
        Label("Available offline", systemImage: "arrow.down.circle.fill")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(Lune.lagoon)
            .labelStyle(.titleAndIcon)
    }
}
