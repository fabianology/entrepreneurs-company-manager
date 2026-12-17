import SwiftUI
import Foundation
import Observation

@Observable
final class AppViewModel {
    // MARK: - Navigation State
    var selectedCompany: Company?
    enum PhoneTab: Hashable {
        case dashboard, section(EntityHomeTab), add, search
    }

    // Non-nil while the standard iPhone tab host owns primary navigation.
    var phoneTab: PhoneTab?
    var phoneAddRequest = 0
    var activeTab: EntityHomeTab = .financial {
        didSet {
            if oldValue != activeTab, case .section = phoneTab {
                phoneTab = .section(activeTab)
            }
        }
    }
    var searchQuery: String = ""
    var showSearch: Bool = false
    var deepLinkModelId: UUID? = nil
    var phoneInstitutionFromDashboard: UUID?
    private var portfolioPath = NavigationPath()
    var phonePaths: [PhoneTab: NavigationPath] = [:]
    private(set) var phoneReportRevision: [EntityHomeTab: Int] = [:]
    var path: NavigationPath {
        get { phoneTab.map { phonePaths[$0] ?? NavigationPath() } ?? portfolioPath }
        set {
            if let phoneTab { phonePaths[phoneTab] = newValue }
            else { portfolioPath = newValue }
        }
    }

    func openPhoneReport(_ tab: EntityHomeTab) {
        deepLinkModelId = nil
        phoneInstitutionFromDashboard = nil
        if phoneTab != nil {
            phonePaths[.section(tab)] = NavigationPath()
        } else if let selectedCompany {
            // On older iPhones the report lives one level above the dashboard.
            portfolioPath = NavigationPath([selectedCompany])
        }
        // Inline financial details and pushed service/document details also hold local navigation state.
        phoneReportRevision[tab, default: 0] &+= 1
        activeTab = tab
    }

    func setPhoneNavigationEnabled(_ enabled: Bool) {
        if enabled && phoneTab == nil {
            phonePaths[.dashboard] = portfolioPath
            phoneTab = .dashboard
        } else if !enabled, let previousTab = phoneTab {
            portfolioPath = phonePaths[previousTab] ?? NavigationPath()
            phoneTab = nil
            phonePaths.removeAll()
        }
    }

    enum AppRoute: Hashable {
        case adminSettings
    }

    typealias CompanyTab = EntityHomeTab

    func openCompany(_ company: Company, replacingPath: Bool = false) {
        phoneInstitutionFromDashboard = nil
        selectedCompany = company
        if phoneTab != nil {
            for section in EntityHomeTab.allCases { phonePaths.removeValue(forKey: .section(section)) }
            phoneTab = .section(activeTab)
        } else if replacingPath {
            path = NavigationPath([company])
        } else {
            path.append(company)
        }
    }

    func returnToDashboard() {
        phoneInstitutionFromDashboard = nil
        if phoneTab != nil { phoneTab = .dashboard }
        path = NavigationPath()
    }

    // CRUD: Companies
    func addCompany(appState: AppState, userId: UUID, name: String, structure: String, colorHex: String, logoData: Data?, website: String) {
        guard appState.entitlementSnapshot.hasProAccess || appState.companies.filter({ $0.userId == userId }).isEmpty else {
            appState.error = "Free includes one editable company. Upgrade to add another."
            return
        }
        DummyDataSeeder.purge(appState: appState)
        let company = Company(userId: userId, name: name, structure: structure, companyDescription: nil, colorHex: colorHex, logoData: logoData, website: website)
        appState.companies.append(company)
        Task {
            do { try await DataRepository.shared.insertCompany(company) }
            catch {
                await MainActor.run {
                    appState.companies.removeAll { $0.id == company.id }
                    appState.error = "Failed to add company."
                }
            }
        }
    }

    func updateCompany(_ company: Company, appState: AppState) {
        guard canEdit(companyId: company.id, resourceType: "company", resourceId: company.id, appState: appState) else { return }
        guard let idx = appState.companies.firstIndex(where: { $0.id == company.id }) else { return }
        let original = appState.companies[idx]
        var mutableCompany = company
        mutableCompany.lastModified = Date()
        appState.companies[idx] = mutableCompany
        if selectedCompany?.id == company.id {
            selectedCompany = mutableCompany
        }
        Task {
            do { try await DataRepository.shared.updateCompany(mutableCompany) }
            catch { await MainActor.run { if let currentIdx = appState.companies.firstIndex(where: { $0.id == company.id }) { appState.companies[currentIdx] = original }; if self.selectedCompany?.id == company.id { self.selectedCompany = original }; appState.error = "Failed to update company." } }
        }
    }

    func deleteCompany(_ company: Company, appState: AppState, currentUserId: UUID?) {
        let originalCompanies = appState.companies
        appState.companies.removeAll { $0.id == company.id }
        Task {
            do {
                if company.userId != currentUserId {
                    try await DataRepository.shared.leaveResource(resourceId: company.id, resourceType: "company", resourceName: company.name, ownerId: company.userId)
                } else {
                    try await DataRepository.shared.deleteCompany(company.id)
                }
                await MainActor.run { if self.selectedCompany?.id == company.id { self.selectedCompany = nil } }
            } catch {
                await MainActor.run { appState.companies = originalCompanies; appState.error = "Failed to delete company." }
            }
        }
    }

    func touchCompany(_ company: Company, appState: AppState) {
        // Viewing a shared company must not attempt to update the owner's row.
        guard company.userId == appState.portfolioUserID else { return }
        guard canEdit(companyId: company.id, resourceType: "company", resourceId: company.id, appState: appState) else { return }
        guard let idx = appState.companies.firstIndex(where: { $0.id == company.id }) else { return }
        let original = appState.companies[idx]
        var mutableCompany = company
        mutableCompany.lastViewed = Date()
        appState.companies[idx] = mutableCompany
        Task {
            do { try await DataRepository.shared.updateCompany(mutableCompany) }
            catch { await MainActor.run { if let currentIdx = appState.companies.firstIndex(where: { $0.id == company.id }) { appState.companies[currentIdx] = original } } }
        }
    }

    // CRUD: Subscriptions
    func addSubscription(appState: AppState, userId: UUID, companyId: UUID) -> Subscription {
        return Subscription(userId: userId, companyId: companyId)
    }

    func saveSub(_ sub: Subscription, appState: AppState) {
        guard canEdit(companyId: sub.companyId, resourceType: "subscription", resourceId: sub.id, appState: appState) else { return }
        var mutableSub = SubscriptionRenewalScheduler.normalized(sub)
        mutableSub.lastUpdated = Date()
        if let idx = appState.subscriptions.firstIndex(where: { $0.id == sub.id }) {
            let original = appState.subscriptions[idx]
            appState.subscriptions[idx] = mutableSub
            Task {
                do { try await DataRepository.shared.updateSubscription(mutableSub) }
                catch { await MainActor.run { if let currentIdx = appState.subscriptions.firstIndex(where: { $0.id == sub.id }) { appState.subscriptions[currentIdx] = original }; appState.error = "Failed to update service." } }
            }
        } else {
            appState.subscriptions.append(mutableSub)
            Task {
                do { try await DataRepository.shared.insertSubscription(mutableSub) }
                catch { await MainActor.run { appState.subscriptions.removeAll { $0.id == sub.id }; appState.error = "Failed to save service." } }
            }
        }
    }

    @MainActor
    func saveSubscriptionConfirmed(
        _ sub: Subscription, appState: AppState,
        persist: (Subscription, Bool) async throws -> Void = { value, exists in
            if exists { try await DataRepository.shared.updateSubscription(value) }
            else { try await DataRepository.shared.insertSubscription(value) }
        }
    ) async throws -> Subscription {
        let exists = appState.subscriptions.contains { $0.id == sub.id }
        try requireResourceSaveAccess(ownerID: sub.userId, companyID: sub.companyId,
            type: "subscription", id: sub.id, exists: exists, appState: appState)
        let actorID = appState.portfolioUserID
        var saved = SubscriptionRenewalScheduler.normalized(sub)
        saved.lastUpdated = Date()
        try await persist(saved, exists)
        guard appState.portfolioUserID == actorID else { throw CancellationError() }
        if let index = appState.subscriptions.firstIndex(where: { $0.id == saved.id }) {
            appState.subscriptions[index] = saved
        } else {
            appState.subscriptions.append(saved)
        }
        return saved
    }

    func deleteSub(_ sub: Subscription, appState: AppState) {
        guard canEdit(companyId: sub.companyId, resourceType: "subscription", resourceId: sub.id, appState: appState) else { return }
        let original = appState.subscriptions
        appState.subscriptions.removeAll { $0.id == sub.id }
        Task {
            do { try await DataRepository.shared.deleteSubscription(sub.id) }
            catch { await MainActor.run { appState.subscriptions = original; appState.error = "Failed to delete service." } }
        }
    }

    // CRUD: Financial Cards
    func addCard(appState: AppState, userId: UUID, companyId: UUID) -> FinancialCard {
        return FinancialCard(userId: userId, companyId: companyId)
    }

    func saveCard(_ card: FinancialCard, appState: AppState) {
        guard canEdit(companyId: card.companyId, resourceType: "card", resourceId: card.id, appState: appState) else { return }
        if let idx = appState.cards.firstIndex(where: { $0.id == card.id }) {
            let original = appState.cards[idx]
            appState.cards[idx] = card
            Task {
                do { try await DataRepository.shared.updateCard(card) }
                catch { await MainActor.run { if let currentIdx = appState.cards.firstIndex(where: { $0.id == card.id }) { appState.cards[currentIdx] = original }; appState.error = "Failed to update card." } }
            }
        } else {
            appState.cards.append(card)
            Task {
                do { try await DataRepository.shared.insertCard(card) }
                catch { await MainActor.run { appState.cards.removeAll { $0.id == card.id }; appState.error = "Failed to add card." } }
            }
        }
    }

    @MainActor
    func saveCardConfirmed(
        _ card: FinancialCard, appState: AppState,
        persist: (FinancialCard, Bool) async throws -> Void = { value, exists in
            if exists { try await DataRepository.shared.updateCard(value) }
            else { try await DataRepository.shared.insertCard(value) }
        }
    ) async throws {
        let exists = appState.cards.contains { $0.id == card.id }
        try requireResourceSaveAccess(ownerID: card.userId, companyID: card.companyId,
            type: "card", id: card.id, exists: exists, appState: appState)
        let actorID = appState.portfolioUserID
        try await persist(card, exists)
        guard appState.portfolioUserID == actorID else { throw CancellationError() }
        if let index = appState.cards.firstIndex(where: { $0.id == card.id }) {
            appState.cards[index] = card
        } else {
            appState.cards.append(card)
        }
    }

    func deleteCard(_ card: FinancialCard, appState: AppState) {
        guard canEdit(companyId: card.companyId, resourceType: "card", resourceId: card.id, appState: appState) else { return }
        cleanUpCustomPaymentMethod(name: card.name)
        let original = appState.cards
        appState.cards.removeAll { $0.id == card.id }
        Task {
            do { try await DataRepository.shared.deleteCard(card.id) }
            catch { await MainActor.run { appState.cards = original; appState.error = "Failed to delete card." } }
        }
    }

    // CRUD: Institutions
    func addInstitution(appState: AppState, userId: UUID, companyId: UUID) -> Institution {
        return Institution(userId: userId, companyId: companyId)
    }

    func saveInstitution(_ inst: Institution, appState: AppState) {
        guard canEdit(companyId: inst.companyId, resourceType: "institution", resourceId: inst.id, appState: appState) else { return }
        if let idx = appState.institutions.firstIndex(where: { $0.id == inst.id }) {
            let original = appState.institutions[idx]
            appState.institutions[idx] = inst
            Task {
                do { try await DataRepository.shared.updateInstitution(inst) }
                catch { await MainActor.run { if let currentIdx = appState.institutions.firstIndex(where: { $0.id == inst.id }) { appState.institutions[currentIdx] = original }; appState.error = "Failed to update bank." } }
            }
        } else {
            appState.institutions.append(inst)
            Task {
                do { try await DataRepository.shared.insertInstitution(inst) }
                catch { await MainActor.run { appState.institutions.removeAll { $0.id == inst.id }; appState.error = "Failed to add bank." } }
            }
        }
    }

    @MainActor
    func saveInstitutionConfirmed(
        _ institution: Institution, appState: AppState,
        persist: (Institution, Bool) async throws -> Void = { value, exists in
            if exists { try await DataRepository.shared.updateInstitution(value) }
            else { try await DataRepository.shared.insertInstitution(value) }
        }
    ) async throws {
        let exists = appState.institutions.contains { $0.id == institution.id }
        try requireResourceSaveAccess(ownerID: institution.userId, companyID: institution.companyId,
            type: "institution", id: institution.id, exists: exists, appState: appState)
        let actorID = appState.portfolioUserID
        try await persist(institution, exists)
        guard appState.portfolioUserID == actorID else { throw CancellationError() }
        if let index = appState.institutions.firstIndex(where: { $0.id == institution.id }) {
            appState.institutions[index] = institution
        } else {
            appState.institutions.append(institution)
        }
    }

    // Confirmed form saves report errors locally, not through a second global
    // alert. Recheck creation separately so an item grant cannot create siblings.
    private func requireResourceSaveAccess(
        ownerID: UUID, companyID: UUID, type: String, id: UUID,
        exists: Bool, appState: AppState
    ) throws {
        guard let company = appState.companies.first(where: { $0.id == companyID }),
              company.userId == ownerID,
              canEdit(companyId: companyID, resourceType: type, resourceId: id,
                      appState: appState, reportError: false),
              exists || Self.resourceAllowsCreation(appState.resourceShares,
                  actorID: appState.portfolioUserID, ownerID: ownerID,
                  companyID: companyID, resourceType: type) else {
            throw NSError(domain: "ResourceSave", code: 403)
        }
    }

    @MainActor
    func saveFinancialInstitutionCascade(institution: Institution, cards: [FinancialCard], loans: [Loan], appState: AppState) async throws {
        guard canEdit(companyId: institution.companyId, resourceType: "company", resourceId: institution.companyId, appState: appState) else {
            throw NSError(
                domain: "AppViewModel",
                code: 403,
                userInfo: [NSLocalizedDescriptionKey: "You do not have permission to edit this company."]
            )
        }

        let originalInstitutions = appState.institutions
        let originalCards = appState.cards
        let originalLoans = appState.loans
        if let index = appState.institutions.firstIndex(where: { $0.id == institution.id }) {
            appState.institutions[index] = institution
        } else {
            appState.institutions.append(institution)
        }
        for card in cards {
            if let index = appState.cards.firstIndex(where: { $0.id == card.id }) {
                appState.cards[index] = card
            } else {
                appState.cards.append(card)
            }
        }
        for loan in loans {
            if let index = appState.loans.firstIndex(where: { $0.id == loan.id }) {
                appState.loans[index] = loan
            } else {
                appState.loans.append(loan)
            }
        }

        do {
            try await DataRepository.shared.upsertInstitution(institution)
            for card in cards {
                try await DataRepository.shared.upsertCard(card)
            }
            for loan in loans {
                let saved = try await DataRepository.shared.saveLoan(loan)
                if let index = appState.loans.firstIndex(where: { $0.id == saved.id }) {
                    appState.loans[index] = saved
                }
            }
        } catch {
            appState.institutions = originalInstitutions
            appState.cards = originalCards
            appState.loans = originalLoans
            throw error
        }
    }

    func deleteInstitution(_ inst: Institution, appState: AppState) {
        Task {
            do {
                try await deleteInstitutionConfirmed(inst, appState: appState)
            } catch {
                await MainActor.run {
                    appState.error = "The bank could not be deleted from the server. Please try again."
                }
            }
        }
    }

    /// Removes the remote Plaid Item and its server-side institution data before
    /// changing local state, so a disappearing row is a confirmed deletion.
    @MainActor
    func deleteInstitutionConfirmed(_ inst: Institution, appState: AppState) async throws {
        guard inst.userId == appState.portfolioUserID else {
            throw NSError(
                domain: "AppViewModel",
                code: 403,
                userInfo: [NSLocalizedDescriptionKey: "You do not have permission to unlink this account."]
            )
        }

        try await DataRepository.shared.deleteInstitution(inst.id)

        appState.institutions.removeAll { $0.id == inst.id }
        appState.cards.removeAll {
            $0.companyId == inst.companyId
                && inst.name.caseInsensitiveCompare($0.institutionName ?? "") == .orderedSame
        }
        appState.loans.removeAll {
            $0.companyId == inst.companyId
                && inst.name.caseInsensitiveCompare($0.lender ?? "") == .orderedSame
        }
        appState.plaidItems.removeAll { $0.institutionId == inst.id }
        for account in inst.accounts {
            cleanUpCustomPaymentMethod(name: account.name.isEmpty ? account.type : account.name)
        }
    }
    
    func cleanUpCustomPaymentMethod(name: String) {
        guard !name.isEmpty else { return }
        let key = "userCustomPaymentMethods"
        let stored = UserDefaults.standard.string(forKey: key) ?? ""
        var methods = stored.split(separator: ",").map(String.init)
        if let idx = methods.firstIndex(where: { $0.lowercased() == name.lowercased() }) {
            methods.remove(at: idx)
            UserDefaults.standard.set(methods.joined(separator: ","), forKey: key)
        }
    }

    // CRUD: Loans
    func addLoan(appState: AppState, userId: UUID, companyId: UUID) -> Loan {
        return Loan(userId: userId, companyId: companyId)
    }

    func saveLoan(_ loan: Loan, appState: AppState) {
        Task { @MainActor in
            do { _ = try await saveLoanConfirmed(loan, appState: appState) }
            catch { appState.error = error.localizedDescription }
        }
    }

    @MainActor
    func saveLoanPaymentConfirmed(
        _ payment: LoanPayment, for loan: Loan, appState: AppState,
        persist: (Loan) async throws -> Loan = { try await DataRepository.shared.saveLoan($0) }
    ) async throws -> Loan {
        guard payment.userId == loan.userId, payment.loanId == loan.id,
              payment.amount.isFinite, payment.amount > 0 else { throw LoanSaveError.unconfirmed }
        guard loan.revision != nil, let payments = loan.payments else { throw LoanSaveError.incompleteSnapshot }
        guard !payments.contains(where: { $0.id == payment.id }) else { throw LoanSaveError.changed }
        // Build from the snapshot that opened the form. Never rebase a stale
        // ledger silently; the server revision check must reject conflicts.
        var updated = loan
        updated.payments = payments + [payment]
        updated.recalculateBalance()
        if updated.remainingBalance <= 0 {
            updated.status = "Paid Off"
            updated.paidOffDate = Date()
        }
        return try await saveLoanConfirmed(updated, appState: appState, persist: persist)
    }

    @MainActor
    func saveLoanConfirmed(
        _ loan: Loan, appState: AppState,
        persist: (Loan) async throws -> Loan = { try await DataRepository.shared.saveLoan($0) }
    ) async throws -> Loan {
        guard canEdit(companyId: loan.companyId, resourceType: "loan", resourceId: loan.id,
                      appState: appState, reportError: false) else {
            throw LoanSaveError.accessDenied
        }
        let actorID = appState.portfolioUserID
        let saved = try await persist(loan)
        guard appState.portfolioUserID == actorID else { throw CancellationError() }
        if let index = appState.loans.firstIndex(where: { $0.id == saved.id }) {
            appState.loans[index] = saved
        } else {
            appState.loans.append(saved)
        }
        return saved
    }

    func deleteLoan(_ loan: Loan, appState: AppState) {
        guard canEdit(companyId: loan.companyId, resourceType: "loan", resourceId: loan.id, appState: appState) else { return }
        let original = appState.loans
        appState.loans.removeAll { $0.id == loan.id }
        Task {
            do { try await DataRepository.shared.deleteLoan(loan.id) }
            catch { await MainActor.run { appState.loans = original; appState.error = "Failed to delete loan." } }
        }
    }

    // CRUD: Documents
    func addDocument(appState: AppState, userId: UUID, companyId: UUID) -> CompanyDocument {
        return CompanyDocument(userId: userId, companyId: companyId)
    }

    /// A scan stays in its review sheet until both storage and the document
    /// row are confirmed. Never send the device's local URL to Postgres.
    @MainActor
    func saveScan(
        _ draft: CompanyDocument, appState: AppState, actorID: UUID,
        transfer: VaultScanTransfer, recovering: Bool = false,
        repository: VaultScanRepository = DataRepository.shared
    ) async throws -> CompanyDocument {
        func checkAccess() throws {
            guard actorID == appState.portfolioUserID, !Task.isCancelled else { throw CancellationError() }
            guard appState.companies.contains(where: { $0.id == draft.companyId && $0.userId == draft.userId }),
                  canEdit(companyId: draft.companyId, resourceType: "document", resourceId: draft.id, appState: appState),
                  !recovering || actorID == draft.userId,
                  draft.visibility != "owner_private" || actorID == draft.userId else {
                throw URLError(.noPermissionsToReadFile)
            }
        }
        try checkAccess()
        guard let raw = draft.url, let file = try VaultLocalFile.resolve(raw, documentID: draft.id),
              file.lastPathComponent == "Scan-\(draft.id.uuidString).pdf" else {
            throw URLError(.fileDoesNotExist)
        }
        let bytes = try await VaultScanTransfer.readPDF(file)
        try checkAccess()
        var saved = draft
        saved.url = nil
        let shared = draft.userId != actorID
        // An interrupted insert/finalize can already have committed. Reconcile
        // by document ID before retrying and never replace a different file.
        var existing: CompanyDocument?
        if transfer.attemptedWrite {
            existing = try await repository.scanRecord(draft.id)
            try checkAccess()
            if let existing {
                guard existing.userId == draft.userId, existing.companyId == draft.companyId else {
                    throw URLError(.noPermissionsToReadFile)
                }
                if let path = existing.url, path != raw {
                    guard path == transfer.uploadedPath else { throw VaultScanError.changed }
                    saved = existing
                }
            }
        }
        if saved.url == nil {
            // Delegated uploads require a real document ID and use the server's
            // reservation/finalize RPC. An owner can upload before inserting.
            if shared && existing == nil {
                transfer.attemptedWrite = true
                try await repository.insertDocument(saved)
                try checkAccess()
            } else if shared, let existing, existing != saved {
                try await repository.updateDocument(saved)
                try checkAccess()
            }
            if transfer.uploadedPath == nil {
                transfer.uploadedPath = try await repository.uploadScan(bytes, document: saved, actorID: actorID)
                try checkAccess()
            }
            guard let path = transfer.uploadedPath,
                  DataRepository.companyDocumentStoragePath(path) != nil else { throw URLError(.badURL) }
            saved.url = path
            if !shared {
                try await repository.verifyScanAccess(path)
                try checkAccess()
                transfer.attemptedWrite = true
                if recovering {
                    saved = try await repository.replaceLocalScan(draft, with: path)
                } else {
                    guard existing == nil else { throw VaultScanError.changed }
                    try await repository.insertDocument(saved)
                }
            }
        }
        try checkAccess()
        if shared {
            guard let path = saved.url else { throw URLError(.badURL) }
            try await repository.verifyScanAccess(path)
            try checkAccess()
        }
        if let index = appState.documents.firstIndex(where: { $0.id == saved.id }) {
            appState.documents[index] = saved
        } else {
            appState.documents.append(saved)
        }
        return saved
    }

    // Edit sheets must wait for the server receipt before dismissing. In
    // particular, a revoked share can still be present in this device's cache.
    @MainActor
    func saveDocumentConfirmed(
        _ doc: CompanyDocument, appState: AppState,
        persist: (CompanyDocument, Bool) async throws -> Void = { document, exists in
            if exists { try await DataRepository.shared.updateDocument(document) }
            else { try await DataRepository.shared.insertDocument(document) }
        }
    ) async throws {
        guard canEdit(companyId: doc.companyId, resourceType: "document", resourceId: doc.id, appState: appState),
              doc.visibility != "owner_private" || appState.portfolioUserID == doc.userId else {
            throw NSError(domain: "Documents", code: 403, userInfo: [
                NSLocalizedDescriptionKey: "You do not have edit access to this document. Refresh your access and try again."
            ])
        }
        let actorID = appState.portfolioUserID
        let previous = appState.documents.first { $0.id == doc.id }
        if let path = doc.url, VaultLocalFile.isLocal(path), previous?.url != path {
            throw URLError(.badURL)
        }
        let exists = previous != nil
        try await persist(doc, exists)
        guard appState.portfolioUserID == actorID else { throw CancellationError() }
        if let index = appState.documents.firstIndex(where: { $0.id == doc.id }) {
            appState.documents[index] = doc
        } else {
            appState.documents.append(doc)
        }
    }

    // Presentation checks only; writes still recheck access here and on the server.
    // Never inherit a linked resource's permission from its visual parent.
    static func resourceAllowsEdit(
        _ shares: [ResourceShare], actorID: UUID?, ownerID: UUID, companyID: UUID,
        resourceType: String, resourceID: UUID, ownerCanEdit: Bool = true,
        isOwnerPrivate: Bool = false
    ) -> Bool {
        guard let actorID else { return false }
        if actorID == ownerID { return ownerCanEdit }
        guard !isOwnerPrivate else { return false }
        return shareAllowsEdit(
            shares, actorID: actorID, companyID: companyID,
            resourceType: resourceType, resourceID: resourceID
        )
    }

    static func resourceAllowsSharing(
        _ shares: [ResourceShare], actorID: UUID?, ownerID: UUID, companyID: UUID,
        isOwnerPrivate: Bool = false
    ) -> Bool {
        guard let actorID, !isOwnerPrivate else { return false }
        if actorID == ownerID { return true }
        return shares.contains {
            $0.userId == actorID && $0.resourceType == "company"
                && $0.resourceId == companyID && $0.role == "Admin"
        }
    }

    /// A grant for one existing item never grants creation of its siblings.
    /// Presentation only: the server rechecks the collection and owner on INSERT.
    static func resourceAllowsCreation(
        _ shares: [ResourceShare], actorID: UUID?, ownerID: UUID, companyID: UUID,
        resourceType: String, ownerCanEdit: Bool = true
    ) -> Bool {
        let collection: String
        switch resourceType {
        case "institution": collection = "all_institutions"
        case "card", "loan": collection = "all_financials"
        case "subscription": collection = "all_subscriptions"
        case "document": collection = "all_documents"
        default: return false
        }
        guard let actorID else { return false }
        if actorID == ownerID { return ownerCanEdit }
        return shares.contains {
            guard $0.userId == actorID, $0.resourceId == companyID else { return false }
            if $0.resourceType == "company" { return ["Editor", "Admin"].contains($0.role) }
            guard $0.role == "Editor" else { return false }
            return $0.resourceType == collection ||
                (resourceType == "institution" && $0.resourceType == "all_financials")
        }
    }

    static func shareAllowsEdit(
        _ shares: [ResourceShare], actorID: UUID, companyID: UUID,
        resourceType: String, resourceID: UUID
    ) -> Bool {
        shares.contains { share in
            guard share.userId == actorID,
                  ["Editor", "Admin"].contains(share.role) else { return false }
            if share.resourceType == "company" && share.resourceId == companyID {
                return true
            }
            if share.resourceType == resourceType && share.resourceId == resourceID {
                return true
            }
            guard share.resourceId == companyID else { return false }
            switch share.resourceType {
            case "all_subscriptions": return resourceType == "subscription"
            case "all_documents": return resourceType == "document"
            case "all_institutions": return resourceType == "institution"
            case "all_financials": return ["institution", "card", "loan"].contains(resourceType)
            default: return false
            }
        }
    }

    private func canEdit(
        companyId: UUID, resourceType: String, resourceId: UUID, appState: AppState,
        reportError: Bool = true
    ) -> Bool {
        guard let currentUserId = appState.portfolioUserID,
              let company = appState.companies.first(where: { $0.id == companyId }) else {
            if reportError { appState.error = "Your account access could not be verified. Refresh and try again." }
            return false
        }

        // A collaboration role is an authorization boundary. Premium access
        // unlocks product features, but it must never elevate a Viewer share.
        if company.userId != currentUserId {
            guard Self.shareAllowsEdit(
                appState.resourceShares, actorID: currentUserId, companyID: companyId,
                resourceType: resourceType, resourceID: resourceId
            ) else {
                if reportError { appState.error = "You do not have edit access to this shared item. Refresh your access and try again." }
                return false
            }
            return true
        }

        if appState.entitlementSnapshot.hasProAccess { return true }
        let allowedId = appState.entitlementSnapshot.selectedFreeCompanyId
            ?? appState.companies
                .filter { $0.userId == currentUserId }
                .sorted { $0.lastModified < $1.lastModified }
                .first?.id
        guard allowedId == companyId else {
            if reportError { appState.error = "This company is read-only on Free. Choose it as your Free company or resubscribe to Pro." }
            return false
        }
        return true
    }

    func deleteDoc(_ doc: CompanyDocument, appState: AppState) {
        guard canEdit(companyId: doc.companyId, resourceType: "document", resourceId: doc.id, appState: appState) else { return }
        let original = appState.documents
        appState.documents.removeAll { $0.id == doc.id }
        Task {
            do { try await DataRepository.shared.deleteDocument(doc.id, fileURL: doc.url, ownerUserID: doc.userId) }
            catch { await MainActor.run { appState.documents = original; appState.error = error.localizedDescription } }
        }
    }

    // Monthly Burn
    func monthlyBurn(for company: Company, subscriptions: [Subscription]) -> Double {
        subscriptions
            .filter { $0.companyId == company.id }
            .reduce(0) { acc, sub in
                let base = sub.billingCycle == "Monthly" ? sub.cost : sub.cost / 12
                let extras = sub.subServices.filter { $0.status != .paused }.reduce(0.0) { $0 + $1.cost }
                return acc + base + extras
            }
    }

    func totalDebt(for company: Company, loans: [Loan], cards: [FinancialCard]) -> Double {
        let loanDebt = loans.filter { $0.companyId == company.id && $0.countsAsDebt }.reduce(0) { $0 + $1.remainingBalance }
        let cardDebt = cards.filter { $0.companyId == company.id && $0.type == "Credit" }.reduce(0) { $0 + $1.balance }
        return loanDebt + cardDebt
    }

    func totalCredit(for company: Company, cards: [FinancialCard]) -> Double {
        cards.filter { $0.companyId == company.id && $0.type == "Credit" }.reduce(0) { $0 + $1.limit }
    }


    // MARK: - AI Search & Context
    func generateMinifiedPortfolio(appState: AppState, includeLoginIdentifiers: Bool = true) -> String {
        var minifiedData = ""
        for company in appState.companies {
            minifiedData += "Company: \(company.name)\n"
            
            let coSubs = appState.subscriptions.filter { $0.companyId == company.id }
            if !coSubs.isEmpty {
                minifiedData += "- Subs: " + coSubs.map { sub in
                    let paymentInfo = sub.paymentMethodId != nil ? (appState.cards.first { $0.id == sub.paymentMethodId }?.name ?? sub.paymentMethod ?? "unknown card") : (sub.paymentMethod ?? "unknown card")
                    return "\(sub.name)($\(sub.cost)/\(sub.billingCycle) renews \(sub.nextRenewal ?? "") paid with: \(paymentInfo))"
                }.joined(separator: ", ") + "\n"
            }
            
            let coCards = appState.cards.filter { $0.companyId == company.id }
            if !coCards.isEmpty {
                minifiedData += "- Cards: " + coCards.map { "\($0.name)(ends \($0.last4 ?? ""), balance: $\($0.balance))" }.joined(separator: ", ") + "\n"
            }
            
            let coInst = appState.institutions.filter { $0.companyId == company.id }
            if !coInst.isEmpty {
                minifiedData += "- Banks: " + coInst.map { institution in
                    guard includeLoginIdentifiers else { return institution.name }
                    return "\(institution.name)(user: \((institution.username?.isEmpty ?? true) ? "none" : (institution.username ?? "")) email: \((institution.email?.isEmpty ?? true) ? "none" : (institution.email ?? "")))"
                }.joined(separator: ", ") + "\n"
            }
            
            let coLoans = appState.loans.filter { $0.companyId == company.id }
            if !coLoans.isEmpty {
                let loansString = coLoans.map { loan in
                    if loan.isLender {
                        return "\(loan.name)(owed to owner, balance: $\(loan.remainingBalance))"
                    }
                    let lender = loan.lender ?? "none"
                    return "\(loan.name)(lender: \(lender), balance: $\(loan.remainingBalance), monthly payment: $\(loan.monthlyPayment))"
                }.joined(separator: ", ")
                minifiedData += "- Loans: \(loansString)\n"
            }
        }
        

        let detectedSubs = SubscriptionDetector.detect(transactions: appState.transactionsForAnalysis, existingSubscriptions: appState.subscriptions)
        if !detectedSubs.isEmpty {
            minifiedData += "\nDetected Anomalies (Unracked Subscriptions in Transactions):\n"
            minifiedData += detectedSubs.map { "- \($0.name): $\($0.amount)/\($0.frequency) (charged \($0.occurrences)x)" }.joined(separator: "\n")
            minifiedData += "\nWhen you first greet the user, PROACTIVELY alert them if they have any un-tracked subscriptions or obvious duplicate charges (e.g., same service on multiple cards) and ask if they'd like you to draft them."
        }
        
        return minifiedData
    }
}
