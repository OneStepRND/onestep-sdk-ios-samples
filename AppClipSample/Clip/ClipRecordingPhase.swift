import Foundation
import OneStepSDK

/// Why a walk did not end with a result, and what the failure screen's button does.
enum ClipRecordingFailure: Equatable {
    /// The sensors could not start, or the capture was interrupted and discarded.
    case recorderError
    /// The server analysed the walk and found nothing usable. `errorCode` is the
    /// measurement's `error.code` (1 no movement, 2 too short, 3 phone position,
    /// 4 too many turns, 8 no repetitive movement).
    case analysis(errorCode: Int?)
    /// Analysis is still running server-side after the SDK stopped polling.
    case analysisTakingTime
    /// No connectivity: the recording is stored on the device and syncs later.
    case offline
    case notAuthenticated
    case server

    enum Action: Equatable {
        /// Start the walk over.
        case restart
        /// Upload and analyse the recording already captured, again.
        case retryAnalysis
        /// Leave the flow, keeping the measurement id.
        case continueFlow
    }

    var message: String {
        switch self {
        case .recorderError: return "The recording was interrupted. Please try again."
        case .analysis: return "We couldn't analyse that walk. Walk at least 20 steps in a straight line."
        case .analysisTakingTime: return "Your results are still being processed."
        case .offline: return "You're offline. The recording is saved and will upload later."
        case .notAuthenticated: return "Please close and reopen the App Clip."
        case .server: return "There was a problem reaching the server."
        }
    }

    var action: Action? {
        switch self {
        case .recorderError, .analysis: return .restart
        case .server: return .retryAnalysis
        case .analysisTakingTime, .offline: return .continueFlow
        case .notAuthenticated: return nil
        }
    }
}

/// The recording flow as one value the screen switches over.
enum ClipRecordingPhase: Equatable {
    case getReady(secondsLeft: Int)
    case recording
    case analyzing(message: String)
    case failed(ClipRecordingFailure, measurementId: UUID?)
    /// Terminal. Both fields nil means the user cancelled.
    case finished(measurementId: UUID?, summaryUrl: String?)

    static func analyzingMessage(_ state: OSTAnalyzerState.OSTAnalyzingState) -> String {
        switch state {
        case .inProgress: return "Analyzing"
        case .generatingReport: return "Generating report"
        case .preparingResult: return "Preparing results"
        }
    }

    /// Maps the analyzer state onto a phase. `nil` for `.idle`, which carries no
    /// information (it is also what a fresh subscription replays).
    init?(analyzerState: OSTAnalyzerState) {
        switch analyzerState {
        case .idle:
            return nil
        case .analyzing(let state):
            self = .analyzing(message: Self.analyzingMessage(state))
        case .uploadedWithoutAnalysis(let measurement):
            self = .finished(measurementId: measurement.id, summaryUrl: measurement.nonBlankSummaryUrl)
        case .analyzedAndSavedSuccessfully(let measurement):
            // An empty analysis (`result_state` 0) of a walk with no steps is a
            // failure, keyed by the server's error code. An empty analysis that
            // still counted steps goes to the summary, as OneStepUIKit does.
            let isEmptyAnalysis = measurement.result_state?.rawValue == 0
            if isEmptyAnalysis, (measurement.metadata?.steps ?? 0) == 0 {
                self = .failed(.analysis(errorCode: measurement.error?.code), measurementId: measurement.id)
            } else {
                self = .finished(measurementId: measurement.id, summaryUrl: measurement.nonBlankSummaryUrl)
            }
        case .savedPendingSync(let measurement):
            self = .failed(.offline, measurementId: measurement.id)
        case .error(let error):
            switch error.error {
            case .analysisTakingTime: self = .failed(.analysisTakingTime, measurementId: nil)
            case .noInternetConnection: self = .failed(.offline, measurementId: nil)
            case .notAuthenticated: self = .failed(.notAuthenticated, measurementId: nil)
            case .generalError: self = .failed(.server, measurementId: nil)
            @unknown default: self = .failed(.server, measurementId: nil)
            }
        @unknown default:
            return nil
        }
    }

    static func failure(for error: OSTRecorderState.ErrorType) -> ClipRecordingFailure {
        switch error {
        case .notAuthenticated: return .notAuthenticated
        case .noInternetConnection: return .offline
        case .analysisTakingTime: return .analysisTakingTime
        case .generalError, .recordingInterrupted, .recorderNotCapturing: return .recorderError
        @unknown default: return .recorderError
        }
    }

    /// `mm:ss`, rounded up and clamped at zero.
    static func timerText(remaining: TimeInterval) -> String {
        let whole = max(0, Int(remaining.rounded(.up)))
        return String(format: "%02d:%02d", whole / 60, whole % 60)
    }
}

private extension OSTMotionMeasurement {
    var nonBlankSummaryUrl: String? {
        guard let url = summary_url, !url.isEmpty else { return nil }
        return url
    }
}
