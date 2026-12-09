import SwiftUI
import SwiftData

// MARK: - Loan Payment HUD
struct LoanPaymentHUD: View {
    @State var draft: LoanPayment
    let isNew: Bool
    let loanName: String
    let institutions: [Institution]
    let cards: [FinancialCard]
    let onSave: (LoanPayment) async throws -> Void
    let onCancel: () -> Void
    @Environment(MiloomDuoLayoutState.self) private var layout
    @State private var amountText: String?
    @FocusState private var amountFocused: Bool
    @State private var isSaving = false
    @State private var saveError: String?
    
    private var canSave: Bool {
        !isSaving && draft.amount.isFinite && draft.amount > 0
    }

    var body: some View {
        NavigationStack {
            if layout.isStandardIPhone {
                phonePayment
            } else {
                legacyPayment
            }
        }
        .interactiveDismissDisabled(isSaving)
        .alert("Payment Not Saved", isPresented: Binding(
            get: { saveError != nil }, set: { if !$0 { saveError = nil } }
        )) {
            Button("OK", role: .cancel) { saveError = nil }
        } message: {
            Text(saveError ?? "")
        }
    }

    private func save() {
        guard canSave else { return }
        isSaving = true
        Task { @MainActor in
            defer { isSaving = false }
            do { try await onSave(draft) }
            catch { saveError = ResourceSaveFailure.message(for: error, resource: "loan payment") }
        }
    }

    private var sourceField: some View {
        TextField("e.g. Primary Checking", text: Binding(get: { draft.source ?? "" }, set: { draft.source = $0 }))
    }

    @ViewBuilder private var sourceChoices: some View {
        Section("Bank Accounts") {
            ForEach(institutions) { inst in
                ForEach(inst.accounts) { acc in
                    let methodString = "\(acc.name) ••••\(acc.last4) (\(inst.name))"
                    Button(methodString) { draft.source = methodString }
                }
            }
        }
        Section("Credit Cards") {
            ForEach(cards) { card in
                let methodString = "\(card.name) ••••\(card.last4 ?? "")"
                Button(methodString) { draft.source = methodString }
            }
        }
        Section("Other") {
            Button("Cash") { draft.source = "Cash" }
            Button("None") { draft.source = "" }
        }
    }

    private var phonePayment: some View {
        PhoneReviewSheet(title: isNew ? "Add Payment" : "Edit Payment", subtitle: loanName.isEmpty ? nil : loanName) {
            HStack(spacing: 6) {
                Button("Cancel", action: onCancel)
                    .buttonStyle(PhoneReviewButtonStyle(compact: true))
                Button(action: save) {
                    Text(isSaving ? "Saving…" : (isNew ? "Add" : "Save"))
                        .font(PhoneBentoStyle.rowTitle)
                        .padding(.horizontal, 14).frame(minHeight: 34)
                        .background(Color.zifrBG, in: Capsule())
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!canSave)
                .opacity(canSave ? 1 : 0.45)
            }
        } content: {
            PhoneReviewPanel(title: Text("Amount")) {
                HStack(spacing: PhoneBentoSpacing.label) {
                    Text("$").foregroundStyle(PhoneBentoStyle.secondaryInk).accessibilityHidden(true)
                    TextField("0.00", text: Binding(
                        get: {
                            amountText ?? (isNew ? "" : draft.amount.formatted(.number.grouping(amountFocused ? .never : .automatic).precision(.fractionLength(2...12))))
                        },
                        set: { text in
                            amountText = text
                            let value = Double(text.replacingOccurrences(of: ",", with: "."))
                            draft.amount = value.flatMap { $0.isFinite ? $0 : nil } ?? 0
                        }
                    ))
                    .keyboardType(.decimalPad)
                    .focused($amountFocused)
                    .accessibilityLabel("Payment amount")
                }
                .font(.largeTitle.weight(.semibold)).monospacedDigit()
            }
            PhoneReviewPanel(title: Text("Payment details")) {
                DatePicker("Date", selection: $draft.date, displayedComponents: .date)
                    .datePickerStyle(.compact)
                    .font(PhoneBentoStyle.rowTitle)
                Divider()
                VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                    Text("Paid from").font(PhoneBentoStyle.rowTitle)
                    HStack(spacing: PhoneBentoSpacing.item) {
                        sourceField.font(.body)
                        Menu { sourceChoices } label: {
                            Image(systemName: "chevron.up.chevron.down")
                                .foregroundStyle(PhoneBentoStyle.secondaryInk)
                                .frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Choose payment source")
                    }
                }
            }
        }
        .disabled(isSaving)
    }

    private var legacyPayment: some View {
        ScrollView {
            VStack(spacing: 16) {
                ZifrSheetCard(title: "PAYMENT DETAILS", icon: "banknote.fill") {
                    VStack(spacing: 14) {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("AMOUNT")
                                    .font(.system(size: 12, weight: .regular))
                                    .foregroundStyle(Color.white.opacity(0.45))
                                HStack(spacing: 4) {
                                    Text("$")
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(Color.white.opacity(0.5))
                                    DoubleField(placeholder: "0.00", value: $draft.amount)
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

                            VStack(alignment: .leading, spacing: 4) {
                                Text("DATE")
                                    .font(.system(size: 12, weight: .regular))
                                    .foregroundStyle(Color.white.opacity(0.45))
                                DatePicker("", selection: $draft.date, displayedComponents: .date)
                                    .labelsHidden()
                                    .datePickerStyle(.compact)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .frame(height: 44)
                                    .padding(.leading, 6)
                            }
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("PAID FROM")
                                .font(.system(size: 12, weight: .regular))
                                .foregroundStyle(Color.white.opacity(0.45))

                            HStack {
                                sourceField
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity, alignment: .leading)

                                Spacer(minLength: 8)

                                Menu { sourceChoices } label: {
                                    Image(systemName: "chevron.up.chevron.down")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(Color.white.opacity(0.3))
                                        .padding(.vertical, 10)
                                        .padding(.leading, 10)
                                }
                            }
                            .padding(.horizontal, 16)
                            .frame(height: 44)
                            .background(Color(hex: "#2C2C2E"))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.06), lineWidth: 1))
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 30)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color(hex: "#1C1C1E"))
        .disabled(isSaving)
        .navigationTitle(isNew ? "Add Payment" : "Edit Payment")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(isNew ? "Add Payment" : "Edit Payment")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Color(hex: "#C1AA78"))
            }
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel", action: onCancel)
                    .disabled(isSaving)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(isSaving ? "Saving…" : (isNew ? "Add" : "Save"), action: save)
                    .fontWeight(.semibold)
                    .tint(.green)
                    .disabled(!canSave)
            }
        }
    }
}
