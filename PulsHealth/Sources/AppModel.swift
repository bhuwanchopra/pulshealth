import Foundation
import Observation
import PulsHealthSync

/// The HealthKit work Apply requests: the engine in the app.
/// A seam so the hosted tests can walk onboarding and Apply without iOS's
/// sheets, observer delivery or data queries reaching the test host.
protocol HealthAccessRequesting: Sendable {
    func authorizationNeeded(for identifiers: [String]) async -> Bool
    func requestAuthorization(for identifiers: [String]) async throws -> HealthAccessRequestOutcome
    func startObserving() async
    func refreshReadableHistory(force: Bool) async -> [String: Date]
    func syncTypes(_ identifiers: [String], reason: SyncReason) async
    func syncAggregate(configID: UUID, reason: SyncReason) async
    func syncActivitySummary(reason: SyncReason) async
}

protocol ServerCapabilitiesReading: Sendable {
    func serverCapabilities() async throws -> ServerCapabilities
}

extension HealthSyncEngine: HealthAccessRequesting, ServerCapabilitiesReading {}

@MainActor
@Observable
final class AppModel {
    let engine: HealthSyncEngine
    let scheduler: BackgroundSyncScheduler
    /// Where the durable launch flags live (`onboardingCompleted`,
    /// `authorizationRequested`, …): `.standard` in the app.
    @ObservationIgnored private let defaults: UserDefaults
    /// HealthKit's permission state and sheets: the engine in the app.
    @ObservationIgnored private let healthAccess: any HealthAccessRequesting
    @ObservationIgnored private let capabilitiesReader: any ServerCapabilitiesReading
    /// The Export tab: the server-less way out. A model of its own so a run
    /// outlives the screen that started it (`ExportModel`).
    let subscriptions: SubscriptionStore
    /// Add Database stages a new destination on Sync; only Apply saves it.
    var initialSyncReviewRequested = UUID()
    var isSettingUpInitialSync = false
    var showsPro = false
    var proContext: ProContext = .plan
    let export = ExportModel()
    let dataRequests = DataRequestModel()
    let sharing = SharingModel()
    /// Shared on-device review timing, independent of sync and export state.
    let reviews: ReviewRequests
    /// The Explore tab: what HealthKit holds per type, and the analyses
    /// in flight to find out (`ExploreModel`). Read-only over HealthKit.
    let explore: ExploreModel

    private(set) var statuses: [TypeSyncStatus] = []
    /// Per-aggregate-config sync progress, keyed by config ID.
    private(set) var aggregateStates: [UUID: AggregateSyncState] = [:]
    private(set) var events: [SyncEvent] = []
    /// The `start()` task, so callers that need a loaded `config` (the first
    /// foreground `syncNow`) can await it instead of racing the launch.
    @ObservationIgnored private var startTask: Task<Void, Never>?
    /// Durable per-wake telemetry for the Background Activity screen. Refreshed
    /// from the engine's WakeLog whenever a wake finishes (engine `changes()`).
    private(set) var wakeRecords: [WakeRecord] = []
    /// Durable evidence that a BGProcessing request was submitted/pending versus
    /// the separate fact of whether iOS ever launched it.
    private(set) var backgroundScheduleStatus = BackgroundTaskScheduleStatus()
    private(set) var isSyncingAll = false
    /// True from the moment the iOS 26 continued-processing backfill is
    /// submitted until it shows up: its first type starts backfilling, or its
    /// wake ends (completed, expired, skipped while locked), or it never ran at
    /// all (`continuedBackfillLaunchTimeout`). The task runs outside this model,
    /// and until its sweep claims anything nothing else said a backfill was
    /// coming — so Sync Now or a second Start Initial Backfill could run
    /// alongside it. Part of `backfillActive`, which gates both.
    private(set) var continuedBackfillPending = false
    /// When the pending continued backfill was submitted: its wake record
    /// starts after this.
    @ObservationIgnored private var continuedBackfillSubmittedAt: Date?
    /// Server-side aggregates from GET /v1/stats, keyed by type identifier.
    private(set) var serverStats: [String: TypeServerStats] = [:]
    private(set) var serverStatsError: String?
    private(set) var reconciling: Set<String> = []
    /// What the configured server advertised on its last successful
    /// `GET /v1/capabilities` — in memory only, refreshed after applying a
    /// configuration and on every foreground while a server is configured.
    /// Nil means unknown (never fetched, or the server has no such endpoint),
    /// and unknown hides the feature-gated UI: reconciliation needs `digest`
    /// + `uuids`, the per-type server rows need `stats`.
    private(set) var serverCapabilities: ServerCapabilities?
    /// The last Test Connection this session and the URL it ran against, so
    /// the Connections tab can say what is known about the applied server without
    /// testing again. Not persisted: a fresh launch knows nothing.
    private(set) var lastConnectionTest: ConnectionTestRecord?
    /// The live editing draft bound by the Raw Samples and Aggregates pickers,
    /// the Database screen and Settings.
    var config = SyncConfiguration()
    /// Snapshot of what's actually been pushed to the engine. The Connections tab's
    /// pickers edit `config` freely; changes only reach the engine (and start
    /// backfilling) when `applyChanges()` advances this to match.
    private(set) var appliedConfig = SyncConfiguration()
    private(set) var savedDestinations: [SavedSyncDestination] = []
    private(set) var activeDestinationID: UUID?
    /// Serializes connection edits across actor suspension points and repeated taps.
    private(set) var isUpdatingConnection = false
    @ObservationIgnored private var connectionGeneration = 0
    /// Includes the complete capabilities → optional probe chain. Changing
    /// destinations waits until none can issue another request to its old URL.
    private(set) var activeConnectionTests = 0
    var authorizationRequested = false
    /// True while some catalog type's read authorization is still undetermined —
    /// queries against those types fail until the user grants access.
    var needsAuthorization = false
    /// Set when iOS refused to show the permission sheet for some enabled types
    /// (e.g. the iOS 26.5 blood-pressure regression, FB22735935): the request
    /// "succeeds" but the types never appear in the sheet and stay undetermined.
    /// Cleared when a later request actually determines them.
    var authorizationHint: String?
    /// iOS 27 limited history access: the applied types HealthKit lets the
    /// app read only from a date on, by identifier, as of the last look
    /// (`refreshReadableHistory`). Empty when nothing is limited, and always
    /// before iOS 27. Drives the Connections tab's notice.
    private(set) var readableHistory: [String: Date] = [:]

    /// Every enabled type has completed at least one sync and not one of them
    /// returned a single sample.
    ///
    /// This exists because HealthKit never reports a read *denial*. Once the
    /// permission sheet has been shown, `statusForAuthorizationRequest` answers
    /// `.unnecessary` whether the user allowed everything or denied everything,
    /// and a denied read returns an empty result set rather than an error — so
    /// `needsAuthorization` goes false, no type is ever marked `.failed`, and
    /// the app happily reports success while uploading nothing, forever. The
    /// only signal left is the outcome, which is what this reads.
    ///
    /// It is a heuristic, not a verdict: a phone with no recorded health data
    /// looks identical. The copy it drives says so rather than accusing.
    var readsLookBlocked: Bool {
        let observed = statuses.filter { !HealthTypeCatalog.isActivitySummary($0.id) }
        guard !observed.isEmpty else { return false }
        // Only judge once every type has actually run — mid-backfill counts are
        // legitimately zero.
        guard observed.allSatisfy({ $0.state.lastSyncAt != nil }) else { return false }
        return observed.allSatisfy { $0.state.totalSamplesExported == 0 }
    }
    var lastErrorMessage: String?
    /// True when this process opened `sync-state.json` read-only
    /// (`SyncStateStore.isReadOnly`): it existed but could not be read, which
    /// happens when iOS prewarms the app before the first unlock after a
    /// restart. The store then shows an empty configuration and saves nothing
    /// for the rest of the process, so the Connections tab and Settings say so
    /// (`StateUnreadableNotice`) and Apply is refused rather than taking a
    /// setup that would vanish. Reloading in place is not attempted: the
    /// engine's transport, the observer registration and this model's own
    /// launch flags (UserDefaults, unreadable at the same moment) were all
    /// set up from that empty state, and only a relaunch redoes all of it.
    private(set) var stateFileUnreadable = false
    /// True while the first-run flow covers the app (`OnboardingView`). Set
    /// synchronously in `init` so a fresh launch never flashes an unconfigured
    /// dashboard, then corrected in `startBody` once the persisted
    /// configuration has actually been read.
    var showsOnboarding = false
    /// Whether the flow is a replay on an install that already finished it
    /// (Settings → About). Only a replay gets a Close button — a genuine
    /// first run walks forward through the steps instead.
    private(set) var onboardingIsRerun = false
    /// A Save & Apply that would point the sync at a different server or user
    /// ID. Held here — nothing applied yet — until the user chooses between
    /// adding the new destination and cancelling (`confirmServerChange`); RootView
    /// presents the prompt wherever the apply came from.
    private(set) var pendingServerChange: ServerIdentityChange?

    /// What an incoming `puls://` link is waiting to show: the confirmation for
    /// a valid pairing link, or the reason an unusable one was dropped.
    enum PairingLinkPrompt: Equatable {
        case confirm(PairingPayload)
        case rejected(String)
    }
    /// Set by `handleIncomingURL`, cleared by the prompt's buttons. A link
    /// fills nothing until the user has answered this (`PairingLinkPromptModifier`).
    private(set) var pairingLinkPrompt: PairingLinkPrompt?
    /// A pairing link the user accepted, waiting for Connections → Database to collect
    /// it with `takeConfirmedPairing()` — after the first-run flow, if that is
    /// up (`pairingAwaitsSyncTab`). A hand-off rather than a write into
    /// `config`: the screen keeps the URL and token as local text until Save &
    /// Apply, and a link gets no shortcut past that.
    private(set) var confirmedPairing: PairingPayload?

    /// Types a permission request failed to determine this session. Re-requesting
    /// them just makes the sheet flash and auto-dismiss, so the proactive tab-exit
    /// prompt skips them until something else becomes pending. Session-only on
    /// purpose: after an iOS update fixes the bug, a fresh launch retries once.
    @ObservationIgnored private var undeterminableTypes: Set<String> = []

    /// Types the user answered Don't Allow for on iOS 27's history page ("How
    /// much data would you like to share?"). iOS leaves them undetermined, so
    /// nothing stops the app asking again — but the user just said no, and
    /// declining on the first page is never asked about again. So for the
    /// rest of the session they are treated the same way: not requested
    /// again, and not counted as access still to ask for. A later launch's
    /// Apply may ask again; Settings → Privacy & Security → Health is the
    /// other way back.
    @ObservationIgnored private var declinedTypes: Set<String> = []

    private var started = false

    /// The app passes nothing. The hosted tests pass an engine over a
    /// temporary directory, a scheduler with identifiers iOS will refuse,
    /// a defaults suite of their own and a stand-in for the permission
    /// sheets, so a test model shares no state with the test host's.
    init(
        engine: HealthSyncEngine = HealthSyncEngine(),
        scheduler: BackgroundSyncScheduler? = nil,
        defaults: UserDefaults = .standard,
        healthAccess: (any HealthAccessRequesting)? = nil,
        capabilitiesReader: (any ServerCapabilitiesReading)? = nil,
        subscriptions: SubscriptionStore = SubscriptionStore()
    ) {
        self.subscriptions = subscriptions
        self.engine = engine
        self.scheduler = scheduler ?? BackgroundSyncScheduler(engine: engine)
        self.defaults = defaults
        self.reviews = ReviewRequests(defaults: defaults)
        self.healthAccess = healthAccess ?? engine
        self.capabilitiesReader = capabilitiesReader ?? engine
        self.explore = ExploreModel(engine: engine)
        sharing.accessPolicy = { [subscriptions] in await subscriptions.currentPolicy() }
        dataRequests.accessPolicy = { [subscriptions] in await subscriptions.currentPolicy() }
        // An analysis can show the permission sheet too; what it answered
        // for history (iOS 27) is recorded the same way as after Apply's.
        explore.onHealthAccessRequested = { [weak self] in await self?.refreshReadableHistory() }
        // An export's files are health data sitting in the temporary directory
        // until they are shared. The privacy policy says none survives a
        // launch, and this line is what makes that true — for the export the
        // user never got round to sharing, and for whatever a crash or a
        // force-quit left half-written. Here rather than in `start()` because
        // this runs once per process, before any export can, so it can never
        // delete a run's directory out from under it; and it is a synchronous
        // unlink, which works on a locked device too (a background launch).
        HealthExporter.removeAllExports()
        // The Activity screen's diagnostics files (wake records and
        // the event log: no samples, but about health data) go too, with any
        // an earlier build left behind.
        Self.removeDiagnosticsFiles()
        // Reading the persisted configuration is async, and the window is built
        // before it lands. Decide from the two durable flags alone so a first
        // launch opens straight into onboarding: `authorizationRequested` marks
        // any install that has been through Apply, including one that predates
        // this flow. `startBody` re-checks against the loaded configuration.
        showsOnboarding = !defaults.bool(forKey: Self.onboardingCompletedKey)
            && !defaults.bool(forKey: "authorizationRequested")
    }

    var reviewRequestsBlocked: Bool {
        subscriptions.showsGiftWelcome || showsPro || isSettingUpInitialSync || showsOnboarding || dataRequests.pending != nil || dataRequests.isBusy || sharing.invitation != nil || sharing.busy || !sharing.running.isEmpty || pendingServerChange != nil || pairingLinkPrompt != nil
            || pairingAwaitsSyncTab || lastErrorMessage != nil || stateFileUnreadable
            || needsAuthorization || isSyncingAll || backfillActive || export.isRunning
            || statuses.contains(where: { $0.activity == .syncing })
            || typesFailed > 0 || aggregateStates.values.contains(where: { $0.lastError != nil })
            || hasPendingChanges || hasPendingSettingsChanges
    }

    // MARK: - Lifecycle

    func start() async {
        if let startTask {
            await startTask.value
            return
        }
        let task = Task { await self.startBody() }
        startTask = task
        await task.value
    }

    private func startBody() async {
        guard !started else { return }
        started = true

        await subscriptions.start()
        config = await engine.store.configuration
        appliedConfig = config
        if !subscriptions.hasPro { export.draft.range = .last30Days }
        authorizationRequested = defaults.bool(forKey: "authorizationRequested")
        // Don't trust the one-shot flag alone: types added to the catalog after
        // the first grant (or an interrupted permission sheet) stay notDetermined
        // and make their syncs fail until access is requested again.
        await refreshNeedsAuthorization()
        // Not awaited: it is one HealthKit round trip, which has been seen to
        // stall for up to its ten-second timeout, and the observer
        // registration at the end of this method must not wait behind it on
        // a background launch. Nothing here needs the answer; the
        // foreground sync asks again before it claims anything.
        Task { await refreshReadableHistory() }
        // Heal installs where the flag was never written because access was
        // already determined when Apply ran (older builds only set it after an
        // actual prompt): a configured setup with nothing left to ask for is
        // exactly the state the observer and BG schedule should run in.
        if !config.observedTypeIdentifiers.isEmpty, !needsAuthorization {
            markAuthorizationRequested()
        }
        // A server/user change that was applied but never confirmed (the app
        // died between the two) leaves the stored progress pointing at the
        // wrong server. Ask again rather than quietly syncing on.
        if let change = await engine.pendingServerIdentityChange() {
            pendingServerChange = change
        }
        // Correct `init`'s guess now the stored configuration is known: an
        // install that already has a server or types (an upgrade from before
        // this flow existed, or one whose Apply predates the durable flag) is
        // configured and must never be sent through first-run onboarding.
        // A state file that exists but could not be read this launch (a
        // prewarm before first unlock: `SyncStateStore.isReadOnly`) hides the
        // configuration it holds behind an empty one. The install is not new,
        // so first-run onboarding stays down — without recording the flag,
        // since this launch cannot see what the file says.
        let stateUnreadable = await engine.store.isReadOnly
        stateFileUnreadable = stateUnreadable
        if showsOnboarding {
            if stateUnreadable {
                showsOnboarding = false
            } else if config.serverURL != nil || !config.observedTypeIdentifiers.isEmpty
                || authorizationRequested {
                completeOnboarding()
            } else {
                preselectCommonTypesIfUnset()
            }
        }

        // Observe engine changes -> refresh the status tabs.
        let changeTask = Task { [weak self] in
            guard let self else { return }
            for await _ in await engine.changes() {
                await refresh()
            }
        }
        // Observe event log -> live log view.
        let logTask = Task { [weak self] in
            guard let self else { return }
            for await event in await engine.eventLog.stream() {
                events.append(event)
                if events.count > 1_000 { events.removeFirst(events.count - 1_000) }
            }
        }
        _ = (changeTask, logTask)

        events = await engine.eventLog.recent(limit: 500)
        await ensureBackgroundCatchupScheduled()
        await refresh()
        // The old single-server retry flag belongs only to the server loaded
        // on upgrade. Never carry it to a newly paired account.
        if !stateFileUnreadable, defaults.bool(forKey: Self.profileClearPendingKey) {
            if let id = activeDestinationID {
                defaults.set(true, forKey: Self.profileClearKey(id))
            }
            // An unbound legacy retry cannot safely clear a future account.
            defaults.removeObject(forKey: Self.profileClearPendingKey)
        }

        if authorizationRequested {
            await healthAccess.startObserving()
        }
    }

    func refresh() async {
        let generation = connectionGeneration
        let saved = await engine.store.savedDestinations
        let activeID = await engine.store.activeDestinationID
        let snapshot = await engine.snapshot()
        let rawStates = await engine.store.aggregateStates
        let wakes = await engine.wakeLog.recent(limit: 1_000)
        // Every read above suspends. A completed switch must not let an
        // earlier refresh repaint the old server's badge or progress.
        guard generation == connectionGeneration else { return }
        savedDestinations = saved
        activeDestinationID = activeID
        statuses = snapshot
        aggregateStates = Dictionary(uniqueKeysWithValues: rawStates.compactMap { key, value in
            UUID(uuidString: key).map { ($0, value) }
        })
        // Record use even on a background launch with no connected scene.
        // Only RootView can offer a review request on a later foreground visit.
        reviews.recordSuccessfulSyncs(at: wakes.filter {
            $0.outcome == .completed && $0.batches > 0 && $0.bytes > 0
        }.compactMap(\.endedAt))
        wakeRecords = wakes
        backgroundScheduleStatus = scheduler.scheduleStatus()
        settleContinuedBackfillPending(launchTimedOut: false)
    }

    func ensureBackgroundCatchupScheduled() async {
        guard authorizationRequested else { return }
        await scheduler.ensureScheduled()
        backgroundScheduleStatus = scheduler.scheduleStatus()
    }

    // MARK: - Diagnostics export

    /// Write the wake records (CSV + JSON), the event log (JSON) and the
    /// catch-up schedule (JSON) for the share sheet. Returns the files in a
    /// stable order so the Activity screen can offer them via
    /// `ShareLink`.
    ///
    /// One fixed set of names in a directory of their own
    /// (`diagnosticsDirectory`), each rewritten atomically: the screen
    /// rewrites them on every appearance and as wakes and events change, and that
    /// used to leave four new timestamped files in the temporary directory
    /// each time, forever. An atomic replace also never pulls a file out from
    /// under a share sheet that is reading it. The directory goes when the
    /// screen does (`removeDiagnosticsBundle`) and at every launch.
    func writeDiagnosticsBundle() async -> [URL] {
        let dir = Self.diagnosticsDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let wakeCSV = await engine.wakeLog.exportCSV()
        let wakeJSON = await engine.wakeLog.exportJSON()
        let eventsJSON = await engine.eventLog.exportJSON()
        let scheduleEncoder = JSONEncoder()
        scheduleEncoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        scheduleEncoder.dateEncodingStrategy = .iso8601
        let scheduleJSON = (try? scheduleEncoder.encode(backgroundScheduleStatus)) ?? Data()
        let files: [(String, Data)] = [
            ("puls-wakes.csv", Data(wakeCSV.utf8)),
            ("puls-wakes.json", wakeJSON),
            ("puls-events.json", eventsJSON),
            ("puls-background-schedule.json", scheduleJSON),
        ]
        var urls: [URL] = []
        for (name, data) in files {
            let url = dir.appendingPathComponent(name)
            if (try? data.write(to: url, options: .atomic)) != nil { urls.append(url) }
        }
        return urls
    }

    /// Deletes the diagnostics files: when the Activity screen
    /// goes, and at launch.
    func removeDiagnosticsBundle() {
        Self.removeDiagnosticsFiles()
    }

    /// Where `writeDiagnosticsBundle` writes, under the temporary directory.
    private nonisolated static var diagnosticsDirectory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("PulsDiagnostics", isDirectory: true)
    }

    /// Removes the diagnostics directory, and the timestamped
    /// `puls-wakes-*`, `puls-events-*` and `puls-background-schedule-*` files
    /// earlier builds left directly in the temporary directory.
    private nonisolated static func removeDiagnosticsFiles() {
        let fm = FileManager.default
        try? fm.removeItem(at: diagnosticsDirectory)
        let legacyPrefixes = ["puls-wakes-", "puls-events-", "puls-background-schedule-"]
        guard let names = try? fm.contentsOfDirectory(atPath: fm.temporaryDirectory.path) else { return }
        for name in names where legacyPrefixes.contains(where: { name.hasPrefix($0) }) {
            try? fm.removeItem(at: fm.temporaryDirectory.appendingPathComponent(name))
        }
    }

    // MARK: - First run

    private static let onboardingCompletedKey = "onboardingCompleted"
    /// An emptied profile whose clearing upload failed (`ProfilePayload.shouldUpload`).
    private static let profileClearPendingKey = "profileClearPending"
    private static func profileClearKey(_ id: UUID) -> String {
        "profileClearPending.\(id.uuidString)"
    }

    /// Marks the first run done and leaves the flow. Durable, so the flow is
    /// shown exactly once per install; Settings → About can replay it.
    func completeOnboarding() {
        defaults.set(true, forKey: Self.onboardingCompletedKey)
        showsOnboarding = false
        onboardingIsRerun = false
    }

    /// The flow's Start Exploring: push the draft (the starter set, and on a
    /// replay whatever else is staged) to the engine, which requests Health
    /// access for anything still undetermined and starts backfilling the newly
    /// enabled types — the same path Save & Apply takes.
    /// The first-run flag is written first so a failure here cannot trap the
    /// user in the flow.
    func finishOnboarding() async {
        // A replay can outlive the screen that opened it. Its broad Apply
        // must never commit a database still waiting for Sync's review.
        if isSettingUpInitialSync {
            completeOnboarding()
            lastErrorMessage = "Finish setting up your database on the Connections tab and tap Apply to start its first sync."
            return
        }
        defaults.set(true, forKey: Self.onboardingCompletedKey)
        await applyConfiguration(syncNewTypes: true, wholeHistory: true)
        showsOnboarding = false
        onboardingIsRerun = false
    }

    /// Settings → About: replay the flow on a configured install. Nothing
    /// is reset — the existing selection and server stay in the draft.
    func restartOnboarding() {
        guard !isSettingUpInitialSync else { return }
        onboardingIsRerun = true
        preselectCommonTypesIfUnset()
        showsOnboarding = true
    }

    /// Seeds the draft with the Common preset — the starter set the flow's
    /// Health page asks iOS about, and what Explore and Export start from.
    /// Only ever fills an empty draft: a replay must not overwrite what the
    /// user already chose.
    private func preselectCommonTypesIfUnset() {
        guard config.enabledTypes.isEmpty, config.aggregates.isEmpty else { return }
        config.enabledTypes = TypePresets.common
    }

    /// Requests Health access for the current draft without applying anything
    /// else — the flow's Health page, run before the selection reaches the
    /// engine on its last page.
    func requestOnboardingHealthAccess() async {
        await requestAccessForEnabledTypesIfNeeded()
    }

    /// Whether the flow's Health page still has a sheet to show: some type in
    /// the draft iOS has never asked about, other than the ones it leaves off
    /// the sheet (`undeterminableTypes`) or the user declined on iOS 27's
    /// history page this session — the same rule `requestAccessForEnabledTypesIfNeeded`
    /// asks by. False lets the page be swiped past; true holds the flow on
    /// it until iOS has been asked.
    ///
    /// Waits for `start()`: before it the draft is empty — a first run's
    /// starter set is preselected there — and an empty draft would read as
    /// nothing to ask.
    func onboardingHealthAccessPending() async -> Bool {
        await start()
        let enabled = syncReadIdentifiers.subtracting(declinedTypes).sorted()
        guard !enabled.isEmpty, await healthAccess.authorizationNeeded(for: enabled) else { return false }
        let pending = await pendingTypes(among: enabled)
        return !Set(pending).isSubset(of: undeterminableTypes)
    }

    // MARK: - Export to files

    /// What the Export tab exports: its own draft (`ExportModel.draft`),
    /// initially empty and edited on the tab or from Explore. It is not the
    /// Connections tab's draft: what is chosen there counts only after Apply, and
    /// what is chosen here never reaches the sync at all.
    var exportSelection: ExportSelectionSummary {
        ExportSelectionSummary(selection: export.draft.selection())
    }

    /// A backfill and an export are the same sweep over the same HealthKit
    /// store, each several queries wide. Running both is allowed and neither
    /// corrupts the other (the export's engine shares no state), but each
    /// would crawl — so the screen waits for the backfill rather than start a
    /// multi-minute run that looks hung. Incremental syncs are small and are
    /// not waited for.
    var exportBlockedByBackfill: Bool { backfillActive }

    func showPro(_ context: ProContext = .plan) {
        proContext = context
        reviews.cancelPending()
        showsPro = true
    }

    /// Reject additions beyond Free's distinct-type allowance, while allowing
    /// removals from an older over-limit selection and raw/aggregate overlap.
    func acceptSyncTypeSelection(_ proposed: SyncConfiguration) -> Bool {
        let current = config.observedTypeIdentifiers
        let next = proposed.observedTypeIdentifiers
        guard subscriptions.hasPro || SyncAccessPolicy.free.allows(proposed) || next.isSubset(of: current) else {
            showPro(.syncTypes(next.count))
            return false
        }
        return true
    }

    func setSyncRawTypes(_ types: Set<String>) {
        var proposed = config
        proposed.enabledTypes = types
        if acceptSyncTypeSelection(proposed) { config.enabledTypes = types }
    }

    func syncTypeRequiresPro(_ identifier: String) -> Bool {
        !subscriptions.hasPro && !config.observedTypeIdentifiers.contains(identifier)
            && config.observedTypeIdentifiers.count >= 5
    }

    /// Selection stays editable; execution still checks verified entitlements.
    func checkExportRangeAccess() {
        if !subscriptions.hasPro, !SyncAccessPolicy.free.allowsExport(start: export.draft.dates().start) {
            showPro(.exportHistory)
        }
    }

    func setSyncStartDate(_ date: Date) {
        // Keep the requested date as an unapplied draft. Free's engine policy
        // and the picker display still clamp history until Pro is verified.
        config.startDate = date
        if !subscriptions.hasPro, !SyncAccessPolicy.free.allowsExport(start: date) {
            showPro(.syncHistory)
        }
    }

    var syncProContext: ProContext {
        let count = appliedConfig.observedTypeIdentifiers.count
        return count > 5 ? .syncTypes(count) : .syncHistory
    }

    var syncPausedByPlan: Bool {
        !subscriptions.hasPro && !SyncAccessPolicy.free.allows(appliedConfig)
    }

    var syncPlanNotice: String? {
        guard syncPausedByPlan else { return nil }
        let count = appliedConfig.observedTypeIdentifiers.count
        return "\(count) health data types selected. Free sync includes 5."
    }

    func startExport() {
        guard !exportBlockedByBackfill, !dataRequests.isBusy, !exportSelection.isEmpty else { return }
        Task {
            let policy = await subscriptions.currentPolicy()
            guard policy.allowsExport(start: export.draft.dates().start) else {
                showPro(.exportHistory)
                return
            }
            guard !exportBlockedByBackfill, !dataRequests.isBusy, !export.isRunning else { return }
            export.start(configuration: appliedConfig, engine: engine) { [weak self] in
                await self?.requestHealthAccessForExport()
            }
        }
    }

    /// The export's permission step. `HealthExporter` never prompts, and a type
    /// whose access was never requested comes back as a failure, so anything in
    /// the export draft (raw types, aggregates, and workout stream metrics) that iOS still
    /// reports as undetermined is asked for first — one sheet, the same request
    /// Apply makes.
    ///
    /// The draft is built on the tab, so unlike the applied selection it can
    /// hold types no Apply has asked about; this is where they are asked for.
    /// As in Apply, skip types iOS refuses to list in the sheet.
    ///
    /// It does not touch `authorizationRequested`: that flag gates observer
    /// registration and background scheduling, which are the sync's business.
    func requestHealthAccessForExport(selection requested: ExportSelection? = nil) async {
        let selection = requested ?? export.draft.selection()
        let selected = selection.readAuthorizationIdentifiers.sorted()
        guard !selected.isEmpty, await healthAccess.authorizationNeeded(for: selected) else { return }
        let pending = await pendingTypes(among: selected)
        guard !Set(pending).isSubset(of: undeterminableTypes.union(declinedTypes)) else { return }
        do {
            switch try await healthAccess.requestAuthorization(for: selected.filter { !declinedTypes.contains($0) }) {
            case .answered:
                undeterminableTypes.formUnion(await pendingTypes(among: selected))
            case .declined:
                // The export runs anyway and reports these as unread.
                declinedTypes.formUnion(pending)
            }
        } catch {
            // Not fatal: the export runs and reports what it could not read.
            await engine.eventLog.log(
                .warn, "Health access request before export failed: \(error.localizedDescription)")
        }
        await refreshNeedsAuthorization()
        // As after Apply's sheet: it may just have limited history (iOS 27)
        // for types the sync also reads, and the engine records it before
        // the next sync reads under it.
        await refreshReadableHistory()
    }

    // MARK: - Actions

    private var syncReadIdentifiers: Set<String> {
        ExportSelection(configuration: config).readAuthorizationIdentifiers
    }

    /// Recomputes the Explore tab's "access incomplete" warning. Scoped to the
    /// types needed for raw sync, aggregates, and enhanced workouts: unrelated
    /// catalog types staying undetermined is normal and must never raise a
    /// warning — only enabled types whose syncs would fail matter.
    private func refreshNeedsAuthorization() async {
        // A type declined on iOS 27's history page is as answered as one
        // declined on the first page, which iOS reports as determined.
        let enabled = syncReadIdentifiers.subtracting(declinedTypes).sorted()
        needsAuthorization = enabled.isEmpty
            ? false
            : await healthAccess.authorizationNeeded(for: enabled)
    }

    /// Re-read how much history iOS 27 lets the app read for each applied
    /// type, and let the engine act on what moved (a widened type is
    /// re-swept — `HealthSyncEngine.refreshReadableHistory`). Forced, unlike
    /// the engine's own rate-limited calls: this runs when the app comes to
    /// the foreground, which is when someone may just have changed access
    /// in Settings, and after a permission sheet.
    func refreshReadableHistory() async {
        let observed = appliedConfig.observedTypeIdentifiers
        readableHistory = await healthAccess.refreshReadableHistory(force: true)
            .filter { observed.contains($0.key) }
    }

    /// Types needed by the current sync selection that iOS still reports as
    /// never-determined, one by one.
    private func pendingEnabledTypes() async -> [String] {
        await pendingTypes(among: syncReadIdentifiers.subtracting(declinedTypes).sorted())
    }

    private func pendingTypes(among identifiers: [String]) async -> [String] {
        var pending: [String] = []
        for id in identifiers {
            if await healthAccess.authorizationNeeded(for: [id]) { pending.append(id) }
        }
        return pending
    }

    /// After a permission request ran, anything still pending is a type iOS
    /// refused to put in the sheet (iOS 26.5 omits blood pressure, FB22735935).
    /// Remember them so we stop re-prompting, and tell the user the manual path.
    private func noteUndeterminableTypes() async {
        let stillPending = await pendingEnabledTypes()
        undeterminableTypes.formUnion(stillPending)
        guard !stillPending.isEmpty else {
            authorizationHint = nil
            return
        }
        let names = stillPending
            .map { HealthTypeCatalog.descriptor(for: $0)?.displayName ?? $0 }
            .joined(separator: ", ")
        // Blood pressure is the known case: iOS 26 leaves it off the sheet
        // (FB22735935); iOS 27.0 lists it again. The hint stays for any type
        // a sheet leaves out, so it only names the bug where it applies.
        let cause: String
        if #available(iOS 27, *) {
            cause = ""
        } else {
            cause = " (a known iOS 26 bug that iOS 27 fixes)"
        }
        authorizationHint = """
        iOS didn't include some types in the permission sheet\(cause): \(names). \
        Enable them manually in Settings → Privacy & Security → Health → PulsHealth.
        """
    }

    /// The app's single HealthKit permission prompt. Called from Apply/Save when
    /// a configuration is pushed to the engine: any required type whose
    /// read access iOS still reports as undetermined is
    /// requested now, in one sheet, before we start reading. The Explore tab only
    /// *warns* about missing access — it never prompts. Idempotent: once a type
    /// is determined it isn't asked again, so re-applying never re-prompts.
    func requestAccessForEnabledTypesIfNeeded() async {
        let enabled = syncReadIdentifiers.sorted()
        if !enabled.isEmpty, await healthAccess.authorizationNeeded(for: enabled) {
            // If everything still pending is known-unpromptable (the iOS 26.5
            // blood-pressure regression), asking again just flashes the sheet —
            // keep the hint up and skip to the per-object step.
            let pending = await pendingEnabledTypes()
            if !Set(pending).isSubset(of: undeterminableTypes) {
                do {
                    let asking = enabled.filter { !declinedTypes.contains($0) }
                    switch try await healthAccess.requestAuthorization(for: asking) {
                    case .answered:
                        markAuthorizationRequested()
                        await noteUndeterminableTypes()
                    case .declined:
                        // Don't Allow on iOS 27's history page: the user's
                        // answer, not a failure — no banner, and asked, so
                        // the observer and background schedule run as they
                        // do after a Don't Allow on the first page.
                        markAuthorizationRequested()
                        declinedTypes.formUnion(pending)
                    }
                } catch {
                    lastErrorMessage = error.localizedDescription
                }
            }
        } else {
            authorizationHint = nil
            // Access for every enabled type is already determined (a reinstall
            // keeps HealthKit grants but not UserDefaults; or the user granted
            // access from Settings → Health before the first Apply). Without
            // the flag, every later launch skipped the observer registration
            // and the BGProcessing schedule, and the Explore tab kept showing the
            // welcome banner — background sync silently stopped after a
            // reinstall until the user tapped Apply again in each session.
            if !enabled.isEmpty { markAuthorizationRequested() }
        }
        await refreshNeedsAuthorization()
    }

    /// Durable "we have asked, or never need to ask, for Health access" — the
    /// gate for observer registration and background catch-up scheduling.
    private func markAuthorizationRequested() {
        guard !authorizationRequested else { return }
        authorizationRequested = true
        defaults.set(true, forKey: "authorizationRequested")
    }

    /// The server has already saved this account edit. Update only the matching
    /// active destination's profile, preserving unrelated settings drafts and
    /// without starting sync or requesting Health permissions.
    func updateAppliedAccountProfile(_ profile: AccountProfile) async -> Bool {
        guard usesPulsHealthDatabase, appliedConfig.userID == profile.userID else { return true }
        guard connectionEditCanStart(), !stateFileUnreadable else { return false }
        isUpdatingConnection = true
        defer { isUpdatingConnection = false }
        var updated = appliedConfig
        updated.userName = profile.name
        updated.userEmail = profile.email
        updated.userDateOfBirth = profile.dateOfBirth
        updated.userBiologicalSex = profile.biologicalSex
        guard await engine.configure(updated) else { return false }
        appliedConfig = await engine.store.configuration
        if ServerIdentity(configuration: config) == ServerIdentity(configuration: appliedConfig) {
            config.userName = profile.name
            config.userEmail = profile.email
            config.userDateOfBirth = profile.dateOfBirth
            config.userBiologicalSex = profile.biologicalSex
        }
        return true
    }

    /// Push the draft to the engine. Returns false when nothing was applied
    /// because the draft points at a different server or user ID than the
    /// stored sync progress belongs to: the prompt is raised instead, and the
    /// apply resumes from `confirmServerChange` with the user's choice.
    ///
    /// `wholeHistory` marks an apply whose backfill is every enabled type from
    /// the start date — the first run, or a start-fresh server change — as
    /// opposed to a type or two added in the Raw Samples picker.
    @discardableResult
    func applyConfiguration(
        syncNewTypes: Bool = false, serverChangeConfirmed: Bool = false, wholeHistory: Bool = false,
        clearAuthToken: Bool = false, expectedDestinationID: UUID? = nil
    ) async -> Bool {
        if let id = expectedDestinationID, !canEditConnectionSyncSettings(id) {
            lastErrorMessage = "Review or discard changes for a different connection before applying these sync settings."
            return false
        }
        // Other screens share this draft. Their plain Save must not silently
        // commit a new database without the Sync screen's first-backfill Apply.
        guard !isSettingUpInitialSync || wholeHistory else {
            lastErrorMessage = "Finish setting up your database on the Connections tab and tap Apply to start its first sync."
            return false
        }
        guard connectionEditCanStart() else { return false }
        let submitted = config
        if submitted.serverURL != nil {
            let policy = await subscriptions.currentPolicy()
            guard policy.allows(submitted) else {
                showPro(.syncTypes(submitted.observedTypeIdentifiers.count))
                return false
            }
        }
        guard connectionEditCanStart() else { return false }
        // The subscription lookup suspends; a switch or draft edit in the
        // meantime must not let this connection's controls apply another one.
        if let id = expectedDestinationID, !canEditConnectionSyncSettings(id) {
            lastErrorMessage = "Review or discard changes for a different connection before applying these sync settings."
            return false
        }
        isUpdatingConnection = true
        defer { isUpdatingConnection = false }
        // Nothing applied now would be saved (the store is read-only this
        // process), and the empty configuration on screen is not the real one.
        guard !stateFileUnreadable else {
            lastErrorMessage = StateUnreadableNotice.message
            return false
        }
        let destinationIdentity = ServerIdentity(configuration: submitted)
        let saved = await engine.store.savedDestinations
        let returningToSaved = saved.contains { $0.identity == destinationIdentity }
        if !serverChangeConfirmed, !returningToSaved,
           let change = await engine.serverIdentityChange(applying: submitted) {
            pendingServerChange = change
            return false
        }
        let sameDestination = ServerIdentity(configuration: appliedConfig) == destinationIdentity
        let previousProfile = await engine.store.configuration.userProfilePayload
        guard await engine.configure(submitted, confirmServerIdentity: serverChangeConfirmed, clearAuthToken: clearAuthToken) else {
            lastErrorMessage = "The connection could not be saved. Wait for any sync or connection request to finish, then try again."
            await engine.eventLog.log(.warn, "Database connection change was not applied")
            return false
        }
        if appliedConfig.serverURL != submitted.serverURL || appliedConfig.authToken != submitted.authToken
            || appliedConfig.userID != submitted.userID {
            clearDestinationStatus()
        } else {
            connectionGeneration += 1
        }
        appliedConfig = await engine.store.configuration
        config = appliedConfig
        isSettingUpInitialSync = false
        lastErrorMessage = nil
        await engine.eventLog.log(.info, "Database configuration applied")
        Task { await refreshServerCapabilities() }
        // User identity is independent of workout availability. Send it as its
        // own tiny batch so Save & Apply updates the server immediately even when
        // there are no new workouts to carry a profile line — unless there is
        // nothing to say: an install that never had a profile (a reinstall
        // pairing with its old server, above all) must not clear the one the
        // server already holds (`ProfilePayload.shouldUpload`).
        let profile = config.userProfilePayload
        let destinationID = await engine.store.activeDestinationID
        let clearKey = destinationID.map(Self.profileClearKey)
        let clearPending = clearKey.map { defaults.bool(forKey: $0) } ?? false
        if config.serverURL != nil, config.authToken != nil,
           sameDestination || !profile.isEmpty,
           ProfilePayload.shouldUpload(profile, replacing: previousProfile, clearPending: clearPending) {
            do {
                try await engine.syncProfile(reason: .manual)
                if let clearKey { defaults.set(false, forKey: clearKey) }
            } catch {
                // A clear that did not arrive is remembered for the next Apply;
                // a filled profile needs no flag, it is always sent.
                if profile.isEmpty, let clearKey {
                    defaults.set(true, forKey: clearKey)
                }
                lastErrorMessage = error.localizedDescription
            }
        }
        // Apply/Save is the one place the app asks HealthKit for access. Request
        // it before reading so a newly enabled type doesn't fail its first sync.
        await requestAccessForEnabledTypesIfNeeded()
        // The sheet may just have limited what can be read (iOS 27). The
        // engine records it before the backfill below reads anything, which
        // is what lets a later widening be noticed.
        await refreshReadableHistory()
        // Whether the backfill below will run at all — decided here, before
        // the observer is registered, because a whole-history backfill may
        // start in a task of its own (iOS 26, below) after the wake that
        // registration triggers: the engine is told it is coming so that wake
        // does not take its types first. Priming it for a backfill the
        // `isSyncingAll` gate then refuses would only defer those types.
        let backfillWillRun = syncNewTypes && configured && config.authToken != nil
            && !isSyncingAll && !continuedBackfillPending
        if backfillWillRun, wholeHistory { await engine.expectBackfill() }
        await healthAccess.startObserving()
        await refresh()

        guard syncNewTypes, configured, config.authToken != nil else { return true }
        // Types enabled but never synced (no anchor) start backfilling right
        // away so they appear live on the dashboard instead of "not synced".
        let newTypes = statuses
            .filter {
                !HealthTypeCatalog.isActivitySummary($0.id)
                    && $0.state.anchorData == nil
                    && $0.activity == .idle
            }
            .map(\.id)
        // Enabled aggregate configs that have never computed a bucket start
        // backfilling right away too.
        let newAggregates = config.aggregates
            .filter { $0.enabled && aggregateStates[$0.id]?.computedThrough == nil }
            .map(\.id)
        let activitySummaryState = await engine.store.activitySummaryState
        let newRings = config.enabledTypes.contains(HealthTypeCatalog.activitySummaryIdentifier)
            && activitySummaryState.computedThrough == nil
        guard !newTypes.isEmpty || !newAggregates.isEmpty || newRings else { return true }
        // Checked after the last await above, so nothing can start a sync
        // between this and `isSyncingAll = true` below; and only once there is
        // new work, so an Apply that enabled nothing new says nothing.
        guard !isSyncingAll, !continuedBackfillPending else {
            lastErrorMessage = "A sync is running; new types will be backfilled on the next Sync Now."
            return true
        }

        // The whole history is the largest data movement an install makes, and
        // it used to stop the moment the user left the app: iOS suspended it
        // and every later wake crawled through the rest a few pages at a time.
        // On iOS 26 run it as the continued-processing task Start Initial
        // Backfill uses, which keeps going with system progress UI. That task
        // runs `syncAllEnabled(.backfill)`: rings, aggregates and every type,
        // which on a whole-history apply is exactly the new work above.
        if wholeHistory, #available(iOS 26.0, *), submitContinuedBackfill() {
            return true
        }
        // This is usually the largest data movement of an install, so it runs
        // inside a wake like every other entry point (X-Wake-ID on its batches,
        // a Background Activity record) and under the same isSyncingAll gate as
        // Start Initial Backfill, so the two cannot run 4-wide on top of each
        // other.
        isSyncingAll = true
        Task {
            defer { isSyncingAll = false }
            let wake = await engine.beginWake(.manual, detail: "apply: backfill newly enabled types")
            let finished = await BackgroundExecution.run("PulsHealth backfill") { [healthAccess] in
                await WakeScope.$current.withValue(wake) {
                    await withTaskGroup(of: Void.self) { group in
                        if !newTypes.isEmpty {
                            group.addTask { await healthAccess.syncTypes(newTypes, reason: .backfill) }
                        }
                        if !newAggregates.isEmpty {
                            group.addTask {
                                for id in newAggregates {
                                    await healthAccess.syncAggregate(configID: id, reason: .backfill)
                                }
                            }
                        }
                        if newRings {
                            group.addTask { await healthAccess.syncActivitySummary(reason: .backfill) }
                        }
                    }
                }
            }
            await engine.finishWake(wake, outcome: finished ? .completed : .expired)
        }
        return true
    }

    /// Pairing a database after onboarding must start its first backfill now,
    /// with continued processing on supported iOS versions.
    @discardableResult
    func applyDatabaseConfiguration() async -> Bool {
        let firstConnection = isSettingUpInitialSync || (appliedConfig.serverURL == nil && config.serverURL != nil)
        return await applyConfiguration(
            syncNewTypes: firstConnection, wholeHistory: firstConnection, clearAuthToken: config.authToken == nil)
    }

    // MARK: - Server / user change

    /// A new destination starts its own progress. Never reset the outgoing
    /// server: switching back must resume exactly where that server left off.
    func confirmServerChange() {
        guard pendingServerChange != nil else { return }
        pendingServerChange = nil
        Task {
            await applyConfiguration(
                syncNewTypes: true, serverChangeConfirmed: true, wholeHistory: true)
        }
    }

    func canEditConnectionSyncSettings(_ id: UUID) -> Bool {
        guard activeDestinationID == id,
              let destination = savedDestinations.first(where: { $0.id == id }) else { return false }
        return ServerIdentity(configuration: config) == destination.identity
            && ServerIdentity(configuration: appliedConfig) == destination.identity
    }

    func connectionName(_ destination: SavedSyncDestination) -> String {
        destination.name ?? (destination.id == activeDestinationID && usesPulsHealthDatabase
                            ? "PulsHealth database" : destination.identity.serverLabel)
    }

    @discardableResult
    func renameDestination(id: UUID, name: String) async -> Bool {
        guard !isUpdatingConnection else { return false }
        guard !stateFileUnreadable else { lastErrorMessage = StateUnreadableNotice.message; return false }
        isUpdatingConnection = true
        defer { isUpdatingConnection = false }
        do {
            try await engine.store.renameDestination(id: id, name: name)
            connectionGeneration += 1
            await refresh()
            lastErrorMessage = nil
            return true
        } catch {
            lastErrorMessage = error.localizedDescription
            return false
        }
    }

    @discardableResult
    func switchDestination(id: UUID) async -> Bool {
        guard connectionEditCanStart() else { return false }
        guard !stateFileUnreadable else {
            lastErrorMessage = StateUnreadableNotice.message
            return false
        }
        guard id != activeDestinationID else { return true }
        isUpdatingConnection = true
        defer { isUpdatingConnection = false }
        do {
            try await engine.switchDestination(id: id)
            await reloadDestination()
            await engine.eventLog.log(.info, "Saved database switch applied; previous destination is inactive")
            return true
        } catch {
            lastErrorMessage = error.localizedDescription
            await engine.eventLog.log(.warn, "Saved database change was not applied")
            return false
        }
    }

    @discardableResult
    func unpairDestination(id: UUID) async -> Bool {
        guard connectionEditCanStart() else { return false }
        guard !stateFileUnreadable else {
            lastErrorMessage = StateUnreadableNotice.message
            return false
        }
        isUpdatingConnection = true
        defer { isUpdatingConnection = false }
        do {
            let wasActive = activeDestinationID == id
            try await engine.unpairDestination(id: id)
            defaults.removeObject(forKey: Self.profileClearKey(id))
            if wasActive {
                await reloadDestination()
            } else {
                connectionGeneration += 1
                await refresh()
                lastErrorMessage = nil
            }
            await engine.eventLog.log(.info, "Saved database unpaired locally; uploaded data unchanged")
            return true
        } catch {
            lastErrorMessage = error.localizedDescription
            await engine.eventLog.log(.warn, "Saved database change was not applied")
            return false
        }
    }

    private func connectionEditCanStart() -> Bool {
        guard !isUpdatingConnection else { return false }
        guard activeConnectionTests == 0 else {
            lastErrorMessage = "A connection test is running. Nothing changed. Wait for it to finish, then try again."
            return false
        }
        guard !isSyncingAll, !continuedBackfillPending else {
            lastErrorMessage = "A sync is running or waiting to start. Wait for it to finish, then try again."
            return false
        }
        return true
    }

    private func reloadDestination() async {
        isSettingUpInitialSync = false
        config = await engine.store.configuration
        appliedConfig = config
        pendingServerChange = nil
        clearDestinationStatus()
        lastErrorMessage = nil
        await requestAccessForEnabledTypesIfNeeded()
        await refreshReadableHistory()
        if authorizationRequested { await healthAccess.startObserving() }
        await refresh()
        Task { await refreshServerCapabilities() }
    }

    private func clearDestinationStatus() {
        connectionGeneration += 1
        serverCapabilities = nil
        serverStats = [:]
        serverStatsError = nil
        lastConnectionTest = nil
    }

    /// Dismiss the prompt without applying. The draft keeps what was typed so
    /// the user can adjust it; nothing has reached the engine.
    func cancelServerChange() {
        pendingServerChange = nil
    }

    // MARK: - Pairing links

    /// Keep the reviewed request stable until it is dismissed, regardless of delivery method.
    func openRequestLink(_ text: String) throws {
        guard dataRequests.pending == nil, !dataRequests.isBusy, sharing.invitation == nil else {
            throw CollectionError("Finish or close the current request before opening another.")
        }
        switch try RequestInvitation(text) {
        case .file:
            dataRequests.open(text.trimmingCharacters(in: .whitespacesAndNewlines))
        case .collection(let invitation):
            sharing.invitation = invitation
        }
    }

    /// Entry point for `onOpenURL`: a tapped `puls://pair?…` link, or the same
    /// string read from the server's QR code by the iOS Camera app.
    ///
    /// **A link is untrusted input.** Any web page or app can fire one, so this
    /// never touches the configuration, the draft or the fields. It parses the
    /// link — `PairingPayload.parse` re-validates the URL and the UUID exactly
    /// as it does for a scanned code — and raises a prompt naming the host. The
    /// values go nowhere until the user accepts, and then only as far as a scan
    /// would take them: into the server fields, tested, not applied.
    func handleIncomingURL(_ url: URL) {
        if (url.scheme == "puls" && ["collection", "request"].contains(url.host ?? "")) ||
            (url.scheme == "https" && url.host == PulsHealthDatabase.viewerURL.host && url.path.hasPrefix("/collect/")) {
            do { try openRequestLink(url.absoluteString) }
            catch { dataRequests.error = error.localizedDescription }
            return
        }
        guard url.scheme?.lowercased() == PairingPayload.scheme else { return }
        Task {
            // A link can be what launches the app. Both things the prompt
            // depends on are only known once `start()` has read the stored
            // state: whether a server is already configured (the "replaces"
            // warning), and whether the first-run flow is really up — `init`
            // guesses that from two flags and `startBody` corrects it.
            await start()
            // First one wins. The prompt on screen must describe the payload
            // that accepting it delivers; a second link swapping the payload
            // underneath an alert that still names the first host would defeat
            // the whole confirmation.
            guard pairingLinkPrompt == nil else {
                await engine.eventLog.log(.warn, "Pairing link ignored — another one is awaiting an answer")
                return
            }
            // Never log the link itself: it carries the token. Host only.
            switch PairingPayload.parse(url.absoluteString) {
            case .success(let payload):
                pairingLinkPrompt = .confirm(payload)
                await engine.eventLog.log(
                    .info,
                    "Pairing link for \(pairingConfirmation(for: payload).serverLabel) opened — waiting for confirmation")
            case .failure(let failure):
                pairingLinkPrompt = .rejected(PairingConfirmation.rejectionMessage(for: failure))
                await engine.eventLog.log(
                    .warn, "Pairing link not used: \(failure.errorDescription ?? "unreadable")")
            }
        }
    }

    /// What the prompt says about `payload`, worked out when the prompt is
    /// shown rather than when the link arrived: a link that lands during the
    /// flow's final Apply is only presented once the cover is down, and by
    /// then both halves of the answer have changed — a server is applied, and
    /// accepting leads to Connections → Database, not into the flow.
    func pairingConfirmation(for payload: PairingPayload) -> PairingConfirmation {
        PairingConfirmation(
            payload: payload,
            // The *applied* server: where data goes today, not a half-typed draft.
            currentServerURL: appliedConfig.serverURL,
            currentUserID: appliedConfig.userID,
            // Always Connections → Database: the first-run flow has no database step
            // any more, so a link accepted during it waits for the flow to end and
            // lands there (`pairingAwaitsSyncTab`).
            destination: .settings)
    }

    /// The prompt's Continue. Takes the payload the prompt *displayed* and
    /// refuses anything else, for the same reason as first-one-wins above.
    ///
    /// Synchronous, like `confirmServerChange`: an alert button's action and
    /// the dismissal of its binding land in the same turn.
    func confirmPairingLink(_ payload: PairingPayload) {
        guard case .confirm(let pending) = pairingLinkPrompt, pending == payload else { return }
        pairingLinkPrompt = nil
        confirmedPairing = payload
        let label = pairingConfirmation(for: payload).serverLabel
        Task {
            await engine.eventLog.log(
                .info, "Pairing link for \(label) accepted — server details filled in, nothing applied")
        }
    }

    /// Cancel on the confirmation, or OK on the "can't be used" notice.
    func dismissPairingLink() {
        guard let prompt = pairingLinkPrompt else { return }
        pairingLinkPrompt = nil
        if case .confirm(let payload) = prompt {
            let label = pairingConfirmation(for: payload).serverLabel
            Task { await engine.eventLog.log(.info, "Pairing link for \(label) declined") }
        }
    }

    // MARK: - The PulsHealth database

    /// Whether the applied database is the PulsHealth database, paired by
    /// signing in on Connections → Database (`PulsHealthDatabase`), to a database
    /// under the viewer's domain. Derived from the applied configuration — it
    /// ends the moment the app points anywhere else — so the Connections tab and the
    /// Database screen can name it, always beside its host.
    var usesPulsHealthDatabase: Bool { PulsHealthDatabase.isSignedIn(appliedConfig) }

    /// Logs a pairing code the PulsHealth sign-in sheet handed back. Like a
    /// confirmed link it only fills Connections → Database's fields; Save & Apply
    /// applies it. The host only, never the code: it carries the token.
    func noteSignInPairing(_ payload: PairingPayload) {
        let label = pairingConfirmation(for: payload).serverLabel
        Task {
            await engine.eventLog.log(
                .info, "Signed in to the PulsHealth database (\(label)) — details filled in, nothing applied")
        }
    }

    /// True while an accepted link is waiting for Connections → Database, i.e. the
    /// first-run flow is not the one that should take it. RootView switches to
    /// the Connections tab and pushes the Database screen on this.
    var pairingAwaitsSyncTab: Bool { confirmedPairing != nil && !showsOnboarding }

    /// One-shot: the screen that fills its fields from the payload takes it.
        func takeConfirmedPairing() -> PairingPayload? {
        defer { confirmedPairing = nil }
        return confirmedPairing
    }

    // MARK: - Staged Sync changes

    /// True while the Connections tab's draft differs from what's applied to the
    /// engine. Scoped to the fields its pickers edit (raw types, aggregates,
    /// workout routes) so Settings-only edits don't trip the Apply bar. Drives
    /// the pending-changes bar on the Connections tab.
    var hasPendingChanges: Bool {
        config.enabledTypes != appliedConfig.enabledTypes
            || config.aggregates != appliedConfig.aggregates
            || config.includeWorkoutRoutes != appliedConfig.includeWorkoutRoutes
            || config.includeWorkoutEnhancedData != appliedConfig.includeWorkoutEnhancedData
    }

    /// The Settings twin of `hasPendingChanges`: true while a field Settings
    /// or its User page edits differs from what's applied. Settings shows its
    /// Save & Apply only then — including for User edits left unsaved when
    /// that page was popped.
    var hasPendingSettingsChanges: Bool {
        config.startDate != appliedConfig.startDate
            || config.maxConcurrentTypes != appliedConfig.maxConcurrentTypes
            || config.batchSize != appliedConfig.batchSize
            || config.userID != appliedConfig.userID
            || config.userName != appliedConfig.userName
            || config.userEmail != appliedConfig.userEmail
            || config.userDateOfBirth != appliedConfig.userDateOfBirth
            || config.userBiologicalSex != appliedConfig.userBiologicalSex
    }

    /// Short description of what's staged, e.g. "2 raw types · 1 aggregated
    /// type": a type counts once however many of its aggregates changed.
    var pendingChangesSummary: String {
        var parts: [String] = []
        let rawDelta = config.enabledTypes.symmetricDifference(appliedConfig.enabledTypes).count
        if rawDelta > 0 {
            parts.append("\(rawDelta) raw type\(rawDelta == 1 ? "" : "s")")
        }
        let aggregated = AggregateList.changedTypes(from: appliedConfig.aggregates, to: config.aggregates).count
        if aggregated > 0 {
            parts.append("\(aggregated) aggregated type\(aggregated == 1 ? "" : "s")")
        }
        if config.includeWorkoutRoutes != appliedConfig.includeWorkoutRoutes {
            parts.append("workout routes")
        }
        if config.includeWorkoutEnhancedData != appliedConfig.includeWorkoutEnhancedData {
            parts.append("enhanced workout data")
        }
        return parts.isEmpty ? "configuration" : parts.joined(separator: " · ")
    }

    /// Commits the Connections tab's staged draft: pushes it to the engine and starts
    /// backfilling newly enabled types/aggregates. Mirrors Settings' Save & Apply.
    func applyChanges() async {
        await applyConfiguration(syncNewTypes: true)
    }

    /// Validates a user ID edit: a UUID in any case or nil. Normalized to
    /// lowercase to match `PulsDefaultUser.id`; the server treats the ID
    /// case-insensitively but the stored identity compares lowercased.
    nonisolated static func normalizedUserID(_ text: String) -> String? {
        UUID(uuidString: text.trimmingCharacters(in: .whitespacesAndNewlines))
            .map { $0.uuidString.lowercased() }
    }

    /// Reverts the staged draft back to what's currently applied.
    func discardChanges() {
        isSettingUpInitialSync = false
        config = appliedConfig
    }

    func syncNow(trigger: String) async {
        // A cold launch's `.active` transition can land before `start()` has
        // loaded the persisted config, in which case the guard below would see
        // the empty default and skip the launch sync.
        await start()
        if trigger == "foreground" {
            await subscriptions.beginForegroundVisit()
            // Off the sync's critical path: capabilities only gate UI.
            Task { await refreshServerCapabilities() }
        }
        // Server or not: Explore and Export read under the same limits, and
        // a widened type has to be re-swept before this sync claims it.
        await refreshReadableHistory()
        // observedTypeIdentifiers: an aggregate-only setup (no raw types) still syncs.
        // Not while a continued backfill is submitted but not yet running:
        // it is about to sweep every type itself.
        guard (await subscriptions.currentPolicy()).allows(appliedConfig) else {
            if trigger != "foreground" { showPro(syncProContext) }
            return
        }
        guard !isUpdatingConnection, !isSyncingAll, !continuedBackfillPending, config.serverURL != nil,
              !config.observedTypeIdentifiers.isEmpty else { return }
        isSyncingAll = true
        defer { isSyncingAll = false }
        // "foreground" = scenePhase became active; everything else (Sync Now,
        // pull-to-refresh) is user-driven.
        let wakeTrigger: WakeTrigger = trigger == "foreground" ? .foreground : .manual
        let wake = await engine.beginWake(wakeTrigger, detail: trigger)
        // Leaving the app mid-sync used to freeze it where it stood; this buys
        // the run iOS's background grace period and ends it cleanly after.
        let finished = await BackgroundExecution.run("PulsHealth sync") { [engine] in
            await WakeScope.$current.withValue(wake) {
                await engine.syncAllEnabled(reason: .incremental)
            }
        }
        await engine.finishWake(wake, outcome: finished ? .completed : .expired)
    }

    func startBackfill() async {
        guard (await subscriptions.currentPolicy()).allows(appliedConfig) else { showPro(syncProContext); return }
        guard !isUpdatingConnection, !dataRequests.isBusy else { return }
        guard !isSyncingAll else { return }
        // A continued backfill submitted or running already sweeps every type;
        // a second one would run alongside it (the button is disabled on
        // `backfillActive` too — this is the model's own guard).
        guard !continuedBackfillPending, typesBackfilling == 0 else {
            lastErrorMessage = "A backfill is already running. It continues in the background; its progress is on the Connections tab."
            return
        }
        // iOS 26: run as a continued-processing task so the backfill keeps going
        // with system progress UI if the user backgrounds the app (that path
        // records its own wake).
        if #available(iOS 26.0, *), submitContinuedBackfill() {
            return
        }
        isSyncingAll = true
        defer { isSyncingAll = false }
        let wake = await engine.beginWake(.manual, detail: "foreground backfill")
        let finished = await BackgroundExecution.run("PulsHealth backfill") { [engine] in
            await WakeScope.$current.withValue(wake) {
                await engine.syncAllEnabled(reason: .backfill)
            }
        }
        await engine.finishWake(wake, outcome: finished ? .completed : .expired)
    }

    func syncOne(_ identifier: String) async {
        guard !isUpdatingConnection else { return }
        if HealthTypeCatalog.isActivitySummary(identifier) {
            await engine.syncActivitySummary(reason: .manual)
        } else {
            await engine.sync(type: identifier, reason: .manual)
        }
    }

    /// Pull /v1/stats so type detail screens can confirm device and server agree.
    func refreshServerStats() async {
        let generation = connectionGeneration
        do {
            let stats = try await engine.serverStats()
            guard generation == connectionGeneration else { return }
            serverStats = Dictionary(
                stats.map { ($0.type, $0) }, uniquingKeysWith: { a, _ in a })
            serverStatsError = nil
        } catch {
            guard generation == connectionGeneration else { return }
            serverStatsError = error.localizedDescription
        }
    }

    func reconcile(_ identifier: String) async {
        guard !isUpdatingConnection, !reconciling.contains(identifier) else { return }
        reconciling.insert(identifier)
        defer { reconciling.remove(identifier) }
        do {
            _ = try await engine.reconcile(type: identifier)
            await refreshServerStats()
            await refresh()
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    /// Clears both the engine's persisted ring buffer and the on-screen list —
    /// the list is a separate array fed by the event stream, so clearing only
    /// the actor left the activity log unchanged until the next launch.
    func clearEvents() async {
        await engine.eventLog.clear()
        events = []
    }

    /// True while any raw type, aggregate, or the rings are mid-run. Gates the
    /// reset buttons: a reset under a running sync is silently undone by that
    /// run's next state write (see `HealthSyncEngine.resetType`).
    var anySyncActive: Bool {
        statuses.contains { $0.activity != .idle }
    }

    /// True while a backfill is running by any path — the in-app one
    /// (`isSyncingAll`) or the iOS 26 continued-processing task, which runs
    /// outside this model and only shows up through the engine's activities.
    var backfillActive: Bool {
        isSyncingAll || continuedBackfillPending || typesBackfilling > 0
    }

    // MARK: - Continued backfill (iOS 26)

    /// How long a submitted continued backfill may take to show up at all
    /// (a wake record) before the pending flag is dropped. The request uses
    /// the `.fail` strategy, so iOS either runs it at once or refuses the
    /// submission; this only keeps a task iOS dropped without a word from
    /// disabling Sync Now for the rest of the session.
    private static let continuedBackfillLaunchTimeout: Duration = .seconds(120)

    /// Submits the continued-processing backfill and marks it pending. False,
    /// and nothing marked, when iOS refuses it — the caller then runs the
    /// backfill in the app instead.
    @available(iOS 26.0, *)
    private func submitContinuedBackfill() -> Bool {
        let submittedAt = Date()
        guard scheduler.startContinuedBackfill() else { return false }
        continuedBackfillPending = true
        continuedBackfillSubmittedAt = submittedAt
        Task { [weak self] in
            try? await Task.sleep(for: AppModel.continuedBackfillLaunchTimeout)
            guard let self, self.continuedBackfillSubmittedAt == submittedAt else { return }
            await self.refresh()
            self.settleContinuedBackfillPending(launchTimedOut: true)
        }
        return true
    }

    /// Drops `continuedBackfillPending` once the continued backfill has shown
    /// up: a type is backfilling, or its wake (started after the submission)
    /// has ended, or — after the launch timeout — it never recorded a wake.
    /// A wake still running with no type backfilling yet (the rings and
    /// aggregate phases come first) keeps it pending.
    private func settleContinuedBackfillPending(launchTimedOut: Bool) {
        guard continuedBackfillPending, let submittedAt = continuedBackfillSubmittedAt else { return }
        let runs = wakeRecords.filter { $0.trigger == .backgroundContinued && $0.startedAt >= submittedAt }
        let ended = runs.contains { $0.outcome != .running }
        let neverLaunched = launchTimedOut && runs.isEmpty
        guard typesBackfilling > 0 || ended || neverLaunched else { return }
        continuedBackfillPending = false
        continuedBackfillSubmittedAt = nil
    }

    func resetType(_ identifier: String) async {
        let name = HealthTypeCatalog.descriptor(for: identifier)?.displayName ?? identifier
        guard await engine.resetType(identifier) else {
            lastErrorMessage = "\(name) is syncing right now. Wait for it to finish, then reset."
            return
        }
        await engine.eventLog.log(
            .warn, type: identifier,
            HealthTypeCatalog.isActivitySummary(identifier)
                ? "Activity rings reset — next sync recomputes from the start date"
                : "Anchor reset — next sync re-exports from start date")
        await refresh()
    }

    func resetAll() async {
        guard await engine.resetAll() else {
            lastErrorMessage = "A sync is in progress. Wait for it to finish, then reset."
            return
        }
        await engine.eventLog.log(.warn, "All anchors reset")
        await refresh()
    }

    // MARK: - Server capabilities

    /// Reconciliation compares `GET /v1/digest` and `GET /v1/uuids`; both must
    /// be advertised. Unknown capabilities hide the controls.
    var serverSupportsReconciliation: Bool {
        serverCapabilities?.supportsReconciliation ?? false
    }

    /// The per-type "Server" rows come from `GET /v1/stats`.
    var serverSupportsStats: Bool {
        serverCapabilities?.supportsStats ?? false
    }

    /// Re-reads the configured server's capabilities. A definitive "no such
    /// endpoint" (404/405, or a body that is not capabilities JSON) clears the
    /// last answer; a transient failure (offline, 5xx) keeps it, so a flaky
    /// network does not make the reconciliation controls flicker.
    func refreshServerCapabilities() async {
        let generation = connectionGeneration
        let target = appliedConfig
        guard target.serverURL != nil, target.authToken != nil else {
            serverCapabilities = nil
            return
        }
        let capabilities: ServerCapabilities?
        do {
            capabilities = try await capabilitiesReader.serverCapabilities()
        } catch TransportError.serverError(let status, _) where status == 404 || status == 405 {
            capabilities = nil
        } catch is DecodingError {
            capabilities = nil
        } catch {
            // Transient: keep the last known capabilities.
            return
        }
        guard generation == connectionGeneration,
              appliedConfig.serverURL == target.serverURL,
              appliedConfig.authToken == target.authToken,
              appliedConfig.userID == target.userID else { return }
        serverCapabilities = capabilities
    }

    /// Tests a server URL + token *without saving them* — the Settings screen
    /// calls this with the entered, not-yet-applied values. Nothing is
    /// persisted, and capabilities of an unapplied destination never affect
    /// the feature gates for the database that is actually syncing.
    ///
    /// `userID` is the one the entered values would sync as — the draft's,
    /// unless a pairing code staged a different one alongside them
    /// (`ServerFieldsDraft.connectionTestUserID`).
    func testConnection(url: URL, token: String, userID: String? = nil, session: URLSession? = nil) async -> ConnectionTestResult {
        guard !isUpdatingConnection else {
            return .unreachable("The database connection is changing. Wait for it to finish, then test again.")
        }
        activeConnectionTests += 1
        defer { activeConnectionTests -= 1 }
        let generation = connectionGeneration
        let testedUserID = userID ?? config.userID
        let deviceID = await engine.store.deviceID
        let tester = ConnectionTester(
            baseURL: url, authToken: token, userID: testedUserID, deviceID: deviceID, session: session)
        let result = await tester.run()
        if generation == connectionGeneration {
            lastConnectionTest = ConnectionTestRecord(url: url, result: result, at: Date())
        }
        return result
    }

    // MARK: - Aggregates

    // Edits to the Sync draft's aggregates go through `editAggregates(.sync)`
    // (Aggregates/AggregateScope.swift), shared with the export's.

    /// Clears the watermark so the next sync recomputes the whole series.
    func resetAggregate(id: UUID) async {
        let aggregate = config.aggregates.first { $0.id == id }
        guard await engine.resetAggregate(configID: id) else {
            lastErrorMessage = "\(aggregate?.label ?? "This aggregate") is being computed right now. Wait for it to finish, then recompute."
            return
        }
        await engine.eventLog.log(
            .warn, type: aggregate?.typeIdentifier,
            "Aggregate \(aggregate.map { $0.label.lowercasedFirst } ?? id.uuidString) reset — the next sync computes it from the start")
        await refresh()
    }

    func syncAggregate(id: UUID) {
        Task { await engine.syncAggregate(configID: id, reason: .manual) }
    }

    /// Remove every stored type profile. These are summaries, never samples.
    func deleteAnalysis() async {
        await explore.deleteAll()
        await engine.eventLog.log(.info, "Stored type analyses deleted")
    }

    // MARK: - Derived totals for the Explore and Connections tabs

    var totalSamples: Int { statuses.reduce(0) { $0 + $1.state.totalSamplesExported } }
    var totalBytes: Int { statuses.reduce(0) { $0 + $1.state.totalBytesUploaded } }
    var typesBackfilling: Int { statuses.filter { $0.activity == .backfilling }.count }
    var typesFailed: Int { statuses.filter { $0.state.lastError != nil }.count }
    var backfillRemaining: TimeInterval? {
        let remaining = statuses.compactMap(\.estimatedSecondsRemaining)
        return remaining.isEmpty ? nil : remaining.max()
    }
    /// Whether there is anything to sync and somewhere to sync it — on the
    /// *applied* configuration, which is what the engine runs on. The draft
    /// used to decide this, so a URL typed but not yet saved lit Sync Now
    /// against a server the engine had never been given.
    var configured: Bool {
        appliedConfig.serverURL != nil && !appliedConfig.observedTypeIdentifiers.isEmpty
    }
}
