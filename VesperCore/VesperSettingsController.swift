/*
 * VESPER — Independent Telegram iOS Client
 * VesperCore: Native UIKit Settings Controller (`Настройки → Vesper`)
 *
 * SPDX-License-Identifier: GPL-2.0-or-later
 *
 * Implements ALL 19 Vesper settings sections with per-section reset,
 * sanitized JSON export/import hooks, alternate icon switching, and
 * "Restore Original Telegram UI".
 *
 * Compatible with direct UIKit presentation or wrapping inside TelegramUI / Display.
 * Zero WebKit imports. Never logs or displays secrets or auth keys.
 */

import Foundation
#if canImport(UIKit)
import UIKit
#endif
import VesperCustomization

#if canImport(UIKit)

/// Delegate for host actions (JSON export/import share sheets, diagnostics export).
public protocol VesperSettingsControllerDelegate: AnyObject {
    func vesperSettings(_ controller: UIViewController, didExportJSON data: Data, suggestedFilename: String)
    func vesperSettingsDidRequestImportJSON(_ controller: UIViewController)
    func vesperSettingsDidRestoreOriginalTelegramUI(_ controller: UIViewController)
}

/// Root `Настройки → Vesper` controller listing all 19 sections.
public final class VesperSettingsController: UITableViewController {
    private let store: VesperSettingsStore
    private let sections = VesperSettingsSection.allCases
    public weak var delegate: VesperSettingsControllerDelegate?

    private var themeObserver: NSObjectProtocol?
    private var settingsObserver: NSObjectProtocol?

    public init(store: VesperSettingsStore = .shared) {
        self.store = store
        super.init(style: .insetGrouped)
        self.title = vesperL("vesper.settings.title")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported; use init(store:)")
    }

    deinit {
        if let obs = themeObserver { NotificationCenter.default.removeObserver(obs) }
        if let obs = settingsObserver { NotificationCenter.default.removeObserver(obs) }
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "VesperSectionCell")
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "VesperActionCell")
        applyCurrentPalette()

        themeObserver = NotificationCenter.default.addObserver(
            forName: .vesperCustomizationDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.applyCurrentPalette()
            self?.tableView.reloadData()
        }
        settingsObserver = NotificationCenter.default.addObserver(
            forName: .vesperSettingsDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.title = vesperL("vesper.settings.title")
            self?.tableView.reloadData()
        }
    }

    private func applyCurrentPalette() {
        let palette = store.configuration.customization.theme.resolvedPalette()
        view.backgroundColor = palette.background.uiColor
        tableView.backgroundColor = palette.background.uiColor
        tableView.separatorColor = palette.separator.uiColor
        navigationController?.navigationBar.tintColor = palette.accent.uiColor
    }

    // MARK: - UITableViewDataSource

    public override func numberOfSections(in tableView: UITableView) -> Int {
        // Section 0: All 19 Vesper sections; Section 1: Backup & Restore actions.
        return 2
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return section == 0 ? sections.count : 3
    }

    public override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        if section == 0 {
            return vesperL("vesper.settings.subtitle")
        }
        return vesperL("vesper.section.general.footer")
    }

    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let palette = store.configuration.customization.theme.resolvedPalette()

        if indexPath.section == 0 {
            let cell = tableView.dequeueReusableCell(withIdentifier: "VesperSectionCell", for: indexPath)
            let item = sections[indexPath.row]
            var content = cell.defaultContentConfiguration()
            content.text = vesperL(item.titleKey)
            content.textProperties.color = palette.primaryText.uiColor
            content.secondaryText = summary(for: item)
            content.secondaryTextProperties.color = palette.secondaryText.uiColor
            content.image = UIImage(systemName: item.sfSymbolName)
            content.imageProperties.tintColor = palette.accent.uiColor
            cell.contentConfiguration = content
            cell.accessoryType = .disclosureIndicator
            cell.backgroundColor = palette.surface.uiColor
            return cell
        }

        let cell = tableView.dequeueReusableCell(withIdentifier: "VesperActionCell", for: indexPath)
        var content = cell.defaultContentConfiguration()
        switch indexPath.row {
        case 0:
            content.text = vesperL("vesper.general.export_json")
            content.textProperties.color = palette.accent.uiColor
        case 1:
            content.text = vesperL("vesper.general.import_json")
            content.textProperties.color = palette.accent.uiColor
        default:
            content.text = vesperL("vesper.general.restore_stock")
            content.textProperties.color = palette.destructive.uiColor
        }
        cell.contentConfiguration = content
        cell.accessoryType = .none
        cell.backgroundColor = palette.surface.uiColor
        return cell
    }

    // MARK: - UITableViewDelegate

    public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if indexPath.section == 0 {
            let section = sections[indexPath.row]
            let detail = VesperSectionDetailController(section: section, store: store, delegate: delegate)
            navigationController?.pushViewController(detail, animated: true)
            return
        }

        switch indexPath.row {
        case 0:
            exportSettingsJSON()
        case 1:
            delegate?.vesperSettingsDidRequestImportJSON(self)
        default:
            confirmRestoreOriginalTelegramUI()
        }
    }

    // MARK: - Helpers

    private func summary(for section: VesperSettingsSection) -> String? {
        let cfg = store.configuration
        switch section {
        case .general:
            return cfg.general.extensionsEnabled ? vesperL("vesper.common.enabled") : vesperL("vesper.common.disabled")
        case .appearance:
            return vesperL(cfg.customization.theme.globalTheme.localizationKey)
        case .chats:
            return vesperL(cfg.customization.theme.chatDensity.localizationKey)
        case .messages:
            return cfg.customization.formatting.showSecondsInTimestamps ? "HH:mm:ss" : "HH:mm"
        case .channels:
            return cfg.channels.enforceProtectedContent ? vesperL("vesper.common.enabled") : vesperL("vesper.common.disabled")
        case .folders:
            return cfg.customization.folders.pillStyleTabs ? vesperL("vesper.folders.pill_style") : nil
        case .downloads:
            return "\(cfg.downloads.maxConcurrentDownloads)x"
        case .media:
            return cfg.media.preferHardwareVideoToolbox ? "VideoToolbox" : nil
        case .performance:
            return vesperL(cfg.performance.mode.localizationKey)
        case .energy:
            return cfg.energy.respectLowPowerMode ? vesperL("vesper.common.enabled") : vesperL("vesper.common.disabled")
        case .security:
            return cfg.security.appLockEnabled ? "Face ID / PIN" : vesperL("vesper.common.disabled")
        case .authorizations:
            return cfg.authorizations.monitorActiveSessions ? vesperL("vesper.common.enabled") : vesperL("vesper.common.disabled")
        case .linkFiltering:
            return vesperL(cfg.linkFiltering.defaultPolicy.localizationKey)
        case .firefoxd:
            return "\(cfg.firefoxd.preferredScheme.rawValue)://"
        case .storage:
            return "\(cfg.storage.quotaMB) MB"
        case .cache:
            return "\(cfg.cache.rustCoreCacheBudgetMB) MB"
        case .rustCore:
            if let abi = store.bridgeDelegate?.rustCoreABIVersion {
                return "ABI v\(abi)"
            }
            return vesperL("vesper.common.unavailable")
        case .diagnostics:
            if let snap = store.bridgeDelegate?.diagnosticsCounters {
                return "\(snap.totalLinkChecks)"
            }
            return vesperL("vesper.common.unavailable")
        case .about:
            return "v1 (schema \(VesperConfigurationV1.currentSchemaVersion))"
        }
    }

    private func exportSettingsJSON() {
        do {
            let data = try store.exportSanitizedJSON()
            if let delegate = delegate {
                delegate.vesperSettings(self, didExportJSON: data, suggestedFilename: "vesper-settings-v1.json")
            } else {
                let share = UIActivityViewController(activityItems: [data], applicationActivities: nil)
                present(share, animated: true)
            }
        } catch {
            presentAlert(title: vesperL("vesper.common.error"), message: error.localizedDescription)
        }
    }

    private func confirmRestoreOriginalTelegramUI() {
        let alert = UIAlertController(
            title: vesperL("vesper.general.restore_stock.title"),
            message: vesperL("vesper.general.restore_stock.message"),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: vesperL("vesper.common.cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: vesperL("vesper.common.confirm"), style: .destructive) { [weak self] _ in
            guard let self = self else { return }
            self.store.restoreOriginalTelegramUI { [weak self] result in
                if case .failure(let err) = result {
                    self?.presentAlert(
                        title: vesperL("vesper.common.error"),
                        message: VesperLocalization.shared.format("vesper.appearance.icon_change_failed", err.localizedDescription)
                    )
                }
            }
            self.delegate?.vesperSettingsDidRestoreOriginalTelegramUI(self)
            self.tableView.reloadData()
        })
        present(alert, animated: true)
    }

    private func presentAlert(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: vesperL("vesper.common.ok"), style: .default))
        present(alert, animated: true)
    }
}

// MARK: - Generic Detail Controller for Each of the 19 Sections

private enum VesperDetailRow {
    case toggle(title: String, value: Bool, onChange: (Bool) -> Void)
    case value(title: String, detail: String, onTap: (() -> Void)? = nil)
    case stepper(title: String, value: Double, min: Double, max: Double, step: Double, format: (Double) -> String, onChange: (Double) -> Void)
    case action(title: String, destructive: Bool, onTap: () -> Void)
}

public final class VesperSectionDetailController: UITableViewController {
    private let section: VesperSettingsSection
    private let store: VesperSettingsStore
    private weak var hostDelegate: VesperSettingsControllerDelegate?
    private var rows: [VesperDetailRow] = []

    public init(
        section: VesperSettingsSection,
        store: VesperSettingsStore,
        delegate: VesperSettingsControllerDelegate?
    ) {
        self.section = section
        self.store = store
        self.hostDelegate = delegate
        super.init(style: .insetGrouped)
        self.title = vesperL(section.titleKey)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "VesperDetailCell")
        rebuildRows()
        applyPalette()
    }

    private func applyPalette() {
        let palette = store.configuration.customization.theme.resolvedPalette()
        view.backgroundColor = palette.background.uiColor
        tableView.backgroundColor = palette.background.uiColor
        tableView.separatorColor = palette.separator.uiColor
    }

    private func reloadState() {
        rebuildRows()
        applyPalette()
        tableView.reloadData()
    }

    private func rebuildRows() {
        let cfg = store.configuration
        let bridge = store.bridgeDelegate
        var items: [VesperDetailRow] = []

        switch section {
        case .general:
            items.append(.toggle(title: vesperL("vesper.general.enabled"), value: cfg.general.extensionsEnabled) { [weak self] v in
                self?.store.update { $0.general.extensionsEnabled = v }
            })
            items.append(.value(title: vesperL("vesper.general.language"), detail: vesperL(cfg.general.language.localizationKey)) { [weak self] in
                self?.pickOption(
                    title: vesperL("vesper.general.language"),
                    options: VesperLanguagePreference.allCases.map { (vesperL($0.localizationKey), $0) },
                    current: cfg.general.language
                ) { chosen in
                    self?.store.update { $0.general.language = chosen }
                    self?.title = vesperL(self?.section.titleKey ?? "vesper.settings.title")
                    self?.reloadState()
                }
            })

        case .appearance:
            items.append(.value(title: vesperL("vesper.appearance.theme"), detail: vesperL(cfg.customization.theme.globalTheme.localizationKey)) { [weak self] in
                self?.pickOption(
                    title: vesperL("vesper.appearance.theme"),
                    options: VesperThemePreset.allCases.map { (vesperL($0.localizationKey), $0) },
                    current: cfg.customization.theme.globalTheme
                ) { chosen in
                    self?.store.update { $0.customization.theme.globalTheme = chosen }
                    self?.reloadState()
                }
            })
            items.append(.value(title: vesperL("vesper.appearance.icon"), detail: vesperL(cfg.customization.selectedIcon.localizationKey)) { [weak self] in
                self?.pickOption(
                    title: vesperL("vesper.appearance.icon"),
                    options: VesperAppIcon.allCases.map { (vesperL($0.localizationKey), $0) },
                    current: cfg.customization.selectedIcon
                ) { chosen in
                    VesperIconManager.shared.setIcon(chosen) { [weak self] result in
                        switch result {
                        case .success(let icon):
                            self?.store.update { $0.customization.selectedIcon = icon }
                            self?.reloadState()
                        case .failure(let err):
                            self?.showAlert(
                                title: vesperL("vesper.common.error"),
                                message: VesperLocalization.shared.format("vesper.appearance.icon_change_failed", err.localizedDescription)
                            )
                        }
                    }
                }
            })
            items.append(.toggle(title: vesperL("vesper.appearance.per_account_themes"), value: cfg.customization.theme.perAccountThemesEnabled) { [weak self] v in
                self?.store.update { $0.customization.theme.perAccountThemesEnabled = v }
            })
            items.append(.stepper(title: vesperL("vesper.appearance.font_scale"), value: cfg.customization.theme.fontScale, min: 0.8, max: 1.4, step: 0.05, format: { String(format: "%.2fx", $0) }) { [weak self] v in
                self?.store.update { $0.customization.theme.fontScale = v }
            })
            items.append(.stepper(title: vesperL("vesper.appearance.animation_speed"), value: cfg.customization.theme.animationSpeed, min: 0.0, max: 2.0, step: 0.25, format: { String(format: "%.2fx", $0) }) { [weak self] v in
                self?.store.update { $0.customization.theme.animationSpeed = v }
            })
            items.append(.toggle(title: vesperL("vesper.appearance.reduce_blur"), value: cfg.customization.theme.reduceBlurEffects) { [weak self] v in
                self?.store.update { $0.customization.theme.reduceBlurEffects = v }
            })

        case .chats:
            items.append(.value(title: vesperL("vesper.chats.density"), detail: vesperL(cfg.customization.theme.chatDensity.localizationKey)) { [weak self] in
                self?.pickOption(
                    title: vesperL("vesper.chats.density"),
                    options: VesperChatDensity.allCases.map { (vesperL($0.localizationKey), $0) },
                    current: cfg.customization.theme.chatDensity
                ) { chosen in
                    self?.store.update { $0.customization.theme.chatDensity = chosen }
                    self?.reloadState()
                }
            })
            items.append(.stepper(title: vesperL("vesper.chats.avatar_size"), value: cfg.customization.theme.avatarSizePoints, min: 32, max: 64, step: 2, format: { String(format: "%.0f pt", $0) }) { [weak self] v in
                self?.store.update { $0.customization.theme.avatarSizePoints = v }
            })
            items.append(.stepper(title: vesperL("vesper.chats.spacing"), value: cfg.customization.theme.messageSpacingPoints, min: 0, max: 16, step: 1, format: { String(format: "%.0f pt", $0) }) { [weak self] v in
                self?.store.update { $0.customization.theme.messageSpacingPoints = v }
            })
            items.append(.toggle(title: vesperL("vesper.chats.hide_stories"), value: cfg.customization.bottomBar.hideStoriesRow) { [weak self] v in
                self?.store.update { $0.customization.bottomBar.hideStoriesRow = v }
            })
            items.append(.toggle(title: vesperL("vesper.chats.hide_calls_tab"), value: cfg.customization.bottomBar.hideCallsTab) { [weak self] v in
                self?.store.update { $0.customization.bottomBar.hideCallsTab = v }
            })
            items.append(.toggle(title: vesperL("vesper.chats.hide_contacts_tab"), value: cfg.customization.bottomBar.hideContactsTab) { [weak self] v in
                self?.store.update { $0.customization.bottomBar.hideContactsTab = v }
            })
            items.append(.toggle(title: vesperL("vesper.chats.compact_tab_bar"), value: cfg.customization.bottomBar.compactHeight) { [weak self] v in
                self?.store.update { $0.customization.bottomBar.compactHeight = v }
            })
            items.append(.toggle(title: vesperL("vesper.chats.show_tab_labels"), value: cfg.customization.bottomBar.showLabels) { [weak self] v in
                self?.store.update { $0.customization.bottomBar.showLabels = v }
            })
            items.append(.value(title: vesperL("vesper.chats.local_renames"), detail: VesperLocalization.shared.format("vesper.chats.local_renames_count", cfg.customization.formatting.localChatRenames.count)))
            items.append(.value(title: vesperL("vesper.appearance.accent_color"), detail: VesperLocalization.shared.format("vesper.chats.custom_colors_count", cfg.customization.theme.customChatColors.count)))

        case .messages:
            items.append(.toggle(title: vesperL("vesper.messages.show_seconds"), value: cfg.customization.formatting.showSecondsInTimestamps) { [weak self] v in
                self?.store.update { $0.customization.formatting.showSecondsInTimestamps = v }
            })
            items.append(.stepper(title: vesperL("vesper.messages.bubble_radius"), value: cfg.customization.theme.bubbleCornerRadius, min: 4, max: 24, step: 1, format: { String(format: "%.0f pt", $0) }) { [weak self] v in
                self?.store.update { $0.customization.theme.bubbleCornerRadius = v }
            })
            items.append(.value(title: vesperL("vesper.messages.forwarded_style"), detail: vesperL(cfg.customization.formatting.forwardedStyle.localizationKey)) { [weak self] in
                self?.pickOption(
                    title: vesperL("vesper.messages.forwarded_style"),
                    options: VesperForwardedStyle.allCases.map { (vesperL($0.localizationKey), $0) },
                    current: cfg.customization.formatting.forwardedStyle
                ) { chosen in
                    self?.store.update { $0.customization.formatting.forwardedStyle = chosen }
                    self?.reloadState()
                }
            })
            items.append(.value(title: vesperL("vesper.messages.double_tap"), detail: vesperL(cfg.customization.interactions.doubleTapAction.localizationKey)) { [weak self] in
                self?.pickOption(
                    title: vesperL("vesper.messages.double_tap"),
                    options: VesperDoubleTapAction.allCases.map { (vesperL($0.localizationKey), $0) },
                    current: cfg.customization.interactions.doubleTapAction
                ) { chosen in
                    self?.store.update { $0.customization.interactions.doubleTapAction = chosen }
                    self?.reloadState()
                }
            })
            items.append(.value(title: vesperL("vesper.messages.swipe_left"), detail: vesperL(cfg.customization.interactions.leftSwipeAction.localizationKey)) { [weak self] in
                self?.pickOption(
                    title: vesperL("vesper.messages.swipe_left"),
                    options: VesperSwipeAction.allCases.map { (vesperL($0.localizationKey), $0) },
                    current: cfg.customization.interactions.leftSwipeAction
                ) { chosen in
                    self?.store.update { $0.customization.interactions.leftSwipeAction = chosen }
                    self?.reloadState()
                }
            })
            items.append(.value(title: vesperL("vesper.messages.swipe_right"), detail: vesperL(cfg.customization.interactions.rightSwipeAction.localizationKey)) { [weak self] in
                self?.pickOption(
                    title: vesperL("vesper.messages.swipe_right"),
                    options: VesperSwipeAction.allCases.map { (vesperL($0.localizationKey), $0) },
                    current: cfg.customization.interactions.rightSwipeAction
                ) { chosen in
                    self?.store.update { $0.customization.interactions.rightSwipeAction = chosen }
                    self?.reloadState()
                }
            })
            items.append(.toggle(title: vesperL("vesper.messages.partial_copy"), value: cfg.customization.formatting.enablePartialTextCopy) { [weak self] v in
                self?.store.update { $0.customization.formatting.enablePartialTextCopy = v }
            })
            items.append(.toggle(title: vesperL("vesper.messages.show_ids"), value: cfg.customization.formatting.showMessageAndPeerIds) { [weak self] v in
                self?.store.update { $0.customization.formatting.showMessageAndPeerIds = v }
            })
            items.append(.toggle(title: vesperL("vesper.messages.context_menu_compact"), value: cfg.customization.interactions.compactContextMenu) { [weak self] v in
                self?.store.update { $0.customization.interactions.compactContextMenu = v }
            })

        case .channels:
            items.append(.toggle(title: vesperL("vesper.channels.hide_recommendations"), value: cfg.channels.hideSimilarChannels) { [weak self] v in
                self?.store.update { $0.channels.hideSimilarChannels = v }
            })
            items.append(.toggle(title: vesperL("vesper.channels.hide_reaction_bar"), value: cfg.channels.hideReactionBar) { [weak self] v in
                self?.store.update { $0.channels.hideReactionBar = v }
            })
            items.append(.toggle(title: vesperL("vesper.channels.open_comments_inline"), value: cfg.channels.compactDiscussionButton) { [weak self] v in
                self?.store.update { $0.channels.compactDiscussionButton = v }
            })
            items.append(.value(title: vesperL("vesper.channels.respect_protected"), detail: vesperL("vesper.common.enabled")))

        case .folders:
            items.append(.toggle(title: vesperL("vesper.folders.show_unread_counts"), value: cfg.customization.folders.showUnreadCounts) { [weak self] v in
                self?.store.update { $0.customization.folders.showUnreadCounts = v }
            })
            items.append(.toggle(title: vesperL("vesper.folders.hide_all_chats"), value: cfg.customization.folders.hideAllChatsTab) { [weak self] v in
                self?.store.update { $0.customization.folders.hideAllChatsTab = v }
            })
            items.append(.toggle(title: vesperL("vesper.folders.hide_archive_row"), value: cfg.customization.folders.hideArchiveRow) { [weak self] v in
                self?.store.update { $0.customization.folders.hideArchiveRow = v }
            })
            items.append(.toggle(title: vesperL("vesper.folders.pill_style"), value: cfg.customization.folders.pillStyleTabs) { [weak self] v in
                self?.store.update { $0.customization.folders.pillStyleTabs = v }
            })

        case .downloads:
            items.append(.stepper(title: vesperL("vesper.downloads.max_concurrent"), value: Double(cfg.downloads.maxConcurrentDownloads), min: 1, max: 8, step: 1, format: { String(format: "%.0f", $0) }) { [weak self] v in
                self?.store.update { $0.downloads.maxConcurrentDownloads = Int(v) }
            })
            items.append(.toggle(title: vesperL("vesper.downloads.verify_sha256"), value: cfg.downloads.verifySHA256) { [weak self] v in
                self?.store.update { $0.downloads.verifySHA256 = v }
            })
            items.append(.toggle(title: vesperL("vesper.downloads.deduplicate"), value: cfg.downloads.deduplicateFiles) { [weak self] v in
                self?.store.update { $0.downloads.deduplicateFiles = v }
            })
            items.append(.toggle(title: vesperL("vesper.downloads.preserve_filenames"), value: cfg.downloads.preserveOriginalFilenames) { [weak self] v in
                self?.store.update { $0.downloads.preserveOriginalFilenames = v }
            })
            items.append(.toggle(title: vesperL("vesper.downloads.wifi_only_large"), value: cfg.downloads.wifiOnlyForLargeFiles) { [weak self] v in
                self?.store.update { $0.downloads.wifiOnlyForLargeFiles = v }
            })
            items.append(.stepper(title: vesperL("vesper.downloads.retry_limit"), value: Double(cfg.downloads.retryLimit), min: 0, max: 10, step: 1, format: { String(format: "%.0f", $0) }) { [weak self] v in
                self?.store.update { $0.downloads.retryLimit = Int(v) }
            })

        case .media:
            items.append(.stepper(title: vesperL("vesper.media.sticker_size"), value: cfg.customization.theme.stickerSizePoints, min: 100, max: 260, step: 10, format: { String(format: "%.0f pt", $0) }) { [weak self] v in
                self?.store.update { $0.customization.theme.stickerSizePoints = v }
            })
            items.append(.toggle(title: vesperL("vesper.media.autoplay_videos"), value: cfg.media.autoplayVideos) { [weak self] v in
                self?.store.update { $0.media.autoplayVideos = v }
            })
            items.append(.toggle(title: vesperL("vesper.media.autoplay_gifs"), value: cfg.media.autoplayGIFs) { [weak self] v in
                self?.store.update { $0.media.autoplayGIFs = v }
            })
            items.append(.toggle(title: vesperL("vesper.media.enable_pip"), value: cfg.media.enablePiP) { [weak self] v in
                self?.store.update { $0.media.enablePiP = v }
            })
            items.append(.toggle(title: vesperL("vesper.media.enhanced_voice"), value: cfg.media.enhancedVoicePlayback) { [weak self] v in
                self?.store.update { $0.media.enhancedVoicePlayback = v }
            })
            items.append(.toggle(title: vesperL("vesper.media.resume_position"), value: cfg.media.resumeVideoPosition) { [weak self] v in
                self?.store.update { $0.media.resumeVideoPosition = v }
            })
            items.append(.toggle(title: vesperL("vesper.media.videotoolbox_hw"), value: cfg.media.preferHardwareVideoToolbox) { [weak self] v in
                self?.store.update { $0.media.preferHardwareVideoToolbox = v }
            })

        case .performance:
            items.append(.value(title: vesperL("vesper.performance.mode"), detail: vesperL(cfg.performance.mode.localizationKey)) { [weak self] in
                self?.pickOption(
                    title: vesperL("vesper.performance.mode"),
                    options: VesperPerformanceModeCode.allCases.map { (vesperL($0.localizationKey), $0) },
                    current: cfg.performance.mode
                ) { chosen in
                    self?.store.update { $0.performance.mode = chosen }
                    self?.reloadState()
                }
            })
            items.append(.toggle(title: vesperL("vesper.performance.adaptive_thermal"), value: cfg.performance.adaptiveThermalThrottling) { [weak self] v in
                self?.store.update { $0.performance.adaptiveThermalThrottling = v }
            })
            items.append(.toggle(title: vesperL("vesper.performance.lazy_modules"), value: cfg.performance.lazyModuleInit) { [weak self] v in
                self?.store.update { $0.performance.lazyModuleInit = v }
            })
            items.append(.toggle(title: vesperL("vesper.performance.sqlite_batching"), value: cfg.performance.sqliteBatching) { [weak self] v in
                self?.store.update { $0.performance.sqliteBatching = v }
            })
            items.append(.value(title: vesperL("vesper.performance.max_fps"), detail: "\(cfg.performance.targetMaxFPS) FPS") { [weak self] in
                self?.pickOption(
                    title: vesperL("vesper.performance.max_fps"),
                    options: [( "60 FPS", 60 ), ( "30 FPS", 30 ), ( "24 FPS", 24 )],
                    current: cfg.performance.targetMaxFPS
                ) { chosen in
                    self?.store.update { $0.performance.targetMaxFPS = chosen }
                    self?.reloadState()
                }
            })

        case .energy:
            items.append(.toggle(title: vesperL("vesper.energy.respect_low_power"), value: cfg.energy.respectLowPowerMode) { [weak self] v in
                self?.store.update { $0.energy.respectLowPowerMode = v }
            })
            items.append(.toggle(title: vesperL("vesper.energy.pause_bg_indexing"), value: cfg.energy.pauseBackgroundIndexing) { [weak self] v in
                self?.store.update { $0.energy.pauseBackgroundIndexing = v }
            })
            items.append(.toggle(title: vesperL("vesper.energy.disable_animations"), value: cfg.energy.disableNonEssentialAnimations) { [weak self] v in
                self?.store.update { $0.energy.disableNonEssentialAnimations = v }
            })
            items.append(.toggle(title: vesperL("vesper.energy.limit_prefetch"), value: cfg.energy.limitMediaPrefetch) { [weak self] v in
                self?.store.update { $0.energy.limitMediaPrefetch = v }
            })

        case .security:
            items.append(.toggle(title: vesperL("vesper.security.app_lock"), value: cfg.security.appLockEnabled) { [weak self] v in
                self?.store.update { $0.security.appLockEnabled = v }
            })
            items.append(.value(title: vesperL("vesper.security.auto_lock_secs"), detail: "\(cfg.security.autoLockSeconds) \(vesperL("vesper.common.seconds_suffix"))") { [weak self] in
                let suffix = vesperL("vesper.common.seconds_suffix")
                self?.pickOption(
                    title: vesperL("vesper.security.auto_lock_secs"),
                    options: [0, 15, 60, 300, 900].map { ("\($0) \(suffix)", $0) },
                    current: cfg.security.autoLockSeconds
                ) { chosen in
                    self?.store.update { $0.security.autoLockSeconds = chosen }
                    self?.reloadState()
                }
            })
            items.append(.toggle(title: vesperL("vesper.security.per_account_lock"), value: cfg.security.perAccountLockEnabled) { [weak self] v in
                self?.store.update { $0.security.perAccountLockEnabled = v }
            })
            items.append(.toggle(title: vesperL("vesper.security.per_chat_lock"), value: cfg.security.perChatLockEnabled) { [weak self] v in
                self?.store.update { $0.security.perChatLockEnabled = v }
            })
            items.append(.toggle(title: vesperL("vesper.security.switcher_blur"), value: cfg.security.blurInAppSwitcher) { [weak self] v in
                self?.store.update { $0.security.blurInAppSwitcher = v }
            })
            items.append(.toggle(title: vesperL("vesper.security.hide_notification_preview"), value: cfg.security.hideNotificationContent) { [weak self] v in
                self?.store.update { $0.security.hideNotificationContent = v }
            })
            items.append(.toggle(title: vesperL("vesper.security.qr_confirm_guard"), value: cfg.security.extraQRLoginConfirmation) { [weak self] v in
                self?.store.update { $0.security.extraQRLoginConfirmation = v }
            })
            let noWebKitStr = bridge.map { $0.isNoWebKitBuild ? vesperL("vesper.common.enabled") : vesperL("vesper.common.disabled") } ?? vesperL("vesper.common.unavailable")
            items.append(.value(title: vesperL("vesper.security.no_webkit_status"), detail: noWebKitStr))

        case .authorizations:
            items.append(.toggle(title: vesperL("vesper.auth.monitor_sessions"), value: cfg.authorizations.monitorActiveSessions) { [weak self] v in
                self?.store.update { $0.authorizations.monitorActiveSessions = v }
            })
            items.append(.toggle(title: vesperL("vesper.auth.alert_new_device"), value: cfg.authorizations.alertOnNewDevice) { [weak self] v in
                self?.store.update { $0.authorizations.alertOnNewDevice = v }
            })
            items.append(.toggle(title: vesperL("vesper.auth.remind_2fa"), value: cfg.authorizations.remindTwoStepVerification) { [weak self] v in
                self?.store.update { $0.authorizations.remindTwoStepVerification = v }
            })
            items.append(.toggle(title: vesperL("vesper.auth.redact_logs"), value: cfg.authorizations.redactSecretsInLogs) { [weak self] v in
                self?.store.update { $0.authorizations.redactSecretsInLogs = v }
            })

        case .linkFiltering:
            items.append(.value(title: vesperL("vesper.links.policy_mode"), detail: vesperL(cfg.linkFiltering.defaultPolicy.localizationKey)) { [weak self] in
                self?.pickOption(
                    title: vesperL("vesper.links.policy_mode"),
                    options: VesperLinkPolicyDecisionCode.allCases.map { (vesperL($0.localizationKey), $0) },
                    current: cfg.linkFiltering.defaultPolicy
                ) { chosen in
                    self?.store.update { $0.linkFiltering.defaultPolicy = chosen }
                    self?.reloadState()
                }
            })
            items.append(.toggle(title: vesperL("vesper.links.block_risk_domains"), value: cfg.linkFiltering.blockRiskIndicatorDomains) { [weak self] v in
                self?.store.update { $0.linkFiltering.blockRiskIndicatorDomains = v }
            })
            items.append(.toggle(title: vesperL("vesper.links.block_homographs"), value: cfg.linkFiltering.guardIDNHomographs) { [weak self] v in
                self?.store.update { $0.linkFiltering.guardIDNHomographs = v }
            })
            items.append(.toggle(title: vesperL("vesper.links.block_bidi"), value: cfg.linkFiltering.blockBidiAndControlChars) { [weak self] v in
                self?.store.update { $0.linkFiltering.blockBidiAndControlChars = v }
            })
            items.append(.toggle(title: vesperL("vesper.links.block_userinfo"), value: cfg.linkFiltering.blockUserinfoSmuggling) { [weak self] v in
                self?.store.update { $0.linkFiltering.blockUserinfoSmuggling = v }
            })
            items.append(.toggle(title: vesperL("vesper.links.block_auto_open"), value: cfg.linkFiltering.blockAutoOpenedDeepLinks) { [weak self] v in
                self?.store.update { $0.linkFiltering.blockAutoOpenedDeepLinks = v }
            })
            items.append(.stepper(title: vesperL("vesper.links.max_redirects"), value: Double(cfg.linkFiltering.maxRedirectDepth), min: 0, max: 10, step: 1, format: { String(format: "%.0f", $0) }) { [weak self] v in
                self?.store.update { $0.linkFiltering.maxRedirectDepth = Int(v) }
            })

        case .firefoxd:
            items.append(.toggle(title: vesperL("vesper.firefoxd.enabled"), value: cfg.firefoxd.enabled) { [weak self] v in
                self?.store.update { $0.firefoxd.enabled = v }
            })
            items.append(.value(title: vesperL("vesper.firefoxd.scheme"), detail: "\(cfg.firefoxd.preferredScheme.rawValue)://") { [weak self] in
                self?.pickOption(
                    title: vesperL("vesper.firefoxd.scheme"),
                    options: VesperFirefoxDScheme.allCases.map { ("\($0.rawValue)://", $0) },
                    current: cfg.firefoxd.preferredScheme
                ) { chosen in
                    self?.store.update { $0.firefoxd.preferredScheme = chosen }
                    self?.reloadState()
                }
            })
            items.append(.toggle(title: vesperL("vesper.firefoxd.confirm_before_open"), value: cfg.firefoxd.confirmBeforeOpen) { [weak self] v in
                self?.store.update { $0.firefoxd.confirmBeforeOpen = v }
            })
            items.append(.toggle(title: vesperL("vesper.firefoxd.fallback_copy"), value: cfg.firefoxd.fallbackCopyIfMissing) { [weak self] v in
                self?.store.update { $0.firefoxd.fallbackCopyIfMissing = v }
            })
            items.append(.value(title: vesperL("vesper.firefoxd.never_safari"), detail: vesperL("vesper.common.enabled")))
            let fxdStatus = bridge?.isFirefoxDAvailable.map { $0 ? vesperL("vesper.common.enabled") : vesperL("vesper.common.unavailable") } ?? vesperL("vesper.common.not_tested")
            items.append(.value(title: vesperL("vesper.firefoxd.status"), detail: fxdStatus))

        case .storage:
            items.append(.stepper(title: vesperL("vesper.storage.quota_mb"), value: Double(cfg.storage.quotaMB), min: 128, max: 16384, step: 128, format: { String(format: "%.0f MB", $0) }) { [weak self] v in
                self?.store.update { $0.storage.quotaMB = Int(v) }
            })
            items.append(.toggle(title: vesperL("vesper.storage.auto_clean_exports"), value: cfg.storage.autoCleanTemporaryExports) { [weak self] v in
                self?.store.update { $0.storage.autoCleanTemporaryExports = v }
            })
            items.append(.toggle(title: vesperL("vesper.storage.include_thumbnails"), value: cfg.storage.includeThumbnailsInQuota) { [weak self] v in
                self?.store.update { $0.storage.includeThumbnailsInQuota = v }
            })

        case .cache:
            items.append(.stepper(title: vesperL("vesper.cache.budget_mb"), value: Double(cfg.cache.rustCoreCacheBudgetMB), min: 16, max: 512, step: 16, format: { String(format: "%.0f MB", $0) }) { [weak self] v in
                self?.store.update { $0.cache.rustCoreCacheBudgetMB = Int(v) }
            })
            items.append(.toggle(title: vesperL("vesper.cache.trim_on_memory_warning"), value: cfg.cache.trimOnMemoryWarning) { [weak self] v in
                self?.store.update { $0.cache.trimOnMemoryWarning = v }
            })
            items.append(.stepper(title: vesperL("vesper.cache.ttl_hours"), value: Double(cfg.cache.defaultEntryTTLHours), min: 1, max: 168, step: 1, format: { String(format: "%.0f h", $0) }) { [weak self] v in
                self?.store.update { $0.cache.defaultEntryTTLHours = Int(v) }
            })
            items.append(.action(title: vesperL("vesper.cache.clear_action"), destructive: true) { [weak self] in
                self?.store.bridgeDelegate?.clearLocalVesperCache()
                self?.reloadState()
            })

        case .rustCore:
            let abiStr = bridge?.rustCoreABIVersion.map { "v\($0)" } ?? vesperL("vesper.common.unavailable")
            let testStr = bridge?.rustCoreSelfTestPassed.map { $0 ? "PASS" : "FAIL" } ?? vesperL("vesper.common.unavailable")
            let riskStr = bridge?.rustCoreRiskDomainCount.map { "\($0)" } ?? vesperL("vesper.common.unavailable")
            items.append(.value(title: vesperL("vesper.rust.abi_version"), detail: abiStr))
            items.append(.value(title: vesperL("vesper.rust.self_test"), detail: testStr))
            items.append(.value(title: vesperL("vesper.rust.risk_domain_count"), detail: riskStr))
            items.append(.toggle(title: vesperL("vesper.rust.enabled"), value: cfg.rustCore.enabled) { [weak self] v in
                self?.store.update { $0.rustCore.enabled = v }
            })
            items.append(.toggle(title: vesperL("vesper.rust.shadow_verify"), value: cfg.rustCore.shadowDifferentialVerification) { [weak self] v in
                self?.store.update { $0.rustCore.shadowDifferentialVerification = v }
            })

        case .diagnostics:
            if let snap = bridge?.diagnosticsCounters {
                items.append(.value(title: vesperL("vesper.diagnostics.link_checks"), detail: "\(snap.totalLinkChecks)"))
                items.append(.value(title: vesperL("vesper.diagnostics.links_denied"), detail: "\(snap.totalLinksDenied)"))
                items.append(.value(title: vesperL("vesper.diagnostics.links_confirmed"), detail: "\(snap.totalLinksConfirmed)"))
                items.append(.value(title: vesperL("vesper.diagnostics.redactions"), detail: "\(snap.totalRedactions)"))
                items.append(.value(title: vesperL("vesper.diagnostics.cache_usage"), detail: "\(snap.cacheEntries) / \(snap.cacheBytes) B"))
            } else {
                items.append(.value(title: vesperL("vesper.diagnostics.link_checks"), detail: vesperL("vesper.common.unavailable")))
                items.append(.value(title: vesperL("vesper.diagnostics.cache_usage"), detail: vesperL("vesper.common.unavailable")))
            }
            items.append(.action(title: vesperL("vesper.diagnostics.export_report"), destructive: false) { [weak self] in
                guard let self = self,
                      let data = self.store.bridgeDelegate?.exportRedactedDiagnosticsJSON() else {
                    self?.showAlert(title: vesperL("vesper.common.error"), message: vesperL("vesper.common.unavailable"))
                    return
                }
                if let delegate = self.hostDelegate {
                    delegate.vesperSettings(self, didExportJSON: data, suggestedFilename: "vesper-diagnostics-redacted.json")
                } else {
                    let share = UIActivityViewController(activityItems: [data], applicationActivities: nil)
                    self.present(share, animated: true)
                }
            })

        case .about:
            items.append(.value(title: vesperL("vesper.about.client_name"), detail: vesperL("vesper.app.name")))
            items.append(.value(title: vesperL("vesper.about.version"), detail: "0.1.0"))
            items.append(.value(title: vesperL("vesper.about.schema_version"), detail: "v\(VesperConfigurationV1.currentSchemaVersion)"))
            items.append(.value(title: vesperL("vesper.about.upstream"), detail: "Telegram-iOS"))
            items.append(.value(title: vesperL("vesper.about.license"), detail: vesperL("vesper.about.license_value")))
            items.append(.value(title: vesperL("vesper.about.build_note"), detail: ""))
        }

        if section != .diagnostics && section != .about {
            items.append(.action(title: vesperL("vesper.general.reset_section"), destructive: true) { [weak self] in
                self?.confirmResetSection()
            })
        }

        self.rows = items
    }

    // MARK: - UITableViewDataSource

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return rows.count
    }

    public override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        return vesperL(self.section.footerKey)
    }

    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let palette = store.configuration.customization.theme.resolvedPalette()
        let cell = tableView.dequeueReusableCell(withIdentifier: "VesperDetailCell", for: indexPath)
        cell.accessoryView = nil
        cell.accessoryType = .none
        cell.selectionStyle = .default
        cell.backgroundColor = palette.surface.uiColor

        var content = cell.defaultContentConfiguration()
        content.textProperties.color = palette.primaryText.uiColor
        content.secondaryTextProperties.color = palette.secondaryText.uiColor

        switch rows[indexPath.row] {
        case .toggle(let title, let value, let onChange):
            content.text = title
            cell.selectionStyle = .none
            let sw = UISwitch()
            sw.isOn = value
            sw.onTintColor = palette.accent.uiColor
            sw.addAction(UIAction { _ in onChange(sw.isOn) }, for: .valueChanged)
            cell.accessoryView = sw

        case .value(let title, let detail, let onTap):
            content.text = title
            content.secondaryText = detail.isEmpty ? nil : detail
            content.textProperties.numberOfLines = 0
            cell.accessoryType = onTap != nil ? .disclosureIndicator : .none
            cell.selectionStyle = onTap != nil ? .default : .none

        case .stepper(let title, let value, let minVal, let maxVal, let step, let format, let onChange):
            content.text = title
            content.secondaryText = format(value)
            cell.selectionStyle = .none
            let stepper = UIStepper()
            stepper.minimumValue = minVal
            stepper.maximumValue = maxVal
            stepper.stepValue = step
            stepper.value = value
            stepper.addAction(UIAction { [weak self] _ in
                onChange(stepper.value)
                self?.reloadState()
            }, for: .valueChanged)
            cell.accessoryView = stepper

        case .action(let title, let destructive, _):
            content.text = title
            content.textProperties.color = destructive ? palette.destructive.uiColor : palette.accent.uiColor
        }

        cell.contentConfiguration = content
        return cell
    }

    public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch rows[indexPath.row] {
        case .value(_, _, let onTap):
            onTap?()
        case .action(_, _, let onTap):
            onTap()
        default:
            break
        }
    }

    // MARK: - Helpers

    private func pickOption<T: Equatable>(
        title: String,
        options: [(String, T)],
        current: T,
        onSelect: @escaping (T) -> Void
    ) {
        let sheet = UIAlertController(title: title, message: nil, preferredStyle: .actionSheet)
        for (label, value) in options {
            let prefix = (value == current) ? "✓ " : ""
            sheet.addAction(UIAlertAction(title: prefix + label, style: .default) { _ in
                onSelect(value)
            })
        }
        sheet.addAction(UIAlertAction(title: vesperL("vesper.common.cancel"), style: .cancel))
        if let pop = sheet.popoverPresentationController {
            pop.sourceView = view
            pop.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        }
        present(sheet, animated: true)
    }

    private func confirmResetSection() {
        let secTitle = vesperL(section.titleKey)
        let alert = UIAlertController(
            title: vesperL("vesper.general.reset_section.title"),
            message: VesperLocalization.shared.format("vesper.general.reset_section.message", secTitle),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: vesperL("vesper.common.cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: vesperL("vesper.common.reset"), style: .destructive) { [weak self] _ in
            guard let self = self else { return }
            self.store.resetSection(self.section)
            self.reloadState()
        })
        present(alert, animated: true)
    }

    private func showAlert(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: vesperL("vesper.common.ok"), style: .default))
        present(alert, animated: true)
    }
}

#endif
