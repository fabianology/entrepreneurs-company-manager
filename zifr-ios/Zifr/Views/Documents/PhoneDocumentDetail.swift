import SwiftUI
import PDFKit
import ImageIO
import QuickLook

struct PhoneDocumentDetail: View {
    let doc: CompanyDocument
    let companyName: String
    let onEdit: (() -> Void)?
    let onOpen: () -> Void
    var onBack: (() -> Void)? = nil
    var vaultCategory: String?
    var isInDuoLeftPane = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    private func goBack() {
        if let onBack { onBack() } else { dismiss() }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.section) {
                PhoneDetailHeader(backLabel: "Back to Vault", editLabel: "Edit document",
                                  onBack: goBack, onEdit: onEdit, logoWebsite: nil, logoInitial: "") {
                    Text(doc.name.isEmpty ? "Unnamed Document" : doc.name).multilineTextAlignment(.center)
                } subtitle: { Text(companyName) }

                section("Attachment", inset: 0) {
                    if let path = doc.url?.trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty {
                        if let link = DataRepository.externalDocumentURL(path), let host = link.host {
                            linkCard(link, host: host)
                        } else {
                            PhoneVaultFile(path: path, documentID: doc.id, ownerID: doc.userId,
                                           documentName: doc.name, onOpenOriginal: onOpen)
                        }
                    } else {
                        Text("No attachment").foregroundStyle(PhoneBentoStyle.secondaryInk)
                            .padding(PhoneBentoSpacing.panelInset)
                    }
                }
                section("Document info") {
                    infoRow("Category", value: vaultCategory ?? CompanyDocument.normalizeType(doc.type))
                    Divider()
                    infoRow("Upload date", value: doc.uploadDate.flatMap { SearchText.date($0)?.formatted(date: .abbreviated, time: .omitted) } ?? doc.uploadDate ?? "")
                    if let expiry = doc.expiresAt {
                        Divider()
                        infoRow("Expiration date", value: expiry.formatted(date: .abbreviated, time: .omitted))
                    }
                }
                if let notes = doc.notes, !notes.isEmpty {
                    section("Notes") { Text(notes).font(.subheadline).textSelection(.enabled) }
                }
            }
            .padding(.leading, PhoneCommandCenterContentWidth.sideInset)
            .padding(.trailing, isInDuoLeftPane ? PhoneBentoSpacing.item : PhoneCommandCenterContentWidth.sideInset)
            .padding(.top, PhoneBentoSpacing.item)
            .padding(.bottom, 104)
        }
        .scrollIndicators(.hidden)
        .background { EntityReportBackdrop() }
        .foregroundStyle(.white)
        .accessibilityAction(.escape, goBack)
    }

    private func section<Content: View>(_ title: String, inset: CGFloat = PhoneBentoSpacing.panelInset, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
            Text(title).phoneSectionHeading()
            VStack(alignment: .leading, spacing: 0, content: content)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(inset)
                .clipShape(RoundedRectangle(cornerRadius: PhoneBentoStyle.panelRadius))
                .background { PhoneReportSectionGlass() }
        }
    }

    private func infoRow(_ label: String, value: String) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: PhoneBentoSpacing.label))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: PhoneBentoSpacing.item))
        return layout {
            Text(label).font(PhoneBentoStyle.rowSubtitle).foregroundStyle(PhoneBentoStyle.secondaryInk)
            if !typeSize.isAccessibilitySize { Spacer() }
            Text(value.isEmpty ? "—" : value).font(PhoneBentoStyle.rowTitle)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func linkCard(_ link: URL, host: String) -> some View {
        let providers = ["drive.google.com": "Google Drive", "docs.google.com": "Google Docs",
                         "www.dropbox.com": "Dropbox", "onedrive.live.com": "OneDrive", "1drv.ms": "OneDrive"]
        Button(action: onOpen) {
            HStack(spacing: PhoneBentoSpacing.item) {
                Image(systemName: "link").foregroundStyle(PhoneBentoStyle.secondaryInk)
                    .frame(width: 44, height: 44)
                    .background(PhoneBentoStyle.tile, in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                    Text(providers[host.lowercased()] ?? host).font(PhoneBentoStyle.rowTitle)
                    Text(providers[host.lowercased()] == nil ? link.path : host)
                        .font(PhoneBentoStyle.rowSubtitle).foregroundStyle(PhoneBentoStyle.secondaryInk)
                        .lineLimit(2).truncationMode(.middle)
                }
                Spacer(minLength: 0)
                VaultOpenLabel(title: "Open link")
            }
            .padding(PhoneBentoSpacing.panelInset)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("vault.detail.openLink")
        .contextMenu { ShareLink(item: link) { Label("Share link", systemImage: "square.and.arrow.up") } }
        Divider()
        VaultShareRow(url: link, isFile: false)
    }
}

// iPhone Vault attachment controls share the original file or the saved URL.
private struct VaultShareRow: View {
    let url: URL
    let isFile: Bool

    var body: some View {
        ShareLink(item: url) {
            Label(isFile ? "Share file" : "Share link", systemImage: "square.and.arrow.up")
                .font(.subheadline)
                .foregroundStyle(PhoneBentoStyle.secondaryInk)
                .padding(.horizontal, PhoneBentoSpacing.panelInset)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(isFile ? "vault.detail.shareFile" : "vault.detail.shareLink")
    }
}

private struct VaultOpenLabel: View {
    let title: String
    var body: some View {
        HStack(spacing: PhoneBentoSpacing.label) {
            Text(title)
            Image(systemName: "chevron.forward").font(.caption.weight(.semibold))
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(PhoneBentoStyle.activeReportTile, in: RoundedRectangle(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(PhoneBentoStyle.selectedReportOutline) }
    }
}

struct PhoneVaultFile: View {
    let path: String
    let documentID: UUID
    let ownerID: UUID
    let documentName: String
    var allowsSharing = true
    let onOpenOriginal: () -> Void
    @Environment(AppState.self) private var appState

    var body: some View {
        let source = VaultPreviewSource(path: path, documentID: documentID, ownerID: ownerID,
                                        viewerID: appState.portfolioUserID)
        VaultAttachmentPreview(source: source, documentName: documentName, allowsSharing: allowsSharing,
                               onOpenOriginal: onOpenOriginal)
            // A replacement or account change must also dismiss the old file and clear its share URL.
            .id(source)
    }
}

private struct VaultPreviewSource: Hashable {
    let path: String
    let documentID: UUID
    let ownerID: UUID
    let viewerID: UUID?
}

private enum VaultPreviewFailure: Error {
    case local, sharedLocal, remote, invalidPDF, lockedPDF

    var message: LocalizedStringKey {
        switch self {
        case .local: "This device can’t find the original file. Upload it from the device that saved it or attach another copy."
        case .sharedLocal: "Ask the document owner to upload the file from the device that saved it."
        case .remote: "Couldn’t download this file. Check your connection and confirm you still have access."
        case .invalidPDF: "This PDF is empty or damaged. Attach another copy or scan it again."
        case .lockedPDF: "This PDF is password protected. Attach an unlocked copy to preview it."
        }
    }
}

private struct VaultAttachmentPreview: View {
    let source: VaultPreviewSource
    let documentName: String
    let allowsSharing: Bool
    let onOpenOriginal: () -> Void

    @State private var file: VaultPreviewFile?
    @State private var failure: VaultPreviewFailure?
    @State private var retry = false
    @State private var showViewer = false
    @State private var quickLookURL: URL?

    private var filename: String {
        file?.url.lastPathComponent ?? URL(fileURLWithPath: DataRepository.companyDocumentStorageReadPath(source.path) ?? source.path).lastPathComponent
    }
    private var isPDF: Bool { file?.pageCount != nil || (filename as NSString).pathExtension.lowercased() == "pdf" }

    private var displayTitle: String {
        let stem = (filename as NSString).deletingPathExtension
        let isGenerated = UUID(uuidString: stem) != nil ||
            (isPDF && stem.hasPrefix("Scan-") && UUID(uuidString: String(stem.dropFirst(5))) != nil)
        return (!allowsSharing || isGenerated) && !documentName.isEmpty ? documentName : filename
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let failure = failure ?? file?.previewFailure {
                VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                    Label(failure.message, systemImage: "exclamationmark.triangle")
                        .font(PhoneBentoStyle.rowSubtitle)
                        .foregroundStyle(PhoneBentoStyle.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                    if failure == .remote || failure == .local {
                        Button {
                            self.failure = nil
                            retry.toggle()
                        } label: {
                            VaultOpenLabel(title: "Try again").frame(minHeight: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("vault.detail.retry")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(PhoneBentoSpacing.panelInset)
            } else {
                openAttachment
            }
            if allowsSharing, let file {
                Divider()
                VaultShareRow(url: file.url, isFile: true)
            }
        }
        .sheet(isPresented: $showViewer) {
            if let file {
                DocumentViewerView(url: file.url, title: displayTitle, allowsSharing: allowsSharing)
            }
        }
        .quickLookPreview($quickLookURL)
        .task(id: retry) {
            guard file == nil, failure == nil else { return }
            do {
                let result = try await VaultPreviewFile.load(source: source, title: documentName)
                try Task.checkCancellation()
                file = result
            } catch {
                guard !Task.isCancelled else { return }
                failure = (error as? VaultPreviewFailure) ?? (VaultLocalFile.isLocal(source.path) ? .local : .remote)
            }
        }
    }

    private var openAttachment: some View {
        Button {
            guard let file else { return }
            if !isPDF, file.image == nil {
                if QLPreviewController.canPreview(file.url as NSURL) { quickLookURL = file.url }
                else { onOpenOriginal() }
            } else { showViewer = true }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                GeometryReader { proxy in
                    if let image = file?.image {
                        Image(uiImage: image).resizable().scaledToFill()
                            .frame(width: proxy.size.width, height: proxy.size.height, alignment: isPDF ? .top : .center)
                            .clipped()
                    } else {
                        ZStack {
                            PhoneBentoStyle.tile
                            if file == nil { MiloomLoadingIndicator("Loading preview") }
                            else { Label("Preview unavailable", systemImage: "doc").foregroundStyle(PhoneBentoStyle.secondaryInk) }
                        }
                    }
                }
                .frame(height: 206)
                HStack {
                    VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                        Text(displayTitle).font(PhoneBentoStyle.rowTitle).lineLimit(2).truncationMode(.middle)
                        if let count = file?.pageCount {
                            Text("PDF · \(count) \(count == 1 ? "page" : "pages")")
                                .font(PhoneBentoStyle.rowSubtitle).foregroundStyle(PhoneBentoStyle.secondaryInk)
                        }
                    }
                    Spacer(minLength: 4)
                    VaultOpenLabel(title: isPDF ? "Open PDF" : "Open file")
                }
                .padding(PhoneBentoSpacing.panelInset)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("vault.detail.openFile")
        .disabled(file == nil)
        .contextMenu {
            if allowsSharing, let file { ShareLink(item: file.url) { Label("Share file", systemImage: "square.and.arrow.up") } }
        }
    }
}

// A downloaded attachment belongs to this preview. Local originals are never removed.
private final class VaultPreviewFile {
    let url: URL
    let image: UIImage?
    let pageCount: Int?
    private(set) var previewFailure: VaultPreviewFailure?
    private let temporaryDirectory: URL?

    private init(url: URL, temporaryDirectory: URL?, title: String) {
        self.url = url
        self.temporaryDirectory = temporaryDirectory
        if url.pathExtension.lowercased() == "pdf" {
            let pdf = PDFDocument(url: url)
            if let pdf, !pdf.isLocked, pdf.pageCount > 0, let page = pdf.page(at: 0) {
                pageCount = pdf.pageCount
                image = Self.thumbnail(of: page, title: title)
            } else {
                // Keep the original available for export even if PDFKit cannot render it.
                pageCount = nil
                image = nil
                previewFailure = pdf?.isLocked == true ? .lockedPDF : .invalidPDF
            }
        } else {
            pageCount = nil
            let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                           kCGImageSourceCreateThumbnailWithTransform: true,
                           kCGImageSourceThumbnailMaxPixelSize: 1024] as CFDictionary
            image = CGImageSourceCreateWithURL(url as CFURL, nil)
                .flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, options) }
                .map { UIImage(cgImage: $0) }
        }
    }

    deinit { if let temporaryDirectory { try? FileManager.default.removeItem(at: temporaryDirectory) } }

    private static func thumbnail(of page: PDFPage, title: String) -> UIImage {
        let thumbnail = page.thumbnail(of: CGSize(width: 1024, height: 1360), for: .cropBox)
        guard page.rotation == 0, let cg = thumbnail.cgImage, let text = page.string, !text.isEmpty else { return thumbnail }
        let box = page.bounds(for: .cropBox)
        let titleRange = (text as NSString).range(of: title, options: .caseInsensitive)
        let range = title.isEmpty || titleRange.location == NSNotFound ? NSRange(location: 0, length: 1) : titleRange
        guard let line = page.selection(for: range)?.bounds(for: page), box.height > 0 else { return thumbnail }
        // Crop blank top margin while keeping the opening text and some breathing room.
        let top = min(max(0, (box.maxY - line.maxY) / box.height - 0.025), 0.24)
        let pixels = CGFloat(cg.height)
        let region = CGRect(x: 0, y: top * pixels, width: CGFloat(cg.width), height: pixels * (1 - top)).integral
        return cg.cropping(to: region).map { UIImage(cgImage: $0) } ?? thumbnail
    }

    static func load(source: VaultPreviewSource, title: String) async throws -> VaultPreviewFile {
        if VaultLocalFile.isLocal(source.path) {
            guard source.viewerID == source.ownerID else { throw VaultPreviewFailure.sharedLocal }
            guard let local = try VaultLocalFile.resolve(source.path, documentID: source.documentID) else {
                throw VaultPreviewFailure.local
            }
            return VaultPreviewFile(url: local, temporaryDirectory: nil, title: title)
        }

        let signed = try await DataRepository.shared.getSignedUrl(for: source.path)
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let (download, response) = try await session.download(from: signed)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        try Task.checkCancellation()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        do {
            let url = directory.appendingPathComponent(signed.lastPathComponent)
            try FileManager.default.moveItem(at: download, to: url)
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
            return VaultPreviewFile(url: url, temporaryDirectory: directory, title: title)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }
}
