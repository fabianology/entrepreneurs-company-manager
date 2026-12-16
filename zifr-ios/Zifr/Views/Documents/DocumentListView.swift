import SwiftUI
import SafariServices
import PhotosUI
import PDFKit
import VisionKit

struct DocumentListView: View {
    enum Presentation {
        case combined
        case scrolling
        case categories
        case attachments
        case detail
    }

    let company: Company
    let documents: [CompanyDocument]
    @Bindable var vm: AppViewModel
    var hideActionBar: Bool = false
    var canEdit: Bool = true
    var presentation: Presentation = .combined
    var categorySelection: Binding<String>?
    var landscapeSelection: Binding<UUID?>?
    var topContentInset: CGFloat?
    var phoneReportShare: AnyView?
    var phoneReportNavigation: AnyView?
    @Environment(MiloomDuoLayoutState.self) private var layout
    private var usesV3Vault: Bool { phoneReportShare != nil || (layout.isDuoDevice && !onboardingState.isTutorialActive) }
    @Environment(\.duoFloatingFooterHeight) private var floatingFooterHeight
    @Environment(\.usesDuoSidebarBack) private var usesSidebarBack
    @State private var phoneDetailID: UUID?
    @State private var editingDetailDocument = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .title3) private var vaultActionHeight: CGFloat = 46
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
    @FocusState private var receiptSearchFocused: Bool
    @State private var receiptYear = "All years"
    @State private var receiptCategory = "All categories"
    @State private var receiptReview: BusinessExpenseReview?
    @State private var documentOpenError = false
    @State private var isScanning = false
    @State private var isProcessingScan = false
    @State private var capturedPages: [UIImage] = []
    @State private var scanActorID: UUID?
    @State private var scanDraft: CompanyDocument?
    @State private var scanFileToDiscard: URL?
    @State private var savedScan: CompanyDocument?
    @State private var revealScannedDocumentID: UUID?
    @State private var scanError: String?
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
        // Keep Scan above the floating Search row when sharing a Duo pane.
        (hideActionBar ? 10 : 20) + floatingFooterHeight
    }

    private var usesExpandedVaultDesign: Bool {
        layout.usesExpandedDuoDesign && !onboardingState.isTutorialActive
    }

    var grouped: [String: [CompanyDocument]] {
        Dictionary(grouping: documents) {
            usesExpandedVaultDesign ? $0.landscapeVaultType : CompanyDocument.normalizeType($0.type)
        }
    }

    private var landscapeDocument: CompanyDocument? {
        guard let id = landscapeSelection?.wrappedValue else { return nil }
        return documents.first { $0.id == id }
    }

    private var selectedType: String {
        categorySelection?.wrappedValue ?? localSelectedType
    }

    private func selectType(_ type: String) {
        if let doc = landscapeDocument, type != "All", doc.landscapeVaultType != type {
            landscapeSelection?.wrappedValue = nil
        }
        if let categorySelection {
            categorySelection.wrappedValue = type
        } else {
            localSelectedType = type
        }
    }

    var body: some View {
        ZStack(alignment: .top) {
            if presentation == .detail {
                if let doc = landscapeDocument {
                    phoneDocumentDetail(doc, onBack: { landscapeSelection?.wrappedValue = nil })
                } else {
                    ContentUnavailableView("Select a document", systemImage: "doc.text",
                                           description: Text("Choose a document from the list to see its details."))
                        .foregroundStyle(PhoneBentoStyle.secondaryInk)
                }
            } else if usesV3Vault {
                phoneVault(share: phoneReportShare)
                    .opacity(usesSidebarBack && phoneDetailID != nil ? 0 : 1)
                    .allowsHitTesting(!usesSidebarBack || phoneDetailID == nil)
                    .accessibilityHidden(usesSidebarBack && phoneDetailID != nil)
                    .overlay {
                        if usesSidebarBack, let doc = documents.first(where: { $0.id == phoneDetailID }) {
                            phoneDocumentDetail(doc, onBack: { phoneDetailID = nil })
                        }
                    }
                    .navigationDestination(isPresented: Binding(
                        get: { !usesSidebarBack && phoneDetailID != nil },
                        set: { if !$0 { phoneDetailID = nil } }
                    )) {
                        if let doc = documents.first(where: { $0.id == phoneDetailID }) {
                            phoneDocumentDetail(doc)
                        }
                    }
                    .onChange(of: documents.first { $0.id == phoneDetailID }?.id) { _, id in
                        if id == nil { phoneDetailID = nil }
                    }
            } else {
                switch presentation {
                case .combined:
                    combinedContent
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
                    .floatingFooterOnDuo(floatingFooterHeight > 0, spacing: 0) {
                        if canEdit {
                            scanButton.padding(.bottom, hideActionBar ? 10 : 20)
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
                case .detail:
                    EmptyView()
                }
            }
        }
        .overlay(alignment: .bottom) {
            if presentation == .combined && !usesV3Vault && canEdit {
                scanButton.padding(.bottom, scanButtonBottomInset)
            }
        }
        .overlay {
            if isProcessingScan {
                ZStack {
                    Color.black.opacity(0.55).ignoresSafeArea()
                    VStack(spacing: PhoneBentoSpacing.item) {
                        ReportLoadingArtwork()
                        Text("Preparing scan…")
                            .font(PhoneBentoStyle.rowTitle)
                            .foregroundStyle(.white)
                    }
                    .padding(PhoneBentoSpacing.section)
                    .background { PhoneReportSectionGlass() }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("vault.scan.processing")
                }
            }
        }
        .task {
            #if !(DEBUG && targetEnvironment(simulator) && MILOOM_LAYOUT_PREVIEW)
            if presentation != .attachments && presentation != .detail {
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
        .sheet(item: $scanDraft, onDismiss: finishScanReview) { doc in
            EditDocumentSheet(doc: doc, vm: vm, isNew: true, companyStructure: company.structure,
                              scanActorID: scanActorID, onScanSaved: { savedScan = $0 })
        }
        .fullScreenCover(isPresented: $isScanning, onDismiss: prepareCapturedScan) {
            DocumentScannerView(
                onCancel: {
                    isScanning = false
                },
                onComplete: { images in
                    capturedPages = images
                    isScanning = false
                },
                onError: { error in
                    isScanning = false
                    scanError = "The camera scan couldn’t finish. Try scanning again."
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
            Text("Use Google Gemini to suggest a name and category from the scan, or enter the details manually.")
        }
        .alert("Could Not Scan", isPresented: Binding(
            get: { scanError != nil },
            set: { if !$0 { scanError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(scanError ?? "")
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
                let known = CompanyDocument.types(for: company.structure)
                let extra = grouped.keys.filter { !known.contains($0) }.sorted()
                ForEach(known + extra, id: \.self) { type in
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
        guard !isScanning, !isProcessingScan, scanDraft == nil else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        guard VNDocumentCameraViewController.isSupported else {
            scanError = "Document scanning needs a supported camera. You can attach a file or photo from Add Document."
            return
        }
        guard accessController.request(
            .documentUpload,
            source: "document_scanner",
            appState: appState,
            userId: authVM.currentUser?.id
        ) else {
            showPremiumUpgrade = true
            return
        }
        guard let actor = appState.portfolioUserID else {
            scanError = "Sign in again before scanning."
            return
        }
        scanActorID = actor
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
        let items = filteredReceipts
        let years = ["All years"] + Set(receiptItems.map(\.year)).sorted(by: >)
        let categories = ["All categories"] + Set(receiptItems.map(\.category)).sorted()
        let months = items.reduce(into: [String]()) { result, item in
            if !result.contains(item.month) { result.append(item.month) }
        }
        return VStack(alignment: .leading, spacing: PhoneBentoSpacing.panelInset) {
            if usesExpandedVaultDesign {
                PhoneReviewField { receiptSearchField }
            } else {
                Text("Receipts for \(company.name)").font(.headline).foregroundStyle(.white)
                Text("Business receipts are filed with the assigned Entity. The original payment source stays linked.")
                    .font(.caption).foregroundStyle(.secondary)
                receiptSearchField
                    .padding(12)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
            }
            let filters = usesExpandedVaultDesign && typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: PhoneBentoSpacing.item))
                : AnyLayout(HStackLayout(spacing: usesExpandedVaultDesign ? PhoneBentoSpacing.item : nil))
            filters {
                receiptFilter("Year", selection: $receiptYear, options: years)
                    .accessibilityIdentifier("vault.receipts.year")
                receiptFilter("Expense category", selection: $receiptCategory, options: categories)
                    .accessibilityIdentifier("vault.receipts.category")
                if !usesExpandedVaultDesign { Spacer(minLength: 0) }
            }
            Text("\(items.count) receipt\(items.count == 1 ? "" : "s")")
                .font(PhoneBentoStyle.rowSubtitle)
                .foregroundStyle(usesExpandedVaultDesign ? PhoneBentoStyle.secondaryInk : .secondary)
            if let error = appState.businessExpenseLoadError {
                Text("Receipt context could not refresh: \(error)").font(.caption).foregroundStyle(.orange)
                Button("Retry") { Task { await TaxOpportunitiesViewModel().refresh(appState) } }
            }
            if items.isEmpty {
                Text(receiptItems.isEmpty ? "Upload a photo or PDF from an expense review to file it here automatically. Existing Vault receipts also appear here." : "No receipts match these filters.")
                    .font(.subheadline).foregroundStyle(PhoneBentoStyle.secondaryInk)
                    .padding(.vertical, PhoneBentoSpacing.panelInset)
            }
            ForEach(months, id: \.self) { month in
                let group = items.filter { $0.month == month }
                let heading = Text(group.first?.monthLabel ?? month)
                if usesExpandedVaultDesign {
                    heading.phoneSectionHeading(panelProvidesInset: true).padding(.top, PhoneBentoSpacing.label)
                } else {
                    heading.font(.subheadline.bold()).foregroundStyle(.secondary).padding(.top, 6)
                }
                ForEach(group) { item in
                    ReceiptVaultCard(
                        item: item,
                        sourceEntity: appState.companies.first { $0.id == item.review?.source.sourceCompanyId }?.name,
                        usesV3Style: usesExpandedVaultDesign,
                        isSelected: landscapeSelection?.wrappedValue == item.document.id,
                        onOpen: { openDocument(item.document) },
                        onReview: {
                            if item.review != nil {
                                selectDocument(item.document)
                            } else if landscapeSelection?.wrappedValue == item.document.id {
                                landscapeSelection?.wrappedValue = nil
                            } else {
                                openDocumentDetails(item.document)
                            }
                        }
                    )
                    .id(item.document.id)
                }
            }
        }
    }

    private var receiptSearchField: some View {
        let placeholder: LocalizedStringKey = usesExpandedVaultDesign ? "Search receipts" : "Search merchant, category, or account"
        return HStack(spacing: PhoneBentoSpacing.item) {
            Image(systemName: "magnifyingglass").accessibilityHidden(true)
            TextField(placeholder, text: $receiptQuery)
                .font(.subheadline)
                .autocorrectionDisabled()
                .focused($receiptSearchFocused)
                .submitLabel(usesExpandedVaultDesign ? .search : .return)
                .onSubmit { receiptSearchFocused = false }
                .accessibilityIdentifier("vault.receipts.search")
        }
    }

    @ViewBuilder
    private func receiptFilter(_ title: LocalizedStringKey, selection: Binding<String>, options: [String]) -> some View {
        let picker = Picker(title, selection: selection) {
            ForEach(options, id: \.self) { Text($0).tag($0) }
        }
        if usesExpandedVaultDesign {
            Menu {
                picker
            } label: {
                HStack(spacing: PhoneBentoSpacing.item) {
                    Text(selection.wrappedValue).lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2.weight(.semibold))
                        .accessibilityHidden(true)
                }
                .font(PhoneBentoStyle.rowTitle)
                .foregroundStyle(.white)
                .padding(.horizontal, PhoneBentoSpacing.tileInset)
                .frame(minHeight: 44)
                .background(PhoneBentoStyle.tile, in: Capsule())
                .contentShape(Capsule())
            }
            .accessibilityLabel(Text(title))
            .accessibilityValue(Text(selection.wrappedValue))
        } else {
            picker.pickerStyle(.menu).tint(.zifrGold)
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
        if let landscapeSelection { landscapeSelection.wrappedValue = doc.id }
        else if usesV3Vault { phoneDetailID = doc.id }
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
            phoneVaultStyle: usesV3Vault,
            vaultCategory: usesExpandedVaultDesign ? doc.landscapeVaultType : nil,
            isSelected: landscapeSelection?.wrappedValue == doc.id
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
        guard let docUrl = doc.url, !docUrl.isEmpty else { documentOpenError = true; return }
        if VaultLocalFile.isLocal(docUrl) {
            if doc.userId == appState.portfolioUserID,
               let localURL = try? VaultLocalFile.resolve(docUrl, documentID: doc.id) {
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

    private func prepareCapturedScan() {
        let pages = capturedPages
        capturedPages = []
        guard !pages.isEmpty else { return }

        guard let scanActorID, scanActorID == appState.portfolioUserID else { return }
        let useAI = aiConsentStatus == "yes"
        isProcessingScan = true
        Task { @MainActor in
            defer { isProcessingScan = false }
            var suggestion: [String: String]?
            if useAI, accessController.permits(.aiAction, appState: appState, userId: authVM.currentUser?.id),
               let text = try? await DocumentProcessor.shared.extractText(from: pages),
               !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                suggestion = await GeminiService.shared.categorizeDocument(
                    text: text, isPersonal: company.structure == "Personal"
                )
                await accessController.refresh()
            }

            var draft = vm.addDocument(appState: appState, userId: company.userId, companyId: company.id)
            let filename = "Scan-\(draft.id.uuidString)"
            let pdf = await Task.detached(priority: .userInitiated) {
                DocumentProcessor.shared.generatePDF(from: pages, filename: filename)
            }.value
            guard let pdf else {
                scanError = "Miloom couldn’t prepare the PDF. Try scanning again."
                return
            }

            let name = suggestion?["name"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            draft.name = name.flatMap { $0.isEmpty ? nil : $0 } ?? "Scanned Document"
            let category = suggestion?["category"] ?? "Other"
            draft.type = usesExpandedVaultDesign && CompanyDocument.landscapeVaultType(for: category) == "Health"
                ? "Health" : CompanyDocument.normalizeType(category)
            draft.uploadDate = suggestion?["date"]
            draft.notes = suggestion?["notes"]
            draft.url = pdf.absoluteString

            guard scanActorID == appState.portfolioUserID else {
                try? FileManager.default.removeItem(at: pdf)
                return
            }
            scanFileToDiscard = pdf
            scanDraft = draft
        }
    }

    private func finishScanReview() {
        if let scanFileToDiscard {
            do { try FileManager.default.removeItem(at: scanFileToDiscard) }
            catch { AppDiagnostics.failure("documents", "discard_scan", error: error) }
            self.scanFileToDiscard = nil
        }

        scanActorID = nil
        guard let document = savedScan else { return }
        savedScan = nil
        vm.searchQuery = ""
        let category = usesExpandedVaultDesign ? document.landscapeVaultType : CompanyDocument.normalizeType(document.type)
        receiptQuery = ""
        receiptYear = "All years"
        receiptCategory = "All categories"
        selectType(category)
        revealScannedDocumentID = document.id
        if usesV3Vault { openDocumentDetails(document) } else { openDocument(document) }
    }
}

private extension DocumentListView {
    private func phoneDocumentDetail(_ doc: CompanyDocument, onBack: (() -> Void)? = nil) -> some View {
        PhoneDocumentDetail(doc: doc, companyName: company.name,
                            onEdit: canEditDocument(doc) ? { editingDetailDocument = true } : nil,
                            onOpen: { openDocument(doc) }, onBack: onBack,
                            vaultCategory: usesExpandedVaultDesign ? doc.landscapeVaultType : nil,
                            isInDuoLeftPane: presentation == .detail)
            .id(doc.id)
            .sheet(isPresented: $editingDetailDocument) {
                EditDocumentSheet(doc: doc, vm: vm, isNew: false, companyStructure: company.structure)
            }
            .overlay(alignment: .bottom) { phoneReportNavigation }
            .toolbar(onBack == nil ? .hidden : .automatic, for: .tabBar)
            .toolbar(.hidden, for: .navigationBar)
    }

    func phoneVault(share: AnyView?) -> some View {
        let byType = grouped
        let knownTypes = CompanyDocument.types(for: company.structure).map {
            usesExpandedVaultDesign && $0 == "Estate" ? "Health" : $0
        }
        let types = knownTypes + byType.keys.filter { !knownTypes.contains($0) }.sorted()
        let visible = selectedType == "All" ? types.flatMap { byType[$0] ?? [] } : byType[selectedType] ?? []
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: PhoneBentoSpacing.section) {
                    if presentation != .attachments {
                        VStack(spacing: PhoneBentoSpacing.item) {
                            PhoneReportHeader(title: "Vault", companyName: company.name, share: share)
                            VStack(spacing: PhoneBentoSpacing.item) {
                                HStack(spacing: PhoneBentoSpacing.item) {
                                    phoneFilter("All", count: documents.count)
                                    if usesExpandedVaultDesign && canEdit { vaultScanButton }
                                }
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
                    }
                    if presentation != .categories {
                        VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                            HStack {
                                Text(usesExpandedVaultDesign && selectedType == "Receipts" ? "Receipts" : "Documents")
                                    .phoneSectionHeading(panelProvidesInset: true)
                                Spacer()
                                if canEdit && !usesExpandedVaultDesign {
                                    Button(action: startScanning) {
                                        Label("Scan", systemImage: "viewfinder").font(.footnote)
                                            .padding(.horizontal, 12).padding(.vertical, 5)
                                            .background(PhoneBentoStyle.tile, in: Capsule())
                                            .frame(minHeight: 44)
                                    }
                                    .accessibilityIdentifier("vault.scan")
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
                                        configuredRow(doc).id(doc.id)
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
                }
                .padding(.horizontal, PhoneCommandCenterContentWidth.sideInset)
                .padding(.top, topContentInset ?? 12)
                .padding(.bottom, 104)
                .duoSideScrollTarget(.documents)
            }
            .task(id: revealScannedDocumentID) {
                guard let id = revealScannedDocumentID else { return }
                await Task.yield()
                guard !Task.isCancelled else { return }
                proxy.scrollTo(id, anchor: .center)
            }
        }
        .background { EntityReportBackdrop() }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(usesExpandedVaultDesign ? .interactively : .automatic)
        .buttonStyle(.plain)
        .foregroundStyle(.white)
    }

    private var vaultScanButton: some View {
        let shape = RoundedRectangle(cornerRadius: 13)
        return Button(action: startScanning) {
            Label("Scan", systemImage: "viewfinder")
                .font(PhoneBentoStyle.rowTitle)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, PhoneBentoSpacing.panelInset)
                .frame(minHeight: vaultActionHeight)
                .background(Color.zifrGreen, in: shape)
                .overlay { shape.strokeBorder(.white.opacity(0.24)) }
                .shadow(color: .zifrGreen.opacity(0.75), radius: 9)
                .contentShape(shape)
        }
        .accessibilityIdentifier("vault.scan")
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
            .frame(maxWidth: .infinity, minHeight: isAll ? (usesExpandedVaultDesign ? vaultActionHeight : 46) : PhoneBentoSpacing.smallTileMinHeight, alignment: .leading)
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
    var vaultCategory: String?
    var isSelected = false

    enum RevealedState { case none, leftActions, rightAction }

    @State private var dragOffset: CGFloat = 0
    @State private var revealedState: RevealedState = .none

    private var leftRevealWidth: CGFloat { phoneVaultStyle ? PhoneSwipeActionSurface.actionWidth : 70 }
    private var rightRevealWidth: CGFloat { -leftRevealWidth }

    private var phoneRow: some View {
        let category = vaultCategory ?? CompanyDocument.normalizeType(doc.type)
        let name = doc.name.isEmpty ? "Unnamed Document" : doc.name
        let added = doc.uploadDate.flatMap { raw in
            raw.isEmpty ? nil : SearchText.date(raw)?.formatted(date: .abbreviated, time: .omitted) ?? raw
        }
        return HStack(spacing: PhoneBentoSpacing.item) {
            Image(systemName: vaultCategory.map(CompanyDocument.icon(for:)) ?? doc.typeIcon).font(.body)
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
            } else if isSelected {
                Rectangle().fill(PhoneBentoStyle.activeReportTile.opacity(0.55))
            }
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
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
    var scanActorID: UUID? = nil
    var onScanSaved: ((CompanyDocument) -> Void)? = nil

    private var isScanReview: Bool { onScanSaved != nil }
    private var editorTitle: LocalizedStringKey {
        isScanReview ? "Review Scan" : (isNew ? "New Document" : "Edit Document")
    }
    @Environment(AppState.self) private var appState
    @Environment(AuthViewModel.self) private var authVM
    @Environment(AccessController.self) private var accessController
    @Environment(\.dismiss) private var dismiss
    @Environment(MiloomDuoLayoutState.self) private var layout
    private var phoneEditor: Bool { layout.isDuoDevice || (!isNew && layout.isStandardIPhone) }

    @State private var showDelete = false
    @State private var showRemoveFileConfirmation = false
    @State private var showShareSheet = false
    @State private var linkedBusinessReview: BusinessExpenseReview?
    @State private var scanTransfer = VaultScanTransfer()
    @State private var isSaving = false
    @State private var showRecovery = false
    @State private var showUnsupportedFile = false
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

    private func documentDate(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        if let date = SearchText.date(raw) { return date }
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d, yyyy"
        return formatter.date(from: raw)
    }

    private var uploadDateBinding: Binding<Date> {
        Binding {
            documentDate(doc.uploadDate) ?? Date()
        } set: { newDate in
            if isScanReview || doc.uploadDate.flatMap({ SearchText.date($0) }) != nil {
                doc.uploadDate = SearchText.day(newDate)
            } else {
                let formatter = DateFormatter()
                formatter.dateFormat = "MMM d, yyyy"
                doc.uploadDate = formatter.string(from: newDate)
            }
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

    private var canSaveV3Document: Bool {
        isNew ? !doc.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty : isDirty
    }

    private var documentTypes: [String] {
        var types = CompanyDocument.types(for: companyStructure)
        if layout.isDuoDevice || doc.type == "Health" {
            types.append("Health")
        }
        if !types.contains(doc.type) { types.append(doc.type) }
        return types
    }

    private var phoneInfo: some View {
        PhoneReviewPanel(title: Text("Document details")) {
            PhoneReviewField("Document name") {
                TextField("Document name", text: $doc.name)
                    .accessibilityIdentifier("vault.document.name")
            }
            let categoryLabel: LocalizedStringKey = isScanReview ? "Category" : "Document type"
            PhoneReviewField(categoryLabel) {
                Picker(categoryLabel, selection: $doc.type) {
                    ForEach(documentTypes, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.menu)
                .tint(.white)
                .accessibilityIdentifier("vault.document.category")
            }
            PhoneReviewField {
                DatePicker("Upload date", selection: uploadDateBinding, displayedComponents: .date)
            }
            Toggle("Expiration or renewal", isOn: expirationEnabled)
                .font(PhoneBentoStyle.rowTitle).tint(.zifrBG)
            if doc.expiresAt != nil {
                PhoneReviewField {
                    DatePicker("Expiration date", selection: expirationDate, displayedComponents: .date)
                }
            }
        }
    }

    private var expirationEnabled: Binding<Bool> {
        Binding(get: { doc.expiresAt != nil }, set: { enabled in
            doc.expiresAt = enabled ? (doc.expiresAt ?? Calendar.current.date(byAdding: .year, value: 1, to: Date())) : nil
        })
    }

    private var expirationDate: Binding<Date> {
        Binding(get: { doc.expiresAt ?? Date() }, set: { doc.expiresAt = $0 })
    }

    private var notesEditor: some View {
        TextEditor(text: Binding(get: { doc.notes ?? "" }, set: { doc.notes = $0 }))
            .foregroundStyle(.white).scrollContentBackground(.hidden)
            .accessibilityLabel("Notes")
    }

    @ViewBuilder
    private func section<Content: View>(_ title: LocalizedStringKey, legacy: String, icon: String,
                                        @ViewBuilder content: @escaping () -> Content) -> some View {
        if phoneEditor { PhoneReviewPanel(title: Text(title), content: content) }
        else { ZifrSheetCard(title: legacy, icon: icon, content: content) }
    }

    private var legacyInfo: some View {
        ZifrSheetCard(title: "Document Info", icon: "doc.text.fill") {
            VStack(spacing: 14) {
                ZifrField(label: "Document Name", placeholder: "Articles of Incorporation", text: Binding(get: { doc.name }, set: { doc.name = $0 }))

                VStack(alignment: .leading, spacing: 6) {
                    Text("Document Type").zifrLabel()
                    HStack {
                        Picker("Type", selection: Binding(get: { doc.type }, set: { doc.type = $0 })) {
                            ForEach(documentTypes, id: \.self) { Text($0).tag($0) }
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

                Toggle("EXPIRATION OR RENEWAL", isOn: expirationEnabled)
                    .font(.system(size: 11, weight: .bold))
                    .tint(Color.zifrGold)

                if doc.expiresAt != nil {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Expiration Date").zifrLabel()
                        DatePicker(
                            "Expiration Date",
                            selection: expirationDate,
                            displayedComponents: .date
                        )
                        .labelsHidden()
                        .tint(.zifrBlue)
                        .cifrField()
                    }
                }
            }
        }
    }

    private var attachmentSection: some View {
        section("File or link", legacy: "File & Storage", icon: "folder.fill") {
            VStack(spacing: 14) {
                Group {
                    if phoneEditor {
                        PhoneReportPillPicker(options: [0, 1], selection: $inputMode) {
                            $0 == 0 ? Text("Local file") : Text("External link")
                        }
                    } else {
                        Picker("Source", selection: $inputMode) {
                            Text("Local File").tag(0)
                            Text("External Link").tag(1)
                        }.pickerStyle(.segmented)
                    }
                }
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
                                    Text(VaultLocalFile.isLocal(url) ? "On this device" : "Vault file")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(.white)
                                    Text(doc.name)
                                        .font(.system(size: 10))
                                        .foregroundStyle(Color.white.opacity(0.5))
                                        .lineLimit(1)
                                }
                                Spacer()

                                Button(role: .destructive) {
                                    showRemoveFileConfirmation = true
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(phoneEditor ? PhoneBentoStyle.red : Color.red)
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
                                .background(phoneEditor ? PhoneBentoStyle.activeReportTile : Color.white.opacity(0.08))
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
                                .background(phoneEditor ? PhoneBentoStyle.activeReportTile : Color.white.opacity(0.08))
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                            }
                            .disabled(!canUploadFile)
                        }

                        if isUploading {
                            HStack(spacing: 8) {
                                MiloomLoadingIndicator()
                                Text("Updating document...")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Color.white.opacity(0.6))
                            }
                            .padding(.top, 4)
                        }

                        if let err = uploadError {
                            Text(err)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(phoneEditor ? PhoneBentoStyle.red : Color.red)
                                .padding(.top, 4)
                        }
                    }
                } else {
                    Group {
                        if phoneEditor {
                            PhoneReviewField("Saved link") {
                                TextField("https://example.com", text: Binding(get: { doc.url ?? "" }, set: { doc.url = $0 }))
                                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                                    .accessibilityLabel("Saved link")
                            }
                        } else {
                            ZifrField(label: "URL / Link", placeholder: "https://drive.google.com/...", text: Binding(get: { doc.url ?? "" }, set: { doc.url = $0 }), keyboardType: .URL)
                        }
                    }
                    .disabled(cannotReplaceStoredFile)
                }
            }
        }
    }

    @ViewBuilder
    private var attachmentPreview: some View {
        if let path = doc.url, !path.isEmpty {
            if let link = DataRepository.externalDocumentURL(path), link.host != nil {
                Link(destination: link) { Label("Open link", systemImage: "link") }
            } else if inputMode == 0 || isScanReview {
                PhoneReviewPanel(title: isScanReview ? Text("Scanned PDF") : Text("Attachment")) {
                    PhoneVaultFile(path: path, documentID: doc.id, ownerID: scanActorID ?? doc.userId,
                                   documentName: doc.name, allowsSharing: !isScanReview,
                                   onOpenOriginal: { showUnsupportedFile = true })
                    if !isNew, !isViewer, canManageSharedFile, !isDirty, VaultLocalFile.isLocal(path),
                       let file = try? VaultLocalFile.resolve(path, documentID: doc.id),
                       file.lastPathComponent == "Scan-\(doc.id.uuidString).pdf" {
                        Button("Sync scan to Vault") { showRecovery = true }
                            .confirmationDialog("Upload this scan to the Vault?", isPresented: $showRecovery,
                                                titleVisibility: .visible) {
                                Button("Upload scan") { syncOriginalScan() }
                            } message: {
                                Text("People with access to this document will be able to open the PDF. The original stays on this device.")
                            }
                    }
                }
                .alert("Preview unavailable", isPresented: $showUnsupportedFile) {
                    Button("OK", role: .cancel) {}
                } message: { Text("Use Share file to open this attachment in another app.") }
            }
        }
    }

    private func syncOriginalScan() {
        guard let actor = appState.portfolioUserID, actor == doc.userId, !isSaving else { return }
        // This row already counts toward the document limit. Repair only its existing attachment.
        isSaving = true
        Task { @MainActor in
            defer { isSaving = false }
            do {
                doc = try await vm.saveScan(doc, appState: appState, actorID: actor,
                                            transfer: scanTransfer, recovering: true)
                snapshot = currentSnapshot
            } catch {
                saveError = (error as? VaultScanError)?.localizedDescription ?? DocumentFileFailure.message(for: error)
                showSaveError = true
            }
        }
    }

    private func saveDocument() {
        guard !isSaving else { return }
        var draft = doc
        if isScanReview {
            draft.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
            draft.uploadDate = SearchText.day(documentDate(draft.uploadDate) ?? Date())
        }
        isSaving = true
        Task { @MainActor in
            defer { isSaving = false }
            do {
                if let onScanSaved {
                    guard let scanActorID else { throw CancellationError() }
                    let saved = try await vm.saveScan(draft, appState: appState, actorID: scanActorID, transfer: scanTransfer)
                    onScanSaved(saved)
                } else {
                    try await vm.saveDocumentConfirmed(draft, appState: appState)
                }
                dismiss()
            } catch {
                saveError = (error as? VaultScanError)?.localizedDescription
                    ?? ResourceSaveFailure.message(for: error, resource: "document")
                if isScanReview, !canManageSharedFile, scanTransfer.attemptedWrite, !(error is VaultScanError) {
                    saveError = "The shared document may already exist. Retry Save to finish attaching the PDF, or check the Vault before scanning again."
                }
                showSaveError = true
            }
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                if phoneEditor { PhoneReportLightLeak().ignoresSafeArea() }
                else { Color(hex: "#171717").ignoresSafeArea() }

                ScrollView {
                    VStack(spacing: phoneEditor ? PhoneBentoSpacing.section : 16) {
                        SharedItemOverrideBanner(resourceId: doc.id, defaultCompanyId: doc.companyId)

                        attachmentPreview
                            .disabled(isSaving || isUploading)

                        Group {
                            if phoneEditor { phoneInfo } else { legacyInfo }

                            if !isScanReview { attachmentSection }

                            section("Notes", legacy: "Notes", icon: "note.text") {
                                if phoneEditor {
                                    PhoneReviewField {
                                        notesEditor.frame(minHeight: 80)
                                    }
                                } else {
                                    notesEditor.font(.system(size: 13))
                                        .frame(minHeight: 80)
                                        .padding(12).background(Color.white.opacity(0.05))
                                        .clipShape(RoundedRectangle(cornerRadius: 12))
                                }
                            }

                            if !isScanReview {
                                ResourceConnectionsSection(reference: ResourceReference(kind: .document, resourceId: doc.id), phoneLoanStyle: phoneEditor)
                            }

                            // MARK: – Actions
                            if !isNew {
                                if canManageSharing || (canManageSharedFile && doc.visibility == "owner_private") {
                                    section("Actions", legacy: "ACTIONS", icon: "slider.horizontal.3") {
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
                                    .foregroundStyle(phoneEditor ? Color.white : .red)
                                    .padding(.vertical, 14)
                                    .background(phoneEditor ? PhoneBentoStyle.red : Color.white.opacity(0.05))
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
                    .padding(.horizontal, phoneEditor ? PhoneCommandCenterContentWidth.sideInset : 20)
                    .padding(.top, phoneEditor ? PhoneBentoSpacing.section : 16)
                    .padding(.bottom, 40)
                }
                .scrollIndicators(phoneEditor ? .hidden : .automatic)
            }
            .navigationTitle(editorTitle)
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                if snapshot != nil { return }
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
                snapshot = currentSnapshot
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
                case .failure:
                    uploadError = "Miloom couldn’t open the selected file. Choose it again from Files."
                }
            }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(editorTitle)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(phoneEditor ? Color.white : Color(hex: "#C1AA78"))
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if isNew && !isScanReview && appState.documents.contains(where: { $0.id == doc.id }) {
                            vm.deleteDoc(doc, appState: appState)
                        } else if !isNew, let snap = snapshot {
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
                        if phoneEditor {
                            Button(action: saveDocument) {
                                Group {
                                    if isSaving { MiloomLoadingIndicator("Saving document") }
                                    else { Text("Save").font(PhoneBentoStyle.rowTitle) }
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .background(canSaveV3Document ? Color.zifrBG : Color.white.opacity(0.10), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .disabled(!canSaveV3Document || isUploading || isSaving)
                        } else {
                            Button(isSaving ? "Saving…" : "Save", action: saveDocument)
                                .font(.system(size: 15, weight: .black))
                                .foregroundStyle(isDirty ? Color.green : .white)
                                .disabled(isUploading || isSaving || (isScanReview && !canSaveV3Document))
                        }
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
    var title: String? = nil
    var allowsSharing = true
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
                            if let pdf = PDFDocument(url: url), !pdf.isLocked, pdf.pageCount > 0 {
                                PDFKitView(document: pdf)
                            } else {
                                ContentUnavailableView("Can’t open PDF", systemImage: "doc",
                                                       description: Text("Check that the file is readable and unlocked."))
                            }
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
                .navigationTitle(title ?? url.lastPathComponent)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") {
                            dismiss()
                        }
                        .foregroundStyle(Color.white.opacity(0.6))
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        if allowsSharing {
                            ShareLink(item: url) {
                                Image(systemName: "square.and.arrow.up")
                                    .foregroundStyle(Color.zifrBlue)
                            }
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
    let document: PDFDocument
    @Environment(\.verticalScrollIndicatorVisibility) private var verticalIndicatorVisibility
    
    func makeUIView(context: Context) -> MiloomPDFView {
        let pdfView = MiloomPDFView()
        pdfView.document = document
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
    let usesV3Style: Bool
    let isSelected: Bool
    let onOpen: () -> Void
    let onReview: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    private var title: String { item.merchant.isEmpty ? "Receipt" : item.merchant }
    private var date: String {
        guard !item.date.isEmpty else { return "Date unavailable" }
        let raw = String(item.date.prefix(10))
        let value = usesV3Style ? SearchText.date(raw)?.formatted(date: .abbreviated, time: .omitted) ?? raw : raw
        return item.review == nil ? "Added \(value)" : value
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16)
        let fill = usesV3Style ? PhoneBentoStyle.financialTile : Color(hex: "#1C1C1E")
        let border = usesV3Style ? Color.white.opacity(0.08) : Color.zifrGold.opacity(0.4)
        return VStack(alignment: .leading, spacing: usesV3Style ? PhoneBentoSpacing.tileInset : 10) {
            HStack(alignment: .top, spacing: usesV3Style ? PhoneBentoSpacing.item : 12) {
                if usesV3Style {
                    Image(systemName: "receipt")
                        .font(.callout)
                        .foregroundStyle(PhoneBentoStyle.secondaryInk)
                        .frame(width: 36, height: 36)
                        .background(PhoneBentoStyle.tile, in: RoundedRectangle(cornerRadius: 10))
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: item.document.url?.lowercased().hasSuffix(".pdf") == true ? "doc.richtext" : "photo")
                        .font(.title3).foregroundStyle(Color.zifrGold)
                }
                VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                    Text(title).font(usesV3Style ? PhoneBentoStyle.rowTitle : .subheadline.bold())
                    if !usesV3Style || title != item.document.name {
                        Text(item.document.name).font(PhoneBentoStyle.rowSubtitle)
                            .foregroundStyle(usesV3Style ? PhoneBentoStyle.secondaryInk : .secondary)
                    }
                    Text("\(item.category) · \(date)")
                        .font(PhoneBentoStyle.rowSubtitle).foregroundStyle(usesV3Style ? PhoneBentoStyle.secondaryInk : .secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if item.document.visibility == "owner_private" {
                    Image(systemName: "lock.fill").font(.caption).foregroundStyle(Color.zifrGold)
                        .accessibilityLabel("Private receipt")
                }
            }
            if let review = item.review {
                Text("Paid from \([sourceEntity, review.source.institutionName, review.source.accountName].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))")
                    .font(.caption).foregroundStyle(usesV3Style ? PhoneBentoStyle.secondaryInk : .secondary)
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
                Text("Not linked to an expense review")
                    .font(PhoneBentoStyle.rowSubtitle).foregroundStyle(usesV3Style ? PhoneBentoStyle.secondaryInk : .secondary)
            }
            actions
        }
        .padding(PhoneBentoSpacing.panelInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(fill, in: shape)
        .overlay { shape.strokeBorder(border).allowsHitTesting(false) }
    }

    @ViewBuilder
    private var actions: some View {
        let open = Button(action: onOpen) { Label("Open receipt", systemImage: "paperclip") }
            .disabled(item.document.url?.isEmpty != false)
        let closesPreview = isSelected && item.review == nil
        let title: LocalizedStringKey = item.review != nil ? "Expense review" : (closesPreview ? "Close" : "Details")
        let review = Button(title, action: onReview)
        if usesV3Style {
            let controls = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: PhoneBentoSpacing.item))
                : AnyLayout(HStackLayout(spacing: PhoneBentoSpacing.item))
            controls {
                open.buttonStyle(PhoneReviewButtonStyle())
                review.buttonStyle(PhoneReviewButtonStyle(
                    primary: true,
                    backgroundFill: closesPreview ? Color(hex: "#3A3A3C") : nil
                ))
            }
        } else {
            HStack(spacing: 16) {
                open
                Spacer(minLength: 0)
                review
            }
            .font(.caption.bold()).buttonStyle(.plain).foregroundStyle(Color.zifrGold)
        }
    }
}
