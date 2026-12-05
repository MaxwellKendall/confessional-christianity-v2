// Settings, opened from Today's avatar (TKL-825), as in TKL-885's approved
// prototype (TKL-941): a sheet on surface with lists on paper. The account
// slot (sign in with an emailed code, TKL-928; its look is TKL-930's), the
// children (tap one to make them the active child, Edit to rename or remove
// them, TKL-1116, or add another), the
// reminders set on this iPhone, and About & Credits.
import SwiftUI
import SwiftData
import DomainKit

struct SettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AuthService.self) private var auth
    @Environment(SyncService.self) private var sync
    @Query private var observedChildren: [LocalChild]
    @Query private var observedTracks: [ChildCatechismTrack]
    @Query private var observedSettings: [ProgressSettings]
    @State private var showsAddChild = false
    @State private var editingChild: EditingChild?
    @State private var showsSignIn = false
    @State private var showsSignOutConfirm = false
    @State private var showsGuestMerge = false
    @State private var showsAbout = false
    @State private var showsReminders = false
    /// TKL-1254: "Signed in as …" once a sign-in finishes, so it never just stops loading. Stays while Settings is open.
    @State private var signInConfirmation: String?

    private var store: LocalProgressStore { sync.progressStore(in: modelContext) }

    var body: some View {
        let _ = observedChildren.map(\.updatedAt)
        let _ = observedTracks.map(\.updatedAt)
        let activeId = observedSettings.first?.activeChildId
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Settings")
                        .font(.ccDisplay(22, semibold: true))
                        .foregroundStyle(.ccInk)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.bottom, 6)
                    Text("On this iPhone")
                        .font(.ccUI(13))
                        .foregroundStyle(.ccInk3)
                        .padding(.bottom, 14)
                    if auth.isConfigured { account }
                    section("Children")
                    children(activeId: activeId)
                    section("Reminders")
                    reminders
                    section("About")
                    list {
                        Button { showsAbout = true } label: {
                            ChapelListRow(title: "About & Credits", detail: nil, trailing: .chevron)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, ChapelSpace.gutter)
                .padding(.top, ChapelSpace.xl)
                .padding(.bottom, 36)
            }
            .background(Color.ccSurface)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: $showsReminders) {
                ReminderSettingsView()
            }
            .navigationDestination(isPresented: $showsAbout) {
                AboutView(path: .constant(NavigationPath()))
                    .toolbar(.visible, for: .navigationBar)
            }
        }
        .tint(.ccInk)
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(ChapelRadius.sheet)
        .presentationBackground(.ccSurface)
        #if DEBUG
        .task { showsReminders = UserDefaults.standard.bool(forKey: "OpenReminders") }
        #endif
        .onAppear { sync.isSettingsPresenting = true }
        // TKL-1236: no `.refreshable` here; it took the sheet's pull-to-close for a refresh.
        // Opening Settings syncs instead, so the last-synced line is current.
        .task { await sync.refresh() }
        .onDisappear { sync.isSettingsPresenting = false }
        .sheet(isPresented: $showsAddChild) { AddChildView() }
        .sheet(item: $editingChild) { EditChildView(childId: $0.id) }
        #if DEBUG
        // Screenshot hook: `-EditChild Samuel` opens that child's Edit sheet.
        .task {
            guard let name = UserDefaults.standard.string(forKey: "EditChild"),
                  let child = store.todayChildren().first(where: { $0.name == name }) else { return }
            editingChild = EditingChild(id: child.id)
        }
        #endif
        .sheet(isPresented: $showsSignIn, onDismiss: {
            auth.cancelCode()
            if sync.pendingGuestMerge != nil {
                showsGuestMerge = true
            }
        }) { SignInSheet() }
        .sheet(isPresented: deletionSheetShown) {
            AccountDeletionSheet(onDeleted: { sync.signOutAndClearLocalData() })
        }
        .sheet(isPresented: $showsSignOutConfirm) {
            SignOutConfirmationSheet(
                googlePageNotice: auth.signOutOpensGooglePage ? SignOutCopy.googlePageNotice : nil,
                onConfirm: {
                    showsSignOutConfirm = false
                    confirmSignOut()
                },
                onCancel: { showsSignOutConfirm = false }
            )
        }
        .fullScreenCover(isPresented: $showsGuestMerge) {
            GuestDataMergeHostView(onDone: { showsGuestMerge = false })
        }
        .onChange(of: auth.phase) { old, new in
            if let user = SignInConfirmation.user(from: old, to: new) {
                let line = SignInConfirmation.message(for: user)
                withAnimation { signInConfirmation = line }
                AccessibilityNotification.Announcement(line).post()
            } else if !new.isSignedIn {
                signInConfirmation = nil
            }
        }
        #if DEBUG
        // TKL-1254: `-SignInStubVerifyDelay 1 -SignInStubApple <address|none>` signs in with a stubbed Apple account.
        .task {
            guard let stub = UserDefaults.standard.string(forKey: "SignInStubApple"), auth.phase == .guest else { return }
            try? await Task.sleep(for: .seconds(1))
            await auth.stubAppleSignIn(email: stub == "none" ? nil : stub)
        }
        #endif
        .onChange(of: sync.pendingGuestMerge, initial: true) { _, pending in
            if pending == nil {
                showsGuestMerge = false
            } else if !showsSignIn {
                showsGuestMerge = true
            }
        }
        #if DEBUG
        // Screenshot hook: `-OpenSignIn YES` opens the sheet with Settings.
        .onChange(of: auth.phase, initial: true) { _, phase in
            guard auth.isConfigured else { return }
            let defaults = UserDefaults.standard
            if phase == .guest && defaults.bool(forKey: "OpenSignIn") {
                showsSignIn = true
            }
            if phase.isSignedIn && defaults.bool(forKey: "OpenSignOutConfirm") {
                showsSignOutConfirm = true
            }
            // Once per launch (TKL-1252), so with `-OpenSignIn YES` and the sign-in driver it shows a sign-out
            // followed straight away by a second sign-in that stays signed in.
            if phase.isSignedIn && defaults.bool(forKey: "SettingsAutoSignOut") && !Self.autoSignedOut {
                Self.autoSignedOut = true
                confirmSignOut()
            }
            // TKL-965: `-OpenDeleteAccount YES` opens the deletion confirmation; add
            // `-DeleteAccountAutoConfirm YES` to delete (with `-DeleteAccountStub fail|unauthorized` to force an error).
            if phase.isSignedIn && defaults.bool(forKey: "OpenDeleteAccount") && auth.deletion.phase == .idle {
                auth.requestDeletion()
                if defaults.bool(forKey: "DeleteAccountAutoConfirm") {
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        await auth.deleteAccount(onDeleted: { sync.signOutAndClearLocalData() })
                    }
                }
            }
        }
        #endif
    }

    #if DEBUG
    @MainActor private static var autoSignedOut = false
    #endif

    // MARK: sections

    /// The account slot, in the prototype's place. Its look is TKL-930's.
    @ViewBuilder
    private var account: some View {
        if let user = auth.user {
            if let signInConfirmation {
                Label(signInConfirmation, systemImage: "checkmark.circle.fill")
                    .font(.ccUI(15))
                    .foregroundStyle(.ccChapel)
                    .padding(.bottom, ChapelSpace.s)
                    .transition(.opacity)
                    .accessibilityIdentifier("settings.signInConfirmation")
            }
            list {
                ChapelListRow(title: "Signed in", detail: user.accountLabel, trailing: .nothing) {
                    Text(String(user.accountLabel.prefix(1)).uppercased())
                }
                .accessibilityIdentifier("settings.accountEmail")
            }
            if sync.isConfigured {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Text(SyncService.lastSyncedLine(lastSyncedAt: sync.lastSyncedAt, now: context.date))
                        .font(.ccUI(13))
                        .foregroundStyle(.ccInk3)
                        .padding(.top, ChapelSpace.s)
                        .accessibilityIdentifier("settings.lastSynced")
                }
            }
            Button("Sign out") { showsSignOutConfirm = true }
                .buttonStyle(ChapelQuietButtonStyle())
                .padding(.top, ChapelSpace.m)
                .accessibilityIdentifier("settings.signOut")
                .task { await auth.refreshSignOutNotice() }
            // TKL-1258: the sign-out didn't happen; the app is still signed in.
            if let error = auth.signOutError {
                Text(error)
                    .font(.ccUI(14))
                    .foregroundStyle(Color.ccDanger)
                    .padding(.top, ChapelSpace.xs)
                    .accessibilityIdentifier("settings.signOutError")
            }
            // TKL-965 (App Review 5.1.1(v)).
            Button(AccountDeletionCopy.button) { auth.requestDeletion() }
                .font(.ccUI(15))
                .foregroundStyle(Color.ccDanger)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
                .buttonStyle(.plain)
                .accessibilityIdentifier("settings.deleteAccount")
        } else if auth.phase == .restoring {
            list {
                ChapelListRow(title: "Checking…", detail: nil, trailing: .nothing) { Text("•") }
            }
        } else {
            list {
                Button { showsSignIn = true } label: {
                    ChapelListRow(title: "Sign in to sync", detail: "Keep progress and notes if you lose this iPhone", trailing: .chevron) {
                        Text("•")
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("settings.signIn")
            }
        }
    }

    private func children(activeId: UUID?) -> some View {
        let children = store.todayChildren()
        return list {
            ForEach(children) { child in
                HStack(spacing: 0) {
                    Button {
                        try? store.selectChild(childId: child.id)
                    } label: {
                        ChapelListRow(
                            title: child.name,
                            detail: "\(child.programShortTitle) · Q. \(child.questionNumber)",
                            // With one child there is nothing to choose between.
                            trailing: children.count > 1 && child.id == activeId ? .selected : .nothing
                        ) {
                            Text(String(child.name.prefix(1)))
                        }
                        .detailLines(2) // "Catechism for Young Children · Q. 12" whole (TKL-1117)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(child.id == activeId ? .isSelected : [])
                    Button { editingChild = EditingChild(id: child.id) } label: {
                        Text("Edit")
                            .font(.ccUI(15))
                            .foregroundStyle(.ccInk2)
                            .padding(.horizontal, ChapelSpace.l)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Edit \(child.name)")
                    .accessibilityIdentifier("settings.editChild")
                }
                ChapelRowDivider()
            }
            Button { showsAddChild = true } label: {
                ChapelListRow(title: "Add a child", detail: nil, trailing: .nothing) { Text("+") }
            }
            .buttonStyle(.plain)
        }
    }

    /// The three reminders, each with its time or "Off" (TKL-1073); any row opens Reminders.
    private var reminders: some View {
        let scheduler = ReminderScheduler.shared
        let rows: [(String, String, ReminderSlot)] = [
            ("Today's card from Sunday", "Monday to Friday", .weekday),
            ("Preparing for the Lord's Day", "Saturday", .saturday),
            ("Catechism practice", "Every day", .catechism),
        ]
        return VStack(alignment: .leading, spacing: 0) {
            list {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    if index > 0 { ChapelRowDivider() }
                    let on = scheduler.settings[keyPath: row.2.keyPath] && !scheduler.isDenied
                    Button { showsReminders = true } label: {
                        ChapelListRow(title: row.0, detail: row.1,
                                      trailing: .valueChevron(on ? scheduler.settings[keyPath: row.2.timeKeyPath].label : "Off"))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("settings.reminder.\(index)")
                }
            }
            if scheduler.isDenied {
                Text("Notifications are off for this app in iOS Settings.")
                    .font(.ccUI(13))
                    .foregroundStyle(Color.ccDanger)
                    .padding(.top, ChapelSpace.s)
                    .padding(.horizontal, ChapelSpace.xs)
            }
        }
    }

    // MARK: pieces

    private func section(_ title: String) -> some View {
        Text(title)
            .chapelCaps()
            .padding(.top, ChapelSpace.xl)
            .padding(.bottom, ChapelSpace.s)
            .accessibilityAddTraits(.isHeader)
    }

    /// A list card on paper, as lists sit inside a sheet.
    private func list<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }.chapelCard(fill: .ccPaper)
    }

    /// The deletion confirmation shows from the request until it is cancelled or the account is gone.
    private var deletionSheetShown: Binding<Bool> {
        Binding(
            get: {
                switch auth.deletion.phase {
                case .confirming, .confirmingWithApple, .deleting, .failed: true
                case .idle, .done: false
                }
            },
            set: { shown in if !shown { auth.cancelDeletion() } }
        )
    }

    private func confirmSignOut() {
        // The session goes first, then local data, and only if the session really went (TKL-1258): a
        // sign-out Amplify refused keeps the app signed in with its data, and Settings says so, instead of
        // showing a guest that the next launch restores as signed in. For an email-code, Apple or private
        // Google session the sign-out is a token revoke, which counts as done offline too.
        Task {
            await auth.signOut(clearingLocalData: { sync.signOutAndClearLocalData() })
        }
    }
}

/// Which child's Edit sheet is open.
struct EditingChild: Identifiable {
    let id: UUID
}

/// The Add a child sheet, as in TKL-885's prototype (TKL-941): Chapel title,
/// one filled field, one chapel button and errors inline under the field.
/// Adding is a local write, so there is nothing to wait on and no spinner.
/// A session started with no child shows it too (TKL-1116), with its own
/// subtitle and that session's catechism, and `onAdded` hears the new child.
/// It offers the catechism (every program, the Shorter Catechism first) and
/// the starting question (TKL-1117); the subtitle follows the choice.
struct AddChildView: View {
    var subtitle: String?
    /// The catechism chosen to begin with; a session passes its own.
    var programSlug = ChildCatechism.defaultChoice.slug
    /// A session asks only for a name: it already knows its catechism.
    var offersCatechism = true
    var onAdded: ((UUID) -> Void)?
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(SyncService.self) private var sync
    @Query private var children: [LocalChild]
    @State private var name = ""
    @State private var submitted = false
    @State private var chosenSlug: String?
    @State private var startingQuestion = 1

    private var program: ProgramDefinition {
        getProgram(chosenSlug ?? programSlug) ?? ChildCatechism.defaultChoice
    }

    private var check: ChildName.Check {
        ChildName.validate(name, existing: children.map(\.name))
    }

    var body: some View {
        let program = self.program
        ChildNameSheet(
            title: "Add a child",
            subtitle: subtitle ?? ChildCatechism.addSubtitle(program, startingQuestion: startingQuestion),
            action: "Add",
            name: $name, check: check, submitted: submitted, onSubmit: add,
            focusesName: !offersCatechism
        ) {
            EmptyView()
        } options: {
            if offersCatechism {
                CatechismChoiceList(selection: Binding(get: { program.slug }, set: { chosenSlug = $0 }))
                StartingQuestionRow(question: $startingQuestion, total: program.totalQuestions)
            }
        }
        .onChange(of: program.slug) {
            startingQuestion = ChildCatechism.clampedStart(startingQuestion, in: program)
        }
        #if DEBUG
        .onAppear {
            let defaults = UserDefaults.standard
            // Screenshot hook: `-AddChildName Ruth` pre-fills the field and
            // shows any error as if Add had been tapped.
            if let preset = defaults.string(forKey: "AddChildName") { name = preset; submitted = true }
            // Screenshot hooks: `-AddChildCatechism CfYC -AddChildStart 12`.
            if let id = defaults.string(forKey: "AddChildCatechism"), let chosen = programForContentId(id) {
                chosenSlug = chosen.slug
            }
            if defaults.integer(forKey: "AddChildStart") > 0 { startingQuestion = defaults.integer(forKey: "AddChildStart") }
        }
        #endif
        .presentationDetents(offersCatechism ? [.large] : [.height(300)])
    }

    private func add() {
        submitted = true
        guard case .valid(let trimmed) = check else { return }
        let store = sync.progressStore(in: modelContext)
        let program = self.program
        guard let child = try? store.addChild(
            name: trimmed, catechismId: program.contentId.rawValue,
            startingQuestion: ChildCatechism.clampedStart(startingQuestion, in: program)
        ) else { return }
        // The newest child becomes the one Today and the Catechism tab show.
        try? store.selectChild(childId: child.id)
        ReminderScheduler.shared.refresh(in: modelContext)
        onAdded?(child.id)
        dismiss()
    }
}

/// Edit a child (TKL-1116): rename them with Add a child's rules, change their
/// catechism (TKL-1117: each catechism keeps its own place, so switching back
/// resumes), or remove them and their catechism progress after a confirmation
/// that names them.
struct EditChildView: View {
    let childId: UUID
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(SyncService.self) private var sync
    @Query private var children: [LocalChild]
    @State private var name = ""
    @State private var submitted = false
    @State private var confirmsRemoval = false
    @State private var programSlug = ChildCatechism.defaultChoice.slug
    @State private var savedProgramSlug = ChildCatechism.defaultChoice.slug

    private var current: LocalChild? { children.first { $0.id == childId } }

    private var check: ChildName.Check {
        ChildName.validateRename(name, childId: childId, children: children.map { ($0.id, $0.name) })
    }

    var body: some View {
        let currentName = current?.name ?? ""
        let removal = ChildName.removal(
            name: currentName,
            signedIn: sync.progressStore(in: modelContext).removesChildrenFromThisPhoneOnly
        )
        ChildNameSheet(
            title: "Edit \(currentName)",
            subtitle: "Only a first name, kept on this iPhone. Each catechism keeps its own place.",
            action: "Save",
            name: $name, check: check, submitted: submitted, onSubmit: save, focusesName: false
        ) {
            Button(removal.confirm) { confirmsRemoval = true }
                .font(.ccUI(15))
                .foregroundStyle(.ccDanger)
                .frame(maxWidth: .infinity, minHeight: 44)
                .buttonStyle(.plain)
                .accessibilityIdentifier("editChild.remove")
        } options: {
            CatechismChoiceList(selection: $programSlug, progress: progressLines())
        }
        .onAppear {
            name = currentName
            let store = sync.progressStore(in: modelContext)
            if let slug = store.todayChildren().first(where: { $0.id == childId })?.programSlug {
                programSlug = slug
                savedProgramSlug = slug
            }
            #if DEBUG
            // Screenshot hook: `-EditChildCatechism CfYC` picks that catechism.
            if let id = UserDefaults.standard.string(forKey: "EditChildCatechism"), let chosen = programForContentId(id) {
                programSlug = chosen.slug
            }
            // Screenshot hook: `-EditChildConfirmRemove YES` opens the confirmation.
            confirmsRemoval = UserDefaults.standard.bool(forKey: "EditChildConfirmRemove")
            #endif
        }
        .alert(removal.title, isPresented: $confirmsRemoval) {
            Button(removal.confirm, role: .destructive, action: remove)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(removal.message)
        }
        .presentationDetents([.large])
    }

    /// "Q. 12" for each catechism this child has a place in.
    private func progressLines() -> [String: String] {
        let store = sync.progressStore(in: modelContext)
        return Dictionary(uniqueKeysWithValues: ChildCatechism.choices.compactMap { program in
            store.place(childId: childId, catechismId: program.contentId.rawValue).map { (program.slug, $0) }
        })
    }

    private func save() {
        submitted = true
        guard case .valid(let trimmed) = check else { return }
        let store = sync.progressStore(in: modelContext)
        if trimmed != current?.name {
            try? store.renameChild(childId: childId, name: trimmed)
        }
        if programSlug != savedProgramSlug, let program = getProgram(programSlug) {
            store.switchCatechism(childId: childId, catechismId: program.contentId.rawValue)
            ReminderScheduler.shared.refresh(in: modelContext)
        }
        dismiss()
    }

    private func remove() {
        try? sync.progressStore(in: modelContext).deleteChild(childId: childId)
        dismiss()
    }
}

/// The shared look of Add a child and Edit: title, subtitle, one filled field
/// with errors inline under it, one chapel button, and anything below it.
private struct ChildNameSheet<Footer: View, Options: View>: View {
    let title: String
    let subtitle: String
    let action: String
    @Binding var name: String
    let check: ChildName.Check
    let submitted: Bool
    let onSubmit: () -> Void
    @ViewBuilder var footer: () -> Footer
    @ViewBuilder var options: () -> Options
    /// The keyboard would cover a sheet's options, so only a bare name sheet opens on it.
    var focusesName = true
    @FocusState private var focused: Bool

    init(
        title: String, subtitle: String, action: String, name: Binding<String>, check: ChildName.Check,
        submitted: Bool, onSubmit: @escaping () -> Void, focusesName: Bool = true,
        @ViewBuilder footer: @escaping () -> Footer = { EmptyView() },
        @ViewBuilder options: @escaping () -> Options = { EmptyView() }
    ) {
        self.title = title
        self.subtitle = subtitle
        self.action = action
        self._name = name
        self.check = check
        self.submitted = submitted
        self.onSubmit = onSubmit
        self.footer = footer
        self.options = options
        self.focusesName = focusesName
    }

    private var error: String? {
        if submitted, check == .empty { return "Type a first name." }
        return check.message
    }

    var body: some View {
        ScrollView {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.ccDisplay(22, semibold: true))
                .foregroundStyle(.ccInk)
                .padding(.bottom, 6)
            Text(subtitle)
                .font(.ccUI(13))
                .foregroundStyle(.ccInk2)
                .padding(.bottom, 14)
            VStack(alignment: .leading, spacing: ChapelSpace.m) {
                TextField("First name", text: $name)
                    .font(.ccUI(17))
                    .foregroundStyle(.ccInk)
                    .textContentType(.givenName)
                    .submitLabel(.done)
                    .focused($focused)
                    .onSubmit(onSubmit)
                    .padding(.horizontal, 14)
                    .frame(height: ChapelSize.buttonHeight)
                    .background(.ccFill, in: RoundedRectangle(cornerRadius: ChapelRadius.control))
                    .overlay {
                        if error != nil {
                            RoundedRectangle(cornerRadius: ChapelRadius.control)
                                .strokeBorder(.ccDanger, lineWidth: 1)
                        }
                    }
                    .accessibilityHint(error ?? "")
                if let error {
                    Text(error)
                        .font(.ccUI(13))
                        .foregroundStyle(.ccDanger)
                        .accessibilityAddTraits(.updatesFrequently)
                }
                options()
                Button(action, action: onSubmit)
                    .buttonStyle(ChapelPrimaryButtonStyle())
                footer()
            }
        }
        .padding(.horizontal, ChapelSpace.gutter)
        .padding(.top, ChapelSpace.xl)
        .padding(.bottom, ChapelSpace.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollBounceBehavior(.basedOnSize)
        .onAppear { focused = focusesName }
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(ChapelRadius.sheet)
        .presentationBackground(.ccSurface)
    }
}

/// The catechism a child learns (TKL-1117): every program as a row, the
/// chosen one ticked. `progress` adds where the child is in each one they
/// have started ("Q. 12"), so switching shows it keeps their place.
private struct CatechismChoiceList: View {
    @Binding var selection: String
    var progress: [String: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: ChapelSpace.s) {
            Text("Catechism")
                .chapelCaps()
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(Array(ChildCatechism.choices.enumerated()), id: \.element.slug) { index, program in
                    if index > 0 { ChapelRowDivider() }
                    let chosen = program.slug == selection
                    Button { selection = program.slug } label: {
                        ChapelListRow(
                            title: program.title,
                            detail: [progress[program.slug], ChildCatechism.choiceDetail(program)]
                                .compactMap { $0 }.joined(separator: " · "),
                            trailing: chosen ? .selected : .nothing
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                    .accessibilityIdentifier("childCatechism.\(program.contentId.rawValue)")
                }
            }
            .chapelCard(fill: .ccPaper)
        }
        .padding(.top, ChapelSpace.s)
    }
}

/// "Start at Q. 1" with a stepper (hold to move quickly).
private struct StartingQuestionRow: View {
    @Binding var question: Int
    let total: Int

    var body: some View {
        Stepper(value: $question, in: 1...max(total, 1)) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Start at Q. \(question)")
                    .font(.ccUI())
                    .foregroundStyle(.ccInk)
                Text("Of \(total)")
                    .font(.ccUI(13))
                    .foregroundStyle(.ccInk2)
            }
        }
        .padding(.horizontal, ChapelSpace.l)
        .padding(.vertical, ChapelSpace.m)
        .chapelCard(fill: .ccPaper)
        .padding(.bottom, ChapelSpace.s)
        .accessibilityIdentifier("childCatechism.start")
    }
}
