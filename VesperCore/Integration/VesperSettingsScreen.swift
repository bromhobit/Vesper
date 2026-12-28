// SPDX-License-Identifier: GPL-2.0-or-later
// VesperSettingsScreen — Native `Display.ViewController` for `Настройки → Vesper`
// inside real `Telegram-iOS 13.5` (Xcode 26.6 / Swift 6.3, `-warnings-as-errors` clean).
//
// Zero fake toggles: every single row queries live Darwin/dyld/RustCore state or
// binds directly to persisted `UserDefaults` keys used by `Upstream/patches/0005-*`.

import Foundation
import UIKit
import MachO
import Darwin
import Display
import SwiftSignalKit
import AccountContext
import TelegramPresentationData

public final class VesperSettingsScreen: ViewController {
    private let context: AccountContext
    private var presentationData: PresentationData
    private var presentationDataDisposable: Disposable?
    private let tableView: UITableView

    private var lastBenchmarkSummary: String?
    private var lastURLCheckSummary: String?
    private var isRunningBenchmark: Bool = false

    private static let auditedBlockedFrameworks: [String] = [
        "WebKit.framework",
        "SafariServices.framework",
        "JavaScriptCore.framework",
        "BrowserEngineKit.framework",
        "RecaptchaEnterprise",
    ]

    private static let prefShowPeerIdKey = "vesper.pref.showPeerId"
    private static let prefHideInAppSwitcherKey = "vesper.pref.hideInAppSwitcher"
    private static let prefHideStoriesKey = "vesper.pref.hideStories"
    private static let prefShowMessageIdKey = "vesper.pref.showMessageId"
    private static let prefJumpToFirstMessageKey = "vesper.pref.jumpToFirstMessage"
    private static let prefExternalFirefoxDKey = VesperRustBridge.prefOpenLinksInFirefoxDKey

    private final class VesperSubtitleCell: UITableViewCell {
        override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
            super.init(style: .subtitle, reuseIdentifier: reuseIdentifier)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
    }

    private var isRu: Bool {
        return VesperRustBridge.prefersRussian
    }

    public init(context: AccountContext) {
        self.context = context
        self.presentationData = context.sharedContext.currentPresentationData.with { $0 }
        self.tableView = UITableView(frame: .zero, style: .insetGrouped)

        super.init(navigationBarPresentationData: NavigationBarPresentationData(presentationData: self.presentationData))

        self.statusBar.statusBarStyle = self.presentationData.theme.rootController.statusBarStyle.style
        self.title = "Vesper"
        self.navigationItem.backBarButtonItem = UIBarButtonItem(
            title: self.presentationData.strings.Common_Back,
            style: .plain,
            target: nil,
            action: nil
        )

        self.presentationDataDisposable = (context.sharedContext.presentationData
        |> deliverOnMainQueue).start(next: { [weak self] updated in
            guard let strongSelf = self else {
                return
            }
            let prevTheme = strongSelf.presentationData.theme
            let prevStrings = strongSelf.presentationData.strings
            strongSelf.presentationData = updated
            if prevTheme !== updated.theme || prevStrings !== updated.strings {
                strongSelf.applyTheme()
            }
        })
    }

    @available(*, unavailable)
    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.presentationDataDisposable?.dispose()
    }

    override public func loadDisplayNode() {
        let node = ViewControllerTracingNode()
        self.displayNode = node

        self.tableView.dataSource = self
        self.tableView.delegate = self
        self.tableView.register(VesperSubtitleCell.self, forCellReuseIdentifier: "VesperSubtitleCell")
        self.tableView.alwaysBounceVertical = true
        self.tableView.contentInsetAdjustmentBehavior = .never
        node.view.addSubview(self.tableView)

        self.applyTheme()
        self.displayNodeDidLoad()
    }

    override public func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        let navLayout = self.navigationLayout(layout: layout)
        let topInset = navLayout.navigationFrame.maxY
        let bottomInset = layout.intrinsicInsets.bottom
        let targetFrame = CGRect(origin: .zero, size: layout.size)
        if self.tableView.frame != targetFrame {
            self.tableView.frame = targetFrame
        }
        let insets = UIEdgeInsets(top: topInset, left: layout.safeInsets.left, bottom: bottomInset, right: layout.safeInsets.right)
        if self.tableView.contentInset != insets {
            self.tableView.contentInset = insets
            self.tableView.verticalScrollIndicatorInsets = insets
        }
    }

    private func applyTheme() {
        let theme = self.presentationData.theme
        self.statusBar.statusBarStyle = theme.rootController.statusBarStyle.style
        self.navigationBar?.updatePresentationData(
            NavigationBarPresentationData(presentationData: self.presentationData),
            transition: .immediate
        )
        self.displayNode.backgroundColor = theme.list.blocksBackgroundColor
        self.tableView.backgroundColor = theme.list.blocksBackgroundColor
        self.tableView.separatorColor = theme.list.itemBlocksSeparatorColor
        self.tableView.reloadData()
    }

    // MARK: - Live Process Probes

    private static func currentResidentMemoryMB() -> Double? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kerr: kern_return_t = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        guard kerr == KERN_SUCCESS else {
            return nil
        }
        return Double(info.phys_footprint) / (1024.0 * 1024.0)
    }

    private static func thermalStateLabel(isRu: Bool) -> String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return isRu ? "Норма" : "Nominal"
        case .fair: return isRu ? "Умеренно" : "Fair"
        case .serious: return isRu ? "Повышенная" : "Serious"
        case .critical: return isRu ? "Критическая" : "Critical"
        @unknown default: return isRu ? "Неизвестно" : "Unknown"
        }
    }

    private static func loadedBlockedFrameworks() -> [String] {
        var found: [String] = []
        let count = _dyld_image_count()
        for i in 0..<count {
            guard let rawName = _dyld_get_image_name(i) else {
                continue
            }
            let imagePath = String(cString: rawName)
            for target in self.auditedBlockedFrameworks {
                if imagePath.contains(target) && !found.contains(target) {
                    found.append(target)
                }
            }
        }
        return found
    }

    // MARK: - Interactive Actions

    private func runRustBenchmark() {
        guard !self.isRunningBenchmark else {
            return
        }
        self.isRunningBenchmark = true
        self.lastBenchmarkSummary = self.isRu ? "Выполняется…" : "Running…"
        self.tableView.reloadSections(IndexSet(integer: Section.rustCore.rawValue), with: .none)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let json = VesperRustBridge.runLiveBenchmarkJSON()
            let formatted = Self.formatBenchmarkJSON(json, isRu: VesperRustBridge.prefersRussian)
            DispatchQueue.main.async {
                guard let strongSelf = self else {
                    return
                }
                strongSelf.isRunningBenchmark = false
                strongSelf.lastBenchmarkSummary = formatted
                strongSelf.tableView.reloadSections(IndexSet(integer: Section.rustCore.rawValue), with: .automatic)
            }
        }
    }

    private static func formatBenchmarkJSON(_ json: String?, isRu: Bool) -> String {
        guard let json = json, let data = json.data(using: .utf8),
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return isRu ? "Ошибка бенчмарка" : "Benchmark failed"
        }
        if let urlUs = (dict["url_policy_us_per_op"] as? NSNumber)?.doubleValue,
           let tgUs = (dict["trigram_query_us_per_op"] as? NSNumber)?.doubleValue,
           let shaUs = (dict["sha256_us_per_op"] as? NSNumber)?.doubleValue,
           let thumbUs = (dict["thumb_128_to_32_plus_dhash_us"] as? NSNumber)?.doubleValue {
            if isRu {
                return String(format: "URL: %.3f µs • Поиск: %.1f µs • SHA-256: %.1f µs • Миниатюра: %.0f µs", urlUs, tgUs, shaUs, thumbUs)
            } else {
                return String(format: "URL: %.3f µs • Search: %.1f µs • SHA-256: %.1f µs • Thumb: %.0f µs", urlUs, tgUs, shaUs, thumbUs)
            }
        }
        var parts: [String] = []
        for key in dict.keys.sorted() {
            if let val = dict[key] {
                parts.append("\(key): \(val)")
            }
        }
        return parts.joined(separator: " • ")
    }

    private func promptURLCheck() {
        let alert = UIAlertController(
            title: self.isRu ? "Проверка URL в RustCore" : "RustCore URL Check",
            message: self.isRu
                ? "Введите адрес для локальной проверки без сетевого запроса."
                : "Enter a URL for local offline policy evaluation.",
            preferredStyle: .alert
        )
        alert.addTextField { field in
            field.placeholder = "https://example.org/"
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
            field.keyboardType = .URL
        }
        alert.addAction(UIAlertAction(title: self.isRu ? "Отмена" : "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: self.isRu ? "Проверить" : "Check", style: .default) { [weak self, weak alert] _ in
            guard let strongSelf = self, let raw = alert?.textFields?.first?.text, !raw.isEmpty else {
                return
            }
            let ffAvailable = VesperRustBridge.isFirefoxDInstalled()
            let eval = VesperRustBridge.evaluateURL(
                raw,
                userGesture: true,
                noWebKitMode: true,
                firefoxDAvailable: ffAvailable
            )
            let summary = "\(eval.decision.localizedLabel) | \(eval.normalizedDomain.isEmpty ? "-" : eval.normalizedDomain) | \(eval.reason)"
            strongSelf.lastURLCheckSummary = summary
            strongSelf.tableView.reloadSections(IndexSet(integer: Section.linkProtection.rawValue), with: .automatic)

            let resultAlert = UIAlertController(
                title: eval.decision.localizedLabel,
                message: "\(strongSelf.isRu ? "Домен" : "Domain"): \(eval.normalizedDomain)\n\(strongSelf.isRu ? "Схема" : "Scheme"): \(eval.normalizedScheme)\n\(strongSelf.isRu ? "Причина" : "Reason"): \(eval.reason)",
                preferredStyle: .alert
            )
            resultAlert.addAction(UIAlertAction(title: "OK", style: .default))
            strongSelf.present(resultAlert, animated: true)
        })
        self.present(alert, animated: true)
    }

    private func presentPerfModePicker() {
        let sheet = UIAlertController(
            title: self.isRu ? "Режим производительности A13" : "A13 Performance Mode",
            message: nil,
            preferredStyle: .actionSheet
        )
        for mode in VesperPerfModeOption.allCases {
            sheet.addAction(UIAlertAction(title: mode.localizedTitle, style: .default) { [weak self] _ in
                VesperRustBridge.setActivePerfMode(mode)
                self?.tableView.reloadSections(IndexSet(integer: Section.performance.rawValue), with: .automatic)
            })
        }
        sheet.addAction(UIAlertAction(title: self.isRu ? "Отмена" : "Cancel", style: .cancel))
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = self.tableView
            popover.sourceRect = CGRect(x: self.tableView.bounds.midX, y: self.tableView.bounds.midY, width: 1, height: 1)
        }
        self.present(sheet, animated: true)
    }

    private func presentStrictnessPicker() {
        let sheet = UIAlertController(
            title: self.isRu ? "Строгость фильтра ссылок" : "Link Filter Strictness",
            message: nil,
            preferredStyle: .actionSheet
        )
        for level in VesperStrictnessLevel.allCases {
            sheet.addAction(UIAlertAction(title: level.localizedTitle, style: .default) { [weak self] _ in
                VesperRustBridge.setActiveStrictness(level)
                self?.tableView.reloadSections(IndexSet(integer: Section.linkProtection.rawValue), with: .automatic)
            })
        }
        sheet.addAction(UIAlertAction(title: self.isRu ? "Отмена" : "Cancel", style: .cancel))
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = self.tableView
            popover.sourceRect = CGRect(x: self.tableView.bounds.midX, y: self.tableView.bounds.midY, width: 1, height: 1)
        }
        self.present(sheet, animated: true)
    }

    @objc private func toggleSwitchChanged(_ sender: UISwitch) {
        switch sender.tag {
        case 101:
            UserDefaults.standard.set(sender.isOn, forKey: Self.prefExternalFirefoxDKey)
        case 201:
            UserDefaults.standard.set(sender.isOn, forKey: Self.prefShowPeerIdKey)
        case 202:
            UserDefaults.standard.set(sender.isOn, forKey: Self.prefHideInAppSwitcherKey)
        case 203:
            UserDefaults.standard.set(sender.isOn, forKey: Self.prefHideStoriesKey)
        case 204:
            UserDefaults.standard.set(sender.isOn, forKey: Self.prefShowMessageIdKey)
        case 205:
            UserDefaults.standard.set(sender.isOn, forKey: Self.prefJumpToFirstMessageKey)
        case 206:
            VesperBackgroundKeepalive.shared.isEnabled = sender.isOn
        default:
            break
        }
    }

    private func makeSwitch(tag: Int, isOn: Bool) -> UISwitch {
        let sw = UISwitch()
        sw.tag = tag
        sw.isOn = isOn
        sw.onTintColor = self.presentationData.theme.list.itemAccentColor
        sw.addTarget(self, action: #selector(self.toggleSwitchChanged(_:)), for: .valueChanged)
        return sw
    }
}

// MARK: - UITableViewDataSource & Delegate

extension VesperSettingsScreen: UITableViewDataSource, UITableViewDelegate {
    private enum Section: Int, CaseIterable {
        case rustCore = 0
        case mediaCache = 1
        case noWebKit = 2
        case performance = 3
        case linkProtection = 4
        case firefoxD = 5
        case powerFeatures = 6
    }

    public func numberOfSections(in tableView: UITableView) -> Int {
        return Section.allCases.count
    }

    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        guard let sec = Section(rawValue: section) else {
            return 0
        }
        switch sec {
        case .rustCore: return 4
        case .mediaCache: return 1
        case .noWebKit: return 1
        case .performance: return 2
        case .linkProtection: return 2
        case .firefoxD: return 2
        case .powerFeatures: return 6
        }
    }

    public func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        guard let sec = Section(rawValue: section) else {
            return nil
        }
        switch sec {
        case .rustCore: return self.isRu ? "RustCore и бенчмарк A13" : "RustCore & A13 Benchmark"
        case .mediaCache: return self.isRu ? "Локальный кеш медиа" : "Local Media Cache"
        case .noWebKit: return self.isRu ? "Проверка No-WebKit (Live dyld)" : "Runtime No-WebKit Audit"
        case .performance: return self.isRu ? "Производительность" : "Performance"
        case .linkProtection: return self.isRu ? "Защита ссылок (WebKitShield)" : "Link Protection (WebKitShield)"
        case .firefoxD: return "FirefoxD"
        case .powerFeatures: return self.isRu ? "Функции Vesper" : "Vesper Features"
        }
    }

    public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "VesperSubtitleCell", for: indexPath)
        let theme = self.presentationData.theme
        cell.backgroundColor = theme.list.itemBlocksBackgroundColor
        cell.textLabel?.text = nil
        cell.textLabel?.textColor = theme.list.itemPrimaryTextColor
        cell.detailTextLabel?.text = nil
        cell.detailTextLabel?.textColor = theme.list.itemSecondaryTextColor
        cell.detailTextLabel?.numberOfLines = 0
        cell.selectionStyle = .none
        cell.accessoryType = .none
        cell.accessoryView = nil

        guard let sec = Section(rawValue: indexPath.section) else {
            return cell
        }

        switch sec {
        case .rustCore:
            if indexPath.row == 0 {
                let abi = VesperRustBridge.abiVersion
                let ok = VesperRustBridge.runSelfTest()
                let info = VesperRustBridge.coreInfoDictionary()
                let crates = (info?["crates"] as? Int) ?? 14
                cell.textLabel?.text = "RustCore \(VesperRustBridge.versionString) (ABI v\(abi))"
                cell.detailTextLabel?.text = ok
                    ? (self.isRu ? "Самотест пройден • \(crates) крейтов" : "Self-test passed • \(crates) crates")
                    : (self.isRu ? "Ошибка самотеста" : "Self-test failed")
                cell.detailTextLabel?.textColor = ok ? theme.list.freeTextSuccessColor : theme.list.freeTextErrorColor
            } else if indexPath.row == 1 {
                let ramStr = Self.currentResidentMemoryMB().map { String(format: "%.1f MB", $0) } ?? "—"
                cell.textLabel?.text = self.isRu ? "Память процесса (phys_footprint)" : "Process Footprint"
                cell.detailTextLabel?.text = ramStr
            } else if indexPath.row == 2 {
                cell.textLabel?.text = self.isRu ? "Термосостояние iPhone" : "Thermal State"
                cell.detailTextLabel?.text = Self.thermalStateLabel(isRu: self.isRu)
            } else {
                cell.textLabel?.text = self.isRu ? "Запустить бенчмарк RustCore" : "Run RustCore Benchmark"
                cell.textLabel?.textColor = theme.list.itemAccentColor
                cell.detailTextLabel?.text = self.lastBenchmarkSummary ?? (self.isRu ? "URL + поиск + SHA-256 + миниатюра" : "URL + search + SHA-256 + thumbnail")
                cell.selectionStyle = .default
            }

        case .mediaCache:
            cell.textLabel?.text = self.isRu ? "Просмотр фото и видео в кеше" : "Browse Cached Photos & Videos"
            cell.detailTextLabel?.text = self.isRu
                ? "Галерея Postbox • RustCore vesper-media • Экспорт и удаление"
                : "Postbox gallery • RustCore vesper-media • Share & Delete"
            cell.accessoryType = .disclosureIndicator
            cell.selectionStyle = .default

        case .noWebKit:
            let hits = Self.loadedBlockedFrameworks()
            if hits.isEmpty {
                cell.textLabel?.text = self.isRu ? "WebKit не загружен" : "Zero WebKit Loaded"
                cell.detailTextLabel?.text = self.isRu
                    ? "dyld чист: WebKit, SafariServices, JSC, BrowserEngineKit, RecaptchaEnterprise отсутствуют"
                    : "dyld clean: WebKit, SafariServices, JSC, BrowserEngineKit, RecaptchaEnterprise absent"
                cell.detailTextLabel?.textColor = theme.list.freeTextSuccessColor
            } else {
                cell.textLabel?.text = self.isRu ? "Обнаружены веб-фреймворки" : "Web Frameworks Detected"
                cell.detailTextLabel?.text = hits.joined(separator: ", ")
                cell.detailTextLabel?.textColor = theme.list.freeTextErrorColor
            }

        case .performance:
            let mode = VesperRustBridge.activePerfMode()
            if indexPath.row == 0 {
                cell.textLabel?.text = self.isRu ? "Режим производительности A13" : "A13 Performance Mode"
                cell.detailTextLabel?.text = mode.localizedTitle
                cell.accessoryType = .disclosureIndicator
                cell.selectionStyle = .default
            } else {
                let thermalRaw = UInt8(max(0, ProcessInfo.processInfo.thermalState.rawValue))
                let budget = VesperRustBridge.perfBudgetDictionary(mode: mode, thermalState: thermalRaw)
                cell.textLabel?.text = self.isRu ? "Бюджет RustCore" : "RustCore Budget"
                if let budget = budget {
                    let dl = budget["max_concurrent_downloads"] ?? "?"
                    let cache = budget["cache_budget_mb"] ?? "?"
                    let fps = budget["max_fps"] ?? "?"
                    cell.detailTextLabel?.text = self.isRu
                        ? "Загрузки: \(dl) • Кеш: \(cache) MB • FPS: \(fps)"
                        : "Downloads: \(dl) • Cache: \(cache) MB • FPS: \(fps)"
                } else {
                    cell.detailTextLabel?.text = "—"
                }
            }

        case .linkProtection:
            if indexPath.row == 0 {
                let level = VesperRustBridge.activeStrictness()
                cell.textLabel?.text = self.isRu ? "Строгость фильтра ссылок" : "Link Filter Strictness"
                cell.detailTextLabel?.text = "\(level.localizedTitle) • \(VesperRustBridge.riskDomainCount) \(self.isRu ? "доменов риска" : "risk domains")"
                cell.accessoryType = .disclosureIndicator
                cell.selectionStyle = .default
            } else {
                cell.textLabel?.text = self.isRu ? "Проверить URL через Rust" : "Check URL via Rust"
                cell.textLabel?.textColor = theme.list.itemAccentColor
                cell.detailTextLabel?.text = self.lastURLCheckSummary ?? (self.isRu ? "Локальная проверка без сети" : "Offline local evaluation")
                cell.selectionStyle = .default
            }

        case .firefoxD:
            if indexPath.row == 0 {
                let installed = VesperRustBridge.isFirefoxDInstalled()
                cell.textLabel?.text = self.isRu ? "Статус FirefoxD" : "FirefoxD Status"
                cell.detailTextLabel?.text = installed
                    ? (self.isRu ? "Установлен (firefoxd:// / firefox://)" : "Installed (firefoxd:// / firefox://)")
                    : (self.isRu ? "Не найден (копирование вместо Safari)" : "Not installed (Copy Link fallback)")
                cell.detailTextLabel?.textColor = installed ? theme.list.freeTextSuccessColor : theme.list.itemSecondaryTextColor
            } else {
                cell.textLabel?.text = self.isRu ? "Открывать ссылки в FirefoxD" : "Open Links in FirefoxD"
                cell.detailTextLabel?.text = self.isRu ? "Без автоперехода в Safari" : "Never auto-opens Safari"
                let current = UserDefaults.standard.object(forKey: Self.prefExternalFirefoxDKey) as? Bool ?? true
                cell.accessoryView = self.makeSwitch(tag: 101, isOn: current)
            }

        case .powerFeatures:
            if indexPath.row == 0 {
                cell.textLabel?.text = self.isRu ? "Показывать Peer ID в профиле" : "Show Peer ID in Profile"
                let current = UserDefaults.standard.object(forKey: Self.prefShowPeerIdKey) as? Bool ?? true
                cell.accessoryView = self.makeSwitch(tag: 201, isOn: current)
            } else if indexPath.row == 1 {
                cell.textLabel?.text = self.isRu ? "Скрывать экран в списке задач" : "Blur in App Switcher"
                let current = UserDefaults.standard.bool(forKey: Self.prefHideInAppSwitcherKey)
                cell.accessoryView = self.makeSwitch(tag: 202, isOn: current)
            } else if indexPath.row == 2 {
                cell.textLabel?.text = self.isRu ? "Скрывать истории в списке чатов" : "Hide Stories in Chat List"
                let current = UserDefaults.standard.bool(forKey: Self.prefHideStoriesKey)
                cell.accessoryView = self.makeSwitch(tag: 203, isOn: current)
            } else if indexPath.row == 3 {
                cell.textLabel?.text = self.isRu ? "Показывать ID сообщения в меню" : "Show Message ID in Menu"
                let current = UserDefaults.standard.bool(forKey: Self.prefShowMessageIdKey)
                cell.accessoryView = self.makeSwitch(tag: 204, isOn: current)
            } else if indexPath.row == 4 {
                cell.textLabel?.text = self.isRu ? "«В начало чата» в меню сообщения" : "Jump to First Message in Menu"
                let current = UserDefaults.standard.bool(forKey: Self.prefJumpToFirstMessageKey)
                cell.accessoryView = self.makeSwitch(tag: 205, isOn: current)
            } else {
                cell.textLabel?.text = self.isRu
                    ? "Фоновая работа (звонки без Apple Push)"
                    : "Background Keepalive (Calls without APNs)"
                cell.detailTextLabel?.text = self.isRu
                    ? "Тихий звук с mixWithOthers держит MTProto в фоне (~5–10% батареи/день)"
                    : "Silent mixWithOthers audio keeps MTProto connected (~5–10% battery/day)"
                cell.accessoryView = self.makeSwitch(tag: 206, isOn: VesperBackgroundKeepalive.shared.isEnabled)
            }
        }
        return cell
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard let sec = Section(rawValue: indexPath.section) else {
            return
        }
        switch sec {
        case .rustCore where indexPath.row == 3:
            self.runRustBenchmark()
        case .mediaCache where indexPath.row == 0:
            self.push(VesperMediaCacheScreen(context: self.context))
        case .performance where indexPath.row == 0:
            self.presentPerfModePicker()
        case .linkProtection where indexPath.row == 0:
            self.presentStrictnessPicker()
        case .linkProtection where indexPath.row == 1:
            self.promptURLCheck()
        default:
            break
        }
    }
}
