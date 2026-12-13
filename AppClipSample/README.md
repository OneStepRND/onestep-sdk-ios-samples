# AppClipSample

An App Clip that records a 20-second walk with `OneStepSDK` and shows the result. It uses the SDK directly, without OneStep UIKit, and links nothing else.

Read the [App Clip integration guide](https://github.com/OneStepRND/onestep-sdk-ios/blob/main/docs/APP-CLIP-INTEGRATION.md) first. It explains who stops the recording, when to call `analyze()`, what keeps a recording running in an App Clip, and when a recording is discarded.

## What's here

| Path | What it is |
|---|---|
| `Clip/ClipSDK.swift` | `initialize` with `avoidEnablingLocationServices`, then `setPatient` |
| `Clip/ClipRecordingModel.swift` | The recording calls in order: `prepareForRecording(for:)`, `start`, no `stop()` at the deadline, `analyze()` after `.finishedRecording`, then `reset()` |
| `Clip/ClipRecordingPhase.swift` | Maps `analyzerState` and recorder errors to screens and retry actions |
| `ClipTests/` | Unit tests that drive the model with a fake recorder, so no device or API key is needed |
| `HostApp/` | The stub full app the App Clip ships inside |
| `project.yml` | [XcodeGen](https://github.com/yonaskolb/XcodeGen) spec for `AppClipSample.xcodeproj` |

The sample depends on the `-core` build of the SDK (`X.Y.Z-core`), which has no HealthKit references. App Clips can't use HealthKit.

## Run it

1. Create `Config/Local.xcconfig` (it is gitignored):

   ```
   DEVELOPMENT_TEAM = <your team id>
   APP_BUNDLE_ID = <your app's bundle id>
   ONESTEP_API_KEY = <the API key OneStep issued you>
   ```

2. Open `AppClipSample.xcodeproj`, select the `AppClipSampleClip` scheme, and run it on a device. Motion data doesn't work in the simulator.

To test with an invocation URL, set `_XCAppClipURL` in the scheme's environment variables. To use a real domain, replace `appclips:example.com` in `project.yml` and regenerate. The entitlements files are generated from `project.yml`, so edit the spec, not the files.

## Tests

```
xcodebuild test -project AppClipSample.xcodeproj -scheme AppClipSampleClip \
  -destination 'platform=iOS Simulator,name=iPhone 16' CODE_SIGNING_ALLOWED=NO
```

Run them, and build the `AppClipSampleHost` scheme the same way, after every change to the sample or its SDK pin.
