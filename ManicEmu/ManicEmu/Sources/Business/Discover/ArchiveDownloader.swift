//
//  ArchiveDownloader.swift
//  ManicEmu
//
//  Personal fork: direct-link and Archive.org parallel range downloader.
//  SPDX-License-Identifier: AGPL-3.0-or-later
//

import Foundation
import UIKit

struct ArchiveDownloadRequest {
    let url: URL
    let alternateURLs: [URL]
    let fileName: String
    let expectedSize: Int64?
    let archiveItem: String?
    let archivePath: String?

    init(url: URL,
         alternateURLs: [URL] = [],
         fileName: String,
         expectedSize: Int64? = nil,
         archiveItem: String? = nil,
         archivePath: String? = nil) {
        self.url = url
        self.alternateURLs = alternateURLs
        self.fileName = fileName
        self.expectedSize = expectedSize
        self.archiveItem = archiveItem
        self.archivePath = archivePath
    }
}

final class ArchiveDownloadJob {
    enum State: Equatable {
        case waiting
        case running
        case paused
        case failed
        case done
    }

    let id: String
    let batchID: String
    let request: ArchiveDownloadRequest
    let importFileName: String
    var state: State = .waiting
    var totalBytes: Int64
    var completedBytes: Int64 = 0
    var errorMessage: String?
    var localURL: URL?
    var task: Task<Void, Never>?

    init(id: String, batchID: String, request: ArchiveDownloadRequest, importFileName: String) {
        self.id = id
        self.batchID = batchID
        self.request = request
        self.importFileName = importFileName
        self.totalBytes = request.expectedSize ?? 0
    }

    var fileName: String { request.fileName }
    var progress: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1, max(0, Double(completedBytes) / Double(totalBytes)))
    }
}

final class ArchiveDownloadCenter {
    static let shared = ArchiveDownloadCenter()

    private(set) var jobs: [ArchiveDownloadJob] = []

    var hasActiveDownload: Bool {
        jobs.contains { $0.state == .running || $0.state == .waiting }
    }

    private var lastChangePost: TimeInterval = 0
    private var backgroundPausedJobIDs: [String] = []

    private init() {}

    func enqueue(_ requests: [ArchiveDownloadRequest], batchName: String) {
        guard !requests.isEmpty else { return }
        if Thread.isMainThread {
            enqueueOnMain(requests)
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.enqueueOnMain(requests)
            }
        }
        _ = batchName
    }

    private func enqueueOnMain(_ requests: [ArchiveDownloadRequest]) {
        let batchID = UUID().uuidString
        let batchDir = batchDirectoryURL(batchID)
        try? FileManager.default.createDirectory(at: batchDir, withIntermediateDirectories: true)
        var usedNames = Set<String>()
        for request in requests {
            let baseName = ArchiveDownloadEngine.sanitizedFileName(request.fileName.isEmpty ? request.url.lastPathComponent : request.fileName)
            var candidate = baseName
            var suffix = 1
            while usedNames.contains(candidate.lowercased()) {
                let ext = (baseName as NSString).pathExtension
                let stem = (baseName as NSString).deletingPathExtension
                candidate = ext.isEmpty ? "\(stem)-\(suffix)" : "\(stem)-\(suffix).\(ext)"
                suffix += 1
            }
            usedNames.insert(candidate.lowercased())
            let job = ArchiveDownloadJob(id: UUID().uuidString,
                                         batchID: batchID,
                                         request: request,
                                         importFileName: candidate)
            jobs.append(job)
        }
        postChange(force: true)
        pump()
    }

    func pause(jobID: String) {
        runOnMain { [weak self] in
            guard let self, let job = self.jobs.first(where: { $0.id == jobID }) else { return }
            switch job.state {
            case .running:
                job.state = .paused
                job.task?.cancel()
                job.task = nil
                self.postChange(force: true)
            case .waiting:
                job.state = .paused
                self.postChange(force: true)
                self.pump()
            default:
                break
            }
            DownloadBackground.shared.requestSync()
        }
    }

    func resume(jobID: String) {
        runOnMain { [weak self] in
            guard let self, let job = self.jobs.first(where: { $0.id == jobID }), job.state == .paused else { return }
            job.state = .waiting
            job.errorMessage = nil
            job.completedBytes = 0
            job.task = nil
            self.postChange(force: true)
            self.pump()
            DownloadBackground.shared.requestSync()
        }
    }

    func remove(jobID: String) {
        runOnMain { [weak self] in
            guard let self, let job = self.jobs.first(where: { $0.id == jobID }) else { return }
            let batchID = job.batchID
            self.cancelBatch(batchID)
            self.postChange(force: true)
            self.pump()
        }
    }

    /// Pause every running/waiting Archive job atomically (used when background
    /// execution ends) so a waiting job does not start while we suspend.
    @discardableResult
    func pauseForBackground() -> Bool {
        runOnMainSync {
            var ids: [String] = []
            for job in self.jobs where job.state == .running || job.state == .waiting {
                ids.append(job.id)
                job.state = .paused
                job.task?.cancel()
                job.task = nil
            }
            self.backgroundPausedJobIDs = ids
            if !ids.isEmpty {
                self.postChange(force: true)
                self.updateDownloadActivity()
            }
            return !ids.isEmpty
        }
    }

    @discardableResult
    func resumeAfterBackground() -> Bool {
        runOnMainSync {
            let ids = self.backgroundPausedJobIDs
            self.backgroundPausedJobIDs = []
            guard !ids.isEmpty else { return false }
            for id in ids {
                guard let job = self.jobs.first(where: { $0.id == id }), job.state == .paused else { continue }
                job.state = .waiting
                job.errorMessage = nil
                job.completedBytes = 0
                job.task = nil
            }
            self.postChange(force: true)
            self.pump()
            return true
        }
    }

    private func runOnMainSync<T>(_ block: @escaping () -> T) -> T {
        if Thread.isMainThread {
            return block()
        }
        return DispatchQueue.main.sync(execute: block)
    }

    private func runOnMain(_ block: @escaping () -> Void) {
        if Thread.isMainThread {
            block()
        } else {
            DispatchQueue.main.async(execute: block)
        }
    }

    private func pump() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.pump() }
            return
        }
        guard !jobs.contains(where: { $0.state == .running }) else { return }
        guard let job = jobs.first(where: { $0.state == .waiting }) else {
            updateDownloadActivity()
            return
        }
        job.state = .running
        job.errorMessage = nil
        job.completedBytes = 0
        job.totalBytes = job.request.expectedSize ?? 0
        NotificationCenter.default.post(name: R.NotificationName.BeginDownload, object: nil)
        postChange(force: true)

        let jobID = job.id
        let request = job.request
        let workers = ArchiveDownloadSettings.workerCount
        job.task = Task { [weak self] in
            do {
                let localURL = try await ArchiveDownloadEngine.download(request: request, workers: workers) { completed, total in
                    DispatchQueue.main.async { [weak self] in
                        self?.updateProgress(jobID: jobID, completed: completed, total: total)
                    }
                }
                DispatchQueue.main.async { [weak self] in
                    self?.downloadSucceeded(jobID: jobID, localURL: localURL)
                }
            } catch is CancellationError {
                DispatchQueue.main.async { [weak self] in
                    self?.downloadCancelled(jobID: jobID)
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    self?.downloadFailed(jobID: jobID, error: error)
                }
            }
        }
    }

    private func updateProgress(jobID: String, completed: Int64, total: Int64) {
        guard let job = jobs.first(where: { $0.id == jobID }), job.state == .running else { return }
        job.completedBytes = completed
        if total > 0 { job.totalBytes = total }
        postChange()
        DownloadBackground.shared.requestSync()
    }

    private func downloadSucceeded(jobID: String, localURL: URL) {
        guard let job = jobs.first(where: { $0.id == jobID }), job.state == .running else {
            cleanupFile(localURL)
            return
        }
        let batchDir = batchDirectoryURL(job.batchID)
        var importURL = localURL
        do {
            try FileManager.default.createDirectory(at: batchDir, withIntermediateDirectories: true)
            let destination = batchDir.appendingPathComponent(job.importFileName)
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: localURL, to: destination)
            let oldDir = localURL.deletingLastPathComponent()
            if oldDir.standardizedFileURL != batchDir.standardizedFileURL,
               oldDir.path.contains("/ArchiveDownloads/") {
                try? FileManager.default.removeItem(at: oldDir)
            }
            importURL = destination
        } catch {
            cleanupFile(localURL)
            downloadFailed(jobID: jobID, error: ArchiveOrgError.downloadFailed("Could not stage the downloaded file."))
            return
        }
        job.localURL = importURL
        job.task = nil
        let fileSize = fileSizeAt(importURL)
        job.totalBytes = max(job.totalBytes, fileSize)
        job.completedBytes = max(job.completedBytes, fileSize)
        job.state = .done
        postChange(force: true)

        let batchID = job.batchID
        let batchJobs = jobs.filter { $0.batchID == batchID }
        if batchJobs.allSatisfy({ $0.state == .done }) {
            let urls = batchJobs.compactMap(\.localURL)
            if urls.isEmpty {
                cleanupBatch(batchID)
                pump()
                return
            }
            FilesImporter.importFiles(urls: urls, in: nil) { [weak self] in
                self?.cleanupBatch(batchID)
            }
            updateDownloadActivity()
        } else {
            pump()
        }
    }

    private func downloadCancelled(jobID: String) {
        guard let job = jobs.first(where: { $0.id == jobID }) else { return }
        job.task = nil
        if job.state == .paused {
            if let localURL = job.localURL { cleanupFile(localURL) }
            job.localURL = nil
            job.completedBytes = 0
            postChange(force: true)
        } else if job.state == .running {
            job.state = .paused
            job.completedBytes = 0
            postChange(force: true)
        }
        pump()
    }

    private func downloadFailed(jobID: String, error: Error) {
        guard let job = jobs.first(where: { $0.id == jobID }) else { return }
        job.task = nil
        job.state = .failed
        job.errorMessage = error.localizedDescription
        job.completedBytes = 0
        let batchID = job.batchID
        let siblings = jobs.filter { $0.batchID == batchID && $0.id != jobID }
        for sibling in siblings {
            sibling.task?.cancel()
            sibling.task = nil
            if let localURL = sibling.localURL { cleanupFile(localURL) }
        }
        jobs.removeAll { $0.batchID == batchID && $0.id != jobID }
        try? FileManager.default.removeItem(at: batchDirectoryURL(batchID))
        postChange(force: true)
        UIView.makeToast(message: error.localizedDescription)
        pump()
    }

    private func cancelBatch(_ batchID: String) {
        let batchJobs = jobs.filter { $0.batchID == batchID }
        for job in batchJobs {
            job.task?.cancel()
            job.task = nil
            if let localURL = job.localURL { cleanupFile(localURL) }
        }
        jobs.removeAll { $0.batchID == batchID }
        try? FileManager.default.removeItem(at: batchDirectoryURL(batchID))
    }

    private func cleanupBatch(_ batchID: String) {
        runOnMain { [weak self] in
            guard let self else { return }
            let batchJobs = self.jobs.filter { $0.batchID == batchID }
            for job in batchJobs {
                if let localURL = job.localURL { self.cleanupFile(localURL) }
            }
            self.jobs.removeAll { $0.batchID == batchID }
            try? FileManager.default.removeItem(at: self.batchDirectoryURL(batchID))
            self.postChange(force: true)
            self.updateDownloadActivity()
            self.pump()
        }
    }

    private func batchDirectoryURL(_ batchID: String) -> URL {
        URL(fileURLWithPath: R.Path.DownloadWorkSpace)
            .appendingPathComponent("ArchiveDownloads", isDirectory: true)
            .appendingPathComponent("Batches", isDirectory: true)
            .appendingPathComponent(batchID, isDirectory: true)
    }

    private func cleanupFile(_ url: URL) {
        let fm = FileManager.default
        try? fm.removeItem(at: url)
        let parent = url.deletingLastPathComponent()
        if parent.path.contains("/ArchiveDownloads/") && !parent.path.contains("/Batches/") {
            try? fm.removeItem(at: parent)
        }
    }

    private func fileSizeAt(_ url: URL) -> Int64 {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? NSNumber else { return 0 }
        return size.int64Value
    }

    private func postChange(force: Bool = false) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.postChange(force: force) }
            return
        }
        let now = Date().timeIntervalSince1970
        if !force && now - lastChangePost < 0.15 { return }
        lastChangePost = now
        NotificationCenter.default.post(name: .archiveDownloadsChanged, object: nil)
    }

    private func updateDownloadActivity() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.updateDownloadActivity() }
            return
        }
        if hasActiveDownload {
            NotificationCenter.default.post(name: R.NotificationName.BeginDownload, object: nil)
        } else {
            NotificationCenter.default.post(name: R.NotificationName.StopDownload, object: nil)
        }
    }
}

enum ArchiveDownloadEngine {
    private struct ProbeResult {
        let url: URL
        let size: Int64?
        let supportsRange: Bool
    }

    static func download(request: ArchiveDownloadRequest,
                         workers: Int,
                         onProgress: @escaping (Int64, Int64) -> Void) async throws -> URL {
        let fm = FileManager.default
        let baseDir = URL(fileURLWithPath: R.Path.DownloadWorkSpace).appendingPathComponent("ArchiveDownloads", isDirectory: true)
        let jobDir = baseDir.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: jobDir, withIntermediateDirectories: true)
        let safeName = sanitizedFileName(request.fileName.isEmpty ? request.url.lastPathComponent : request.fileName)
        let finalURL = jobDir.appendingPathComponent(safeName)
        let partURL = jobDir.appendingPathComponent(safeName + ".part")

        do {
            let probe = await probe(request: request)
            if let total = probe.size, total > 0, probe.supportsRange {
                do {
                    try await downloadParallel(request: request,
                                               probe: probe,
                                               totalSize: total,
                                               workers: max(1, workers),
                                               partURL: partURL,
                                               onProgress: onProgress)
                    try Task.checkCancellation()
                    try? fm.removeItem(at: finalURL)
                    try fm.moveItem(at: partURL, to: finalURL)
                    return finalURL
                } catch let error as ArchiveOrgError {
                    if case .rangeUnsupported = error {
                        try? fm.removeItem(at: partURL)
                    } else {
                        throw error
                    }
                } catch {
                    throw error
                }
            }
            try Task.checkCancellation()
            try await downloadSingle(request: request, finalURL: finalURL, onProgress: onProgress)
            return finalURL
        } catch {
            try? fm.removeItem(at: partURL)
            try? fm.removeItem(at: jobDir)
            throw error
        }
    }

    private static func probe(request: ArchiveDownloadRequest) async -> ProbeResult {
        let expected = request.expectedSize.flatMap { $0 > 0 ? $0 : nil }
        let fallback = ProbeResult(url: request.url,
                                   size: expected,
                                   supportsRange: request.archiveItem != nil)
        var req = URLRequest(url: request.url)
        req.httpMethod = "HEAD"
        req.timeoutInterval = 20
        req.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        ArchiveOrgAuth.shared.applyCookies(to: &req)
        do {
            let (_, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse else { return fallback }
            if http.statusCode == 401 || http.statusCode == 403 { return fallback }
            let finalURL = http.url ?? request.url
            var size = expected
            if http.expectedContentLength > 0 {
                size = http.expectedContentLength
            } else if let headerSize = http.value(forHTTPHeaderField: "Content-Length").flatMap({ Int64($0) }), headerSize > 0 {
                size = headerSize
            }
            let accept = http.value(forHTTPHeaderField: "Accept-Ranges")?.lowercased() ?? ""
            let supports = accept.contains("bytes") || request.archiveItem != nil
            return ProbeResult(url: finalURL, size: size, supportsRange: supports)
        } catch {
            return fallback
        }
    }

    private static func downloadSingle(request: ArchiveDownloadRequest,
                                       finalURL: URL,
                                       onProgress: @escaping (Int64, Int64) -> Void) async throws {
        var req = URLRequest(url: request.url)
        req.timeoutInterval = 30
        req.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        ArchiveOrgAuth.shared.applyCookies(to: &req)
        do {
            let (tempURL, response) = try await URLSession.shared.download(for: req)
            guard let http = response as? HTTPURLResponse else {
                throw ArchiveOrgError.downloadFailed("Invalid server response.")
            }
            if http.statusCode == 401 || http.statusCode == 403 { throw ArchiveOrgError.loginRequired }
            guard (200..<300).contains(http.statusCode) else {
                throw ArchiveOrgError.httpStatus(http.statusCode)
            }
            try Task.checkCancellation()
            let fm = FileManager.default
            try? fm.removeItem(at: finalURL)
            try fm.moveItem(at: tempURL, to: finalURL)
            let size = fileSizeAt(finalURL)
            onProgress(size, max(size, request.expectedSize ?? 0))
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as ArchiveOrgError {
            throw error
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw ArchiveOrgError.downloadFailed(error.localizedDescription)
        }
    }

    private static func downloadParallel(request: ArchiveDownloadRequest,
                                         probe: ProbeResult,
                                         totalSize: Int64,
                                         workers: Int,
                                         partURL: URL,
                                         onProgress: @escaping (Int64, Int64) -> Void) async throws {
        let chunks = buildChunks(totalSize: totalSize)
        guard !chunks.isEmpty else { throw ArchiveOrgError.downloadFailed("Empty file.") }
        let fm = FileManager.default
        guard fm.createFile(atPath: partURL.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: partURL) else {
            throw ArchiveOrgError.downloadFailed("Could not create temporary file.")
        }
        defer { try? handle.close() }

        let candidates = deduplicatedURLs([probe.url, request.url] + request.alternateURLs)
        let window = max(1, min(workers, chunks.count))
        var completed: Int64 = 0
        var nextIndex = 0
        var nextWrite = 0
        var buffered: [Int: Data] = [:]

        try await withThrowingTaskGroup(of: (Int, Data).self) { group in
            for index in 0..<window {
                let chunk = chunks[index]
                group.addTask {
                    let data = try await fetchRange(urls: candidates, start: chunk.start, end: chunk.end)
                    return (index, data)
                }
            }
            nextIndex = min(window, chunks.count)

            while let next = try await group.next() {
                let index = next.0
                let data = next.1
                try Task.checkCancellation()
                buffered[index] = data
                while let ready = buffered.removeValue(forKey: nextWrite) {
                    try Task.checkCancellation()
                    try handle.write(contentsOf: ready)
                    completed += Int64(ready.count)
                    onProgress(completed, totalSize)
                    nextWrite += 1
                }
                while nextIndex < chunks.count && nextIndex < nextWrite + window {
                    let indexToSchedule = nextIndex
                    let chunk = chunks[indexToSchedule]
                    group.addTask {
                        let data = try await fetchRange(urls: candidates, start: chunk.start, end: chunk.end)
                        return (indexToSchedule, data)
                    }
                    nextIndex += 1
                }
            }
        }

        try Task.checkCancellation()
        try? handle.synchronize()
        let written = fileSizeAt(partURL)
        guard written == totalSize else {
            throw ArchiveOrgError.downloadFailed("Downloaded size mismatch (\(written) of \(totalSize) bytes).")
        }
    }

    private static func fetchRange(urls: [URL], start: Int64, end: Int64) async throws -> Data {
        let expectedLength = Int(end - start + 1)
        var lastError: Error?
        for url in urls {
            for attempt in 0..<3 {
                if Task.isCancelled { throw CancellationError() }
                do {
                    var req = URLRequest(url: url)
                    req.timeoutInterval = 30
                    req.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")
                    req.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
                    ArchiveOrgAuth.shared.applyCookies(to: &req)
                    let (data, response) = try await URLSession.shared.data(for: req)
                    guard let http = response as? HTTPURLResponse else {
                        lastError = ArchiveOrgError.downloadFailed("Invalid server response.")
                        continue
                    }
                    if http.statusCode == 401 || http.statusCode == 403 {
                        lastError = ArchiveOrgError.loginRequired
                        break
                    }
                    if http.statusCode == 200 {
                        throw ArchiveOrgError.rangeUnsupported
                    }
                    if http.statusCode == 206 {
                        if data.count == expectedLength { return data }
                        lastError = ArchiveOrgError.downloadFailed("Short range response.")
                    } else {
                        lastError = ArchiveOrgError.httpStatus(http.statusCode)
                    }
                } catch is CancellationError {
                    throw CancellationError()
                } catch let error as ArchiveOrgError {
                    if case .rangeUnsupported = error {
                        throw error
                    }
                    lastError = error
                } catch {
                    if Task.isCancelled { throw CancellationError() }
                    lastError = error
                }
                if Task.isCancelled { throw CancellationError() }
                try? await Task.sleep(nanoseconds: UInt64(300_000_000 * (attempt + 1)))
            }
        }
        throw lastError ?? ArchiveOrgError.downloadFailed("Range download failed.")
    }

    private static func buildChunks(totalSize: Int64) -> [(start: Int64, end: Int64)] {
        guard totalSize > 0 else { return [] }
        let first: Int64 = 256 * 1024
        let big: Int64 = 1024 * 1024
        var chunks: [(start: Int64, end: Int64)] = []
        var offset: Int64 = 0
        var index = 0
        while offset < totalSize {
            let size = index < 2 ? first : big
            let end = min(offset + size - 1, totalSize - 1)
            chunks.append((start: offset, end: end))
            offset = end + 1
            index += 1
        }
        return chunks
    }

    private static func deduplicatedURLs(_ urls: [URL]) -> [URL] {
        var seen = Set<String>()
        var result: [URL] = []
        for url in urls {
            if seen.insert(url.absoluteString).inserted {
                result.append(url)
            }
        }
        return result
    }

    static func sanitizedFileName(_ raw: String) -> String {
        let name = raw.components(separatedBy: CharacterSet(charactersIn: "/\\:")).last ?? raw
        let cleaned = name.replacingOccurrences(of: "..", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "download.bin" : cleaned
    }

    private static func fileSizeAt(_ url: URL) -> Int64 {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? NSNumber else { return 0 }
        return size.int64Value
    }
}
