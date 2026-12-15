// [hub] The Skills Hub on the Skills tab (the desktop's `HubSkillsSection`, skills-hub.tsx): under a search,
// "Search the Skills Hub" for what is typed, then its results, each with where it comes from and how far Hermes
// trusts that source (community skills marked), and Get. Hidden on a gateway without hub search.

import SwiftUI

struct HubSection: View {
    @Bindable var model: CapabilitiesModel
    let router: SettingsRouter

    var body: some View {
        let term = model.hubTerm
        if !term.isEmpty, !model.hubUnsupported {
            let results = model.shownHub
            Section {
                if model.hubSearching {
                    HQDelayedProgressView(label: String(localized: "Searching the Skills Hub…"), labelFont: Font.hq(.body))
                        .padding(.vertical, dp(HQSpace.s4))
                        .accessibilityIdentifier("skills.hub.searching")
                } else if let results {
                    if results.isEmpty {
                        Text("No matching skills found in the hub.").foregroundStyle(Color.hqLabel2).padding(.vertical, dp(4))
                            .accessibilityIdentifier("skills.hub.none")
                    }
                    ForEach(results) { skill in
                        HubSkillRow(skill: skill, installed: model.hubIsInstalled(skill), installing: model.running.contains(skill.identifier),
                                    readOnly: !model.canEditSkills,
                                    open: { router.push(SkillPreviewController(model: model, item: .hub(skill))) },
                                    install: { model.install(skill) })
                    }
                } else {
                    if let error = model.hubError {
                        Text(error).font(Font.hq(.subheadline)).foregroundStyle(Color.hqOrange).fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("skills.hub.error")
                    }
                    Button {
                        model.searchHub()
                    } label: {
                        Label("Search the Skills Hub for “\(term)”", systemImage: "magnifyingglass")
                    }
                    .accessibilityIdentifier("skills.hub.search")
                }
            } header: { HQSectionLabel {
                Text("Skills Hub")
            } } footer: { HQSectionFooter {
                if model.hubSearching {
                    Text("This can take a while. Hermes asks every hub it knows.")
                } else if results == nil {
                    Text("Find skills beyond Hermes’s own: the official index, GitHub and community sources.")
                } else if results?.contains(where: \.isCommunity) == true {
                    Text("Community skills come from outside Nous. The gateway checks each one before it is installed.")
                }
            } }
        }
    }
}

struct HubSkillRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let skill: HubSkill
    let installed: Bool
    let installing: Bool
    let readOnly: Bool
    let open: () -> Void
    let install: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: dp(16)) {
            Button(action: open) {
                HStack(spacing: dp(12)) {
                    SkillIcon(name: skill.name, category: nil, size: DeviceWord.isMac ? 34 : 42)
                    VStack(alignment: .leading, spacing: Theme.isDesktop ? dp(4) : dp(1)) {
                        Text(SkillPresentation.title(skill.name)).font(Font.hq(.body, weight: SkillRowMetrics.titleWeight)).foregroundStyle(Color.hqLabel)
                        if !skill.description.isEmpty {
                            Text(SkillPresentation.purpose(skill.name, description: skill.description)).font(Font.hq(.footnote)).foregroundStyle(Color.hqLabel2)
                                .lineLimit(typeSize.isAccessibilitySize ? nil : Density.compact ? 1 : 2)   // [ui-sizing] Compact: one line
                        }
                        HStack(spacing: dp(HQSpace.s6)) {
                            HQBadge(text: skill.trustWord, tone: trustTone, style: .soft)
                            Text(([skill.sourceWord] + (skill.repo.map { [$0] } ?? [])).joined(separator: " · "))
                                .font(Font.hq(.caption)).foregroundStyle(Color.hqLabel2).lineLimit(1)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(skill.provenance)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(HQPressStyle.card)
            .accessibilityIdentifier("skill-hub-preview-\(skill.name)")
            if installed {
                Label("Installed", systemImage: "checkmark").font(Font.hq(.subheadline)).foregroundStyle(Color.hqLabel2)
                    .accessibilityIdentifier("skill-hub-installed-\(skill.name)")
            } else if installing {
                ProgressView().frame(minWidth: dp(52))
                    .accessibilityLabel("Installing \(skill.name)")
            } else if !readOnly {
                SkillGetButton(name: SkillPresentation.title(skill.name), action: install)
                    .accessibilityIdentifier("skill-hub-get-\(skill.name)")
            }
        }
        .padding(.vertical, Theme.isDesktop ? dp(4) : 0) // [compact] iOS look: the list row's own inset only
    }

    /// Community stands out (warning); trusted and built-in read as neutral.
    private var trustTone: HQTone { skill.isCommunity ? .warning : .neutral }
}
