import SwiftUI

/// Present the team configuration and its exact generated prompt side by side.
struct TeamPromptView: View {
    @Environment(\.dismiss) private var dismiss
    @State var profile: TeamProfile
    let width: CGFloat
    var routineName: String? = nil
    @State private var showAdditionalInstructions = false
    @State private var compactPage = "Priorities"
    @State private var reviewPage = "Allocation"
    @State private var collapsedGroups: Set<String> = []
    let onUse: (TeamProfile) -> Void
    private let disciplineGroups = ["Engineering", "Product experience", "Presentation & delivery"]

    private var matchingPreset: TeamPreset? {
        TeamPreset.allCases.first { preset in
            TeamDiscipline.allCases.allSatisfy { profile.priority($0) == (preset.weights[$0.rawValue] ?? 0) }
        }
    }

    var body: some View {
        let prompt = profile.prompt
        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Team prompt generator").font(.title2.bold())
                Text("Choose a focus, tune priorities, then review the exact instructions sent to your routine.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            GeometryReader { geometry in
                if geometry.size.width >= 860 {
                    HSplitView {
                        settings.padding(.trailing, 12).frame(minWidth: 475, idealWidth: 510)
                        preview(prompt: prompt).padding(.leading, 12).frame(minWidth: 350, idealWidth: 440)
                    }
                } else {
                    VStack(spacing: 10) {
                        Picker("Team prompt", selection: $compactPage) {
                            Text("Priorities").tag("Priorities")
                            Text("Prompt preview").tag("Prompt preview")
                        }.pickerStyle(.segmented).labelsHidden()
                        if compactPage == "Priorities" {
                            settings
                        } else {
                            preview(prompt: prompt)
                        }
                    }
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        selectionSummary
                        Spacer(minLength: 8)
                        footerActions(prompt: prompt)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        selectionSummary
                        HStack { Spacer(); footerActions(prompt: prompt) }
                    }
                }
                Text(routineName.map { "Use prompt replaces the instructions in the draft for “\($0)”. Review them before saving or running." }
                     ?? "Use prompt creates a new routine draft. Review its name and instructions before saving or running.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }.padding(22).frame(width: width).frame(minHeight: 530, idealHeight: 710)
            .onAppear {
                showAdditionalInstructions = !profile.additionalInstructions.isEmpty
                collapseInactiveGroups()
            }
    }

    /// Report the configured team without implying all specialists will run.
    private var selectionSummary: some View {
        Label(profile.isValid ? "\(profile.active.count) enabled · Up to \(profile.agentLimit) specialists" : "Choose at least one specialist area",
              systemImage: profile.isValid ? "person.2" : "exclamationmark.circle")
            .font(.callout.weight(.medium)).foregroundStyle(profile.isValid ? Color.primary : BlueprintForm.warning)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Keep prompt actions aligned and keyboard accessible in either sheet width.
    private func footerActions(prompt: String) -> some View {
        HStack(spacing: 8) {
            BlueprintCopyButton(title: "Copy prompt", text: prompt).disabled(!profile.isValid)
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Use prompt") { onUse(profile); dismiss() }.blueprintPrimaryAction().disabled(!profile.isValid)
                .help(routineName == nil ? "Create a new routine draft with this exact generated prompt." : "Replace this routine’s draft instructions with the exact generated prompt.")
        }.fixedSize()
    }

    private var settings: some View {
        let shares = profile.shares
        return ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Priority preset").font(.headline)
                    Spacer()
                    Menu {
                        ForEach(TeamPreset.allCases) { preset in
                            Button {
                                profile.weights = preset.weights
                                collapseInactiveGroups()
                            } label: {
                                if matchingPreset == preset { Label(preset.rawValue, systemImage: "checkmark") }
                                else { Text(preset.rawValue) }
                            }
                        }
                    } label: { Label(matchingPreset?.rawValue ?? "Custom priorities", systemImage: "slider.horizontal.3") }
                    .fixedSize()
                    .accessibilityLabel("Specialist priority preset")
                    .accessibilityValue(matchingPreset?.rawValue ?? "Custom")
                }
                VStack(alignment: .leading, spacing: 6) {
                    let selected = profile.workflow ?? .specialistTeam
                    HStack {
                        Text("Operating model").font(.headline)
                        Spacer()
                        Menu {
                            ForEach(TeamWorkflow.allCases) { workflow in
                                Button { profile.workflow = workflow == .specialistTeam ? nil : workflow } label: {
                                    if workflow == selected { Label(workflow.rawValue, systemImage: "checkmark") }
                                    else { Text(workflow.rawValue) }
                                }
                            }
                        } label: { Label(selected.rawValue, systemImage: "arrow.triangle.branch") }
                            .fixedSize().accessibilityLabel("Operating model").accessibilityValue(selected.rawValue)
                    }
                    Text(selected.description)
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .center, spacing: 12) {
                        Label("Concurrent specialist limit", systemImage: "person.2").font(.callout.weight(.medium))
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Slider(value: Binding(get: { Double(profile.agentLimit) }, set: { profile.targetAgents = Int($0) }), in: 1...24, step: 1)
                            .frame(width: 112)
                            .tint(BlueprintForm.focus)
                            .accessibilityLabel("Maximum concurrent specialists")
                            .accessibilityValue("\(profile.agentLimit) specialists")
                        Text("\(profile.agentLimit)").font(.title3.monospacedDigit().weight(.semibold)).frame(width: 28, alignment: .trailing)
                            .accessibilityHidden(true)
                    }
                    Text("Higher limits can use more allowance. Actual team size depends on available work and capacity.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }.padding(10).background(Color.secondary.opacity(0.065), in: RoundedRectangle(cornerRadius: 10))
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    DisclosureGroup(isExpanded: $showAdditionalInstructions) {
                        VStack(alignment: .leading, spacing: 6) {
                            BlueprintEditor(text: $profile.additionalInstructions, placeholder: "Add goals, skills or constraints…")
                                .frame(height: 88)
                                .accessibilityLabel("Additional team instructions")
                            Text("Included in the exact prompt sent to your routine editor.")
                                .font(.caption).foregroundStyle(.secondary)
                        }.padding(.top, 5)
                    } label: {
                        Label("Additional instructions", systemImage: "text.badge.plus")
                    }.font(.callout.weight(.medium))
                    Divider()
                    HStack(spacing: BlueprintForm.spacing) {
                        Text("0 Off · 5 Highest").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Text("Priority").font(.caption).foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
                        Text("Effort").font(.caption).foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
                            .help("Relative effort target for this discipline")
                    }
                    ForEach(disciplineGroups, id: \.self) { group in
                        let disciplines = TeamDiscipline.allCases.filter { $0.group == group }
                        DisclosureGroup(isExpanded: Binding(get: { !collapsedGroups.contains(group) }, set: { expanded in
                            if expanded { collapsedGroups.remove(group) }
                            else { collapsedGroups.insert(group) }
                        })) {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(disciplines) { discipline in
                                    priorityRow(discipline, share: shares[discipline] ?? 0)
                                }
                            }.padding(.top, 6)
                        } label: {
                            HStack(spacing: 6) {
                                Text(group).font(.callout.weight(.semibold))
                                Spacer()
                                Text("\(disciplines.filter { profile.priority($0) > 0 }.count) enabled")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }.padding(.vertical, 6)
                        if group != "Presentation & delivery" { Divider() }
                    }
                }.padding(.vertical, 4)
            }.padding(.trailing, 12)
        }.scrollIndicators(.visible)
    }

    /// Make the chosen preset's active groups immediately reachable while keeping disabled disciplines editable.
    private func collapseInactiveGroups() {
        guard profile.isValid else { collapsedGroups = []; return }
        let enabledGroups = Set(profile.active.map(\.group))
        collapsedGroups = Set(disciplineGroups).subtracting(enabledGroups)
    }

    /// Render an adjustable weight and its normalized workload share.
    private func priorityRow(_ discipline: TeamDiscipline, share: Int) -> some View {
        let priority = profile.priority(discipline)
        return HStack(spacing: 8) {
            Text(discipline.name).font(.callout).fixedSize(horizontal: false, vertical: true).foregroundStyle(priority == 0 ? .secondary : .primary)
                .frame(maxWidth: .infinity, alignment: .leading).help(discipline.responsibility)
            Slider(value: Binding(get: { Double(profile.priority(discipline)) }, set: { profile.setPriority(Int($0), for: discipline) }), in: 0...5, step: 1)
                .frame(minWidth: 90, idealWidth: 140, maxWidth: 180).tint(BlueprintForm.focus)
                .accessibilityLabel(discipline.name).accessibilityValue("Priority \(priority) of 5, \(share) percent target effort")
            Text(priority == 0 ? "Off" : "\(priority)/5").font(.caption.monospacedDigit().weight(priority == 5 ? .semibold : .regular))
                .foregroundStyle(priority == 0 ? .secondary : priority == 5 ? BlueprintForm.focus : .primary).frame(width: 44, alignment: .trailing)
                .accessibilityHidden(true)
            Text("\(share)%").font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
                .accessibilityHidden(true)
        }
    }

    /// Summarize the allocation while keeping the exact generated source available.
    private func preview(prompt: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Review your team").font(.headline)
                Spacer(minLength: 8)
                if profile.isValid, reviewPage == "Exact prompt" {
                    Text("\(prompt.count.formatted()) characters").font(.caption).foregroundStyle(.secondary)
                        .help("Length of the exact instructions. Included usage is reported by the connected account.")
                }
            }
            if profile.isValid {
                Picker("Review mode", selection: $reviewPage) {
                    Text("Allocation").tag("Allocation")
                    Text("Exact prompt").tag("Exact prompt")
                }.pickerStyle(.segmented).labelsHidden()
                if reviewPage == "Exact prompt" {
                    BlueprintReadOnlyText(text: prompt, label: "Exact generated prompt", fontSize: NSFont.smallSystemFontSize)
                        .blueprintInputSurface()
                } else {
                    allocationReview
                }
                Text("The lead agent coordinates work and verifies changes. Actual execution depends on available Codex capacity and included usage.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                ContentUnavailableView("Choose team priorities", systemImage: "person.3.sequence", description: Text("Set a priority above zero to see your team’s instructions here."))
            }
        }.frame(maxHeight: .infinity, alignment: .topLeading)
    }

    /// Present the relative effort targets in rank order without altering the generated prompt.
    private var allocationReview: some View {
        let shares = profile.shares
        return ScrollView {
            VStack(alignment: .leading, spacing: 7) {
                VStack(alignment: .leading, spacing: 4) {
                    let workflow = profile.workflow ?? .specialistTeam
                    Label(workflow.rawValue, systemImage: "arrow.triangle.branch")
                        .font(.callout.weight(.semibold))
                        .help(workflow.description)
                    Text("Relative effort targets across enabled disciplines.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }.padding(.bottom, 4)
                Divider()
                ForEach(profile.active.sorted { profile.priority($0) > profile.priority($1) }) { discipline in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(discipline.name).font(.callout.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            Text("\(profile.priority(discipline))/5").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                .frame(width: 26, alignment: .trailing)
                                .accessibilityLabel("Priority \(profile.priority(discipline)) of 5")
                            Text("\(shares[discipline] ?? 0)%").font(.callout.monospacedDigit().weight(.medium))
                                .frame(width: 34, alignment: .trailing)
                                .accessibilityLabel("\(shares[discipline] ?? 0) percent target effort")
                        }
                        allocationBar(shares[discipline] ?? 0)
                    }
                }
                if profile.priority(.branding) > 0 || profile.priority(.readmeShowcase) > 0 {
                    Divider().padding(.vertical, 3)
                    Text("Included specialist skills").font(.headline)
                    if profile.priority(.branding) > 0 { Text("Brand identity").font(.callout) }
                    if profile.priority(.readmeShowcase) > 0 { Text("Comprehensive README").font(.callout) }
                }
                if !profile.additionalInstructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("Additional instructions").font(.headline)
                    Text(profile.additionalInstructions).font(.callout).textSelection(.enabled)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
        }.background(Color.secondary.opacity(0.045), in: RoundedRectangle(cornerRadius: BlueprintForm.radius))
    }

    /// Draw the exact target proportion without progress animation during priority changes.
    private func allocationBar(_ share: Int) -> some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.12))
                Capsule().fill(BlueprintForm.focus).frame(width: geometry.size.width * CGFloat(share) / 100)
            }
        }.frame(height: 4).accessibilityHidden(true)
    }
}
