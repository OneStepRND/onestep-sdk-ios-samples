import StoreKit
import SwiftUI

@main
struct ClipApp: App {
    @StateObject private var model = ClipModel()

    var body: some Scene {
        WindowGroup {
            ClipRootView(model: model)
                // An App Clip is launched from an invocation URL (App Clip Code,
                // NFC tag, QR code, Safari banner). Read it here.
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                    model.handleInvocation(url: activity.webpageURL)
                }
                .task { await model.setUp() }
        }
    }
}

/// App-level state: SDK setup, and the walk in progress.
@MainActor
final class ClipModel: ObservableObject {
    enum Status: Equatable {
        case settingUp
        case ready
        case failed(String)
    }

    @Published private(set) var status: Status = .settingUp
    @Published var recording: ClipRecordingModel?
    @Published private(set) var lastResult: String?

    func setUp() async {
        switch await ClipSDK.setUp(customerPatientId: ClipSDK.customerPatientId()) {
        case .success:
            status = .ready
        case .failure(.missingAPIKey):
            status = .failed("Set ONESTEP_API_KEY in Config/Local.xcconfig.")
        case .failure(.sdk(let error)):
            status = .failed("SDK setup failed: \(error)")
        }
    }

    /// The invocation URL can carry whatever the experience needs, such as a
    /// site or a campaign. Keep patient identity out of it: the URL is visible
    /// to anyone who scans the code.
    func handleInvocation(url: URL?) {
        guard let url else { return }
        log.debug("Invoked with path \(url.path, privacy: .private)")
    }

    func startWalk() {
        switch ClipSDK.recorder() {
        case .success(let recorder):
            recording = ClipRecordingModel(recorder: recorder, duration: 20)
        case .failure(let error):
            status = .failed("Recorder unavailable: \(error)")
        }
    }

    func finish(measurementId: UUID?, summaryUrl: String?) {
        recording = nil
        switch (measurementId, summaryUrl) {
        case (nil, nil): lastResult = nil
        case (_, let url?): lastResult = "Done. Summary: \(url)"
        case (.some, nil): lastResult = "Recorded. The result will be ready later."
        }
    }
}

struct ClipRootView: View {
    @ObservedObject var model: ClipModel
    @State private var showsFullAppOverlay = false

    var body: some View {
        VStack(spacing: 24) {
            Text("OneStep App Clip sample").font(.title2.bold())
            switch model.status {
            case .settingUp:
                ProgressView("Setting up…")
            case .failed(let message):
                Text(message).foregroundStyle(.red).multilineTextAlignment(.center)
            case .ready:
                Button("Start a 20-second walk", action: model.startWalk)
                    .buttonStyle(.borderedProminent)
                if let result = model.lastResult {
                    Text(result).font(.footnote).multilineTextAlignment(.center)
                    Button("Get the full app") { showsFullAppOverlay = true }
                }
            }
        }
        .padding()
        // Offers the full app once the Clip has done its job.
        .appStoreOverlay(isPresented: $showsFullAppOverlay) {
            SKOverlay.AppClipConfiguration(position: .bottom)
        }
        .fullScreenCover(item: $model.recording) { recording in
            ClipRecordingView(model: recording) { id, url in
                model.finish(measurementId: id, summaryUrl: url)
            }
        }
    }
}

extension ClipRecordingModel: Identifiable {
    nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }
}
