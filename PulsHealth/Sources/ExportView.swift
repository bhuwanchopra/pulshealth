import SwiftUI
import PulsHealthSync

/// The Export tab: build an export (raw data types, aggregated types, a range,
/// a format, zipped or not), write it straight from Apple Health to files on the
/// phone and hand them to the share sheet. No server is involved, which is the point: this is
/// the app's whole use for someone who does not run one.
///
/// The view is a rendering of `ExportModel` and owns almost nothing: the draft,
/// the run, its result and the staged files' lifetime all live there, so
/// leaving this screen mid-export neither cancels it nor strands its files.
struct ExportView: View {
    @Environment(AppModel.self) private var model
    @State private var sharing = false
    @State private var confirmDelete = false
    @State private var confirmClearSelection = false

    var body: some View {
        List {
            if model.export.showsDraft && !model.export.isRunning {
                idleSections
            } else {
                switch model.export.state {
                case .idle: idleSections
                case .running(let progress): runningSections(progress)
                case .finished(let finished): finishedSections(finished)
                }
            }
        }
        .navigationTitle("Export")
        .toolbar {
            if case .finished = model.export.state {
                ToolbarItem(placement: .topBarTrailing) {
                    if model.export.showsDraft {
                        Button("Previous Export", systemImage: "doc.zipper") { model.export.showsDraft = false }
                    } else {
                        Button("Edit Export Draft", systemImage: "square.and.pencil") { model.export.prepareDraft() }
                    }
                }
            }
            if !model.export.isRunning {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Clear Selection", systemImage: "xmark.circle") { confirmClearSelection = true }
                        .disabled(model.exportSelection.isEmpty)
                }
            }
        }
        .alert("Clear export selection?", isPresented: $confirmClearSelection) {
            Button("Clear Selection", role: .destructive) { model.export.clearSelection() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Remove all selected data types and aggregates from this export?")
        }
        .deleteExportAlert(isPresented: $confirmDelete, export: model.export)
        .reviewRequestOpportunity(.export, blocked: sharing || confirmDelete || confirmClearSelection
            || (model.export.showsDraft && !model.exportSelection.isEmpty))
    }

    // MARK: - Idle

    @ViewBuilder private var idleSections: some View {
        if let notice = model.export.notice {
            noticeSection(notice)
        }
        dataSection
        aggregatesSection
        rangeSection
        formatSection
        exportButtonSection
    }

    private var dataSection: some View {
        @Bindable var export = model.export
        let count = export.draft.types.count
        let workouts = export.draft.types.contains(HealthTypeCatalog.workoutIdentifier)
        return Section("Raw Samples") {
            NavigationLink {
                ExportTypePickerView()
            } label: {
                HStack(spacing: 12) {
                    TypeIcon(symbol: "square.grid.2x2", color: .accentColor, size: .small)
                    Text("Data types")
                    Spacer()
                    Text(count == 0 ? "None" : "\(count) type\(count == 1 ? "" : "s")")
                        .foregroundStyle(.secondary)
                }
            }
            ForEach(HealthTypeCatalog.all.filter { export.draft.types.contains($0.identifier) }.prefix(5)) { type in
                HStack {
                    Text(type.displayName).font(.subheadline)
                    Spacer()
                    Button("Remove \(type.displayName)", systemImage: "xmark.circle") {
                        export.draft.types.remove(type.identifier)
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                }
            }
            if count > 5 {
                Text("+\(count - 5) more · edit Data types to see all")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if workouts {
                Toggle(isOn: $export.draft.includeWorkoutRoutes) {
                    HStack(spacing: 12) {
                        TypeIcon(symbol: "map.fill", color: .green, size: .small)
                        Text("Workout routes")
                    }
                }
                Toggle(isOn: $export.draft.includeWorkoutEnhancedData) {
                    HStack(spacing: 12) {
                        TypeIcon(symbol: "waveform.path.ecg", color: .pink, size: .small)
                        Text("Enhanced workout data")
                        EnhancedWorkoutInfoButton()
                    }
                }
            }
        }
    }

    /// The same Aggregates picker and type pages as Sync, over this
    /// export's draft.
    private var aggregatesSection: some View {
        let count = AggregateList(model.export.draft.aggregates).typeIdentifiers.count
        return Section {
            NavigationLink {
                AggregatesPickerView(scope: .export)
            } label: {
                HStack(spacing: 12) {
                    TypeIcon(symbol: "chart.bar.xaxis", color: .accentColor, size: .small)
                    Text("Aggregated types")
                    Spacer()
                    Text(count == 0 ? "None" : "\(count) type\(count == 1 ? "" : "s")")
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Aggregates")
        }
    }

    private var rangeSection: some View {
        @Bindable var export = model.export
        return Section {
            Picker("Range", selection: rangeChoice) {
                ForEach(RangeChoice.allCases) { choice in
                    Text(choice.title).tag(choice)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if export.draft.customRange {
                DatePicker(
                    "Start",
                    selection: Binding(
                        get: { export.draft.customStart },
                        set: { export.draft.customStart = $0; model.checkExportRangeAccess() }),
                    in: ...export.draft.lastCustomDay(),
                    displayedComponents: .date)
                DatePicker(
                    "End",
                    selection: lastDayBinding,
                    in: export.draft.customStart...,
                    displayedComponents: .date)
            }
        } header: {
            Text("Range")
        } footer: {
            if !export.draft.customRange {
                Text(rangeFootnote(export.draft.range))
            }
        }
    }

    private func rangeFootnote(_ range: ExportRange) -> String {
        if let note = range.sizeNote { return note }
        guard let start = range.startDate() else { return range.title }
        return "\(start.formatted(date: .abbreviated, time: .omitted)) to today."
    }

    private var formatSection: some View {
        @Bindable var export = model.export
        return Section {
            Picker("Format", selection: $export.draft.format) {
                ForEach([ExportFormat.csv, .json, .jsonl], id: \.self) { format in
                    Text(format.title).tag(format)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            DisclosureGroup("More options") {
                if export.draft.format == .csv {
                    Picker("Layout", selection: $export.draft.csvOptions.layout) {
                        ForEach(ExportCSVLayout.allCases) { layout in
                            Text(layout.title).tag(layout)
                        }
                    }
                    Text(export.draft.csvOptions.layout.explanation)
                        .font(.caption).foregroundStyle(.secondary)
                    Toggle("Source and device details", isOn: $export.draft.csvOptions.includeSourceDetails)
                    Toggle("Sample metadata", isOn: $export.draft.csvOptions.includeMetadata)
                    Picker("Split large tables", selection: $export.draft.csvOptions.rowsPerFile) {
                        Text("Off").tag(Int?.none)
                        Text("100,000 rows per file").tag(Int?.some(100_000))
                        Text("1,000,000 rows per file").tag(Int?.some(1_000_000))
                    }
                    Text("Details add columns to sample tables. Splitting repeats the header in each numbered file and keeps every record intact.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Toggle("Zip into one file", isOn: $export.draft.zipped)
            }
        } header: {
            Text("Files")
        } footer: {
            if let formatExplanation { Text(formatExplanation) }
        }
    }

    private var formatExplanation: String? {
        switch model.export.draft.format {
        case .csv:
            nil
        case .json:
            "JSON is one complete document. It preserves detailed health records, including source, device and metadata when available. One data file plus a manifest; ZIP packages both into one attachment."
        case .jsonl:
            "JSONL has one JSON object per line, useful for processing large exports. It preserves the same detailed data as JSON. One data file plus a manifest; ZIP packages both into one attachment."
        }
    }

    private var layoutIssue: String? {
        guard model.export.draft.format == .csv,
              model.export.draft.csvOptions.layout == .dailySummary else { return nil }
        return model.export.draft.csvOptions.validationIssue(for: model.export.draft.selection())
    }

    private var exportButtonSection: some View {
        let selection = model.exportSelection
        return Section {
            Button {
                model.startExport()
            } label: {
                Text("Create Export").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            .disabled(selection.isEmpty || model.exportBlockedByBackfill || layoutIssue != nil)
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if let layoutIssue { Text(layoutIssue).foregroundStyle(.orange) }
            }
        }
    }

    /// The segmented picker's choices: the presets, then Custom.
    private enum RangeChoice: Hashable, CaseIterable, Identifiable {
        case preset(ExportRange)
        case custom

        static let allCases: [RangeChoice] = ExportRange.allCases.map { .preset($0) } + [.custom]

        var id: String {
            switch self {
            case .preset(let range): range.rawValue
            case .custom: "custom"
            }
        }

        /// Short, so five fit on a phone.
        var title: String {
            switch self {
            case .preset(.last30Days): "30 days"
            case .preset(.last90Days): "90 days"
            case .preset(.lastYear): "Year"
            case .preset(.allTime): "All"
            case .custom: "Custom"
            }
        }
    }

    private var rangeChoice: Binding<RangeChoice> {
        Binding(
            get: { model.export.draft.customRange ? .custom : .preset(model.export.draft.range) },
            set: { choice in
                switch choice {
                case .preset(let range):
                    model.export.draft.customRange = false
                    model.export.draft.range = range
                case .custom:
                    model.export.draft.customRange = true
                }
                model.checkExportRangeAccess()
            }
        )
    }

    /// The End picker shows the last day included; the draft stores the
    /// exclusive instant after it.
    private var lastDayBinding: Binding<Date> {
        Binding(
            get: { model.export.draft.lastCustomDay() },
            set: { model.export.draft.setLastCustomDay($0) }
        )
    }

    @ViewBuilder private func noticeSection(_ notice: ExportModel.Notice) -> some View {
        Section {
            switch notice {
            case .cancelled:
                Label("Export cancelled. Nothing was kept.", systemImage: "xmark.circle")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            case .failed(let copy):
                VStack(alignment: .leading, spacing: 8) {
                    Label(copy.title, systemImage: "exclamationmark.triangle.fill")
                        .font(.headline)
                        .foregroundStyle(.orange)
                    Text(copy.message)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    ForEach(Array(copy.issues.prefix(Self.issueLimit).enumerated()), id: \.offset) { _, issue in
                        IssueRow(issue: issue)
                    }
                    if copy.issues.count > Self.issueLimit {
                        Text("and \(copy.issues.count - Self.issueLimit) more.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if copy.suggestion == .healthAccess {
                        // The app's own page in Settings; Health permissions
                        // have no deep link of their own, and the message
                        // above names the path.
                        Button("Open Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    // MARK: - Running

    @ViewBuilder private func runningSections(_ progress: ExportProgress) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Label("Creating your export", systemImage: "doc.badge.arrow.up")
                    .font(.title3.weight(.semibold))
                Text("\(model.export.draft.format.title)\(model.export.draft.zipped ? " · ZIP" : "") · \(model.export.draft.rangeLabel())")
                    .font(.subheadline).foregroundStyle(.secondary)
                Text("\(model.exportSelection.typeCount) raw types · \(model.exportSelection.aggregateCount) aggregates")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(.vertical, 6)
        }
        CardSection("Progress") {
            ProgressBanner(
                title: progress.phase.label,
                subtitle: progress.currentType.map {
                    HealthTypeCatalog.descriptor(for: $0)?.displayName ?? $0
                } ?? "Working on your selected health data",
                reservesSubtitleSpace: true,
                fraction: nil)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                StatTile(label: model.export.draft.format == .csv && model.export.draft.csvOptions.layout == .dailySummary
                         ? "Records processed" : "Rows written", value: progress.rowsWritten.formatted())
                StatTile(label: "File size", value: Int(progress.bytesWritten).byteString)
            }
            Text(progressContext(progress.phase))
                .font(.caption).foregroundStyle(.secondary)
                .lineLimit(3, reservesSpace: true)
        }
        Section {
            Label("Your screen stays awake during export", systemImage: "iphone")
                .font(.footnote).foregroundStyle(.secondary)
            Button("Cancel Export", role: .destructive) { model.export.cancel() }
        } footer: {
            Text("Keep PulsHealth open. Your files will be ready to share or save when this finishes.")
        }
    }

    private func progressContext(_ phase: ExportProgress.Phase) -> String {
        switch phase {
        case .preparing: "Preparing your selection and files on this iPhone."
        case .activity: "Reading daily Move, Exercise, and Stand rings from Apple Health."
        case .samples: "Reading your selected data from Apple Health. Several types can be processed together."
        case .aggregates: "Computing summaries using your chosen functions, intervals, and devices."
        case .workoutRoutes: "Adding location points for your selected workouts."
        case .workoutStreams: "Adding detailed measurements recorded during workouts."
        case .finishing: "Finishing the data files and export summary."
        case .archiving: "Packing your files into a ZIP for sharing."
        }
    }

    // MARK: - Finished

    @ViewBuilder private func finishedSections(_ finished: ExportModel.Finished) -> some View {
        let result = finished.result
        let selection = finished.draft.selection()

        CardSection(
            result.isComplete
                ? (result.notRepresented.isEmpty && result.warnings.isEmpty ? "Export complete" : "Exported with omissions")
                : "Export incomplete",
            subtitle: result.isComplete
                ? nil
                : "Some of the selection could not be read, so these files are not all of your data. What is missing is listed below and recorded in the manifest file."
        ) {
            Image(systemName: result.isComplete && result.notRepresented.isEmpty && result.warnings.isEmpty
                  ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.title2)
                .foregroundStyle(result.isComplete && result.notRepresented.isEmpty && result.warnings.isEmpty ? Color.green : .orange)
                .accessibilityHidden(true)
        } content: {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                StatTile(label: "Rows", value: result.writtenRows.formatted())
                StatTile(
                    label: "Size", value: Int(result.totalBytes).byteString,
                    footnote: result.archive.map { "\(Int($0.contentBytes).byteString) unzipped" })
                StatTile(label: "Took", value: result.duration.shortDuration)
                // For a zip, the files inside it: the archive is one file of
                // the format, not a new format.
                StatTile(
                    label: "Files", value: "\(result.archive?.entries.count ?? result.files.count)",
                    unit: result.format.title,
                    footnote: result.archive == nil ? nil : "in one ZIP")
            }
            VStack(alignment: .leading, spacing: 6) {
                detailRow("Range", finished.rangeLabel)
                if result.format == .csv { detailRow("Layout", finished.draft.csvOptions.layout.title) }
                detailRow("Data types", "\(selection.types.count)")
                if !selection.aggregates.isEmpty {
                    detailRow("Aggregates", "\(selection.aggregates.count)")
                }
                if selection.types.contains(HealthTypeCatalog.workoutIdentifier) {
                    if selection.includeWorkoutRoutes { detailRow("Workout routes", "Included") }
                    if selection.includeWorkoutEnhancedData { detailRow("Enhanced workout data", "Included") }
                }
            }
        }

        shareSection(finished)

        // Written rows, not `rowCounts`: what CSV has no file for is listed
        // below as left out, and must not also be listed here as exported.
        let written = ExportDataset.allCases.filter { result.writtenRowCounts[$0, default: 0] > 0 }
        if !written.isEmpty {
            CardSection("What's in it") {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(written, id: \.self) { dataset in
                        detailRow(dataset.displayName, result.writtenRowCounts[dataset, default: 0].formatted())
                    }
                }
            }
        }

        if !result.isComplete {
            Section {
                // iOS 27 limited history access: read in full, but only from
                // a recent date. One row for all of them — a permission
                // sheet limits every type it lists to the same date.
                if let limited = LimitedHistorySummary(result.limitedHistory) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(limited.typesText): only from \(limited.latest.formatted(date: .abbreviated, time: .omitted))")
                            .font(.subheadline)
                        Text("Health access is limited to recent history, so iOS let PulsHealth read nothing older. Give each type Full Access under Settings → Privacy & Security → Health → PulsHealth, then export again.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                ForEach(Array(result.failures.prefix(Self.issueLimit).enumerated()), id: \.offset) { _, issue in
                    IssueRow(issue: issue)
                }
                if result.failures.count > Self.issueLimit {
                    Text("and \(result.failures.count - Self.issueLimit) more, all listed in the manifest file.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(result.unmappableSamples.sorted(by: { $0.key < $1.key }), id: \.key) { type, count in
                    IssueRow(issue: ExportIssue(
                        type: type,
                        message: "\(count.formatted()) sample\(count == 1 ? "" : "s") could not be converted to the type's unit and are in no file. This is a bug in PulsHealth. Please report it."))
                }
            } header: {
                Text("Not exported")
            } footer: {
                if result.failures.isEmpty && result.unmappableSamples.isEmpty {
                    // Only the limited history above: nothing failed.
                    EmptyView()
                } else if finished.wasBackgrounded {
                    Text("PulsHealth left the foreground during this export. If the iPhone locked, Health data became unreadable from that moment, which is the usual cause of the failures above. Keep the app open and export again.")
                } else {
                    Text("A type iOS never showed in the Health permission sheet fails here too. Check Settings → Privacy & Security → Health → PulsHealth, then export again.")
                }
            }
        }

        let left = ExportDataset.allCases.filter { result.notRepresented[$0, default: 0] > 0 }
        if !left.isEmpty {
            CardSection(
                "Not in a CSV export",
                subtitle: "These have no spreadsheet shape, so CSV leaves them out. Export as JSON or JSONL to include them."
            ) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(left, id: \.self) { dataset in
                        detailRow(dataset.displayName, result.notRepresented[dataset, default: 0].formatted())
                    }
                }
            }
        }

        if !result.warnings.isEmpty {
            Section {
                DisclosureGroup("\(result.warnings.count) warning\(result.warnings.count == 1 ? "" : "s")") {
                    ForEach(Array(result.warnings.enumerated()), id: \.offset) { _, issue in
                        IssueRow(issue: issue)
                    }
                }
            } footer: {
                Text("Exported, with a caveat. For example a workout whose route could not be read.")
            }
        }
    }

    private func detailRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.subheadline)
            Spacer()
            Text(value)
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func shareSection(_ finished: ExportModel.Finished) -> some View {
        if finished.filesRemoved {
            Section {
                Label("Shared. The staged copy was removed from this iPhone.", systemImage: "checkmark.circle")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button("New Export") { model.export.discard() }
            }
        } else {
            Section {
                Button {
                    sharing = true
                } label: {
                    Label("Share or Save to Files", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowSeparator(.hidden)
                // Not `ShareLink`: it has no completion callback, and the
                // promise that the staged files go once they have been shared
                // needs one (`ActivitySheet`).
                .background(
                    ActivitySheet(isPresented: $sharing, items: finished.result.files) { completed in
                        let qualifies = completed && finished.result.isComplete
                            && finished.result.writtenRows > 0 && !finished.filesRemoved
                        model.export.shareFinished(completed: completed)
                        if qualifies { model.reviews.offer(.export) }
                    })
            }
            // Its own section: under the clear row above, a second row would
            // draw as a card with its top corners cut off.
            Section {
                Button("Delete Export", role: .destructive) { confirmDelete = true }
                    .frame(maxWidth: .infinity)
            }
        }
    }

    /// Rows shown before "and N more". A selection of eighty types that all
    /// fail the same way (a locked phone) should not push Share off the screen.
    private static let issueLimit = 8
}

extension View {
    /// The confirmation before a staged export's files are deleted: the
    /// Export deletion actions ask the same
    /// question and do the same thing (`ExportModel.discard`).
    @MainActor
    func deleteExportAlert(isPresented: Binding<Bool>, export: ExportModel) -> some View {
        alert("Delete this export?", isPresented: isPresented) {
            Button("Delete", role: .destructive) { export.discard() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Removes the exported files from this iPhone. Copies you already saved or sent elsewhere are not affected.")
        }
    }
}

/// The ⓘ beside the Enhanced workout data toggle: what the switch adds, in a
/// popover, so the row itself stays one line.
private struct EnhancedWorkoutInfoButton: View {
    @State private var showing = false

    var body: some View {
        Button {
            showing = true
        } label: {
            Image(systemName: "info.circle")
                .foregroundStyle(Color.accentColor)
        }
        // Borderless, or the list row takes the tap and the popover never opens.
        .buttonStyle(.borderless)
        .accessibilityLabel("About enhanced workout data")
        .popover(isPresented: $showing) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Enhanced workout data").font(.headline)
                Text("Adds what was recorded during each workout, not just its totals:")
                VStack(alignment: .leading, spacing: 8) {
                    item("waveform.path.ecg", "Heart rate, power, cadence and speed over time")
                    item("flag.checkered", "Laps and segments")
                    item("chart.bar", "Minimum, average and maximum of each")
                    item("figure.run", "Each leg of a multisport workout")
                }
                Text("Makes the export larger.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(20)
            .frame(width: 320)
            .presentationCompactAdaptation(.popover)
        }
    }

    /// One bullet: the symbols differ in width, so each gets the same column.
    private func item(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .frame(width: 22)
            Text(text)
        }
        .font(.subheadline)
    }
}

/// One failure or warning: the type's name, then the reason.
private struct IssueRow: View {
    let issue: ExportIssue

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let name = issue.typeDisplayName {
                Text(name).font(.subheadline)
            }
            Text(issue.message)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// `UIActivityViewController`, presented from an invisible anchor behind the
/// Share button.
///
/// SwiftUI's `ShareLink` would be less code, but it never says what happened:
/// there is no callback when the sheet closes, let alone whether anything was
/// done with the files. `completionWithItemsHandler` reports both, and
/// `completed == true` is the only signal the app gets that the files have
/// been handed over and the staged copy can go.
///
/// Presented by a child view controller rather than wrapped in `.sheet`: a
/// share sheet inside a SwiftUI sheet is a sheet in a sheet, and on iPad —
/// which the app ships for — it must be a popover with a source view, or UIKit
/// raises an exception. The anchor supplies that view.
struct ActivitySheet: UIViewControllerRepresentable {
    @Binding var isPresented: Bool
    let items: [URL]
    let onFinish: (_ completed: Bool) -> Void

    func makeUIViewController(context: Context) -> UIViewController {
        let anchor = UIViewController()
        anchor.view.backgroundColor = .clear
        anchor.view.isUserInteractionEnabled = false
        return anchor
    }

    func updateUIViewController(_ anchor: UIViewController, context: Context) {
        // SwiftUI calls this for any state change; present once per request.
        guard isPresented, anchor.presentedViewController == nil, anchor.view.window != nil else { return }
        let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
        // Copy would put a file URL on the pasteboard and report success; the
        // staged file is then deleted and the paste finds nothing. It is also
        // the one activity that would park health data on a clipboard other
        // devices can read.
        sheet.excludedActivityTypes = [.copyToPasteboard]
        sheet.popoverPresentationController?.sourceView = anchor.view
        sheet.popoverPresentationController?.sourceRect = anchor.view.bounds
        let isPresented = $isPresented
        let onFinish = onFinish
        sheet.completionWithItemsHandler = { _, completed, _, _ in
            // Called for every way the sheet closes, a swipe-away included
            // (`completed == false`), and only after the chosen activity has
            // finished with the items.
            MainActor.assumeIsolated {
                isPresented.wrappedValue = false
                onFinish(completed)
            }
        }
        anchor.present(sheet, animated: true)
    }
}
