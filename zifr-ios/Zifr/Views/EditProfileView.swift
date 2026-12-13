import SwiftUI
import PhotosUI
import Supabase

struct EditProfileView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.duoAdminDetailClose) private var duoAdminDetailClose
    @Environment(AuthViewModel.self) private var authVM
    
    @Environment(MiloomDuoLayoutState.self) private var duoLayout

    @Binding var userEmail: String
    
    @State private var newEmail: String = ""
    @State private var selectedItem: PhotosPickerItem? = nil
    @State private var selectedImage: Image? = nil
    @State private var isLoading: Bool = false
    @State private var errorMessage: String? = nil
    
    private var canSaveEmail: Bool {
        !newEmail.isEmpty && newEmail != userEmail && !isLoading
    }

    var body: some View {
        Group {
            if duoLayout.usesV3Appearance { phoneEditor }
            else { legacyEditor }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(24)
        .presentationBackground(Color(hex: "#1C1C1E"))
        .onChange(of: selectedItem) { _, newItem in
            Task {
                if let data = try? await newItem?.loadTransferable(type: Data.self),
                   let uiImage = UIImage(data: data) {
                    selectedImage = Image(uiImage: uiImage)
                    await uploadPhoto(data: data)
                }
            }
        }
        .onAppear {
            newEmail = userEmail
        }
    }

    private var phoneEditor: some View {
        ZStack {
            if duoAdminDetailClose == nil { PhoneReportLightLeak().ignoresSafeArea() }
            VStack(spacing: 0) {
                HStack {
                    Text("EDIT PROFILE")
                        .font(.callout.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("Done") { duoAdminDetailClose?() ?? dismiss() }
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 17)
                        .frame(minHeight: 44)
                        .background(.white.opacity(0.08), in: Capsule())
                        .disabled(isLoading)
                }
                .padding(.top, 12)
                .padding(.horizontal, PhoneCommandCenterContentWidth.sideInset)

                ScrollView {
                    VStack(spacing: PhoneBentoSpacing.section) {
                        phoneSection("Profile photo") {
                            PhotosPicker(selection: $selectedItem, matching: .images) {
                                HStack(spacing: PhoneBentoSpacing.tileInset) {
                                    profileImageContent
                                        .frame(width: 60, height: 60)
                                        .clipShape(RoundedRectangle(cornerRadius: 15))
                                    VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                                        Text(userEmail)
                                            .font(.headline).lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                        Text("Change photo")
                                            .font(.subheadline).foregroundStyle(PhoneBentoStyle.secondaryInk)
                                    }
                                    Spacer(minLength: 4)
                                    if isLoading {
                                        MiloomLoadingIndicator()
                                    } else {
                                        Image(systemName: "pencil").foregroundStyle(PhoneBentoStyle.secondaryInk)
                                    }
                                }
                                .padding(PhoneBentoSpacing.panelInset)
                                .background { PhoneDashboardHeaderGlass() }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(isLoading)
                            .accessibilityLabel("Change photo")
                            .accessibilityValue(userEmail)
                        }

                        phoneSection("Account email") {
                            VStack(alignment: .leading, spacing: PhoneBentoSpacing.tileInset) {
                                VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                                    Text("Email address").font(.footnote).foregroundStyle(PhoneBentoStyle.secondaryInk)
                                    TextField("name@example.com", text: $newEmail)
                                        .keyboardType(.emailAddress)
                                        .textContentType(.emailAddress)
                                        .textInputAutocapitalization(.never)
                                        .autocorrectionDisabled()
                                        .accessibilityLabel("Email address")
                                        .padding(.horizontal, PhoneBentoSpacing.tileInset)
                                        .frame(minHeight: 48)
                                        .background(PhoneBentoStyle.financialTile, in: RoundedRectangle(cornerRadius: 12))
                                        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.07)) }
                                }
                                Button {
                                    Task { await saveEmail() }
                                } label: {
                                    HStack(spacing: PhoneBentoSpacing.item) {
                                        if isLoading { MiloomLoadingIndicator() }
                                        Text(isLoading ? "Saving…" : "Save Changes")
                                            .font(PhoneBentoStyle.rowTitle)
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 46)
                                    .foregroundStyle(canSaveEmail ? Color.white : PhoneBentoStyle.secondaryInk)
                                    .background(canSaveEmail ? PhoneBentoStyle.activeReportTile : PhoneBentoStyle.inactiveReportTile.opacity(0.72),
                                                in: RoundedRectangle(cornerRadius: 12))
                                }
                                .buttonStyle(.plain)
                                .disabled(!canSaveEmail)
                                if let errorMessage {
                                    Text(errorMessage).font(.footnote).foregroundStyle(.red)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, PhoneCommandCenterContentWidth.sideInset)
                    .padding(.top, 18)
                    .padding(.bottom, PhoneBentoSpacing.section)
                }
                .scrollIndicators(.hidden)
            }
            .foregroundStyle(.white)
        }
    }

    private func phoneSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
            Text(title).phoneSectionHeading()
            content()
                .padding(PhoneBentoSpacing.panelInset)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background { PhoneReportSectionGlass() }
        }
    }

    private var legacyEditor: some View {
        NavigationStack {
            ZStack {
                Color(hex: "#1C1C1E").ignoresSafeArea()

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 20) {
                        ZifrSheetCard(
                            title: "PROFILE PHOTO",
                            contentHorizontalPadding: 0,
                            contentTopPadding: 0,
                            contentBottomPadding: 0
                        ) {
                            PhotosPicker(selection: $selectedItem, matching: .images) {
                                ZStack(alignment: .bottom) {
                                    profileImageContent
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 210)
                                        .clipped()
                                        .overlay {
                                            LinearGradient(
                                                colors: [
                                                    Color.black.opacity(0.08),
                                                    Color.black.opacity(0.66)
                                                ],
                                                startPoint: .top,
                                                endPoint: .bottom
                                            )
                                        }

                                    HStack(spacing: 8) {
                                        Image(systemName: "photo.fill")
                                        Text("CHANGE PHOTO")
                                            .tracking(0.6)
                                    }
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(Color(hex: "#171914"))
                                    .padding(.horizontal, 16)
                                    .frame(height: 40)
                                    .background(Color.miloomGold)
                                    .clipShape(Capsule())
                                    .shadow(color: Color.black.opacity(0.35), radius: 8, y: 4)
                                    .padding(.bottom, 18)

                                    if isLoading {
                                        MiloomLoadingIndicator()
                                            .padding(12)
                                            .background(Color.black.opacity(0.45))
                                            .clipShape(Circle())
                                            .padding(14)
                                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                                    }
                                }
                                .frame(maxWidth: .infinity)
                                .frame(height: 210)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                        }

                        ZifrSheetCard(title: "ACCOUNT EMAIL") {
                            VStack(spacing: 14) {
                                ZifrField(
                                    label: "EMAIL ADDRESS",
                                    placeholder: "name@example.com",
                                    text: $newEmail,
                                    keyboardType: .emailAddress,
                                    textContentType: .emailAddress
                                )
                                .textInputAutocapitalization(.never)

                                Button {
                                    Task { await saveEmail() }
                                } label: {
                                    HStack(spacing: 8) {
                                        if isLoading {
                                            MiloomLoadingIndicator()
                                        }
                                        Text(isLoading ? "Saving…" : "Save Changes")
                                            .font(.system(size: 14, weight: .bold))
                                    }
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 48)
                                }
                                .buttonStyle(MiloomPrimaryButtonStyle())
                                .disabled(!canSaveEmail)
                                .opacity(newEmail == userEmail || newEmail.isEmpty ? 0.5 : 1)

                                if let errorMessage {
                                    Text(errorMessage)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(Color.red.opacity(0.9))
                                        .multilineTextAlignment(.center)
                                        .padding(.horizontal, 8)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                    .padding(.bottom, 36)
                }
            }
            .navigationTitle("Edit Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color(hex: "#1C1C1E"), for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("Edit Profile")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(Color.miloomGold)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { duoAdminDetailClose?() ?? dismiss() }
                        .fontWeight(.semibold)
                        .foregroundStyle(.white)
                        .disabled(isLoading)
                }
            }
        }
    }

    @ViewBuilder
    private var profileImageContent: some View {
        if let selectedImage {
            selectedImage
                .resizable()
                .scaledToFill()
        } else if let user = authVM.currentUser,
                  case let .string(avatarURLString) = user.userMetadata["avatar_url"],
                  let avatarURL = URL(string: avatarURLString) {
            AsyncImage(url: avatarURL) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .scaledToFill()
                case .failure:
                    profilePhotoPlaceholder
                default:
                    ZStack {
                        Color.zifrTabBarFill.opacity(0.70)
                        MiloomLoadingIndicator()
                    }
                }
            }
        } else {
            profilePhotoPlaceholder
        }
    }

    private var profilePhotoPlaceholder: some View {
        ZStack {
            if duoLayout.usesV3Appearance { Color.white.opacity(0.14) }
            else { Color.zifrTabBarFill.opacity(0.70) }
            Image(systemName: "person.crop.circle.fill")
                .resizable()
                .scaledToFit()
                .frame(width: duoLayout.usesV3Appearance ? 33 : 82, height: duoLayout.usesV3Appearance ? 33 : 82)
                .foregroundStyle(.white.opacity(duoLayout.usesV3Appearance ? 0.83 : 0.18))
        }
    }
    private func saveEmail() async {
        guard !newEmail.isEmpty, newEmail != userEmail else { return }
        isLoading = true
        errorMessage = nil
        do {
            try await authVM.updateEmail(newEmail)
            userEmail = newEmail
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            duoAdminDetailClose?() ?? dismiss()
        } catch {
            errorMessage = error.localizedDescription
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
        isLoading = false
    }
    
    private func uploadPhoto(data: Data) async {
        isLoading = true
        errorMessage = nil
        do {
            try await authVM.uploadAvatar(imageData: data)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        } catch {
            errorMessage = error.localizedDescription
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
        isLoading = false
    }
}
