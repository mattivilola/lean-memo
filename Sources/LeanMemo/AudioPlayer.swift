// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AVFoundation
import AudioToolbox
import LeanMemoCore
import LeanMemoUI

/// Plays a session's `audio.m4a` (left channel the microphone, right channel the call) at a chosen speed, optionally one side only.
///
/// The graph is player node → time-pitch unit → matrix mixer → main mixer. The matrix mixer routes the left channel, the right
/// channel or both to both ears; the time-pitch unit changes speed without changing pitch and is bypassed at normal speed.
/// The engine runs only while playing and the position timer only while playing in a visible window, so an idle player costs nothing.
@MainActor
final class AudioPlayer {
    private static let positionInterval: TimeInterval = 0.1
    private static let matrixMixer = AudioComponentDescription(
        componentType: kAudioUnitType_Mixer, componentSubType: kAudioUnitSubType_MatrixMixer,
        componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)

    enum PlayerError: Error { case unreadable }

    let state: PlaybackState
    /// Exposed for tests, which render the graph offline.
    let engine = AVAudioEngine()

    private let node = AVAudioPlayerNode()
    private let timePitch = AVAudioUnitTimePitch()
    private var matrix: AVAudioUnit?
    private var file: AVAudioFile?
    private var sessionID: Int64?
    private var duration: TimeInterval = 0
    /// The file position at which the node's timeline began; the playhead is this plus the node's player time.
    private var startSeconds: TimeInterval = 0
    /// The playhead while not playing.
    private var heldPosition: TimeInterval = 0
    private var isPlaying = false
    private var balance = PlaybackState.Balance.both
    private var generation = 0
    private var loadToken = 0
    private var timer: Timer?
    private var configurationObserver: (any NSObjectProtocol)?

    /// While false the position is not published; it catches up when the window is visible again.
    var isVisible = true {
        didSet {
            guard isVisible != oldValue else { return }
            updateTimer()
            publish()
        }
    }

    init(state: PlaybackState) {
        self.state = state
        engine.attach(node)
        engine.attach(timePitch)
        timePitch.bypass = true
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            // The output device changed or went away: stay where we are and let the person press play.
            MainActor.assumeIsolated { self?.pause() }
        }
    }

    isolated deinit {
        timer?.invalidate()
        if let configurationObserver { NotificationCenter.default.removeObserver(configurationObserver) }
    }

    // MARK: Loading

    /// Opens the audio of a session, replacing whatever was loaded. A later call supersedes one still waiting.
    func load(url: URL, sessionID: Int64) async throws {
        unload()
        loadToken += 1
        let token = loadToken
        let file: AVAudioFile
        do {
            file = try AVAudioFile(forReading: url)
        } catch {
            throw PlayerError.unreadable
        }
        let matrix = try await matrixUnit()
        guard token == loadToken else { return }
        let input = file.processingFormat
        guard let output = AVAudioFormat(standardFormatWithSampleRate: input.sampleRate, channels: 2), input.channelCount > 0 else {
            throw PlayerError.unreadable
        }
        engine.connect(node, to: timePitch, format: input)
        engine.connect(timePitch, to: matrix, format: input)
        engine.connect(matrix, to: engine.mainMixerNode, format: output)
        self.file = file
        self.sessionID = sessionID
        duration = Double(file.length) / input.sampleRate
        schedule(from: 0)
        publish()
    }

    private func matrixUnit() async throws -> AVAudioUnit {
        if let matrix { return matrix }
        let unit = try await AVAudioUnit.instantiate(with: Self.matrixMixer, options: [.loadInProcess])
        if let matrix { return matrix }
        engine.attach(unit)
        matrix = unit
        return unit
    }

    /// Stops playback and lets go of the file.
    func unload() {
        loadToken += 1
        generation += 1
        node.stop()
        engine.stop()
        file = nil
        sessionID = nil
        duration = 0
        startSeconds = 0
        heldPosition = 0
        isPlaying = false
        updateTimer()
        publish()
    }

    // MARK: Transport

    func play() {
        guard file != nil else { return }
        if heldPosition >= duration - 0.05 { seek(to: 0) }
        do {
            try engine.start()
        } catch {
            AppLog.app.error("starting playback failed: \(String(describing: error), privacy: .public)")
            return
        }
        applyRouting()
        node.play()
        isPlaying = true
        updateTimer()
        publish()
    }

    func pause() {
        guard isPlaying else { return }
        heldPosition = playhead()
        isPlaying = false
        node.pause()
        engine.pause()
        updateTimer()
        publish()
    }

    func toggle() {
        if isPlaying { pause() } else { play() }
    }

    /// Moves the playhead, immediately; the player keeps playing or stays paused.
    func seek(to seconds: TimeInterval) {
        guard file != nil else { return }
        let target = min(max(seconds, 0), duration)
        node.stop()
        schedule(from: target)
        if isPlaying { node.play() }
        publish()
    }

    func skip(by seconds: TimeInterval) {
        seek(to: position + seconds)
    }

    func play(from seconds: TimeInterval) {
        seek(to: seconds)
        if !isPlaying { play() }
    }

    var position: TimeInterval { isPlaying ? playhead() : heldPosition }

    // MARK: Speed and balance

    func setSpeed(_ speed: Double) {
        timePitch.rate = Float(speed)
        timePitch.bypass = speed == 1
        state.setSpeed(speed)
    }

    func setBalance(_ balance: PlaybackState.Balance) {
        self.balance = balance
        state.setBalance(balance)
        if engine.isRunning { applyRouting() }
    }

    /// Sets the matrix mixer's crosspoints. Only a running (initialised) unit takes parameters, so this runs after every start.
    private func applyRouting() {
        guard let unit = matrix?.audioUnit, let channels = file?.processingFormat.channelCount else { return }
        let inputs = Int(channels)
        for channel in UInt32(0)..<2 {
            AudioUnitSetParameter(unit, kMatrixMixerParam_Volume, kAudioUnitScope_Output, channel, 1, 0)
        }
        for input in 0..<inputs {
            AudioUnitSetParameter(unit, kMatrixMixerParam_Volume, kAudioUnitScope_Input, UInt32(input), 1, 0)
            for output in 0..<2 {
                let volume = Self.volume(from: input, to: output, of: inputs, balance: balance)
                AudioUnitSetParameter(unit, kMatrixMixerParam_Volume, kAudioUnitScope_Global, UInt32(input) << 16 | UInt32(output), volume, 0)
            }
        }
        AudioUnitSetParameter(unit, kMatrixMixerParam_Volume, kAudioUnitScope_Global, 0xFFFF_FFFF, 1, 0)
    }

    /// Both: each channel to its own ear (a mono file to both). Me: the left channel to both ears. Others: the right channel to both.
    /// A mono file holds only the microphone, so "Others" is silent.
    static func volume(from input: Int, to output: Int, of inputs: Int, balance: PlaybackState.Balance) -> Float {
        switch balance {
        case .both: inputs == 1 || input == output ? 1 : 0
        case .me: input == 0 ? 1 : 0
        case .others: inputs > 1 && input == 1 ? 1 : 0
        }
    }

    // MARK: Position

    private func schedule(from seconds: TimeInterval) {
        guard let file else { return }
        generation += 1
        let token = generation
        startSeconds = seconds
        heldPosition = seconds
        let startFrame = min(AVAudioFramePosition(seconds * file.processingFormat.sampleRate), file.length)
        let frames = AVAudioFrameCount(file.length - startFrame)
        guard frames > 0 else { return }
        node.scheduleSegment(file, startingFrame: startFrame, frameCount: frames, at: nil, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in self?.playbackEnded(token) }
        }
    }

    private func playbackEnded(_ token: Int) {
        guard token == generation, isPlaying else { return }
        isPlaying = false
        heldPosition = duration
        node.stop()
        engine.pause()
        updateTimer()
        publish()
    }

    private func playhead() -> TimeInterval {
        guard let nodeTime = node.lastRenderTime, nodeTime.isSampleTimeValid || nodeTime.isHostTimeValid,
            let playerTime = node.playerTime(forNodeTime: nodeTime), playerTime.sampleRate > 0 else {
            return startSeconds
        }
        return min(startSeconds + max(Double(playerTime.sampleTime), 0) / playerTime.sampleRate, duration)
    }

    /// The end is also noticed here, so it does not depend on the engine reporting that the last buffer was played.
    private func tick() {
        if isPlaying, duration > 0, playhead() >= duration {
            playbackEnded(generation)
        } else {
            publish()
        }
    }

    private func updateTimer() {
        let shouldRun = isPlaying && isVisible
        if shouldRun, timer == nil {
            let timer = Timer(timeInterval: Self.positionInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            timer.tolerance = Self.positionInterval * 0.2
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } else if !shouldRun {
            timer?.invalidate()
            timer = nil
        }
    }

    private func publish() {
        guard isVisible else { return }
        state.update(sessionID: sessionID, isPlaying: isPlaying, position: position, duration: duration)
    }
}
