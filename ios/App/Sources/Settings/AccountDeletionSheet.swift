// TKL-965 (App Review 5.1.1(v)): Settings → Account → Delete Account. The confirmation
// says what is removed; deleting calls the studio's deletion endpoint, which revokes
// Apple's tokens first (nothing is deleted if that fails). An Apple user confirms with a
// fresh Sign in with Apple first, and each Retry asks Apple again (TKL-965). A failure shows inline with
// Retry; a 401 asks the person to sign in again. Never a blocking spinner: the button
// says "Deleting…" and the sheet can't be dismissed mid-call.
import SwiftUI
import DomainKit

struct AccountDeletionSheet: View {
    @Environment(AuthService.self) private var auth
    let onDeleted: @MainActor () -> Void

    private var phase: AccountDeletionPhase { auth.deletion.phase }

    var body: some View {
        VStack(alignment: .leading, spacing: ChapelSpace.l) {
            Text(AccountDeletionCopy.title)
                .font(.ccH2)
                .foregroundStyle(.ccInk)
                .accessibilityAddTraits(.isHeader)

            Text(AccountDeletionCopy.confirmation)
                .chapelReading()
                .foregroundStyle(.ccInk2)
                .fixedSize(horizontal: false, vertical: true)

            if let message = phase.failureMessage {
                Text(message)
                    .font(.ccUI(15))
                    .foregroundStyle(Color.ccDanger)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("settings.deleteError")
            }

            Button(buttonTitle) {
                Task { await auth.deleteAccount(onDeleted: onDeleted) }
            }
            .buttonStyle(ChapelPrimaryButtonStyle())
            .disabled(phase.isInFlight || phase == .failed(.signInAgain))
            .accessibilityIdentifier("settings.deleteConfirm")

            Button("Cancel") { auth.cancelDeletion() }
                .font(.ccUI(16.5, weight: .medium))
                .foregroundStyle(.ccInk2)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
                .buttonStyle(.plain)
                .disabled(phase.isInFlight)
                .accessibilityIdentifier("settings.deleteCancel")
        }
        .padding(.horizontal, 22)
        .padding(.top, ChapelSpace.xl)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(ChapelRadius.sheet)
        .presentationBackground(.ccSurface)
        .interactiveDismissDisabled(phase.isInFlight)
    }

    private var buttonTitle: String {
        switch phase {
        case .deleting: "Deleting…"
        case .confirmingWithApple: "Confirming with Apple…"
        case .failed(.message), .failed(.appleNotConfirmed): "Retry"
        default: AccountDeletionCopy.confirmButton
        }
    }
}
