import SwiftUI

/// The full app the App Clip ships inside. The App Store requires every App Clip
/// to have one; this example keeps it empty so the Clip stays the subject.
@main
struct HostApp: App {
    var body: some Scene {
        WindowGroup {
            Text("OneStep App Clip example — host app")
                .padding()
        }
    }
}
