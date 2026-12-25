//
//  DiscoverDetailViewController.swift
//  ManicEmu
//
//  Personal fork: Discover game detail / download sheet.
//  SPDX-License-Identifier: AGPL-3.0-or-later
//

import UIKit
import Kingfisher

final class DiscoverDetailViewController: BaseViewController {
    private let game: DiscoverRemoteGame
    private let server: DiscoverServer
    private let enrichment: DiscoverEnrichment?
    var onDownload: ((DiscoverRemoteGame, DiscoverDetailViewController) -> Void)?

    private let scrollView = UIScrollView()
    private let contentStack = UIStackView()
    private let coverView = UIImageView()
    private let closeButton = UIButton(type: .system)

    init(game: DiscoverRemoteGame, server: DiscoverServer, enrichment: DiscoverEnrichment?) {
        self.game = game
        self.server = server
        self.enrichment = enrichment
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
        titleLabel.text = game.title
        titleLabel.font = .systemFont(ofSize: sizeScaled(22), weight: .bold)
        titleLabel.textColor = R.Color.LabelPrimary
        titleLabel.numberOfLines = 3
        infoStack.addArrangedSubview(titleLabel)

        let metadata = enrichment?.metadata
        let platformText = {
            let base = (metadata?.platform.isEmpty == false) ? metadata!.platform : game.platformName
            return base.isEmpty ? "ROM" : base
        }()
        let platformLine = UILabel()
        platformLine.text = "\(platformText) · \(game.fileExtension.uppercased())"
        platformLine.font = .systemFont(ofSize: sizeScaled(12), weight: .semibold)
        platformLine.textColor = R.Color.LabelSecondary
        platformLine.numberOfLines = 1
        infoStack.addArrangedSubview(platformLine)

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

        let serverLine = UILabel()
        serverLine.text = server.name
        serverLine.font = .systemFont(ofSize: sizeScaled(11), weight: .semibold)
        serverLine.textColor = R.Color.LabelSecondary
        serverLine.numberOfLines = 1
        infoStack.addArrangedSubview(serverLine)

        let pathLine = UILabel()
        pathLine.text = game.relativePath
        pathLine.font = .systemFont(ofSize: sizeScaled(10))
        pathLine.textColor = R.Color.LabelSecondary
        pathLine.numberOfLines = 2
        pathLine.lineBreakMode = .byTruncatingMiddle
        infoStack.addArrangedSubview(pathLine)

        let overviewTitle = UILabel()
        overviewTitle.text = "About"
        overviewTitle.font = .systemFont(ofSize: sizeScaled(13), weight: .bold)
        overviewTitle.textColor = R.Color.LabelPrimary
        contentStack.addArrangedSubview(overviewTitle)

        let overviewLabel = UILabel()
        let overview = (metadata?.overview.isEmpty == false)
            ? metadata!.overview
            : "\(game.fileName)\n\(formattedSize(game.fileSize))"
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

        let downloadButton = UIButton(type: .system)
        downloadButton.setTitle("Download & Import", for: .normal)
        downloadButton.setTitleColor(.white, for: .normal)
        downloadButton.titleLabel?.font = .systemFont(ofSize: sizeScaled(15), weight: .bold)
        downloadButton.backgroundColor = R.Color.Red
        downloadButton.layer.cornerRadius = R.Size.CornerRadiusSmall
        downloadButton.snp.makeConstraints { make in
            make.height.equalTo(48)
        }
        downloadButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.onDownload?(self.game, self)
        }, for: .touchUpInside)
        contentStack.addArrangedSubview(downloadButton)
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
                                    .transition(.fade(0.15))
                                  ])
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
        valueLabel.lineBreakMode = .byTruncatingTail
        valueLabel.numberOfLines = 1
        box.addSubview(valueLabel)

        titleLabel.snp.makeConstraints { make in
            make.top.leading.equalToSuperview().inset(9)
            make.trailing.equalToSuperview().inset(9)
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
