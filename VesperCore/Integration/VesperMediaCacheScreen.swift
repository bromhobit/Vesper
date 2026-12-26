// SPDX-License-Identifier: GPL-2.0-or-later
// VesperMediaCacheScreen — Native 60 FPS Photo & Video Cache Viewer powered by RustCore (`vesper-media`).
//
// Scans Postbox's media cache directories inside the active App Group (`group.<bundleID>`),
// deduplicates hardlinked `_partial` pairs by inode, classifies extensionless media files via
// Rust `vesper_media_inspect_json` (JPEG/PNG/WebP/GIF/MP4/MOV), and renders a 3-column grid
// with pinch-to-zoom photo preview, hardware VideoToolbox `AVPlayerViewController` playback,
// Share/Save export, and memory-warning cache eviction. Zero WebKit imports.

import Foundation
import UIKit
import AVFoundation
import AVKit
import ImageIO
import Display
import SwiftSignalKit
import AccountContext
import TelegramPresentationData

private enum VesperCachedMediaKind: Sendable {
    case photo
    case video
}

private struct VesperCachedMediaItem: Sendable {
    let url: URL
    let kind: VesperCachedMediaKind
    let format: String
    let fileExtension: String
    let width: Int
    let height: Int
    let durationMs: Int
    let fileSize: Int64
    let modifiedDate: Date
}

private final class VesperMediaGridCell: UICollectionViewCell {
    static let reuseId = "VesperMediaGridCell"

    let imageView: UIImageView = {
        let iv = UIImageView()
        iv.contentMode = .scaleAspectFill
        iv.clipsToBounds = true
        iv.translatesAutoresizingMaskIntoConstraints = false
        return iv
    }()

    private let badgeContainer: UIView = {
        let v = UIView()
        v.backgroundColor = UIColor.black.withAlphaComponent(0.68)
        v.layer.cornerRadius = 5.0
        v.clipsToBounds = true
        v.translatesAutoresizingMaskIntoConstraints = false
        return v
    }()

    private let badgeLabel: UILabel = {
        let lbl = UILabel()
        lbl.font = UIFont.monospacedDigitSystemFont(ofSize: 10.0, weight: .semibold)
        lbl.textColor = .white
        lbl.translatesAutoresizingMaskIntoConstraints = false
        return lbl
    }()

    var representedPath: String?

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.contentView.backgroundColor = UIColor(white: 0.14, alpha: 1.0)
        self.contentView.addSubview(self.imageView)
        self.contentView.addSubview(self.badgeContainer)
        self.badgeContainer.addSubview(self.badgeLabel)

        NSLayoutConstraint.activate([
            self.imageView.topAnchor.constraint(equalTo: self.contentView.topAnchor),
            self.imageView.leadingAnchor.constraint(equalTo: self.contentView.leadingAnchor),
            self.imageView.trailingAnchor.constraint(equalTo: self.contentView.trailingAnchor),
            self.imageView.bottomAnchor.constraint(equalTo: self.contentView.bottomAnchor),

            self.badgeContainer.trailingAnchor.constraint(equalTo: self.contentView.trailingAnchor, constant: -4.0),
            self.badgeContainer.bottomAnchor.constraint(equalTo: self.contentView.bottomAnchor, constant: -4.0),

            self.badgeLabel.topAnchor.constraint(equalTo: self.badgeContainer.topAnchor, constant: 2.0),
            self.badgeLabel.bottomAnchor.constraint(equalTo: self.badgeContainer.bottomAnchor, constant: -2.0),
            self.badgeLabel.leadingAnchor.constraint(equalTo: self.badgeContainer.leadingAnchor, constant: 4.0),
            self.badgeLabel.trailingAnchor.constraint(equalTo: self.badgeContainer.trailingAnchor, constant: -4.0),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        self.representedPath = nil
        self.imageView.image = nil
        self.badgeLabel.text = nil
        self.badgeContainer.isHidden = true
    }

    func configureBadge(text: String?) {
        if let text = text, !text.isEmpty {
            self.badgeLabel.text = text
            self.badgeContainer.isHidden = false
        } else {
            self.badgeLabel.text = nil
            self.badgeContainer.isHidden = true
        }
    }
}

private final class VesperPhotoPreviewViewController: UIViewController, UIScrollViewDelegate {
    private let item: VesperCachedMediaItem
    private let shareURL: URL
    private let onDelete: (() -> Void)?

    private let scrollView = UIScrollView()
    private let imageView = UIImageView()
    private let infoLabel = UILabel()

    init(item: VesperCachedMediaItem, shareURL: URL, onDelete: (() -> Void)?) {
        self.item = item
        self.shareURL = shareURL
        self.onDelete = onDelete
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        self.view.backgroundColor = .black

        let isRu = VesperRustBridge.prefersRussian
        self.title = self.item.format.uppercased()
        self.navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: isRu ? "Закрыть" : "Close",
            style: .plain,
            target: self,
            action: #selector(self.closeTapped)
        )
        let shareBtn = UIBarButtonItem(
            barButtonSystemItem: .action,
            target: self,
            action: #selector(self.shareTapped)
        )
        let deleteBtn = UIBarButtonItem(
            barButtonSystemItem: .trash,
            target: self,
            action: #selector(self.deleteTapped)
        )
        self.navigationItem.rightBarButtonItems = [shareBtn, deleteBtn]

        self.scrollView.delegate = self
        self.scrollView.minimumZoomScale = 1.0
        self.scrollView.maximumZoomScale = 4.0
        self.scrollView.showsHorizontalScrollIndicator = false
        self.scrollView.showsVerticalScrollIndicator = false
        self.scrollView.translatesAutoresizingMaskIntoConstraints = false
        self.view.addSubview(self.scrollView)

        self.imageView.contentMode = .scaleAspectFit
        self.imageView.translatesAutoresizingMaskIntoConstraints = false
        self.scrollView.addSubview(self.imageView)

        let sizeStr = ByteCountFormatter.string(fromByteCount: self.item.fileSize, countStyle: .file)
        let dims = (self.item.width > 0 && self.item.height > 0) ? "\(self.item.width)×\(self.item.height) • " : ""
        self.infoLabel.text = "\(self.item.format.uppercased()) • \(dims)\(sizeStr)"
        self.infoLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 12.0, weight: .medium)
        self.infoLabel.textColor = UIColor(white: 0.85, alpha: 1.0)
        self.infoLabel.textAlignment = .center
        self.infoLabel.backgroundColor = UIColor.black.withAlphaComponent(0.6)
        self.infoLabel.layer.cornerRadius = 8.0
        self.infoLabel.clipsToBounds = true
        self.infoLabel.translatesAutoresizingMaskIntoConstraints = false
        self.view.addSubview(self.infoLabel)

        NSLayoutConstraint.activate([
            self.scrollView.topAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.topAnchor),
            self.scrollView.leadingAnchor.constraint(equalTo: self.view.leadingAnchor),
            self.scrollView.trailingAnchor.constraint(equalTo: self.view.trailingAnchor),
            self.scrollView.bottomAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.bottomAnchor),

            self.imageView.widthAnchor.constraint(equalTo: self.scrollView.widthAnchor),
            self.imageView.heightAnchor.constraint(equalTo: self.scrollView.heightAnchor),
            self.imageView.centerXAnchor.constraint(equalTo: self.scrollView.centerXAnchor),
            self.imageView.centerYAnchor.constraint(equalTo: self.scrollView.centerYAnchor),

            self.infoLabel.centerXAnchor.constraint(equalTo: self.view.centerXAnchor),
            self.infoLabel.bottomAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.bottomAnchor, constant: -14.0),
            self.infoLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 180.0),
            self.infoLabel.heightAnchor.constraint(equalToConstant: 28.0),
        ])

        if let data = try? Data(contentsOf: self.item.url), let img = UIImage(data: data) {
            self.imageView.image = img
        }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        return self.imageView
    }

    @objc private func closeTapped() {
        self.dismiss(animated: true)
    }

    @objc private func shareTapped() {
        let activity = UIActivityViewController(activityItems: [self.shareURL], applicationActivities: nil)
        if let pop = activity.popoverPresentationController {
            pop.sourceView = self.view
            pop.sourceRect = CGRect(x: self.view.bounds.midX, y: self.view.bounds.midY, width: 1.0, height: 1.0)
        }
        self.present(activity, animated: true)
    }

    @objc private func deleteTapped() {
        let isRu = VesperRustBridge.prefersRussian
        let alert = UIAlertController(
            title: isRu ? "Удалить из кеша?" : "Delete from Cache?",
            message: isRu ? "Файл будет удалён только из локального кеша на iPhone." : "Removes this cached file locally on iPhone.",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: isRu ? "Отмена" : "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: isRu ? "Удалить" : "Delete", style: .destructive, handler: { [weak self] _ in
            guard let strongSelf = self else { return }
            let fm = FileManager.default
            try? fm.removeItem(at: strongSelf.item.url)
            let partialURL = URL(fileURLWithPath: strongSelf.item.url.path + "_partial")
            if fm.fileExists(atPath: partialURL.path) {
                try? fm.removeItem(at: partialURL)
            }
            strongSelf.onDelete?()
            strongSelf.dismiss(animated: true)
        }))
        self.present(alert, animated: true)
    }
}

private final class VesperThumbCacheBox: @unchecked Sendable {
    private let cache: NSCache<NSString, UIImage>

    init() {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 180
        c.totalCostLimit = 32 * 1024 * 1024
        self.cache = c
    }

    func object(forKey key: String) -> UIImage? {
        return self.cache.object(forKey: key as NSString)
    }

    func setObject(_ image: UIImage, forKey key: String, cost: Int) {
        self.cache.setObject(image, forKey: key as NSString, cost: cost)
    }

    func removeAllObjects() {
        self.cache.removeAllObjects()
    }
}

public final class VesperMediaCacheScreen: ViewController, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    private let context: AccountContext
    private var presentationData: PresentationData
    private var presentationDataDisposable: Disposable?

    private let headerContainer = UIView()
    private let filterControl: UISegmentedControl
    private let statsLabel = UILabel()
    private let collectionView: UICollectionView
    private let emptyLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)

    private var allItems: [VesperCachedMediaItem] = []
    private var filteredItems: [VesperCachedMediaItem] = []
    private var isScanning: Bool = false

    private let thumbCache = VesperThumbCacheBox()
    private let thumbQueue = DispatchQueue(label: "org.vesper.mediacache.thumbs", qos: .userInitiated, attributes: .concurrent)
    private let tempLinkDir: URL
    private let cloneLock = NSLock()
    private var memoryWarningObserver: NSObjectProtocol?

    private var isRu: Bool {
        return VesperRustBridge.prefersRussian
    }

    public init(context: AccountContext) {
        self.context = context
        self.presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let ru = VesperRustBridge.prefersRussian
        self.filterControl = UISegmentedControl(items: [
            ru ? "Все" : "All",
            ru ? "Фото" : "Photos",
            ru ? "Видео" : "Videos",
        ])
        self.filterControl.selectedSegmentIndex = 0

        let layout = UICollectionViewFlowLayout()
        layout.minimumInteritemSpacing = 2.0
        layout.minimumLineSpacing = 2.0
        self.collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        self.tempLinkDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("vesper-media-links-\(UUID().uuidString)", isDirectory: true)

        super.init(navigationBarPresentationData: NavigationBarPresentationData(presentationData: self.presentationData))

        self.statusBar.statusBarStyle = self.presentationData.theme.rootController.statusBarStyle.style
        self.title = ru ? "Кеш фото и видео" : "Cached Media"
        self.navigationItem.rightBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .refresh,
            target: self,
            action: #selector(self.reloadCacheTapped)
        )

        self.presentationDataDisposable = (context.sharedContext.presentationData
        |> deliverOnMainQueue).start(next: { [weak self] updated in
            guard let strongSelf = self else { return }
            let prevTheme = strongSelf.presentationData.theme
            strongSelf.presentationData = updated
            if prevTheme !== updated.theme {
                strongSelf.applyTheme()
            }
        })

        self.memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.thumbCache.removeAllObjects()
        }
    }

    @available(*, unavailable)
    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.presentationDataDisposable?.dispose()
        if let obs = self.memoryWarningObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        try? FileManager.default.removeItem(at: self.tempLinkDir)
    }

    override public func loadDisplayNode() {
        let node = ViewControllerTracingNode()
        self.displayNode = node

        self.filterControl.addTarget(self, action: #selector(self.filterChanged), for: .valueChanged)
        self.statsLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 12.0, weight: .regular)
        self.statsLabel.textAlignment = .center
        self.statsLabel.numberOfLines = 1

        self.headerContainer.addSubview(self.filterControl)
        self.headerContainer.addSubview(self.statsLabel)
        node.view.addSubview(self.headerContainer)

        self.collectionView.dataSource = self
        self.collectionView.delegate = self
        self.collectionView.alwaysBounceVertical = true
        self.collectionView.contentInsetAdjustmentBehavior = .never
        self.collectionView.register(VesperMediaGridCell.self, forCellWithReuseIdentifier: VesperMediaGridCell.reuseId)
        node.view.addSubview(self.collectionView)

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(self.handleLongPress(_:)))
        self.collectionView.addGestureRecognizer(longPress)

        self.emptyLabel.font = UIFont.systemFont(ofSize: 15.0)
        self.emptyLabel.textAlignment = .center
        self.emptyLabel.numberOfLines = 0
        self.emptyLabel.isHidden = true
        node.view.addSubview(self.emptyLabel)

        self.spinner.hidesWhenStopped = true
        node.view.addSubview(self.spinner)

        self.applyTheme()
        self.displayNodeDidLoad()
        self.scanMediaCache()
    }

    override public func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        let navLayout = self.navigationLayout(layout: layout)
        let topY = navLayout.navigationFrame.maxY
        let headerHeight: CGFloat = 70.0

        self.headerContainer.frame = CGRect(x: 0.0, y: topY, width: layout.size.width, height: headerHeight)
        self.filterControl.frame = CGRect(x: 16.0, y: 8.0, width: max(0.0, layout.size.width - 32.0), height: 32.0)
        self.statsLabel.frame = CGRect(x: 16.0, y: 46.0, width: max(0.0, layout.size.width - 32.0), height: 18.0)

        let gridTop = topY + headerHeight
        self.collectionView.frame = CGRect(x: 0.0, y: gridTop, width: layout.size.width, height: max(0.0, layout.size.height - gridTop))
        let bottomInset = layout.intrinsicInsets.bottom
        self.collectionView.contentInset = UIEdgeInsets(top: 0.0, left: 0.0, bottom: bottomInset, right: 0.0)
        self.collectionView.verticalScrollIndicatorInsets = self.collectionView.contentInset
        self.collectionView.collectionViewLayout.invalidateLayout()

        self.emptyLabel.frame = CGRect(x: 24.0, y: gridTop + 40.0, width: max(0.0, layout.size.width - 48.0), height: 100.0)
        self.spinner.center = CGPoint(x: layout.size.width * 0.5, y: gridTop + 80.0)
    }

    private func applyTheme() {
        let theme = self.presentationData.theme
        self.statusBar.statusBarStyle = theme.rootController.statusBarStyle.style
        self.navigationBar?.updatePresentationData(
            NavigationBarPresentationData(presentationData: self.presentationData),
            transition: .immediate
        )
        self.displayNode.backgroundColor = theme.list.plainBackgroundColor
        self.headerContainer.backgroundColor = theme.list.plainBackgroundColor
        self.collectionView.backgroundColor = theme.list.plainBackgroundColor
        self.statsLabel.textColor = theme.list.itemSecondaryTextColor
        self.emptyLabel.textColor = theme.list.itemSecondaryTextColor
        self.spinner.color = theme.list.itemSecondaryTextColor
    }

    @objc private func reloadCacheTapped() {
        self.thumbCache.removeAllObjects()
        self.scanMediaCache()
    }

    @objc private func filterChanged() {
        self.applyFilter()
    }

    private func applyFilter() {
        switch self.filterControl.selectedSegmentIndex {
        case 1:
            self.filteredItems = self.allItems.filter { $0.kind == .photo }
        case 2:
            self.filteredItems = self.allItems.filter { $0.kind == .video }
        default:
            self.filteredItems = self.allItems
        }

        let photosCount = self.allItems.filter { $0.kind == .photo }.count
        let videosCount = self.allItems.filter { $0.kind == .video }.count
        let totalBytes = self.allItems.reduce(Int64(0)) { $0 + $1.fileSize }
        let sizeStr = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
        self.statsLabel.text = self.isRu
            ? "Фото: \(photosCount) • Видео: \(videosCount) • \(sizeStr) • RustCore"
            : "Photos: \(photosCount) • Videos: \(videosCount) • \(sizeStr) • RustCore"

        self.emptyLabel.isHidden = !self.filteredItems.isEmpty || self.isScanning
        if self.filteredItems.isEmpty && !self.isScanning {
            self.emptyLabel.text = self.isRu
                ? "В локальном кеше пока нет фото или видео.\nОткройте медиа в чатах и нажмите обновить."
                : "No cached photos or videos yet.\nOpen media in chats and refresh."
        }
        self.collectionView.reloadData()
    }

    // MARK: - RustCore Media Cache Scanner

    private func scanMediaCache() {
        guard !self.isScanning else { return }
        self.isScanning = true
        self.emptyLabel.isHidden = true
        self.statsLabel.text = self.isRu ? "Сканирование кеша через RustCore..." : "Scanning cache via RustCore..."
        self.spinner.startAnimating()

        let bundleId = Bundle.main.bundleIdentifier ?? "org.vesper.messenger.tg"
        let appGroupId = "group.\(bundleId)"
        let containerURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupId)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let scanned = Self.scanDirectories(appGroupURL: containerURL)
            DispatchQueue.main.async {
                guard let strongSelf = self else { return }
                strongSelf.isScanning = false
                strongSelf.spinner.stopAnimating()
                strongSelf.allItems = scanned
                strongSelf.applyFilter()
            }
        }
    }

    private static func scanDirectories(appGroupURL: URL?) -> [VesperCachedMediaItem] {
        guard let root = appGroupURL else { return [] }
        let fm = FileManager.default
        let telegramData = root.appendingPathComponent("telegram-data", isDirectory: true)
        guard let accountEntries = try? fm.contentsOfDirectory(at: telegramData, includingPropertiesForKeys: nil) else {
            return []
        }

        var searchDirs: [URL] = []
        for entry in accountEntries where entry.lastPathComponent.hasPrefix("account-") {
            let mediaBase = entry.appendingPathComponent("postbox/media", isDirectory: true)
            searchDirs.append(mediaBase)
            searchDirs.append(mediaBase.appendingPathComponent("cache", isDirectory: true))
            searchDirs.append(mediaBase.appendingPathComponent("short-cache", isDirectory: true))
        }

        // Deduplicate Postbox hardlinked pairs (`file` vs `file_partial`) by fileResourceIdentifierKey.
        var candidatesByInode: [String: (url: URL, size: Int64, date: Date)] = [:]
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey, .fileResourceIdentifierKey]

        for dir in searchDirs {
            guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else {
                continue
            }
            for fileURL in files {
                let name = fileURL.lastPathComponent
                if name.hasSuffix(".meta") || name.hasPrefix("empty-") {
                    continue
                }
                guard let values = try? fileURL.resourceValues(forKeys: Set(keys)),
                      values.isRegularFile == true,
                      let rawSize = values.fileSize,
                      rawSize >= 2048 else {
                    continue
                }
                let size64 = Int64(rawSize)
                let modDate = values.contentModificationDate ?? Date.distantPast
                let inodeKey: String
                if let fid = values.fileResourceIdentifier {
                    inodeKey = "\(fid)"
                } else {
                    inodeKey = fileURL.path
                }
                if let existing = candidatesByInode[inodeKey] {
                    // Prefer the non-_partial name over _partial hardlink.
                    if existing.url.lastPathComponent.hasSuffix("_partial") && !name.hasSuffix("_partial") {
                        candidatesByInode[inodeKey] = (fileURL, size64, modDate)
                    }
                } else {
                    candidatesByInode[inodeKey] = (fileURL, size64, modDate)
                }
            }
        }

        var items: [VesperCachedMediaItem] = []
        items.reserveCapacity(candidatesByInode.count)

        for entry in candidatesByInode.values {
            guard let header = Self.readPrefix(url: entry.url, maxBytes: 65536),
                  let json = VesperRustBridge.inspectMediaJSON(data: header),
                  let jsonData = json.data(using: .utf8),
                  let dict = (try? JSONSerialization.jsonObject(with: jsonData)) as? [String: Any],
                  let kindStr = dict["kind"] as? String else {
                continue
            }

            let mediaKind: VesperCachedMediaKind
            let ext: String
            switch kindStr {
            case "jpeg":
                mediaKind = .photo
                ext = "jpg"
            case "png":
                mediaKind = .photo
                ext = "png"
            case "webp":
                mediaKind = .photo
                ext = "webp"
            case "gif":
                mediaKind = .photo
                ext = "gif"
            case "mp4_mov":
                // Standalone `*_partial` files without a `moov` atom are incomplete
                // streaming chunks that AVFoundation cannot decode; filter them out.
                if entry.url.lastPathComponent.hasSuffix("_partial") && !Self.hasMP4MoovAtom(prefix: header, url: entry.url, fileSize: entry.size) {
                    continue
                }
                mediaKind = .video
                ext = "mp4"
            default:
                continue
            }

            let width = (dict["width"] as? NSNumber)?.intValue ?? 0
            let height = (dict["height"] as? NSNumber)?.intValue ?? 0
            let durationMs = (dict["duration_ms"] as? NSNumber)?.intValue ?? 0

            items.append(VesperCachedMediaItem(
                url: entry.url,
                kind: mediaKind,
                format: kindStr == "mp4_mov" ? "mp4" : kindStr,
                fileExtension: ext,
                width: width,
                height: height,
                durationMs: durationMs,
                fileSize: entry.size,
                modifiedDate: entry.date
            ))
        }

        items.sort { $0.modifiedDate > $1.modifiedDate }
        return items
    }

    private static func readPrefix(url: URL, maxBytes: Int) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return nil
        }
        defer { try? handle.close() }
        return try? handle.read(upToCount: maxBytes)
    }

    private static func hasMP4MoovAtom(prefix: Data, url: URL, fileSize: Int64) -> Bool {
        let moov = Data([0x6D, 0x6F, 0x6F, 0x76]) // "moov"
        if prefix.range(of: moov) != nil {
            return true
        }
        guard fileSize > Int64(prefix.count),
              let handle = try? FileHandle(forReadingFrom: url) else {
            return false
        }
        defer { try? handle.close() }
        let tailLen: Int64 = min(131072, fileSize)
        let offset = UInt64(max(0, fileSize - tailLen))
        do {
            try handle.seek(toOffset: offset)
            if let tail = try handle.read(upToCount: Int(tailLen)) {
                return tail.range(of: moov) != nil
            }
        } catch {
            return false
        }
        return false
    }

    /// Creates a sandbox-readable local copy with the real file extension inside `tempLinkDir`.
    /// On iOS APFS, `copyItem` uses kernel copy-on-write `clonefile()` (near-zero I/O & disk space),
    /// whereas symlinks into the App Group container are rejected by `mediaserverd` for AVPlayer.
    private static func cloneWithExtension(item: VesperCachedMediaItem, tempDir: URL, lock: NSLock) -> URL {
        lock.lock()
        defer { lock.unlock() }
        let fm = FileManager.default
        try? fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let safeName = item.url.lastPathComponent
            .replacingOccurrences(of: ":", with: "_")
            .replacingOccurrences(of: "/", with: "_")
        let dest = tempDir.appendingPathComponent("\(safeName).\(item.fileExtension)")
        if fm.fileExists(atPath: dest.path) {
            return dest
        }
        do {
            try fm.copyItem(at: item.url, to: dest)
            return dest
        } catch {
            // Fallback to hardlink, then symlink if APFS clone fails.
            if (try? fm.linkItem(at: item.url, to: dest)) != nil {
                return dest
            }
            try? fm.createSymbolicLink(at: dest, withDestinationURL: item.url)
            return dest
        }
    }

    private func clonedURL(for item: VesperCachedMediaItem) -> URL {
        return Self.cloneWithExtension(item: item, tempDir: self.tempLinkDir, lock: self.cloneLock)
    }

    private func loadThumbnail(for item: VesperCachedMediaItem, targetPx: CGFloat, completion: @escaping (UIImage?) -> Void) {
        let key = item.url.path
        if let cached = self.thumbCache.object(forKey: key) {
            completion(cached)
            return
        }
        let cacheRef = self.thumbCache
        let tempDir = self.tempLinkDir
        let lockRef = self.cloneLock
        if item.kind == .photo {
            self.thumbQueue.async {
                let image = Self.decodePhotoThumbnail(url: item.url, maxPixelSize: targetPx)
                if let img = image {
                    let cost = Int(img.size.width * img.size.height * img.scale * img.scale * 4.0)
                    cacheRef.setObject(img, forKey: key, cost: cost)
                }
                DispatchQueue.main.async {
                    completion(image)
                }
            }
        } else {
            self.thumbQueue.async {
                let playableURL = Self.cloneWithExtension(item: item, tempDir: tempDir, lock: lockRef)
                let asset = AVURLAsset(url: playableURL)
                let gen = AVAssetImageGenerator(asset: asset)
                gen.appliesPreferredTrackTransform = true
                gen.maximumSize = CGSize(width: targetPx, height: targetPx)
                let requested = CMTime.zero
                gen.generateCGImagesAsynchronously(forTimes: [NSValue(time: requested)]) { _, cgImg, _, _, _ in
                    let image: UIImage? = cgImg.map { UIImage(cgImage: $0) }
                    if let img = image {
                        let cost = Int(img.size.width * img.size.height * img.scale * img.scale * 4.0)
                        cacheRef.setObject(img, forKey: key, cost: cost)
                    }
                    DispatchQueue.main.async {
                        completion(image)
                    }
                }
            }
        }
    }

    private static func decodePhotoThumbnail(url: URL, maxPixelSize: CGFloat) -> UIImage? {
        let opts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let src = CGImageSourceCreateWithURL(url as CFURL, opts as CFDictionary) else {
            return nil
        }
        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(maxPixelSize),
        ]
        guard let cgImg = CGImageSourceCreateThumbnailAtIndex(src, 0, thumbOpts as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cgImg)
    }

    private static func formatDuration(ms: Int) -> String {
        let totalSec = max(0, ms / 1000)
        let m = totalSec / 60
        let s = totalSec % 60
        return String(format: "%d:%02d", m, s)
    }

    // MARK: - Actions

    @objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        let pt = gesture.location(in: self.collectionView)
        guard let idx = self.collectionView.indexPathForItem(at: pt),
              idx.item < self.filteredItems.count else {
            return
        }
        let item = self.filteredItems[idx.item]
        let sizeStr = ByteCountFormatter.string(fromByteCount: item.fileSize, countStyle: .file)
        let sheet = UIAlertController(
            title: "\(item.format.uppercased()) • \(sizeStr)",
            message: nil,
            preferredStyle: .actionSheet
        )
        sheet.addAction(UIAlertAction(title: self.isRu ? "Поделиться / Сохранить" : "Share / Save", style: .default) { [weak self] _ in
            guard let strongSelf = self else { return }
            let shareURL = strongSelf.clonedURL(for: item)
            let activity = UIActivityViewController(activityItems: [shareURL], applicationActivities: nil)
            if let pop = activity.popoverPresentationController {
                pop.sourceView = strongSelf.collectionView
                pop.sourceRect = CGRect(origin: pt, size: CGSize(width: 1.0, height: 1.0))
            }
            strongSelf.present(activity, animated: true)
        })
        sheet.addAction(UIAlertAction(title: self.isRu ? "Удалить из кеша" : "Delete from Cache", style: .destructive) { [weak self] _ in
            guard let strongSelf = self else { return }
            let fm = FileManager.default
            try? fm.removeItem(at: item.url)
            let partialURL = URL(fileURLWithPath: item.url.path + "_partial")
            if fm.fileExists(atPath: partialURL.path) {
                try? fm.removeItem(at: partialURL)
            }
            strongSelf.scanMediaCache()
        })
        sheet.addAction(UIAlertAction(title: self.isRu ? "Отмена" : "Cancel", style: .cancel))
        if let pop = sheet.popoverPresentationController {
            pop.sourceView = self.collectionView
            pop.sourceRect = CGRect(origin: pt, size: CGSize(width: 1.0, height: 1.0))
        }
        self.present(sheet, animated: true)
    }

    // MARK: - UICollectionViewDataSource & Delegate

    public func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        return self.filteredItems.count
    }

    public func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        guard let cell = collectionView.dequeueReusableCell(withReuseIdentifier: VesperMediaGridCell.reuseId, for: indexPath) as? VesperMediaGridCell else {
            return UICollectionViewCell()
        }
        let item = self.filteredItems[indexPath.item]
        let path = item.url.path
        cell.representedPath = path

        if item.kind == .video {
            let dur = item.durationMs > 0 ? "▶ \(Self.formatDuration(ms: item.durationMs))" : "▶ MP4"
            cell.configureBadge(text: dur)
        } else if item.format == "gif" {
            cell.configureBadge(text: "GIF")
        } else {
            cell.configureBadge(text: nil)
        }

        let displayScale = collectionView.traitCollection.displayScale > 0.0 ? collectionView.traitCollection.displayScale : 3.0
        let targetPx = max(180.0, (collectionView.bounds.width / 3.0) * displayScale)
        self.loadThumbnail(for: item, targetPx: targetPx) { image in
            if cell.representedPath == path {
                cell.imageView.image = image
            }
        }
        return cell
    }

    public func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
        let totalSpacing: CGFloat = 4.0
        let side = floor((collectionView.bounds.width - totalSpacing) / 3.0)
        return CGSize(width: max(44.0, side), height: max(44.0, side))
    }

    public func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard indexPath.item < self.filteredItems.count else { return }
        let item = self.filteredItems[indexPath.item]
        let playableURL = self.clonedURL(for: item)

        if item.kind == .video {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, options: [])
            try? AVAudioSession.sharedInstance().setActive(true)
            let player = AVPlayer(url: playableURL)
            let playerVC = AVPlayerViewController()
            playerVC.player = player
            self.present(playerVC, animated: true) {
                player.play()
            }
        } else {
            let preview = VesperPhotoPreviewViewController(item: item, shareURL: playableURL) { [weak self] in
                self?.scanMediaCache()
            }
            let nav = UINavigationController(rootViewController: preview)
            nav.modalPresentationStyle = .fullScreen
            self.present(nav, animated: true)
        }
    }
}
