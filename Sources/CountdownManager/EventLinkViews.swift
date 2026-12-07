import CountdownCore
import SwiftUI

/// Shared header for saved material sections; compact disclosures keep their own interaction.
struct SavedMaterialHeading: View {
    @Environment(\.countdownPalette) private var palette
    let title: String
    let count: Int
    let symbolName: String
    let controlPrefix: String
    let eventID: UUID
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack {
            Text(title).font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.ink(for: colorScheme))
                .uiSmokeControl(id: "\(controlPrefix).heading.\(eventID)")
            Spacer()
            Label(String(count), systemImage: symbolName)
                .labelStyle(DesktopSummaryLabelStyle(controlID: "desktop.summary.details.\(symbolName).\(eventID)"))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(palette.secondaryInk(for: colorScheme))
                .accessibilityLabel("\(title): \(count)")
                .uiSmokeControl(id: "\(controlPrefix).count.\(eventID)", value: { String(count) })
        }
    }
}

struct SavedLinkSection: View {
    @Environment(\.countdownPalette) private var palette
    let owner: SavedMaterialOwner
    let surface: String
    let open: (EventLink) -> Void
    @State private var expanded = false
    private var compact: Bool { surface == "panel" }
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var accessibilitySettings: AuroraAccessibilitySettings

    var body: some View {
        if !owner.links.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                if compact {
                    Button { expanded.toggle() } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .medium))
                                .rotationEffect(.degrees(expanded ? 90 : 0))
                                .foregroundStyle(palette.secondaryInk(for: colorScheme))
                                .accessibilityHidden(true)
                            heading
                            Spacer()
                            Text(String(owner.links.count)).font(.system(size: 11))
                                .foregroundStyle(palette.secondaryInk(for: colorScheme))
                                .uiSmokeControl(id: "panel.links.count.\(owner.id)", value: { String(owner.links.count) })
                        }
                        .frame(minHeight: 22)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(AppText.string("link.disclosure", "\(owner.links.count)", "\(expanded ? AppText.string("common.collapse") : AppText.string("common.expand"))"))
                    .accessibilityIdentifier("panel.links.toggle.\(owner.id)")
                    .uiSmokeControl(id: "panel.links.toggle.\(owner.id)", action: { expanded.toggle() },
                                    value: { expanded ? "expanded" : "collapsed" })
                } else {
                    SavedMaterialHeading(title: AppText.string("link.titlePlural"), count: owner.links.count, symbolName: "link",
                                         controlPrefix: "desktop.links", eventID: owner.id)
                }
                if !compact || expanded {
                    linkRows
                }
            }
            .foregroundStyle(palette.ink(for: colorScheme))
            .uiSmokeControl(id: "\(surface).links.\(owner.id)", value: { String(owner.links.count) })
        }
    }

    private var heading: some View {
        Text(AppText.string("link.titlePlural"))
            .font(.system(size: 12, weight: .semibold))
            .uiSmokeControl(id: "\(surface).links.heading.\(owner.id)")
    }

    private var linkRows: some View {
        ForEach(owner.links) { link in
            Button { open(link) } label: {
                HStack(spacing: 10) {
                    Image(systemName: "link")
                        .foregroundStyle(palette.secondaryInk(for: colorScheme))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(link.displayName).font(.system(size: 13))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(link.domain).font(.system(size: 11))
                            .foregroundStyle(palette.secondaryInk(for: colorScheme))
                            .lineLimit(1).truncationMode(.middle)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "arrow.up.right.square").font(.system(size: 11))
                        .accessibilityHidden(true)
                }
                .padding(.vertical, 5)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(palette.accentInk(
                for: colorScheme, highContrast: accessibilitySettings.prefersHighContrast))
            .help(link.address)
            .accessibilityLabel(AppText.string("link.open", link.displayName, link.domain))
            .accessibilityIdentifier("\(surface).links.open.\(link.id)")
            .uiSmokeControl(id: "\(surface).links.open.\(link.id)", action: { open(link) },
                            value: { link.displayName })
        }
    }
}

struct EditorLinkSection: View {
    @Environment(\.countdownPalette) private var palette
    @Binding var links: [EventLink]
    let limit: Int
    var isCopy = false
    let isReceivingMaterials: Bool
    @State private var touched: Set<UUID> = []
    @FocusState private var focused: Field?
    @Environment(\.colorScheme) private var colorScheme

    private var locksInheritedAddresses: Bool { isCopy && links.count > limit }

    private enum Field: Hashable {
        case name(UUID), address(UUID)
        var id: UUID {
            switch self { case let .name(id), let .address(id): id }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(AppText.string("link.titlePlural")).font(.system(size: 12, weight: .semibold))
                Spacer()
                Text("\(links.count)/\(limit)").font(.caption2)
                    .foregroundStyle(palette.secondaryInk(for: colorScheme))
            }
            ForEach(links) { link in
                linkRow(link)
            }
            Button(AppText.string("link.add"), action: add)
                .accessibilityIdentifier("editor.links.add")
                .uiSmokeControl(id: "editor.links.add", action: add)
                .disabled(links.count >= limit || isReceivingMaterials)
            Text(locksInheritedAddresses
                 ? AppText.string("link.copyAddressLimitHint")
                 : links.count >= limit
                 ? AppText.string("link.limitHint", String(limit))
                 : AppText.string("link.editorHint"))
                .font(.caption2)
                .foregroundStyle(palette.secondaryInk(for: colorScheme))
                .fixedSize(horizontal: false, vertical: true)
        }
        .onChange(of: focused) { [focused] newValue in
            if let previous = focused, previous != newValue, links.contains(where: { $0.id == previous.id }) {
                touched.insert(previous.id)
            }
            if UISmokeConfiguration.wasRequested, let newValue {
                let kind: String
                switch newValue { case .name: kind = "name"; case .address: kind = "address" }
                UISmokeControlRegistry.shared.markFocused("editor.links.\(kind).\(newValue.id)")
            }
        }
        .uiSmokeControl(id: "editor.links", value: { String(links.count) })
    }

    private func linkRow(_ link: EventLink) -> some View {
        let name = fieldBinding(\.name, for: link)
        let address = fieldBinding(\.address, for: link)
        let invalid = link.url == nil && touched.contains(link.id)
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(AppText.string("link.numbered", "\((links.firstIndex(where: { $0.id == link.id }) ?? 0) + 1)"))
                    .font(.system(size: 11))
                    .foregroundStyle(palette.secondaryInk(for: colorScheme))
                Spacer()
                Button { remove(link.id) } label: {
                    Image(systemName: "trash").frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(AppText.string("link.remove", "\(link.displayName.isEmpty ? AppText.string("link.missingAddress") : link.displayName)"))
                .accessibilityIdentifier("editor.links.remove.\(link.id)")
                .uiSmokeControl(id: "editor.links.remove.\(link.id)", action: { remove(link.id) })
            }
            Text(AppText.string("link.optionalName")).font(.caption)
            TextField(AppText.string("link.namePrompt"), text: name)
                .textFieldStyle(.roundedBorder)
                .focused($focused, equals: .name(link.id))
                .accessibilityLabel(AppText.string("link.name"))
                .accessibilityIdentifier("editor.links.name.\(link.id)")
                .uiSmokeControl(id: "editor.links.name.\(link.id)", action: { focused = .name(link.id) }, value: { name.wrappedValue })
            Text(AppText.string("link.address")).font(.caption)
            TextField("https://example.com", text: address)
                .textFieldStyle(.roundedBorder)
                .focused($focused, equals: .address(link.id))
                .disabled(locksInheritedAddresses)
                .accessibilityLabel(AppText.string("link.addressAccessibility"))
                .accessibilityIdentifier("editor.links.address.\(link.id)")
                .uiSmokeControl(id: "editor.links.address.\(link.id)", action: {
                    if !locksInheritedAddresses { focused = .address(link.id) }
                }, value: { address.wrappedValue })
            if invalid {
                Text(EventLinkError.address.localizedDescription)
                    .font(.caption2).foregroundStyle(palette.error(for: colorScheme, highContrast: palette.highContrast))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("editor.links.error.\(link.id)")
                    .uiSmokeControl(id: "editor.links.error.\(link.id)")
            }
            Divider().padding(.top, 5)
        }
        .id(link.id)
    }

    private func fieldBinding(_ field: WritableKeyPath<EventLink, String>, for link: EventLink) -> Binding<String> {
        // The native text field can access its binding while it resigns focus after the row is removed.
        Binding(
            get: { links.first { $0.id == link.id }?[keyPath: field] ?? link[keyPath: field] },
            set: { value in
                guard let index = links.firstIndex(where: { $0.id == link.id }) else { return }
                links[index][keyPath: field] = value
            }
        )
    }

    private func add() {
        guard links.count < limit, !isReceivingMaterials else { return }
        let link = EventLink()
        links.append(link)
        focused = .address(link.id)
    }

    private func remove(_ id: UUID) {
        guard let index = links.firstIndex(where: { $0.id == id }) else { return }
        if focused?.id == id {
            focused = links.indices.contains(index + 1) ? .address(links[index + 1].id)
                : (index > 0 ? .address(links[index - 1].id) : nil)
        }
        links.remove(at: index)
        touched.remove(id)
    }
}
