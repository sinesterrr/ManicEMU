//
//  DiscoverGameCell.swift
//  ManicEmu
//
//  Personal fork: Discover grid cell. Shows one title with grouped duplicate versions.
//  SPDX-License-Identifier: AGPL-3.0-or-later
//

import UIKit
import Kingfisher

final class DiscoverGameCell: UICollectionViewCell {
    static let reuseIdentifier = "DiscoverGameCell"

    private let coverView = UIImageView()
    private let ownedBadge = UIImageView()
    private let topBadges = UIStackView()
    private let badgeView = UIStackView()
    private let badgeIcon = UIImageView()
    private let badgeLabel = UILabel()
    private let versionBadgeView = UIStackView()
    private let versionBadgeIcon = UIImageView()
    private let versionBadgeLabel = UILabel()
    private let titleLabel = UILabel()
    private let metaRow = UIStackView()
    private let platformContainer = UIView()
    private let platformLabel = UILabel()
    private let metaLabel = UILabel()

    private(set) var representedGroupID: String?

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

        ownedBadge.image = UIImage(systemName: "checkmark.circle.fill",
                                   withConfiguration: UIImage.SymbolConfiguration(pointSize: 21, weight: .bold))
        ownedBadge.tintColor = .systemGreen
        ownedBadge.contentMode = .scaleAspectFit
        ownedBadge.layer.shadowColor = UIColor.black.cgColor
        ownedBadge.layer.shadowOpacity = 0.55
        ownedBadge.layer.shadowRadius = 3
        ownedBadge.layer.shadowOffset = CGSize(width: 0, height: 1)
        ownedBadge.isHidden = true
        ownedBadge.isUserInteractionEnabled = false
        contentView.addSubview(ownedBadge)

        topBadges.axis = .horizontal
        topBadges.alignment = .fill
        topBadges.spacing = 4
        topBadges.isUserInteractionEnabled = false
        contentView.addSubview(topBadges)

        configureBadgeStack(badgeView)
        badgeIcon.image = UIImage(systemName: "icloud",
                                  withConfiguration: UIImage.SymbolConfiguration(pointSize: 9, weight: .semibold))
        badgeIcon.tintColor = .white
        badgeIcon.contentMode = .scaleAspectFit
        badgeIcon.snp.makeConstraints { make in
            make.size.equalTo(CGSize(width: 10, height: 10))
        }
        badgeView.addArrangedSubview(badgeIcon)

        badgeLabel.font = .systemFont(ofSize: 8.5, weight: .bold)
        badgeLabel.textColor = .white
        badgeLabel.lineBreakMode = .byTruncatingTail
        badgeLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        badgeView.addArrangedSubview(badgeLabel)
        badgeView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        topBadges.addArrangedSubview(badgeView)

        configureBadgeStack(versionBadgeView)
        versionBadgeIcon.image = UIImage(systemName: "square.stack.3d.up.fill",
                                         withConfiguration: UIImage.SymbolConfiguration(pointSize: 8, weight: .semibold))
            ?? UIImage(systemName: "square.on.square",
                       withConfiguration: UIImage.SymbolConfiguration(pointSize: 8, weight: .semibold))
        versionBadgeIcon.tintColor = .white
        versionBadgeIcon.contentMode = .scaleAspectFit
        versionBadgeIcon.snp.makeConstraints { make in
            make.size.equalTo(CGSize(width: 10, height: 10))
        }
        versionBadgeView.addArrangedSubview(versionBadgeIcon)

        versionBadgeLabel.font = .systemFont(ofSize: 8.5, weight: .bold)
        versionBadgeLabel.textColor = .white
        versionBadgeLabel.lineBreakMode = .byTruncatingTail
        versionBadgeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        versionBadgeView.addArrangedSubview(versionBadgeLabel)
        versionBadgeView.setContentCompressionResistancePriority(.required, for: .horizontal)
        versionBadgeView.isHidden = true
        topBadges.addArrangedSubview(versionBadgeView)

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
        topBadges.snp.makeConstraints { make in
            make.top.equalToSuperview().offset(7)
            make.leading.equalToSuperview().offset(7)
            make.trailing.lessThanOrEqualToSuperview().offset(-7)
            make.height.equalTo(21)
        }
        ownedBadge.snp.makeConstraints { make in
            make.trailing.equalToSuperview().offset(-6)
            make.bottom.equalTo(coverView.snp.bottom).offset(-6)
            make.size.equalTo(CGSize(width: 24, height: 24))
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

    private func configureBadgeStack(_ stack: UIStackView) {
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 4
        stack.isLayoutMarginsRelativeArrangement = true
        stack.layoutMargins = UIEdgeInsets(top: 0, left: 6, bottom: 0, right: 7)
        stack.backgroundColor = UIColor.black.withAlphaComponent(0.62)
        stack.layer.cornerRadius = 10.5
        stack.layer.borderWidth = 1
        stack.layer.borderColor = UIColor.white.withAlphaComponent(0.16).cgColor
        stack.clipsToBounds = true
        stack.isUserInteractionEnabled = false
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        coverView.kf.cancelDownloadTask()
        coverView.image = nil
        representedGroupID = nil
        titleLabel.text = nil
        metaLabel.text = nil
        platformLabel.text = nil
        badgeLabel.text = nil
        versionBadgeLabel.text = nil
        versionBadgeView.isHidden = true
        ownedBadge.isHidden = true
        onFocusConfirm = nil
    }

    func configure(group: DiscoverGameGroup, enrichment: DiscoverEnrichment?, coverSize: CGSize, isOwned: Bool) {
        representedGroupID = group.id
        titleLabel.text = group.title
        badgeLabel.text = group.serverSummary
        versionBadgeLabel.text = "\(group.versionCount) versions"
        versionBadgeView.isHidden = !group.isDuplicateGroup
        ownedBadge.isHidden = !isOwned
        accessibilityLabel = isOwned ? "\(group.title), in library" : group.title

        let platform = (enrichment?.metadata?.platform.isEmpty == false) ? enrichment!.metadata!.platform : group.platformName
        platformLabel.text = platform.isEmpty ? "ROM" : platform.uppercased()

        var metaParts: [String] = []
        if let year = enrichment?.metadata?.year {
            metaParts.append(String(year))
        }
        if let genre = enrichment?.metadata?.genre, !genre.isEmpty {
            metaParts.append(genre)
        }
        if metaParts.isEmpty {
            metaParts.append(group.isDuplicateGroup ? "\(group.versionCount) versions" : group.fileExtension.uppercased())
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
