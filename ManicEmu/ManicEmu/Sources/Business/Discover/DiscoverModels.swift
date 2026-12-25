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

    init?(service: ImportService) {
        guard service.type == .webdav,
              let scheme = service.scheme, !scheme.isEmpty,
              let host = service.host, !host.isEmpty else { return nil }
        self.id = service.id
        self.scheme = scheme
        self.host = host
        self.port = service.port
        self.path = service.path
        self.user = service.user
        self.password = service.password
        let detail = (service.detail ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if detail.isEmpty {
            var fallback = host
            if let port = service.port { fallback += ":\(port)" }
            if let path = service.path, !path.isEmpty { fallback += "/\(path)" }
            self.name = fallback
        } else {
            self.name = detail
        }
    }
}

struct DiscoverSourceFile: Hashable {
    let name: String
    let remotePath: String
    let fileSize: Int64
}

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
}

struct DiscoverScanResult {
    let games: [DiscoverRemoteGame]
    let truncated: Bool
    let failedServers: [String]
}
