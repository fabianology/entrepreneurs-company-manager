import SwiftUI
import UniformTypeIdentifiers
import VisionKit

struct BusinessExpenseReviewSheet: View {
    var initialReview: BusinessExpenseReview? = nil
    var transaction: ResolvedTransaction? = nil
    @Environment(MiloomDuoLayoutState.self) private var layout
    @Environment(AppState.self) private var state
    @Environment(AuthViewModel.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var model = TaxOpportunitiesViewModel()
    @State private var reviewId: UUID?
    @State private var editingReview: BusinessExpenseReview?
    @State private var companyId: UUID?
    @State private var percent = "100"
    @State private var purpose = ""
    @State private var category = ""
    @State private var exception = ""
    @State private var context = ""
    @State private var notes = ""
    @State private var treatment = "undetermined"
    @State private var professional = "not_requested"
    @State private var acknowledge = false
    @State private var showImporter = false
    @State private var showScanner = false
    @State private var receiptData: Data?
    @State private var receiptName = "receipt.pdf"
    @State private var receiptType = "application/pdf"
    @State private var documentURL: URL?
    @State private var mutationId = UUID()
    private var review: BusinessExpenseReview? { state.businessExpenseReviews.first { $0.id == reviewId || ($0.transactionId != nil && $0.transactionId == transaction?.id) } ?? initialReview }
    private var companies: [Company] { state.companies.filter { $0.userId == auth.currentUser?.id && OwnerBriefingScope.business.includes($0) } }
    private var basisPoints: Int? {
        guard let decimal = Decimal(string: percent, locale: Locale(identifier: "en_US_POSIX")), decimal > 0, decimal <= 100 else { return nil }
        let scaled = decimal * 100
        let result = NSDecimalNumber(decimal: scaled).intValue
        return Decimal(result) == scaled ? result : nil
    }
    var body: some View {
        NavigationStack {
            Group {
                if layout.usesV3Appearance {
                    PhoneReviewSheet(title: "Business Review", subtitle: companies.first { $0.id == companyId }?.name) {
                        HStack(spacing: 6) {
                            Button("Done") { dismiss() }.buttonStyle(PhoneReviewButtonStyle(compact: true)).disabled(model.isBusy)
                            saveButton.buttonStyle(PhoneReviewButtonStyle(primary: true, compact: true))
                        }
                    } content: {
                        phonePayment
                        reviewFields
                    }
                } else {
                    Form {
                        standardPayment
                        reviewFields
                    }
                    .navigationTitle("Business Review").navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() }.disabled(model.isBusy) }
                        ToolbarItem(placement: .confirmationAction) { saveButton }
                    }
                }
            }
            .task {
                reviewId = initialReview?.id
                await model.refresh(state)
                let current = review
                editingReview = current
                reviewId = current?.id
                if let a = current?.allocation {
                    companyId = a.companyId; percent = NSDecimalNumber(decimal: Decimal(a.businessBasisPoints) / 100).stringValue
                    purpose = a.purpose; category = a.category; exception = a.receiptException; context = a.context; notes = a.notes; treatment = a.treatment; professional = a.professionalStatus
                } else if current?.suggestions.count == 1 { companyId = current?.suggestions.first?.companyId }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.pdf, .jpeg, .png], allowsMultipleSelection: false) { result in
                do {
                    guard let url = try result.get().first else { return }
                    let allowed = url.startAccessingSecurityScopedResource(); defer { if allowed { url.stopAccessingSecurityScopedResource() } }
                    let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    guard size <= 20 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
                    receiptData = try Data(contentsOf: url); receiptName = url.lastPathComponent
                    receiptType = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/pdf"
                    uploadReceipt()
                } catch { model.error = error.localizedDescription }
            }
            .sheet(isPresented: $showScanner) {
                DocumentScannerView(onCancel: { showScanner = false }, onComplete: { images in
                    showScanner = false
                    guard !images.isEmpty, let url = DocumentProcessor.shared.generatePDF(from: images) else {
                        model.error = "Could not create the receipt PDF. Please try again."
                        return
                    }
                    defer { try? FileManager.default.removeItem(at: url) }
                    do {
                        receiptData = try Data(contentsOf: url)
                        receiptName = "receipt.pdf"
                        receiptType = "application/pdf"
                        uploadReceipt()
                    } catch { model.error = "Could not read the receipt. Please try scanning again." }
                }, onError: { error in showScanner = false; model.error = error.localizedDescription })
            }
            .sheet(isPresented: Binding(get: { documentURL != nil }, set: { if !$0 { documentURL = nil } })) {
                if let documentURL { SafariView(url: documentURL) }
            }
        }.preferredColorScheme(.dark)
    }

    private var cannotConfirm: Bool { companyId == nil || basisPoints == nil || model.isBusy }

    private var saveButton: some View {
        Button("Save") { save(decision: "confirmed") }.disabled(cannotConfirm)
    }

    @ViewBuilder
    private func reviewSection<Content: View>(_ title: Text?, @ViewBuilder content: () -> Content) -> some View {
        if layout.usesV3Appearance {
            if let title {
                PhoneReviewPanel(title: title, content: content)
            } else {
                VStack(alignment: .leading, spacing: PhoneBentoSpacing.label, content: content)
                    .buttonStyle(PhoneReviewButtonStyle())
            }
        } else {
            Section { content() } header: { title }
        }
    }

    @ViewBuilder
    private func reviewPicker<Value: Hashable, Options: View>(_ title: LocalizedStringKey, selection: Binding<Value>,
                                                              @ViewBuilder options: () -> Options) -> some View {
        let picker = Picker(title, selection: selection, content: options)
        if layout.usesV3Appearance {
            let menu = picker.labelsHidden().pickerStyle(.menu).tint(.white)
                .font(PhoneBentoStyle.rowTitle)
                .background(.black.opacity(0.70), in: Capsule())
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text(title).fixedSize()
                    Spacer(minLength: PhoneBentoSpacing.item)
                    menu.fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                    Text(title)
                    menu
                }
            }
            .frame(minHeight: 44)
        } else {
            picker
        }
    }

    @ViewBuilder
    private func reviewField(_ title: LocalizedStringKey, text: Binding<String>, lines: ClosedRange<Int>? = nil) -> some View {
        let field = TextField(title, text: text, axis: .vertical)
        if layout.usesV3Appearance {
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                Text(title).font(.subheadline)
                TextField("", text: text, axis: .vertical)
                    .accessibilityLabel(Text(title)).lineLimit(lines ?? 1...6)
                    .padding(10).frame(minHeight: 44)
                    .background(PhoneBentoStyle.financialTile, in: RoundedRectangle(cornerRadius: 10))
            }
        } else if let lines {
            field.lineLimit(lines)
        } else {
            field
        }
    }

    private var phonePayment: some View {
        VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
            PhoneReviewPanel(title: Text("Actual payment")) {
                LabeledContent {
                    Text(BusinessExpensePolicy.money(review?.source.amount ?? transaction?.transaction.amount.map { Decimal($0) },
                                                     currency: review?.source.currency ?? transaction?.transaction.currency))
                        .font(.title3.weight(.semibold)).monospacedDigit()
                } label: {
                    Text(review?.source.merchant ?? transaction.map { TransactionIntelligence.displayName(for: $0) } ?? "Transaction")
                        .font(PhoneBentoStyle.rowTitle)
                }
                Divider()
                if let account = review?.source.accountName ?? transaction?.accountName { LabeledContent("Account", value: account) }
                if let bank = review?.source.institutionName ?? transaction?.institutionName { LabeledContent("Institution", value: bank) }
                if let date = review?.source.date ?? transaction?.transaction.date {
                    LabeledContent("Date", value: purchaseDateLabel(date))
                }
            }
            .font(.subheadline)
            Text("Business review does not move or duplicate this purchase.").font(.caption).foregroundStyle(.secondary)
                .padding(.horizontal, PhoneBentoSpacing.panelInset)
        }
    }

    private func purchaseDateLabel(_ value: String) -> String {
        let day = Date.ISO8601FormatStyle().year().month().day()
        guard let date = try? day.parse(value) else { return value }
        var label = Date.FormatStyle(date: .abbreviated, time: .omitted)
        label.timeZone = day.timeZone
        return date.formatted(label)
    }

    private var standardPayment: some View {
        Section("Actual payment") {
            Text(review?.source.merchant ?? transaction.map { TransactionIntelligence.displayName(for: $0) } ?? "Transaction").font(.headline)
            if let source = review?.source {
                LabeledContent("Purchase", value: BusinessExpensePolicy.money(source.amount, currency: source.currency))
                LabeledContent("Account", value: source.accountName)
                LabeledContent("Institution", value: source.institutionName)
                LabeledContent("Date", value: source.date)
            } else if let transaction {
                LabeledContent("Purchase", value: BusinessExpensePolicy.money(transaction.transaction.amount.map { Decimal($0) }, currency: transaction.transaction.currency))
                LabeledContent("Account", value: transaction.accountName)
                LabeledContent("Institution", value: transaction.institutionName)
            }
            Text("Business review does not move or duplicate this purchase.").font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var reviewFields: some View {
        if let review {
            reviewSection(Text(review.statusLabel)) {
                ForEach(review.suggestions) { suggestion in
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Potential \(companies.first { $0.id == suggestion.companyId }?.name ?? "business") expense").fontWeight(.semibold)
                        Text(suggestion.explanation).font(.footnote)
                        Text(suggestion.confidence == "high" ? "High business relevance" : "Worth reviewing").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if review.sourceState == "disconnected" { Text("Payment account disconnected. This retained record describes the reviewed purchase.").font(.footnote) }
                if review.sourceState == "changed" && review.transactionId != nil { Toggle("I reviewed the changed source transaction", isOn: $acknowledge) }
                if review.sourceState == "removed" || review.sourceState == "conflict" { Text("The financial source needs attention before a standard export. Your previous review is preserved.").foregroundStyle(.orange) }
                if review.changedSinceExport { Text("Changed since export").foregroundStyle(.orange) }
            }
        }
        businessUseSection
        reviewSection(Text("Receipt / documentation")) {
            if review?.allocation != nil {
                ForEach(review?.documents ?? []) { document in
                    HStack {
                        Button { Task {
                            do { documentURL = try await DataRepository.shared.getSignedUrl(for: document.path) }
                            catch { model.error = error.localizedDescription }
                        } } label: { Label(document.name, systemImage: "lock.doc") }
                        Spacer()
                        Button(role: .destructive) { unlink(document) } label: { Image(systemName: "link.badge.plus").rotationEffect(.degrees(45)) }.accessibilityLabel("Unlink receipt")
                    }.buttonStyle(.borderless)
                }
                Button("Upload receipt") { showImporter = true }
                if VNDocumentCameraViewController.isSupported {
                    Button("Scan receipt") { showScanner = true }
                }
            } else { Text("Confirm the Entity first, then attach a receipt.").font(.footnote).foregroundStyle(.secondary) }
            if receiptData != nil {
                Text("\(receiptName) — not uploaded yet").font(.footnote).foregroundStyle(.orange)
                Button("Retry receipt upload") { uploadReceipt() }.disabled(model.isBusy)
            }
            reviewField("If no receipt is available, explain why", text: $exception, lines: 2...4)
            if let allocation = review?.allocation,
               let entity = state.companies.first(where: { $0.id == allocation.companyId }) {
                Text("Saved in \(entity.name) → Vault → Receipts. The original payment source stays linked.").font(.caption).foregroundStyle(.secondary)
            }
            Text("Receipts are private to you. An exception is disclosed in the accountant export.").font(.caption).foregroundStyle(.secondary)
        }
        reviewSection(Text("Bookkeeping review")) {
            reviewPicker("Proposed treatment", selection: $treatment) { ForEach(BusinessExpensePolicy.treatments, id: \.0) { Text($0.1).tag($0.0) } }
            reviewPicker("Tax professional", selection: $professional) {
                Text("Not requested").tag("not_requested")
                Text("Review requested").tag("requested")
                Text("Reviewed externally — recorded by me").tag("owner_recorded_review")
            }
            reviewField("Notes", text: $notes)
            Text("Miloom does not select accounting or tax treatment for you.").font(.caption).foregroundStyle(.secondary)
        }
        if let review, review.decision == "confirmed" {
            reviewSection(Text("Documentation checklist")) {
                if review.missing.isEmpty {
                    Label(exception.isEmpty ? "Ready for Tax Professional" : "Ready — receipt exception noted", systemImage: "checkmark.circle")
                } else { ForEach(review.missing, id: \.self) { Label($0, systemImage: "circle").foregroundStyle(.orange) } }
            }
        }
        reviewSection(nil) {
            Button("No, personal") { save(decision: "personal") }.disabled(model.isBusy)
            Button("Dismiss suggestion") { save(decision: "dismissed") }.disabled(model.isBusy)
            if let review, review.decision != "unreviewed" { Button("Reopen for review") { save(decision: "unreviewed") }.disabled(model.isBusy) }
        }
        if model.isBusy { MiloomLoadingIndicator("Saving…") }
        if let error = model.error { Text(error).foregroundStyle(.orange) }
        if layout.usesV3Appearance {
            Text(BusinessExpensePolicy.disclosure).font(.caption).foregroundStyle(.secondary)
                .padding(.horizontal, PhoneBentoSpacing.panelInset)
        } else {
            Section { Text(BusinessExpensePolicy.disclosure).font(.caption).foregroundStyle(.secondary) }
        }
    }

    private var businessUseSection: some View {
        reviewSection(Text("Business use")) {
            reviewPicker("Entity", selection: $companyId) {
                Text("Choose Entity").tag(nil as UUID?)
                ForEach(companies) { Text($0.name).tag(Optional($0.id)) }
            }
            if layout.usesV3Appearance {
                HStack(spacing: 4) {
                    preset("Yes, business", value: "100", selected: basisPoints == 10_000)
                    preset("Partly", value: "50", selected: basisPoints.map { $0 < 10_000 } ?? false)
                }
                .padding(4).background(PhoneBentoStyle.financialTile, in: RoundedRectangle(cornerRadius: 14))
                LabeledContent("Business use") {
                    HStack(spacing: 4) {
                        TextField("Business-use percentage", text: $percent).keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing).padding(8).frame(width: 75)
                            .background(PhoneBentoStyle.financialTile, in: RoundedRectangle(cornerRadius: 10))
                        Text("%")
                    }
                }
            } else {
                HStack {
                    Button("Yes, business") { percent = "100" }
                    Spacer()
                    Button("Partly") { percent = "50" }
                }.buttonStyle(.borderless)
                TextField("Business-use percentage", text: $percent).keyboardType(.decimalPad)
            }
            Text("Enter 100 for wholly business use, or a smaller percentage for mixed personal/business use.").font(.caption).foregroundStyle(.secondary)
            reviewField("Business purpose", text: $purpose, lines: 2...5)
            reviewPicker("Expense category", selection: $category) {
                Text("Choose category").tag("")
                ForEach(BusinessExpensePolicy.categories, id: \.self) { Text($0).tag($0) }
            }
            reviewField("Client, project, event, or travel purpose (optional)", text: $context)
            let confirm = Button(review?.decision == "confirmed" ? "Save business review" : "Confirm for Business") { save(decision: "confirmed") }.disabled(cannotConfirm)
            if layout.usesV3Appearance { confirm.buttonStyle(PhoneReviewButtonStyle(primary: true)) } else { confirm }
        }
    }

    private func preset(_ title: LocalizedStringKey, value: String, selected: Bool) -> some View {
        Button(title) { percent = value }
            .buttonStyle(PhoneReviewButtonStyle(primary: selected))
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func advanceEditingRevision() {
        let expected = (editingReview?.revision ?? 1) + 1
        editingReview = review
        editingReview?.revision = expected
    }
    private func save(decision: String) {
        let allocation = companyId.flatMap { id in basisPoints.map { BusinessExpenseAllocation(companyId: id, businessBasisPoints: $0, purpose: purpose, category: category, receiptException: exception, context: context, notes: notes, treatment: treatment, professionalStatus: professional) } }
        Task {
            if await model.perform(state, operation: {
                reviewId = try await DataRepository.shared.saveBusinessExpense(transactionId: transaction?.id, review: editingReview, decision: decision, allocation: decision == "confirmed" ? allocation : nil, acknowledge: acknowledge, mutationId: mutationId)
            }) { advanceEditingRevision(); mutationId = UUID(); acknowledge = false }
        }
    }
    private func uploadReceipt() {
        guard let review = editingReview ?? review, let receiptData else { return }
        Task {
            if await model.perform(state, operation: { try await DataRepository.shared.attachBusinessExpenseReceipt(review: review, data: receiptData, name: receiptName, contentType: receiptType) }) { advanceEditingRevision(); self.receiptData = nil }
        }
    }
    private func unlink(_ document: BusinessExpenseDocument) {
        guard let review = editingReview ?? review else { return }
        Task { if await model.perform(state, operation: { try await DataRepository.shared.unlinkBusinessExpenseReceipt(review: review, documentId: document.id) }) { advanceEditingRevision() } }
    }
}
