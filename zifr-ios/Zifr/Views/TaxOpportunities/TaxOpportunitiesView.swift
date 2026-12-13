import SwiftUI

struct TaxOpportunitiesButton: View {
    var count: Int
    var backgroundColor: Color = .zifrBG
    var usesGlassSummaryStyle = false
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: "doc.text.magnifyingglass").font(.system(size: 23, weight: .semibold))
                    .foregroundStyle(Color.zifrGold).frame(width: 30, height: 36)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Tax Opportunities").font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                    Text(count > 0 ? "\(count) potential business expenses to review" : "Find and organize potential business expenses")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(usesGlassSummaryStyle ? DuoGlassReportStyle.muted : .white.opacity(0.75))
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold))
                    .foregroundStyle(usesGlassSummaryStyle ? Color.zifrGold : .white)
            }
            .padding(.horizontal, 16).padding(.vertical, 14).frame(minHeight: 64)
            .background {
                if usesGlassSummaryStyle {
                    let shape = RoundedRectangle(cornerRadius: 14)
                    shape.fill(DuoGlassReportStyle.tile)
                        .overlay {
                            shape.strokeBorder(DuoGlassReportStyle.border)
                                .allowsHitTesting(false)
                        }
                } else {
                    RoundedRectangle(cornerRadius: 14).fill(backgroundColor)
                }
            }
        }
        .buttonStyle(.plain).accessibilityIdentifier("taxOpportunitiesButton")
        .accessibilityHint("Opens business expense review across your accounts")
    }
}

struct TaxOpportunitiesView: View {
    var initialCompanyId: UUID? = nil
    @Environment(MiloomDuoLayoutState.self) private var layout
    @Environment(AppState.self) private var state
    @Environment(AuthViewModel.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var model = TaxOpportunitiesViewModel()
    @State private var companyId: UUID?
    @State private var filter = BusinessExpenseFilter.needsReview
    @State private var selectedReview: BusinessExpenseReview?
    @State private var showSettings = false
    @State private var showExport = false
    @State private var showTransactions = false
    private var companies: [Company] { state.companies.filter { $0.userId == auth.currentUser?.id } }
    private var scoped: [BusinessExpenseReview] { state.businessExpenseReviews.filter { $0.belongs(to: companyId) } }
    private var filtered: [BusinessExpenseReview] { scoped.filter { filter.includes($0) } }
    var body: some View {
        NavigationStack {
            Group {
                if layout.usesV3Appearance {
                    phoneReport
                } else {
                    standardList
                }
            }
            .sheet(item: $selectedReview) { BusinessExpenseReviewSheet(initialReview: $0) }
            .sheet(isPresented: $showSettings) { TaxScreeningSetupSheet() }
            .sheet(isPresented: $showExport) { BusinessExpenseExportSheet(initialCompanyId: companyId) }
            .miloomRefreshable { await model.refresh(state) }
            .task {
                companyId = initialCompanyId
                await model.refresh(state)
            }
            .task(id: state.businessExpenseJob?.id) {
                while let job = state.businessExpenseJob, job.isActive, !Task.isCancelled {
                    do {
                        try await DataRepository.shared.processBusinessExpenseScan(jobId: job.id)
                        await model.refresh(state)
                        try await Task.sleep(for: .seconds(3))
                    } catch {
                        if !Task.isCancelled { model.error = TaxOpportunitiesViewModel.message(error) }
                        break
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
    private var standardList: some View {
        List {
            if let error = model.error { Section { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange); Button("Try again") { Task { await model.refresh(state) } } } }
            Section {
                entityPicker
                reviewFilterPicker
            }
            Section {
                Text("\(needsReview.count) purchases need review")
                ForEach(confirmedTotals, id: \.0) { currency, total in
                    LabeledContent("Confirmed · \(currency)", value: BusinessExpensePolicy.money(total, currency: currency))
                }
                outsideAccountNote
            } footer: { summaryFootnote }
            if let job = state.businessExpenseJob {
                Section("Latest scan") {
                    scanContent(job)
                }
            }
            Section(filter.rawValue) {
                if filtered.isEmpty {
                    Text("No expenses in this view. You can review a purchase manually from Transactions or enable AI screening in Settings.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(filtered) { review in
                    Button { selectedReview = review } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack { Text(review.source.merchant).fontWeight(.semibold); Spacer(); Text(BusinessExpensePolicy.money(review.source.amount, currency: review.source.currency)) }
                            reviewMetadata(review)
                        }
                    }.foregroundStyle(.primary)
                }
            }
            Section { Text(BusinessExpensePolicy.disclosure).font(.caption).foregroundStyle(.secondary) }
        }
        .scrollContentBackground(.hidden).background(Color(hex: "#1C1C1E"))
        .navigationTitle("Tax Opportunities").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { Button("Done") { dismiss() } }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { showExport = true } label: { Image(systemName: "square.and.arrow.up") }.accessibilityLabel("Accountant export")
                Button { showSettings = true } label: { Image(systemName: "gearshape") }.accessibilityLabel("Screening settings")
            }
        }
    }

    private var entityPicker: some View {
        Picker("Entity", selection: $companyId) {
            Text("All Entities").tag(nil as UUID?)
            ForEach(companies) { Text($0.name).tag(Optional($0.id)) }
        }
    }

    private var reviewFilterPicker: some View {
        Picker("Show", selection: $filter) { ForEach(BusinessExpenseFilter.allCases) { Text($0.rawValue).tag($0) } }
    }

    private var needsReview: [BusinessExpenseReview] { scoped.filter(BusinessExpenseFilter.needsReview.includes) }

    private var summaryFootnote: Text { Text("Confirmed amounts reflect business use. They are not tax deductions or estimated savings.") }

    @ViewBuilder
    private var outsideAccountNote: some View {
        if let companyId {
            let outside = needsReview.filter { $0.source.sourceCompanyId != companyId }.count
            if outside > 0 { Text("\(outside) potential expenses found outside this Entity’s accounts").font(.footnote).foregroundStyle(.secondary) }
        }
    }

    @ViewBuilder
    private func reviewMetadata(_ review: BusinessExpenseReview) -> some View {
        Text("\(review.source.accountName) · \(review.source.date)").font(.caption).foregroundStyle(.secondary)
        Text(review.statusLabel).font(.caption).foregroundStyle(Color.zifrGold)
        if review.changedSinceExport { Text("Changed since export").font(.caption).foregroundStyle(.orange) }
        if let allocation = review.allocation {
            Text("\(companies.first { $0.id == allocation.companyId }?.name ?? "Entity") · \(Double(allocation.businessBasisPoints) / 100, specifier: "%.2f")% business use").font(.caption)
        } else if review.suggestions.count > 1 { Text("Choose which Entity this was for").font(.caption) }
    }

    @ViewBuilder
    private func scanContent(_ job: BusinessExpenseJob) -> some View {
        LabeledContent(job.state.capitalized, value: "\(job.scanned) checked · \(job.suggested) suggested")
        Text("Scan range: \(job.dateFrom) through \(job.dateTo)").font(.caption).foregroundStyle(.secondary)
        if job.isActive { MiloomLoadingIndicator("Screening available transactions…") }
        if let code = job.errorCode { Text(scanMessage(code)).font(.footnote).foregroundStyle(.orange) }
    }

    private var entityName: String {
        state.companies.first { $0.id == companyId }?.name ?? String(localized: "All Entities")
    }

    private var phoneReport: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.section) {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        phoneTitle.fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 4)
                        phoneActions
                    }
                    VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                        phoneTitle
                        phoneActions.frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }

                VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                    VStack(spacing: 0) {
                        phoneFilter("Entity", value: entityName) { entityPicker }
                        Divider()
                        phoneFilter("Show", value: filter.rawValue) { reviewFilterPicker }
                    }
                    .padding(.horizontal, PhoneBentoSpacing.panelInset)
                    .padding(.vertical, 6)
                    .background { PhoneReportSectionGlass() }

                    if let error = model.error {
                        HStack {
                            Label(error == "Auth session missing." ? String(localized: "Session unavailable") : error,
                                  systemImage: "exclamationmark.triangle")
                                .foregroundStyle(PhoneBentoStyle.secondaryInk)
                            Spacer()
                            Button("Try again") { Task { await model.refresh(state) } }
                                .fontWeight(.semibold)
                                .frame(minHeight: 44)
                        }
                        .font(.footnote)
                    }
                }

                VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                    Text("Review summary").phoneSectionHeading()
                    VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                        LabeledContent("Purchases to review") {
                            Text(needsReview.count, format: .number).font(.title2.weight(.semibold))
                        }
                        ForEach(confirmedTotals, id: \.0) { currency, total in
                            Divider()
                            LabeledContent("Confirmed · \(currency)", value: BusinessExpensePolicy.money(total, currency: currency))
                        }
                        outsideAccountNote
                    }
                    .font(.subheadline)
                    .monospacedDigit()
                    .padding(PhoneBentoSpacing.panelInset)
                    .background { PhoneReportSectionGlass() }
                    summaryFootnote.font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
                        .padding(.horizontal, PhoneBentoSpacing.panelInset)
                }

                VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                    Text(filter == .needsReview ? String(localized: "Needs review") : filter.rawValue).phoneSectionHeading()
                    let reviews = filtered
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if reviews.isEmpty {
                            VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                                Text(filter == .needsReview ? "No expenses to review" : "No expenses in this view.")
                                    .font(PhoneBentoStyle.rowTitle)
                                Text("Review a purchase manually from Transactions or enable AI screening in Settings.")
                                    .font(.subheadline).foregroundStyle(PhoneBentoStyle.secondaryInk)
                            }
                            .padding(.vertical, PhoneBentoSpacing.panelInset)
                        }
                        ForEach(reviews) { review in
                            if review.id != reviews.first?.id { Divider() }
                            Button { selectedReview = review } label: {
                                HStack(spacing: PhoneBentoSpacing.item) {
                                    VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                                        LabeledContent {
                                            Text(BusinessExpensePolicy.money(review.source.amount, currency: review.source.currency)).monospacedDigit()
                                        } label: { Text(review.source.merchant) }
                                        .foregroundStyle(.white)
                                        .font(PhoneBentoStyle.rowTitle)
                                        reviewMetadata(review)
                                    }
                                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                                        .foregroundStyle(PhoneBentoStyle.secondaryInk).accessibilityHidden(true)
                                }
                                .padding(.vertical, PhoneBentoSpacing.item)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                        }
                    }
                    .padding(.horizontal, PhoneBentoSpacing.panelInset)
                    .background { PhoneReportSectionGlass() }
                }
                if let job = state.businessExpenseJob {
                    VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                        Text("Latest scan").phoneSectionHeading()
                        VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) { scanContent(job) }
                            .font(.subheadline)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(PhoneBentoSpacing.panelInset)
                            .background { PhoneReportSectionGlass() }
                    }
                }
                VStack(alignment: .leading, spacing: PhoneBentoSpacing.tileInset) {
                    Divider()
                    Text(BusinessExpensePolicy.disclosure).font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
                }
                .padding(.horizontal, PhoneBentoSpacing.panelInset)
            }
            .padding(.horizontal, PhoneCommandCenterContentWidth.sideInset)
            .padding(.vertical, PhoneBentoSpacing.section)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .scrollIndicators(.hidden)
        .background { PhoneReportLightLeak().ignoresSafeArea() }
        .toolbar(.hidden, for: .navigationBar)
        .presentationDragIndicator(.visible)
    }

    private var phoneTitle: some View {
        VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
            Text("Tax Opportunities").textCase(.uppercase).font(.callout.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Text(entityName).font(.subheadline).foregroundStyle(PhoneBentoStyle.secondaryInk)
        }
    }

    private var phoneActions: some View {
        HStack(spacing: 0) {
            Button { showExport = true } label: {
                Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44).contentShape(Rectangle())
            }.accessibilityLabel("Accountant export")
            Button { showSettings = true } label: {
                Image(systemName: "gearshape").frame(width: 44, height: 44).contentShape(Rectangle())
            }.accessibilityLabel("Screening settings")
            Button { dismiss() } label: {
                Text("Done").font(PhoneBentoStyle.rowTitle)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(.white.opacity(0.10), in: Capsule())
                    .frame(minHeight: 44)
            }
        }
    }

    private func phoneFilter(_ title: LocalizedStringKey, value: String, @ViewBuilder options: () -> some View) -> some View {
        HStack {
            Text(title).font(.subheadline).foregroundStyle(PhoneBentoStyle.secondaryInk)
            Spacer()
            Menu { options() } label: {
                HStack(spacing: 8) {
                    Text(value).font(PhoneBentoStyle.rowTitle)
                    Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.bold))
                        .foregroundStyle(PhoneBentoStyle.secondaryInk)
                }
                .padding(.horizontal, 14).padding(.vertical, 7)
                .background {
                    if #available(iOS 26.0, *) {
                        Color.clear.glassEffect(.clear.tint(.black.opacity(0.82)).interactive(), in: Capsule())
                    } else {
                        Capsule().fill(.ultraThinMaterial).overlay { Capsule().fill(.black.opacity(0.82)) }
                    }
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(Text(title)).accessibilityValue(Text(value))
        }
    }

    private var confirmedTotals: [(String, Decimal)] {
        var totals: [String: Decimal] = [:]
        for review in scoped where review.decision == "confirmed" && ["active", "disconnected"].contains(review.sourceState) {
            if let amount = review.businessAmount, let currency = review.source.currency { totals[currency, default: 0] += amount }
        }
        return totals.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }
    private func scanMessage(_ code: String) -> String {
        switch code {
        case "usage_limit": return "AI allowance reached. Existing reviews and export remain available. Start another scan when your allowance resets."
        case "configuration_required": return "AI screening needs server configuration. Manual review remains available."
        case "no_profiles": return "Add a business activity in Screening Settings."
        default: return "Some transactions could not be screened. Your saved reviews are safe. Start another scan to retry."
        }
    }
}

struct TaxScreeningSetupSheet: View {
    @Environment(MiloomDuoLayoutState.self) private var layout
    @Environment(AppState.self) private var state
    @Environment(AuthViewModel.self) private var auth
    @Environment(AccessController.self) private var access
    @Environment(\.dismiss) private var dismiss
    @State private var model = TaxOpportunitiesViewModel()
    @State private var settings = BusinessExpenseSettings()
    @State private var profiles: [BusinessExpenseProfile] = []
    @State private var start = BusinessExpensePolicy.defaultStart()
    @State private var end = Date()
    @State private var resetLearning = false
    @State private var showDeleteHistory = false
    private var accounts: [(String, String)] {
        let records = TransactionIntelligence.resolveAll(
            state.transactions.filter { $0.userId == auth.currentUser?.id },
            companies: state.companies,
            institutions: state.institutions,
            cards: state.cards,
            overrides: state.transactionOverrides,
            categoryRules: state.transactionCategoryRules
        )
        var labels: [String: String] = [:]
        for r in records {
            let account = state.institutions.filter { $0.userId == auth.currentUser?.id }.flatMap(\.accounts).first { $0.id == r.accountId || $0.plaidAccountId == r.accountId }
            let key = state.businessExpenseAccounts.first { $0.accountId == r.accountId || $0.canonicalAccountId == r.accountId }?.exclusionKey ?? account?.persistentAccountId.map { "persistent:" + $0 } ?? r.accountId
            labels[key] = "\(r.institutionName) · \(r.accountName)"
        }
        for institution in state.institutions where institution.userId == auth.currentUser?.id {
            for account in institution.accounts {
                let key = state.businessExpenseAccounts.first { $0.accountId == account.id || $0.accountId == account.plaidAccountId }?.exclusionKey ?? account.persistentAccountId.map { "persistent:" + $0 } ?? account.plaidAccountId ?? account.id
                labels[key] = "\(institution.name) · \(account.name)"
            }
        }
        return labels.sorted { $0.value < $1.value }.map { ($0.key, $0.value) }
    }
    var body: some View {
        NavigationStack {
            Group {
                if layout.usesV3Appearance {
                    phoneSettings
                        .alert("Delete all Tax Opportunities history?", isPresented: $showDeleteHistory) {
                            deleteHistoryButton
                            Button("Cancel", role: .cancel) {}
                        } message: { deleteHistoryMessage }
                } else {
                    standardSettings
                        .confirmationDialog("Delete all Tax Opportunities history?", isPresented: $showDeleteHistory, titleVisibility: .visible) {
                            deleteHistoryButton
                        } message: { deleteHistoryMessage }
                }
            }
            .onAppear {
                settings = state.businessExpenseSettings
                // Preselect screening only for first-time setup; preserve saved choices.
                if settings.revision == 0 { settings.enabled = true }
                profiles = state.companies.filter { $0.userId == auth.currentUser?.id && OwnerBriefingScope.business.includes($0) }.map { company in
                    state.businessExpenseProfiles.first { $0.companyId == company.id } ?? BusinessExpenseProfile(companyId: company.id, activity: company.companyDescription ?? "")
                }
            }
        }.preferredColorScheme(.dark)
    }
    private var deleteHistoryButton: some View {
        Button("Delete history and pause screening", role: .destructive) {
            Task {
                if await model.perform(state, operation: { try await DataRepository.shared.deleteBusinessExpenseHistory() }) {
                    dismiss()
                }
            }
        }
    }

    private var deleteHistoryMessage: Text {
        Text("This removes review records, linked private receipts, and server export snapshots. Previously downloaded files cannot be recalled.")
    }

    private var standardSettings: some View {
        Form {
            Section {
                Toggle("Find potential business expenses", isOn: $settings.enabled)
                Text("Miloom scans your connected accounts, including personal accounts, using transaction details and your business context. Newly connected accounts are included automatically. You decide whether each suggestion is business-related.").font(.footnote)
                Text("AI receives merchant, amount, category, recurrence, and relevant business context. Account credentials, account numbers, and receipt images are excluded.").font(.footnote).foregroundStyle(.secondary)
                if !access.isPro { Text("Automated screening requires Pro. Manual review, documentation, and export remain available.").font(.footnote).foregroundStyle(Color.zifrGold) }
            } header: { Text("One feature-level opt-in") }
            Section("Business context") {
                ForEach($profiles) { $profile in
                    VStack(alignment: .leading) {
                        Toggle(state.companies.first { $0.id == profile.companyId }?.name ?? "Entity", isOn: $profile.enabled)
                        if profile.enabled { TextField("What does this business do?", text: $profile.activity, axis: .vertical).lineLimit(2...4) }
                    }
                }
                if profiles.isEmpty { Text("Create a business Entity before enabling screening.") }
            }
            Section {
                accountToggles
            } header: { Text("Exclude accounts (optional)") } footer: { Text("Turn on an exclusion to keep that account out of screening. This does not delete existing review records.") }
            Section("Historical scan") {
                scanDates
                Text("Only available posted history is analyzed. One AI action covers up to 25 eligible purchases; unchanged results are reused.").font(.caption).foregroundStyle(.secondary)
                scanButton
            }
            Section {
                Toggle("Reset learned associations when saving", isOn: $resetLearning)
                Text("Keeps your review and export history. Earlier confirmations will no longer influence future suggestions.").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Button("Delete Tax Opportunities history", role: .destructive) { showDeleteHistory = true }.disabled(model.isBusy)
            } footer: { Text("Deletes business reviews, learning history, private linked receipts, and server export snapshots. Your financial transactions remain unchanged.") }
            if let error = model.error { Section { Text(error).foregroundStyle(.orange) } }
            Section { Text(BusinessExpensePolicy.disclosure).font(.caption) }
        }
        .navigationTitle("Screening Settings").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(model.isBusy) }
            ToolbarItem(placement: .confirmationAction) { Button("Save") { save(scan: false) }.disabled(model.isBusy) }
        }
    }

    private var accountToggles: some View {
        ForEach(accounts, id: \.0) { account in
            Toggle(account.1, isOn: Binding(get: { settings.excludedAccountIds.contains(account.0) }, set: { excluded in
                let aliases = state.businessExpenseAccounts.filter { $0.exclusionKey == account.0 }.flatMap { [$0.accountId, $0.canonicalAccountId].compactMap { $0 } }
                settings.excludedAccountIds.removeAll { $0 == account.0 || aliases.contains($0) }
                if excluded { settings.excludedAccountIds.append(account.0) }
            }))
        }
    }

    @ViewBuilder private var scanDates: some View {
        DatePicker("From", selection: $start, in: ...end, displayedComponents: .date)
        DatePicker("Through", selection: $end, in: start...Date(), displayedComponents: .date)
    }

    private var scanButton: some View {
        Button("Save and scan available history") { save(scan: true) }
            .disabled(!access.isPro || !settings.enabled || profiles.filter { $0.enabled && !$0.activity.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.isEmpty || model.isBusy)
    }

    private var phoneSettings: some View {
        PhoneReviewSheet(title: "Screening Settings", subtitle: "Tax Opportunities") {
            HStack(spacing: 6) {
                Button("Cancel") { dismiss() }.buttonStyle(PhoneReviewButtonStyle(compact: true))
                Button("Save") { save(scan: false) }.buttonStyle(PhoneReviewButtonStyle(primary: true, compact: true))
            }
            .disabled(model.isBusy)
        } content: {
            PhoneReviewPanel(title: Text("Expense screening")) {
                Toggle("Find potential business expenses", isOn: $settings.enabled)
                    .font(PhoneBentoStyle.rowTitle)
                Text("Review suggestions from connected accounts, including personal accounts. New accounts are included automatically. You decide which purchases are business-related.")
                    .font(.footnote).foregroundStyle(.secondary)
                DisclosureGroup("What AI can see") {
                    Text("Merchant, amount, category, recurrence, and relevant business context. Credentials, account numbers, and receipt images are excluded.")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.footnote).tint(.white)
                if !access.isPro {
                    Text("Automated screening requires Pro. Manual review, documentation, and export remain available.")
                        .font(.footnote).foregroundStyle(Color.zifrGold)
                }
            }
            PhoneReviewPanel(title: Text("Business context")) {
                ForEach($profiles) { $profile in
                    Toggle(state.companies.first { $0.id == profile.companyId }?.name ?? "Entity", isOn: $profile.enabled)
                        .font(PhoneBentoStyle.rowTitle)
                    if profile.enabled {
                        VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                            Text("Business activity").font(.caption).foregroundStyle(.secondary)
                            TextField("What does this business do?", text: $profile.activity, axis: .vertical)
                                .lineLimit(2...4).padding(10)
                                .background(PhoneBentoStyle.financialTile, in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                }
                if profiles.isEmpty { Text("Create a business Entity before enabling screening.") }
            }
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                PhoneReviewPanel(title: Text("Account exclusions")) {
                    DisclosureGroup {
                        accountToggles.tint(PhoneBentoStyle.activeReportTile)
                    } label: {
                        LabeledContent("Excluded accounts", value: "\(accounts.filter { settings.excludedAccountIds.contains($0.0) }.count) excluded")
                    }
                    .tint(.secondary)
                }
                settingsNote("Exclude an account to skip it in future screening. Its existing reviews stay available.")
            }
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                PhoneReviewPanel(title: Text("Historical scan")) { scanDates }
                settingsNote("Scans posted history. One AI action covers up to 25 eligible purchases. Unchanged results are reused.")
                scanButton.buttonStyle(PhoneReviewButtonStyle(primary: true))
            }
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                PhoneReviewPanel(title: Text("Review history")) {
                    Toggle("Reset learned associations on save", isOn: $resetLearning)
                    Text("Earlier confirmations will stop influencing suggestions. Review and export history is kept.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Button(role: .destructive) { showDeleteHistory = true } label: {
                    Text("Delete Tax Opportunities history").font(PhoneBentoStyle.rowTitle)
                        .foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 44)
                        .background(PhoneBentoStyle.red, in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain).disabled(model.isBusy)
                settingsNote("Deletes reviews, learned associations, private linked receipts, and server export snapshots. Financial transactions are kept.")
            }
            if let error = model.error { Text(error).foregroundStyle(.orange) }
            Text(BusinessExpensePolicy.disclosure).font(.caption).foregroundStyle(.secondary)
                .padding(.horizontal, PhoneBentoSpacing.panelInset)
        }
        .tint(PhoneBentoStyle.activeReportTile)
    }

    private func settingsNote(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).padding(.horizontal, PhoneBentoSpacing.panelInset)
    }

    private func save(scan: Bool) {
        Task {
            if await model.perform(state, operation: {
                try await DataRepository.shared.configureBusinessExpenses(settings: settings, profiles: profiles, resetLearning: resetLearning)
                if scan { _ = try await DataRepository.shared.startBusinessExpenseScan(from: start, to: end) }
            }) { dismiss() }
        }
    }
}
