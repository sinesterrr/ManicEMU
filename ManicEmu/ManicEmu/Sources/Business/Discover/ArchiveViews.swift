//
//  ArchiveViews.swift
//  ManicEmu
//
//  Personal fork: Archive.org login, link management, direct-link download UI
//  and the Download workers setting screen.
//  SPDX-License-Identifier: AGPL-3.0-or-later
//

import UIKit
#if !os(tvOS)
import WebKit
#endif

private enum ArchiveUI {
    static func icon(_ name: String, colors: [UIColor] = [R.Color.LabelPrimary]) -> ASIcon {
        let config = UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)
        let image = UIImage(systemName: name, withConfiguration: config) ?? UIImage()
        return .symbolImage(image, colors: colors)
    }

    static func formattedSize(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "Unknown size" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    static func platformName(for index: Int?) -> String {
        guard let index, System.allGameTypes.indices.contains(index) else { return "Auto-detect" }
        let type = System.allGameTypes[index]
        let name = type.localizedShortName
        return name.isEmpty ? "Auto-detect" : name
    }
}

// MARK: - Download workers setting

final class ArchiveWorkersSettingView: BaseView {
    private var inputText = String(ArchiveDownloadSettings.workerCount)
    var didSave: (() -> Void)?

    private var isValid: Bool {
        guard let value = Int(inputText) else { return false }
        return value >= ArchiveDownloadSettings.minWorkers && value <= ArchiveDownloadSettings.maxWorkers
    }

    private lazy var listPageView: ASListPageView = {
        var input = ASInput.large(text: inputText, placeholder: "8", icon: ArchiveUI.icon("arrow.down.circle"))
        input.keyboardType = .numberPad
        input.returnKeyType = .done
        input.autocapitalizationType = .none
        input.autocorrectionType = .no
        let page = ASListPage(navigation: .defaultNavigation(title: "Download workers",
                                                             titleIcon: ArchiveUI.icon("arrow.down.circle")),
                              sections: [
                                .init(cells: [.input(input)],
                                      header: .defaultHeader(title: "PARALLEL CONNECTIONS"),
                                      footer: .texts([.smallText("Used for Archive.org and direct-link downloads. 1 means one connection. Allowed range: 1–32. Default: 8. Takes effect on the next download.", numberOfLines: 0)], pin: false),
                                      decoration: .init(style: .primary))
                              ],
                              bottom: makeBottom(),
                              backgroundColor: .clear,
                              pageInsets: .insets(top: R.Size.SheetGrabberTopInset))
        let view = ASListPageView(page)
        view.didActionOccurred = { [weak self] action in
            self?.handleAction(action)
        }
        return view
    }()

    required init?(parameters: Any...) {
        super.init(frame: .zero)
        addSubview(listPageView)
        listPageView.snp.makeConstraints { make in
#if os(tvOS)
            make.edges.equalToSuperview()
#else
            make.top.leading.trailing.equalToSuperview()
            make.bottom.equalTo(keyboardLayoutGuide.snp.top)
#endif
        }
#if !os(tvOS)
        listPageView.collectionView.keyboardDismissMode = .interactive
        if #available(iOS 17.0, *) {
            keyboardLayoutGuide.usesBottomSafeArea = true
            listPageView.enableSafeAreaBottomInsets = false
        }
#endif
    }

    @MainActor required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func makeBottom() -> ASButton {
        var button = ASButton.large(title: "Save",
                                    titleColor: R.Color.LabelPrimary.forceStyle(.dark),
                                    titleAlignment: .center,
                                    background: R.Color.Main)
        var disabled = button.allAttributes[.normal]!
        disabled.background = R.Color.BackgroundSecondary
        disabled.title?.attributes?.color = R.Color.LabelTertiary
        button.allAttributes[.disabled] = disabled
        button.state = isValid ? .normal : .disabled
        return button
    }

    private func handleAction(_ action: ASListPage.Action) {
        if let inputValue = action.inputValue {
            switch inputValue.action {
            case .textChange(let text):
                inputText = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                listPageView.bottom = makeBottom()
            case .tapReturn:
                listPageView.collectionView.endEditing(true)
                save()
            default:
                break
            }
            return
        }
        if action.isBottom {
            listPageView.collectionView.endEditing(true)
            save()
            return
        }
        if action.navigationValue?.isTapClose == true {
            hide()
        }
    }

    private func save() {
        guard let value = Int(inputText), value >= ArchiveDownloadSettings.minWorkers, value <= ArchiveDownloadSettings.maxWorkers else {
            UIView.makeToast(message: "Enter a number between 1 and 32.")
            return
        }
        ArchiveDownloadSettings.workerCount = value
        didSave?()
        hide()
        UIView.makeToast(message: "Download workers set to \(ArchiveDownloadSettings.workerCount).")
    }
}

extension ArchiveWorkersSettingView: ShowableView {
    static func show(completion: (() -> Void)? = nil) {
        let view = Self.show(parameters: "downloadWorkers")
        view?.didSave = completion
    }
}

// MARK: - Add Archive Link

final class ArchiveAddLinkView: BaseView {
    private var linkText = ""
    private var preview: ArchiveLinkPreview?
    private var selectedSystemIndex: Int?
    private var isFetching = false

    private lazy var listPageView: ASListPageView = {
        let page = ASListPage(navigation: .defaultNavigation(title: "Add Archive Link",
                                                             titleIcon: ArchiveUI.icon("link")),
                              sections: makeSections(),
                              bottom: makeBottom(),
                              backgroundColor: .clear,
                              pageInsets: .insets(top: R.Size.SheetGrabberTopInset))
        let view = ASListPageView(page)
        view.didActionOccurred = { [weak self] action in
            self?.handleAction(action)
        }
        return view
    }()

    required init?(parameters: Any...) {
        super.init(frame: .zero)
        addSubview(listPageView)
        listPageView.snp.makeConstraints { make in
#if os(tvOS)
            make.edges.equalToSuperview()
#else
            make.top.leading.trailing.equalToSuperview()
            make.bottom.equalTo(keyboardLayoutGuide.snp.top)
#endif
        }
#if !os(tvOS)
        listPageView.collectionView.keyboardDismissMode = .interactive
        if #available(iOS 17.0, *) {
            keyboardLayoutGuide.usesBottomSafeArea = true
            listPageView.enableSafeAreaBottomInsets = false
        }
#endif
    }

    @MainActor required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func makeSections() -> [ASListPage.Section] {
        var input = ASInput.large(text: linkText,
                                  placeholder: "https://archive.org/details/...",
                                  icon: ArchiveUI.icon("link"))
        input.keyboardType = .URL
        input.returnKeyType = .done
        input.autocapitalizationType = .none
        input.autocorrectionType = .no
        return [
            .init(cells: [.input(input)],
                  header: .defaultHeader(title: "ARCHIVE.ORG OR DIRECT LINK"),
                  footer: .texts([.smallText("Paste an Archive.org item page, an Archive.org file link, or any direct http(s) file link.", numberOfLines: 0)], pin: false),
                  decoration: .init(style: .primary)),
            .init(cells: [platformCell()],
                  header: .defaultHeader(title: "PLATFORM"),
                  decoration: .init(style: .primary)),
            .init(cells: [previewCell()],
                  header: .defaultHeader(title: "PREVIEW"),
                  decoration: .init(style: .primary))
        ]
    }

    private func platformCell() -> ASListPage.Cell {
        let title = ArchiveUI.platformName(for: selectedSystemIndex)
        return .normal([
            .icon(ArchiveUI.icon("gamecontroller"), iconSize: .fixSize(CGSize(R.Size.ButtonExtraExtraSmall))),
            .title(.largeText("Platform")),
            .detail(.extraSmallText("Override if auto-detect is wrong.")),
            .chevron(.init(title: title))
        ])
    }

    private func previewCell() -> ASListPage.Cell {
        if let preview {
            let fileCount = preview.files.count
            let names = preview.files.prefix(3).map(\.name).joined(separator: "\n")
            var detail = "\(preview.title)\n\(fileCount) file\(fileCount == 1 ? "" : "s")"
            if fileCount == 1, let first = preview.files.first {
                detail += " · \(ArchiveUI.formattedSize(first.size))"
            }
            if !names.isEmpty { detail += "\n\(names)" }
            if fileCount > 3 { detail += "\n+\(fileCount - 3) more" }
            return .normal([
                .icon(ArchiveUI.icon("checkmark.circle.fill", colors: [.systemGreen]), iconSize: .fixSize(CGSize(R.Size.ButtonExtraExtraSmall))),
                .title(.largeText(preview.title, numberOfLines: 3)),
                .detail(.extraSmallText(detail, numberOfLines: 0))
            ], enablePressEffect: false)
        }
        return .normal([
            .icon(ArchiveUI.icon("doc.text.magnifyingglass", colors: [R.Color.LabelSecondary]), iconSize: .fixSize(CGSize(R.Size.ButtonExtraExtraSmall))),
            .title(.largeText("No link fetched yet")),
            .detail(.extraSmallText("Tap Fetch Link to read the Archive.org item and preview its game files.", numberOfLines: 0))
        ], enablePressEffect: false)
    }

    private func makeBottom() -> ASButton {
        let title: String
        let enabled: Bool
        if isFetching {
            title = "Fetching…"
            enabled = false
        } else if preview != nil {
            title = "Add to Discover"
            enabled = true
        } else {
            title = "Fetch Link"
            enabled = !linkText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        var button = ASButton.large(title: title,
                                    titleColor: R.Color.LabelPrimary.forceStyle(.dark),
                                    titleAlignment: .center,
                                    background: R.Color.Main)
        var disabled = button.allAttributes[.normal]!
        disabled.background = R.Color.BackgroundSecondary
        disabled.title?.attributes?.color = R.Color.LabelTertiary
        button.allAttributes[.disabled] = disabled
        button.state = enabled ? .normal : .disabled
        return button
    }

    private func updatePreviewCell() {
        listPageView.updateCellData(previewCell(), indexPath: IndexPath(row: 0, section: 2))
    }

    private func updatePlatformCell() {
        listPageView.updateCellData(platformCell(), indexPath: IndexPath(row: 0, section: 1))
    }

    private func handleAction(_ action: ASListPage.Action) {
        if let inputValue = action.inputValue {
            switch inputValue.action {
            case .textChange(let text):
                linkText = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if let preview, preview.originalURL != linkText {
                    self.preview = nil
                    selectedSystemIndex = nil
                    updatePreviewCell()
                    updatePlatformCell()
                }
                listPageView.bottom = makeBottom()
            case .tapReturn:
                listPageView.collectionView.endEditing(true)
                fetchLink()
            default:
                break
            }
            return
        }
        if let indexPath = action.normalItemValue?.indexPath {
            if indexPath.section == 1 {
                showPlatformPicker()
            }
            return
        }
        if action.isBottom {
            listPageView.collectionView.endEditing(true)
            if preview == nil {
                fetchLink()
            } else {
                saveLink()
            }
            return
        }
        if action.navigationValue?.isTapClose == true {
            hide()
        }
    }

    private func fetchLink() {
        let input = linkText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else {
            UIView.makeToast(message: "Paste an Archive.org or direct link first.")
            return
        }
        guard let target = ArchiveLinkParser.parse(input) else {
            UIView.makeToast(message: ArchiveOrgError.invalidLink.localizedDescription)
            return
        }
        isFetching = true
        listPageView.bottom = makeBottom()
        Task { [weak self] in
            do {
                let resolved = try await ArchiveLinkResolver.resolve(target, originalInput: input)
                await MainActor.run {
                    guard let self else { return }
                    self.isFetching = false
                    self.preview = resolved
                    if let suggested = resolved.suggestedSystem,
                       let index = System.allGameTypes.firstIndex(of: suggested) {
                        self.selectedSystemIndex = index
                    } else {
                        self.selectedSystemIndex = nil
                    }
                    self.updatePreviewCell()
                    self.updatePlatformCell()
                    self.listPageView.bottom = self.makeBottom()
                }
            } catch {
                await MainActor.run {
                    guard let self else { return }
                    self.isFetching = false
                    self.listPageView.bottom = self.makeBottom()
                    UIView.makeToast(message: error.localizedDescription)
                }
            }
        }
    }

    private func saveLink() {
        guard let preview else { return }
        guard ArchiveSourceStore.add(preview: preview, systemIndex: selectedSystemIndex) != nil else {
            UIView.makeToast(message: "Could not save the Archive.org link.")
            return
        }
        hide()
        UIView.makeToast(message: "Added \(preview.files.count) file\(preview.files.count == 1 ? "" : "s") to Discover.")
    }

    private func showPlatformPicker() {
        var cells: [ASListPage.Cell] = [
            .normal([.title(.largeText("Auto-detect")),
                     .radio(.init(isSelected: selectedSystemIndex == nil))])
        ]
        for (index, gameType) in System.allGameTypes.enumerated() {
            cells.append(gameType.listCell(appending: .radio(.init(isSelected: selectedSystemIndex == index))))
        }
        ASSheetView.show(.init(style: .simpleList(icon: ArchiveUI.icon("gamecontroller"),
                                                  title: "Platform",
                                                  options: [cells])),
                         action: { [weak self] sheetAction, _ in
            guard let self else { return .dismiss() }
            if let indexPath = sheetAction.listPageValue?.normalItemValue?.indexPath {
                if indexPath.row == 0 {
                    self.selectedSystemIndex = nil
                } else if System.allGameTypes.indices.contains(indexPath.row - 1) {
                    self.selectedSystemIndex = indexPath.row - 1
                }
                self.updatePlatformCell()
                return .dismiss()
            }
            return .dismiss()
        })
    }
}

extension ArchiveAddLinkView: ShowableView {
}

// MARK: - Direct link download

final class ArchiveDirectLinkView: BaseView {
    private var linkText = ""

    private var isEnabled: Bool {
        !linkText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private lazy var listPageView: ASListPageView = {
        var input = ASInput.large(text: linkText,
                                  placeholder: "https://example.com/game.zip",
                                  icon: ArchiveUI.icon("arrow.down.circle"))
        input.keyboardType = .URL
        input.returnKeyType = .done
        input.autocapitalizationType = .none
        input.autocorrectionType = .no
        let page = ASListPage(navigation: .defaultNavigation(title: "Download from Direct Link",
                                                             titleIcon: ArchiveUI.icon("arrow.down.circle")),
                              sections: [
                                .init(cells: [.input(input)],
                                      header: .defaultHeader(title: "DIRECT FILE LINK"),
                                      footer: .texts([.smallText("Paste a direct http(s) file link or an Archive.org /download/... link. For an Archive.org item page, use Add Archive Link instead. The download uses the worker count from Settings → Download workers.", numberOfLines: 0)], pin: false),
                                      decoration: .init(style: .primary))
                              ],
                              bottom: makeBottom(),
                              backgroundColor: .clear,
                              pageInsets: .insets(top: R.Size.SheetGrabberTopInset))
        let view = ASListPageView(page)
        view.didActionOccurred = { [weak self] action in
            self?.handleAction(action)
        }
        return view
    }()

    required init?(parameters: Any...) {
        super.init(frame: .zero)
        addSubview(listPageView)
        listPageView.snp.makeConstraints { make in
#if os(tvOS)
            make.edges.equalToSuperview()
#else
            make.top.leading.trailing.equalToSuperview()
            make.bottom.equalTo(keyboardLayoutGuide.snp.top)
#endif
        }
#if !os(tvOS)
        listPageView.collectionView.keyboardDismissMode = .interactive
        if #available(iOS 17.0, *) {
            keyboardLayoutGuide.usesBottomSafeArea = true
            listPageView.enableSafeAreaBottomInsets = false
        }
#endif
    }

    @MainActor required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func makeBottom() -> ASButton {
        var button = ASButton.large(title: "Download & Import",
                                    titleColor: R.Color.LabelPrimary.forceStyle(.dark),
                                    titleAlignment: .center,
                                    background: R.Color.Main)
        var disabled = button.allAttributes[.normal]!
        disabled.background = R.Color.BackgroundSecondary
        disabled.title?.attributes?.color = R.Color.LabelTertiary
        button.allAttributes[.disabled] = disabled
        button.state = isEnabled ? .normal : .disabled
        return button
    }

    private func handleAction(_ action: ASListPage.Action) {
        if let inputValue = action.inputValue {
            switch inputValue.action {
            case .textChange(let text):
                linkText = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                listPageView.bottom = makeBottom()
            case .tapReturn:
                listPageView.collectionView.endEditing(true)
                startDownload()
            default:
                break
            }
            return
        }
        if action.isBottom {
            listPageView.collectionView.endEditing(true)
            startDownload()
            return
        }
        if action.navigationValue?.isTapClose == true {
            hide()
        }
    }

    private func startDownload() {
        let input = linkText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let target = ArchiveLinkParser.parse(input) else {
            UIView.makeToast(message: ArchiveOrgError.invalidLink.localizedDescription)
            return
        }
        let request: ArchiveDownloadRequest
        switch target {
        case .archiveItem:
            UIView.makeToast(message: "That is an Archive.org item page. Use Add Archive Link to add its files.")
            return
        case .archiveFile(let identifier, let path):
            guard let url = ArchiveLinkParser.archiveDownloadURL(identifier: identifier, path: path) else {
                UIView.makeToast(message: ArchiveOrgError.invalidLink.localizedDescription)
                return
            }
            let fileName = (path as NSString).lastPathComponent
            request = ArchiveDownloadRequest(url: url,
                                             alternateURLs: [],
                                             fileName: fileName.isEmpty ? identifier : fileName,
                                             expectedSize: nil,
                                             archiveItem: identifier,
                                             archivePath: path)
        case .direct(let url):
            let fileName = ArchiveLinkResolver.sanitizeFileName(url.lastPathComponent.removingPercentEncoding ?? url.lastPathComponent)
            request = ArchiveDownloadRequest(url: url, fileName: fileName)
        }
        ArchiveDownloadCenter.shared.enqueue([request], batchName: request.fileName)
        hide()
        UIView.makeToast(message: "Added to active downloads.")
    }
}

extension ArchiveDirectLinkView: ShowableView {
}

// MARK: - Archive sources manager

final class ArchiveSourcesView: BaseView {
    private var sources: [ArchiveSourceSnapshot] = []
    private var authObserver: NSObjectProtocol?
    private var sourcesObserver: NSObjectProtocol?

    private lazy var listPageView: ASListPageView = {
        let page = ASListPage(navigation: .defaultNavigation(title: "Archive.org",
                                                             titleIcon: ArchiveUI.icon("globe")),
                              sections: makeSections(),
                              backgroundColor: .clear,
                              pageInsets: .insets(top: R.Size.SheetGrabberTopInset))
        let view = ASListPageView(page)
        view.didActionOccurred = { [weak self] action in
            self?.handleAction(action)
        }
        return view
    }()

    required init?(parameters: Any...) {
        super.init(frame: .zero)
        sources = ArchiveSourceStore.allSnapshots()
        addSubview(listPageView)
        listPageView.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }
        authObserver = NotificationCenter.default.addObserver(forName: .archiveAuthChanged, object: nil, queue: .main) { [weak self] _ in
            self?.reloadSources()
        }
        sourcesObserver = NotificationCenter.default.addObserver(forName: .archiveSourcesChanged, object: nil, queue: .main) { [weak self] _ in
            self?.reloadSources()
        }
        ArchiveOrgAuth.shared.syncFromWebKit { [weak self] in
            self?.reloadSources()
        }
    }

    @MainActor required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let authObserver { NotificationCenter.default.removeObserver(authObserver) }
        if let sourcesObserver { NotificationCenter.default.removeObserver(sourcesObserver) }
    }

    private func reloadSources() {
        sources = ArchiveSourceStore.allSnapshots()
        listPageView.sections = makeSections()
    }

    private func makeSections() -> [ASListPage.Section] {
        let signedIn = ArchiveOrgAuth.shared.isSignedIn
        let user = ArchiveOrgAuth.shared.signedInUser
        let accountTitle = signedIn ? "Archive.org account" : "Sign in to Archive.org"
        let accountDetail = signedIn
            ? "Signed in as \(user ?? "Archive.org account"). Tap to sign in again or sign out."
            : "Use your account for restricted Archive.org items. Public links work without signing in."
        let accountCell = ASListPage.Cell.normal([
            .icon(ArchiveUI.icon("person.crop.circle"), iconSize: .fixSize(CGSize(R.Size.ButtonExtraExtraSmall))),
            .title(.largeText(accountTitle)),
            .detail(.extraSmallText(accountDetail, numberOfLines: 0)),
            .chevron(.init(title: signedIn ? "Signed in" : "Sign in"))
        ])

        let addCell = ASListPage.Cell.normal([
            .icon(ArchiveUI.icon("link"), iconSize: .fixSize(CGSize(R.Size.ButtonExtraExtraSmall))),
            .title(.largeText("Add Archive Link")),
            .detail(.extraSmallText("Paste an Archive.org item, file, or direct link to populate Discover.", numberOfLines: 0)),
            .chevron(.init())
        ])
        let directCell = ASListPage.Cell.normal([
            .icon(ArchiveUI.icon("arrow.down.circle"), iconSize: .fixSize(CGSize(R.Size.ButtonExtraExtraSmall))),
            .title(.largeText("Download from Direct Link")),
            .detail(.extraSmallText("Queue a direct file URL in Active Downloads.", numberOfLines: 0)),
            .chevron(.init())
        ])

        var savedCells: [ASListPage.Cell] = []
        if sources.isEmpty {
            savedCells.append(.normal([
                .icon(ArchiveUI.icon("archivebox", colors: [R.Color.LabelSecondary]), iconSize: .fixSize(CGSize(R.Size.ButtonExtraExtraSmall))),
                .title(.largeText("No archive links yet")),
                .detail(.extraSmallText("Add a link above. Its game files will appear in Discover.", numberOfLines: 0))
            ], enablePressEffect: false))
        } else {
            for source in sources {
                let kindText: String
                switch source.kind {
                case .archiveItem: kindText = "Item"
                case .archiveFile: kindText = "File link"
                case .direct: kindText = "Direct link"
                }
                let systemText = ArchiveUI.platformName(for: source.systemIndex)
                let fileCount = source.files.count
                let detail = "\(kindText) · \(fileCount) file\(fileCount == 1 ? "" : "s") · \(systemText)"
                savedCells.append(.normal([
                    .icon(ArchiveUI.icon(source.kind == .archiveItem ? "archivebox" : "link"), iconSize: .fixSize(CGSize(R.Size.ButtonExtraExtraSmall))),
                    .title(.largeText(source.title, numberOfLines: 2)),
                    .detail(.extraSmallText(detail, numberOfLines: 2)),
                    .chevron(.init())
                ]))
            }
        }

        return [
            .init(cells: [accountCell],
                  header: .defaultHeader(title: "ACCOUNT"),
                  decoration: .init(style: .primary)),
            .init(cells: [addCell, directCell],
                  header: .defaultHeader(title: "ACTIONS"),
                  decoration: .init(style: .primary)),
            .init(cells: savedCells,
                  header: .defaultHeader(title: "SAVED LINKS"),
                  footer: .texts([.smallText("Signed-in Archive.org cookies stay in the app's WebKit session and are never logged.", numberOfLines: 0)], pin: false),
                  decoration: .init(style: .primary))
        ]
    }

    private func handleAction(_ action: ASListPage.Action) {
        if action.navigationValue?.isTapClose == true {
            hide()
            return
        }
        guard let indexPath = action.normalItemValue?.indexPath else { return }
        switch indexPath.section {
        case 0:
            accountTapped()
        case 1:
            if indexPath.row == 0 {
                ArchiveAddLinkView.show()
            } else {
                ArchiveDirectLinkView.show()
            }
        case 2:
            guard sources.indices.contains(indexPath.row) else { return }
            sourceTapped(sources[indexPath.row])
        default:
            break
        }
    }

    private func accountTapped() {
        if ArchiveOrgAuth.shared.isSignedIn {
            ChevronSheetView.show(icon: ArchiveUI.icon("person.crop.circle"),
                                  title: "Archive.org account",
                                  cellOptions: [
                                    .iconTitleChevronCell(icon: ArchiveUI.icon("arrow.clockwise"), title: "Sign in again"),
                                    .iconTitleChevronCell(icon: ArchiveUI.icon("rectangle.portrait.and.arrow.right", colors: [R.Color.Red]),
                                                          title: "Sign out",
                                                          titleColor: R.Color.Red)
                                  ],
                                  completion: { [weak self] index in
                guard let index else { return }
                if index == 0 {
                    self?.presentLogin()
                } else {
                    self?.signOut()
                }
            })
        } else {
            presentLogin()
        }
    }

    private func presentLogin() {
#if !os(tvOS)
        guard let presenter = topViewController(in: hostingWindowScene) else { return }
        let controller = ArchiveLoginViewController()
        controller.modalPresentationStyle = .fullScreen
        controller.onFinish = { [weak self] in
            self?.reloadSources()
        }
        presenter.present(controller, animated: true)
#else
        UIView.makeToast(message: "Sign in is available on iPhone and iPad.")
#endif
    }

    private func signOut() {
        UIView.makeLoading()
        ArchiveOrgAuth.shared.logout { [weak self] in
            UIView.hideLoading()
            self?.reloadSources()
            UIView.makeToast(message: "Signed out of Archive.org.")
        }
    }

    private func sourceTapped(_ source: ArchiveSourceSnapshot) {
        ChevronSheetView.show(icon: ArchiveUI.icon("archivebox"),
                              title: source.title,
                              cellOptions: [
                                .iconTitleChevronCell(icon: ArchiveUI.icon("arrow.clockwise"), title: "Refresh metadata"),
                                .iconTitleChevronCell(icon: ArchiveUI.icon("trash", colors: [R.Color.Red]),
                                                      title: "Delete link",
                                                      titleColor: R.Color.Red)
                              ],
                              completion: { [weak self] index in
            guard let index else { return }
            if index == 0 {
                self?.refreshSource(source)
            } else {
                self?.confirmDelete(source)
            }
        })
    }

    private func refreshSource(_ source: ArchiveSourceSnapshot) {
        guard source.kind != .direct else {
            UIView.makeToast(message: "Direct links keep their URL.")
            return
        }
        UIView.makeLoading()
        ArchiveSourceStore.refreshSource(id: source.id) { [weak self] success in
            UIView.hideLoading()
            self?.reloadSources()
            UIView.makeToast(message: success ? "Archive.org metadata refreshed." : "Could not refresh this link.")
        }
    }

    private func confirmDelete(_ source: ArchiveSourceSnapshot) {
        UIView.makeAlert(detail: "Remove \"\(source.title)\" from Discover? Downloaded games stay in your library.",
                         confirmTitle: "Delete",
                         confirmAction: { [weak self] in
            ArchiveSourceStore.delete(id: source.id)
            self?.reloadSources()
        })
    }
}

extension ArchiveSourcesView: ShowableView {
}

// MARK: - Archive.org web login

#if !os(tvOS)
final class ArchiveLoginViewController: BaseViewController, WKNavigationDelegate {
    private let webView = WKWebView()
    private let titleLabel = UILabel()
    private let statusLabel = UILabel()
    private let closeButton = UIButton(type: .system)
    private let spinner = UIActivityIndicatorView(style: .medium)
    var onFinish: (() -> Void)?

    init() {
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = R.Color.BackgroundPrimary

        titleLabel.text = "Archive.org"
        titleLabel.font = .systemFont(ofSize: 18, weight: .bold)
        titleLabel.textColor = R.Color.LabelPrimary
        view.addSubview(titleLabel)

        statusLabel.text = "Sign in to your Archive.org account"
        statusLabel.font = .systemFont(ofSize: 12, weight: .medium)
        statusLabel.textColor = R.Color.LabelSecondary
        statusLabel.numberOfLines = 2
        view.addSubview(statusLabel)

        closeButton.setTitle("Done", for: .normal)
        closeButton.setTitleColor(R.Color.LabelPrimary, for: .normal)
        closeButton.titleLabel?.font = .systemFont(ofSize: 13, weight: .semibold)
        closeButton.backgroundColor = R.Color.BackgroundSecondary
        closeButton.layer.cornerRadius = 16
        closeButton.layer.borderWidth = 1
        closeButton.layer.borderColor = R.Color.Border.cgColor
        closeButton.addAction(UIAction { [weak self] _ in
            self?.finishLogin()
        }, for: .touchUpInside)
        view.addSubview(closeButton)

        spinner.color = R.Color.LabelSecondary
        spinner.hidesWhenStopped = true
        view.addSubview(spinner)

        webView.navigationDelegate = self
        webView.backgroundColor = R.Color.BackgroundPrimary
        webView.isOpaque = false
        webView.scrollView.backgroundColor = R.Color.BackgroundPrimary
        view.addSubview(webView)

        titleLabel.snp.makeConstraints { make in
            make.top.equalTo(view.safeAreaLayoutGuide.snp.top).offset(12)
            make.leading.equalToSuperview().offset(20)
            make.trailing.lessThanOrEqualTo(closeButton.snp.leading).offset(-12)
        }
        statusLabel.snp.makeConstraints { make in
            make.top.equalTo(titleLabel.snp.bottom).offset(2)
            make.leading.equalToSuperview().offset(20)
            make.trailing.lessThanOrEqualTo(closeButton.snp.leading).offset(-12)
        }
        closeButton.snp.makeConstraints { make in
            make.centerY.equalTo(titleLabel)
            make.trailing.equalToSuperview().offset(-20)
            make.width.equalTo(64)
            make.height.equalTo(32)
        }
        webView.snp.makeConstraints { make in
            make.top.equalTo(statusLabel.snp.bottom).offset(10)
            make.leading.trailing.bottom.equalToSuperview()
        }
        spinner.snp.makeConstraints { make in
            make.centerX.equalToSuperview()
            make.top.equalTo(webView.snp.top).offset(18)
        }
        spinner.startAnimating()
        if let url = URL(string: "https://archive.org/account/login") {
            webView.load(URLRequest(url: url))
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        spinner.startAnimating()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        spinner.stopAnimating()
        syncAuthState()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        spinner.stopAnimating()
        statusLabel.text = error.localizedDescription
    }

    private func syncAuthState() {
        ArchiveOrgAuth.shared.syncFromWebKit { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                if ArchiveOrgAuth.shared.isSignedIn {
                    self.statusLabel.text = "Signed in. Tap Done to return."
                    self.statusLabel.textColor = .systemGreen
                } else {
                    self.statusLabel.text = "Sign in to your Archive.org account"
                    self.statusLabel.textColor = R.Color.LabelSecondary
                }
            }
        }
    }

    private func finishLogin() {
        ArchiveOrgAuth.shared.syncFromWebKit { [weak self] in
            DispatchQueue.main.async {
                self?.onFinish?()
                self?.dismiss(animated: true)
            }
        }
    }
}
#endif
