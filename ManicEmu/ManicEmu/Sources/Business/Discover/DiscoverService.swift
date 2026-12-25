//
//  DiscoverService.swift
//  ManicEmu
//
//  Personal fork: WebDAV discovery scanner, metadata/cover lookup and download helper.
//  SPDX-License-Identifier: AGPL-3.0-or-later
//

import Foundation
import UIKit
import RealmSwift
import WebDavKit
import Kingfisher

// MARK: - Platform resolution

enum DiscoverPlatformResolver {
    private static let folderAliases: [String: GameType] = [
        "gba": .gba, "gameboyadvance": .gba, "game boy advance": .gba,
        "gbc": .gbc, "gameboycolor": .gbc, "game boy color": .gbc,
        "gb": .gb, "gameboy": .gb, "game boy": .gb,
        "nds": .ds, "ds": .ds, "nintendods": .ds, "nintendo ds": .ds,
        "nes": .nes, "famicom": .nes, "nintendo entertainment system": .nes,
        "fds": .fds, "famicom disk system": .fds,
        "snes": .snes, "sfc": .snes, "super nintendo": .snes, "super famicom": .snes,
        "n64": .n64, "nintendo64": .n64, "nintendo 64": .n64,
        "gc": .ngc, "ngc": .ngc, "gamecube": .ngc, "nintendo gamecube": .ngc,
        "wii": .wii, "nintendo wii": .wii,
        "wiiu": .wiiu, "wii u": .wiiu,
        "3ds": ._3ds, "nintendo3ds": ._3ds, "nintendo 3ds": ._3ds,
        "ps1": .ps1, "psx": .ps1, "playstation": .ps1, "playstation 1": .ps1,
        "ps2": .ps2, "playstation 2": .ps2, "playstation2": .ps2,
        "psp": .psp, "playstation portable": .psp,
        "psv": .psv, "psvita": .psv, "vita": .psv, "playstation vita": .psv,
        "dc": .dc, "dreamcast": .dc, "sega dreamcast": .dc,
        "ss": .ss, "saturn": .ss, "sega saturn": .ss,
        "md": .md, "genesis": .md, "megadrive": .md, "sega genesis": .md, "mega drive": .md,
        "mcd": .mcd, "segacd": .mcd, "sega cd": .mcd, "mega cd": .mcd,
        "32x": ._32x, "sega32x": ._32x, "sega 32x": ._32x,
        "gg": .gg, "gamegear": .gg, "game gear": .gg,
        "ms": .ms, "mastersystem": .ms, "master system": .ms, "sega master system": .ms,
        "sg1000": .sg1000, "sg-1000": .sg1000,
        "pce": .pce, "pcengine": .pce, "pc engine": .pce,
        "tg16": .turbografx_16, "turbografx16": .turbografx_16, "turbografx-16": .turbografx_16,
        "tgcd": .turbografx_cd, "turbografxcd": .turbografx_cd,
        "ngp": .ngp, "neogeopocket": .ngp, "neo geo pocket": .ngp,
        "ngpc": .ngpc, "neogeopocketcolor": .ngpc, "neo geo pocket color": .ngpc,
        "ws": .ws, "wonderswan": .ws, "wonder swan": .ws,
        "wsc": .wsc, "wonderswancolor": .wsc, "wonder swan color": .wsc,
        "vb": .vb, "virtualboy": .vb, "virtual boy": .vb,
        "arcade": .arcade, "mame": .arcade, "fbneo": .arcade, "fba": .arcade,
        "c64": .c64, "commodore64": .c64, "commodore 64": .c64,
        "amiga": .amiga, "commodoreamiga": .amiga, "commodore amiga": .amiga,
        "dos": .dos, "msdos": .dos, "ms-dos": .dos,
        "doom": .doom,
        "j2me": .j2me, "java": .j2me,
        "symbian": .symbian, "ngage": .symbian, "n-gage": .symbian,
        "xbox": .xbox,
        "xbox360": .xbox360, "xbox 360": .xbox360,
    ]

    private static let ignoredExtensions: Set<String> = [
        "m3u", "ccd", "sub", "sbi", "txt", "xml", "json", "dat", "log", "png", "jpg", "jpeg", "webp", "pdf"
    ]

    static func isGameExtension(_ ext: String) -> Bool {
        let lower = ext.lowercased()
        if lower.isEmpty || ignoredExtensions.contains(lower) { return false }
        if GameType.multiPlatformFileExtensions.contains(lower) { return true }
        let type = GameType(fileExtension: lower)
        return type.rawValue != GameType.notSupport.rawValue && type.rawValue != GameType.unknown.rawValue
    }

    static func resolve(fileName: String, remotePath: String) -> (gameType: GameType, platformName: String)? {
        let ext = (fileName as NSString).pathExtension.lowercased()
        guard isGameExtension(ext) else { return nil }

        let type = GameType(fileExtension: ext)
        if type.rawValue != GameType.unknown.rawValue && type.rawValue != GameType.notSupport.rawValue {
            let name = type.localizedShortName
            return (type, name.isEmpty ? ext.uppercased() : name)
        }

        let components = (remotePath as NSString).pathComponents
        for component in components.reversed() {
            let lower = component.lowercased()
                .replacingOccurrences(of: "_", with: " ")
                .replacingOccurrences(of: "-", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let mapped = folderAliases[lower] ?? folderAliases[lower.replacingOccurrences(of: " ", with: "")] {
                let name = mapped.localizedShortName
                return (mapped, name.isEmpty ? ext.uppercased() : name)
            }
        }

        if ["zip", "7z"].contains(ext) { return (.unknown, "Archive") }
        if ["iso", "chd", "bin", "img", "mdf", "nrg", "cso", "zso"].contains(ext) { return (.unknown, "Disc") }
        return (.unknown, ext.uppercased())
    }

    static func cleanTitle(from fileName: String) -> String {
        let base = (fileName as NSString).deletingPathExtension
        var title = base.replacingOccurrences(of: "_", with: " ")
        title = title.replacingOccurrences(of: #"\s*[\(\[][^)\]]*[\)\]]"#, with: "", options: .regularExpression)
        title = title.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? base : title
    }
}

// MARK: - Scanner

@MainActor
enum DiscoverWebDAVScanner {
    private static let maxDepth = 6
    private static let maxDirectoriesPerServer = 700
    private static let maxGamesPerServer = 8000

    private static let skippedDirectories: Set<String> = [
        "@eadir", "#recycle", "$recycle.bin", "system volume information",
        "bios", "firmware", "keys", "prod.keys", "saves", "save", "savestates",
        "states", "shaders", "screenshots", "covers", "media", "manuals",
        "patches", "mods", "config", "system", "systems"
    ]

    static func webDAVServers() -> [DiscoverServer] {
        let objects = Database.realm.objects(ImportService.self).where { !$0.isDeleted }
        return objects.compactMap { DiscoverServer(service: $0) }
    }

    private static func makeClient(_ server: DiscoverServer) -> WebDAV? {
        WebDAV(baseURL: server.scheme + "://" + server.host,
               port: server.port ?? (server.scheme == "http" ? 80 : 443),
               username: server.user,
               password: server.password,
               path: server.path)
    }

    static func scan(servers: [DiscoverServer],
                     progress: @escaping (DiscoverScanProgress) -> Void) async -> DiscoverScanResult {
        var allGames: [DiscoverRemoteGame] = []
        var truncated = false
        var failed: [String] = []
        var directoriesTotal = 0

        for (index, server) in servers.enumerated() {
            if Task.isCancelled { break }
            guard let client = makeClient(server) else {
                failed.append(server.name)
                continue
            }

            var queue: [(path: String, depth: Int)] = [("/", 0)]
            var visited = 0
            var seenPaths = Set<String>()
            var serverGames: [DiscoverRemoteGame] = []
            var serverTruncated = false

            while !queue.isEmpty {
                if Task.isCancelled { break }
                if visited >= maxDirectoriesPerServer || serverGames.count >= maxGamesPerServer {
                    serverTruncated = true
                    break
                }
                let node = queue.removeFirst()
                if !seenPaths.insert(node.path).inserted { continue }
                visited += 1
                directoriesTotal += 1

                do {
                    let entries = try await client.listFiles(atPath: node.path)
                    var files: [(name: String, path: String, size: Int64, ext: String)] = []

                    for entry in entries {
                        let name = entry.fileName
                        if name.isEmpty || name.hasPrefix(".") { continue }
                        if entry.isDirectory {
                            let lower = name.lowercased()
                            if node.depth < maxDepth, !skippedDirectories.contains(lower) {
                                queue.append((entry.path, node.depth + 1))
                            }
                        } else {
                            let ext = (name as NSString).pathExtension.lowercased()
                            guard !ext.isEmpty else { continue }
                            files.append((name, entry.path, Int64(entry.size), ext))
                        }
                    }

                    let parsed = gamesFrom(files: files, directoryPath: node.path, server: server)
                    serverGames.append(contentsOf: parsed)
                    if serverGames.count > maxGamesPerServer {
                        serverGames = Array(serverGames.prefix(maxGamesPerServer))
                        serverTruncated = true
                    }

                    progress(DiscoverScanProgress(serversDone: index,
                                                  serversTotal: servers.count,
                                                  currentServer: server.name,
                                                  directoriesScanned: directoriesTotal,
                                                  gamesFound: allGames.count + serverGames.count))
                } catch {
                    Log.debug("[Discover] scan failed \(server.name) \(node.path): \(error)")
                    if node.depth == 0 { failed.append(server.name) }
                }
            }

            if serverTruncated { truncated = true }
            allGames.append(contentsOf: serverGames)
        }

        return DiscoverScanResult(games: allGames, truncated: truncated, failedServers: failed)
    }

    private static func gamesFrom(files: [(name: String, path: String, size: Int64, ext: String)],
                                  directoryPath: String,
                                  server: DiscoverServer) -> [DiscoverRemoteGame] {
        guard !files.isEmpty else { return [] }

        var byStem: [String: [(name: String, path: String, size: Int64, ext: String)]] = [:]
        for file in files {
            let stem = (file.name as NSString).deletingPathExtension.lowercased()
            byStem[stem, default: []].append(file)
        }

        var games: [DiscoverRemoteGame] = []
        var consumed = Set<String>()

        // A .cue is the primary file for a redump-style multi-file disc; group its tracks.
        for file in files where file.ext == "cue" {
            guard let resolved = DiscoverPlatformResolver.resolve(fileName: file.name, remotePath: file.path) else { continue }
            let stem = (file.name as NSString).deletingPathExtension.lowercased()
            let siblings = byStem[stem] ?? [file]
            let companions = siblings.filter { ["bin", "img", "wav", "ogg", "mp3"].contains($0.ext) }
            var sources = [DiscoverSourceFile(name: file.name, remotePath: file.path, fileSize: file.size)]
            var totalSize = file.size
            for companion in companions {
                sources.append(DiscoverSourceFile(name: companion.name, remotePath: companion.path, fileSize: companion.size))
                totalSize += companion.size
                consumed.insert(companion.name)
            }
            if let game = makeGame(primary: file.name,
                                   path: file.path,
                                   sources: sources,
                                   size: totalSize,
                                   resolved: resolved,
                                   server: server) {
                games.append(game)
            }
            consumed.insert(file.name)
        }

        for file in files {
            if consumed.contains(file.name) { continue }
            if ["cue", "m3u", "ccd", "sub", "sbi"].contains(file.ext) { continue }
            // A .bin referenced by a .cue in the same folder is already part of that game.
            if file.ext == "bin" {
                let stem = (file.name as NSString).deletingPathExtension.lowercased()
                if let siblings = byStem[stem], siblings.contains(where: { $0.ext == "cue" }) { continue }
            }
            guard let resolved = DiscoverPlatformResolver.resolve(fileName: file.name, remotePath: file.path) else { continue }
            let sources = [DiscoverSourceFile(name: file.name, remotePath: file.path, fileSize: file.size)]
            if let game = makeGame(primary: file.name,
                                   path: file.path,
                                   sources: sources,
                                   size: file.size,
                                   resolved: resolved,
                                   server: server) {
                games.append(game)
            }
        }
        return games
    }

    private static func makeGame(primary: String,
                                 path: String,
                                 sources: [DiscoverSourceFile],
                                 size: Int64,
                                 resolved: (gameType: GameType, platformName: String),
                                 server: DiscoverServer) -> DiscoverRemoteGame? {
        let title = DiscoverPlatformResolver.cleanTitle(from: primary)
        guard !title.isEmpty else { return nil }
        return DiscoverRemoteGame(id: "\(server.id)|\(path)",
                                  serverID: server.id,
                                  serverName: server.name,
                                  title: title,
                                  gameType: resolved.gameType,
                                  platformName: resolved.platformName,
                                  relativePath: path,
                                  sourceFiles: sources,
                                  fileSize: size)
    }

    static func download(game: DiscoverRemoteGame, server: DiscoverServer) async throws -> [URL] {
        guard let client = makeClient(server) else { throw DiscoverDownloadError.invalidServer }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ManicDiscover-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var urls: [URL] = []
        do {
            for source in game.sourceFiles {
                try Task.checkCancellation()
                guard let request = client.authorizedRequest(path: source.remotePath, method: .get) else {
                    throw DiscoverDownloadError.invalidRequest
                }
                let (tempURL, response) = try await URLSession.shared.download(for: request)
                if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    throw DiscoverDownloadError.httpStatus(http.statusCode)
                }
                let safeName = source.name.replacingOccurrences(of: "/", with: "_")
                    .replacingOccurrences(of: ":", with: "_")
                let destination = directory.appendingPathComponent(safeName)
                if FileManager.default.fileExists(atPath: destination.path) {
                    try FileManager.default.removeItem(at: destination)
                }
                try FileManager.default.moveItem(at: tempURL, to: destination)
                urls.append(destination)
            }
            return urls
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }
}

enum DiscoverDownloadError: LocalizedError {
    case invalidServer
    case invalidRequest
    case httpStatus(Int)

    var errorDescription: String? {
        switch self {
        case .invalidServer: return "WebDAV server is no longer configured."
        case .invalidRequest: return "Could not build a WebDAV download request."
        case .httpStatus(let code): return "WebDAV server returned HTTP \(code)."
        }
    }
}

// MARK: - Lazy metadata and cover lookup

enum DiscoverEnrichmentLoader {
    static func load(game: DiscoverRemoteGame) async -> DiscoverEnrichment {
        async let metadata = loadMetadata(title: game.title)
        async let cover = loadCover(game: game)
        let resolvedMetadata = await metadata
        let resolvedCover = await cover
        return DiscoverEnrichment(metadata: resolvedMetadata, coverURL: resolvedCover)
    }

    private static func loadMetadata(title: String) async -> DiscoverMetadata? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let results = await Task.detached(priority: .utility) {
            GameMetadataKit.searchGameInfo(displayName: trimmed)
        }.value
        guard !results.isEmpty else { return nil }
        let normalized = normalize(trimmed)
        let best = results.first { normalize($0.displayName) == normalized || normalize($0.fullName) == normalized } ?? results.first
        return best.map { DiscoverMetadata($0) }
    }

    private static func loadCover(game: DiscoverRemoteGame) async -> URL? {
        guard game.gameType.rawValue != GameType.unknown.rawValue,
              game.gameType.rawValue != GameType.notSupport.rawValue,
              game.gameType.rawValue != GameType.flash.rawValue else { return nil }
        let match = OnlineCoverManager.CoverMatch(gameType: game.gameType,
                                                  gameID: "discover:\(game.id)",
                                                  gameName: game.title,
                                                  fileExtension: game.fileExtension)
        return await withCheckedContinuation { (continuation: CheckedContinuation<URL?, Never>) in
            OnlineCoverManager.MatchOperation.searchCovers(coverMatch: match,
                                                            fetchOne: true,
                                                            persistentedTranslation: false,
                                                            isCallBackMain: false) { urls, _ in
                continuation.resume(returning: urls.first)
            }
        }
    }

    private static func normalize(_ name: String) -> String {
        String(name.lowercased().filter { $0.isLetter || $0.isNumber })
    }
}
