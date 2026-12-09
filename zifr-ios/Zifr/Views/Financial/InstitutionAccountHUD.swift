import SwiftUI
import SwiftData

// MARK: - Institution Account HUD
struct InstitutionAccountHUD: View {
    @Binding var draft: InstitutionAccount
    let isNew: Bool
    let institutionName: String
    var institutionId: UUID? = nil
    var availableCards: [FinancialCard] = []
    let companyId: UUID
    @Bindable var vm: AppViewModel
    let onSave: () -> Void
    let onCancel: () -> Void
    var onDelete: (() -> Void)? = nil
    
    @Environment(MiloomDuoLayoutState.self) private var layout
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var initialDraft: InstitutionAccount? = nil
    @State private var showTransactions = false
    
    private var isDirty: Bool {
        guard let initial = initialDraft else { return isNew && !draft.name.isEmpty }
        return draft.name != initial.name ||
               draft.last4 != initial.last4 ||
               draft.type != initial.type ||
               draft.balance != initial.balance ||
               draft.accountNumber != initial.accountNumber ||
               draft.routingNumber != initial.routingNumber ||
               draft.wireRoutingNumber != initial.wireRoutingNumber ||
               draft.linkedCardId != initial.linkedCardId
    }

    private var hasName: Bool { !draft.name.trimmingCharacters(in: .whitespaces).isEmpty }

    private var accountNumber: Binding<String> {
        Binding(get: { SecurityService.editableValue(draft.accountNumber) }, set: { value in
            draft.accountNumber = value
            draft.last4 = String(value.filter { $0.isNumber }.suffix(4))
        })
    }

    private var typePicker: some View {
        Picker("Type", selection: Binding(get: { draft.type }, set: { type in
            if type != draft.type {
                draft.type = type
                draft.plaidAccountType = nil
            }
        })) {
            ForEach(InstitutionAccount.allTypes, id: \.self) { Text($0).tag($0) }
        }
    }

    private var linkedCardPicker: some View {
        Picker("Linked debit card", selection: Binding(
            get: { draft.linkedCardId ?? "" },
            set: { draft.linkedCardId = $0.isEmpty ? nil : $0 }
        )) {
            Text("None").tag("")
            ForEach(availableCards.filter { $0.type.lowercased().contains("debit") }) { card in
                Text("\(card.name.isEmpty ? "Card" : card.name) (•••• \(card.last4 ?? "0000"))").tag(card.id.uuidString)
            }
        }
    }

    @ViewBuilder private var bankNotices: some View {
        if [draft.accountNumber, draft.routingNumber, draft.wireRoutingNumber].contains(where: SecurityService.isLockedValue) {
            VStack(alignment: .leading, spacing: 6) {
                Label("Some bank details are locked. Replace individual values or preserve them unchanged.", systemImage: "lock.trianglebadge.exclamationmark")
                Button("Clear All Locked Bank Details", role: .destructive) {
                    if SecurityService.isLockedValue(draft.accountNumber) { draft.accountNumber = nil }
                    if SecurityService.isLockedValue(draft.routingNumber) { draft.routingNumber = nil }
                    if SecurityService.isLockedValue(draft.wireRoutingNumber) { draft.wireRoutingNumber = nil }
                }
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(Color.orange.opacity(0.8))
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        if draft.isTokenizedAccountNumber == true {
            Label(
                "Plaid supplied a bank-issued tokenized ACH number. The recognizable account mask remains •••• \(draft.last4).",
                systemImage: "checkmark.shield.fill"
            )
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Color.white.opacity(0.55))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    var body: some View {
        if isNew && layout.isStandardIPhone {
            NavigationStack { phoneAddAccount }
        } else {
            legacyEditor
        }
    }

    private var phoneAddAccount: some View {
        PhoneReviewSheet(title: "Add account", subtitle: institutionName) {
            HStack(spacing: PhoneBentoSpacing.item) {
                Button("Cancel", action: onCancel)
                    .buttonStyle(PhoneReviewButtonStyle(primary: true, compact: true))
                Button("Add", action: onSave)
                    .font(PhoneBentoStyle.rowTitle)
                    .padding(.horizontal, 14).frame(minHeight: 34)
                    .background(hasName ? Color.zifrBG : Color.white.opacity(0.10), in: Capsule())
                    .frame(minHeight: 44).contentShape(Rectangle())
                    .buttonStyle(.plain).disabled(!hasName)
            }
        } content: {
            PhoneReviewPanel(title: Text("Account details")) {
                PhoneReviewField("Account name") {
                    TextField("e.g. Primary Checking", text: $draft.name)
                }
                let pair = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: PhoneBentoSpacing.item))
                    : AnyLayout(HStackLayout(alignment: .top, spacing: PhoneBentoSpacing.item))
                pair {
                    PhoneReviewField("Type") { typePicker.labelsHidden().tint(.white) }
                    PhoneReviewField("Balance") {
                        HStack {
                            Text("$").foregroundStyle(.secondary)
                            DoubleField(placeholder: "0.00", value: $draft.balance).accessibilityLabel("Balance")
                        }
                    }
                }
                PhoneReviewField("Linked debit card") { linkedCardPicker.labelsHidden().tint(.white) }
            }
            PhoneReviewPanel(title: Text("Bank details")) {
                phoneNumberField("Account number", "e.g. 1234567890", draft.accountNumber, accountNumber)
                phoneNumberField("Routing number", "e.g. 021000021", draft.routingNumber, Binding(
                    get: { SecurityService.editableValue(draft.routingNumber) }, set: { draft.routingNumber = $0 }))
                if !(draft.wireRoutingNumber ?? "").isEmpty {
                    phoneNumberField("Wire routing number", "Provided when different from ACH", draft.wireRoutingNumber, Binding(
                        get: { SecurityService.editableValue(draft.wireRoutingNumber) }, set: { draft.wireRoutingNumber = $0 }))
                }
                bankNotices
            }
        }
    }

    private func phoneNumberField(_ label: LocalizedStringKey, _ placeholder: String,
                                  _ stored: String?, _ value: Binding<String>) -> some View {
        PhoneReviewField(label) {
            TextField(SecurityService.isLockedValue(stored) ? SecurityService.lockedValueLabel : placeholder, text: value)
                .keyboardType(.numberPad).accessibilityLabel(Text(label)).privacySensitive()
        }
    }

    private var legacyEditor: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    ZifrSheetCard(title: "ACCOUNT DETAILS", icon: "building.columns.fill") {
                        VStack(spacing: 14) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("TYPE")
                                    .font(.system(size: 12, weight: .regular))
                                    .foregroundStyle(Color.white.opacity(0.45))
                                typePicker
                                .labelsHidden()
                                .padding(.leading, 6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .frame(height: 44)
                                .background(Color(hex: "#2C2C2E"))
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.06), lineWidth: 1))
                                .contentShape(RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(.plain)

                            VStack(alignment: .leading, spacing: 4) {
                                Text("LINKED DEBIT CARD")
                                    .font(.system(size: 12, weight: .regular))
                                    .foregroundStyle(Color.white.opacity(0.45))
                                linkedCardPicker
                                .labelsHidden()
                                .padding(.leading, 6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .frame(height: 44)
                                .background(Color(hex: "#2C2C2E"))
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.06), lineWidth: 1))
                                .contentShape(RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(.plain)

                            ZifrField(
                                label: "ACCOUNT NAME",
                                placeholder: "e.g. Primary Checking",
                                text: $draft.name
                            )

                            ZifrField(
                                label: "ACCOUNT NUMBER",
                                placeholder: SecurityService.isLockedValue(draft.accountNumber) ? SecurityService.lockedValueLabel : "e.g. 1234567890",
                                text: accountNumber,
                                keyboardType: .numberPad
                            )

                            ZifrField(
                                label: "ROUTING NUMBER",
                                placeholder: SecurityService.isLockedValue(draft.routingNumber) ? SecurityService.lockedValueLabel : "e.g. 021000021",
                                text: Binding(
                                    get: { SecurityService.editableValue(draft.routingNumber) },
                                    set: { draft.routingNumber = $0 }
                                ),
                                keyboardType: .numberPad
                            )

                            if !(draft.wireRoutingNumber ?? "").isEmpty {
                                ZifrField(
                                    label: "WIRE ROUTING NUMBER",
                                    placeholder: SecurityService.isLockedValue(draft.wireRoutingNumber) ? SecurityService.lockedValueLabel : "Provided when different from ACH",
                                    text: Binding(
                                        get: { SecurityService.editableValue(draft.wireRoutingNumber) },
                                        set: { draft.wireRoutingNumber = $0 }
                                    ),
                                    keyboardType: .numberPad
                                )
                            }

                            bankNotices

                            VStack(alignment: .leading, spacing: 4) {
                                Text("BALANCE")
                                    .font(.system(size: 12, weight: .regular))
                                    .foregroundStyle(Color.white.opacity(0.45))
                                HStack(spacing: 4) {
                                    Text("$")
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(Color.white.opacity(0.5))
                                    DoubleField(placeholder: "0.00", value: $draft.balance)
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(.white)
                                }
                                .padding(.horizontal, 16)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .frame(height: 44)
                                .background(Color(hex: "#2C2C2E"))
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.06), lineWidth: 1))
                            }

                            if !isNew {
                                Button {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    showTransactions = true
                                } label: {
                                    HStack {
                                        Text("TRANSACTIONS")
                                            .font(.system(size: 14, weight: .bold))
                                            .tracking(0.5)
                                            .foregroundStyle(.white)
                                        Spacer()
                                        Image(systemName: "receipt")
                                            .foregroundStyle(Color.white.opacity(0.4))
                                    }
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 14)
                                    .background(Color(hex: "#2C2C2E"))
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.06), lineWidth: 1))
                                }
                                .buttonStyle(PremiumButtonStyle())
                                .padding(.top, 4)
                            }
                        }
                    }

                    if !isNew {
                        Button(role: .destructive) {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            onDelete?()
                        } label: {
                            HStack {
                                Spacer()
                                Image(systemName: "trash")
                                Text("Delete Account")
                                Spacer()
                            }
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.red)
                            .padding(.vertical, 14)
                            .background(Color.white.opacity(0.05))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 30)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(hex: "#1C1C1E"))
            .onAppear {
                initialDraft = draft
            }
            .sheet(isPresented: $showTransactions) {
                TransactionFeedView(
                    accountId: draft.plaidAccountId ?? draft.id,
                    companyId: companyId,
                    institutionId: institutionId,
                    vm: vm
                )
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 2) {
                        Text(draft.name.isEmpty ? (isNew ? "Add Account" : "Edit Account") : draft.name)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(Color(hex: "#C1AA78"))
                        Text(institutionName)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.5))
                    }
                    .padding(.top, 4)
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                        .padding(.top, -6)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isNew ? "Add" : "Save", action: onSave)
                        .fontWeight(.semibold)
                        .tint(isDirty ? .green : nil)
                        .disabled(!hasName)
                        .padding(.top, -6)
                }
            }
        }
    }
}
