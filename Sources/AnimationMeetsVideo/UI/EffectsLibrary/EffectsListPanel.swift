import AppKit
import SwiftUI

/// The effects that can be added, grouped by category: a tab of the
/// Effects Library at the right end of the timeline. Effects are dragged
/// onto a clip or into the stack in the effects panel, or double-clicked
/// to add them to the selected clip. Text and the shapes aren't here:
/// they make clips of their own, from the browser's Generators tab. A
/// field over them finds one by its name or its category's (`EffectSearch`).
struct EffectsListPanel: View {
    @Binding var project: EditingProject
    let timelineID: UUID
    let selection: TimelineSelection?
    let state: EffectsPanelState
    /// Which packages' kernels don't compile, as found after launch.
    var packageStatus = EffectPackageStatus.shared
    /// What is typed in the search field.
    @State var typed = ""

    private var search: EffectSearch { EffectSearch(typed) }

    var body: some View {
        // Read so a package installed while the app runs is listed.
        let _ = packageStatus.revision
        let search = search
        let found = Self.kinds.filter(search.matches)
        VStack(alignment: .leading, spacing: 0) {
            PanelSearchField(label: "Search effects by name or category", prompt: "Name or category", text: $typed)
                .padding(.horizontal, Design.Space.group - 2)
                .padding(.vertical, Design.Space.step)
                .background(Design.Surface.base.color)
            ScrollView {
                VStack(alignment: .leading, spacing: Design.Space.close) {
                    if found.isEmpty { nothingFound }
                    ForEach(EffectCategory.allCases) { category in
                        let kinds = found.filter { $0.category == category }
                        if !kinds.isEmpty {
                            Text(category.name)
                                .font(Design.Typeface.groupTitle)
                                .foregroundStyle(Design.textSecondary)
                                .accessibilityAddTraits(.isHeader)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 6)], alignment: .leading, spacing: 6) {
                                ForEach(kinds) { kind in
                                    // The double-click goes inside the drag: on
                                    // the outside its tap gesture takes the mouse
                                    // down first, and the chip never starts a drag.
                                    let waiting = Self.waitingForApproval(kind)
                                    EffectLibraryChip(
                                        kind: kind, problem: packageStatus.kernelProblems[kind.rawValue], waitsForApproval: waiting != nil
                                    )
                                        .onTapGesture(count: 2) { addToSelectedClip(kind) }
                                        .draggable(EffectDragPayload(kind: kind)) { EffectLibraryChip(kind: kind) }
                                        .contextMenu {
                                            if let waiting {
                                                Button("Approve\u{2026}") { NewEffectPackagePrompt.shared.askApproval(for: waiting) }
                                            }
                                            if let package = kind.definition.package {
                                                Button("Make a Package from This") { NewEffectPackagePrompt.shared.copy(package) }
                                            }
                                        }
                                        .accessibilityAction(named: "Add to the selected clip") { addToSelectedClip(kind) }
                                        .accessibilityActions {
                                            if let waiting {
                                                Button("Approve") { NewEffectPackagePrompt.shared.askApproval(for: waiting) }
                                            }
                                        }
                                        .accessibilityAction(named: "Make a Package from This") {
                                            if let package = kind.definition.package { NewEffectPackagePrompt.shared.copy(package) }
                                        }
                                }
                            }
                        }
                    }
                    waitingPackages
                    problems
                }
                .padding(Design.Space.group)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .sunken(.sunken)
            .contextMenu {
                Button("New Effect Package…") { NewEffectPackagePrompt.shared.ask() }
                Button("Show Effects Folder") { NewEffectPackagePrompt.showEffectsFolder() }
            }
            .accessibilityAction(named: "New Effect Package") { NewEffectPackagePrompt.shared.ask() }
            .accessibilityAction(named: "Show Effects Folder") { NewEffectPackagePrompt.showEffectsFolder() }

            // One line in place; where the rest is, on hover and for
            // VoiceOver, which reads the help as the hint.
            Text("Drag onto a clip, or double-click to add to the selected clip.")
                .help("Drop an effect into the effects panel's stack to put it in a place of your own. Text and shapes are in the browser's Generators tab; keyframes made from a sound, the beats or a wiggle are in Keyframe Designer…, in an effect's ⋯ menu.")
                .font(Design.Typeface.micro)
                .foregroundStyle(Design.textTertiary)
                .padding(.horizontal, Design.Space.group)
                .padding(.vertical, Design.Space.step)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Design.Surface.base.color)
                .overlay(alignment: .top) { Groove() }
        }
        .panelSurface(.base)
    }

    /// Says that nothing matches, and where what was looked for is, if
    /// another place has it.
    private var nothingFound: some View {
        VStack(alignment: .leading, spacing: Design.Space.tight) {
            Text("No effects match \u{201C}\(typed.trimmingCharacters(in: .whitespaces))\u{201D}.")
                .foregroundStyle(Design.textSecondary)
            if let elsewhere = search.elsewhere {
                Text(elsewhere).foregroundStyle(Design.textTertiary)
            }
        }
        .font(Design.Typeface.label)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    /// The package of `kind`, if it is one from outside the app not yet
    /// approved to run: listed, but its kernel not compiled.
    static func waitingForApproval(_ kind: EffectKind) -> EffectPackage? {
        kind.definition.package.flatMap { EffectApproval.shared.allows($0) ? nil : $0 }
    }

    /// The packages from outside the app waiting for approval, each with
    /// the button that asks; and a note when this launch left them out.
    @ViewBuilder
    private var waitingPackages: some View {
        let search = search
        let waiting = EffectKind.all.compactMap(Self.waitingForApproval).filter { search.matches($0.name) }
        if packageStatus.externalEffectsOff {
            Text("Effects from outside the app are off for this launch. Quit and open the app again, without holding Shift, to use them.")
                .font(Design.Typeface.micro)
                .foregroundStyle(Design.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if !waiting.isEmpty {
            Text("Waiting for Approval")
                .font(Design.Typeface.groupTitle)
                .foregroundStyle(Design.textSecondary)
                .accessibilityAddTraits(.isHeader)
            ForEach(waiting, id: \.id) { package in
                PackageApprovalRow(package: package)
            }
        }
    }

    /// The packages that couldn't be read or installed, then those whose
    /// look can't draw, each with why.
    @ViewBuilder
    private var problems: some View {
        let search = search
        let unread = EffectRegistry.current.problems.filter { search.matches($0.url.deletingPathExtension().lastPathComponent) }
        let broken = EffectKind.all.compactMap { kind in
            kind.definition.package.flatMap { package in packageStatus.kernelProblems[kind.rawValue].map { (package, $0) } }
        }.filter { search.matches($0.0.name) }
        if !unread.isEmpty || !broken.isEmpty {
            Text("Can't Be Used")
                .font(Design.Typeface.groupTitle)
                .foregroundStyle(Design.textSecondary)
                .accessibilityAddTraits(.isHeader)
            ForEach(unread) { problem in
                PackageProblemRow(name: problem.url.deletingPathExtension().lastPathComponent, message: problem.message, url: problem.url)
            }
            ForEach(broken, id: \.0.id) { package, message in
                PackageProblemRow(name: package.name, message: "Its kernel doesn't compile. \(message)", url: package.url)
            }
        }
    }

    /// What the library lists: every effect but the generators (text and
    /// the shapes), which aren't effects but clips of their own, except
    /// the Waveform, which is both, and the
    /// Keyframing ones, which are picked for a control in the Keyframe
    /// Designer (Keyframe Designer… in an effect's ⋯ menu).
    static var kinds: [EffectKind] { EffectKind.all.filter { (!$0.drawsShape || $0 == .waveform) && !$0.isKeyframing } }

    /// Adds to the selected clip, or to each of the clips picked together;
    /// a note saying why not when none is selected or none can take the
    /// effect.
    private func addToSelectedClip(_ kind: EffectKind) {
        // One from outside the app is approved before it can draw.
        if let waiting = Self.waitingForApproval(kind) {
            NewEffectPackagePrompt.shared.askApproval(for: waiting) { addToSelectedClip(kind) }
            return
        }
        let clips = state.clipsToAddTo(selection: selection, in: timelineID)
        let added = clips.map { project.addEffect(kind, toClips: $0.all, in: timelineID) } ?? [:]
        guard !added.isEmpty else {
            RefusalNotice.shared.tellUnlessJustTold(RefusalReason.addingEffect(kind, toClip: clips?.lead, in: timelineID, of: project))
            return
        }
        if let id = clips.flatMap({ added[$0.lead] }) { state.select(effect: id) }
    }
}

/// An effect in the library.
struct EffectLibraryChip: View {
    let kind: EffectKind
    /// Why its package's kernel doesn't compile, for one that can be added
    /// but leaves the picture as it is.
    var problem: String?
    /// Whether its package, from outside the app, waits for the person's
    /// approval, and leaves the picture as it is until then.
    var waitsForApproval = false

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: waitsForApproval ? Design.Symbol.awaitingApproval : problem == nil ? kind.systemImage : Design.Symbol.warning)
                .foregroundStyle(
                    problem != nil || waitsForApproval ? Design.statusWarning : isHovering ? Design.textPrimary : Design.textSecondary
                )
                .frame(width: 16)
            Text(kind.name)
                .font(Design.Typeface.label)
                .foregroundStyle(Design.textPrimary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .beveledChip(fill: isHovering ? Design.Surface.floating.color : Design.Surface.overlay.color)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .help(
            waitsForApproval
                ? "\(kind.name) is from outside the app and isn't approved to run yet. Double-click to approve it and add it to the selected clip."
                : problem.map { "\(kind.name) can't draw: its kernel doesn't compile. \($0)" }
                ?? "\(kind.name): drag onto a clip or into the stack, or double-click to add it to the selected clip"
        )
        .accessibilityValue(
            waitsForApproval ? "Waiting for approval to run" : problem == nil ? "" : "Can't draw: its kernel doesn't compile"
        )
    }
}
