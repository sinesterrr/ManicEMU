//
//  ArchiveModels.swift
//  ManicEmu
//
//  Personal fork: native Archive.org link sources, metadata resolution,
//  account session cookies and Discover catalog population.
//  SPDX-License-Identifier: AGPL-3.0-or-later
//

import Foundation
import UIKit
import RealmSwift
#if !os(tvOS)
import WebKit
#endif

extension Notification.Name {
    static let archiveSourcesChanged = Notification.Name("ArchiveSourcesChanged")
    static let archiveAuthChanged = Notification.Name("ArchiveOrgAuthChanged")
    static let archiveDownloadsChanged = Notification.Name("ArchiveDownloadCenterChanged")
}

// MARK: - Download worker setting

enum ArchiveDownloadSettings {
    static let workersKey = "archive.org.downloadWorkers"
    static let defaultWorkers = 8
    static let minWorkers = 1
    static let maxWorkers = 32

    static var workerCount: Int {
        get {
            let stored = UserDefaults.standard.object(forKey: workersKey) as? Int ?? defaultWorkers
            return normalize(stored)
        }
        set {
            UserDefaults.standard.set(normalize(newValue), forKey: workersKey)
        }
    }

    static func normalize(_ value: Int) -> Int {
        min(max(value, minWorkers), maxWorkers)
    }
}

// MARK: - Archive.org account session

final class ArchiveOrgAuth {
    static let shared = ArchiveOrgAuth()
    static let archiveBaseURL = URL(string: "https://archive.org")!

    private init() {}

    var signedInUser: String? {
        let cookies = HTTPCookieStorage.shared.cookies(for: Self.archiveBaseURL) ?? []
        if let user = cookies.first(where: { $0.name == "logged-in-user" })?.value,
           !user.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return user
        }
        if let user = cookies.first(where: { $0.name.lowercased().contains("logged-in") && $0.name != "logged-in-sig" })?.value,
           !user.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return user
        }
        if cookies.contains(where: { $0.name == "logged-in-sig" || $0.name.lowercased().contains("logged-in") }) {
            return "Archive.org account"
        }
        return nil
    }

    var isSignedIn: Bool { signedInUser != nil }

    private func archiveCookies(for url: URL) -> [HTTPCookie] {
        let host = url.host?.lowercased() ?? ""
        guard host == "archive.org" || host.hasSuffix(".archive.org") else { return [] }
        let all = HTTPCookieStorage.shared.cookies(for: url)
            ?? HTTPCookieStorage.shared.cookies(for: Self.archiveBaseURL)
            ?? []
        return all.filter { cookie in
            let domain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            return domain == "archive.org" || domain.hasSuffix(".archive.org")
        }
    }

    func cookieHeader(for url: URL) -> String? {
        let cookies = archiveCookies(for: url)
        guard !cookies.isEmpty else { return nil }
        return cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }

    func applyCookies(to request: inout URLRequest) {
        guard let url = request.url else { return }
        if let header = cookieHeader(for: url) {
            request.setValue(header, forHTTPHeaderField: "Cookie")
        }
        request.setValue("ManicEMU-Archive/1.0", forHTTPHeaderField: "User-Agent")
    }

    func syncFromWebKit(completion: (() -> Void)? = nil) {
#if !os(tvOS)
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { [weak self] cookies in
            let archiveCookies = cookies.filter { $0.domain.lowercased().contains("archive.org") }
            DispatchQueue.main.async {
                if !archiveCookies.isEmpty {
                    HTTPCookieStorage.shared.setCookies(archiveCookies, for: Self.archiveBaseURL, mainDocumentURL: nil)
                }
                NotificationCenter.default.post(name: .archiveAuthChanged, object: nil)
                completion?()
                _ = self
            }
        }
#else
        NotificationCenter.default.post(name: .archiveAuthChanged, object: nil)
        completion?()
#endif
    }

    func logout(completion: (() -> Void)? = nil) {
        if let cookies = HTTPCookieStorage.shared.cookies(for: Self.archiveBaseURL) {
            cookies.forEach { HTTPCookieStorage.shared.deleteCookie($0) }
        }
#if !os(tvOS)
        let store = WKWebsiteDataStore.default().httpCookieStore
        store.getAllCookies { cookies in
            let archiveCookies = cookies.filter { $0.domain.lowercased().contains("archive.org") }
            let group = DispatchGroup()
            archiveCookies.forEach { cookie in
                group.enter()
                store.delete(cookie) { group.leave() }
            }
            group.notify(queue: .main) {
                NotificationCenter.default.post(name: .archiveAuthChanged, object: nil)
                completion?()
            }
        }
#else
        NotificationCenter.default.post(name: .archiveAuthChanged, object: nil)
        completion?()
#endif
    }
}

// MARK: - Link parsing

enum ArchiveSourceKind: String, Codable, Hashable {
    case archiveItem
    case archiveFile
    case direct
}

enum ArchiveLinkTarget {
    case archiveItem(identifier: String)
    case archiveFile(identifier: String, path: String)
    case direct(URL)
}

enum ArchiveLinkParser {
    static func parse(_ raw: String) -> ArchiveLinkTarget? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if !trimmed.contains("://") && !trimmed.contains("/") && !trimmed.contains(" ") {
            if trimmed.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]*$"#, options: .regularExpression) != nil {
                return .archiveItem(identifier: trimmed)
            }
            return nil
        }

        let normalized = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard let url = URL(string: normalized),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host?.lowercased() else { return nil }

        let bareHost = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        guard bareHost == "archive.org" || bareHost.hasSuffix(".archive.org") else {
            return .direct(url)
        }

        let components = url.pathComponents.filter { $0 != "/" }
        if bareHost == "archive.org" {
            if let first = components.first?.lowercased() {
                if first == "details", components.count >= 2 {
                    return .archiveItem(identifier: decoded(components[1]))
                }
                if first == "download", components.count >= 3 {
                    let identifier = decoded(components[1])
                    let path = components.dropFirst(2).map { decoded($0) }.joined(separator: "/")
                    return .archiveFile(identifier: identifier, path: path)
                }
                if first == "metadata", components.count >= 2 {
                    return .archiveItem(identifier: decoded(components[1]))
                }
            }
        }

        if let itemsIndex = components.firstIndex(where: { $0.lowercased() == "items" }),
           components.count > itemsIndex + 1 {
            let identifier = decoded(components[itemsIndex + 1])
            let remainder = components.dropFirst(itemsIndex + 2).map { decoded($0) }.joined(separator: "/")
            if !remainder.isEmpty {
                return .archiveFile(identifier: identifier, path: remainder)
            }
            return .archiveItem(identifier: identifier)
        }

        return .direct(url)
    }

    private static func decoded(_ value: String) -> String {
        value.removingPercentEncoding ?? value
    }

    private static let pathSegmentAllowed: CharacterSet = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "#?%"))

    static func encodePath(_ path: String) -> String {
        path.split(separator: "/", omittingEmptySubsequences: false)
            .map { String($0).addingPercentEncoding(withAllowedCharacters: pathSegmentAllowed) ?? String($0) }
            .joined(separator: "/")
    }

    static func archiveDownloadURL(identifier: String, path: String) -> URL? {
        let id = identifier.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? identifier
        let encoded = encodePath(path)
        return URL(string: "https://archive.org/download/\(id)/\(encoded)")
    }
}

// MARK: - Metadata models and API

struct ArchiveItemFile: Hashable {
    let name: String
    let size: Int64
    let format: String?
    let md5: String?
}

struct ArchiveItemMetadata: Hashable {
    let identifier: String
    let title: String
    let server: String?
    let dir: String?
    let d1: String?
    let d2: String?
    let files: [ArchiveItemFile]
}

struct ArchiveStoredFile: Codable, Hashable {
    let name: String
    let path: String
    let size: Int64
    let format: String?
    let md5: String?

    init(name: String, path: String, size: Int64, format: String? = nil, md5: String? = nil) {
        self.name = name
        self.path = path
        self.size = size
        self.format = format
        self.md5 = md5
    }

    init(itemFile: ArchiveItemFile) {
        self.name = itemFile.name
        self.path = itemFile.name
        self.size = itemFile.size
        self.format = itemFile.format
        self.md5 = itemFile.md5
    }

    var fileExtension: String { (name as NSString).pathExtension.lowercased() }
}

struct ArchiveSourceSnapshot: Hashable {
    let id: Int
    let url: String
    let kind: ArchiveSourceKind
    let identifier: String?
    let title: String
    let systemIndex: Int?
    let files: [ArchiveStoredFile]
    let server: String?
    let dir: String?
    let d1: String?
    let d2: String?
    let updatedAt: Date

    var downloadURLsByPath: [String: URL] {
        var result: [String: URL] = [:]
        for file in files {
            if let url = downloadURL(for: file) {
                result[file.path] = url
            }
        }
        return result
    }

    func downloadURL(for file: ArchiveStoredFile) -> URL? {
        switch kind {
        case .archiveItem, .archiveFile:
            guard let identifier else { return nil }
            return ArchiveLinkParser.archiveDownloadURL(identifier: identifier, path: file.path)
        case .direct:
            return URL(string: url)
        }
    }

    func alternateURLs(for file: ArchiveStoredFile) -> [URL] {
        guard kind != .direct, let dir, dir.hasPrefix("/") else { return [] }
        let encoded = ArchiveLinkParser.encodePath(file.path)
        var urls: [URL] = []
        for host in [server, d1, d2].compactMap({ $0 }) where !host.isEmpty {
            if let url = URL(string: "https://\(host)\(dir)/\(encoded)"), !urls.contains(url) {
                urls.append(url)
            }
        }
        return urls
    }
}

enum ArchiveOrgError: LocalizedError {
    case invalidLink
    case metadataFailed
    case itemNotFound
    case fileNotFound
    case noROMFiles
    case loginRequired
    case rangeUnsupported
    case httpStatus(Int)
    case downloadFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidLink:
            return "Paste an Archive.org link or a direct file link."
        case .metadataFailed:
            return "Could not read Archive.org metadata."
        case .itemNotFound:
            return "Archive.org item was not found or is private."
        case .fileNotFound:
            return "That file was not found in the Archive.org item."
        case .noROMFiles:
            return "No supported game files were found in this Archive.org item. You can still paste a direct file link."
        case .loginRequired:
            return "Archive.org requires sign-in for this item. Sign in from Archive.org Links, then try again."
        case .rangeUnsupported:
            return "This server does not support parallel range downloads."
        case .httpStatus(let code):
            return "Download failed with HTTP \(code)."
        case .downloadFailed(let reason):
            return reason
        }
    }
}

enum ArchiveOrgClient {
    static func fetchMetadata(identifier: String) async throws -> ArchiveItemMetadata {
        let encoded = identifier.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? identifier
        guard let url = URL(string: "https://archive.org/metadata/\(encoded)") else {
            throw ArchiveOrgError.itemNotFound
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        ArchiveOrgAuth.shared.applyCookies(to: &request)

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            return try parseMetadata(data: data, response: response, fallbackIdentifier: identifier)
        } catch let error as ArchiveOrgError {
            throw error
        } catch {
            throw ArchiveOrgError.metadataFailed
        }
    }

    private static func parseMetadata(data: Data,
                                      response: URLResponse,
                                      fallbackIdentifier: String) throws -> ArchiveItemMetadata {
        guard let http = response as? HTTPURLResponse else {
            throw ArchiveOrgError.metadataFailed
        }
        if http.statusCode == 401 || http.statusCode == 403 {
            throw ArchiveOrgError.loginRequired
        }
        if http.statusCode == 404 {
            throw ArchiveOrgError.itemNotFound
        }
        guard (200..<300).contains(http.statusCode) else {
            throw ArchiveOrgError.httpStatus(http.statusCode)
        }
        guard let json = try? JSONSerialization.jsonObject(with: data),
              let root = json as? [String: Any] else {
            throw ArchiveOrgError.metadataFailed
        }
        let meta = root["metadata"] as? [String: Any] ?? [:]
        let resolvedIdentifier = stringValue(meta["identifier"]) ?? fallbackIdentifier
        let title = stringValue(meta["title"]) ?? resolvedIdentifier
        let rawFiles = root["files"] as? [[String: Any]] ?? []
        var files: [ArchiveItemFile] = []
        for dict in rawFiles {
            guard let name = dict["name"] as? String, !name.isEmpty, !name.hasSuffix("/") else { continue }
            if name.hasPrefix(".") || name.hasPrefix("__MACOSX/") || name.contains("/__MACOSX/") { continue }
            let lower = name.lowercased()
            if lower.hasSuffix("_meta.xml") || lower.hasSuffix("_files.xml") || lower.hasSuffix("_reviews.xml") { continue }
            guard let size = int64Value(dict["size"]), size > 0 else { continue }
            files.append(ArchiveItemFile(name: name,
                                         size: size,
                                         format: dict["format"] as? String,
                                         md5: dict["md5"] as? String))
        }
        return ArchiveItemMetadata(identifier: resolvedIdentifier,
                                   title: title,
                                   server: root["server"] as? String,
                                   dir: root["dir"] as? String,
                                   d1: root["d1"] as? String,
                                   d2: root["d2"] as? String,
                                   files: files)
    }

    static func isROMFile(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        return DiscoverPlatformResolver.isGameExtension(ext)
    }

    static func probeDirectLink(_ url: URL) async -> (fileName: String, size: Int64?) {
        var fileName = url.lastPathComponent.removingPercentEncoding ?? url.lastPathComponent
        var size: Int64?
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 15
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        ArchiveOrgAuth.shared.applyCookies(to: &request)
        if let result = try? await URLSession.shared.data(for: request),
           let http = result.1 as? HTTPURLResponse, (200..<400).contains(http.statusCode) {
            if let disposition = http.value(forHTTPHeaderField: "Content-Disposition"),
               let name = filenameFromContentDisposition(disposition), !name.isEmpty {
                fileName = name
            }
            if http.expectedContentLength > 0 {
                size = http.expectedContentLength
            } else if let header = http.value(forHTTPHeaderField: "Content-Length").flatMap({ Int64($0) }), header > 0 {
                size = header
            }
        }
        if fileName.isEmpty { fileName = "download.bin" }
        return (fileName, size)
    }

    static func filenameFromContentDisposition(_ value: String) -> String? {
        for part in value.components(separatedBy: ";") {
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = trimmed.lowercased()
            if lower.hasPrefix("filename*=") {
                var v = String(trimmed.dropFirst("filename*=".count))
                    .trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                if let range = v.range(of: "''") {
                    v = String(v[range.upperBound...])
                }
                return (v.removingPercentEncoding ?? v).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if lower.hasPrefix("filename=") {
                let v = String(trimmed.dropFirst("filename=".count))
                    .trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                return (v.removingPercentEncoding ?? v).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return nil
    }

    private static func stringValue(_ any: Any?) -> String? {
        if let s = any as? String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        if let arr = any as? [Any] {
            let joined = arr.compactMap { stringValue($0) }.joined(separator: ", ")
            return joined.isEmpty ? nil : joined
        }
        if let number = any as? NSNumber {
            return number.stringValue
        }
        return nil
    }

    private static func int64Value(_ any: Any?) -> Int64? {
        if let number = any as? NSNumber { return number.int64Value }
        if let s = any as? String { return Int64(s) }
        return nil
    }
}

// MARK: - Link preview and resolver

struct ArchiveLinkPreview {
    let kind: ArchiveSourceKind
    let originalURL: String
    let identifier: String?
    let title: String
    let files: [ArchiveStoredFile]
    let server: String?
    let dir: String?
    let d1: String?
    let d2: String?
    let directURL: URL?
    let suggestedSystem: GameType?
}

enum ArchiveLinkResolver {
    static func resolve(_ target: ArchiveLinkTarget, originalInput: String) async throws -> ArchiveLinkPreview {
        switch target {
        case .archiveItem(let identifier):
            let metadata = try await ArchiveOrgClient.fetchMetadata(identifier: identifier)
            let files = metadata.files
                .filter { ArchiveOrgClient.isROMFile($0.name) }
                .map { ArchiveStoredFile(itemFile: $0) }
            guard !files.isEmpty else { throw ArchiveOrgError.noROMFiles }
            let suggestion = suggestedSystem(title: metadata.title,
                                             identifier: metadata.identifier,
                                             fileNames: files.map(\.name))
            return ArchiveLinkPreview(kind: .archiveItem,
                                      originalURL: originalInput,
                                      identifier: metadata.identifier,
                                      title: metadata.title,
                                      files: files,
                                      server: metadata.server,
                                      dir: metadata.dir,
                                      d1: metadata.d1,
                                      d2: metadata.d2,
                                      directURL: nil,
                                      suggestedSystem: suggestion)

        case .archiveFile(let identifier, let path):
            let metadata = try await ArchiveOrgClient.fetchMetadata(identifier: identifier)
            let normalizedPath = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard let itemFile = metadata.files.first(where: { $0.name == normalizedPath || $0.name == path }) else {
                throw ArchiveOrgError.fileNotFound
            }
            let file = ArchiveStoredFile(itemFile: itemFile)
            let suggestion = suggestedSystem(title: itemFile.name,
                                             identifier: metadata.identifier,
                                             fileNames: [itemFile.name])
            return ArchiveLinkPreview(kind: .archiveFile,
                                      originalURL: originalInput,
                                      identifier: metadata.identifier,
                                      title: metadata.title,
                                      files: [file],
                                      server: metadata.server,
                                      dir: metadata.dir,
                                      d1: metadata.d1,
                                      d2: metadata.d2,
                                      directURL: ArchiveLinkParser.archiveDownloadURL(identifier: metadata.identifier, path: itemFile.name),
                                      suggestedSystem: suggestion)

        case .direct(let url):
            let probe = await ArchiveOrgClient.probeDirectLink(url)
            let fileName = sanitizeFileName(probe.fileName)
            let file = ArchiveStoredFile(name: fileName,
                                         path: fileName,
                                         size: probe.size ?? 0,
                                         format: (fileName as NSString).pathExtension.uppercased(),
                                         md5: nil)
            let title = DiscoverPlatformResolver.cleanTitle(from: fileName)
            let suggestion = suggestedSystem(title: title, identifier: nil, fileNames: [fileName])
            return ArchiveLinkPreview(kind: .direct,
                                      originalURL: url.absoluteString,
                                      identifier: nil,
                                      title: title,
                                      files: [file],
                                      server: nil,
                                      dir: nil,
                                      d1: nil,
                                      d2: nil,
                                      directURL: url,
                                      suggestedSystem: suggestion)
        }
    }

    static func suggestedSystem(title: String, identifier: String?, fileNames: [String]) -> GameType? {
        if fileNames.count == 1 {
            let ext = (fileNames[0] as NSString).pathExtension.lowercased()
            let type = GameType(fileExtension: ext)
            if type.rawValue != GameType.unknown.rawValue && type.rawValue != GameType.notSupport.rawValue {
                return type
            }
        }
        let haystack = ([title, identifier ?? ""] + fileNames).joined(separator: " ")
        return DiscoverPlatformResolver.inferGameType(from: haystack)
    }

    static func sanitizeFileName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let last = trimmed.components(separatedBy: CharacterSet(charactersIn: "/\\:")).last ?? trimmed
        let cleaned = last.replacingOccurrences(of: "..", with: "_")
        return cleaned.isEmpty ? "download.bin" : cleaned
    }
}

// MARK: - Persisted archive sources

final class ArchiveSourceRecord: Object {
    @Persisted(primaryKey: true) var id: Int = 0
    @Persisted var url: String = ""
    @Persisted var kindRaw: String = "archiveItem"
    @Persisted var identifier: String?
    @Persisted var title: String = ""
    @Persisted var systemIndex: Int?
    @Persisted var filesData: Data?
    @Persisted var server: String?
    @Persisted var dir: String?
    @Persisted var d1: String?
    @Persisted var d2: String?
    @Persisted var createdAt: Date = Date()
    @Persisted var updatedAt: Date = Date()

    var kind: ArchiveSourceKind {
        ArchiveSourceKind(rawValue: kindRaw) ?? .archiveItem
    }

    func decodedFiles() -> [ArchiveStoredFile] {
        guard let filesData,
              let files = try? JSONDecoder().decode([ArchiveStoredFile].self, from: filesData) else {
            return []
        }
        return files
    }
}

enum ArchiveSourceStore {
    static func allSnapshots() -> [ArchiveSourceSnapshot] {
        let records = Database.realm.objects(ArchiveSourceRecord.self)
        let snapshots = records.map { record -> ArchiveSourceSnapshot in
            ArchiveSourceSnapshot(id: record.id,
                                  url: record.url,
                                  kind: record.kind,
                                  identifier: record.identifier,
                                  title: record.title,
                                  systemIndex: record.systemIndex,
                                  files: record.decodedFiles(),
                                  server: record.server,
                                  dir: record.dir,
                                  d1: record.d1,
                                  d2: record.d2,
                                  updatedAt: record.updatedAt)
        }
        return snapshots.sorted { lhs, rhs in
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
            return lhs.id > rhs.id
        }
    }

    static func snapshot(id: Int) -> ArchiveSourceSnapshot? {
        guard let record = Database.realm.object(ofType: ArchiveSourceRecord.self, forPrimaryKey: id) else { return nil }
        return ArchiveSourceSnapshot(id: record.id,
                                     url: record.url,
                                     kind: record.kind,
                                     identifier: record.identifier,
                                     title: record.title,
                                     systemIndex: record.systemIndex,
                                     files: record.decodedFiles(),
                                     server: record.server,
                                     dir: record.dir,
                                     d1: record.d1,
                                     d2: record.d2,
                                     updatedAt: record.updatedAt)
    }

    @discardableResult
    static func add(preview: ArchiveLinkPreview, systemIndex: Int?) -> ArchiveSourceSnapshot? {
        let realm = Database.realm
        let maxID = realm.objects(ArchiveSourceRecord.self).map { $0.id }.max() ?? 0
        let newID = max(PersistedKit.incrementID, maxID + 1)
        let filesData = try? JSONEncoder().encode(preview.files)
        let record = ArchiveSourceRecord()
        record.id = newID
        record.url = preview.originalURL
        record.kindRaw = preview.kind.rawValue
        record.identifier = preview.identifier
        record.title = preview.title
        record.systemIndex = systemIndex
        record.filesData = filesData
        record.server = preview.server
        record.dir = preview.dir
        record.d1 = preview.d1
        record.d2 = preview.d2
        record.createdAt = Date()
        record.updatedAt = Date()
        do {
            try realm.write {
                realm.add(record)
            }
        } catch {
            Log.error("[Archive] failed to add source: \(error)")
            return nil
        }
        NotificationCenter.default.post(name: .archiveSourcesChanged, object: nil)
        return snapshot(id: newID)
    }

    static func delete(id: Int) {
        let realm = Database.realm
        guard let record = realm.object(ofType: ArchiveSourceRecord.self, forPrimaryKey: id) else { return }
        try? realm.write {
            realm.delete(record)
        }
        NotificationCenter.default.post(name: .archiveSourcesChanged, object: nil)
    }

    static func refreshAll(completion: (() -> Void)? = nil) {
        let snapshots = allSnapshots().filter { snapshot in
            snapshot.kind != .direct && !(snapshot.identifier ?? "").isEmpty
        }
        guard !snapshots.isEmpty else {
            completion?()
            return
        }
        Task {
            for snapshot in snapshots {
                guard let identifier = snapshot.identifier else { continue }
                if let metadata = try? await ArchiveOrgClient.fetchMetadata(identifier: identifier) {
                    await MainActor.run {
                        applyMetadata(metadata,
                                      to: snapshot.id,
                                      kind: snapshot.kind,
                                      requestedPath: snapshot.kind == .archiveFile ? snapshot.files.first?.path : nil)
                    }
                }
            }
            await MainActor.run {
                NotificationCenter.default.post(name: .archiveSourcesChanged, object: nil)
                completion?()
            }
        }
    }

    static func refreshSource(id: Int, completion: @escaping (Bool) -> Void) {
        guard let sourceSnapshot = snapshot(id: id), let identifier = sourceSnapshot.identifier, sourceSnapshot.kind != .direct else {
            completion(false)
            return
        }
        Task {
            do {
                let metadata = try await ArchiveOrgClient.fetchMetadata(identifier: identifier)
                await MainActor.run {
                    applyMetadata(metadata,
                                  to: id,
                                  kind: sourceSnapshot.kind,
                                  requestedPath: sourceSnapshot.kind == .archiveFile ? sourceSnapshot.files.first?.path : nil)
                    NotificationCenter.default.post(name: .archiveSourcesChanged, object: nil)
                    completion(true)
                }
            } catch {
                await MainActor.run {
                    completion(false)
                }
            }
        }
    }

    private static func applyMetadata(_ metadata: ArchiveItemMetadata,
                                      to id: Int,
                                      kind: ArchiveSourceKind,
                                      requestedPath: String?) {
        let realm = Database.realm
        guard let record = realm.object(ofType: ArchiveSourceRecord.self, forPrimaryKey: id) else { return }
        let files: [ArchiveStoredFile]
        if kind == .archiveFile,
           let requestedPath,
           let match = metadata.files.first(where: { $0.name == requestedPath }) {
            files = [ArchiveStoredFile(itemFile: match)]
        } else {
            files = metadata.files
                .filter { ArchiveOrgClient.isROMFile($0.name) }
                .map { ArchiveStoredFile(itemFile: $0) }
        }
        guard !files.isEmpty else { return }
        let data = try? JSONEncoder().encode(files)
        try? realm.write {
            record.identifier = metadata.identifier
            record.filesData = data
            record.server = metadata.server
            record.dir = metadata.dir
            record.d1 = metadata.d1
            record.d2 = metadata.d2
            record.updatedAt = Date()
            if record.title.isEmpty { record.title = metadata.title }
        }
    }
}

// MARK: - Discover archive source adapter

enum DiscoverArchiveScanner {
    static func servers(from sources: [ArchiveSourceSnapshot]) -> [DiscoverServer] {
        sources.map { DiscoverServer(archiveSourceID: $0.id, name: $0.title) }
    }

    static func games(from sources: [ArchiveSourceSnapshot]) -> [DiscoverRemoteGame] {
        var result: [DiscoverRemoteGame] = []
        for source in sources {
            let overrideType: GameType? = {
                guard let index = source.systemIndex, System.allGameTypes.indices.contains(index) else { return nil }
                return System.allGameTypes[index]
            }()
            let serverID = -max(1, abs(source.id))
            let files = source.files
            var byStem: [String: [ArchiveStoredFile]] = [:]
            for file in files {
                let stem = (file.name as NSString).deletingPathExtension.lowercased()
                byStem[stem, default: []].append(file)
            }
            var consumed = Set<String>()

            for file in files where file.fileExtension == "cue" {
                let stem = (file.name as NSString).deletingPathExtension.lowercased()
                let siblings = byStem[stem] ?? [file]
                let companions = siblings.filter { ["bin", "img", "wav", "ogg", "mp3"].contains($0.fileExtension) }
                var sourceFiles: [DiscoverSourceFile] = []
                var total: Int64 = 0
                let primaryURL = source.downloadURL(for: file)
                sourceFiles.append(DiscoverSourceFile(name: file.name,
                                                       remotePath: file.path,
                                                       fileSize: file.size,
                                                       downloadURL: primaryURL,
                                                       alternateURLs: source.alternateURLs(for: file),
                                                       archiveItem: source.identifier,
                                                       archivePath: file.path))
                total += file.size
                for companion in companions where companion.path != file.path {
                    sourceFiles.append(DiscoverSourceFile(name: companion.name,
                                                          remotePath: companion.path,
                                                          fileSize: companion.size,
                                                          downloadURL: source.downloadURL(for: companion),
                                                          alternateURLs: source.alternateURLs(for: companion),
                                                          archiveItem: source.identifier,
                                                          archivePath: companion.path))
                    total += companion.size
                    consumed.insert(companion.path)
                }
                if let resolved = resolve(source: source, file: file, override: overrideType) {
                    let title = DiscoverPlatformResolver.cleanTitle(from: file.name)
                    result.append(DiscoverRemoteGame(id: "archive:\(source.id)|\(file.path)",
                                                     serverID: serverID,
                                                     serverName: source.title,
                                                     title: title,
                                                     gameType: resolved.gameType,
                                                     platformName: resolved.platformName,
                                                     relativePath: file.path,
                                                     sourceFiles: sourceFiles,
                                                     fileSize: total))
                }
                consumed.insert(file.path)
            }

            for file in files {
                if consumed.contains(file.path) { continue }
                if ["cue", "m3u", "ccd", "sub", "sbi"].contains(file.fileExtension) { continue }
                if file.fileExtension == "bin" {
                    let stem = (file.name as NSString).deletingPathExtension.lowercased()
                    if let siblings = byStem[stem], siblings.contains(where: { $0.fileExtension == "cue" }) { continue }
                }
                guard source.kind == .direct || overrideType != nil || ArchiveOrgClient.isROMFile(file.name) else { continue }
                guard let resolved = resolve(source: source, file: file, override: overrideType) else { continue }
                guard let url = source.downloadURL(for: file) else { continue }
                let title = DiscoverPlatformResolver.cleanTitle(from: file.name)
                let sourceFile = DiscoverSourceFile(name: file.name,
                                                    remotePath: file.path,
                                                    fileSize: file.size,
                                                    downloadURL: url,
                                                    alternateURLs: source.alternateURLs(for: file),
                                                    archiveItem: source.identifier,
                                                    archivePath: file.path)
                result.append(DiscoverRemoteGame(id: "archive:\(source.id)|\(file.path)",
                                                 serverID: serverID,
                                                 serverName: source.title,
                                                 title: title,
                                                 gameType: resolved.gameType,
                                                 platformName: resolved.platformName,
                                                 relativePath: file.path,
                                                 sourceFiles: [sourceFile],
                                                 fileSize: file.size))
            }
        }
        return result
    }

    private static func resolve(source: ArchiveSourceSnapshot,
                                file: ArchiveStoredFile,
                                override: GameType?) -> (gameType: GameType, platformName: String)? {
        let ext = file.fileExtension
        if let override {
            let name = override.localizedShortName
            return (override, name.isEmpty ? (ext.isEmpty ? "ROM" : ext.uppercased()) : name)
        }
        let type = GameType(fileExtension: ext)
        if type.rawValue != GameType.unknown.rawValue && type.rawValue != GameType.notSupport.rawValue {
            let name = type.localizedShortName
            return (type, name.isEmpty ? (ext.isEmpty ? "ROM" : ext.uppercased()) : name)
        }
        let haystack = "\(source.title) \(source.identifier ?? "") \(file.path)"
        if let inferred = DiscoverPlatformResolver.inferGameType(from: haystack) {
            let name = inferred.localizedShortName
            return (inferred, name.isEmpty ? (ext.isEmpty ? "ROM" : ext.uppercased()) : name)
        }
        if let resolved = DiscoverPlatformResolver.resolve(fileName: file.name, remotePath: haystack) {
            return resolved
        }
        if ["zip", "7z"].contains(ext) { return (.unknown, "Archive") }
        if ["iso", "chd", "bin", "img", "mdf", "nrg", "cso", "zso"].contains(ext) { return (.unknown, "Disc") }
        return (.unknown, ext.isEmpty ? "ROM" : ext.uppercased())
    }

    static func downloadRequests(for game: DiscoverRemoteGame) -> [ArchiveDownloadRequest]? {
        guard game.hasDirectDownloads else { return nil }
        var requests: [ArchiveDownloadRequest] = []
        for source in game.sourceFiles {
            guard let url = source.downloadURL else { return nil }
            let fileName = source.name.isEmpty ? (url.lastPathComponent) : source.name
            requests.append(ArchiveDownloadRequest(url: url,
                                                   alternateURLs: source.alternateURLs,
                                                   fileName: fileName,
                                                   expectedSize: source.fileSize > 0 ? source.fileSize : nil,
                                                   archiveItem: source.archiveItem,
                                                   archivePath: source.archivePath))
        }
        return requests.isEmpty ? nil : requests
    }
}
