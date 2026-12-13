import OneStepSDK
import XCTest
@testable import AppClipSampleClip

@MainActor
final class ClipRecordingModelTests: XCTestCase {
    private var recorder: FakeRecorder!
    private var model: ClipRecordingModel!

    override func setUp() {
        super.setUp()
        recorder = FakeRecorder()
        // A countdown that never advances on its own: tests skip it or replace it.
        model = ClipRecordingModel(recorder: recorder, duration: 20, countdownSeconds: 5,
                                   tick: { try? await Task.sleep(nanoseconds: .max) })
    }

    override func tearDown() {
        model.cancel() // ends a countdown still sleeping
        super.tearDown()
    }

    /// Waits for main-queue deliveries until `condition` holds, failing after 5s.
    private func waitUntil(_ message: String = "condition not met",
                           file: StaticString = #filePath, line: UInt = #line,
                           _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(5)
        while !condition() {
            guard Date() < deadline else { return XCTFail(message, file: file, line: line) }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    /// Lets pending main-queue deliveries run. Only for checking that something did NOT happen.
    private func settle() async {
        try? await Task.sleep(nanoseconds: 100_000_000)
    }

    /// Starts a recording and walks it to `.finishedRecording`.
    private func recordToTheEnd(id: UUID = UUID()) async {
        model.begin()
        model.skipCountdown()
        recorder.recorderSubject.send(.recording(uuid: id))
        recorder.recorderSubject.send(.finishedRecording)
        await waitUntil { self.recorder.analyzeCount == 1 }
    }

    func testBeginPreparesTheWalkBeforeAnyStart() {
        model.begin()
        XCTAssertEqual(recorder.preparedFor, [.walk])
        XCTAssertEqual(model.phase, .getReady(secondsLeft: 5))
        XCTAssertEqual(model.remainingText, "00:20")
        XCTAssertTrue(recorder.startCalls.isEmpty)
    }

    func testSkipCountdownStartsOneTimedWalk() {
        model.begin()
        model.skipCountdown()
        model.skipCountdown()
        XCTAssertEqual(model.phase, .recording)
        XCTAssertEqual(recorder.startCalls.count, 1)
        XCTAssertEqual(recorder.startCalls.first?.activity, .walk)
        XCTAssertEqual(recorder.startCalls.first?.duration, 20)
    }

    func testCountdownEndStartsTheRecorder() async {
        let instant = ClipRecordingModel(recorder: recorder, duration: 20, countdownSeconds: 3,
                                         tick: { await Task.yield() })
        instant.begin()
        await waitUntil { instant.phase == .recording }
        XCTAssertEqual(recorder.startCalls.count, 1)
    }

    /// The SDK's auto-stop ends a timed walk. The model must never call stop() itself.
    func testTheDeadlineIsLeftToTheSDK() async {
        await recordToTheEnd()
        XCTAssertEqual(recorder.stopCount, 0)
        XCTAssertEqual(recorder.analyzeCount, 1, "analyze() is the host's call, once the recording finished")
    }

    func testReplayedFinishedRecordingDoesNotTriggerAnalysis() async {
        recorder.recorderSubject.send(.finishedRecording) // left over from a previous run
        model.begin()
        model.skipCountdown()
        await settle()
        XCTAssertEqual(recorder.analyzeCount, 0)
    }

    func testSuccessfulAnalysisEndsTheFlowAndResetsTheRecorder() async {
        let id = UUID()
        await recordToTheEnd(id: id)
        recorder.analyzerSubject.send(.analyzing(state: .generatingReport))
        await waitUntil { self.model.phase == .analyzing(message: "Generating report") }
        recorder.analyzerSubject.send(.analyzedAndSavedSuccessfully(.fixture(id: id, summaryUrl: "https://s.example/1")))
        await waitUntil { self.model.phase == .finished(measurementId: id, summaryUrl: "https://s.example/1") }
        XCTAssertEqual(recorder.resetCount, 1)

        recorder.analyzerSubject.send(.error(type: .init(error: .generalError, message: "")))
        await settle()
        XCTAssertEqual(model.phase, .finished(measurementId: id, summaryUrl: "https://s.example/1"),
                       "events after the end change nothing")
    }

    func testOfflineKeepsTheMeasurementIdAndContinues() async {
        let id = UUID()
        await recordToTheEnd(id: id)
        recorder.analyzerSubject.send(.savedPendingSync(.fixture(id: id)))
        await waitUntil { self.model.phase == .failed(.offline, measurementId: id) }
        model.performFailureAction()
        XCTAssertEqual(model.phase, .finished(measurementId: id, summaryUrl: nil))
    }

    func testStopEarlyOnlyForwardsWhileRecording() {
        model.stopEarly()
        XCTAssertEqual(recorder.stopCount, 0)
        model.begin()
        model.skipCountdown()
        model.stopEarly()
        XCTAssertEqual(recorder.stopCount, 1)
    }

    func testCancelDuringCountdownResetsWithoutStarting() async {
        model.begin()
        model.cancel()
        XCTAssertEqual(model.phase, .finished(measurementId: nil, summaryUrl: nil))
        XCTAssertEqual(recorder.resetCount, 1, "reset() releases the keep-alive prepareForRecording armed")
        await settle()
        XCTAssertTrue(recorder.startCalls.isEmpty)
    }

    func testInterruptedRecordingFailsAndTryAgainRestarts() async {
        model.begin()
        model.skipCountdown()
        recorder.recorderSubject.send(.error(type: .init(error: .recordingInterrupted, message: "")))
        await waitUntil { self.model.phase == .failed(.recorderError, measurementId: nil) }

        model.performFailureAction()
        XCTAssertEqual(recorder.resetCount, 1)
        XCTAssertEqual(recorder.preparedFor.count, 2, "the new attempt prepares again")
        XCTAssertEqual(model.phase, .getReady(secondsLeft: 5))
        model.skipCountdown()
        XCTAssertEqual(recorder.startCalls.count, 2)
    }

    func testBeginIsIdempotentWithinAnAttempt() async {
        model.begin()
        model.begin()
        XCTAssertEqual(recorder.preparedFor.count, 1)
        model.skipCountdown()
        recorder.recorderSubject.send(.recording(uuid: UUID()))
        recorder.recorderSubject.send(.finishedRecording)
        await waitUntil { self.recorder.analyzeCount >= 1 }
        await settle()
        XCTAssertEqual(recorder.analyzeCount, 1, "a duplicate subscription would analyze twice")
    }

    func testRecorderChannelIsIgnoredOnceRecordingFinished() async {
        let id = UUID()
        await recordToTheEnd(id: id)
        recorder.recorderSubject.send(.error(type: .init(error: .generalError, message: "")))
        await settle()
        XCTAssertEqual(model.phase, .analyzing(message: "Analyzing"))
        recorder.analyzerSubject.send(.error(type: .init(error: .generalError, message: "")))
        await waitUntil { self.model.phase == .failed(.server, measurementId: id) }
        model.performFailureAction()
        await waitUntil("a server error retries the upload, not the walk") { self.recorder.analyzeCount == 2 }
    }

    func testRemainingTextFollowsTheRecordingWindow() async {
        model.begin()
        model.skipCountdown()
        // The SDK measures the window on CLOCK_MONOTONIC_RAW.
        let now = TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000
        recorder.windowSubject.send(OSTRecordingWindow(startedAt: now - 5, willEndAt: now + 15, startedAtWallClock: Date()))
        await waitUntil { self.model.remainingText == "00:15" }
    }
}
