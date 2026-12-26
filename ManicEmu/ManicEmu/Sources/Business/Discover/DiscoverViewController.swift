//
//  DiscoverViewController.swift
//  ManicEmu
//
//  Personal fork: Discover tab. Lists grouped WebDAV games with version chooser and console filters.
//  SPDX-License-Identifier: AGPL-3.0-or-later
//

import UIKit
import RealmSwift

final class DiscoverViewController: BaseViewController {
    private let eyebrowLabel = UILabel()
    private let titleLabel = UILabel()
    private let statusLabel = UILabel()
    private let refreshButton = UIButton(type: .system)
    private let archiveButton = UIButton(type: .system)
    private let consoleLabel = UILabel()
    private let consoleScrollView = UIScrollView()
    private let consoleStackView = UIStackView()
    private let searchField = UITextField()
    private let sectionLabel = UILabel()
    private let countLabel = UILabel()
    private let flowLayout = UICollectionViewFlowLayout()
    private lazy var collectionView: UICollectionView = {
        let view = UICollectionView(frame: .zero, collectionViewLayout: flowLayout)
        return view
    }()
    private let emptyLabel = UILabel()
    private let activityIndicator = UIActivityIndicatorView(style: .medium)

    private var servers: [DiscoverServer] = []
    private var lastServers: [DiscoverServer] = []
    private var lastArchiveSources: [ArchiveSourceSnapshot] = []
    private var archiveSourcesObserver: NSObjectProtocol?
    private var allGames: [DiscoverRemoteGame] = []
    private var allGroups: [DiscoverGameGroup] = []
    private var filteredGroups: [DiscoverGameGroup] = []
    private var consoleOptions: [DiscoverConsoleOption] = []
    private var selectedConsoleKey: String?
    private var scanTask: Task<Void, Never>?
    private var isScanning = false
    private var hasLoadedOnce = false
    private var pendingScanGames: [DiscoverRemoteGame] = []
    private var scanFlushWorkItem: DispatchWorkItem?

    private var enrichments: [String: DiscoverEnrichment] = [:]
    private var enrichmentQueue: [DiscoverGameGroup] = []
    private var enrichmentQueuedIDs = Set<String>()
    private var enrichmentInFlight = Set<String>()
    private var librarySnapshot = DiscoverLibrarySnapshot(groupKeys: [], versionKeys: [])
    private var libraryToken: NotificationToken?

    override func viewDidLoad() {
        super.viewDidLoad()
        setupViews()
        updateItemSize()
        observeLibraryChanges()
        archiveSourcesObserver = NotificationCenter.default.addObserver(forName: .archiveSourcesChanged, object: nil, queue: .main) { [weak self] _ in
            self?.archiveSourcesDidChange()
        }
        ArchiveOrgAuth.shared.syncFromWebKit()
    }

    deinit {
        libraryToken?.invalidate()
        scanFlushWorkItem?.cancel()
        if let archiveSourcesObserver { NotificationCenter.default.removeObserver(archiveSourcesObserver) }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refreshIfNeeded()
        reloadLibraryStatus()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateItemSize()
    }

    /// Called by HomeViewController when the Discover tab becomes selected.
    func refreshIfNeeded() {
        if !isViewLoaded {
            loadViewIfNeeded()
        }
        ArchiveOrgAuth.shared.syncFromWebKit()
        let snapshot = DiscoverWebDAVScanner.webDAVServers()
        let archiveSnapshot = ArchiveSourceStore.allSnapshots()
        if hasLoadedOnce && snapshot == lastServers && archiveSnapshot == lastArchiveSources { return }
        hasLoadedOnce = true
        lastServers = snapshot
        lastArchiveSources = archiveSnapshot
        startScan(servers: snapshot, archiveSources: archiveSnapshot)
    }

    private func archiveSourcesDidChange() {
        let snapshot = DiscoverWebDAVScanner.webDAVServers()
        let archiveSnapshot = ArchiveSourceStore.allSnapshots()
        guard !hasLoadedOnce || snapshot != lastServers || archiveSnapshot != lastArchiveSources else { return }
        hasLoadedOnce = true
        lastServers = snapshot
        lastArchiveSources = archiveSnapshot
        startScan(servers: snapshot, archiveSources: archiveSnapshot)
    }

    private func observeLibraryChanges() {
        libraryToken?.invalidate()
        libraryToken = Database.realm.objects(Game.self).observe { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.isViewLoaded else { return }
                self.reloadLibraryStatus()
            }
        }
    }

    private func reloadLibraryStatus(reload: Bool = true) {
        let snapshot = DiscoverLibraryIndex.snapshot()
        let changed = snapshot.groupKeys != librarySnapshot.groupKeys || snapshot.versionKeys != librarySnapshot.versionKeys
        librarySnapshot = snapshot
        if reload && changed && isViewLoaded {
            collectionView.reloadData()
        }
    }

    private func configureSectionLabel(_ label: UILabel, text: String) {
        label.text = text
        label.font = .systemFont(ofSize: 9, weight: .bold)
        label.textColor = R.Color.LabelTertiary
        label.numberOfLines = 1
    }

    private func configureHorizontalScroller(_ scrollView: UIScrollView, stackView: UIStackView) {
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.alwaysBounceHorizontal = true
        scrollView.contentInsetAdjustmentBehavior = .never
        view.addSubview(scrollView)
        stackView.axis = .horizontal
        stackView.alignment = .center
        stackView.spacing = 8
        stackView.distribution = .fill
        scrollView.addSubview(stackView)
    }

    private func setupViews() {
        view.backgroundColor = R.Color.BackgroundPrimary

        eyebrowLabel.text = "ARCHIVE.ORG LIBRARY"
        eyebrowLabel.font = .systemFont(ofSize: 10, weight: .bold)
        eyebrowLabel.textColor = R.Color.LabelTertiary
        eyebrowLabel.numberOfLines = 1
        view.addSubview(eyebrowLabel)

        titleLabel.text = "Discover"
        titleLabel.font = .systemFont(ofSize: sizeScaled(32), weight: .bold)
        titleLabel.textColor = R.Color.LabelPrimary
        titleLabel.numberOfLines = 1
        view.addSubview(titleLabel)

        statusLabel.text = "No sources yet"
        statusLabel.font = .systemFont(ofSize: sizeScaled(12), weight: .medium)
        statusLabel.textColor = R.Color.LabelSecondary
        statusLabel.numberOfLines = 1
        statusLabel.lineBreakMode = .byTruncatingTail
        view.addSubview(statusLabel)

        refreshButton.setImage(UIImage(systemName: "arrow.clockwise",
                                       withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)),
                               for: .normal)
        refreshButton.tintColor = R.Color.LabelPrimary
        refreshButton.backgroundColor = R.Color.BackgroundSecondary
        refreshButton.layer.cornerRadius = 19
        refreshButton.layer.borderWidth = 1
        refreshButton.layer.borderColor = R.Color.Border.cgColor
        refreshButton.accessibilityLabel = "Refresh library"
        refreshButton.addAction(UIAction { [weak self] _ in
            self?.rescan()
        }, for: .touchUpInside)
        view.addSubview(refreshButton)

        archiveButton.setImage(UIImage(systemName: "link",
                                       withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)),
                               for: .normal)
        archiveButton.tintColor = R.Color.LabelPrimary
        archiveButton.backgroundColor = R.Color.BackgroundSecondary
        archiveButton.layer.cornerRadius = 19
        archiveButton.layer.borderWidth = 1
        archiveButton.layer.borderColor = R.Color.Border.cgColor
        archiveButton.accessibilityLabel = "Archive.org links"
        archiveButton.addAction(UIAction { _ in
            ArchiveSourcesView.show()
        }, for: .touchUpInside)
        view.addSubview(archiveButton)

        configureSectionLabel(consoleLabel, text: "CONSOLE")
        view.addSubview(consoleLabel)
        configureHorizontalScroller(consoleScrollView, stackView: consoleStackView)

        searchField.backgroundColor = R.Color.BackgroundSecondary
        searchField.textColor = R.Color.LabelPrimary
        searchField.font = R.Font.Subheadline()
        searchField.layer.cornerRadius = 13
        searchField.layer.borderWidth = 1
        searchField.layer.borderColor = R.Color.Border.cgColor
        searchField.attributedPlaceholder = NSAttributedString(string: "Search games or versions",
                                                               attributes: [.foregroundColor: R.Color.LabelSecondary])
        searchField.returnKeyType = .search
        searchField.clearButtonMode = .whileEditing
        searchField.autocorrectionType = .no
        searchField.autocapitalizationType = .none
        searchField.delegate = self
        searchField.addTarget(self, action: #selector(searchTextChanged), for: .editingChanged)
        let searchIcon = UIImageView(image: UIImage(systemName: "magnifyingglass",
                                                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .medium)))
        searchIcon.tintColor = R.Color.LabelSecondary
        searchIcon.contentMode = .center
        let leftView = UIView(frame: CGRect(x: 0, y: 0, width: 38, height: 40))
        searchIcon.frame = CGRect(x: 11, y: 10, width: 20, height: 20)
        leftView.addSubview(searchIcon)
        searchField.leftView = leftView
        searchField.leftViewMode = .always
        view.addSubview(searchField)

        sectionLabel.text = "All games"
        sectionLabel.font = .systemFont(ofSize: sizeScaled(17), weight: .bold)
        sectionLabel.textColor = R.Color.LabelPrimary
        view.addSubview(sectionLabel)

        countLabel.text = "0 found"
        countLabel.font = .systemFont(ofSize: sizeScaled(11), weight: .medium)
        countLabel.textColor = R.Color.LabelSecondary
        countLabel.textAlignment = .right
        view.addSubview(countLabel)

        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.showsVerticalScrollIndicator = true
        collectionView.keyboardDismissMode = .onDrag
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.contentInset = UIEdgeInsets(top: 0, left: 0, bottom: R.Size.HomeTabBarSize.height + R.Size.ContentSpaceLarge * 2, right: 0)
        collectionView.verticalScrollIndicatorInsets.bottom = R.Size.HomeTabBarSize.height
        collectionView.register(DiscoverGameCell.self, forCellWithReuseIdentifier: DiscoverGameCell.reuseIdentifier)
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.isFocusable = true
        view.addSubview(collectionView)

        emptyLabel.font = R.Font.Body()
        emptyLabel.textColor = R.Color.LabelSecondary
        emptyLabel.textAlignment = .center
        emptyLabel.numberOfLines = 0
        emptyLabel.isHidden = true
        view.addSubview(emptyLabel)

        activityIndicator.color = R.Color.LabelSecondary
        activityIndicator.hidesWhenStopped = true
        view.addSubview(activityIndicator)

        eyebrowLabel.snp.makeConstraints { make in
            make.top.equalTo(view.safeAreaLayoutGuide.snp.top).offset(8)
            make.leading.equalToSuperview().offset(R.Size.ContentSpaceLarge)
            make.trailing.lessThanOrEqualTo(archiveButton.snp.leading).offset(-8)
        }
        titleLabel.snp.makeConstraints { make in
            make.top.equalTo(eyebrowLabel.snp.bottom).offset(1)
            make.leading.equalToSuperview().offset(R.Size.ContentSpaceLarge)
            make.trailing.lessThanOrEqualTo(archiveButton.snp.leading).offset(-8)
        }
        refreshButton.snp.makeConstraints { make in
            make.centerY.equalTo(titleLabel)
            make.trailing.equalToSuperview().offset(-R.Size.ContentSpaceLarge)
            make.size.equalTo(CGSize(width: 38, height: 38))
        }
        archiveButton.snp.makeConstraints { make in
            make.centerY.equalTo(titleLabel)
            make.trailing.equalTo(refreshButton.snp.leading).offset(-8)
            make.size.equalTo(CGSize(width: 38, height: 38))
        }
        statusLabel.snp.makeConstraints { make in
            make.top.equalTo(titleLabel.snp.bottom).offset(4)
            make.leading.equalToSuperview().offset(R.Size.ContentSpaceLarge)
            make.trailing.lessThanOrEqualTo(archiveButton.snp.leading).offset(-8)
        }
        consoleLabel.snp.makeConstraints { make in
            make.top.equalTo(statusLabel.snp.bottom).offset(11)
            make.leading.equalToSuperview().offset(R.Size.ContentSpaceLarge)
            make.trailing.lessThanOrEqualToSuperview().offset(-R.Size.ContentSpaceLarge)
        }
        consoleScrollView.snp.makeConstraints { make in
            make.top.equalTo(consoleLabel.snp.bottom).offset(6)
            make.leading.trailing.equalToSuperview()
            make.height.equalTo(32)
        }
        consoleStackView.snp.makeConstraints { make in
            make.leading.equalTo(consoleScrollView.contentLayoutGuide.snp.leading).offset(R.Size.ContentSpaceLarge)
            make.trailing.equalTo(consoleScrollView.contentLayoutGuide.snp.trailing).offset(-R.Size.ContentSpaceLarge)
            make.top.equalTo(consoleScrollView.contentLayoutGuide.snp.top)
            make.bottom.equalTo(consoleScrollView.contentLayoutGuide.snp.bottom)
            make.height.equalTo(consoleScrollView.frameLayoutGuide.snp.height)
        }
        searchField.snp.makeConstraints { make in
            make.top.equalTo(consoleScrollView.snp.bottom).offset(10)
            make.leading.trailing.equalToSuperview().inset(R.Size.ContentSpaceLarge)
            make.height.equalTo(40)
        }
        sectionLabel.snp.makeConstraints { make in
            make.top.equalTo(searchField.snp.bottom).offset(12)
            make.leading.equalToSuperview().offset(R.Size.ContentSpaceLarge)
        }
        countLabel.snp.makeConstraints { make in
            make.centerY.equalTo(sectionLabel)
            make.trailing.equalToSuperview().offset(-R.Size.ContentSpaceLarge)
            make.leading.greaterThanOrEqualTo(sectionLabel.snp.trailing).offset(8)
        }
        collectionView.snp.makeConstraints { make in
            make.top.equalTo(sectionLabel.snp.bottom).offset(8)
            make.leading.trailing.bottom.equalToSuperview()
        }
        emptyLabel.snp.makeConstraints { make in
            make.top.equalTo(collectionView.snp.top).offset(76)
            make.leading.trailing.equalToSuperview().inset(32)
        }
        activityIndicator.snp.makeConstraints { make in
            make.centerX.equalToSuperview()
            make.top.equalTo(emptyLabel.snp.bottom).offset(12)
        }
        rebuildConsoleChips()
    }

    private func updateItemSize() {
        let width = collectionView.bounds.width
        guard width > 1 else { return }
        let horizontalInset: CGFloat = R.Size.ContentSpaceLarge
        let spacing: CGFloat = 12
        let columns: CGFloat = (UIDevice.isPad || width > 600) ? 4 : 2
        let available = width - horizontalInset * 2 - spacing * (columns - 1)
        let itemWidth = max(80, floor(available / columns))
        let coverHeight = itemWidth * 1.25
        let itemHeight = coverHeight + 7 + sizeScaled(32) + 4 + 18 + 2
        let newSize = CGSize(width: itemWidth, height: itemHeight)
        guard flowLayout.itemSize != newSize || flowLayout.minimumInteritemSpacing != spacing else { return }
        flowLayout.itemSize = newSize
        flowLayout.minimumInteritemSpacing = spacing
        flowLayout.minimumLineSpacing = 16
        flowLayout.sectionInset = UIEdgeInsets(top: 4, left: horizontalInset, bottom: 24, right: horizontalInset)
        flowLayout.invalidateLayout()
    }

    private func coverSize() -> CGSize {
        let width = flowLayout.itemSize.width > 0 ? flowLayout.itemSize.width : 160
        return CGSize(width: width, height: width * 1.25)
    }

    // MARK: - Scanning

    private func rescan() {
        let snapshot = DiscoverWebDAVScanner.webDAVServers()
        let archiveSnapshot = ArchiveSourceStore.allSnapshots()
        hasLoadedOnce = true
        lastServers = snapshot
        lastArchiveSources = archiveSnapshot
        startScan(servers: snapshot, archiveSources: archiveSnapshot)
        ArchiveSourceStore.refreshAll()
    }

    private func startScan(servers: [DiscoverServer], archiveSources: [ArchiveSourceSnapshot]) {
        scanTask?.cancel()
        scanFlushWorkItem?.cancel()
        scanFlushWorkItem = nil
        pendingScanGames.removeAll()
        let archiveServers = DiscoverArchiveScanner.servers(from: archiveSources)
        let archiveGames = DiscoverArchiveScanner.games(from: archiveSources)
        let allServers = servers + archiveServers
        allGames = archiveGames
        allGroups = DiscoverGameGrouping.group(archiveGames)
        consoleOptions = []
        filteredGroups = []
        self.servers = allServers
        selectedConsoleKey = nil
        enrichmentQueue.removeAll()
        enrichmentQueuedIDs.removeAll()

        guard !allServers.isEmpty else {
            isScanning = false
            activityIndicator.stopAnimating()
            statusLabel.text = "No sources yet"
            rebuildConsoleChips()
            applyFilter()
            return
        }

        reloadLibraryStatus(reload: false)
        updateConsoleOptions()
        if let selected = selectedConsoleKey, !consoleOptions.contains(where: { $0.id == selected }) {
            selectedConsoleKey = nil
        }
        rebuildConsoleChips()

        if servers.isEmpty {
            isScanning = false
            activityIndicator.stopAnimating()
            statusLabel.text = "\(allGroups.count) game\(allGroups.count == 1 ? "" : "s") · Archive.org"
            applyFilter()
            return
        }

        isScanning = true
        statusLabel.text = archiveGames.isEmpty ? "Scanning WebDAV libraries…" : "Archive.org ready · scanning WebDAV…"
        applyFilter()
        if allGames.isEmpty {
            showEmptyState("Scanning your WebDAV servers…", scanning: true)
            collectionView.reloadData()
        }

        let snapshot = servers
        scanTask = Task { [weak self] in
            let result = await DiscoverWebDAVScanner.scan(servers: snapshot) { [weak self] progress in
                self?.handleScanProgress(progress)
            }
            let cancelled = Task.isCancelled
            await MainActor.run { [weak self] in
                guard let self, !cancelled else { return }
                self.finishScan(result, archiveGames: archiveGames)
            }
        }
    }

    private func handleScanProgress(_ progress: DiscoverScanProgress) {
        guard isScanning else { return }
        statusLabel.text = "Scanning WebDAV libraries · \(progress.gamesFound) games"
        if !progress.newGames.isEmpty {
            pendingScanGames.append(contentsOf: progress.newGames)
            scheduleScanFlush()
        }
        if allGames.isEmpty && pendingScanGames.isEmpty {
            showEmptyState("Scanning your WebDAV games…\n\(progress.directoriesScanned) folders · \(progress.gamesFound) files found", scanning: true)
        }
    }

    private func scheduleScanFlush() {
        if pendingScanGames.count >= 160 {
            flushScanBatch()
            return
        }
        guard scanFlushWorkItem == nil else { return }
        let item = DispatchWorkItem { [weak self] in
            self?.flushScanBatch()
        }
        scanFlushWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: item)
    }

    private func flushScanBatch() {
        scanFlushWorkItem?.cancel()
        scanFlushWorkItem = nil
        guard !pendingScanGames.isEmpty else { return }
        let batch = pendingScanGames
        pendingScanGames.removeAll(keepingCapacity: true)
        allGames.append(contentsOf: batch)
        allGroups = DiscoverGameGrouping.group(allGames)
        reloadLibraryStatus(reload: false)
        updateConsoleOptions()
        if let selected = selectedConsoleKey, !consoleOptions.contains(where: { $0.id == selected }) {
            selectedConsoleKey = nil
        }
        rebuildConsoleChips()
        applyFilter()
    }

    private func finishScan(_ result: DiscoverScanResult, archiveGames: [DiscoverRemoteGame]) {
        scanFlushWorkItem?.cancel()
        scanFlushWorkItem = nil
        pendingScanGames.removeAll()
        isScanning = false
        activityIndicator.stopAnimating()
        allGames = archiveGames + result.games
        allGroups = DiscoverGameGrouping.group(result.games)
        reloadLibraryStatus(reload: false)
        updateConsoleOptions()
        if let selected = selectedConsoleKey, !consoleOptions.contains(where: { $0.id == selected }) {
            selectedConsoleKey = nil
        }
        rebuildConsoleChips()
        var statusParts = ["\(allGroups.count) game\(allGroups.count == 1 ? "" : "s")"]
        let duplicateGroups = allGroups.filter(\.isDuplicateGroup).count
        if duplicateGroups > 0 {
            statusParts.append("\(duplicateGroups) duplicate group\(duplicateGroups == 1 ? "" : "s")")
        }
        statusLabel.text = statusParts.joined(separator: " · ")
        applyFilter()
        if !result.failedServers.isEmpty {
            UIView.makeToast(message: "Some WebDAV servers could not be scanned.")
        }
    }

    // MARK: - Console chips and filtering

    private func updateConsoleOptions() {
        var bucket: [String: (title: String, gameType: GameType?, count: Int)] = [:]
        for group in allGroups {
            let key = group.consoleKey
            if var existing = bucket[key] {
                existing.count += 1
                bucket[key] = existing
            } else {
                let concrete = group.representative.hasConcreteGameType ? group.gameType : nil
                bucket[key] = (group.consoleTitle, concrete, 1)
            }
        }
        consoleOptions = bucket.map { entry in
            DiscoverConsoleOption(id: entry.key, title: entry.value.title, count: entry.value.count, gameType: entry.value.gameType)
        }.sorted { lhs, rhs in
            if lhs.count != rhs.count { return lhs.count > rhs.count }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }

    private func rebuildConsoleChips() {
        consoleStackView.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let isEmpty = consoleOptions.isEmpty
        consoleLabel.isHidden = isEmpty
        consoleScrollView.isHidden = isEmpty
        guard !isEmpty else { return }

        let allChip = DiscoverChip(title: "All consoles", image: nil, selected: selectedConsoleKey == nil)
        allChip.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.selectedConsoleKey = nil
            self.rebuildConsoleChips()
            self.applyFilter()
        }, for: .touchUpInside)
        consoleStackView.addArrangedSubview(allChip)

        for option in consoleOptions {
            let badge = option.gameType.flatMap { DiscoverArtwork.consoleBadge(for: $0) }
            let chip = DiscoverChip(title: "\(option.title) \(option.count)",
                                    image: badge,
                                    selected: selectedConsoleKey == option.id,
                                    fallbackDot: true)
            chip.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                self.selectedConsoleKey = option.id
                self.rebuildConsoleChips()
                self.applyFilter()
            }, for: .touchUpInside)
            consoleStackView.addArrangedSubview(chip)
        }
    }

    @objc private func searchTextChanged() {
        applyFilter()
    }

    private func applyFilter() {
        let query = (searchField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var filtered = allGroups
        if let selectedConsoleKey {
            filtered = filtered.filter { $0.consoleKey == selectedConsoleKey }
        }
        if !query.isEmpty {
            filtered = filtered.filter { $0.matches(query: query) }
        }
        filteredGroups = filtered
        countLabel.text = "\(filtered.count) found"
        if let selectedConsoleKey, let option = consoleOptions.first(where: { $0.id == selectedConsoleKey }) {
            sectionLabel.text = option.title
        } else {
            sectionLabel.text = "All games"
        }

        if filtered.isEmpty {
            if servers.isEmpty {
                showEmptyState("No library sources yet\nAdd an Archive.org link or WebDAV server, then come back.", scanning: false)
            } else if isScanning && allGames.isEmpty {
                showEmptyState("Scanning your libraries…", scanning: true)
            } else if allGroups.isEmpty {
                showEmptyState("No games found\nRefresh or check your Archive.org links and WebDAV folders.", scanning: false)
            } else {
                showEmptyState("No games match your filters.", scanning: false)
            }
        } else {
            emptyLabel.isHidden = true
            emptyLabel.text = nil
            activityIndicator.stopAnimating()
        }
        collectionView.reloadData()
    }

    private func showEmptyState(_ text: String, scanning: Bool) {
        emptyLabel.text = text
        emptyLabel.isHidden = false
        if scanning {
            activityIndicator.isHidden = false
            activityIndicator.startAnimating()
        } else {
            activityIndicator.stopAnimating()
            activityIndicator.isHidden = true
        }
    }

    // MARK: - Lazy enrichment

    private func requestEnrichmentIfNeeded(for group: DiscoverGameGroup) {
        guard enrichments[group.id] == nil,
              !enrichmentInFlight.contains(group.id),
              !enrichmentQueuedIDs.contains(group.id) else { return }
        guard enrichmentQueue.count < 40 else { return }
        enrichmentQueue.append(group)
        enrichmentQueuedIDs.insert(group.id)
        pumpEnrichment()
    }

    private func pumpEnrichment() {
        while enrichmentInFlight.count < 3, !enrichmentQueue.isEmpty {
            let group = enrichmentQueue.removeFirst()
            enrichmentQueuedIDs.remove(group.id)
            if enrichments[group.id] != nil { continue }
            enrichmentInFlight.insert(group.id)
            Task { [weak self] in
                let enrichment = await DiscoverEnrichmentLoader.load(group: group)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.enrichments[group.id] = enrichment
                    self.enrichmentInFlight.remove(group.id)
                    self.updateVisibleCell(groupID: group.id)
                    self.pumpEnrichment()
                }
            }
        }
    }

    private func updateVisibleCell(groupID: String) {
        guard let group = filteredGroups.first(where: { $0.id == groupID }) else { return }
        for cell in collectionView.visibleCells {
            guard let gameCell = cell as? DiscoverGameCell, gameCell.representedGroupID == groupID else { continue }
            gameCell.configure(group: group,
                               enrichment: enrichments[groupID],
                               coverSize: coverSize(),
                               isOwned: librarySnapshot.contains(group: group))
        }
    }

    // MARK: - Detail / import

    private func openDetail(for group: DiscoverGameGroup) {
        reloadLibraryStatus(reload: false)
        requestEnrichmentIfNeeded(for: group)
        let ownedVersionIDs = Set(group.versions.filter { librarySnapshot.contains(version: $0) }.map(\.id))
        let detail = DiscoverDetailViewController(group: group,
                                                  servers: servers,
                                                  enrichment: enrichments[group.id],
                                                  isInLibrary: librarySnapshot.contains(group: group),
                                                  ownedVersionIDs: ownedVersionIDs)
        detail.onDownload = { [weak self] version, server, presenter in
            self?.enqueueDownload(game: version, server: server, presenter: presenter)
        }
        present(detail, animated: true)
    }

    /// Uses the shared download UI so files appear in Active Downloads and import automatically on completion.
    private func enqueueDownload(game: DiscoverRemoteGame, server: DiscoverServer, presenter: UIViewController) {
        if let archiveRequests = DiscoverArchiveScanner.downloadRequests(for: game) {
            let activeURLs = Set(ArchiveDownloadCenter.shared.jobs.flatMap { [$0.request.url] + $0.request.alternateURLs })
            if archiveRequests.contains(where: { activeURLs.contains($0.url) }) {
                presenter.dismiss(animated: true)
                UIView.makeToast(message: "Already in active downloads.")
                return
            }
            ArchiveDownloadCenter.shared.enqueue(archiveRequests, batchName: game.title)
            presenter.dismiss(animated: true)
            UIView.makeToast(message: "Added to active downloads.")
            return
        }
        do {
            let requests = try DiscoverWebDAVScanner.downloadRequests(game: game, server: server)
            let activeTasks = DownloadManager.shared.sessionManager.tasks
            if requests.urls.contains(where: { url in activeTasks.contains(where: { $0.url == url }) }) {
                presenter.dismiss(animated: true)
                UIView.makeToast(message: "Already in active downloads.")
                return
            }
            DownloadManager.shared.downloads(urls: requests.urls, fileNames: requests.fileNames, headers: requests.headers)
            presenter.dismiss(animated: true)
            UIView.makeToast(message: "Added to active downloads.")
        } catch {
            UIView.makeToast(message: error.localizedDescription)
        }
    }
}

// MARK: - Collection view

extension DiscoverViewController: UICollectionViewDataSource, UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        filteredGroups.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let group = filteredGroups[indexPath.item]
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: DiscoverGameCell.reuseIdentifier, for: indexPath) as! DiscoverGameCell
        cell.configure(group: group,
                       enrichment: enrichments[group.id],
                       coverSize: coverSize(),
                       isOwned: librarySnapshot.contains(group: group))
        cell.isFocusable = true
        cell.focusEffectStyle = .roundCorner
        cell.onFocusConfirm = { [weak self] in
            self?.openDetail(for: group)
            return true
        }
        requestEnrichmentIfNeeded(for: group)
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard filteredGroups.indices.contains(indexPath.item) else { return }
        collectionView.deselectItem(at: indexPath, animated: true)
        openDetail(for: filteredGroups[indexPath.item])
    }
}

extension DiscoverViewController: UITextFieldDelegate {
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }
}

// MARK: - Filter chip

private final class DiscoverChip: UIControl {
    private let stackView = UIStackView()
    private let logoView = UIImageView()
    private let dotView = UIView()
    private let titleLabel = UILabel()
    private let logoSize = CGSize(width: 48, height: 20)
    private let hasLogo: Bool
    private let hasDot: Bool

    init(title: String, image: UIImage?, selected: Bool, fallbackDot: Bool = false) {
        hasLogo = image != nil
        hasDot = image == nil && fallbackDot
        super.init(frame: .zero)
        layer.cornerRadius = 16
        layer.borderWidth = 1
        clipsToBounds = true
        isFocusable = true
        focusEffectStyle = .roundCorner
        heightAnchor.constraint(equalToConstant: 32).isActive = true

        stackView.axis = .horizontal
        stackView.alignment = .center
        stackView.spacing = 5
        stackView.isUserInteractionEnabled = false
        addSubview(stackView)

        if let image {
            logoView.image = image
            logoView.contentMode = .scaleAspectFit
            logoView.isUserInteractionEnabled = false
            stackView.addArrangedSubview(logoView)
            logoView.snp.makeConstraints { make in
                make.width.equalTo(logoSize.width)
                make.height.equalTo(logoSize.height)
            }
        } else if hasDot {
            dotView.layer.cornerRadius = 3
            dotView.isUserInteractionEnabled = false
            stackView.addArrangedSubview(dotView)
            dotView.snp.makeConstraints { make in
                make.width.height.equalTo(6)
            }
        }

        titleLabel.text = title
        titleLabel.font = R.Font.Footnote(emphasis: true)
        titleLabel.numberOfLines = 1
        titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        stackView.addArrangedSubview(titleLabel)

        stackView.snp.makeConstraints { make in
            make.leading.equalToSuperview().offset(10)
            make.trailing.equalToSuperview().offset(-10)
            make.centerY.equalToSuperview()
        }
        applyAppearance(selected: selected)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: CGSize {
        let leadingWidth: CGFloat
        if hasLogo {
            leadingWidth = logoSize.width + stackView.spacing
        } else if hasDot {
            leadingWidth = 6 + stackView.spacing
        } else {
            leadingWidth = 0
        }
        let textWidth = ceil(titleLabel.intrinsicContentSize.width)
        return CGSize(width: 20 + leadingWidth + textWidth, height: 32)
    }

    private func applyAppearance(selected: Bool) {
        backgroundColor = selected ? R.Color.Red : R.Color.BackgroundSecondary
        layer.borderWidth = selected ? 0 : 1
        layer.borderColor = R.Color.Border.cgColor
        titleLabel.textColor = selected ? .white : R.Color.LabelSecondary
        if hasDot {
            dotView.backgroundColor = selected ? .white : R.Color.LabelSecondary
        }
        accessibilityLabel = titleLabel.text
        var traits: UIAccessibilityTraits = .button
        if selected { traits.insert(.selected) }
        accessibilityTraits = traits
    }
}
