import SwiftUI
import VisionKit
import Vision
import PDFKit

/// Legacy rows can contain absolute paths from a previous app container.
/// Only a scan named for this exact document may follow a container change.
enum VaultLocalFile {
    static func isLocal(_ raw: String) -> Bool {
        raw.hasPrefix("/") || raw.lowercased().hasPrefix("file:")
    }

    static func resolve(_ raw: String, documentID: UUID) throws -> URL? {
        guard isLocal(raw) else { return nil }
        let path: String
        if raw.hasPrefix("/") {
            path = raw
        } else {
            guard let parts = URLComponents(string: raw),
                  (parts.host ?? "").isEmpty, parts.user == nil, parts.port == nil,
                  parts.query == nil, parts.fragment == nil else { throw URLError(.badURL) }
            path = parts.path
        }
        guard path.hasPrefix("/"), !path.hasSuffix("/"), !path.contains("\0"),
              !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else {
            throw URLError(.badURL)
        }
        let manager = FileManager.default
        guard let documents = manager.urls(for: .documentDirectory, in: .userDomainMask).first else {
            throw URLError(.fileDoesNotExist)
        }
        let source = URL(fileURLWithPath: path, isDirectory: false)
        let name = source.lastPathComponent
        let parent = source.deletingLastPathComponent()
        let boundName = "Scan-\(documentID.uuidString).pdf"
        var candidate = documents.appendingPathComponent(name, isDirectory: false)
        #if DEBUG && targetEnvironment(simulator) && MILOOM_LAYOUT_PREVIEW
        if name.range(of: #"^miloom-sample-[0-9]+\.pdf$"#, options: .regularExpression) != nil,
           parent.path == manager.temporaryDirectory.path {
            candidate = source
        }
        #endif
        if parent.path != candidate.deletingLastPathComponent().path {
            guard parent.lastPathComponent == "Documents", name == boundName else {
                throw URLError(.fileDoesNotExist)
            }
        }
        let stem = source.deletingPathExtension().lastPathComponent
        if stem.lowercased().hasPrefix("scan-"), UUID(uuidString: String(stem.dropFirst(5))) != nil,
           name != boundName {
            throw URLError(.noPermissionsToReadFile)
        }
        let attributes = try manager.attributesOfItem(atPath: candidate.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              manager.isReadableFile(atPath: candidate.path) else {
            throw URLError(.noPermissionsToReadFile)
        }
        return candidate
    }
}

struct DocumentScannerView: UIViewControllerRepresentable {
    var onCancel: () -> Void
    var onComplete: ([UIImage]) -> Void
    var onError: (Error) -> Void

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let scannerViewController = VNDocumentCameraViewController()
        scannerViewController.delegate = context.coordinator
        return scannerViewController
    }

    func updateUIViewController(_ uiViewController: VNDocumentCameraViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        var parent: DocumentScannerView

        init(_ parent: DocumentScannerView) {
            self.parent = parent
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            var images: [UIImage] = []
            for pageIndex in 0..<scan.pageCount {
                let image = scan.imageOfPage(at: pageIndex)
                images.append(image)
            }
            parent.onComplete(images)
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            parent.onCancel()
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
            parent.onError(error)
        }
    }
}

class DocumentProcessor {
    static let shared = DocumentProcessor()
    
    // MARK: - OCR Text Extraction
    func extractText(from images: [UIImage]) async throws -> String {
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                var extractedText = ""
                
                for image in images {
                    guard let cgImage = image.cgImage else { continue }
                    
                    let requestHandler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                    let request = VNRecognizeTextRequest { request, error in
                        if let error = error {
                            AppDiagnostics.failure("documents", "ocr_recognition", error: error)
                            return
                        }
                        
                        guard let observations = request.results as? [VNRecognizedTextObservation] else { return }
                        
                        let pageText = observations.compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
                        extractedText += pageText + "\n"
                    }
                    
                    request.recognitionLevel = .accurate
                    request.usesLanguageCorrection = true
                    
                    do {
                        try requestHandler.perform([request])
                    } catch {
                        AppDiagnostics.failure("documents", "ocr_request", error: error)
                    }
                }
                
                continuation.resume(returning: extractedText)
            }
        }
    }
    
    // MARK: - Generate PDF
    func generatePDF(from images: [UIImage], filename: String = UUID().uuidString) -> URL? {
        let pdfMetaData = [
            kCGPDFContextCreator: "Miloom App",
            kCGPDFContextAuthor: "Entrepreneur"
        ]
        
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = pdfMetaData as [String: Any]
        
        let fileManager = FileManager.default
        guard let documentDirectory = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first else { return nil }
        
        let pdfURL = documentDirectory.appendingPathComponent("\(filename).pdf")
        
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792), format: format) // 8.5 x 11 inches at 72 DPI
        
        do {
            try renderer.writePDF(to: pdfURL) { context in
                for image in images {
                    let pageBounds = CGRect(x: 0, y: 0, width: 612, height: 792)
                    context.beginPage(withBounds: pageBounds, pageInfo: [:])
                    
                    // Aspect fit image into page bounds
                    let imageSize = image.size
                    let scale = min(pageBounds.width / imageSize.width, pageBounds.height / imageSize.height)
                    let scaledSize = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
                    
                    let imageRect = CGRect(
                        x: (pageBounds.width - scaledSize.width) / 2.0,
                        y: (pageBounds.height - scaledSize.height) / 2.0,
                        width: scaledSize.width,
                        height: scaledSize.height
                    )
                    
                    image.draw(in: imageRect)
                }
            }
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: pdfURL.path)
            return pdfURL
        } catch {
            AppDiagnostics.failure("documents", "generate_pdf", error: error)
            return nil
        }
    }
}

enum VaultScanError: LocalizedError {
    case tooLarge, unreadable, changed

    var errorDescription: String? {
        switch self {
        case .tooLarge: "This scan exceeds 25 MB. Scan fewer pages at a time."
        case .unreadable: "This PDF could not be read. Try scanning again."
        case .changed: "This document may already have been saved or changed. Refresh the Vault before trying again."
        }
    }
}

/// Kept for one review sheet so a retry reuses the uploaded object.
@MainActor
final class VaultScanTransfer {
    var attemptedWrite = false
    var uploadedPath: String?

    nonisolated static func readPDF(_ file: URL) async throws -> Data {
        let limit = 25 * 1024 * 1024
        guard let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= limit else {
            throw VaultScanError.tooLarge
        }
        let bytes = try Data(contentsOf: file)
        guard bytes.count <= limit else { throw VaultScanError.tooLarge }
        guard let pdf = PDFDocument(data: bytes), !pdf.isLocked, pdf.pageCount > 0,
              pdf.page(at: 0) != nil else { throw VaultScanError.unreadable }
        return bytes
    }
}
