//
//  DiscoverViewController.swift
//  ManicEmu
//
//  Personal fork: Discover tab. Lists games on configured WebDAV servers with lazy metadata and box art.
//  SPDX-License-Identifier: AGPL-3.0-or-later
//

import UIKit
import Kingfisher

final class DiscoverViewController: BaseViewController {
    private let eyebrowLabel = UILabel()
    private let titleLabel = UILabel()
    private let statusLabel = UILabel()
    private let refreshButton = UIButton(type: .system)
    private let serverScrollView = UIScrollView()
    private let serverStackView = UIStackView()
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
    private var allGames: [DiscoverRemoteGame] = []
    private var filteredGames: [DiscoverRemoteGame] = []
    private var selectedServerID: Int?
    private var scanTask: Task<Void, Never>?
    private var isScanning = false
    private var hasLoadedOnce = false
    private var truncatedScan = false

    private var enrichments: [String: DiscoverEnrichment] = [:]
    private var enrichmentQueue: [DiscoverRemoteGame] = []
    private var enrichmentQueuedIDs = Set<String>()
    private var enrichmentInFlight = Set<String>()
    private var configuredImageCache = false

    override func viewDidLoad() {
        super.viewDidLoad()
        configureImageCacheIfNeeded()
        setupViews()
        updateItemSize()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refreshIfNeeded()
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
        let snapshot = DiscoverWebDAVScanner.webDAVServers()
        if hasLoadedOnce && snapshot == lastServers { return }
        hasLoadedOnce = true
        lastServers = snapshot
        startScan(servers: snapshot)
    }

    private func configureImageCacheIfNeeded() {
        guard !configuredImageCache else { return }
        configuredImageCache = true
        let cache = KingfisherManager.shared.cache
        cache.diskStorage.config.sizeLimit = 80 * 1024 * 1024
        cache.memoryStorage.config.totalCostLimit = 24 * 1024 * 1024
    }

    private func setupViews() {
        view.backgroundColor = R.Color.BackgroundPrimary

        eyebrowLabel.text = "WEBDAV LIBRARY"
        eyebrowLabel.font = .systemFont(ofSize: 10, weight: .bold)
        eyebrowLabel.textColor = R.Color.LabelTertiary
        eyebrowLabel.numberOfLines = 1
        view.addSubview(eyebrowLabel)

        titleLabel.text = "Discover"
        titleLabel.font = .systemFont(ofSize: sizeScaled(32), weight: .bold)
        titleLabel.textColor = R.Color.LabelPrimary
        titleLabel.numberOfLines = 1
        view.addSubview(titleLabel)

        statusLabel.text = "No WebDAV servers"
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
        refreshButton.accessibilityLabel = "Refresh WebDAV games"
        refreshButton.addAction(UIAction { [weak self] _ in
            self?.rescan()
        }, for: .touchUpInside)
        view.addSubview(refreshButton)

        serverScrollView.showsHorizontalScrollIndicator = false
        serverScrollView.alwaysBounceHorizontal = true
        serverScrollView.contentInsetAdjustmentBehavior = .never
        view.addSubview(serverScrollView)

        serverStackView.axis = .horizontal
        serverStackView.alignment = .center
        serverStackView.spacing = 8
        serverStackView.distribution = .fill
        serverScrollView.addSubview(serverStackView)

        searchField.backgroundColor = R.Color.BackgroundSecondary
        searchField.textColor = R.Color.LabelPrimary
        searchField.font = R.Font.Subheadline()
        searchField.layer.cornerRadius = 13
        searchField.layer.borderWidth = 1
        searchField.layer.borderColor = R.Color.Border.cgColor
        searchField.attributedPlaceholder = NSAttributedString(string: "Search your WebDAV games",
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
        let leftView = UIView(frame: CGRect(x: 0, y: 0, width: 34, height: 40))
        searchIcon.frame = CGRect(x: 12, y: 11, width: 18, height: 18)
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
            make.trailing.lessThanOrEqualTo(refreshButton.snp.leading).offset(-8)
        }
        titleLabel.snp.makeConstraints { make in
            make.top.equalTo(eyebrowLabel.snp.bottom).offset(1)
            make.leading.equalToSuperview().offset(R.Size.ContentSpaceLarge)
            make.trailing.lessThanOrEqualTo(refreshButton.snp.leading).offset(-8)
        }
        refreshButton.snp.makeConstraints { make in
            make.centerY.equalTo(titleLabel)
            make.trailing.equalToSuperview().offset(-R.Size.ContentSpaceLarge)
            make.size.equalTo(CGSize(width: 38, height: 38))
        }
        statusLabel.snp.makeConstraints { make in
            make.top.equalTo(titleLabel.snp.bottom).offset(4)
            make.leading.equalToSuperview().offset(R.Size.ContentSpaceLarge)
            make.trailing.lessThanOrEqualTo(refreshButton.snp.leading).offset(-8)
        }
        serverScrollView.snp.makeConstraints { make in
            make.top.equalTo(statusLabel.snp.bottom).offset(12)
            make.leading.trailing.equalToSuperview()
            make.height.equalTo(32)
        }
        serverStackView.snp.makeConstraints { make in
            make.leading.equalTo(serverScrollView.contentLayoutGuide.snp.leading).offset(R.Size.ContentSpaceLarge)
            make.trailing.equalTo(serverScrollView.contentLayoutGuide.snp.trailing).offset(-R.Size.ContentSpaceLarge)
            make.top.equalTo(serverScrollView.contentLayoutGuide.snp.top)
            make.bottom.equalTo(serverScrollView.contentLayoutGuide.snp.bottom)
            make.height.equalTo(serverScrollView.frameLayoutGuide.snp.height)
        }
        searchField.snp.makeConstraints { make in
            make.top.equalTo(serverScrollView.snp.bottom).offset(10)
            make.leading.trailing.equalToSuperview().inset(R.Size.ContentSpaceLarge)
            make.height.equalTo(40)
        }
        sectionLabel.snp.makeConstraints { make in
            make.top.equalTo(searchField.snp.bottom).offset(13)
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
        rebuildServerChips()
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
        hasLoadedOnce = true
        lastServers = snapshot
        startScan(servers: snapshot)
    }

    private func startScan(servers: [DiscoverServer]) {
        scanTask?.cancel()
        self.servers = servers
        selectedServerID = nil
        truncatedScan = false
        enrichmentQueue.removeAll()
        enrichmentQueuedIDs.removeAll()

        guard !servers.isEmpty else {
            allGames = []
            filteredGames = []
            isScanning = false
            activityIndicator.stopAnimating()
            statusLabel.text = "No WebDAV servers"
            rebuildServerChips()
            applyFilter()
            return
        }

        isScanning = true
        statusLabel.text = "Scanning \(servers.count) server\(servers.count == 1 ? "" : "s")…"
        rebuildServerChips()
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
                self.finishScan(result)
            }
        }
    }

    private func handleScanProgress(_ progress: DiscoverScanProgress) {
        guard isScanning else { return }
        let serverIndex = min(progress.serversDone + 1, max(1, progress.serversTotal))
        statusLabel.text = "Scanning \(serverIndex)/\(max(1, progress.serversTotal)) · \(progress.currentServer) · \(progress.gamesFound) games"
        if allGames.isEmpty {
            showEmptyState("Scanning your WebDAV servers…\n\(progress.directoriesScanned) folders · \(progress.gamesFound) games found", scanning: true)
        }
    }

    private func finishScan(_ result: DiscoverScanResult) {
        isScanning = false
        activityIndicator.stopAnimating()
        truncatedScan = result.truncated
        allGames = result.games.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        if let selected = selectedServerID, !servers.contains(where: { $0.id == selected }) {
            selectedServerID = nil
        }
        rebuildServerChips()
        var statusParts = ["\(servers.count) server\(servers.count == 1 ? "" : "s")", "\(allGames.count) game\(allGames.count == 1 ? "" : "s")"]
        if truncatedScan { statusParts.append("partial scan") }
        statusLabel.text = statusParts.joined(separator: " · ")
        applyFilter()
        if !result.failedServers.isEmpty {
            UIView.makeToast(message: "Could not scan: \(result.failedServers.joined(separator: ", "))")
        } else if truncatedScan {
            UIView.makeToast(message: "Some folders were skipped to keep the scan light.")
        }
    }

    // MARK: - Server chips and filtering

    private func rebuildServerChips() {
        serverStackView.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let counts = Dictionary(grouping: allGames, by: \.serverID).mapValues(\.count)
        let allChip = makeChip(title: "All servers \(allGames.count)", serverID: nil, selected: selectedServerID == nil)
        serverStackView.addArrangedSubview(allChip)
        for server in servers {
            let count = counts[server.id] ?? 0
            let chip = makeChip(title: "\(server.name) \(count)", serverID: server.id, selected: selectedServerID == server.id)
            serverStackView.addArrangedSubview(chip)
        }
    }

    private func makeChip(title: String, serverID: Int?, selected: Bool) -> UIButton {
        let button = UIButton(type: .system)
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = R.Font.Footnote(emphasis: true)
        button.setTitleColor(selected ? .white : R.Color.LabelSecondary, for: .normal)
        button.backgroundColor = selected ? R.Color.Red : R.Color.BackgroundSecondary
        button.layer.cornerRadius = 16
        button.layer.borderWidth = selected ? 0 : 1
        button.layer.borderColor = R.Color.Border.cgColor
        button.contentEdgeInsets = UIEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        button.heightAnchor.constraint(equalToConstant: 32).isActive = true
        button.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.selectedServerID = serverID
            self.rebuildServerChips()
            self.applyFilter()
        }, for: .touchUpInside)
        return button
    }

    @objc private func searchTextChanged() {
        applyFilter()
    }

    private func applyFilter() {
        let query = (searchField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var filtered = allGames
        if let selectedServerID {
            filtered = filtered.filter { $0.serverID == selectedServerID }
        }
        if !query.isEmpty {
            let needle = query.lowercased()
            filtered = filtered.filter {
                $0.title.lowercased().contains(needle)
                    || $0.fileName.lowercased().contains(needle)
                    || $0.platformName.lowercased().contains(needle)
            }
        }
        filteredGames = filtered
        countLabel.text = "\(filtered.count) found"

        if filtered.isEmpty {
            if servers.isEmpty {
                showEmptyState("No WebDAV servers configured\nAdd one in Import → WebDav, then come back.", scanning: false)
            } else if isScanning && allGames.isEmpty {
                showEmptyState("Scanning your WebDAV servers…", scanning: true)
            } else if allGames.isEmpty {
                showEmptyState("No games found\nCheck the WebDAV folder path or pull refresh.", scanning: false)
            } else {
                showEmptyState("No games match your search.", scanning: false)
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

    private func requestEnrichmentIfNeeded(for game: DiscoverRemoteGame) {
        guard enrichments[game.id] == nil,
              !enrichmentInFlight.contains(game.id),
              !enrichmentQueuedIDs.contains(game.id) else { return }
        guard enrichmentQueue.count < 40 else { return }
        enrichmentQueue.append(game)
        enrichmentQueuedIDs.insert(game.id)
        pumpEnrichment()
    }

    private func pumpEnrichment() {
        while enrichmentInFlight.count < 3, !enrichmentQueue.isEmpty {
            let game = enrichmentQueue.removeFirst()
            enrichmentQueuedIDs.remove(game.id)
            if enrichments[game.id] != nil { continue }
            enrichmentInFlight.insert(game.id)
            Task { [weak self] in
                let enrichment = await DiscoverEnrichmentLoader.load(game: game)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.enrichments[game.id] = enrichment
                    self.enrichmentInFlight.remove(game.id)
                    self.updateVisibleCell(gameID: game.id)
                    self.pumpEnrichment()
                }
            }
        }
    }

    private func updateVisibleCell(gameID: String) {
        guard let game = filteredGames.first(where: { $0.id == gameID }) else { return }
        for cell in collectionView.visibleCells {
            guard let gameCell = cell as? DiscoverGameCell, gameCell.representedGameID == gameID else { continue }
            gameCell.configure(game: game, enrichment: enrichments[gameID], coverSize: coverSize())
        }
    }

    // MARK: - Detail / import

    private func openDetail(for game: DiscoverRemoteGame) {
        guard let server = servers.first(where: { $0.id == game.serverID }) else {
            UIView.makeToast(message: "WebDAV server is no longer configured.")
            return
        }
        requestEnrichmentIfNeeded(for: game)
        let detail = DiscoverDetailViewController(game: game, server: server, enrichment: enrichments[game.id])
        detail.onDownload = { [weak self] game, presenter in
            self?.downloadAndImport(game: game, server: server, presenter: presenter)
        }
        present(detail, animated: true)
    }

    private func downloadAndImport(game: DiscoverRemoteGame, server: DiscoverServer, presenter: UIViewController) {
        UIView.makeLoading()
        Task {
            do {
                let urls = try await DiscoverWebDAVScanner.download(game: game, server: server)
                await MainActor.run { [weak self] in
                    UIView.hideLoading()
                    presenter.dismiss(animated: true) { [weak self] in
                        guard let self else { return }
                        let directory = urls.first?.deletingLastPathComponent()
                        FilesImporter.importFiles(urls: urls, in: self.hostingWindowScene) {
                            if let directory {
                                try? FileManager.default.removeItem(at: directory)
                            }
                        }
                    }
                }
            } catch {
                await MainActor.run {
                    UIView.hideLoading()
                    UIView.makeToast(message: error.localizedDescription)
                }
            }
        }
    }
}

// MARK: - Collection view

extension DiscoverViewController: UICollectionViewDataSource, UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        filteredGames.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let game = filteredGames[indexPath.item]
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: DiscoverGameCell.reuseIdentifier, for: indexPath) as! DiscoverGameCell
        cell.configure(game: game, enrichment: enrichments[game.id], coverSize: coverSize())
        cell.isFocusable = true
        cell.focusEffectStyle = .roundCorner
        cell.onFocusConfirm = { [weak self] in
            self?.openDetail(for: game)
            return true
        }
        requestEnrichmentIfNeeded(for: game)
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard filteredGames.indices.contains(indexPath.item) else { return }
        collectionView.deselectItem(at: indexPath, animated: true)
        openDetail(for: filteredGames[indexPath.item])
    }
}

extension DiscoverViewController: UITextFieldDelegate {
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }
}
