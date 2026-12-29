//
//  DownloadBackground.swift
//  ManicEmu
//
//  Personal fork: keep Tiercel and Archive.org downloads running when Manic EMU
//  leaves the foreground. On iOS 26+ a BGContinuedProcessingTask gives the
//  Dynamic Island / notch progress UI (title, filename, progress, cancel);
//  when that is unavailable or expires, a silent audio session keeps the app
//  alive for a bounded grace period before pausing downloads cleanly.
//
//  SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

#if os(iOS)
import UIKit
import AVFoundation
import BackgroundTasks
import UserNotifications

final class DownloadBackground {
    static let shared = DownloadBackground()

    private var started = false
    private var active = false
    private var currentName = ""
    private var pausedDownloadsByBackground = false
    private var askedNotificationPermission = false
    private var logged = 0

    // iOS 26+ BGContinuedProcessingTask
    private var continued: AnyObject?
    private var continuedPending = false
    private var registeredIdentifier: String?

    // Fallback for earlier iOS / refused or expired continued-processing task
    private var graceSystemTask: UIBackgroundTaskIdentifier = .invalid
    private var graceDeadline: DispatchWorkItem?
    private var audioPlayer: AVAudioPlayer?
    private let maxBackgroundDownloadSeconds: TimeInterval = 60 * 60

    private init() {}

    private var isBackground: Bool { UIApplication.shared.applicationState != .active }

    private var taskIdentifier: String? {
        let permitted = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String] ?? []
        guard let wildcard = permitted.first(where: { $0.hasSuffix(".download.*") }) else { return nil }
        return String(wildcard.dropLast()) + "queue"
    }

    private func log(_ line: String) {
        guard logged < 64 else { return }
        logged += 1
        Log.debug("[bg-download] " + line)
    }

    private func onMain(_ block: @escaping () -> Void) {
        if Thread.isMainThread {
            block()
        } else {
            DispatchQueue.main.async(execute: block)
        }
    }

    /// Called once from AppDelegate.didFinishLaunching.
    func start() {
        onMain { [weak self] in
            guard let self, !self.started else { return }
            self.started = true
            let nc = NotificationCenter.default
            nc.addObserver(forName: R.NotificationName.BeginDownload, object: nil, queue: .main) { [weak self] _ in
                self?.requestSync()
            }
            nc.addObserver(forName: R.NotificationName.StopDownload, object: nil, queue: .main) { [weak self] _ in
                self?.requestSync()
            }
            nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                self?.enteredBackground()
            }
            nc.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                self?.becameActive()
            }
            nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] notification in
                self?.handleAudioInterruption(notification)
            }
            if #available(iOS 26.0, *) {
                _ = self.ensureContinuedRegistered()
            }
            // Let the UI scene finish connecting before touching DownloadManager.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.requestSync()
            }
        }
    }

    /// Called by DownloadManager / ArchiveDownloadCenter when tasks or progress change.
    func requestSync() {
        if Thread.isMainThread {
            syncActive()
        } else {
            DispatchQueue.main.async { [weak self] in self?.syncActive() }
        }
    }

    func syncActive() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.syncActive() }
            return
        }
        let wasActive = active
        if let info = DownloadManager.shared.currentBackgroundDownload {
            active = true
            let name = info.name.isEmpty ? "Download" : info.name
            currentName = name
            if !wasActive {
                requestNotificationPermission()
                log("started: \(name)")
            }
            if #available(iOS 26.0, *) {
                if continued == nil && !continuedPending {
                    submitContinued()
                }
                if let task = continued as? BGContinuedProcessingTask {
                    task.updateTitle("Downloading \(name)", subtitle: "Manic EMU download")
                    updateTaskProgress(task, done: info.completed, total: info.total)
                }
            }
            if isBackground && continued == nil && !continuedPending {
                _ = beginGraceIfNeeded()
            }
        } else if wasActive || active {
            active = false
            currentName = ""
            finishContinued(success: true)
            endGrace()
            if isBackground {
                notify("Download finished", body: "Open Manic EMU to import your files.")
            }
        }
    }

    // MARK: iOS 26 continued processing

    @available(iOS 26.0, *)
    private func updateTaskProgress(_ task: BGContinuedProcessingTask, done: Int64, total: Int64) {
        let expected = max(total, 1)
        if task.progress.totalUnitCount != expected {
            task.progress.totalUnitCount = expected
        }
        task.progress.completedUnitCount = min(max(done, 0), expected)
    }

    @available(iOS 26.0, *)
    @discardableResult
    private func ensureContinuedRegistered() -> Bool {
        guard let identifier = taskIdentifier else { return false }
        if registeredIdentifier == identifier { return true }
        let ok = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { [weak self] task in
            guard let task = task as? BGContinuedProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            DispatchQueue.main.async {
                self?.attachContinued(task)
            }
        }
        if ok {
            registeredIdentifier = identifier
        } else {
            log("register refused id-suffix=queue")
        }
        return ok
    }

    @available(iOS 26.0, *)
    private func submitContinued() {
        guard continued == nil, !continuedPending, let identifier = taskIdentifier else { return }
        guard ensureContinuedRegistered() else { return }
        let request = BGContinuedProcessingTaskRequest(
            identifier: identifier,
            title: "Downloading \(currentName.isEmpty ? "Download" : currentName)",
            subtitle: "Manic EMU download"
        )
        request.strategy = .fail
        do {
            try BGTaskScheduler.shared.submit(request)
            continuedPending = true
            log("continued-processing submitted")
        } catch {
            log("continued-processing refused")
        }
    }

    @available(iOS 26.0, *)
    private func attachContinued(_ task: BGContinuedProcessingTask) {
        continuedPending = false
        continued = task
        task.progress.totalUnitCount = 1
        task.expirationHandler = { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                self.log("continued-processing expired")
                self.finishContinued(success: false)
                if self.isBackground, DownloadManager.shared.currentBackgroundDownload != nil {
                    if self.beginGraceIfNeeded() {
                        self.log("continuing with background grace")
                        return
                    }
                    self.log("could not keep running; pausing downloads")
                }
                self.pauseDownloadsForBackground()
                self.notify("Download paused", body: "Open Manic EMU to continue downloading.")
            }
        }
        log("continued-processing running")
        if let info = DownloadManager.shared.currentBackgroundDownload {
            task.updateTitle("Downloading \(info.name.isEmpty ? "Download" : info.name)", subtitle: "Manic EMU download")
            updateTaskProgress(task, done: info.completed, total: info.total)
        } else {
            finishContinued(success: true)
        }
    }

    private func finishContinued(success: Bool) {
        continuedPending = false
        if #available(iOS 26.0, *), let task = continued as? BGContinuedProcessingTask {
            task.setTaskCompleted(success: success)
            log("continued-processing completed success=\(success ? 1 : 0)")
        }
        continued = nil
    }

    // MARK: Background grace (audio keepalive + system task)

    private func enteredBackground() {
        guard active else { return }
        if #available(iOS 26.0, *), continued != nil || continuedPending { return }
        _ = beginGraceIfNeeded()
    }

    @discardableResult
    private func beginGraceIfNeeded() -> Bool {
        guard isBackground, active else { return false }
        if graceSystemTask == .invalid && audioPlayer == nil {
            graceSystemTask = UIApplication.shared.beginBackgroundTask(withName: "Manic EMU download") { [weak self] in
                DispatchQueue.main.async {
                    guard let self else { return }
                    if self.graceSystemTask != .invalid {
                        UIApplication.shared.endBackgroundTask(self.graceSystemTask)
                        self.graceSystemTask = .invalid
                    }
                    if self.audioPlayer != nil && self.active && self.isBackground {
                        return
                    }
                    self.log("background time over; pausing downloads")
                    self.pauseDownloadsForBackground()
                    self.notify("Download paused", body: "Open Manic EMU to continue downloading.")
                    self.endGrace()
                }
            }
        }
        startAudioKeepAliveIfNeeded()
        if audioPlayer != nil || graceSystemTask != .invalid {
            scheduleGraceDeadlineIfNeeded()
            return true
        }
        return false
    }

    private func scheduleGraceDeadlineIfNeeded() {
        guard graceDeadline == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.log("download background limit reached; pausing downloads")
            self.pauseDownloadsForBackground()
            self.notify("Download paused", body: "Open Manic EMU to continue downloading.")
            self.endGrace()
        }
        graceDeadline = work
        DispatchQueue.main.asyncAfter(deadline: .now() + maxBackgroundDownloadSeconds, execute: work)
    }

    private func endGrace() {
        graceDeadline?.cancel()
        graceDeadline = nil
        if graceSystemTask != .invalid {
            UIApplication.shared.endBackgroundTask(graceSystemTask)
            graceSystemTask = .invalid
        }
        audioPlayer?.stop()
        audioPlayer = nil
    }

    private func startAudioKeepAliveIfNeeded() {
        if let player = audioPlayer {
            if !player.isPlaying { _ = player.play() }
            return
        }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, options: [.mixWithOthers])
            try session.setActive(true)
            let player = try AVAudioPlayer(data: Self.silentWAVData())
            player.numberOfLoops = -1
            player.volume = 0.01
            player.prepareToPlay()
            guard player.play() else {
                log("silent audio refused")
                return
            }
            audioPlayer = player
            log("silent audio keep-alive started")
        } catch {
            log("silent audio failed")
        }
    }

    private func handleAudioInterruption(_ notification: Notification) {
        guard let info = notification.userInfo,
              let typeValue = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue),
              type == .ended else { return }
        guard isBackground, active else { return }
        if #available(iOS 26.0, *), continued != nil { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        startAudioKeepAliveIfNeeded()
    }

    private func becameActive() {
        endGrace()
        if pausedDownloadsByBackground {
            pausedDownloadsByBackground = false
            DownloadManager.shared.resumeAfterBackground()
        }
        requestSync()
    }

    private func pauseDownloadsForBackground() {
        active = false
        currentName = ""
        if DownloadManager.shared.pauseForBackground() {
            pausedDownloadsByBackground = true
        }
    }

    // MARK: Notifications

    private func requestNotificationPermission() {
        guard !askedNotificationPermission else { return }
        askedNotificationPermission = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { [weak self] granted, _ in
            DispatchQueue.main.async {
                self?.log("notifications granted=\(granted ? 1 : 0)")
            }
        }
    }

    private func notify(_ title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(
            identifier: "manicemu.download.\(UUID().uuidString)",
            content: content,
            trigger: nil
        ))
    }

    /// One second of silent mono 8 kHz 16-bit PCM WAV. Played at low volume so
    /// iOS keeps the background-audio slot alive while the download queue runs.
    private static func silentWAVData() -> Data {
        let sampleRate: UInt32 = 8_000
        let sampleCount: UInt32 = 8_000
        let dataSize: UInt32 = sampleCount * 2
        var data = Data()
        func appendASCII(_ text: String) {
            data.append(contentsOf: Array(text.utf8))
        }
        func appendLE32(_ value: UInt32) {
            var v = value.littleEndian
            withUnsafeBytes(of: &v) { data.append(contentsOf: Array($0)) }
        }
        func appendLE16(_ value: UInt16) {
            var v = value.littleEndian
            withUnsafeBytes(of: &v) { data.append(contentsOf: Array($0)) }
        }
        appendASCII("RIFF")
        appendLE32(36 + dataSize)
        appendASCII("WAVE")
        appendASCII("fmt ")
        appendLE32(16)
        appendLE16(1)
        appendLE16(1)
        appendLE32(sampleRate)
        appendLE32(sampleRate * 2)
        appendLE16(2)
        appendLE16(16)
        appendASCII("data")
        appendLE32(dataSize)
        data.append(Data(count: Int(dataSize)))
        return data
    }
}
#else
/// tvOS/watchOS: downloads have no background-audio/notch support; no-op shim.
final class DownloadBackground {
    static let shared = DownloadBackground()
    private init() {}
    func start() {}
    func requestSync() {}
    func syncActive() {}
}
#endif
