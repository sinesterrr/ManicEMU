//
//  DiscoverModels.swift
//  ManicEmu
//
//  Personal fork: Discover tab models for browsing WebDAV ROM folders.
//  SPDX-License-Identifier: AGPL-3.0-or-later
//

import Foundation

struct DiscoverServer: Identifiable, Hashable {
    let id: Int
    let name: String
    let scheme: String
    let host: String
    let port: Int?
    let path: String?
    let user: String?
    let password: String?

    var isArchiveSource: Bool { scheme == "archive" }

    init(archiveSourceID: Int, name: String) {
        self.id = -max(1, abs(archiveSourceID))
        self.name = name
        self.scheme = "archive"
        self.host = "archive.org"
        self.port = nil
        self.path = nil
        self.user = nil
        self.password = nil
    }

    init?(service: ImportService) {
        guard service.type == .webdav,
              let scheme = service.scheme, !scheme.isEmpty,
              let host = service.host, !host.isEmpty else { return nil }
        self.id = service.id
        let detail = (service.detail ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if detail.isEmpty {
            var fallback = host
            if let port = service.port { fallback += ":\(port)" }
            if let path = service.path, !path.isEmpty { fallback += "/\(path)" }
            self.name = fallback
        } else {
            self.name = detail
        }
        self.scheme = scheme
        self.host = host
        self.port = service.port
        self.path = service.path
        self.user = service.user
        self.password = service.password
    }
}

struct DiscoverSourceFile: Hashable {
    let name: String
    let remotePath: String
    let fileSize: Int64
    let downloadURL: URL?
    let alternateURLs: [URL]
    let archiveItem: String?
    let archivePath: String?

    init(name: String,
         remotePath: String,
         fileSize: Int64,
         downloadURL: URL? = nil,
         alternateURLs: [URL] = [],
         archiveItem: String? = nil,
         archivePath: String? = nil) {
        self.name = name
        self.remotePath = remotePath
        self.fileSize = fileSize
        self.downloadURL = downloadURL
        self.alternateURLs = alternateURLs
        self.archiveItem = archiveItem
        self.archivePath = archivePath
    }
}

/// One downloadable file set: a single ROM or a .cue plus its track companions.
struct DiscoverRemoteGame: Identifiable, Hashable {
    let id: String
    let serverID: Int
    let serverName: String
    let title: String
    let gameType: GameType
    let platformName: String
    let relativePath: String
    let sourceFiles: [DiscoverSourceFile]
    let fileSize: Int64

    var fileName: String { sourceFiles.first?.name ?? (relativePath as NSString).lastPathComponent }
    var fileExtension: String { (fileName as NSString).pathExtension.lowercased() }
    var hasDirectDownloads: Bool {
        !sourceFiles.isEmpty && sourceFiles.allSatisfy { $0.downloadURL != nil }
    }
    var directDownloadURL: URL? {
        sourceFiles.compactMap { $0.downloadURL }.first
    }
    var versionTitle: String { (fileName as NSString).deletingPathExtension }
    var versionTags: [String] { DiscoverPlatformResolver.versionTags(from: fileName) }
    var versionShortLabel: String {
        let tags = versionTags
        if !tags.isEmpty {
            return tags.prefix(2).joined(separator: ", ")
        }
        return fileExtension.isEmpty ? versionTitle : fileExtension.uppercased()
    }

    /// Key matched against existing library Game.name / aliasName (includes region tags).
    var libraryVersionKey: String {
        "\(DiscoverPlatformResolver.groupingTitleKey(from: versionTitle))|\(consoleKey)"
    }

    var hasConcreteGameType: Bool {
        gameType.rawValue != GameType.unknown.rawValue && gameType.rawValue != GameType.notSupport.rawValue
    }

    var consoleKey: String {
        hasConcreteGameType ? "type:\(gameType.rawValue)" : "platform:\(platformName.lowercased())"
    }

    var consoleTitle: String {
        if hasConcreteGameType {
            let name = gameType.localizedShortName
            if !name.isEmpty { return name }
        }
        return platformName.isEmpty ? "ROM" : platformName
    }
}

/// A display card: duplicates of the same title on the same console are grouped here.
/// `versions` is ordered best-match first.
struct DiscoverGameGroup: Identifiable, Hashable {
    let id: String
    let title: String
    let gameType: GameType
    let platformName: String
    let versions: [DiscoverRemoteGame]

    var representative: DiscoverRemoteGame { versions[0] }
    var versionCount: Int { versions.count }
    var serverNames: [String] {
        var seen = Set<Int>()
        var names: [String] = []
        for version in versions where seen.insert(version.serverID).inserted {
            names.append(version.serverName)
        }
        return names
    }
    var serverSummary: String {
        if serverNames.count <= 1 { return serverNames.first ?? representative.serverName }
        return "\(serverNames.count) servers"
    }
    var consoleKey: String { representative.consoleKey }
    var consoleTitle: String { representative.consoleTitle }
    var fileExtension: String { representative.fileExtension }
    var fileSize: Int64 { representative.fileSize }
    var relativePath: String { representative.relativePath }
    var isDuplicateGroup: Bool { versions.count > 1 }

    /// Key matched against existing library Game titles (cleaned of region tags).
    var libraryGroupKey: String {
        let cleaned = DiscoverPlatformResolver.cleanTitleString(title)
        return "\(DiscoverPlatformResolver.groupingTitleKey(from: cleaned))|\(consoleKey)"
    }

    func matches(query: String) -> Bool {
        guard !query.isEmpty else { return true }
        let needle = query.lowercased()
        if title.lowercased().contains(needle) { return true }
        if platformName.lowercased().contains(needle) { return true }
        return versions.contains { version in
            version.fileName.lowercased().contains(needle)
                || version.serverName.lowercased().contains(needle)
                || version.relativePath.lowercased().contains(needle)
        }
    }
}

struct DiscoverConsoleOption: Hashable {
    let id: String
    let title: String
    let count: Int
    let gameType: GameType?
}

struct DiscoverLibrarySnapshot {
    let groupKeys: Set<String>
    let versionKeys: Set<String>

    func contains(group: DiscoverGameGroup) -> Bool {
        groupKeys.contains(group.libraryGroupKey)
    }

    func contains(version: DiscoverRemoteGame) -> Bool {
        versionKeys.contains(version.libraryVersionKey)
    }
}

struct DiscoverMetadata: Hashable {
    let displayName: String
    let developer: String
    let publisher: String
    let year: Int?
    let genre: String
    let overview: String
    let platform: String
    let esrb: String

    init(_ metadata: GameMetadata) {
        self.displayName = metadata.displayName
        self.developer = metadata.developer
        self.publisher = metadata.publisher
        self.year = metadata.releaseYear > 0 ? metadata.releaseYear : nil
        self.genre = metadata.genre
        self.overview = metadata.overview
        self.platform = metadata.platform
        self.esrb = metadata.esrpDisplay
    }
}

struct DiscoverEnrichment {
    var metadata: DiscoverMetadata?
    var coverURL: URL?
}

struct DiscoverScanProgress {
    let serversDone: Int
    let serversTotal: Int
    let currentServer: String
    let directoriesScanned: Int
    let gamesFound: Int
    let newGames: [DiscoverRemoteGame]
}

struct DiscoverScanResult {
    let games: [DiscoverRemoteGame]
    let truncated: Bool
    let failedServers: [String]
}
