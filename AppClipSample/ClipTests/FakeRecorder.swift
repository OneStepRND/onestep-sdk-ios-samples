import Combine
import Foundation
import OneStepSDK

/// A hand-written stand-in for the SDK recorder. Tests push states through the
/// subjects and read back what the model asked the recorder to do.
final class FakeRecorder: OSTRecorderProtocol {
    // Current-value subjects, like the real recorder, so the model's dropFirst()
    // of the replayed value is exercised.
    let recorderSubject = CurrentValueSubject<OSTRecorderState, Never>(.idle)
    let analyzerSubject = CurrentValueSubject<OSTAnalyzerState, Never>(.idle)
    let stepsSubject = CurrentValueSubject<Int, Never>(0)
    let windowSubject = CurrentValueSubject<OSTRecordingWindow?, Never>(nil)

    private(set) var preparedFor: [OSTActivityType] = []
    private(set) var startCalls: [(activity: OSTActivityType, duration: Int?)] = []
    private(set) var stopCount = 0
    private(set) var resetCount = 0
    private(set) var analyzeCount = 0

    var recorderState: AnyPublisher<OSTRecorderState, Never> { recorderSubject.eraseToAnyPublisher() }
    var analyzerState: AnyPublisher<OSTAnalyzerState, Never> { analyzerSubject.eraseToAnyPublisher() }
    var stepsCount: AnyPublisher<Int, Never> { stepsSubject.eraseToAnyPublisher() }
    var recordingWindow: AnyPublisher<OSTRecordingWindow?, Never> { windowSubject.eraseToAnyPublisher() }

    func start(activityType: OSTActivityType, duration: Int?, userInputMetadata: OSTUserInputMetaData?,
               customMetadata: [String: OSTMixedType]?) {
        startCalls.append((activityType, duration))
    }

    func analyze() async -> OSTMotionMeasurement? {
        analyzeCount += 1
        return nil
    }

    func stop() { stopCount += 1 }
    func reset() { resetCount += 1 }
    func prepareForRecording() { preparedFor.append(.walk) }
    func prepareForRecording(for activityType: OSTActivityType) { preparedFor.append(activityType) }
}

extension OSTMotionMeasurement {
    static func fixture(
        id: UUID = UUID(),
        summaryUrl: String? = nil,
        error: OSTMeasurementError? = nil,
        resultState: Int? = 2,
        steps: Int? = nil
    ) -> OSTMotionMeasurement {
        OSTMotionMeasurement(
            id: id,
            status: .ANALYZED,
            error: error,
            result_state: resultState,
            timestamp: Date(),
            type: "walk",
            metadata: steps.map { OSTMeasurementMetadata(steps: $0) },
            summary_url: summaryUrl
        )
    }
}
