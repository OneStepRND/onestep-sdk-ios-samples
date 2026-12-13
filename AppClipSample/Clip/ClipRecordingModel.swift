import Combine
import Foundation
import OneStepSDK

/// One timed walk, driven directly on the SDK's recorder:
/// get ready → recording (the SDK stops itself at `duration`) → analyzing → done.
///
/// The calls an App Clip host owns, in order (https://github.com/OneStepRND/onestep-sdk-ios/blob/main/docs/APP-CLIP-INTEGRATION.md):
/// 1. `prepareForRecording(for:)` when the get-ready screen appears — the last
///    moment the app is sure to be in the foreground.
/// 2. `start(activityType:duration:…)` at "Go".
/// 3. Nothing at the deadline: the SDK's auto-stop calls `stop()` itself.
/// 4. `analyze()` once `recorderState` reaches `.finishedRecording`. It is never
///    automatic.
/// 5. `reset()` when the flow ends or restarts.
@MainActor
final class ClipRecordingModel: ObservableObject {
    @Published private(set) var phase: ClipRecordingPhase
    @Published private(set) var remainingText: String

    let duration: Int
    private let countdownSeconds: Int
    private let recorder: OSTRecorderProtocol
    /// Waits one countdown second. Injected so tests don't depend on wall-clock time.
    private let tick: () async -> Void

    private var recorderCancellables = Set<AnyCancellable>()
    private var analyzerCancellable: AnyCancellable?
    private var windowTicker: AnyCancellable?
    private var countdownTask: Task<Void, Never>?
    private var window: OSTRecordingWindow?
    private var measurementId: UUID?
    private var hasStartedRecorder = false
    /// One `begin()` per attempt; a re-fired `onAppear` is a no-op.
    private var hasBegun = false
    /// Set on `.finishedRecording`. After it the recorder channel is ignored: the
    /// SDK can echo an `analyze()` failure there too, and that belongs to the
    /// analyzer channel's mapping (retry the upload), not the recorder's (restart).
    private var hasFinishedRecording = false
    private var hasEnded = false

    init(
        recorder: OSTRecorderProtocol,
        duration: Int = 20,
        countdownSeconds: Int = 5,
        tick: @escaping () async -> Void = { try? await Task.sleep(nanoseconds: 1_000_000_000) }
    ) {
        self.recorder = recorder
        self.tick = tick
        self.duration = duration
        self.countdownSeconds = countdownSeconds
        phase = .getReady(secondsLeft: countdownSeconds)
        remainingText = ClipRecordingPhase.timerText(remaining: TimeInterval(duration))
    }

    // MARK: - Get ready

    func begin() {
        guard !hasEnded, !hasBegun else { return }
        hasBegun = true
        // Requests background time and the display hold while the app is certainly
        // on screen. An App Clip has no other keep-alive.
        recorder.prepareForRecording(for: .walk)
        subscribeToRecorder()
        countdownTask = Task { [weak self] in
            guard let self else { return }
            var secondsLeft = countdownSeconds
            while secondsLeft > 0 {
                await tick()
                guard !Task.isCancelled else { return }
                secondsLeft -= 1
                if secondsLeft > 0 { phase = .getReady(secondsLeft: secondsLeft) }
            }
            startRecorder()
        }
    }

    /// "Start now": skip what is left of the countdown.
    func skipCountdown() {
        countdownTask?.cancel()
        startRecorder()
    }

    /// Close on get ready or on a failure screen.
    func cancel() {
        countdownTask?.cancel()
        end(with: .finished(measurementId: nil, summaryUrl: nil))
    }

    // MARK: - Recording

    private func startRecorder() {
        guard !hasStartedRecorder, !hasEnded else { return }
        hasStartedRecorder = true
        phase = .recording
        // No `isIdleTimerDisabled` here: since 2.2.0 the SDK keeps the display
        // awake for the measurement itself.
        recorder.start(
            activityType: .walk,
            duration: duration,
            userInputMetadata: nil,
            customMetadata: nil
        )
        windowTicker = Timer.publish(every: 0.25, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in self?.updateRemaining() }
    }

    /// The user ends the walk early. Not for the deadline: a timed recording is
    /// stopped by the SDK, and a host timer calling `stop()` at the same moment
    /// is the race older SDKs reported as `.recorderNotCapturing`.
    func stopEarly() {
        guard hasStartedRecorder, phase == .recording else { return }
        recorder.stop()
    }

    private func subscribeToRecorder() {
        // Both publishers replay their current value on subscription. Drop it, so
        // a previous recording's `.finishedRecording` never leaks into this one.
        recorder.recorderState
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in self?.handle(state) }
            .store(in: &recorderCancellables)
        recorder.recordingWindow
            .receive(on: DispatchQueue.main)
            .sink { [weak self] window in
                guard let self, hasStartedRecorder else { return }
                self.window = window
                updateRemaining()
            }
            .store(in: &recorderCancellables)
    }

    private func handle(_ state: OSTRecorderState) {
        guard hasStartedRecorder, !hasFinishedRecording, !hasEnded else { return }
        switch state {
        case .idle:
            break
        case .recording(let uuid):
            measurementId = uuid
        case .finishedRecording:
            hasFinishedRecording = true
            windowTicker = nil
            remainingText = ClipRecordingPhase.timerText(remaining: 0)
            analyze()
        case .error(let error):
            // `.recordingInterrupted` lands here when the capture was truncated —
            // typically reported on return to the app, not at the deadline.
            log.error("Recorder error \(error.error.rawValue, privacy: .public)")
            windowTicker = nil
            phase = .failed(ClipRecordingPhase.failure(for: error.error), measurementId: measurementId)
        @unknown default:
            break
        }
    }

    private func updateRemaining() {
        guard let window else { return }
        remainingText = ClipRecordingPhase.timerText(remaining: window.remaining())
    }

    // MARK: - Analyzing

    private func analyze() {
        phase = .analyzing(message: ClipRecordingPhase.analyzingMessage(.inProgress))
        analyzerCancellable = recorder.analyzerState
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                guard let self, !hasEnded, let next = ClipRecordingPhase(analyzerState: state) else { return }
                switch next {
                case .finished:
                    end(with: next)
                case .failed(let failure, nil):
                    // Analyzer errors don't carry the id; `.recording(uuid:)` gave it.
                    phase = .failed(failure, measurementId: measurementId)
                default:
                    phase = next
                }
            }
        Task { [recorder] in _ = await recorder.analyze() }
    }

    // MARK: - Failure actions

    func performFailureAction() {
        guard case .failed(let failure, let id) = phase else { return }
        switch failure.action {
        case .retryAnalysis:
            analyze()
        case .restart:
            restart()
        case .continueFlow:
            end(with: .finished(measurementId: id, summaryUrl: nil))
        case nil:
            break
        }
    }

    private func restart() {
        analyzerCancellable = nil
        recorderCancellables.removeAll()
        windowTicker = nil
        recorder.reset()
        window = nil
        measurementId = nil
        hasStartedRecorder = false
        hasFinishedRecording = false
        hasBegun = false
        phase = .getReady(secondsLeft: countdownSeconds)
        remainingText = ClipRecordingPhase.timerText(remaining: TimeInterval(duration))
        begin()
    }

    // MARK: - End

    private func end(with terminal: ClipRecordingPhase) {
        guard !hasEnded else { return }
        hasEnded = true
        windowTicker = nil
        analyzerCancellable = nil
        recorderCancellables.removeAll()
        // Releases the keep-alive `prepareForRecording` armed, even when the user
        // left before recording anything.
        recorder.reset()
        phase = terminal
    }
}
