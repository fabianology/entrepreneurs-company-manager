import SwiftUI
import AuthenticationServices
import LocalAuthentication

struct LoginView: View {
    @Bindable var authViewModel: AuthViewModel
    @Environment(MiloomDuoLayoutState.self) private var duoLayout
    
    @State private var email = ""
    @State private var password = ""
    @State private var isSignUp = false
    @State private var isPasswordRevealed = false
    @State private var showForgotPassword = false
    
    private var usesCompactLoginLayout: Bool {
        duoLayout.isDuoDevice && (!duoLayout.isExpanded || duoLayout.usesExpandedLandscape)
    }

    var body: some View {
        Group {
            if duoLayout.usesV3Appearance { phoneLogin } else { legacyLogin }
        }
        .sheet(isPresented: $showForgotPassword) {
            ForgotPasswordSheet(authViewModel: authViewModel, initialEmail: email)
        }
        .onAppear {
            authViewModel.checkBiometrics()
            // Auto trigger biometrics if cached session exists and biometrics are enabled
            if authViewModel.hasCachedSession && authViewModel.isBiometricEnabled && authViewModel.isBiometricsAvailable {
                Task {
                    try? await Task.sleep(for: .milliseconds(500))
                    await authViewModel.authenticateWithBiometrics()
                }
            }
        }
        .onChange(of: authViewModel.hasCachedSession) { _, hasSession in
            if hasSession && authViewModel.isBiometricEnabled && authViewModel.isBiometricsAvailable {
                Task {
                    try? await Task.sleep(for: .milliseconds(500))
                    await authViewModel.authenticateWithBiometrics()
                }
            }
        }
    }

    private var legacyLogin: some View {
        ZStack {
            // MARK: - Premium Animated Background
            AnimatedHeaderBackground()
                .ignoresSafeArea()
                .onTapGesture {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
            
            VStack(spacing: 0) {
                Spacer(minLength: usesCompactLoginLayout ? 0 : nil)
                
                // MARK: - Logo & Brand
                VStack(spacing: usesCompactLoginLayout ? 14 : 20) {
                    Image("login_logo")
                        .resizable()
                        .scaledToFit()
                        .frame(height: 72)
                    
                    VStack(spacing: 8) {
                        Text("MILOOM")
                            .font(.system(size: 32, weight: .bold))
                            .tracking(8)
                            .foregroundStyle(Color.white)
                        
                        if !duoLayout.isDuoDevice || duoLayout.isExpanded {
                            Text("Your entrepreneurial command center.")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(Color(hex: "#A2A2A2"))
                        }
                    }
                }
                
                Spacer(minLength: usesCompactLoginLayout ? 10 : nil)
                
                // MARK: - Auth Actions
                VStack(spacing: usesCompactLoginLayout ? 10 : 16) {
                    if let error = authViewModel.authError {
                        Text(error)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.red)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 40)
                    }
                    
                    if authViewModel.isLoading {
                        MiloomLoadingIndicator()
                            .padding()
                    } else {
                        // Email & Password Fields
                        VStack(spacing: 12) {
                            // Email Field
                            TextField("Email Address", text: $email)
                                .keyboardType(.emailAddress)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .font(.system(size: 14, weight: .regular))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 16)
                                .frame(height: 52)
                                .background(Color(hex: "#1C1C1E").opacity(0.6))
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14)
                                        .stroke(Color.white.opacity(0.08), lineWidth: 1)
                                )
                            
                            // Password Field with Eye Toggle
                            HStack {
                                Group {
                                    if isPasswordRevealed {
                                        TextField("Password", text: $password)
                                    } else {
                                        SecureField("Password", text: $password)
                                    }
                                }
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .font(.system(size: 14, weight: .regular))
                                .foregroundStyle(.white)
                                
                                Button {
                                    isPasswordRevealed.toggle()
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                } label: {
                                    Image(systemName: isPasswordRevealed ? "eye.slash.fill" : "eye.fill")
                                        .font(.system(size: 14))
                                        .foregroundStyle(Color.white.opacity(0.4))
                                }
                            }
                            .padding(.horizontal, 16)
                            .frame(height: 52)
                            .background(Color(hex: "#1C1C1E").opacity(0.6))
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14)
                                        .stroke(Color.white.opacity(0.08), lineWidth: 1)
                            )
                        }
                        .padding(.horizontal, 32)
                        
                        // Forgot Password Link
                        if !isSignUp {
                            HStack {
                                Spacer()
                                Button {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    showForgotPassword = true
                                } label: {
                                    Text("Forgot Password?")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(Color(hex: "#A2A2A2"))
                                }
                                .padding(.trailing, 4)
                            }
                            .padding(.horizontal, 32)
                            .padding(.top, 2)
                        }
                        
                        // Main Actions (Sign In + Biometrics)
                        HStack(spacing: 12) {
                            Button {
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                Task {
                                    if isSignUp {
                                        await authViewModel.signUpWithEmail(email: email, password: password)
                                    } else {
                                        await authViewModel.signInWithEmail(email: email, password: password)
                                    }
                                }
                            } label: {
                                Text(isSignUp ? "Create Account" : "Sign In")
                                    .font(.system(size: 15, weight: .heavy))
                                    .tracking(1)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 52)
                            }
                            .buttonStyle(MiloomPrimaryButtonStyle())
                            .disabled(email.isEmpty || password.isEmpty)
                            .opacity(email.isEmpty || password.isEmpty ? 0.6 : 1.0)
                            
                            // Native Biometric Unlock Button
                            if !isSignUp && authViewModel.isBiometricsAvailable && authViewModel.isBiometricEnabled {
                                Button {
                                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                    Task {
                                        await authViewModel.authenticateWithBiometrics()
                                    }
                                } label: {
                                    Image(systemName: biometricIconName)
                                        .font(.system(size: 20, weight: .bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 52, height: 52)
                                        .background(Color(hex: "#171717"))
                                        .clipShape(RoundedRectangle(cornerRadius: 14))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 14)
                                                .stroke(Color.white.opacity(0.08), lineWidth: 1)
                                        )
                                }
                            }
                        }
                        .padding(.horizontal, 32)
                        .padding(.top, usesCompactLoginLayout ? 4 : 8)
                        
                        // Toggle Sign In / Sign Up
                        Button {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { isSignUp.toggle() }
                        } label: {
                            Text(isSignUp ? "Already have an account? Sign In" : "Don't have an account? Sign Up")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.white)
                        }
                        .padding(.top, 4)
                        
                        // OR Divider
                        HStack {
                            Rectangle().fill(Color(hex: "#333333")).frame(height: 1)
                            Text("OR")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(Color(hex: "#A2A2A2"))
                            Rectangle().fill(Color(hex: "#333333")).frame(height: 1)
                        }
                        .padding(.horizontal, 40)
                        .padding(.vertical, usesCompactLoginLayout ? 6 : 12)
                        
                        // Social Auth
                        VStack(spacing: 12) {
                            // Apple Sign In
                            Button {
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                authViewModel.startSignInWithAppleFlow()
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "applelogo")
                                        .font(.system(size: 18))
                                    Text("Continue with Apple")
                                        .font(.system(size: 15, weight: .bold))
                                }
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 52)
                                .background(Color(hex: "#171717"))
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.08), lineWidth: 1)
                                )
                            }
                            
                            // Google Sign In
                            Button {
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                authViewModel.startSignInWithGoogleFlow()
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "g.circle.fill")
                                        .font(.system(size: 18))
                                    Text("Continue with Google")
                                        .font(.system(size: 15, weight: .bold))
                                }
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 52)
                                .background(Color(hex: "#171717"))
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.08), lineWidth: 1)
                                )
                            }
                        }
                        .padding(.horizontal, 32)
                    }
                    
                    // Legal links
                    VStack(spacing: 4) {
                        if !usesCompactLoginLayout {
                            Text("By continuing, your data is securely synced to your personal account.")
                                .font(.system(size: 11, weight: .regular))
                                .foregroundStyle(Color(hex: "#A2A2A2"))
                                .multilineTextAlignment(.center)
                        }
                        
                        HStack(spacing: 8) {
                            Link(destination: URL(string: "https://miloom.co/terms")!) {
                                Text("Terms of Service")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.white)
                            }
                            
                            Text("•")
                                .font(.system(size: 11))
                                .foregroundStyle(Color(hex: "#666666"))
                            
                            Link(destination: URL(string: "https://miloom.co/privacy")!) {
                                Text("Privacy Policy")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.white)
                            }
                        }
                    }
                    .padding(.horizontal, 40)
                    .padding(.top, usesCompactLoginLayout ? 8 : 16)
                }
                .padding(.bottom, usesCompactLoginLayout ? 20 : 40)
            }
            .padding(.top, usesCompactLoginLayout ? 20 : 0)
        }
    }

    // MARK: - Biometric Icon Helper
    private var biometricIconName: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .none:
            return "lock.shield"
        case .faceID:
            return "faceid"
        case .touchID:
            return "touchid"
        case .opticID:
            return "opticid"
        @unknown default:
            return "lock.shield"
        }
    }
}

private extension LoginView {
    var phoneLogin: some View {
        ScrollView {
            VStack(spacing: 18) {
                VStack(spacing: 12) {
                    if isSignUp && !duoLayout.isDuoDevice {
                        HStack(spacing: 12) {
                            brandMark(height: 36)
                            wordmark(size: 27, tracking: 6)
                        }
                    } else {
                        brandMark(height: 60)
                        wordmark(size: 32, tracking: 8)
                    }
                    Text("Your entrepreneurial command center.")
                        .font(.subheadline).foregroundStyle(PhoneBentoStyle.secondaryInk)
                }
                .padding(.top, usesCompactLoginLayout ? 16 : 32)
                .padding(.bottom, usesCompactLoginLayout ? 12 : 30)

                providers
                authDivider("or use email")

                VStack(spacing: 12) {
                    PhoneAuthEmailField(email: $email)
                    PhoneReviewField {
                        HStack {
                            Group {
                                if isPasswordRevealed { TextField("Password", text: $password) }
                                else { SecureField("Password", text: $password) }
                            }
                            .textContentType(isSignUp ? .newPassword : .password)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            Button {
                                isPasswordRevealed.toggle()
                            } label: {
                                Image(systemName: isPasswordRevealed ? "eye.slash" : "eye")
                                    .frame(minWidth: 44, minHeight: 44)
                            }
                            .accessibilityLabel(isPasswordRevealed ? "Hide password" : "Show password")
                        }.frame(minHeight: 50)
                    }
                    signInOnly {
                        Button("Forgot password?") {
                            authViewModel.authError = nil
                            showForgotPassword = true
                        }
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    HStack(spacing: 12) {
                        Button {
                            let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
                            Task {
                                if isSignUp {
                                    await authViewModel.signUpWithEmail(email: address, password: password)
                                } else {
                                    await authViewModel.signInWithEmail(email: address, password: password)
                                }
                            }
                        } label: {
                            Text(isSignUp ? "Create account" : "Sign in")
                        }
                        .buttonStyle(PhoneAuthActionStyle())
                        .disabled(!PhoneAuthEmailField.isValid(email) || password.isEmpty)
                        if authViewModel.isBiometricsAvailable && authViewModel.isBiometricEnabled {
                            signInOnly {
                                Button {
                                    Task { await authViewModel.authenticateWithBiometrics() }
                                } label: {
                                    Image(systemName: biometricIconName)
                                        .frame(width: 50, height: 50)
                                        .background(PhoneBentoStyle.financialTile, in: RoundedRectangle(cornerRadius: 13))
                                }
                                .accessibilityLabel("Unlock with biometrics")
                            }
                        }
                    }
                }
                if authViewModel.isLoading { MiloomLoadingIndicator() }
                if let message = authViewModel.authError, !showForgotPassword {
                    Text(message).font(.footnote).multilineTextAlignment(.center)
                }
                Button(isSignUp ? "Already have an account? Sign in" : "Don’t have an account? Sign up") {
                    authViewModel.authError = nil
                    isPasswordRevealed = false
                    isSignUp.toggle()
                }
                .font(.subheadline.weight(.medium))

                HStack(spacing: 12) {
                    Link("Terms of Service", destination: URL(string: "https://miloom.co/terms")!)
                    Text("·").accessibilityHidden(true)
                    Link("Privacy Policy", destination: URL(string: "https://miloom.co/privacy")!)
                }
                .font(.footnote).foregroundStyle(PhoneBentoStyle.secondaryInk)
            }
            .disabled(authViewModel.isLoading)
            .frame(maxWidth: duoLayout.isDuoDevice ? 440 : .infinity)
            .padding(.horizontal, PhoneCommandCenterContentWidth.sideInset)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollIndicators(.hidden)
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .background { PhoneReportLightLeak().ignoresSafeArea() }
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    func signInOnly<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        if !isSignUp {
            content()
        } else if duoLayout.isDuoDevice {
            // Reserve the sign-in control’s size when switching modes on Duo.
            content().hidden().accessibilityHidden(true)
        }
    }

    func brandMark(height: CGFloat) -> some View {
        Image("login_logo").resizable().scaledToFit().frame(height: height).accessibilityHidden(true)
    }

    func wordmark(size: CGFloat, tracking: CGFloat) -> some View {
        Text("MILOOM").font(.system(size: size, weight: .bold)).tracking(tracking)
    }

    func authDivider(_ title: String) -> some View {
        HStack(spacing: 12) {
            Rectangle().fill(.white.opacity(0.15)).frame(height: 1)
            Text(title).font(.footnote).foregroundStyle(PhoneBentoStyle.secondaryInk)
            Rectangle().fill(.white.opacity(0.15)).frame(height: 1)
        }
    }

    var providers: some View {
        VStack(spacing: 18) {
            provider("Apple", icon: Image(systemName: "applelogo"), action: authViewModel.startSignInWithAppleFlow)
            provider("Google", icon: Image(systemName: "g.circle.fill"), action: authViewModel.startSignInWithGoogleFlow)
        }
    }

    func provider(_ name: String, icon: Image, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text("Continue with " + name)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 42)
                .frame(maxWidth: .infinity, minHeight: 48)
                .overlay(alignment: .leading) {
                    icon.resizable().scaledToFit().frame(width: 20, height: 20).padding(.leading, 16)
                }
                .foregroundStyle(PhoneBentoStyle.financialTile)
                .background(Color(hex: "#E8E8E8"), in: RoundedRectangle(cornerRadius: 13))
        }
        .accessibilityLabel("Continue with " + name)
    }
}

struct PhoneAuthEmailField: View {
    @Binding var email: String

    static func isValid(_ email: String) -> Bool {
        let parts = email.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "@", omittingEmptySubsequences: false)
        return parts.count == 2 && parts.allSatisfy { !$0.isEmpty && !$0.contains(where: { $0.isWhitespace }) }
    }

    var body: some View {
        PhoneReviewField {
            TextField("Email address", text: $email)
                .textContentType(.emailAddress).keyboardType(.emailAddress)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .frame(minHeight: 50)
        }
    }
}

struct PhoneAuthActionStyle: ButtonStyle {
    var color = Color(hex: "#166A4E")
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.subheadline.weight(.semibold))
            .foregroundStyle(enabled ? .white : Color(hex: "#A2AAAA"))
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(enabled ? color : Color(hex: "#202829"), in: RoundedRectangle(cornerRadius: 13))
            .opacity(configuration.isPressed ? 0.78 : 1)
    }
}
