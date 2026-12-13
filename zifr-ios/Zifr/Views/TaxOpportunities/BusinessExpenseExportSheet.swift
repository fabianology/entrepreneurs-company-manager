import SwiftUI
import Supabase

struct BusinessExpenseExportSheet: View {
    var initialCompanyId: UUID?
    @Environment(MiloomDuoLayoutState.self) private var layout
    @Environment(AppState.self) private var state
    @Environment(AuthViewModel.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var model = TaxOpportunitiesViewModel()
    @State private var companyId: UUID?
    @State private var start = BusinessExpensePolicy.defaultStart()
    @State private var end = Date()
    @State private var incomplete = false
    @State private var includeReceipts = false
    @State private var mutationId = UUID()
    @State private var files: [URL] = []
    @State private var showShare = false
    @State private var folder: URL?
    private var records: [BusinessExpenseReview] {
        state.businessExpenseReviews.filter {
            $0.allocation?.companyId == companyId && $0.decision == "confirmed" &&
            $0.source.date >= BusinessExpensePolicy.dateString(start) && $0.source.date <= BusinessExpensePolicy.dateString(end)
        }
    }
    private var blockers: [BusinessExpenseReview] { records.filter { !$0.missing.isEmpty } }
    var body: some View {
        NavigationStack {
            Group {
                if layout.usesV3Appearance { phoneExport } else { standardExport }
            }
            .onAppear { companyId = initialCompanyId }
            .onChange(of: companyId) { _, _ in mutationId = UUID() }
            .onChange(of: start) { _, _ in mutationId = UUID() }
            .onChange(of: end) { _, _ in mutationId = UUID() }
            .onChange(of: incomplete) { _, _ in mutationId = UUID() }
            .onDisappear { if let folder { try? FileManager.default.removeItem(at: folder) } }
            .sheet(isPresented: $showShare) { ExpenseFileShareSheet(files: files) }
        }.preferredColorScheme(.dark)
    }
    private var standardExport: some View {
        Form {
            Section("Accountant export") {
                entityPicker
                dateRange
                Text("\(records.count) confirmed expenses")
                Toggle("Include selected expenses’ receipts", isOn: $includeReceipts)
                Text("Shares the receipts attached to these expenses. Payment account names are included; account numbers are excluded.").font(.caption).foregroundStyle(.secondary)
            }
            if !blockers.isEmpty {
                Section("\(blockers.count) expenses need attention") {
                    incompleteControls
                }
            }
            Section {
                generateButton
                if model.isBusy { MiloomLoadingIndicator("Preparing export…") }
                if !files.isEmpty { Button("Share generated files") { showShare = true } }
                Text("Generating an export does not confirm delivery to an accountant. Later edits are marked Changed since export.").font(.caption).foregroundStyle(.secondary)
            }
            if let error = model.error { Text(error).foregroundStyle(.orange) }
            Section { Text(BusinessExpensePolicy.disclosure).font(.caption).foregroundStyle(.secondary) }
        }
        .navigationTitle("Export for Review").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() }.disabled(model.isBusy) } }
    }

    private var entityPicker: some View {
        Picker("Entity", selection: $companyId) {
            Text("Choose Entity").tag(nil as UUID?)
            ForEach(state.companies.filter { $0.userId == auth.currentUser?.id }) { Text($0.name).tag(Optional($0.id)) }
        }
    }

    @ViewBuilder private var dateRange: some View {
        DatePicker("From", selection: $start, in: ...end, displayedComponents: .date)
        DatePicker("Through", selection: $end, in: start...Date(), displayedComponents: .date)
    }

    @ViewBuilder private var incompleteControls: some View {
        ForEach(blockers) { review in
            VStack(alignment: .leading) { Text(review.source.merchant); Text(review.missing.joined(separator: ", ")).font(.caption).foregroundStyle(.orange) }
        }
        Toggle("Export incomplete records for review", isOn: $incomplete)
    }

    private var generateButton: some View {
        Button(incomplete ? "Generate incomplete review export" : "Generate accountant CSV") { generate() }
            .disabled(companyId == nil || records.isEmpty || (!incomplete && !blockers.isEmpty) || model.isBusy)
    }

    private var phoneExport: some View {
        PhoneReviewSheet(title: "Accountant Export", subtitle: state.companies.first { $0.id == companyId }?.name) {
            Button("Done") { dismiss() }.buttonStyle(PhoneReviewButtonStyle(compact: true)).disabled(model.isBusy)
        } content: {
            PhoneReviewPanel(title: Text("Export scope")) {
                HStack {
                    Text("Entity").accessibilityHidden(true)
                    Spacer()
                    entityPicker.labelsHidden().pickerStyle(.menu).tint(.white)
                        .accessibilityLabel("Entity")
                        .accessibilityIdentifier("tax.export.entity")
                }
                Divider()
                dateRange
            }
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                PhoneReviewPanel(title: Text("Export contents")) {
                    LabeledContent("Confirmed expenses") {
                        Text(records.count.formatted()).font(.title2.weight(.semibold)).monospacedDigit()
                    }
                    Divider()
                    Toggle("Include receipts", isOn: $includeReceipts)
                }
                Text("Includes payment account names. Account numbers are excluded. Turn on receipts to include the files attached to these expenses.")
                    .font(.caption).foregroundStyle(.secondary).padding(.horizontal, PhoneBentoSpacing.panelInset)
            }
            if !blockers.isEmpty {
                PhoneReviewPanel(title: Text("\(blockers.count) expenses need attention")) { incompleteControls }
            }
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                generateButton.buttonStyle(PhoneReviewButtonStyle(primary: true))
                if model.isBusy { MiloomLoadingIndicator("Preparing export…") }
                if !files.isEmpty {
                    Button("Share generated files") { showShare = true }.buttonStyle(PhoneReviewButtonStyle())
                    if let csv = files.first {
                        Label(csv.lastPathComponent, systemImage: "doc.text")
                            .font(.footnote).padding(.horizontal, PhoneBentoSpacing.panelInset)
                    }
                }
                Text("Generating the CSV prepares it for sharing. Later edits are marked “Changed since export.”")
                    .font(.caption).foregroundStyle(.secondary).padding(.horizontal, PhoneBentoSpacing.panelInset)
            }
            if let error = model.error { Text(error).foregroundStyle(.orange) }
            Text(BusinessExpensePolicy.disclosure).font(.caption).foregroundStyle(.secondary)
                .padding(.horizontal, PhoneBentoSpacing.panelInset)
        }
        .tint(PhoneBentoStyle.activeReportTile)
    }

    private func generate() {
        guard let companyId else { return }
        Task {
            _ = await model.perform(state, operation: {
                let export = try await DataRepository.shared.prepareBusinessExpenseExport(companyId: companyId, from: start, to: end, incomplete: incomplete, mutationId: mutationId)
                if let folder { try? FileManager.default.removeItem(at: folder) }
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent("miloom-expense-export-\(export.id.uuidString)", isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
                folder = directory
                let csvURL = directory.appendingPathComponent(incomplete ? "incomplete-expense-review.csv" : "business-expenses.csv")
                try Data(BusinessExpensePolicy.csv(export).utf8).write(to: csvURL, options: [.atomic, .completeFileProtection])
                var generated = [csvURL]
                if includeReceipts {
                    var seen = Set<UUID>()
                    for document in export.items.flatMap(\.documents) where seen.insert(document.id).inserted {
                        let data = try await SupabaseService.shared.client.storage.from("CompanyDocuments").download(path: document.path)
                        let name = "\(document.id.uuidString)-\(URL(fileURLWithPath: document.name).lastPathComponent)"
                        let url = directory.appendingPathComponent(name)
                        try data.write(to: url, options: [.atomic, .completeFileProtection]); generated.append(url)
                    }
                }
                files = generated; showShare = true; mutationId = UUID()
            })
        }
    }
}
private struct ExpenseFileShareSheet: UIViewControllerRepresentable {
    var files: [URL]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: files, applicationActivities: nil) }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
