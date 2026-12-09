import SwiftUI
import SafariServices
import PhotosUI
import PDFKit

struct DocumentListView: View {
    enum Presentation {
        case combined
        case scrolling
        case categories
        case attachments
    }

    let company: Company
    let documents: [CompanyDocument]
    @Bindable var vm: AppViewModel
    var hideActionBar: Bool = false
    var canEdit: Bool = true
    var presentation: Presentation = .combined
    var categorySelection: Binding<String>?
    var topContentInset: CGFloat?
    var phoneReportShare: AnyView?
    var phoneReportNavigation: AnyView?
    @State private var phoneDetailID: UUID?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(AppState.self) private var appState
    @Environment(OnboardingStateManager.self) private var onboardingState
    @Environment(AuthViewModel.self) private var authVM
    @Environment(AccessController.self) private var accessController

    private func canEditDocument(_ doc: CompanyDocument) -> Bool {
        AppViewModel.resourceAllowsEdit(
            appState.resourceShares, actorID: appState.portfolioUserID,
            ownerID: doc.userId, companyID: doc.companyId,
            resourceType: "document", resourceID: doc.id, ownerCanEdit: canEdit,
            isOwnerPrivate: doc.visibility == "owner_private"
        )
    }

    private var canManageSharing: Bool {
        AppViewModel.resourceAllowsSharing(
            appState.resourceShares, actorID: appState.portfolioUserID,
            ownerID: company.userId, companyID: company.id
        )
    }

    @State private var editingDoc: CompanyDocument? = nil
    @State private var newDoc: CompanyDocument? = nil
    @State private var documentToDelete: CompanyDocument? = nil
    @State private var openURL: IdentifiableURL? = nil
    @State private var localSelectedType = "All"
    @State private var receiptQuery = ""
    @State private var receiptYear = "All years"
    @State private var receiptCategory = "All categories"
    @State private var receiptReview: BusinessExpenseReview?
    @State private var documentOpenError = false
    @State private var isScanning = false
    @State private var isProcessingScan = false
    @State private var showShareSheet = false
    @State private var shareResourceId: UUID = UUID()
    @State private var shareResourceType: String = "all_documents"
    @State private var shareResourceTitle: String = "All Documents"
    @AppStorage("aiConsentStatus") private var aiConsentStatus: String = "unset"
    @State private var showAIConsentAlert = false
    @State private var showPremiumUpgrade = false

    private var contentTopInset: CGFloat {
        topContentInset ?? (hideActionBar ? 82 : 70)
    }

    private var documentRowsTopInset: CGFloat {
        contentTopInset + 214
    }

    private var scanButtonBottomInset: CGFloat {
        // The parent reserves its command bar with safeAreaInset. Only the
        // designed gap belongs here, not another window's home-indicator inset.
        hideActionBar ? 10 : 20
    }

    var grouped: [String: [CompanyDocument]] {
        Dictionary(grouping: documents, by: { CompanyDocument.normalizeType($0.type) })
    }

    private var selectedType: String {
        categorySelection?.wrappedValue ?? localSelectedType
    }

    private func selectType(_ type: String) {
        if let categorySelection {
            categorySelection.wrappedValue = type
        } else {
            localSelectedType = type
        }
    }

    var body: some View {
        ZStack(alignment: .top) {
            switch presentation {
            case .combined:
                if let phoneReportShare {
                    phoneVault(share: phoneReportShare)
                        .navigationDestination(isPresented: Binding(
                            get: { phoneDetailID != nil },
                            set: { if !$0 { phoneDetailID = nil } }
                        )) {
                            if let doc = documents.first(where: { $0.id == phoneDetailID }) {
                                PhoneDocumentDetail(doc: doc, companyName: company.name,
                                                    onEdit: canEditDocument(doc) ? { editingDoc = doc } : nil,
                                                    onOpen: { openDocument(doc) })
                                    .id(doc.id)
                                    .overlay(alignment: .bottom) { phoneReportNavigation }
                                    .toolbar(.hidden, for: .navigationBar, .tabBar)
                            }
                        }
                        .onChange(of: documents.first { $0.id == phoneDetailID }?.id) { _, id in
                            if id == nil { phoneDetailID = nil }
                        }
                } else {
                    combinedContent
                }
            case .scrolling:
                ScrollView {
                    VStack(spacing: 16) {
                        categoryControls
                        if canEdit { scanButton }
                        documentResults
                    }
                    .padding(.vertical, 12)
                    .duoSideScrollTarget(.documents)
                }
            case .categories:
                ScrollView {
                    categoryControls.duoSideScrollTarget(.documents)
                }
                .padding(.top, contentTopInset)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if canEdit {
                        scanButton.padding(.bottom, scanButtonBottomInset)
                    }
                }
            case .attachments:
                VStack(alignment: .leading, spacing: 12) {
                    Text("Attached documents")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.horizontal, 20)
                        .padding(.top, 12)
                    ScrollView {
                        documentResults.padding(.bottom, 20)
                    }
                }
                .accessibilityIdentifier("duo.vaultAttachments")
            }
        }
        .overlay(alignment: .bottom) {
            if presentation == .combined && phoneReportShare == nil && canEdit {
                scanButton.padding(.bottom, scanButtonBottomInset)
            }
        }
        .overlay {
            if isProcessingScan {
                ZStack {
                    Color.black.opacity(0.8).ignoresSafeArea()
                    VStack(spacing: 20) {
                        Image(systemName: "wand.and.stars")
                            .font(.system(size: 40))
                            .foregroundStyle(Color.zifrBlue)
                            .shimmer()
                        Text("AI is extracting data...")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .shimmer()
                    }
                }
            }
        }
        .task {
            #if !(DEBUG && targetEnvironment(simulator) && MILOOM_LAYOUT_PREVIEW)
            if presentation != .attachments {
                await TaxOpportunitiesViewModel().refresh(appState)
            }
            #endif
        }
        .sheet(item: $receiptReview) { review in
            BusinessExpenseReviewSheet(initialReview: review)
        }
        .alert("Could not open document", isPresented: $documentOpenError) {
            Button("OK", role: .cancel) {}
        } message: { Text("The file is unavailable or your access has changed. Refresh and try again.") }
        .sheet(item: $newDoc) { doc in
            EditDocumentSheet(doc: doc, vm: vm, isNew: true, companyStructure: company.structure)
        }
        .sheet(item: $editingDoc) { doc in
            EditDocumentSheet(doc: doc, vm: vm, isNew: false, companyStructure: company.structure)
        }
        .sheet(item: $openURL) { wrapper in
            DocumentViewerView(url: wrapper.url)
        }
        .sheet(isPresented: $showShareSheet) {
            ShareEntitySheet(resourceId: shareResourceId, resourceType: shareResourceType, resourceTitle: shareResourceTitle)
        }
        .sheet(isPresented: $showPremiumUpgrade) {
            PremiumUpgradeView(gate: accessController.pendingGate)
        }
        .fullScreenCover(isPresented: $isScanning) {
            DocumentScannerView(
                onCancel: {
                    isScanning = false
                },
                onComplete: { images in
                    isScanning = false
                    processScan(images)
                },
                onError: { error in
                    isScanning = false
                    AppDiagnostics.failure("documents", "scan", error: error)
                }
            )
            .ignoresSafeArea()
        }
        .alert("AI Document Processing", isPresented: $showAIConsentAlert) {
            Button("Yes (Use AI)") {
                aiConsentStatus = "yes"
                isScanning = true
            }
            Button("No (Manual Only)") {
                aiConsentStatus = "no"
                isScanning = true
            }
        } message: {
            Text("Would you like to use Google Gemini AI to automatically extract text and categorize this document?\n\nClicking 'Yes' will securely process the document with AI. Clicking 'No' keeps the document entirely private on your device, and you can categorize it manually.")
        }
        .alert(
            "Delete Document?",
            isPresented: Binding(
                get: { documentToDelete != nil },
                set: { if !$0 { documentToDelete = nil } }
            ),
            presenting: documentToDelete
        ) { doc in
            Button("Delete Document", role: .destructive) {
                UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                    vm.deleteDoc(doc, appState: appState)
                }
                documentToDelete = nil
            }
            Button("Cancel", role: .cancel) {
                documentToDelete = nil
            }
        } message: { doc in
            Text("“\(doc.name.isEmpty ? "This document" : doc.name)” will be removed from Miloom. Its stored file may take a short time to finish deleting. This action cannot be undone.")
        }
    }
    
    private var combinedContent: some View {
        ZStack(alignment: .top) {
            ScrollView {
                VStack(spacing: 0) {
                    Spacer().frame(height: documentRowsTopInset)
                    documentResults.padding(.bottom, 120)
                }
                .duoSideScrollTarget(.documents)
            }
            .scrollIndicators(.hidden)
            .mask(alignment: .top) {
                VStack(spacing: 0) {
                    if selectedType == "Receipts" { Color.clear.frame(height: documentRowsTopInset) }
                    Rectangle()
                }
            }

            VStack(spacing: 0) {
                Spacer().frame(height: contentTopInset)
                categoryControls
            }

            if !hideActionBar && canEdit {
                documentActionBar.zIndex(100)
            }
        }
    }

    @ViewBuilder
    private var documentResults: some View {
        if selectedType == "Receipts" {
            receiptList
        } else if documents.isEmpty {
            emptyState
        } else if selectedType == "All" {
            VStack(spacing: 10) {
                ForEach(CompanyDocument.types(for: company.structure), id: \.self) { type in
                    if let docs = grouped[type], !docs.isEmpty {
                        ForEach(docs) { doc in
                            documentRow(for: doc)
                                .padding(.horizontal, PhoneCommandCenterContentWidth.sideInset)
                        }
                    }
                }
            }
        } else if let docs = grouped[selectedType], !docs.isEmpty {
            VStack(spacing: 10) {
                ForEach(docs) { doc in
                    documentRow(for: doc)
                        .padding(.horizontal, PhoneCommandCenterContentWidth.sideInset)
                }
            }
        } else {
            VStack(spacing: 12) {
                Image(systemName: "folder")
                    .font(.system(size: 32))
                    .foregroundStyle(Color.white.opacity(0.2))
                Text("No Documents")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.4))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 60)
        }
    }

    private var categoryControls: some View {
        VStack(spacing: 12) {
            // All Documents Box (Full Width)
            let isAllSelected = selectedType == "All"
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                selectType("All")
            } label: {
                HStack {
                    Text("ALL DOCUMENTS")
                        .font(.system(size: 12, weight: .bold))
                        .tracking(1)
                        .foregroundStyle(isAllSelected ? Color(hex: "#918457") : .white)
                    Spacer()
                    if documents.count > 0 {
                        Text("\(documents.count)")
                            .font(.system(size: 10, weight: .black))
                            .foregroundStyle(isAllSelected ? Color(hex: "#918457") : .white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(isAllSelected ? Color(hex: "#918457").opacity(0.15) : Color.white.opacity(0.15))
                            .clipShape(Capsule())
                    }
                }
                .padding(.horizontal, 16)
                .frame(height: presentation == .categories ? 44 : 40)
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 12)
                        .fill(isAllSelected ? Color.black.opacity(0.40) : Color.black.opacity(0.70))
                )
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(
                            LinearGradient(
                                colors: [
                                    Color(hex: "#918457"),
                                    Color(hex: "#918457").opacity(0.3)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 1.5
                        )
                )
                .shadow(color: Color.black.opacity(0.4), radius: 6, x: 0, y: 3)
            }
            .accessibilityAddTraits(presentation == .categories && isAllSelected ? .isSelected : [])

            // Category Dashboard Grid
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
                ForEach(CompanyDocument.types(for: company.structure), id: \.self) { type in
                    let count = grouped[type]?.count ?? 0
                    let isSelected = selectedType == type
                    CategoryGridCard(
                        title: type,
                        icon: CompanyDocument.icon(for: type),
                        count: count,
                        isSelected: isSelected
                    ) {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        selectType(isSelected ? "All" : type)
                    }
                    .accessibilityAddTraits(presentation == .categories && isSelected ? .isSelected : [])
                }
            }
        }
        .modifier(PhoneCommandCenterContentWidth())
        .padding(.horizontal, PhoneCommandCenterContentWidth.sideInset)
        .padding(.bottom, 10)
    }

    private var scanButton: some View {
        Button(action: startScanning) {
            HStack(spacing: 6) {
                Image(systemName: "viewfinder")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color(hex: "#A2A2A2"))
                Text("SCAN")
                    .font(.system(size: 12, weight: .heavy))
                    .tracking(1)
                    .foregroundStyle(Color.white)
            }
            .padding(.horizontal, 20)
            .frame(height: presentation == .categories ? 44 : 36)
            .background(Color(hex: "#223E5A"))
            .clipShape(Capsule())
            .shadow(color: Color.zifrBlue.opacity(0.5), radius: 12, x: 0, y: 0)
        }
    }

    private func startScanning() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        guard accessController.request(
            .documentUpload,
            source: "document_scanner",
            appState: appState,
            userId: authVM.currentUser?.id
        ) else {
            showPremiumUpgrade = true
            return
        }
        if aiConsentStatus == "unset" {
            showAIConsentAlert = true
        } else {
            isScanning = true
        }
    }

    private var receiptItems: [ReceiptVaultItem] {
        ReceiptVaultItem.items(documents: documents, reviews: appState.businessExpenseReviews)
    }

    private var filteredReceipts: [ReceiptVaultItem] {
        receiptItems.filter {
            (receiptYear == "All years" || $0.year == receiptYear) &&
            (receiptCategory == "All categories" || $0.category == receiptCategory) && $0.matches(receiptQuery)
        }
    }

    private var receiptList: some View {
        receiptContent
            .modifier(PhoneCommandCenterContentWidth())
            .padding(.horizontal, PhoneCommandCenterContentWidth.sideInset)
    }

    private var receiptContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Receipts for \(company.name)").font(.headline).foregroundStyle(.white)
            Text("Business receipts are filed with the assigned Entity. The original payment source stays linked.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Image(systemName: "magnifyingglass")
                TextField("Search merchant, category, or account", text: $receiptQuery)
                    .font(.subheadline).autocorrectionDisabled()
            }
            .padding(12).background(Color.white.opacity(0.06)).clipShape(RoundedRectangle(cornerRadius: 12))
            HStack {
                Picker("Year", selection: $receiptYear) {
                    Text("All years").tag("All years")
                    ForEach(Array(Set(receiptItems.map(\.year))).sorted(by: >), id: \.self) { Text($0).tag($0) }
                }
                Picker("Expense category", selection: $receiptCategory) {
                    Text("All categories").tag("All categories")
                    ForEach(Array(Set(receiptItems.map(\.category))).sorted(), id: \.self) { Text($0).tag($0) }
                }
                Spacer(minLength: 0)
            }.pickerStyle(.menu).tint(.zifrGold)
            Text("\(filteredReceipts.count) receipt\(filteredReceipts.count == 1 ? "" : "s")")
                .font(.caption).foregroundStyle(.secondary)
            if let error = appState.businessExpenseLoadError {
                Text("Receipt context could not refresh: \(error)").font(.caption).foregroundStyle(.orange)
                Button("Retry") { Task { await TaxOpportunitiesViewModel().refresh(appState) } }
            }
            if filteredReceipts.isEmpty {
                Text(receiptItems.isEmpty ? "Upload a photo or PDF from an expense review to file it here automatically. Existing Vault receipts also appear here." : "No receipts match these filters.")
                    .font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 20)
            }
            let months = filteredReceipts.reduce(into: [String]()) { result, item in
                if !result.contains(item.month) { result.append(item.month) }
            }
            ForEach(months, id: \.self) { month in
                let items = filteredReceipts.filter { $0.month == month }
                Text(items.first?.monthLabel ?? month).font(.subheadline.bold()).foregroundStyle(.secondary)
                    .padding(.top, 6)
                ForEach(items) { item in
                    ReceiptVaultCard(item: item, sourceEntity: appState.companies.first { $0.id == item.review?.source.sourceCompanyId }?.name,
                                     onOpen: { openDocument(item.document) }, onReview: {
                        if item.review == nil { openDocumentDetails(item.document) }
                        else { selectDocument(item.document) }
                    })
                }
            }
        }
    }

    private var documentActionBar: some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "doc.text")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Color(hex: "#A2A2A2"))
                Text("Documents")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color(hex: "#A2A2A2"))
            }
            .padding(.leading, 16)

            Spacer()

            if canManageSharing {
                Menu {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        shareResourceId = company.id
                        shareResourceType = "all_documents"
                        shareResourceTitle = "All Documents"
                        showShareSheet = true
                    } label: {
                        Label("All Documents", systemImage: "folder.badge.person.crop")
                    }

                    if !documents.isEmpty {
                        ForEach(Array(grouped.keys.sorted()), id: \.self) { category in
                            Section(category) {
                                ForEach((grouped[category] ?? []).filter { $0.visibility != "owner_private" }) { doc in
                                    Button {
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        shareResourceId = doc.id
                                        shareResourceType = "document"
                                        shareResourceTitle = doc.name.isEmpty ? "Document" : doc.name
                                        showShareSheet = true
                                    } label: {
                                        Label(doc.name.isEmpty ? "Unnamed Document" : doc.name, systemImage: "doc")
                                    }
                                }
                            }
                        }
                    }
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Color(hex: "#A2A2A2"))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }

            }

            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(width: 1, height: 20)

            Button {
                newDoc = vm.addDocument(appState: appState, userId: company.userId, companyId: company.id)
            } label: {
                HStack(spacing: 6) {
                    Text("ADD DOCUMENT").font(.system(size: 13, weight: .bold)).tracking(1).foregroundStyle(.white)
                    Image(systemName: "plus").font(.system(size: 11, weight: .bold)).foregroundStyle(Color.white.opacity(0.5))
                }
                .frame(width: 164, height: 44)
                .contentShape(Rectangle())
            }
        }
        .premiumDarkBar(cornerRadius: 12)
        .padding(.horizontal, 20)
        .padding(.top, 6)
    }

    @State private var dummyDoc = CompanyDocument(
        userId: UUID(),
        companyId: UUID(),
        name: "Articles of Incorporation",
        type: "Formation & Governance",
        url: "drive.google.com/...",
        uploadDate: "Oct 12, 2025",
        notes: "Filed in Delaware"
    )

    private var emptyState: some View {
        Group {
            if canEdit {
                Button(action: {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    newDoc = vm.addDocument(appState: appState, userId: company.userId, companyId: company.id)
                }) {
                    DynamicGlassCard(cornerRadius: 20, height: 165) {
                        VStack(spacing: 12) {
                            ZifrPlusCircle(size: 44, iconSize: 18)
                            VStack(spacing: 4) {
                                Text("ADD A DOCUMENT")
                                    .font(.system(size: 13, weight: .bold))
                                    .textCase(.uppercase)
                                    .tracking(2)
                                    .foregroundStyle(.white)
                                Text("Link, scan or upload a document")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(Color.white.opacity(0.6))
                                    .tracking(0.5)
                            }
                        }
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                    }
                    .modifier(PhoneCommandCenterContentWidth())
                    .padding(.horizontal, PhoneCommandCenterContentWidth.sideInset)
                }
                .buttonStyle(.plain)
                .padding(.top, 24)
                .spotlightTarget(isActive: onboardingState.isSpotlightingNotes)
            } else {
                DynamicGlassCard(cornerRadius: 20, height: 165) {
                    VStack(spacing: 12) {
                        Image(systemName: "doc.text")
                            .font(.system(size: 32, weight: .semibold))
                            .foregroundStyle(Color(hex: "#C1AA78"))
                        Text("NO DOCUMENTS SHARED")
                            .font(.system(size: 13, weight: .bold))
                            .tracking(1.5)
                            .foregroundStyle(.white)
                        Text("You can view documents here when the owner adds them.")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.55))
                            .multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, 24)
                }
                .modifier(PhoneCommandCenterContentWidth())
                .padding(.horizontal, PhoneCommandCenterContentWidth.sideInset)
                .padding(.top, 24)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func openDocumentDetails(_ doc: CompanyDocument) {
        if phoneReportShare != nil { phoneDetailID = doc.id }
        else { selectDocument(doc) }
    }

    private func selectDocument(_ doc: CompanyDocument) {
        guard canEditDocument(doc) else {
            openDocument(doc)
            return
        }
        if doc.userId == appState.portfolioUserID, doc.visibility == "owner_private", let review = appState.businessExpenseReviews.first(where: { $0.documents.contains { $0.id == doc.id } }) {
            receiptReview = review
        } else { editingDoc = doc }
    }

    private func documentRow(for doc: CompanyDocument) -> some View {
        configuredRow(doc).modifier(PhoneCommandCenterContentWidth())
    }

    private func configuredRow(_ doc: CompanyDocument) -> DocumentRow {
        DocumentRow(
            doc: doc,
            onEdit: { openDocumentDetails(doc) },
            onOpen: { openDocument(doc) },
            onShare: canManageSharing && doc.visibility != "owner_private" ? { shareDocument(doc) } : nil,
            onDelete: canEditDocument(doc) ? { documentToDelete = doc } : nil,
            phoneVaultStyle: phoneReportShare != nil
        )
    }

    private func shareDocument(_ doc: CompanyDocument) {
        guard canManageSharing, doc.visibility != "owner_private" else { return }
        shareResourceId = doc.id
        shareResourceType = "document"
        shareResourceTitle = doc.name.isEmpty ? "Document" : doc.name
        if doc.visibility != "owner_private" { showShareSheet = true }
    }

    private func openDocument(_ doc: CompanyDocument) {
        guard let docUrl = doc.url, !docUrl.isEmpty else { return }
        
        if docUrl.hasPrefix("/") {
            openURL = IdentifiableURL(url: URL(fileURLWithPath: docUrl))
        } else if docUrl.hasPrefix("file://") {
            if let localURL = URL(string: docUrl) {
                openURL = IdentifiableURL(url: localURL)
            } else {
                documentOpenError = true
            }
        } else if let externalURL = DataRepository.externalDocumentURL(docUrl) {
            openURL = IdentifiableURL(url: externalURL)
        } else {
            Task {
                do {
                    let signedUrl = try await DataRepository.shared.getSignedUrl(for: docUrl)
                    await MainActor.run { openURL = IdentifiableURL(url: signedUrl) }
                } catch {
                    AppDiagnostics.failure("documents", "signed_url", error: error)
                    await MainActor.run { documentOpenError = true }
                }
            }
        }
    }

    private func processScan(_ images: [UIImage]) {
        isProcessingScan = true
        
        Task {
            do {
                // 1 & 2. OCR and AI Categorization (if consented)
                var categorization: [String: String]? = nil
                let filename: String
                
                if aiConsentStatus != "no" {
                    let extractedText = try await DocumentProcessor.shared.extractText(from: images)
                    if accessController.permits(.aiAction, appState: appState, userId: authVM.currentUser?.id) {
                        categorization = await GeminiService.shared.categorizeDocument(text: extractedText, isPersonal: company.structure == "Personal")
                        await accessController.refresh()
                    }
                    filename = categorization?["name"] ?? UUID().uuidString
                } else {
                    filename = "Scanned_\(Int(Date().timeIntervalSince1970))"
                }
                
                // 3. Generate PDF
                let pdfURL = DocumentProcessor.shared.generatePDF(from: images, filename: filename)
                
                // 4. Create Document
                await MainActor.run {
                    var doc = vm.addDocument(appState: appState, userId: company.userId, companyId: company.id)
                    
                    if let cat = categorization {
                        doc.name = cat["name"] ?? "Scanned Document"
                        doc.type = CompanyDocument.normalizeType(cat["category"] ?? "Other")
                        doc.uploadDate = cat["date"] ?? ""
                        doc.notes = cat["notes"] ?? ""
                    }
                    
                    if let url = pdfURL {
                        doc.url = url.absoluteString
                    }
                    vm.saveDoc(doc, appState: appState)
                    
                    isProcessingScan = false
                    
                    // Delay slightly to let the UI settle before opening sheet
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        editingDoc = doc
                    }
                }
                
            } catch {
                AppDiagnostics.failure("documents", "process_scan", error: error)
                await MainActor.run {
                    isProcessingScan = false
                }
            }
        }
    }
}

private extension DocumentListView {
    func phoneVault(share: AnyView) -> some View {
        let types = CompanyDocument.types(for: company.structure)
        let byType = grouped
        let visible = selectedType == "All" ? types.flatMap { byType[$0] ?? [] } : byType[selectedType] ?? []
        return ScrollView {
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.section) {
                VStack(spacing: PhoneBentoSpacing.item) {
                    PhoneReportHeader(title: "Vault", companyName: company.name, share: share)
                    VStack(spacing: PhoneBentoSpacing.item) {
                        phoneFilter("All", count: documents.count)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: PhoneBentoSpacing.item),
                                                 count: typeSize.isAccessibilitySize ? 1 : 3), spacing: PhoneBentoSpacing.item) {
                            ForEach(types, id: \.self) { type in
                                phoneFilter(type, count: byType[type]?.count ?? 0)
                            }
                        }
                    }
                    .padding(PhoneBentoSpacing.panelInset)
                    .background { PhoneReportSectionGlass() }
                }
                VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                    HStack {
                        Text("Documents").phoneSectionHeading(panelProvidesInset: true)
                        Spacer()
                        if canEdit {
                            Button(action: startScanning) {
                                Label("Scan", systemImage: "viewfinder").font(.footnote)
                                    .padding(.horizontal, 12).padding(.vertical, 5)
                                    .background(PhoneBentoStyle.tile, in: Capsule())
                                    .frame(minHeight: 44)
                            }
                        }
                    }
                    .padding(.horizontal, PhoneBentoSpacing.panelInset)
                    if selectedType == "Receipts" {
                        receiptContent
                            .padding(PhoneBentoSpacing.panelInset)
                            .background { PhoneReportSectionGlass() }
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(visible) { doc in
                                if doc.id != visible.first?.id {
                                    Divider().padding(.horizontal, PhoneBentoSpacing.panelInset)
                                }
                                configuredRow(doc)
                            }
                            if visible.isEmpty {
                                phoneEmptyDocuments.padding(.horizontal, PhoneBentoSpacing.panelInset)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .phoneSwipeActionPanel()
                    }
                }
            }
            .padding(.horizontal, PhoneCommandCenterContentWidth.sideInset)
            .padding(.top, topContentInset ?? 12)
            .padding(.bottom, 104)
        }
        .background { PhoneReportLightLeak().ignoresSafeArea() }
        .scrollIndicators(.hidden)
        .buttonStyle(.plain)
        .foregroundStyle(.white)
    }

    func phoneFilter(_ type: String, count: Int) -> some View {
        let isAll = type == "All"
        let selected = selectedType == type
        let name = isAll ? "All documents" : type
        let amountColor = selected ? Color.white : PhoneBentoStyle.inactiveReportAmount
        let title = Text(name).font(PhoneBentoStyle.rowTitle)
            .foregroundStyle(.white)
        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            selectType(selected ? "All" : type)
        } label: {
            Group {
                if isAll {
                    HStack {
                        title
                        Spacer()
                        Text(count, format: .number).font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(amountColor)
                    }
                } else {
                    VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                        HStack {
                            Image(systemName: CompanyDocument.icon(for: type)).font(.callout)
                            Spacer()
                            Text(count, format: .number).font(.subheadline).monospacedDigit().foregroundStyle(amountColor)
                        }
                        .foregroundStyle(.white)
                        title
                    }
                }
            }
            .padding(.horizontal, PhoneBentoSpacing.tileInset)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: isAll ? 46 : 60, alignment: .leading)
            .modifier(PhoneReportTileSurface(selected: selected, cornerRadius: isAll ? 13 : 12))
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(name))
        .accessibilityValue(Text(count, format: .number))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("vault.filter." + type)
    }

    @ViewBuilder var phoneEmptyDocuments: some View {
        if documents.isEmpty && canEdit {
            Button {
                newDoc = vm.addDocument(appState: appState, userId: company.userId, companyId: company.id)
            } label: {
                Label("Add a document", systemImage: "plus").frame(minHeight: 48)
            }
        } else {
            Text(documents.isEmpty ? "No documents shared" : "No documents in this category")
                .font(.subheadline).foregroundStyle(PhoneBentoStyle.secondaryInk)
                .padding(.vertical, PhoneBentoSpacing.panelInset)
        }
    }
}

struct DocumentRow: View {
    let doc: CompanyDocument
    let onEdit: () -> Void
    let onOpen: () -> Void
    var onShare: (() -> Void)? = nil
    var onDelete: (() -> Void)? = nil
    var phoneVaultStyle = false

    enum RevealedState { case none, leftActions, rightAction }

    @State private var dragOffset: CGFloat = 0
    @State private var revealedState: RevealedState = .none

    private var leftRevealWidth: CGFloat { phoneVaultStyle ? PhoneSwipeActionSurface.actionWidth : 70 }
    private var rightRevealWidth: CGFloat { -leftRevealWidth }

    private var phoneRow: some View {
        let category = CompanyDocument.normalizeType(doc.type)
        let name = doc.name.isEmpty ? "Unnamed Document" : doc.name
        let added = doc.uploadDate.flatMap { raw in
            raw.isEmpty ? nil : SearchText.date(raw)?.formatted(date: .abbreviated, time: .omitted) ?? raw
        }
        return HStack(spacing: PhoneBentoSpacing.item) {
            Image(systemName: doc.typeIcon).font(.body)
                .foregroundStyle(.white.opacity(0.72)).frame(width: 28)
                .opacity(dragOffset < 0 ? 0 : 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                if doc.visibility == "owner_private" {
                    Label("Private receipt", systemImage: "lock.fill").font(.caption2).foregroundStyle(Color.miloomGold)
                }
                Text(name).font(PhoneBentoStyle.rowTitle)
                    .lineLimit(dragOffset == 0 ? nil : 1)
                Text(added.map { "\(category) · Added \($0)" } ?? category)
                    .font(PhoneBentoStyle.rowSubtitle).foregroundStyle(PhoneBentoStyle.secondaryInk)
                if let notes = doc.notes, !notes.isEmpty {
                    Text(notes).lineLimit(1).font(PhoneBentoStyle.rowSubtitle).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if dragOffset == 0, let url = doc.url, !url.isEmpty {
                Button(action: onOpen) {
                    Image(systemName: "paperclip").font(.callout).foregroundStyle(Color.miloomGold)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("Open attachment for \(name)")
            }
        }
        .padding(.horizontal, PhoneBentoSpacing.panelInset)
        .padding(.leading, max(0, -dragOffset))
        .padding(.trailing, max(0, dragOffset))
        .padding(.vertical, 10)
        .background {
            // The panel supplies the resting corners. The moving row has a straight edge.
            if dragOffset != 0 {
                Rectangle().fill(PhoneBentoStyle.panel).transition(.identity)
            }
        }
    }

    private func phoneSwipeAction(title: String, symbol: String, ink: Color, fill: Color,
                                 action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                dragOffset = 0
                revealedState = .none
            }
            action()
        } label: {
            PhoneSwipeActionLabel(title: title, symbol: symbol, ink: ink, width: leftRevealWidth)
        }
        .buttonStyle(.plain)
        .background {
            PhoneSwipeActionSurface(fill: fill, mirrored: dragOffset < 0,
                                   revealWidth: min(abs(dragOffset), leftRevealWidth))
        }
        .accessibilityLabel(Text(title))
    }

    private var legacyRow: some View {
        HStack(spacing: 14) {
            Image(systemName: doc.typeIcon)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 3) {
                if doc.visibility == "owner_private" {
                    Label("Private receipt", systemImage: "lock.fill").font(.caption2).foregroundStyle(Color.zifrGold)
                }
                Text(doc.name.isEmpty ? "Document" : doc.name)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                if !(doc.uploadDate ?? "").isEmpty {
                    Text("Added \(doc.uploadDate ?? "")")
                        .font(.system(size: 9, weight: .black))
                        .foregroundStyle(Color.white.opacity(0.6))
                }
                if !(doc.notes ?? "").isEmpty {
                    Text(doc.notes ?? "")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.5))
                        .lineLimit(1)
                }
            }

            Spacer()

            if !(doc.url ?? "").isEmpty {
                Button(action: onOpen) {
                    Image(systemName: "paperclip")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Color(hex: "#918457"))
                        .padding(6)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color(hex: "#1C1C1E"))
        )
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(
                    LinearGradient(
                        colors: [
                            Color(hex: "#918457"),
                            Color(hex: "#918457").opacity(0.3)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1.5
                )
        )
        .shadow(color: Color.black.opacity(0.35), radius: 6, x: 0, y: 3)
    }

    var body: some View {
        ZStack {
            if phoneVaultStyle {
                Color.clear.overlay {
                    if dragOffset > 0, let onShare {
                        phoneSwipeAction(title: "Share", symbol: "square.and.arrow.up",
                                         ink: Color(hex: "#DDC797"), fill: Color(hex: "#332E24"), action: onShare)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else if dragOffset < 0, let onDelete {
                        phoneSwipeAction(title: "Delete", symbol: "trash.fill",
                                        ink: .white, fill: PhoneSwipeActionSurface.deleteFill, action: onDelete)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
            }
            // Share Action Button revealed on sliding right (left side)
            if !phoneVaultStyle && (dragOffset > 0 || revealedState == .leftActions) && onShare != nil && doc.visibility != "owner_private" {
                HStack {
                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                            dragOffset = 0
                            revealedState = .none
                        }
                        onShare?()
                    } label: {
                        VStack(spacing: 4) {
                            ZStack {
                                Circle()
                                    .fill(Color.black.opacity(0.70))
                                    .overlay(
                                        Circle()
                                            .stroke(
                                                LinearGradient(
                                                    colors: [
                                                        Color(hex: "#918457").opacity(0.95),
                                                        Color(hex: "#918457").opacity(0.35)
                                                    ],
                                                    startPoint: .topLeading,
                                                    endPoint: .bottomTrailing
                                                ),
                                                lineWidth: 1.5
                                            )
                                    )
                                    .shadow(color: Color(hex: "#918457").opacity(0.30), radius: 6, x: 0, y: 2)

                                Image(systemName: "square.and.arrow.up")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(Color.white.opacity(0.9))
                            }
                            .frame(width: 44, height: 44)

                            Text("Share")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.7))
                        }
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, 6)
                    .opacity(min(1.0, Double(max(0, dragOffset) / 40.0)))

                    Spacer()
                }
            }

            // Delete Action Button revealed on sliding left (right side)
            if !phoneVaultStyle && (dragOffset < 0 || revealedState == .rightAction) && onDelete != nil {
                HStack {
                    Spacer()

                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                            dragOffset = 0
                            revealedState = .none
                        }
                        onDelete?()
                    } label: {
                        VStack(spacing: 4) {
                            ZStack {
                                Circle()
                                    .fill(Color.black.opacity(0.70))
                                    .overlay(
                                        Circle()
                                            .stroke(
                                                LinearGradient(
                                                    colors: [
                                                        Color.red.opacity(0.95),
                                                        Color.red.opacity(0.35)
                                                    ],
                                                    startPoint: .topLeading,
                                                    endPoint: .bottomTrailing
                                                ),
                                                lineWidth: 1.5
                                            )
                                    )
                                    .shadow(color: Color.red.opacity(0.30), radius: 6, x: 0, y: 2)

                                Image(systemName: "trash")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(Color.red.opacity(0.9))
                            }
                            .frame(width: 44, height: 44)

                            Text("Delete")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Color.red.opacity(0.8))
                        }
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, 6)
                    .opacity(min(1.0, Double(abs(min(0, dragOffset)) / 40.0)))
                }
            }

            Group {
                if phoneVaultStyle { phoneRow } else { legacyRow }
            }
            .contentShape(Rectangle())
            .offset(x: dragOffset)
            .onTapGesture {
                if revealedState != .none {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                        dragOffset = 0
                        revealedState = .none
                    }
                } else {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onEdit()
                }
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 15, coordinateSpace: phoneVaultStyle ? CoordinateSpace.global : .local)
                    .onChanged { value in
                        let translation = value.translation.width
                        if phoneVaultStyle {
                            guard abs(translation) > abs(value.translation.height) else { return }
                            let start: CGFloat = revealedState == .leftActions ? leftRevealWidth : (revealedState == .rightAction ? rightRevealWidth : 0)
                            dragOffset = min(onShare == nil ? 0 : leftRevealWidth,
                                             max(onDelete == nil ? 0 : rightRevealWidth, start + translation))
                        } else if revealedState == .none {
                            if translation > 0 && onShare != nil && doc.visibility != "owner_private" {
                                dragOffset = min(leftRevealWidth + 15, translation)
                            } else if translation < 0 && onDelete != nil {
                                if translation > rightRevealWidth {
                                    dragOffset = translation
                                } else {
                                    dragOffset = rightRevealWidth + (translation - rightRevealWidth) * 0.75
                                }
                            }
                        } else if revealedState == .leftActions {
                            dragOffset = max(0, min(leftRevealWidth + 15, leftRevealWidth + translation))
                        } else if revealedState == .rightAction {
                            if translation > 0 {
                                dragOffset = min(0, rightRevealWidth + translation)
                            } else {
                                dragOffset = rightRevealWidth + translation * 0.75
                            }
                        }
                    }
                    .onEnded { value in
                        let translation = value.translation.width
                        let velocity = value.predictedEndTranslation.width - value.translation.width

                        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                            if phoneVaultStyle {
                                let deepDelete = translation < -220 && abs(translation) > abs(value.translation.height)
                                if deepDelete, let onDelete {
                                    revealedState = .none
                                    dragOffset = 0
                                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                                    onDelete()
                                } else {
                                    let threshold = leftRevealWidth / 2
                                    revealedState = dragOffset > threshold ? .leftActions : (dragOffset < -threshold ? .rightAction : .none)
                                    dragOffset = revealedState == .leftActions ? leftRevealWidth : (revealedState == .rightAction ? rightRevealWidth : 0)
                                }
                            } else if revealedState == .none {
                                if translation < -140 || (translation < -80 && velocity < -150) {
                                    // Deep swipe-through: trigger delete confirmation popup directly
                                    dragOffset = 0
                                    revealedState = .none
                                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                                    onDelete?()
                                } else if translation < -30 && onDelete != nil {
                                    dragOffset = rightRevealWidth
                                    revealedState = .rightAction
                                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                } else if translation > 30 && onShare != nil && doc.visibility != "owner_private" {
                                    dragOffset = leftRevealWidth
                                    revealedState = .leftActions
                                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                } else {
                                    dragOffset = 0
                                    revealedState = .none
                                }
                            } else if revealedState == .leftActions {
                                if translation < -20 {
                                    dragOffset = 0
                                    revealedState = .none
                                } else {
                                    dragOffset = leftRevealWidth
                                    revealedState = .leftActions
                                }
                            } else if revealedState == .rightAction {
                                if translation < -60 || velocity < -120 {
                                    // Swiped further left from revealed state -> trigger delete popup
                                    dragOffset = 0
                                    revealedState = .none
                                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                                    onDelete?()
                                } else if translation > 20 {
                                    dragOffset = 0
                                    revealedState = .none
                                } else {
                                    dragOffset = rightRevealWidth
                                    revealedState = .rightAction
                                }
                            }
                        }
                    }
            )
        }
    }
}

struct EditDocumentSheet: View {
    @State var doc: CompanyDocument
    @Bindable var vm: AppViewModel
    let isNew: Bool
    let companyStructure: String
    @Environment(AppState.self) private var appState
    @Environment(AuthViewModel.self) private var authVM
    @Environment(AccessController.self) private var accessController
    @Environment(\.dismiss) private var dismiss
    @State private var showDelete = false
    @State private var showRemoveFileConfirmation = false
    @State private var showShareSheet = false
    @State private var linkedBusinessReview: BusinessExpenseReview?
    @State private var isSaving = false
    @State private var saveError: String?
    @State private var showSaveError = false
    
    @State private var selectedPhotoItem: PhotosPickerItem? = nil
    @State private var showFileImporter = false
    @State private var isUploading = false
    @State private var uploadError: String? = nil
    @State private var canUploadSharedFile = false
    @State private var showPremiumUpgrade = false

    private var canManageSharedFile: Bool {
        authVM.currentUser?.id == doc.userId
    }

    private var canUploadFile: Bool {
        !isViewer && (canManageSharedFile || (!isNew && canUploadSharedFile))
    }

    private var cannotReplaceStoredFile: Bool {
        guard !canManageSharedFile, let url = doc.url else { return false }
        if url.contains("/CompanyDocuments/") { return true }
        guard let first = url.split(separator: "/").first else { return false }
        return UUID(uuidString: String(first)) != nil
    }
    
    @State private var inputMode: Int = 0 // 0 = File, 1 = Link
    
    private var uploadDateBinding: Binding<Date> {
        Binding {
            let df = DateFormatter()
            df.dateFormat = "MMM d, yyyy"
            if let str = doc.uploadDate, !str.isEmpty, let d = df.date(from: str) { return d }
            return Date()
        } set: { newDate in
            let df = DateFormatter()
            df.dateFormat = "MMM d, yyyy"
            doc.uploadDate = df.string(from: newDate)
        }
    }
    
    private var isViewer: Bool {
        !AppViewModel.resourceAllowsEdit(
            appState.resourceShares, actorID: appState.portfolioUserID,
            ownerID: doc.userId, companyID: doc.companyId,
            resourceType: "document", resourceID: doc.id,
            isOwnerPrivate: doc.visibility == "owner_private"
        )
    }

    private var canManageSharing: Bool {
        AppViewModel.resourceAllowsSharing(
            appState.resourceShares, actorID: appState.portfolioUserID,
            ownerID: doc.userId, companyID: doc.companyId,
            isOwnerPrivate: doc.visibility == "owner_private"
        )
    }
    
    struct Snapshot: Equatable {
        var name, type, url, uploadDate, notes: String
        var expiresAt: Date?
    }
    
    @State private var snapshot: Snapshot?

    private var currentSnapshot: Snapshot {
        Snapshot(name: doc.name, type: doc.type, url: doc.url ?? "", uploadDate: doc.uploadDate ?? "", notes: doc.notes ?? "", expiresAt: doc.expiresAt)
    }

    private var isDirty: Bool {
        guard let snap = snapshot else { return isNew && !doc.name.trimmingCharacters(in: .whitespaces).isEmpty }
        return snap != currentSnapshot
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color(hex: "#171717").ignoresSafeArea()
                
                ScrollView {
                    VStack(spacing: 16) {
                        SharedItemOverrideBanner(resourceId: doc.id, defaultCompanyId: doc.companyId)
                        
                        Group {
                            // 1. Document Info Card
                            ZifrSheetCard(title: "Document Info", icon: "doc.text.fill") {
                                VStack(spacing: 14) {
                                    ZifrField(label: "Document Name", placeholder: "Articles of Incorporation", text: Binding(get: { doc.name }, set: { doc.name = $0 }))
                                    
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text("Document Type").zifrLabel()
                                        HStack {
                                            Picker("Type", selection: Binding(get: { doc.type }, set: { doc.type = $0 })) {
                                                ForEach(CompanyDocument.types(for: companyStructure), id: \.self) { Text($0).tag($0) }
                                            }
                                            .pickerStyle(.menu)
                                            .tint(.white)
                                            Spacer()
                                        }
                                        .cifrField()
                                    }
                                    
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text("Upload Date").zifrLabel()
                                        HStack {
                                            DatePicker("Upload Date", selection: uploadDateBinding, displayedComponents: .date)
                                                .labelsHidden()
                                                .colorScheme(.dark)
                                                .tint(.zifrBlue)
                                            Spacer()
                                        }
                                        .cifrField()
                                    }

                                    Toggle("EXPIRATION OR RENEWAL", isOn: Binding(
                                        get: { doc.expiresAt != nil },
                                        set: { enabled in
                                            doc.expiresAt = enabled
                                                ? (doc.expiresAt ?? Calendar.current.date(byAdding: .year, value: 1, to: Date()))
                                                : nil
                                        }
                                    ))
                                    .font(.system(size: 11, weight: .bold))
                                    .tint(Color.zifrGold)

                                    if doc.expiresAt != nil {
                                        VStack(alignment: .leading, spacing: 6) {
                                            Text("Expiration Date").zifrLabel()
                                            DatePicker(
                                                "Expiration Date",
                                                selection: Binding(
                                                    get: { doc.expiresAt ?? Date() },
                                                    set: { doc.expiresAt = $0 }
                                                ),
                                                displayedComponents: .date
                                            )
                                            .labelsHidden()
                                            .tint(.zifrBlue)
                                            .cifrField()
                                        }
                                    }
                                }
                            }
                            
                            // 2. File & Storage Card
                            ZifrSheetCard(title: "File & Storage", icon: "folder.fill") {
                                VStack(spacing: 14) {
                                    Picker("Source", selection: $inputMode) {
                                        Text("Local File").tag(0)
                                        Text("External Link").tag(1)
                                    }
                                    .pickerStyle(.segmented)
                                    .disabled(cannotReplaceStoredFile)
                                    
                                    if inputMode == 0 {
                                        VStack(spacing: 12) {
                                            if !canManageSharedFile {
                                                Label(
                                                    canUploadSharedFile
                                                        ? "You can replace this file. The replacement is saved immediately."
                                                        : "The owner manages this document's file. You can still edit its details.",
                                                    systemImage: canUploadSharedFile ? "doc.badge.arrow.up" : "lock.shield"
                                                )
                                                    .font(.footnote)
                                                    .foregroundStyle(.secondary)
                                                    .frame(maxWidth: .infinity, alignment: .leading)
                                            }
                                            if let url = doc.url, !url.isEmpty,
                                               !url.hasPrefix("http") || url.contains("/CompanyDocuments/") {
                                                HStack {
                                                    Image(systemName: "doc.circle.fill")
                                                        .font(.system(size: 22))
                                                        .foregroundStyle(Color(hex: "#C1AA78"))
                                                    
                                                    VStack(alignment: .leading, spacing: 2) {
                                                        Text("Local File / Scan")
                                                            .font(.system(size: 13, weight: .bold))
                                                            .foregroundStyle(.white)
                                                        Text(url)
                                                            .font(.system(size: 10))
                                                            .foregroundStyle(Color.white.opacity(0.5))
                                                            .lineLimit(1)
                                                    }
                                                    Spacer()
                                                    
                                                    Button(role: .destructive) {
                                                        showRemoveFileConfirmation = true
                                                    } label: {
                                                        Image(systemName: "xmark.circle.fill")
                                                            .foregroundStyle(.red)
                                                            .font(.system(size: 16))
                                                    }
                                                    .accessibilityLabel("Remove document file")
                                                    .disabled(!canUploadFile || isUploading)
                                                    .confirmationDialog(
                                                        "Remove this file?",
                                                        isPresented: $showRemoveFileConfirmation,
                                                        titleVisibility: .visible
                                                    ) {
                                                        Button("Remove File", role: .destructive) {
                                                            guard doc.url == url else { return }
                                                            if canManageSharedFile {
                                                                doc.url = nil
                                                            } else {
                                                                isUploading = true
                                                                uploadError = nil
                                                                Task {
                                                                    do {
                                                                        try await DataRepository.shared.clearSharedDocumentFile(
                                                                            doc.id, expectedURL: url
                                                                        )
                                                                        await MainActor.run {
                                                                            doc.url = nil
                                                                            snapshot?.url = ""
                                                                            if let index = appState.documents.firstIndex(
                                                                                where: { $0.id == doc.id }
                                                                            ) {
                                                                                appState.documents[index].url = nil
                                                                            }
                                                                            isUploading = false
                                                                        }
                                                                    } catch {
                                                                        await MainActor.run {
                                                                            uploadError = DocumentFileFailure.message(for: error)
                                                                            isUploading = false
                                                                        }
                                                                    }
                                                                }
                                                            }
                                                        }
                                                        Button("Cancel", role: .cancel) {}
                                                    } message: {
                                                        Text(canManageSharedFile
                                                             ? "The file will be detached when you save this document."
                                                             : "The file will be detached now. A stored file may take a short time to finish deleting.")
                                                    }
                                                }
                                                .padding(12)
                                                .background(Color.white.opacity(0.05))
                                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                            }
                                            
                                            HStack(spacing: 12) {
                                                Button {
                                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                                    if canUploadSharedFile || accessController.request(
                                                        .documentUpload,
                                                        source: "document_file_upload",
                                                        appState: appState,
                                                        userId: authVM.currentUser?.id
                                                    ) {
                                                        showFileImporter = true
                                                    } else {
                                                        showPremiumUpgrade = true
                                                    }
                                                } label: {
                                                    HStack {
                                                        Spacer()
                                                        Image(systemName: "folder.badge.plus")
                                                        Text("Choose File")
                                                        Spacer()
                                                    }
                                                    .font(.system(size: 13, weight: .bold))
                                                    .foregroundStyle(.white)
                                                    .padding(.vertical, 12)
                                                    .background(Color.white.opacity(0.08))
                                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                                }
                                                .buttonStyle(.plain)
                                                .disabled(!canUploadFile)
                                                
                                                PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                                                    HStack {
                                                        Spacer()
                                                        Image(systemName: "photo.badge.plus")
                                                        Text("Choose Photo")
                                                        Spacer()
                                                    }
                                                    .font(.system(size: 13, weight: .bold))
                                                    .foregroundStyle(.white)
                                                    .padding(.vertical, 12)
                                                    .background(Color.white.opacity(0.08))
                                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                                }
                                                .disabled(!canUploadFile)
                                            }
                                            
                                            if isUploading {
                                                HStack(spacing: 8) {
                                                    ProgressView()
                                                        .tint(.zifrBlue)
                                                    Text("Updating document...")
                                                        .font(.system(size: 12))
                                                        .foregroundStyle(Color.white.opacity(0.6))
                                                }
                                                .padding(.top, 4)
                                            }
                                            
                                            if let err = uploadError {
                                                Text(err)
                                                    .font(.system(size: 11, weight: .medium))
                                                    .foregroundStyle(.red)
                                                    .padding(.top, 4)
                                            }
                                        }
                                    } else {
                                        ZifrField(label: "URL / Link", placeholder: "https://drive.google.com/...", text: Binding(get: { doc.url ?? "" }, set: { doc.url = $0 }), keyboardType: .URL)
                                            .disabled(cannotReplaceStoredFile)
                                    }
                                }
                            }
                            
                            // 3. Notes Card
                            ZifrSheetCard(title: "Notes", icon: "note.text") {
                                TextEditor(text: Binding(get: { doc.notes ?? "" }, set: { doc.notes = $0 }))
                                    .font(.system(size: 13)).foregroundStyle(.white)
                                    .scrollContentBackground(.hidden).frame(minHeight: 80)
                                    .padding(12).background(Color.white.opacity(0.05))
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                            }

                            ResourceConnectionsSection(reference: ResourceReference(kind: .document, resourceId: doc.id))
                            
                            // MARK: – Actions
                            if !isNew {
                                if canManageSharing || (canManageSharedFile && doc.visibility == "owner_private") {
                                    ZifrSheetCard(title: "ACTIONS", icon: "slider.horizontal.3") {
                                        VStack(spacing: 12) {
                                            if canManageSharedFile, doc.visibility == "owner_private", let review = appState.businessExpenseReviews.first(where: { $0.documents.contains { $0.id == doc.id } }) {
                                                Button("Open business expense review") { linkedBusinessReview = review }
                                            }
                                            // Share Document
                                            if canManageSharing {
                                                Button {
                                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                                    if doc.visibility != "owner_private" { showShareSheet = true }
                                                } label: {
                                                    VStack(spacing: 4) {
                                                        HStack(spacing: 6) {
                                                            Image(systemName: "person.crop.circle.badge.plus")
                                                            Text("Share Document")
                                                        }
                                                        .font(.system(size: 13, weight: .semibold))
                                                        Text("Generate a share link for collaborators")
                                                            .font(.system(size: 10, weight: .regular))
                                                            .foregroundStyle(Color.white.opacity(0.6))
                                                    }
                                                    .frame(maxWidth: .infinity)
                                                    .padding(.vertical, 10)
                                                }
                                                .buttonStyle(MiloomSecondaryButtonStyle())
                                            }
                                        }
                                    }

                                }
                                // ── Unencapsulated Bottom Delete Button ─────
                                Button(role: .destructive) {
                                    UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                                    showDelete = true
                                } label: {
                                    HStack {
                                        Spacer()
                                        Image(systemName: "trash")
                                        Text("Delete \(doc.name.isEmpty ? "Document" : doc.name)")
                                        Spacer()
                                    }
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.red)
                                    .padding(.vertical, 14)
                                    .background(Color.white.opacity(0.05))
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                }
                                .buttonStyle(.plain)
                                .confirmationDialog(
                                    "Delete \"\(doc.name.isEmpty ? "this document" : doc.name)\"?",
                                    isPresented: $showDelete,
                                    titleVisibility: .visible
                                ) {
                                    Button("Delete Document", role: .destructive) {
                                        vm.deleteDoc(doc, appState: appState)
                                        dismiss()
                                    }
                                    Button("Cancel", role: .cancel) {}
                                } message: {
                                    Text("This removes the document from Miloom. Its stored file may take a short time to finish deleting. This action cannot be undone.")
                                }
                            }
                        }
                        .disabled(isViewer || isSaving)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 16)
                    .padding(.bottom, 40)
                }
            }
            .navigationTitle(isNew ? "New Document" : "Edit Document")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                snapshot = currentSnapshot
                if !isNew && !canManageSharedFile {
                    Task {
                        canUploadSharedFile = await DataRepository.shared
                            .canUploadSharedDocumentFile(doc.id)
                    }
                }
                
                if (doc.uploadDate ?? "").isEmpty {
                    let df = DateFormatter()
                    df.dateFormat = "MMM d, yyyy"
                    doc.uploadDate = df.string(from: Date())
                }
                if let url = doc.url, url.hasPrefix("http"),
                   !url.contains("/CompanyDocuments/") {
                    inputMode = 1
                }
            }
            .onChange(of: selectedPhotoItem) { _, item in
                guard let item = item else { return }
                guard canUploadSharedFile || accessController.request(
                    .documentUpload,
                    source: "document_photo_upload",
                    appState: appState,
                    userId: authVM.currentUser?.id
                ) else {
                    selectedPhotoItem = nil
                    showPremiumUpgrade = true
                    return
                }
                isUploading = true
                uploadError = nil
                
                Task {
                    do {
                        if let data = try? await item.loadTransferable(type: Data.self) {
                            let maxSize = 25 * 1024 * 1024 // 25 MB
                            guard data.count <= maxSize else {
                                throw NSError(domain: "App", code: -3, userInfo: [NSLocalizedDescriptionKey: "File is too large (\(data.count / 1_048_576) MB). Maximum size is 25 MB."])
                            }
                            let fileName = "Photo_\(Int(Date().timeIntervalSince1970)).jpg"
                            let oldURL = snapshot?.url ?? ""
                            let uploadUrl = try await DataRepository.shared.uploadDocumentFile(
                                fileData: data, fileName: fileName, contentType: "image/jpeg",
                                ownerUserID: doc.userId, documentID: isNew ? nil : doc.id,
                                expectedURL: oldURL.isEmpty ? nil : oldURL
                            )
                            
                            await MainActor.run {
                                doc.url = uploadUrl
                                if !canManageSharedFile {
                                    snapshot?.url = uploadUrl
                                    if let index = appState.documents.firstIndex(where: { $0.id == doc.id }) {
                                        appState.documents[index].url = uploadUrl
                                    }
                                }
                                if doc.name.isEmpty || doc.name == "New Document" {
                                    doc.name = "Photo - \(doc.type)"
                                }
                                isUploading = false
                                selectedPhotoItem = nil
                            }
                        } else {
                            throw NSError(domain: "App", code: -1, userInfo: [NSLocalizedDescriptionKey: "Failed to load photo data."])
                        }
                    } catch {
                        await MainActor.run {
                            uploadError = DocumentFileFailure.message(for: error)
                            isUploading = false
                            // Let the same photo trigger a new attempt after a
                            // failed upload; PhotosPicker otherwise keeps it selected.
                            selectedPhotoItem = nil
                        }
                    }
                }
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.pdf, .image, .plainText, .data],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    isUploading = true
                    uploadError = nil
                    
                    Task {
                        do {
                            guard url.startAccessingSecurityScopedResource() else {
                                throw NSError(domain: "App", code: -2, userInfo: [NSLocalizedDescriptionKey: "Permission denied for this file."])
                            }
                            defer { url.stopAccessingSecurityScopedResource() }
                            
                            let data = try Data(contentsOf: url)
                            let maxSize = 25 * 1024 * 1024 // 25 MB
                            guard data.count <= maxSize else {
                                throw NSError(domain: "App", code: -3, userInfo: [NSLocalizedDescriptionKey: "File is too large (\(data.count / 1_048_576) MB). Maximum size is 25 MB."])
                            }
                            let fileName = url.lastPathComponent
                            
                            let uti = url.pathExtension.lowercased()
                            let contentType: String
                            switch uti {
                            case "pdf": contentType = "application/pdf"
                            case "png": contentType = "image/png"
                            case "jpg", "jpeg": contentType = "image/jpeg"
                            case "heic": contentType = "image/heic"
                            case "gif": contentType = "image/gif"
                            case "txt": contentType = "text/plain"
                            case "doc": contentType = "application/msword"
                            case "docx": contentType = "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
                            case "xls": contentType = "application/vnd.ms-excel"
                            case "xlsx": contentType = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
                            case "csv": contentType = "text/csv"
                            default: contentType = "application/octet-stream"
                            }
                            
                            let oldURL = snapshot?.url ?? ""
                            let uploadUrl = try await DataRepository.shared.uploadDocumentFile(
                                fileData: data, fileName: fileName, contentType: contentType,
                                ownerUserID: doc.userId, documentID: isNew ? nil : doc.id,
                                expectedURL: oldURL.isEmpty ? nil : oldURL
                            )
                            
                            await MainActor.run {
                                doc.url = uploadUrl
                                if !canManageSharedFile {
                                    snapshot?.url = uploadUrl
                                    if let index = appState.documents.firstIndex(where: { $0.id == doc.id }) {
                                        appState.documents[index].url = uploadUrl
                                    }
                                }
                                if doc.name.isEmpty || doc.name == "New Document" {
                                    doc.name = url.deletingPathExtension().lastPathComponent
                                }
                                isUploading = false
                            }
                        } catch {
                            await MainActor.run {
                                uploadError = DocumentFileFailure.message(for: error)
                                isUploading = false
                            }
                        }
                    }
                case .failure(let error):
                    uploadError = "Miloom couldn’t open the selected file. Choose it again from Files."
                }
            }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(isNew ? "New Document" : "Edit Document")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(Color(hex: "#C1AA78"))
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { 
                        if isNew {
                            // Only delete if it was already saved (e.g. scan flow saves before opening sheet)
                            if appState.documents.contains(where: { $0.id == doc.id }) {
                                vm.deleteDoc(doc, appState: appState)
                            }
                        } else if let snap = snapshot {
                            doc.name = snap.name
                            doc.type = snap.type
                            doc.url = snap.url
                            doc.uploadDate = snap.uploadDate
                            doc.notes = snap.notes
                            doc.expiresAt = snap.expiresAt
                        }
                        dismiss() 
                    }
                    .foregroundStyle(Color.white.opacity(0.5))
                    .disabled(isSaving || isUploading)
                }

                ToolbarItem(placement: .confirmationAction) {
                    if !isViewer {
                        Button(isSaving ? "Saving…" : "Save") {
                            guard !isSaving else { return }
                            let draft = doc
                            isSaving = true
                            Task { @MainActor in
                                defer { isSaving = false }
                                do {
                                    try await vm.saveDocumentConfirmed(draft, appState: appState)
                                    dismiss()
                                } catch {
                                    saveError = ResourceSaveFailure.message(for: error, resource: "document")
                                    showSaveError = true
                                }
                            }
                        }
                            .font(.system(size: 15, weight: .black))
                            .foregroundStyle(isDirty ? Color.green : .white)
                            .disabled(isUploading || isSaving)
                    }
                }
            }
            .interactiveDismissDisabled(isNew || isSaving || isUploading)
            .alert("Document Not Saved", isPresented: $showSaveError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(saveError ?? "Your changes have not been saved. Please try again.")
            }
            .sheet(item: $linkedBusinessReview) { BusinessExpenseReviewSheet(initialReview: $0) }
            .sheet(isPresented: $showShareSheet) {
                ShareEntitySheet(resourceId: doc.id, resourceType: "document", resourceTitle: doc.name.isEmpty ? "Document" : doc.name)
            }
            .sheet(isPresented: $showPremiumUpgrade) {
                PremiumUpgradeView(gate: accessController.pendingGate)
            }
        }
    }
}

// MARK: - Document Viewer
struct DocumentViewerView: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    
    var isLocalFile: Bool {
        url.isFileURL
    }
    
    var isPDF: Bool {
        url.pathExtension.lowercased() == "pdf"
    }
    
    var body: some View {
        if isLocalFile {
            NavigationStack {
                ZStack {
                    Color(hex: "#171717").ignoresSafeArea()
                    
                    Group {
                        if isPDF {
                            PDFKitView(url: url)
                        } else if let uiImage = UIImage(contentsOfFile: url.path) {
                            ScrollView([.horizontal, .vertical]) {
                                Image(uiImage: uiImage)
                                    .resizable()
                                    .scaledToFit()
                            }
                        } else {
                            VStack(spacing: 12) {
                                Image(systemName: "doc.text")
                                    .font(.system(size: 40))
                                    .foregroundStyle(.white.opacity(0.4))
                                Text("Unsupported offline file format")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.6))
                            }
                        }
                    }
                }
                .navigationTitle(url.lastPathComponent)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") {
                            dismiss()
                        }
                        .foregroundStyle(Color.white.opacity(0.6))
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        ShareLink(item: url) {
                            Image(systemName: "square.and.arrow.up")
                                .foregroundStyle(Color.zifrBlue)
                        }
                    }
                }
            }
        } else {
            SafariView(url: url)
        }
    }
}

struct PDFKitView: UIViewRepresentable {
    let url: URL
    @Environment(\.verticalScrollIndicatorVisibility) private var verticalIndicatorVisibility
    
    func makeUIView(context: Context) -> MiloomPDFView {
        let pdfView = MiloomPDFView()
        pdfView.document = PDFDocument(url: url)
        pdfView.autoScales = true
        pdfView.backgroundColor = UIColor(red: 0.09, green: 0.09, blue: 0.09, alpha: 1.0)
        return pdfView
    }
    
    func updateUIView(_ uiView: MiloomPDFView, context: Context) {
        uiView.hidesVerticalScrollIndicator = verticalIndicatorVisibility == .never
    }
}

// PDFKit manages its own UIKit scroll view outside SwiftUI's scroll settings.
final class MiloomPDFView: PDFView {
    var hidesVerticalScrollIndicator = false {
        didSet {
            if hidesVerticalScrollIndicator != oldValue { setNeedsLayout() }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard hidesVerticalScrollIndicator else { return }

        var ancestor = documentView?.superview
        while let view = ancestor, view !== self {
            if let scrollView = view as? UIScrollView {
                scrollView.showsVerticalScrollIndicator = false
            }
            ancestor = view.superview
        }
    }
}

// MARK: - Safari View
struct SafariView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: url)
    }
    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}
}

struct IdentifiableURL: Identifiable {
    let id = UUID()
    let url: URL
}

struct CategoryGridCard: View {
    let title: String
    let icon: String
    let count: Int
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top) {
                    Image(systemName: icon)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(isSelected ? Color(hex: "#918457") : .white)
                    
                    Spacer()
                    
                    if count > 0 {
                        Text("\(count)")
                            .font(.system(size: 10, weight: .black))
                            .foregroundStyle(isSelected ? Color(hex: "#918457") : .white)
                            .frame(width: 20, height: 20)
                            .background(isSelected ? Color(hex: "#918457").opacity(0.15) : Color.white.opacity(0.15))
                            .clipShape(Circle())
                    }
                }
                
                Text(title)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(isSelected ? Color(hex: "#918457") : Color.white.opacity(0.7))
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 13)
            .frame(height: 60)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 16)
                    .fill(isSelected ? Color.black.opacity(0.40) : Color.black.opacity(0.70))
            )
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(
                        LinearGradient(
                            colors: [
                                Color(hex: "#918457"),
                                Color(hex: "#918457").opacity(0.3)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1.5
                    )
            )
            .shadow(color: Color.black.opacity(0.4), radius: 6, x: 0, y: 3)
        }
    }
}

private struct ReceiptVaultCard: View {
    let item: ReceiptVaultItem
    let sourceEntity: String?
    let onOpen: () -> Void
    let onReview: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: item.document.url?.lowercased().hasSuffix(".pdf") == true ? "doc.richtext" : "photo")
                    .font(.title3).foregroundStyle(Color.zifrGold)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.merchant.isEmpty ? "Receipt" : item.merchant).font(.subheadline.bold())
                    Text(item.document.name).font(.caption).foregroundStyle(.secondary)
                    Text("\(item.category) · \(item.date.isEmpty ? "Date unavailable" : (item.review == nil ? "Added " : "") + String(item.date.prefix(10)))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if item.document.visibility == "owner_private" {
                    Image(systemName: "lock.fill").font(.caption).foregroundStyle(Color.zifrGold).accessibilityLabel("Private receipt")
                }
            }
            if let review = item.review {
                Text("Paid from \([sourceEntity, review.source.institutionName, review.source.accountName].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))")
                    .font(.caption).foregroundStyle(.secondary)
                HStack(alignment: .top) {
                    Text("Purchase \(BusinessExpensePolicy.money(review.source.amount, currency: review.source.currency))")
                    Spacer()
                    if let allocation = review.allocation {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("Business \(BusinessExpensePolicy.money(review.businessAmount, currency: review.source.currency))")
                            Text("\(NSDecimalNumber(value: allocation.businessBasisPoints).dividing(by: 100).stringValue)% business use")
                                .foregroundStyle(.secondary)
                        }
                    }
                }.font(.caption)
                Text(review.statusLabel).font(.caption).foregroundStyle(Color.zifrGold)
            } else {
                Text("Not linked to an expense review").font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 16) {
                Button(action: onOpen) { Label("Open receipt", systemImage: "paperclip") }
                    .disabled(item.document.url?.isEmpty != false)
                Spacer(minLength: 0)
                Button(item.review == nil ? "Details" : "Expense review", action: onReview)
            }.font(.caption.bold()).buttonStyle(.plain).foregroundStyle(Color.zifrGold)
        }
        .padding(14).background(Color(hex: "#1C1C1E"))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.zifrGold.opacity(0.4), lineWidth: 1))
    }
}
