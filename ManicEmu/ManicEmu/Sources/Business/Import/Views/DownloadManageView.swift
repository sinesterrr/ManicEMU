//
//  DownloadManageView.swift
//  ManicEmu
//
//  Created by Daiuno on 2025/4/29.
//  Copyright © 2025 Manic EMU. All rights reserved.
//
//  SPDX-License-Identifier: AGPL-3.0-or-later

import UIKit
import Tiercel

class DownloadManageView: BaseView {

    private enum Row {
        case tiercel(DownloadTask)
        case archive(String)
    }

    private lazy var listPageView: ASListPageView = {
        let view = ASListPageView(getListPage())
        view.didActionOccurred = { [weak self] action in
            self?.handleAction(action)
        }
        return view
    }()

    private var tasks: [DownloadTask]
    private var rows: [Row] = []
    private var archiveObserver: NSObjectProtocol?

    required init?(parameters: Any...) {
        self.tasks = DownloadManager.shared.sessionManager.tasks.filter {
            $0.status == .running || $0.status == .waiting || $0.status == .suspended || $0.status == .failed
        }
        super.init(frame: .zero)

        for task in tasks {
            task.completion { [weak self] insideTask in
                guard let self else { return }
                if insideTask.status == .removed || insideTask.status == .succeeded {
                    self.tasks.removeAll(where: { $0.url == insideTask.url })
                    self.refreshRows()
                    self.updateContents()
                }
            }
            task.progress { [weak self] insideTask in
                guard let self else { return }
                guard let row = self.rows.firstIndex(where: { row in
                    if case .tiercel(let task) = row { return task.url == insideTask.url }
                    return false
                }) else { return }
                self.listPageView.updateCellData(self.getCell(task: insideTask),
                                                 indexPath: IndexPath(row: row, section: 0))
            }
        }

        archiveObserver = NotificationCenter.default.addObserver(forName: .archiveDownloadsChanged, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.refreshRows()
            self.updateContents()
        }

        refreshRows()
        addSubview(listPageView)
        listPageView.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let archiveObserver { NotificationCenter.default.removeObserver(archiveObserver) }
    }

    private func refreshRows() {
        let tiercelRows = tasks.map { Row.tiercel($0) }
        let archiveRows = ArchiveDownloadCenter.shared.jobs
            .filter { job in
                job.state == .running || job.state == .waiting || job.state == .paused || job.state == .failed
            }
            .map { Row.archive($0.id) }
        rows = tiercelRows + archiveRows
    }

    private func getListPage() -> ASListPage {
        let navigation = ASListPage.Navigation.defaultNavigation(title: R.string.localizable.cloudDriveBrowserDownload(),
                                                                 titleIcon: .symbolImage(R.image.cloudDownload_iconSymbols()))

        let blankSlate = ASListPage.BlankSlate(title: R.string.localizable.noDownloadTask())

        return ASListPage(navigation: navigation,
                          sections: getSections(),
                          blankSlate: blankSlate,
                          backgroundColor: .clear,
                          pageInsets: .insets(top: R.Size.SheetGrabberTopInset))
    }

    private func updateContents() {
        listPageView.sections = getSections()
    }

    private func getSections() -> [ASListPage.Section] {
        let cells: [ASListPage.Cell] = rows.map { row in
            switch row {
            case .tiercel(let task):
                return getCell(task: task)
            case .archive(let jobID):
                return getCell(archiveJobID: jobID)
            }
        }
        return [.init(cells: cells)]
    }

    private func handleAction(_ action: ASListPage.Action) {
        if action.navigationValue?.isTapClose == true {
            hide()
            return
        }
        guard let normal = action.normalItemValue else { return }
        guard rows.indices.contains(normal.indexPath.row) else { return }
        guard let button = normal.subActions?.itemStyle.buttonValue else { return }
        switch rows[normal.indexPath.row] {
        case .tiercel(let task):
            if button.tag == 0 {
                if task.status == .suspended {
                    DownloadManager.shared.sessionManager.start(task)
                    NotificationCenter.default.post(name: R.NotificationName.BeginDownload, object: nil)
                    listPageView.updateCellData(getCell(task: task), indexPath: normal.indexPath)
                } else {
                    DownloadManager.shared.sessionManager.suspend(task)
                    listPageView.updateCellData(getCell(task: task), indexPath: normal.indexPath)
                }
            } else if button.tag == 1 {
                UIView.makeAlert(detail: R.string.localizable.removeDownloadTask(task.fileName),
                                 confirmTitle: R.string.localizable.confirmTitle(),
                                 confirmAction: {
                    DownloadManager.shared.sessionManager.remove(task)
                })
            }

        case .archive(let jobID):
            guard let job = ArchiveDownloadCenter.shared.jobs.first(where: { $0.id == jobID }) else { return }
            if button.tag == 0 {
                if job.state == .paused {
                    ArchiveDownloadCenter.shared.resume(jobID: jobID)
                    NotificationCenter.default.post(name: R.NotificationName.BeginDownload, object: nil)
                } else {
                    ArchiveDownloadCenter.shared.pause(jobID: jobID)
                }
                refreshRows()
                updateContents()
            } else if button.tag == 1 {
                UIView.makeAlert(detail: R.string.localizable.removeDownloadTask(job.fileName),
                                 confirmTitle: R.string.localizable.confirmTitle(),
                                 confirmAction: {
                    ArchiveDownloadCenter.shared.remove(jobID: jobID)
                })
            }
        }
        DownloadBackground.shared.requestSync()
    }

    private func getCell(task: DownloadTask) -> ASListPage.Cell {
        var styles = [ASListPage.Cell.Style]()
        styles.append(.icon(.image(R.image.file_browser_document()),
                            iconSize: .fixSize(R.Size.IconSizeExtraLarge)))
        styles.append(.title(.largeText(task.fileName)))
        if task.status == .failed {
            styles.append(.detail(.extraSmallText(R.string.localizable.downloadFailed())))
        } else {
            let detail = "\(FileType.humanReadableFileSize(UInt64(task.progress.completedUnitCount)) ?? "0.0 KB")/\(FileType.humanReadableFileSize(UInt64(task.progress.totalUnitCount)) ?? "0.0 KB")"
            styles.append(.detail(.extraSmallText(detail)))
            let icon = task.status == .suspended ? R.image.playCircle_iconSymbols() : R.image.pauseCircle_iconSymbols()
            styles.append(.button(.iconOnly(icon: .symbolImage(icon),
                                            iconSize: R.Size.IconSizeExtraLarge,
                                            background: .clear,
                                            insets: .init(inset: R.Size.ContentSpaceTiny))))
        }
        var button = ASButton.iconOnly(icon: .symbolImage(R.image.selectX_iconSymbols()),
                                       iconSize: R.Size.IconSizeExtraLarge,
                                       background: .clear,
                                       insets: .init(inset: R.Size.ContentSpaceTiny))
        button.tag = 1
        styles.append(.button(button))
        styles.append(.progress(ASProgress(value: Float(task.progress.fractionCompleted))))
        return ASListPage.Cell.normal(styles, enablePressEffect: false)
    }

    private func getCell(archiveJobID: String) -> ASListPage.Cell {
        guard let job = ArchiveDownloadCenter.shared.jobs.first(where: { $0.id == archiveJobID }) else {
            return .normal([.title(.largeText("Download unavailable"))], enablePressEffect: false)
        }
        var styles = [ASListPage.Cell.Style]()
        styles.append(.icon(.image(R.image.file_browser_document()),
                            iconSize: .fixSize(R.Size.IconSizeExtraLarge)))
        styles.append(.title(.largeText(job.fileName)))
        let completed = FileType.humanReadableFileSize(UInt64(max(0, job.completedBytes))) ?? "0.0 KB"
        let total = job.totalBytes > 0 ? (FileType.humanReadableFileSize(UInt64(job.totalBytes)) ?? "0.0 KB") : "…"
        switch job.state {
        case .failed:
            styles.append(.detail(.extraSmallText(job.errorMessage ?? R.string.localizable.downloadFailed())))
        case .paused:
            styles.append(.detail(.extraSmallText("Paused · \(completed)/\(total)")))
            styles.append(.button(.iconOnly(icon: .symbolImage(R.image.playCircle_iconSymbols()),
                                            iconSize: R.Size.IconSizeExtraLarge,
                                            background: .clear,
                                            insets: .init(inset: R.Size.ContentSpaceTiny))))
        case .waiting:
            styles.append(.detail(.extraSmallText("Waiting · \(total)")))
            styles.append(.button(.iconOnly(icon: .symbolImage(R.image.pauseCircle_iconSymbols()),
                                            iconSize: R.Size.IconSizeExtraLarge,
                                            background: .clear,
                                            insets: .init(inset: R.Size.ContentSpaceTiny))))
        case .running:
            styles.append(.detail(.extraSmallText("\(completed)/\(total)")))
            styles.append(.button(.iconOnly(icon: .symbolImage(R.image.pauseCircle_iconSymbols()),
                                            iconSize: R.Size.IconSizeExtraLarge,
                                            background: .clear,
                                            insets: .init(inset: R.Size.ContentSpaceTiny))))
        case .done:
            break
        }
        var button = ASButton.iconOnly(icon: .symbolImage(R.image.selectX_iconSymbols()),
                                       iconSize: R.Size.IconSizeExtraLarge,
                                       background: .clear,
                                       insets: .init(inset: R.Size.ContentSpaceTiny))
        button.tag = 1
        styles.append(.button(button))
        styles.append(.progress(ASProgress(value: Float(job.progress))))
        return ASListPage.Cell.normal(styles, enablePressEffect: false)
    }
}

extension DownloadManageView: ShowableView {

}
