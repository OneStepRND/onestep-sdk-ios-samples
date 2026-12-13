import SwiftUI

/// One screen that follows the model's phase. A real Clip would style each step;
/// this one keeps to what the SDK calls need.
struct ClipRecordingView: View {
    @ObservedObject var model: ClipRecordingModel
    let onFinish: (_ measurementId: UUID?, _ summaryUrl: String?) -> Void

    var body: some View {
        VStack(spacing: 24) {
            switch model.phase {
            case .getReady(let secondsLeft):
                Text("Put the phone in your pocket").font(.title3)
                Text("\(secondsLeft)").font(.system(size: 72, weight: .bold)).monospacedDigit()
                Button("Start now", action: model.skipCountdown)
                Button("Cancel", role: .cancel, action: model.cancel)
            case .recording:
                Text("Walk").font(.title3)
                Text(model.remainingText).font(.system(size: 56, weight: .bold)).monospacedDigit()
                Button("Stop early", role: .destructive, action: model.stopEarly)
            case .analyzing(let message):
                ProgressView(message)
            case .failed(let failure, _):
                Text(failure.message).multilineTextAlignment(.center)
                if failure.action != nil {
                    Button(failure.action == .continueFlow ? "Continue" : "Try again",
                           action: model.performFailureAction)
                        .buttonStyle(.borderedProminent)
                }
                Button("Close", role: .cancel, action: model.cancel)
            case .finished:
                ProgressView()
            }
        }
        .padding()
        .onAppear(perform: model.begin)
        // Single-parameter `onChange`: the zero-argument form is iOS 17+.
        .onChange(of: model.phase) { phase in
            if case .finished(let id, let url) = phase { onFinish(id, url) }
        }
    }
}
