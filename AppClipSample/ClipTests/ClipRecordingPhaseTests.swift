import OneStepSDK
import XCTest
@testable import AppClipSampleClip

final class ClipRecordingPhaseTests: XCTestCase {
    func testIdleCarriesNoPhase() {
        XCTAssertNil(ClipRecordingPhase(analyzerState: .idle))
    }

    func testAnalyzingMapsEachSubState() {
        XCTAssertEqual(ClipRecordingPhase(analyzerState: .analyzing(state: .inProgress)), .analyzing(message: "Analyzing"))
        XCTAssertEqual(ClipRecordingPhase(analyzerState: .analyzing(state: .generatingReport)), .analyzing(message: "Generating report"))
        XCTAssertEqual(ClipRecordingPhase(analyzerState: .analyzing(state: .preparingResult)), .analyzing(message: "Preparing results"))
    }

    func testSuccessFinishesWithTheSummaryUrlWhenThereIsOne() {
        let id = UUID()
        XCTAssertEqual(ClipRecordingPhase(analyzerState: .analyzedAndSavedSuccessfully(.fixture(id: id, summaryUrl: "https://s.example/a"))),
                       .finished(measurementId: id, summaryUrl: "https://s.example/a"))
        XCTAssertEqual(ClipRecordingPhase(analyzerState: .analyzedAndSavedSuccessfully(.fixture(id: id, summaryUrl: ""))),
                       .finished(measurementId: id, summaryUrl: nil))
    }

    func testEmptyAnalysisWithStepsStillFinishes() {
        let id = UUID()
        let measurement = OSTMotionMeasurement.fixture(id: id, summaryUrl: "https://s.example/1", resultState: 0, steps: 12)
        XCTAssertEqual(ClipRecordingPhase(analyzerState: .analyzedAndSavedSuccessfully(measurement)),
                       .finished(measurementId: id, summaryUrl: "https://s.example/1"))
    }

    func testEmptyAnalysisWithoutStepsFailsWithTheServerCode() throws {
        let error = try JSONDecoder().decode(OSTMeasurementError.self, from: Data(#"{"code":4,"message":"x"}"#.utf8))
        let id = UUID()
        let measurement = OSTMotionMeasurement.fixture(id: id, error: error, resultState: 0, steps: 0)
        XCTAssertEqual(ClipRecordingPhase(analyzerState: .analyzedAndSavedSuccessfully(measurement)),
                       .failed(.analysis(errorCode: 4), measurementId: id))
    }

    func testAnalyzerErrorsMap() {
        func phase(_ error: OSTAnalyzerState.OSTErrorType) -> ClipRecordingPhase? {
            ClipRecordingPhase(analyzerState: .error(type: .init(error: error, message: "")))
        }
        XCTAssertEqual(phase(.analysisTakingTime), .failed(.analysisTakingTime, measurementId: nil))
        XCTAssertEqual(phase(.noInternetConnection), .failed(.offline, measurementId: nil))
        XCTAssertEqual(phase(.notAuthenticated), .failed(.notAuthenticated, measurementId: nil))
        XCTAssertEqual(phase(.generalError), .failed(.server, measurementId: nil))
    }

    func testRecorderErrorsMap() {
        XCTAssertEqual(ClipRecordingPhase.failure(for: .notAuthenticated), .notAuthenticated)
        XCTAssertEqual(ClipRecordingPhase.failure(for: .noInternetConnection), .offline)
        XCTAssertEqual(ClipRecordingPhase.failure(for: .recordingInterrupted), .recorderError)
        XCTAssertEqual(ClipRecordingPhase.failure(for: .recorderNotCapturing), .recorderError)
        XCTAssertEqual(ClipRecordingPhase.failure(for: .generalError), .recorderError)
    }

    func testEachFailureHasTheExpectedAction() {
        XCTAssertEqual(ClipRecordingFailure.recorderError.action, .restart)
        XCTAssertEqual(ClipRecordingFailure.analysis(errorCode: 2).action, .restart)
        XCTAssertEqual(ClipRecordingFailure.server.action, .retryAnalysis)
        XCTAssertEqual(ClipRecordingFailure.offline.action, .continueFlow)
        XCTAssertEqual(ClipRecordingFailure.analysisTakingTime.action, .continueFlow)
        XCTAssertNil(ClipRecordingFailure.notAuthenticated.action)
    }

    func testTimerTextRoundsUpAndClampsAtZero() {
        XCTAssertEqual(ClipRecordingPhase.timerText(remaining: 20), "00:20")
        XCTAssertEqual(ClipRecordingPhase.timerText(remaining: 19.2), "00:20")
        XCTAssertEqual(ClipRecordingPhase.timerText(remaining: 0.4), "00:01")
        XCTAssertEqual(ClipRecordingPhase.timerText(remaining: -3), "00:00")
        XCTAssertEqual(ClipRecordingPhase.timerText(remaining: 75), "01:15")
    }
}
