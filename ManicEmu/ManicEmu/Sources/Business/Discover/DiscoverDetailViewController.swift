//
//  DiscoverDetailViewController.swift
//  ManicEmu
//
//  Personal fork: Discover game detail sheet with grouped version chooser.
//  SPDX-License-Identifier: AGPL-3.0-or-later
//

import UIKit
import Kingfisher

final class DiscoverDetailViewController: BaseViewController {
    private let group: DiscoverGameGroup
    private let serversByID: [Int: DiscoverServer]
    private let enrichment: DiscoverEnrichment?
    private let isInLibrary: Bool
    private let ownedVersionIDs: Set<String>
    private var selectedVersion: DiscoverRemoteGame
    var onDownload: ((DiscoverRemoteGame, DiscoverServer, DiscoverDetailViewController) -> Void)?

    private let scrollView = UIScrollView()
    private let contentStack = UIStackView()
    private let coverView = UIImageView()
    private let closeButton = UIButton(type: .system)
    private let directLinkButton = UIButton(type: .system)
    private let downloadButton = UIButton(type: .system)
    private let screenshotsSection = UIStackView()
    private let screenshotsScrollView = UIScrollView()
    private let screenshotsStack = UIStackView()
    private var versionRows: [DiscoverVersionRow] = []

    init(group: DiscoverGameGroup,
         servers: [DiscoverServer],
         enrichment: DiscoverEnrichment?,
         isInLibrary: Bool,
         ownedVersionIDs: Set<String>) {
        self.group = group
        self.serversByID = Dictionary(servers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.enrichment = enrichment
        self.isInLibrary = isInLibrary
        self.ownedVersionIDs = ownedVersionIDs
        self.selectedVersion = group.representative
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        #if !os(tvOS)
        if !UIDevice.isPad, let sheet = sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
            sheet.preferredCornerRadius = R.Size.CornerRadiusLarge
        }
        #endif
        setupViews()
        populate()
    }

    private func setupViews() {
        view.backgroundColor = R.Color.BackgroundPrimary
        scrollView.showsVerticalScrollIndicator = false
        view.addSubview(scrollView)

        contentStack.axis = .vertical
        contentStack.spacing = R.Size.ContentSpaceMedium
        contentStack.alignment = .fill
        scrollView.addSubview(contentStack)

        scrollView.snp.makeConstraints { make in
            make.top.equalTo(view.safeAreaLayoutGuide.snp.top).offset(8)
            make.leading.trailing.bottom.equalToSuperview()
        }
        contentStack.snp.makeConstraints { make in
            make.top.equalTo(scrollView.contentLayoutGuide.snp.top).offset(52)
            make.leading.equalTo(scrollView.contentLayoutGuide.snp.leading).offset(20)
            make.trailing.equalTo(scrollView.contentLayoutGuide.snp.trailing).offset(-20)
            make.bottom.equalTo(scrollView.contentLayoutGuide.snp.bottom).offset(-28)
            make.width.equalTo(scrollView.frameLayoutGuide.snp.width).offset(-40)
        }

        closeButton.setImage(UIImage(systemName: "xmark",
                                     withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .bold)),
                             for: .normal)
        closeButton.tintColor = R.Color.LabelPrimary
        closeButton.backgroundColor = R.Color.BackgroundSecondary
        closeButton.layer.cornerRadius = 16
        closeButton.layer.borderWidth = 1
        closeButton.layer.borderColor = R.Color.Border.cgColor
        closeButton.addAction(UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        }, for: .touchUpInside)
        view.addSubview(closeButton)
        closeButton.snp.makeConstraints { make in
            make.top.equalTo(view.safeAreaLayoutGuide.snp.top).offset(12)
            make.trailing.equalToSuperview().offset(-20)
            make.size.equalTo(CGSize(width: 32, height: 32))
        }

        let header = UIStackView()
        header.axis = .horizontal
        header.alignment = .top
        header.spacing = R.Size.ContentSpaceMedium
        contentStack.addArrangedSubview(header)

        coverView.contentMode = .scaleAspectFill
        coverView.clipsToBounds = true
        coverView.backgroundColor = R.Color.BackgroundSecondary
        coverView.layer.cornerRadius = R.Size.CornerRadiusSmall
        coverView.layer.borderWidth = 1
        coverView.layer.borderColor = R.Color.Border.cgColor
        coverView.snp.makeConstraints { make in
            make.width.equalTo(112)
            make.height.equalTo(140)
        }
        header.addArrangedSubview(coverView)

        let infoStack = UIStackView()
        infoStack.axis = .vertical
        infoStack.alignment = .fill
        infoStack.spacing = 5
        header.addArrangedSubview(infoStack)

        let titleLabel = UILabel()
        titleLabel.text = group.title
        titleLabel.font = .systemFont(ofSize: sizeScaled(22), weight: .bold)
        titleLabel.textColor = R.Color.LabelPrimary
        titleLabel.numberOfLines = 3
        infoStack.addArrangedSubview(titleLabel)

        let metadata = enrichment?.metadata
        let platformText = {
            let base = (metadata?.platform.isEmpty == false) ? metadata!.platform : group.platformName
            return base.isEmpty ? "ROM" : base
        }()
        let platformLine = UILabel()
        if group.isDuplicateGroup {
            platformLine.text = "\(platformText) · \(group.versionCount) versions grouped"
        } else {
            platformLine.text = "\(platformText) · \(group.fileExtension.uppercased())"
        }
        platformLine.font = .systemFont(ofSize: sizeScaled(12), weight: .semibold)
        platformLine.textColor = R.Color.LabelSecondary
        platformLine.numberOfLines = 1
        infoStack.addArrangedSubview(platformLine)

        if isInLibrary {
            let ownedRow = UIStackView()
            ownedRow.axis = .horizontal
            ownedRow.alignment = .center
            ownedRow.spacing = 4
            let ownedIcon = UIImageView(image: UIImage(systemName: "checkmark.circle.fill",
                                                       withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .bold)))
            ownedIcon.tintColor = .systemGreen
            ownedIcon.contentMode = .scaleAspectFit
            ownedIcon.snp.makeConstraints { make in
                make.width.height.equalTo(15)
            }
            ownedRow.addArrangedSubview(ownedIcon)
            let ownedLabel = UILabel()
            ownedLabel.text = "In Library"
            ownedLabel.font = .systemFont(ofSize: sizeScaled(12), weight: .bold)
            ownedLabel.textColor = .systemGreen
            ownedRow.addArrangedSubview(ownedLabel)
            infoStack.addArrangedSubview(ownedRow)
        }

        let metaLine = UILabel()
        var metaParts: [String] = []
        if let year = metadata?.year { metaParts.append(String(year)) }
        if let genre = metadata?.genre, !genre.isEmpty { metaParts.append(genre) }
        if let developer = metadata?.developer, !developer.isEmpty { metaParts.append(developer) }
        metaLine.text = metaParts.joined(separator: " · ")
        metaLine.font = .systemFont(ofSize: sizeScaled(12))
        metaLine.textColor = R.Color.LabelSecondary
        metaLine.numberOfLines = 2
        infoStack.addArrangedSubview(metaLine)

        if !group.isDuplicateGroup {
            let pathLine = UILabel()
            pathLine.text = group.relativePath
            pathLine.font = .systemFont(ofSize: sizeScaled(10))
            pathLine.textColor = R.Color.LabelSecondary
            pathLine.numberOfLines = 2
            pathLine.lineBreakMode = .byTruncatingMiddle
            infoStack.addArrangedSubview(pathLine)
        }

        let overviewTitle = UILabel()
        overviewTitle.text = "About"
        overviewTitle.font = .systemFont(ofSize: sizeScaled(13), weight: .bold)
        overviewTitle.textColor = R.Color.LabelPrimary
        contentStack.addArrangedSubview(overviewTitle)

        let overviewLabel = UILabel()
        let overview = (metadata?.overview.isEmpty == false)
            ? metadata!.overview
            : "\(group.representative.fileName)\n\(formattedSize(group.representative.fileSize))"
        overviewLabel.text = overview
        overviewLabel.font = .systemFont(ofSize: sizeScaled(13))
        overviewLabel.textColor = R.Color.LabelSecondary
        overviewLabel.numberOfLines = 0
        contentStack.addArrangedSubview(overviewLabel)

        let infoRow = UIStackView()
        infoRow.axis = .horizontal
        infoRow.spacing = R.Size.ContentSpaceExtraSmall
        infoRow.distribution = .fillEqually
        contentStack.addArrangedSubview(infoRow)
        infoRow.addArrangedSubview(makeInfoBox(title: "Platform", value: platformText))
        infoRow.addArrangedSubview(makeInfoBox(title: "Year", value: metadata?.year.map { String($0) } ?? "—"))
        infoRow.addArrangedSubview(makeInfoBox(title: "Genre", value: (metadata?.genre.isEmpty == false) ? metadata!.genre : "—"))

        if let publisher = metadata?.publisher, !publisher.isEmpty {
            let publisherLabel = UILabel()
            publisherLabel.text = "Publisher: \(publisher)"
            publisherLabel.font = .systemFont(ofSize: sizeScaled(11))
            publisherLabel.textColor = R.Color.LabelSecondary
            publisherLabel.numberOfLines = 2
            contentStack.addArrangedSubview(publisherLabel)
        }

        screenshotsSection.axis = .vertical
        screenshotsSection.alignment = .fill
        screenshotsSection.spacing = 8
        screenshotsSection.isHidden = true
        contentStack.addArrangedSubview(screenshotsSection)

        let screenshotsTitle = UILabel()
        screenshotsTitle.text = "SCREENSHOTS"
        screenshotsTitle.font = .systemFont(ofSize: 10, weight: .bold)
        screenshotsTitle.textColor = R.Color.LabelTertiary
        screenshotsSection.addArrangedSubview(screenshotsTitle)

        screenshotsScrollView.showsHorizontalScrollIndicator = false
        screenshotsScrollView.alwaysBounceHorizontal = true
        screenshotsSection.addArrangedSubview(screenshotsScrollView)
        screenshotsScrollView.snp.makeConstraints { make in
            make.height.equalTo(160)
        }

        screenshotsStack.axis = .horizontal
        screenshotsStack.alignment = .fill
        screenshotsStack.spacing = 8
        screenshotsScrollView.addSubview(screenshotsStack)
        screenshotsStack.snp.makeConstraints { make in
            make.leading.equalTo(screenshotsScrollView.contentLayoutGuide.snp.leading)
            make.trailing.equalTo(screenshotsScrollView.contentLayoutGuide.snp.trailing)
            make.top.equalTo(screenshotsScrollView.contentLayoutGuide.snp.top)
            make.bottom.equalTo(screenshotsScrollView.contentLayoutGuide.snp.bottom)
            make.height.equalTo(screenshotsScrollView.frameLayoutGuide.snp.height)
        }

        if group.isDuplicateGroup {
            let chooseHeader = UIStackView()
            chooseHeader.axis = .horizontal
            chooseHeader.alignment = .firstBaseline
            chooseHeader.spacing = 8
            let chooseTitle = UILabel()
            chooseTitle.text = "CHOOSE VERSION"
            chooseTitle.font = .systemFont(ofSize: 10, weight: .bold)
            chooseTitle.textColor = R.Color.LabelTertiary
            chooseTitle.setContentHuggingPriority(.required, for: .horizontal)
            chooseHeader.addArrangedSubview(chooseTitle)
            let chooseHint = UILabel()
            chooseHint.text = "Same game · pick one to import"
            chooseHint.font = .systemFont(ofSize: sizeScaled(11))
            chooseHint.textColor = R.Color.LabelSecondary
            chooseHint.textAlignment = .right
            chooseHint.numberOfLines = 1
            chooseHint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            chooseHeader.addArrangedSubview(chooseHint)
            contentStack.addArrangedSubview(chooseHeader)

            let versionsStack = UIStackView()
            versionsStack.axis = .vertical
            versionsStack.alignment = .fill
            versionsStack.spacing = 8
            contentStack.addArrangedSubview(versionsStack)

            for (index, version) in group.versions.enumerated() {
                let versionOwned = ownedVersionIDs.contains(version.id) || (isInLibrary && group.versions.count == 1)
                let row = DiscoverVersionRow(version: version,
                                             isBestMatch: index == 0,
                                             isOwned: versionOwned,
                                             fileExtension: version.fileExtension,
                                             fileSizeText: formattedSize(version.fileSize))
                row.isSelected = version.id == selectedVersion.id
                row.addAction(UIAction { [weak self] _ in
                    self?.selectVersion(version)
                }, for: .touchUpInside)
                versionsStack.addArrangedSubview(row)
                versionRows.append(row)
            }
        }

        directLinkButton.setTitle("Copy Direct Link", for: .normal)
        directLinkButton.setTitleColor(R.Color.LabelPrimary, for: .normal)
        directLinkButton.titleLabel?.font = .systemFont(ofSize: sizeScaled(13), weight: .semibold)
        directLinkButton.backgroundColor = R.Color.BackgroundSecondary
        directLinkButton.layer.cornerRadius = R.Size.CornerRadiusSmall
        directLinkButton.layer.borderWidth = 1
        directLinkButton.layer.borderColor = R.Color.Border.cgColor
        directLinkButton.snp.makeConstraints { make in
            make.height.equalTo(38)
        }
        directLinkButton.addAction(UIAction { [weak self] _ in
            self?.copyDirectLink()
        }, for: .touchUpInside)
        directLinkButton.isHidden = group.versions.allSatisfy { $0.directDownloadURL == nil }
        contentStack.addArrangedSubview(directLinkButton)

        downloadButton.setTitleColor(.white, for: .normal)
        downloadButton.titleLabel?.font = .systemFont(ofSize: sizeScaled(15), weight: .bold)
        downloadButton.titleLabel?.lineBreakMode = .byTruncatingTail
        downloadButton.backgroundColor = R.Color.Red
        downloadButton.layer.cornerRadius = R.Size.CornerRadiusSmall
        downloadButton.snp.makeConstraints { make in
            make.height.equalTo(48)
        }
        downloadButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            guard let server = self.serversByID[self.selectedVersion.serverID] else {
                UIView.makeToast(message: "Source is no longer configured.")
                return
            }
            self.onDownload?(self.selectedVersion, server, self)
        }, for: .touchUpInside)
        updateDownloadButtonTitle()
        contentStack.addArrangedSubview(downloadButton)
    }

    private func copyDirectLink() {
        guard let url = selectedVersion.directDownloadURL else {
            UIView.makeToast(message: "No direct link is available for this version.")
            return
        }
        UIPasteboard.general.string = url.absoluteString
        UIView.makeToast(message: "Direct link copied.")
    }

    private func selectVersion(_ version: DiscoverRemoteGame) {
        selectedVersion = version
        for row in versionRows {
            row.isSelected = row.versionID == version.id
        }
        updateDownloadButtonTitle()
    }

    private func updateDownloadButtonTitle() {
        if let link = selectedVersion.directDownloadURL {
            directLinkButton.isHidden = false
            let title = (link.host?.lowercased().contains("archive.org") == true) ? "Copy Archive.org Direct Link" : "Copy Direct Link"
            directLinkButton.setTitle(title, for: .normal)
        } else {
            directLinkButton.isHidden = true
        }
        if isInLibrary {
            downloadButton.isEnabled = false
            downloadButton.setTitle("✓ In Library", for: .normal)
            downloadButton.setTitleColor(.systemGreen, for: .disabled)
            downloadButton.setTitleColor(.systemGreen, for: .normal)
            downloadButton.backgroundColor = R.Color.BackgroundSecondary
            downloadButton.layer.borderWidth = 1
            downloadButton.layer.borderColor = UIColor.systemGreen.withAlphaComponent(0.45).cgColor
            return
        }
        downloadButton.isEnabled = true
        downloadButton.setTitleColor(.white, for: .normal)
        downloadButton.backgroundColor = R.Color.Red
        downloadButton.layer.borderWidth = 0
        if group.isDuplicateGroup {
            let suffix = selectedVersion.versionTags.isEmpty ? "Selected Version" : selectedVersion.versionShortLabel
            downloadButton.setTitle("Download & Import \(suffix)", for: .normal)
        } else {
            downloadButton.setTitle("Download & Import", for: .normal)
        }
    }

    private func populate() {
        let coverSize = CGSize(width: 112, height: 140)
        let placeholder = UIImage.placeHolder(preferenceSize: coverSize)
        coverView.image = placeholder
        if let url = enrichment?.coverURL {
            coverView.kf.setImage(with: url,
                                  placeholder: placeholder,
                                  options: [
                                    .processor(DownsamplingImageProcessor(size: CGSize(width: 336, height: 420))),
                                    .transition(.fade(0.15)),
                                    .targetCache(DiscoverImageCache.shared)
                                  ])
        }
        loadScreenshots()
    }

    private func loadScreenshots() {
        let group = self.group
        Task { [weak self] in
            let urls = await DiscoverEnrichmentLoader.loadScreenshots(group: group)
            await MainActor.run { [weak self] in
                self?.applyScreenshots(urls)
            }
        }
    }

    private func applyScreenshots(_ urls: [URL]) {
        screenshotsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard !urls.isEmpty else {
            screenshotsSection.isHidden = true
            return
        }
        screenshotsSection.isHidden = false
        for url in urls {
            let card = UIView()
            card.backgroundColor = R.Color.BackgroundSecondary
            card.layer.cornerRadius = R.Size.CornerRadiusSmall
            card.layer.borderWidth = 1
            card.layer.borderColor = R.Color.Border.cgColor
            card.clipsToBounds = true
            card.snp.makeConstraints { make in
                make.width.equalTo(240)
                make.height.equalTo(160)
            }

            let imageView = UIImageView()
            imageView.contentMode = .scaleAspectFit
            imageView.backgroundColor = R.Color.BackgroundSecondary
            imageView.clipsToBounds = true
            card.addSubview(imageView)
            imageView.snp.makeConstraints { make in
                make.edges.equalToSuperview()
            }
            screenshotsStack.addArrangedSubview(card)

            imageView.kf.setImage(with: url,
                                  options: [
                                    .processor(DownsamplingImageProcessor(size: CGSize(width: 480, height: 320))),
                                    .transition(.fade(0.15)),
                                    .targetCache(DiscoverImageCache.shared)
                                  ]) { [weak self, weak card] result in
                guard case .failure = result else { return }
                DispatchQueue.main.async {
                    card?.removeFromSuperview()
                    if let self, self.screenshotsStack.arrangedSubviews.isEmpty {
                        self.screenshotsSection.isHidden = true
                    }
                }
            }
        }
    }

    private func makeInfoBox(title: String, value: String) -> UIView {
        let box = UIView()
        box.backgroundColor = R.Color.BackgroundSecondary
        box.layer.cornerRadius = R.Size.CornerRadiusTiny
        box.layer.borderWidth = 1
        box.layer.borderColor = R.Color.Border.cgColor

        let titleLabel = UILabel()
        titleLabel.text = title.uppercased()
        titleLabel.font = .systemFont(ofSize: 9, weight: .bold)
        titleLabel.textColor = R.Color.LabelTertiary
        box.addSubview(titleLabel)

        let valueLabel = UILabel()
        valueLabel.text = value
        valueLabel.font = .systemFont(ofSize: sizeScaled(12), weight: .semibold)
        valueLabel.textColor = R.Color.LabelPrimary
        valueLabel.numberOfLines = 2
        box.addSubview(valueLabel)

        titleLabel.snp.makeConstraints { make in
            make.top.leading.trailing.equalToSuperview().inset(9)
        }
        valueLabel.snp.makeConstraints { make in
            make.top.equalTo(titleLabel.snp.bottom).offset(3)
            make.leading.trailing.equalToSuperview().inset(9)
            make.bottom.equalToSuperview().inset(9)
        }
        return box
    }

    private func formattedSize(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "Unknown size" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

// MARK: - Version row

private final class DiscoverVersionRow: UIControl {
    let versionID: String
    private let radioView = UIView()
    private let radioDot = UIView()
    private let titleLabel = UILabel()
    private let detailLabel = UILabel()
    private let pathLabel = UILabel()

    init(version: DiscoverRemoteGame,
         isBestMatch: Bool,
         isOwned: Bool,
         fileExtension: String,
         fileSizeText: String) {
        versionID = version.id
        super.init(frame: .zero)
        layer.cornerRadius = 12
        layer.borderWidth = 1
        clipsToBounds = true
        isFocusable = true
        focusEffectStyle = .roundCorner

        let rowStack = UIStackView()
        rowStack.axis = .horizontal
        rowStack.alignment = .top
        rowStack.spacing = 9
        rowStack.isUserInteractionEnabled = false
        addSubview(rowStack)

        radioView.layer.cornerRadius = 9
        radioView.layer.borderWidth = 1.5
        radioView.isUserInteractionEnabled = false
        rowStack.addArrangedSubview(radioView)
        radioView.snp.makeConstraints { make in
            make.width.height.equalTo(18)
        }

        radioDot.backgroundColor = .white
        radioDot.layer.cornerRadius = 3
        radioDot.isUserInteractionEnabled = false
        radioView.addSubview(radioDot)
        radioDot.snp.makeConstraints { make in
            make.center.equalToSuperview()
            make.width.height.equalTo(6)
        }

        let infoStack = UIStackView()
        infoStack.axis = .vertical
        infoStack.alignment = .fill
        infoStack.spacing = 4
        infoStack.isUserInteractionEnabled = false
        rowStack.addArrangedSubview(infoStack)

        let topLine = UIStackView()
        topLine.axis = .horizontal
        topLine.alignment = .center
        topLine.spacing = 6
        infoStack.addArrangedSubview(topLine)

        titleLabel.text = version.versionTitle
        titleLabel.font = .systemFont(ofSize: sizeScaled(13), weight: .semibold)
        titleLabel.textColor = R.Color.LabelPrimary
        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        topLine.addArrangedSubview(titleLabel)

        if isOwned {
            let ownedLabel = DiscoverPaddedLabel()
            ownedLabel.text = "IN LIBRARY"
            ownedLabel.font = .systemFont(ofSize: 8, weight: .bold)
            ownedLabel.textColor = .systemGreen
            ownedLabel.backgroundColor = UIColor.systemGreen.withAlphaComponent(0.14)
            ownedLabel.layer.cornerRadius = 4
            ownedLabel.clipsToBounds = true
            ownedLabel.setContentHuggingPriority(.required, for: .horizontal)
            ownedLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
            topLine.addArrangedSubview(ownedLabel)
        } else if isBestMatch {
            let bestLabel = DiscoverPaddedLabel()
            bestLabel.text = "BEST MATCH"
            bestLabel.font = .systemFont(ofSize: 8, weight: .bold)
            bestLabel.textColor = R.Color.Red
            bestLabel.backgroundColor = R.Color.Red.withAlphaComponent(0.14)
            bestLabel.layer.cornerRadius = 4
            bestLabel.clipsToBounds = true
            bestLabel.setContentHuggingPriority(.required, for: .horizontal)
            bestLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
            topLine.addArrangedSubview(bestLabel)
        }

        let extText = fileExtension.isEmpty ? "ROM" : fileExtension.uppercased()
        detailLabel.text = "\(extText) · \(fileSizeText)"
        detailLabel.font = .systemFont(ofSize: sizeScaled(10.5), weight: .medium)
        detailLabel.textColor = R.Color.LabelSecondary
        detailLabel.numberOfLines = 1
        detailLabel.lineBreakMode = .byTruncatingTail
        infoStack.addArrangedSubview(detailLabel)

        pathLabel.text = version.relativePath
        pathLabel.font = .systemFont(ofSize: sizeScaled(9.5))
        pathLabel.textColor = R.Color.LabelTertiary
        pathLabel.numberOfLines = 2
        pathLabel.lineBreakMode = .byTruncatingMiddle
        infoStack.addArrangedSubview(pathLabel)

        rowStack.snp.makeConstraints { make in
            make.leading.equalToSuperview().offset(10)
            make.trailing.equalToSuperview().offset(-10)
            make.top.equalToSuperview().offset(9)
            make.bottom.equalToSuperview().offset(-9)
        }
        updateAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isSelected: Bool {
        didSet { updateAppearance() }
    }

    private func updateAppearance() {
        backgroundColor = isSelected ? R.Color.Red.withAlphaComponent(0.10) : R.Color.BackgroundSecondary
        layer.borderColor = (isSelected ? R.Color.Red : R.Color.Border).cgColor
        radioView.backgroundColor = isSelected ? R.Color.Red : .clear
        radioView.layer.borderColor = (isSelected ? R.Color.Red : R.Color.LabelSecondary).cgColor
        radioDot.isHidden = !isSelected
        accessibilityLabel = [titleLabel.text, detailLabel.text].compactMap { $0 }.joined(separator: ", ")
        var traits: UIAccessibilityTraits = .button
        if isSelected { traits.insert(.selected) }
        accessibilityTraits = traits
    }
}

private final class DiscoverPaddedLabel: UILabel {
    private let insets = UIEdgeInsets(top: 2, left: 5, bottom: 2, right: 5)

    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.inset(by: insets))
    }

    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: size.width + insets.left + insets.right,
                      height: size.height + insets.top + insets.bottom)
    }
}
