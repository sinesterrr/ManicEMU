//
//  HomeTabBar.swift
//  ManicEmu
//
//  Created by Aoshuang Lee on 2024/12/26.
//  Copyright © 2024 Manic EMU. All rights reserved.
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import UIKit

///主页面的tabbar
class HomeTabBar: BaseView {
    enum Orientation {
        case landscape
        case portrait
    }
    
    /// 实现一个视图 拥有点击和非点击状态
    private class BarView: BaseView {
        var isSelected: Bool {
            willSet {
                if newValue != self.isSelected {
                    self.updateViews(isSelected: newValue)
                }
            }
        }
        
        /// 计算BarView的宽度
        var contentWidth: CGFloat {
            self.titleLabel.intrinsicContentSize.width +
            (isSelected ? R.Size.IconSizeSmall.width + R.Size.ContentSpaceTiny : 0)
        }
        
        private let symbolView = ASIconView()
        private let titleLabel = ASLabelView()
        private let normalSymbol: ASIcon
        private let selectedSymbol: ASIcon
        private var orientation: Orientation = .landscape
        
        init(frame: CGRect, isSelected: Bool = false, normalSymbol: ASIcon, selectedSymbol: ASIcon, title: String) {
            self.isSelected = isSelected
            self.normalSymbol = normalSymbol
            self.selectedSymbol = selectedSymbol
            super.init(frame: .zero)
            
            symbolView.icon = isSelected ? selectedSymbol : normalSymbol
            
            titleLabel.text = ASText(attributes: ASText.Attributes(text: title,
                                                                   color: R.Color.LabelPrimary.forceStyle(.dark),
                                                                   font: R.Font.Subheadline(emphasis: true)))
            titleLabel.alpha = isSelected ? 1 : 0
            
            enablePressEffect = true
            focusEffectStyle = .none
            
            let contentView = UIView()
            contentView.addSubviews([symbolView, titleLabel])
            symbolView.snp.makeConstraints { makeSymbolViewConstraints(make: $0, isSelected: isSelected) }
            titleLabel.snp.makeConstraints { make in
                make.trailing.centerY.equalToSuperview()
            }
            addSubview(contentView)
            contentView.snp.makeConstraints { make in
                make.center.equalToSuperview()
            }
        }
        
        @MainActor required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        /// Portrait hides the title. Landscape keeps the selected title visible.
        func apply(orientation: Orientation) {
            self.orientation = orientation
            titleLabel.isHidden = orientation == .portrait
            if orientation == .landscape, isSelected {
                UIView.normalAnimate { [weak self] in
                    self?.titleLabel.alpha = 1
                }
            } else {
                titleLabel.alpha = 0
            }
            titleLabel.snp.remakeConstraints { make in
                if orientation == .portrait {
                    make.center.equalToSuperview()
                    make.size.equalTo(CGSize.zero)
                } else {
                    make.trailing.centerY.equalToSuperview()
                }
            }
            symbolView.snp.remakeConstraints { makeSymbolViewConstraints(make: $0, isSelected: isSelected) }
        }
        
        private func updateViews(isSelected: Bool) {
            if orientation == .landscape, isSelected {
                UIView.normalAnimate { [weak self] in
                    self?.titleLabel.alpha = 1
                }
            } else {
                titleLabel.alpha = 0
            }
            symbolView.snp.remakeConstraints { makeSymbolViewConstraints(make: $0, isSelected: isSelected) }
            symbolView.icon = isSelected ? selectedSymbol : normalSymbol
            
            UIView.springAnimate { [weak self] in
                self?.layoutIfNeeded()
            }
        }
        
        private func makeSymbolViewConstraints(make: ConstraintMaker, isSelected: Bool) {
            make.size.equalTo(R.Size.IconSizeMedium)
            if orientation == .portrait {
                make.edges.equalToSuperview()
                return
            }
            make.leading.centerY.equalToSuperview()
            if isSelected {
                make.trailing.equalTo(titleLabel.snp.leading).offset(-R.Size.ContentSpaceTiny)
            } else {
                make.trailing.equalToSuperview()
            }
        }
    }
    
    enum BarSelection: Int, CaseIterable {
        case games = 0, discover, imports, settings
        
        func next() -> BarSelection {
            switch self {
            case .games:
                return .discover
            case .discover:
                return .imports
            case .imports:
                return .settings
            case .settings:
                return .games
            }
        }
        
        func previous() -> BarSelection {
            switch self {
            case .games:
                return .settings
            case .discover:
                return .games
            case .imports:
                return .discover
            case .settings:
                return .imports
            }
        }
    }
    
    private let gamesBar = BarView(frame: .zero,
                                   isSelected: true,
                                   normalSymbol: .symbolImage(R.image.games_iconSymbols(),
                                                              weight: .bold,
                                                              colors: [R.Color.LabelPrimary]),
                                   selectedSymbol: .symbolImage(R.image.gamesFill_iconSymbols(),
                                                                weight: .bold,
                                                                colors: [R.Color.LabelPrimary.forceStyle(.dark)]),
                                   title: R.string.localizable.tabbarTitleGames())
    private let discoverBar = BarView(frame: .zero,
                                      isSelected: false,
                                      normalSymbol: .symbol(.safari,
                                                            weight: .bold,
                                                            colors: [R.Color.LabelPrimary]),
                                      selectedSymbol: .symbol(.safariFill,
                                                              weight: .bold,
                                                              colors: [R.Color.LabelPrimary.forceStyle(.dark)]),
                                      title: "Discover")
    private let importBar = BarView(frame: .zero,
                                    isSelected: false,
                                    normalSymbol: .symbolImage(R.image.import_iconSymbols(),
                                                               weight: .bold,
                                                               colors: [R.Color.LabelPrimary]),
                                    selectedSymbol: .symbolImage(R.image.importFill_iconSymbols(),
                                                                 weight: .bold,
                                                                 colors: [R.Color.LabelPrimary.forceStyle(.dark)]),
                                    title: R.string.localizable.tabbarTitleImport())
    private let settingsBar = BarView(frame: .zero,
                                      isSelected: false,
                                      normalSymbol: .symbolImage(R.image.settings_iconSymbols(),
                                                                 weight: .bold,
                                                                 colors: [R.Color.LabelPrimary]),
                                      selectedSymbol: .symbolImage(R.image.settingFill_iconSymbols(),
                                                                   weight: .bold,
                                                                   colors: [R.Color.LabelPrimary.forceStyle(.dark)]),
                                      title: R.string.localizable.tabbarTitleSettings())
    private var indicatorView: UIView = {
        let view = UIView()
        let animView = AnimatedGradientView(notifiedUpadate: true)
        view.addSubview(animView)
        animView.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }
        view.layerCornerRadius = R.Size.ItemHeightTiny/2
        return view
    }()
    
    
    /// Called when the selected tab changes.
    var selectionChange: ((BarSelection) -> Void)?

    private weak var focusedBar: BarView?
    private weak var lastFocusedBar: BarView?
    
    private var storedSelection: BarSelection = .games
    
    /// Selected tab. Assigning the same value still notifies `selectionChange`.
    var currentSelection: BarSelection {
        get { storedSelection }
        set { applySelection(newValue) }
    }
    
    /// Rebuilt from the current selection, so assigning the same or opposite value stays consistent.
    var orientation: Orientation {
        didSet {
            guard oldValue != orientation else { return }
            applyOrientation()
        }
    }
    
    /// False after a portrait rebuild, so the next landscape pass installs fresh constraints.
    private var usesLandscapeConstraints = false
    
    init(orientation: Orientation = .landscape) {
        self.orientation = orientation
        super.init(frame: .zero)
        self.backgroundColor = .clear
        self.layer.cornerRadius = R.Size.HomeTabBarSize.height/2
        if #available(iOS 26.0, tvOS 26.0, *) {
            self.makeGlass()
        } else {
            self.layer.borderWidth = 1
            self.layer.borderColor = R.Color.Border.cgColor
            self.makeBlur(blurColor: R.Color.BackgroundSecondary, cornerRadius: R.Size.HomeTabBarSize.height/2)
        }
        
        enablePressEffect = true
        isFocusable = true
        gamesBar.setPressEffectListener { [weak self] state in
            guard let self, FocusSystem.shared.currentFocusedView == nil else { return }
            self.focusEffect = state == .lift
        }
        discoverBar.setPressEffectListener { [weak self] state in
            guard let self, FocusSystem.shared.currentFocusedView == nil else { return }
            self.focusEffect = state == .lift
        }
        importBar.setPressEffectListener { [weak self] state in
            guard let self, FocusSystem.shared.currentFocusedView == nil else { return }
            self.focusEffect = state == .lift
        }
        settingsBar.setPressEffectListener { [weak self] state in
            guard let self, FocusSystem.shared.currentFocusedView == nil else { return }
            self.focusEffect = state == .lift
        }
        
        addSubviews([indicatorView, gamesBar, discoverBar, importBar, settingsBar])
        if orientation == .portrait {
            allBars.forEach { $0.apply(orientation: .portrait) }
        }
        updateViewsConstraints(isInit: true)
        gamesBar.addTapGesture { [weak self] gesture in
            self?.currentSelection = .games
        }
        discoverBar.addTapGesture { [weak self] gesture in
            self?.currentSelection = .discover
        }
        importBar.addTapGesture { [weak self] gesture in
            self?.currentSelection = .imports
        }
        settingsBar.addTapGesture { [weak self] gesture in
            self?.currentSelection = .settings
        }
        gamesBar.onFocusConfirm = { [weak self] in
            self?.currentSelection = .games
            return true
        }
        discoverBar.onFocusConfirm = { [weak self] in
            self?.currentSelection = .discover
            return true
        }
        importBar.onFocusConfirm = { [weak self] in
            self?.currentSelection = .imports
            return true
        }
        settingsBar.onFocusConfirm = { [weak self] in
            self?.currentSelection = .settings
            return true
        }
        let onFocusChange: (Bool)->Void = { [weak self] focused in
            if focused {
                self?.indicatorView.layerBorderColor = R.Color.FocusColor.forceStyle(UIDevice.isDarkMode ? .light : .dark)
                self?.indicatorView.layerBorderWidth = sizeScaled(3)
            } else {
                self?.indicatorView.layerBorderColor = .clear
                self?.indicatorView.layerBorderWidth = 0
            }
        }
        allBars.forEach { $0.onFocusChange = onFocusChange }
        #if os(tvOS)
        // The system focus engine moves between the bars themselves; the bar is not a focus level there.
        allBars.forEach { $0.isFocusable = true }
        importBar.isHidden = hidesImportTab
        if hidesImportTab {
            importBar.isFocusable = false
            importBar.isUserInteractionEnabled = false
        }
        #endif
    }
    
    /// Transfer mode has no Import page, so that selection is ignored.
    private func applySelection(_ newValue: BarSelection) {
        if newValue == .imports && hidesImportTab {
            return
        }
        if newValue != storedSelection {
            barView(for: storedSelection).isSelected = false
            barView(for: newValue).isSelected = true
            storedSelection = newValue
            updateViewsConstraints()
            UIView.springAnimate { [weak self] in
                self?.layoutIfNeeded()
            }
            UIDevice.generateHaptic()
        }
        selectionChange?(storedSelection)
    }
    
    /// Transfer mode on Apple TV mirrors the iPhone library, so Import does not exist there.
    static var allowsImport: Bool {
        #if os(tvOS)
        return TVStorage.shared.currentMode?.isTransfer != true
        #else
        return true
        #endif
    }
    
    private var hidesImportTab: Bool { !Self.allowsImport }
    
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            if #available(iOS 26.0, tvOS 26.0, *) { } else {
                self.layer.borderWidth = 1
                self.layer.borderColor = R.Color.Border.cgColor
            }
        }
    }
    
    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    
    override func layoutSubviews() {
        super.layoutSubviews()
    }
    
    private var allBars: [BarView] { [gamesBar, discoverBar, importBar, settingsBar] }

    private var visibleBars: [BarView] {
        allBars.filter { bar in
            if bar === importBar { return !hidesImportTab }
            return true
        }
    }

    private func applyOrientation() {
        allBars.forEach { $0.apply(orientation: orientation) }
        updateViewsConstraints()
        UIView.springAnimate { [weak self] in
            self?.layoutIfNeeded()
        }
    }
    
    private func updateViewsConstraints(isInit: Bool = false) {
        importBar.isHidden = hidesImportTab
        if orientation == .portrait {
            usesLandscapeConstraints = false
            updatePortraitConstraints()
        } else {
            usesLandscapeConstraints = true
            updateLandscapeConstraints()
        }
    }
    
    private func updatePortraitConstraints() {
        let bars = visibleBars
        let spacing = R.Size.ContentSpaceSmall
        for (index, bar) in bars.enumerated() {
            bar.snp.remakeConstraints { make in
                make.leading.equalToSuperview().offset(spacing)
                make.trailing.equalToSuperview().offset(-spacing)
                if index == 0 {
                    make.top.equalToSuperview().offset(spacing)
                } else {
                    make.top.equalTo(bars[index - 1].snp.bottom).offset(spacing)
                    make.height.equalTo(bars[0])
                }
                if index == bars.count - 1 {
                    make.bottom.equalToSuperview().offset(-spacing)
                }
            }
        }
        indicatorView.layerCornerRadius = R.Size.ItemHeightTiny / 2
        indicatorView.snp.remakeConstraints { make in
            guard let selected = bars.first(where: \.isSelected) else { return }
            make.center.equalTo(selected)
            make.width.height.equalTo(R.Size.ItemHeightTiny)
        }
    }
    
    private func updateLandscapeConstraints() {
        let bars = visibleBars
        guard !bars.isEmpty else { return }
        let totalWidth = R.Size.HomeTabBarSize.width
        let inset = R.Size.ContentSpaceExtraSmall
        let gap = R.Size.ContentSpaceTiny
        let usableWidth = totalWidth - inset * 2 - gap * CGFloat(max(0, bars.count - 1))
        let selected = bars.first(where: \.isSelected) ?? gamesBar
        let selectedWidth = min(usableWidth * 0.42,
                                max(usableWidth * 0.28, selected.contentWidth + R.Size.ContentSpaceMedium))
        let otherWidth = bars.count > 1 ? max(0, (usableWidth - selectedWidth) / CGFloat(bars.count - 1)) : selectedWidth
        for (index, bar) in bars.enumerated() {
            bar.snp.remakeConstraints { make in
                if index == 0 {
                    make.leading.equalToSuperview().offset(inset)
                } else {
                    make.leading.equalTo(bars[index - 1].snp.trailing).offset(gap)
                }
                make.top.bottom.equalToSuperview()
                make.width.equalTo(bar.isSelected ? selectedWidth : otherWidth)
            }
        }
        indicatorView.layerCornerRadius = R.Size.ItemHeightTiny / 2
        indicatorView.snp.remakeConstraints { make in
            make.centerY.equalToSuperview()
            make.height.equalTo(R.Size.ItemHeightTiny)
            make.centerX.equalTo(selected)
            make.width.equalTo(selected)
        }
    }
    
    func nextSelection() {
        switch currentSelection {
        case .games:
            currentSelection = .discover
        case .discover:
            currentSelection = hidesImportTab ? .settings : .imports
        case .imports:
            currentSelection = .settings
        case .settings:
            currentSelection = .games
        }
    }
    
    func previousSelection() {
        switch currentSelection {
        case .games:
            currentSelection = .settings
        case .discover:
            currentSelection = .games
        case .imports:
            currentSelection = .discover
        case .settings:
            currentSelection = hidesImportTab ? .discover : .imports
        }
    }
}

// MARK: - FocusContainer

extension HomeTabBar: FocusContainer {
    var isolatesFocusNavigation: Bool { true }

    var canEnterFocus: Bool {
        window != nil && !isHidden && alpha > 0.01
    }

    func enterFocus(from direction: FocusDirection?, preferred: UIView?) -> UIView? {
        _ = preferred
        // Content may only enter the tab bar by heading down. Left/right/up stay on the page.
        if let direction, direction != .down { return nil }
        let bar = barView(for: currentSelection)
        guard bar.fk_canFocus else { return nil }
        applyBarFocus(bar)
        return bar
    }

    func navigateFocus(_ direction: FocusDirection, current: UIView?) -> FocusContainerResult {
        switch direction {
        case .up, .down:
            return .exit
        case .left, .right:
            let origin = (current as? BarView) ?? focusedBar ?? barView(for: currentSelection)
            guard let next = adjacentBar(from: origin, direction: direction) else {
                return .handled(origin)
            }
            applyBarFocus(next)
            return .handled(next)
        }
    }

    var currentFocusedDescendant: UIView? { focusedBar }

    var lastFocusedDescendant: UIView? { lastFocusedBar }

    func resignFocus() {
        focusedBar = nil
    }

    func performPrimaryActionOnFocused() -> Bool {
        focusedBar?.fk_performPrimaryAction() ?? false
    }

    func focusEntryFrame(from direction: FocusDirection) -> CGRect? {
        FocusEngine.frameInWindow(of: barView(for: currentSelection))
    }
}

extension HomeTabBar {
    private var orderedBars: [BarView] {
        hidesImportTab ? [gamesBar, discoverBar, settingsBar] : [gamesBar, discoverBar, importBar, settingsBar]
    }

    private func barView(for selection: BarSelection) -> BarView {
        switch selection {
        case .games: return gamesBar
        case .discover: return discoverBar
        case .imports: return importBar
        case .settings: return settingsBar
        }
    }

    private func selection(for bar: BarView) -> BarSelection? {
        if bar === gamesBar { return .games }
        if bar === discoverBar { return .discover }
        if bar === importBar { return .imports }
        if bar === settingsBar { return .settings }
        return nil
    }

    private func adjacentBar(from current: BarView, direction: FocusDirection) -> BarView? {
        let bars = orderedBars
        guard let index = bars.firstIndex(where: { $0 === current }) else { return bars.first }
        var delta = direction == .right ? 1 : -1
        if Locale.isRTLLanguage {
            delta = -delta
        }
        let next = (index + delta + bars.count) % bars.count
        return bars[next]
    }

    private func applyBarFocus(_ bar: BarView) {
        if let focusedBar, focusedBar !== bar {
            focusedBar.fk_applyFocus(false)
        }
        bar.fk_applyFocus(true)
        focusedBar = bar
        lastFocusedBar = bar
        if let selection = selection(for: bar), currentSelection != selection {
            currentSelection = selection
        }
    }
}
