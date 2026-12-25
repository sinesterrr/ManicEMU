//
//  DiscoverGameCell.swift
//  ManicEmu
//
//  Personal fork: Discover grid cell.
//  SPDX-License-Identifier: AGPL-3.0-or-later
//

import UIKit
import Kingfisher

final class DiscoverGameCell: UICollectionViewCell {
    static let reuseIdentifier = "DiscoverGameCell"

    private let coverView = UIImageView()
    private let badgeView = UIView()
    private let badgeIcon = UIImageView()
    private let badgeLabel = UILabel()
    private let titleLabel = UILabel()
    private let metaRow = UIStackView()
    private let platformContainer = UIView()
    private let platformLabel = UILabel()
    private let metaLabel = UILabel()

    private(set) var representedGameID: String?

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupViews()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupViews() {
        coverView.contentMode = .scaleAspectFill
        coverView.clipsToBounds = true
        coverView.backgroundColor = R.Color.BackgroundSecondary
        coverView.layer.cornerRadius = R.Size.CornerRadiusMedium
        coverView.layer.borderWidth = 1
        coverView.layer.borderColor = R.Color.Border.cgColor
        contentView.addSubview(coverView)

        badgeView.backgroundColor = UIColor.black.withAlphaComponent(0.58)
        badgeView.layer.cornerRadius = 10.5
        badgeView.layer.borderWidth = 1
        badgeView.layer.borderColor = UIColor.white.withAlphaComponent(0.16).cgColor
        badgeView.isUserInteractionEnabled = false
        contentView.addSubview(badgeView)

        badgeIcon.image = UIImage(systemName: "icloud", withConfiguration: UIImage.SymbolConfiguration(pointSize: 9, weight: .semibold))
        badgeIcon.tintColor = .white
        badgeIcon.contentMode = .scaleAspectFit
        badgeView.addSubview(badgeIcon)

        badgeLabel.font = .systemFont(ofSize: 9, weight: .bold)
        badgeLabel.textColor = .white
        badgeLabel.lineBreakMode = .byTruncatingTail
        badgeLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        badgeView.addSubview(badgeLabel)

        titleLabel.font = .systemFont(ofSize: sizeScaled(13), weight: .semibold)
        titleLabel.textColor = R.Color.LabelPrimary
        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        contentView.addSubview(titleLabel)

        metaRow.axis = .horizontal
        metaRow.alignment = .center
        metaRow.spacing = 5
        metaRow.distribution = .fill
        contentView.addSubview(metaRow)

        platformContainer.backgroundColor = R.Color.BackgroundTertiary
        platformContainer.layer.cornerRadius = 5
        platformContainer.setContentHuggingPriority(.required, for: .horizontal)
        platformContainer.setContentCompressionResistancePriority(.required, for: .horizontal)
        metaRow.addArrangedSubview(platformContainer)

        platformLabel.font = .systemFont(ofSize: 9, weight: .bold)
        platformLabel.textColor = R.Color.LabelSecondary
        platformLabel.textAlignment = .center
        platformLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        platformContainer.addSubview(platformLabel)

        metaLabel.font = .systemFont(ofSize: sizeScaled(10.5), weight: .medium)
        metaLabel.textColor = R.Color.LabelSecondary
        metaLabel.lineBreakMode = .byTruncatingTail
        metaLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        metaRow.addArrangedSubview(metaLabel)

        coverView.snp.makeConstraints { make in
            make.top.leading.trailing.equalToSuperview()
            make.height.equalTo(coverView.snp.width).multipliedBy(1.25)
        }
        badgeView.snp.makeConstraints { make in
            make.top.equalToSuperview().offset(7)
            make.leading.equalToSuperview().offset(7)
            make.height.equalTo(21)
            make.trailing.lessThanOrEqualToSuperview().offset(-7)
        }
        badgeIcon.snp.makeConstraints { make in
            make.leading.equalToSuperview().offset(6)
            make.centerY.equalToSuperview()
            make.size.equalTo(CGSize(width: 10, height: 10))
        }
        badgeLabel.snp.makeConstraints { make in
            make.leading.equalTo(badgeIcon.snp.trailing).offset(4)
            make.trailing.equalToSuperview().offset(-7)
            make.centerY.equalToSuperview()
        }
        titleLabel.snp.makeConstraints { make in
            make.top.equalTo(coverView.snp.bottom).offset(7)
            make.leading.trailing.equalToSuperview().inset(1)
            make.height.equalTo(sizeScaled(32))
        }
        platformLabel.snp.makeConstraints { make in
            make.leading.trailing.equalToSuperview().inset(5)
            make.top.bottom.equalToSuperview()
            make.height.equalTo(18)
        }
        metaRow.snp.makeConstraints { make in
            make.top.equalTo(titleLabel.snp.bottom).offset(4)
            make.leading.trailing.equalToSuperview().inset(1)
            make.height.equalTo(18)
            make.bottom.lessThanOrEqualToSuperview()
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        coverView.kf.cancelDownloadTask()
        coverView.image = nil
        representedGameID = nil
        titleLabel.text = nil
        metaLabel.text = nil
        platformLabel.text = nil
        badgeLabel.text = nil
        onFocusConfirm = nil
    }

    func configure(game: DiscoverRemoteGame, enrichment: DiscoverEnrichment?, coverSize: CGSize) {
        representedGameID = game.id
        titleLabel.text = game.title
        badgeLabel.text = game.serverName

        let platform = (enrichment?.metadata?.platform.isEmpty == false) ? enrichment!.metadata!.platform : game.platformName
        platformLabel.text = platform.isEmpty ? "ROM" : platform.uppercased()

        var metaParts: [String] = []
        if let year = enrichment?.metadata?.year {
            metaParts.append(String(year))
        }
        if let genre = enrichment?.metadata?.genre, !genre.isEmpty {
            metaParts.append(genre)
        }
        if metaParts.isEmpty {
            metaParts.append(game.fileExtension.uppercased())
        }
        metaLabel.text = metaParts.joined(separator: " · ")

        coverView.kf.cancelDownloadTask()
        let placeholder = UIImage.placeHolder(preferenceSize: coverSize)
        coverView.image = placeholder
        if let url = enrichment?.coverURL {
            let pixelSize = CGSize(width: max(240, coverSize.width * 2.2), height: max(300, coverSize.height * 2.2))
            coverView.kf.setImage(with: url,
                                  placeholder: placeholder,
                                  options: [
                                    .processor(DownsamplingImageProcessor(size: pixelSize)),
                                    .transition(.fade(0.15))
                                  ])
        }
    }
}
