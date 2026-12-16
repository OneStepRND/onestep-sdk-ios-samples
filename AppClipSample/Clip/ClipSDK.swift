import Foundation
import OneStepSDK
import OSLog

let log = Logger(subsystem: "com.example.OneStepAppClipSample", category: "clip")

/// SDK setup for an App Clip: `initialize` once per process, then identify the
/// patient. Recording needs both; `motionLab()` fails with `.notIdentified` until
/// `setPatient` has succeeded.
enum ClipSDK {
    enum SetupError: Error {
        case missingAPIKey
        case sdk(OSTError)
    }

    /// Initializes the SDK for an App Clip and identifies the patient.
    ///
    /// - `avoidEnablingLocationServices`: an App Clip cannot keep a location
    ///   session alive in the background, and asking for location in a Clip is a
    ///   prompt with nothing to show for it. The SDK then has no location
    ///   keep-alive; see https://github.com/OneStepRND/onestep-sdk-ios/blob/main/docs/APP-CLIP-INTEGRATION.md for what that means.
    /// - No `OneStep.registerBGTasks()`: App Clips cannot use BGTaskScheduler. The
    ///   SDK's background monitoring detects an App Clip and stays off by itself.
    @MainActor
    static func setUp(customerPatientId: String) async -> Result<Void, SetupError> {
        let configuration = OSTConfiguration(additionalConfigurations: [
            "avoidEnablingLocationServices": .bool(true),
        ])
        let initResult = OneStep.initialize(
            onAuthLost: { error in
                log.error("OneStep auth lost: \(String(describing: type(of: error)), privacy: .public)")
            },
            configuration: configuration
        )
        // `.alreadyInitialized` is expected when the Clip's UI is rebuilt without
        // the process restarting.
        if case .failure(let error) = initResult {
            if case .alreadyInitialized = error {} else { return .failure(.sdk(error)) }
        }

        let apiKey = Bundle.main.object(forInfoDictionaryKey: "ONESTEP_API_KEY") as? String ?? ""
        guard !apiKey.isEmpty else { return .failure(.missingAPIKey) }

        switch OneStep.shared() {
        case .failure(let error):
            return .failure(.sdk(error))
        case .success(let sdk):
            let result = await sdk.setPatient(
                apiKey: apiKey,
                customerPatientId: customerPatientId,
                identityVerification: nil
            )
            return result.map { _ in () }.mapError(SetupError.sdk)
        }
    }

    /// The recorder, once `setUp` has succeeded.
    static func recorder() -> Result<OSTRecorderProtocol, OSTError> {
        OneStep.shared().flatMap { $0.motionLab() }.map(\.recorder)
    }

    /// An opaque id for this Clip installation's patient. Never put PHI (a name,
    /// an email, an MRN) in a customer patient id.
    static func customerPatientId(defaults: UserDefaults = .standard) -> String {
        let key = "clipCustomerPatientId"
        if let existing = defaults.string(forKey: key) { return existing }
        let fresh = UUID().uuidString.lowercased()
        defaults.set(fresh, forKey: key)
        return fresh
    }
}
