import Foundation
import HermesAppKit
import HermesKit
import HermeyUI
import SwiftUI

/// The Mac's Settings window — `⌘,`, a real `Settings` scene, not another sheet.
///
/// **One vertical list, one pane.** The window used to be a `TabView` with twelve tabs across the
/// top: at 820 pt the bar pushed the last of them behind a chevron, and the only way to find a pane
/// was to read a row of labels. Now the panes are a vertical list down the left — grouped the way
/// the owner thinks about them (the chat, the bots, what they may do, then this Mac) — and the
/// chosen pane fills the window. Nothing here explains itself in a sentence: a control's label says
/// what it does, and a caption that only restated the label is gone.
struct MacSettingsView: View {
    @ObservedObject var store: WorkspaceStore

    /// The updater action from `HermesMacApp`, forwarded to the About pane. Explicit rather than a
    /// default so a new caller has to decide what pressing "Check for Updates" does.
    let checkForUpdates: () -> Void

    @Environment(\.openWindow) private var openWindow

    /// The bot whose settings sheet is open *from this window*. Kept local rather than reusing
    /// `store.botSettingsBot`, so a sheet opened from the panel and one opened here can never
    /// fight over the same presentation slot.
    @State private var botForSettings: Bot?

    @State private var pane: Pane = .chat

    /// Every pane, in the order the list draws them, with the group each belongs to.
    enum Pane: String, CaseIterable, Identifiable {
        case chat, bots, approvals, integrations, vault, computer, connection
        case appearance, notifications, caching, shortcuts
        case about

        var id: String { rawValue }

        var title: String {
            switch self {
            case .chat: return "Chat"
            case .bots: return "Bots"
            case .approvals: return "Approvals"
            case .integrations: return "Integrations"
            case .vault: return "Vault"
            case .computer: return "Computer"
            case .connection: return "Connection"
            case .appearance: return "Appearance"
            case .notifications: return "Notifications"
            case .caching: return "Caching"
            case .shortcuts: return "Shortcuts"
            case .about: return "About"
            }
        }

        var icon: String {
            switch self {
            case .chat: return "bubble.left.and.bubble.right"
            case .bots: return "person.2"
            case .approvals: return "checkmark.shield"
            case .integrations: return "link.badge.plus"
            case .vault: return "lock.shield"
            case .computer: return "desktopcomputer"
            case .connection: return "bolt.horizontal"
            case .appearance: return "circle.lefthalf.filled"
            case .notifications: return "bell"
            case .caching: return "internaldrive"
            case .shortcuts: return "keyboard"
            case .about: return "info.circle"
            }
        }

        /// The group heading the list draws above this pane, or `nil` when it continues the group.
        static func group(for pane: Pane) -> String? {
            switch pane {
            case .chat: return "Conversation"
            case .approvals: return "Permissions"
            case .appearance: return "This Mac"
            case .about: return "Product"
            default: return nil
            }
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider().overlay(Tokens.border)
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: 780, height: 560)
        .background(Tokens.canvas)
        // Settings is a separate window, so it carries its own direction: the window title, the
        // section headers and the small buttons are drawn by AppKit and were staying dark on a
        // light palette (reported with a screenshot: white title, invisible labels on cream).
        .hermesThemeChrome()
        // Escape and a click outside both close this window, the way every other surface in the
        // app closes. Before this, Escape here did nothing to the window and closed the sidebar
        // behind it instead (reported 2026-11-14).
        .onExitCommand {
            NSApp.keyWindow?.performClose(nil)
        }
        .background(ClosesOnResignKey().frame(width: 0, height: 0))
        .sheet(item: $botForSettings) { bot in
            MacBotSettingsSheet(model: store.model,
                                store: store,
                                bot: bot,
                                conversationIsOpen: store.model.selectedBotID == bot.id)
            .hermesSheetChrome()
        }
        // Settings is its own window, outside the workspace root's environment, so the Bots pane's
        // rows and the sheet it opens would otherwise draw the old shape face for a bot that has an
        // avatar. Same library, same source: the store the window already observes.
        .environment(\.botAvatars, BotAvatarLibrary(avatars: store.botAvatars))
    }

    // MARK: the list

    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 1) {
                ForEach(Pane.allCases) { item in
                    if let group = Pane.group(for: item) {
                        Text(group)
                            .font(TypeScale.font(TypeScale.caption, weight: .semibold))
                            .foregroundStyle(Tokens.textMuted)
                            .padding(.horizontal, 10)
                            .padding(.top, 14)
                            .padding(.bottom, 4)
                    }
                    button(for: item)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 10)
        }
        .frame(width: 196)
        .background(Tokens.sidebar)
    }

    private func button(for item: Pane) -> some View {
        Button {
            pane = item
        } label: {
            HStack(spacing: 8) {
                Image(systemName: item.icon)
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 16)
                Text(item.title)
                    .font(TypeScale.font(Tokens.textSM, weight: pane == item ? .semibold : .regular))
                Spacer(minLength: 0)
            }
            .foregroundStyle(pane == item ? Tokens.textPrimary : Tokens.textSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(pane == item ? Tokens.accentSoft : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hermeyFocusQuiet()
        .accessibilityAddTraits(pane == item ? [.isSelected] : [])
    }

    // MARK: the pane

    @ViewBuilder
    private var detail: some View {
        switch pane {
        case .chat:
            ChatSettingsPane(store: store)
        case .bots:
            BotsSettingsPane(store: store, botForSettings: $botForSettings)
        case .approvals:
            ApprovalSettingsTab(store: store)
        case .integrations:
            IntegrationsTab(store: store)
        case .vault:
            VaultSettingsTab(store: store)
        case .computer:
            LocalComputerSettingsView(store: store)
        case .connection:
            ConnectionSettingsPane(store: store,
                                   openDevices: { openWindow(id: "paired-devices") })
        case .appearance:
            AppearanceSettingsTab()
        case .notifications:
            NotificationsSettingsTab(store: store)
        case .caching:
            CachingSettingsTab(store: store)
        case .shortcuts:
            ShortcutsSettingsTab(center: store.shortcuts)
        case .about:
            AboutSettingsTab(store: store, checkForUpdates: checkForUpdates)
        }
    }
}

// MARK: - Chat

/// The three preferences `AppModel` persists, written straight back to it.
private struct ChatSettingsPane: View {
    @ObservedObject var store: WorkspaceStore

    var body: some View {
        Form {
            Section {
                Toggle("Show reasoning", isOn: reasoningBinding)
                    .tint(Tokens.success)
                    .hermeyFocusQuiet()

                Toggle("Expand reasoning automatically", isOn: reasoningExpandedBinding)
                    .tint(Tokens.success)
                    .hermeyFocusQuiet()

                Toggle("Show tool calls", isOn: toolCallsBinding)
                    .tint(Tokens.success)
                    .hermeyFocusQuiet()
            } header: {
                Text("What the chat draws")
            }

            // The ceiling on one Bot Chat. Its own section because it is the one chat preference
            // about the conversation's *size* rather than what a row draws.
            Section {
                Picker("Start a new chat after", selection: ceilingBinding) {
                    ForEach(BotChatCeiling.choices, id: \.self) { choice in
                        Text(BotChatCeiling.label(choice)).tag(choice)
                    }
                }
                .hermeyFocusQuiet()
                // Says **moves**, because nothing is deleted — the same shared sentence the
                // phone draws under its row.
                Text(BotChatCeiling.explanation)
                    .font(TypeScale.font(TypeScale.caption))
                    .foregroundStyle(Tokens.textMuted)
            } header: {
                Text("Long conversations")
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(Tokens.canvas)
    }

    private var reasoningBinding: Binding<Bool> {
        Binding(get: { store.model.showReasoning },
                set: { store.model.showReasoning = $0 })
    }

    private var reasoningExpandedBinding: Binding<Bool> {
        Binding(get: { store.model.reasoningExpandedByDefault },
                set: { store.model.reasoningExpandedByDefault = $0 })
    }

    private var toolCallsBinding: Binding<Bool> {
        Binding(get: { store.model.showToolCalls },
                set: { store.model.showToolCalls = $0 })
    }

    /// The ceiling, read and written straight through the model: the key is the app's own
    /// `UserDefaults` document, and the roll reads the property, so a change applies on the next
    /// open without a restart.
    private var ceilingBinding: Binding<Int> {
        Binding(get: { store.model.botChatCeiling },
                set: { store.model.botChatCeiling = $0 })
    }
}

// MARK: - Bots

/// The bot settings entry point: the roster, with the pin/hide switches that shape the panel's
/// order, then what a new bot starts from and the backup file.
private struct BotsSettingsPane: View {
    @ObservedObject var store: WorkspaceStore
    @Binding var botForSettings: Bot?

    private var model: AppModel { store.model }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.bots.isEmpty {
                emptyState
            } else {
                List {
                    ForEach(model.orderedBots) { bot in
                        row(bot)
                    }
                    if !hiddenBots.isEmpty {
                        Section("Hidden") {
                            ForEach(hiddenBots) { bot in
                                row(bot)
                            }
                        }
                    }
                    // The roster as a whole, below the bots themselves: what a new bot starts from,
                    // and a file that can rebuild all of this on another host (asked 2026-11-15).
                    Section("New bots start from") {
                        DefaultSoulPane(current: model.botDefaults.soul.text,
                                        builtIn: model.botDefaults.builtIn,
                                        present: model.botDefaults.soul.present,
                                        isBusy: model.rosterBusy,
                                        save: { await model.saveDefaultSoul($0) },
                                        onChange: { await model.loadBotDefaults() })
                    }
                    Section("Backup") {
                        BackupPane(botCount: model.bots.count,
                                   export: { await model.backupArchive() },
                                   preview: { await model.previewImport($0, mode: $1) },
                                   apply: { await model.applyImport($0, mode: $1) },
                                   prompt: { await model.importPromptText() })
                    }
                }
                .scrollContentBackground(.hidden)
            }
        }
        .background(Tokens.canvas)
        .task { await model.loadBotDefaults() }
    }

    private var hiddenBots: [Bot] {
        model.bots.filter { model.isHidden(botID: $0.id) }
    }

    private func row(_ bot: Bot) -> some View {
        HStack(spacing: 10) {
            // A bot always has a face — the one stored for it, or the body its id draws — so this
            // row never falls back to initials.
            BotAvatarView(identity: bot.id, color: store.botFaces[bot.id]?.raw, size: 24, animates: false)

            VStack(alignment: .leading, spacing: 1) {
                Text(bot.displayName)
                    .foregroundStyle(Tokens.textPrimary)
                    .lineLimit(1)
                Text(subtitle(for: bot))
                    .font(TypeScale.font(TypeScale.caption))
                    .foregroundStyle(Tokens.textMuted)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if model.isHidden(botID: bot.id) {
                TextButton("Show", tone: Tokens.accentText) { model.toggleHidden(botID: bot.id) }
            } else {
                Toggle("Pinned", isOn: Binding(
                    get: { model.isPinned(botID: bot.id) },
                    set: { _ in model.togglePin(botID: bot.id) }))
                    .toggleStyle(.checkbox)
                    .hermeyFocusQuiet()
            }

            Button("Settings…") { botForSettings = bot }
            .hermeyFocusQuiet()
        }
        .padding(.vertical, 2)
    }

    private func subtitle(for bot: Bot) -> String {
        if let description = bot.description, !description.isEmpty { return description }
        return bot.id == bot.displayName ? "Hermes profile" : bot.id
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(store.isPaired ? "No bots listed yet." : "No host paired.")
                .font(TypeScale.font(Tokens.textMD, weight: .medium))
                .foregroundStyle(Tokens.textSecondary)
            Text(store.isPaired
                 ? "Connect to the host, or check again if it answered with no profiles."
                 : "Pair a host first; its bots are what this app talks to.")
                .font(TypeScale.font(Tokens.textSM))
                .foregroundStyle(Tokens.textMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - Connection

/// Host, state, latency — the facts that explain whether a message gets through — then the four
/// ways to change them. Device management is one button: the list is reference material on its
/// own window, and it has to be readable while the socket is down.
private struct ConnectionSettingsPane: View {
    @ObservedObject var store: WorkspaceStore
    let openDevices: () -> Void

    @State private var confirmingUnpair = false

    private var host: String { store.pairing?.displayHost ?? store.model.hostName }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 10) {
                    Avatar(host, size: .small, presence: presence)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(host).foregroundStyle(Tokens.textPrimary)
                        Text(store.model.connection.label)
                            .font(TypeScale.font(TypeScale.caption))
                            .foregroundStyle(Tokens.textMuted)
                    }
                    Spacer(minLength: 8)
                    Text(latencyText)
                        .font(Tokens.mono)
                        .foregroundStyle(Tokens.textMuted)
                }
                if let pairingStorageDescription = store.pairingStorageDescription {
                    Text(pairingStorageDescription)
                        .font(TypeScale.font(TypeScale.caption))
                        .foregroundStyle(Tokens.textMuted)
                }
            } header: {
                Text("Host")
            }

            Section {
                if store.isPaired, store.model.connection.isLive {
                    Button("Disconnect") { Task { await store.disconnect() } }
                        .hermeyFocusQuiet()
                } else if store.isPaired {
                    Button("Connect") { Task { await store.connect() } }
                        .disabled(store.model.connection == .connecting)
                        .hermeyFocusQuiet()
                }
                Button(store.isPaired ? "Pair another host…" : "Pair a host…") {
                    store.isPairSheetPresented = true
                }
                .hermeyFocusQuiet()
                Button("Manage Paired Devices…", action: openDevices)
                    .disabled(!store.isPaired)
                    .hermeyFocusQuiet()
                if store.isPaired {
                    Button("Unpair this Mac…", role: .destructive) { confirmingUnpair = true }
                        .hermeyFocusQuiet()
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(Tokens.canvas)
        .confirmationDialog("Unpair this Mac?",
                            isPresented: $confirmingUnpair,
                            titleVisibility: .visible) {
            Button("Unpair", role: .destructive) { Task { await store.unpair() } }
            .hermeyFocusQuiet()
            Button("Cancel", role: .cancel) {}
            .hermeyFocusQuiet()
        }
    }

    private var presence: Avatar.Presence {
        if store.model.hasPendingRequests { return .needsYou }
        if store.model.connection.isLive { return .running }
        return .idle
    }

    private var latencyText: String {
        guard let ms = store.model.latencyMS else { return "rtt —" }
        return "rtt \(ms) ms"
    }
}

// MARK: - Previews

private struct MacSettingsPreview: View {
    @StateObject private var store = PreviewWorkspace.store()

    var body: some View {
        // A preview must never start a real check against the live feed: the button is drawn, the
        // press is a no-op.
        MacSettingsView(store: store, checkForUpdates: {})
            .task { await store.attachPreviewHost() }
            .preferredColorScheme(.dark)
    }
}

#if DEBUG
#Preview("Settings") {
    MacSettingsPreview()
}
#endif
