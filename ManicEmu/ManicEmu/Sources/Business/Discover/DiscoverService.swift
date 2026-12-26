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

/// Discover-only Kingfisher cache. Disk 64 MB + memory 12 MB = 76 MB max,
/// safely under the 100 MB limit; does not touch the app-wide image cache.
enum DiscoverImageCache {
    static let shared: ImageCache = {
        let cache = ImageCache(name: "DiscoverImages")
        cache.diskStorage.config.sizeLimit = 64 * 1024 * 1024
        cache.memoryStorage.config.totalCostLimit = 12 * 1024 * 1024
        return cache
    }()
}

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

    private static let inferredAliases: [(String, GameType)] = [
        ("nintendo entertainment system", .nes), ("super nintendo", .snes), ("super famicom", .snes),
        ("playstation portable", .psp), ("playstation 2", .ps2), ("playstation", .ps1),
        ("game boy advance", .gba), ("gameboy advance", .gba), ("game boy color", .gbc), ("game boy", .gb),
        ("nintendo ds", .ds), ("nintendo 3ds", ._3ds), ("nintendo 64", .n64),
        ("sega genesis", .md), ("mega drive", .md), ("megadrive", .md), ("game gear", .gg),
        ("gamecube", .ngc), ("dreamcast", .dc), ("saturn", .ss), ("famicom", .nes),
        ("gba", .gba), ("gbc", .gbc), ("nds", .ds), ("3ds", ._3ds), ("snes", .snes), ("sfc", .snes),
        ("nes", .nes), ("ps2", .ps2), ("psp", .psp), ("ps1", .ps1), ("psx", .ps1),
        ("n64", .n64), ("ngc", .ngc), ("dc", .dc), ("ss", .ss), ("genesis", .md)
    ]

    /// Infer a console from an item title/identifier such as `ef_gba_no-intro_2024-02-21`.
    static func inferGameType(from text: String) -> GameType? {
        let normalized = text.lowercased()
            .replacingOccurrences(of: #"[^a-z0-9]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return nil }
        let tokens = Set(normalized.split(separator: " ").map { String($0) })
        for (alias, type) in inferredAliases {
            if alias.contains(" ") {
                if normalized.contains(alias) { return type }
            } else if tokens.contains(alias) {
                return type
            }
        }
        return nil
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
        return cleanTitleString(base)
    }

    static func cleanTitleString(_ raw: String) -> String {
        var title = raw.replacingOccurrences(of: "_", with: " ")
        title = title.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*[\)\]]"#, with: "", options: .regularExpression)
        title = title.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? raw : title
    }
}


extension DiscoverPlatformResolver {
    /// Case/accent/punctuation-insensitive title used to group duplicate versions.
    static func groupingTitleKey(from title: String) -> String {
        let folded = title.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive],
                                   locale: Locale(identifier: "en_US_POSIX"))
        let key = String(folded.filter { $0.isLetter || $0.isNumber })
        return key.isEmpty ? title.lowercased() : key
    }

    /// Region/edition/revision tags from parenthesised or bracketed filename text.
    /// e.g. "Pokemon Emerald (USA, Rev 1).gba" -> ["USA", "Rev 1"].
    static func versionTags(from fileName: String) -> [String] {
        let base = (fileName as NSString).deletingPathExtension
        guard let regex = try? NSRegularExpression(pattern: #"[\(\[\{]([^\)\]\}]+)[\)\]\}]"#) else { return [] }
        let ns = base as NSString
        var tags: [String] = []
        for match in regex.matches(in: base, range: NSRange(location: 0, length: ns.length)) {
            guard match.numberOfRanges > 1 else { continue }
            let inside = ns.substring(with: match.range(at: 1))
            let parts = inside
                .split(whereSeparator: { ",;+".contains($0) })
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            for part in parts {
                if !tags.contains(where: { $0.caseInsensitiveCompare(part) == .orderedSame }) {
                    tags.append(part)
                }
            }
        }
        return tags
    }
}

// MARK: - Duplicate grouping and version ordering

enum DiscoverVersionOrdering {
    /// Best default version first: preferred region, higher revision, cue/disc images over plain tracks.
    static func bestFirst(_ versions: [DiscoverRemoteGame]) -> [DiscoverRemoteGame] {
        versions.sorted { lhs, rhs in
            let leftScore = score(lhs)
            let rightScore = score(rhs)
            if leftScore != rightScore { return leftScore > rightScore }
            let nameOrder = lhs.fileName.localizedCaseInsensitiveCompare(rhs.fileName)
            if nameOrder != .orderedSame { return nameOrder == .orderedAscending }
            if lhs.serverID != rhs.serverID { return lhs.serverID < rhs.serverID }
            return lhs.relativePath.localizedCaseInsensitiveCompare(rhs.relativePath) == .orderedAscending
        }
    }

    private static func score(_ game: DiscoverRemoteGame) -> Int {
        var score = 0
        let tags = game.versionTags.map { $0.lowercased() }
        let haystack = (tags + [game.fileName.lowercased()]).joined(separator: " ")
        let prefersUS = Locale.prefersUS

        if haystack.contains("world") { score += 12 }
        if haystack.contains("usa") || haystack.contains("(u)") || haystack.contains("us,") {
            score += prefersUS ? 14 : 8
        }
        if haystack.contains("europe") || haystack.contains("eur") || haystack.contains("(e)") {
            score += prefersUS ? 8 : 14
        }
        if haystack.contains("japan") || haystack.contains("(j)") || haystack.contains("jp,") {
            score += 4
        }
        if haystack.contains("beta") || haystack.contains("proto") || haystack.contains("demo") || haystack.contains("sample") {
            score -= 20
        }
        if let revRange = haystack.range(of: #"rev(?:ision)?\s*([0-9]+)"#, options: .regularExpression) {
            let match = String(haystack[revRange])
            let digits = String(match.filter { $0.isNumber })
            if let rev = Int(digits) { score += min(rev, 5) }
        }
        switch game.fileExtension {
        case "cue": score += 3
        case "chd", "iso", "rvz", "wbfs", "nsp", "xci", "3ds", "cia": score += 2
        case "bin", "img": score += 1
        default: break
        }
        if game.sourceFiles.count > 1 { score += 1 }
        return score
    }
}

enum DiscoverGameGrouping {
    /// Group all versions by normalized title + console, across every server and directory.
    static func group(_ games: [DiscoverRemoteGame]) -> [DiscoverGameGroup] {
        var buckets: [String: [DiscoverRemoteGame]] = [:]
        for game in games {
            let titleKey = DiscoverPlatformResolver.groupingTitleKey(from: game.title)
            let key = "\(titleKey)|\(game.consoleKey)"
            buckets[key, default: []].append(game)
        }

        let groups: [DiscoverGameGroup] = buckets.map { entry in
            let ordered = DiscoverVersionOrdering.bestFirst(entry.value)
            let representative = ordered[0]
            return DiscoverGameGroup(id: entry.key,
                                     title: representative.title,
                                     gameType: representative.gameType,
                                     platformName: representative.platformName,
                                     versions: ordered)
        }
        return groups.sorted { lhs, rhs in
            let titleOrder = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
            if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
            return lhs.consoleTitle.localizedCaseInsensitiveCompare(rhs.consoleTitle) == .orderedAscending
        }
    }
}

// MARK: - Existing library ownership

enum DiscoverLibraryIndex {
    /// Snapshot existing non-deleted library titles/versions for checkmarks and duplicate-download prevention.
    /// Must be called on the main thread.
    static func snapshot() -> DiscoverLibrarySnapshot {
        let games = Database.realm.objects(Game.self).where { !$0.isDeleted }
        var groupKeys = Set<String>()
        var versionKeys = Set<String>()
        for game in games {
            guard let consoleKey = consoleKey(for: game) else { continue }
            var names: [String] = []
            let originalName = game.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !originalName.isEmpty { names.append(originalName) }
            if let alias = game.aliasName?.trimmingCharacters(in: .whitespacesAndNewlines), !alias.isEmpty {
                names.append(alias)
            }
            for name in names {
                let cleaned = DiscoverPlatformResolver.cleanTitleString(name)
                let groupKey = "\(DiscoverPlatformResolver.groupingTitleKey(from: cleaned))|\(consoleKey)"
                groupKeys.insert(groupKey)
                let versionKey = "\(DiscoverPlatformResolver.groupingTitleKey(from: name))|\(consoleKey)"
                versionKeys.insert(versionKey)
            }
        }
        return DiscoverLibrarySnapshot(groupKeys: groupKeys, versionKeys: versionKeys)
    }

    private static func consoleKey(for game: Game) -> String? {
        if game.gameType.rawValue != GameType.unknown.rawValue && game.gameType.rawValue != GameType.notSupport.rawValue {
            return "type:\(game.gameType.rawValue)"
        }
        if let resolved = DiscoverPlatformResolver.resolve(fileName: game.fileName, remotePath: game.fileName),
           resolved.gameType.rawValue != GameType.unknown.rawValue,
           resolved.gameType.rawValue != GameType.notSupport.rawValue {
            return "type:\(resolved.gameType.rawValue)"
        }
        return nil
    }
}

// MARK: - Console artwork

enum DiscoverArtwork {
    private static var badgeCache: [String: UIImage] = [:]

    /// Small light capsule with the app's bundled console wordmark (GameType.brandImage).
    static func consoleBadge(for gameType: GameType, size: CGSize = CGSize(width: 48, height: 20)) -> UIImage? {
        guard let brand = gameType.brandImage, brand.size.width > 0, brand.size.height > 0 else { return nil }
        let key = "\(gameType.rawValue)_\(Int(size.width))x\(Int(size.height))"
        if let cached = badgeCache[key] { return cached }

        let format = UIGraphicsImageRendererFormat()
        format.scale = ApplicationSceneDelegate.applicationScene?.screen.scale ?? 2
        format.opaque = false
        let rendered = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let rect = CGRect(origin: .zero, size: size)
            UIColor.white.withAlphaComponent(0.94).setFill()
            UIBezierPath(roundedRect: rect, cornerRadius: size.height * 0.3).fill()
            let inset = rect.insetBy(dx: 4, dy: 3.5)
            let ratio = min(inset.width / brand.size.width, inset.height / brand.size.height)
            let drawSize = CGSize(width: brand.size.width * ratio, height: brand.size.height * ratio)
            let drawRect = CGRect(x: rect.midX - drawSize.width / 2,
                                  y: rect.midY - drawSize.height / 2,
                                  width: drawSize.width,
                                  height: drawSize.height)
            brand.draw(in: drawRect)
        }
        badgeCache[key] = rendered
        return rendered
    }
}

// MARK: - Scanner

@MainActor
enum DiscoverWebDAVScanner {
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

            while !queue.isEmpty {
                if Task.isCancelled { break }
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
                            if !skippedDirectories.contains(lower) {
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

                    progress(DiscoverScanProgress(serversDone: index,
                                                  serversTotal: servers.count,
                                                  currentServer: server.name,
                                                  directoriesScanned: directoriesTotal,
                                                  gamesFound: allGames.count + serverGames.count,
                                                  newGames: parsed))
                } catch {
                    Log.debug("[Discover] scan failed \(server.name) \(node.path): \(error)")
                    if node.depth == 0 { failed.append(server.name) }
                }
            }

            allGames.append(contentsOf: serverGames)
        }

        return DiscoverScanResult(games: allGames, truncated: false, failedServers: failed)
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

    /// Build WebDAV authorized URLs/headers so the existing DownloadManager can queue them in Active Downloads.
    static func downloadRequests(game: DiscoverRemoteGame, server: DiscoverServer) throws -> (urls: [URL], fileNames: [String], headers: [String: String]?) {
        guard let client = makeClient(server) else { throw DiscoverDownloadError.invalidServer }
        var urls: [URL] = []
        var names: [String] = []
        var headers: [String: String]? = nil
        for source in game.sourceFiles {
            guard let request = client.authorizedRequest(path: source.remotePath, method: .get),
                  let url = request.url else {
                throw DiscoverDownloadError.invalidRequest
            }
            urls.append(url)
            names.append(source.name)
            if headers == nil { headers = request.allHTTPHeaderFields }
        }
        return (urls, names, headers)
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
    static func load(group: DiscoverGameGroup) async -> DiscoverEnrichment {
        async let metadata = loadMetadata(title: group.title)
        async let cover = loadCover(group: group)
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

    private static func loadCover(group: DiscoverGameGroup) async -> URL? {
        guard group.representative.hasConcreteGameType,
              group.gameType.rawValue != GameType.flash.rawValue else { return nil }
        let match = OnlineCoverManager.CoverMatch(gameType: group.gameType,
                                                  gameID: "discover:\(group.id)",
                                                  gameName: group.title,
                                                  fileExtension: group.fileExtension)
        return await withCheckedContinuation { (continuation: CheckedContinuation<URL?, Never>) in
            OnlineCoverManager.MatchOperation.searchCovers(coverMatch: match,
                                                            fetchOne: true,
                                                            persistentedTranslation: false,
                                                            isCallBackMain: false) { urls, _ in
                continuation.resume(returning: urls.first)
            }
        }
    }

    static func loadScreenshots(group: DiscoverGameGroup) async -> [URL] {
        guard group.representative.hasConcreteGameType,
              group.gameType.rawValue != GameType.flash.rawValue,
              group.gameType.rawValue != GameType.notSupport.rawValue else { return [] }
        let match = OnlineCoverManager.CoverMatch(gameType: group.gameType,
                                                  gameID: "discover-shots:\(group.id)",
                                                  gameName: group.title,
                                                  fileExtension: group.fileExtension)
        return await withCheckedContinuation { (continuation: CheckedContinuation<[URL], Never>) in
            OnlineCoverManager.searchScreenshots(coverMatch: match) { urls in
                continuation.resume(returning: urls)
            }
        }
    }

    private static func normalize(_ name: String) -> String {
        String(name.lowercased().filter { $0.isLetter || $0.isNumber })
    }
}
