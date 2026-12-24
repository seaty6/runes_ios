# RunesIOS

See [Rotary dial, Shortcuts, Linux import and live EMG](Documentation/Rotary.md) for this personal build.

Native iPhone client for Meta Neural Band connection, verified enrollment, built-in gesture reception, and background sessions. Requires **iOS 26 or later** and full **Xcode 26 or later with an iOS SDK supporting the connected phone**. The checked-in Xcode project opens directly; Python and project-generation tools are not required to build or run it.

This is the first implementation of the product's native connection and gesture pipeline. Hardware behavior, Meta sign-in, and screen-off delivery have **not yet been verified on an iPhone**. Background support is implemented using Core Bluetooth and a user-started Live Activity; it is not a promise of indefinite execution.

## Open and install

1. Install full Xcode and its iOS platform support. Command Line Tools alone cannot build this app. Launch Xcode once to finish installation. If needed select it with `sudo xcode-select --switch /Applications/Xcode.app/Contents/Developer`.
2. Open `RunesIOS.xcodeproj` and choose the **RunesIOS** scheme.
3. In Xcode Settings → Accounts, sign in to your Apple Account. Select your team in **Signing & Capabilities for both RunesIOS and RunesActivity**. If these bundle identifiers are unavailable, change the app identifier and give the extension the same prefix plus `.activity`.
4. Connect your iPhone, trust the Mac, and enable **Settings → Privacy & Security → Developer Mode** if prompted. Select the phone as the run destination and press Run. No App Store submission is required for local development.
5. A free Personal Team can be used for local development where supported; its short provisioning lifetime requires periodically rebuilding. Xcode will report any account/capability limitations.

The Simulator can run the interface but is not evidence of Bluetooth, pairing, or screen-off operation. This project deliberately has no simulated band or test-only runtime paths.

## Using the app

For an existing setup, select the band and choose **Import Linux or Mac setup**. See the [transfer instructions](Documentation/Rotary.md) before using Meta sign-in.

The ring on the home screen shows the connection state. Settings includes the rotary dial, raw EMG viewer, wrist selection and battery alerts.

While connected, **Settings → Wrist** changes the band's left/right wrist configuration and reads it back before showing the confirmed value. A rejected or unconfirmed change leaves the setting unknown and can be retried. This does not change ownership or mirror gesture mappings; motion combos still use the band's own axes.

The look follows the Mac app (`docs/design.md`) and is written up in `Documentation/StyleGuide.md`: monochrome, Geist (bundled under the OFL in `Resources/Fonts`), 6 px controls, 8 px panels, 200 ms motion, in matching light and dark; Settings → Appearance chooses Automatic, Light or Dark. Tokens live in `Views/Design/Theme.swift` and the shared parts beside it in `Views/Design/`; `RUNES_SNAPSHOT=style-guide` shows the whole library as a screen. Reduce Motion and Dynamic Type are respected. SwiftUI previews in `Views/Previews.swift` use fixed view states. In DEBUG builds, `RUNES_SNAPSHOT=<name>` shows one of those states for screenshots without starting the session. There is still no simulated band.

Tap Version five times in Settings to reveal the developer tools.

## Mappings

Use Gestures to edit profiles, individual actions and combos. Shortcuts receive a notification for manual launch when Runes is in the background.

### Personal Spotify app

Spotify actions use the shared Runes Spotify app by default. For a personal test app, register a **Web API** app in the [Spotify Developer Dashboard](https://developer.spotify.com/dashboard) and add the exact redirect URI `runes-spotify://callback`. Use your installed iOS bundle identifier if requested. Development mode requires the app owner's Premium subscription and access for the Spotify account signing in; see [Spotify's app access instructions](https://developer.spotify.com/documentation/web-api/concepts/quota-modes).

Set `SPOTIFY_CLIENT_ID = your_public_client_id` in your external `.xcconfig`, then build with that configuration. Only the public Client ID is needed; Runes uses PKCE without a client secret. An unset or empty value keeps the shared app. An invalid value reports a configuration error.

After installing a build for a different Spotify app, use **Connect Spotify** in a Spotify mapping action. Sign-ins are stored separately for each Client ID; switching apps preserves the previous app's credentials, and disconnecting only removes the current app's sign-in. Returning to a build with the shared default restores its existing sign-in. `Tests/SpotifyConfigurationTests.swift` covers configuration, token account separation, and PKCE request fields without signing in or accessing Keychain.

## Applications

The Apps screen, widget picker and deep links support Score and Reels.

**Score** keeps score for two to six players. A live game reserves its mapped gestures. Use Switch controls to temporarily return to regular mappings.

**Reels** opens Instagram's Reels page (instagram.com/reels) in a web view, moved through from the band. Instagram has no API for the Reels feed and iOS lets no app send touches to another, so this is Instagram's own website, signed in once inside Runes (its website data is kept, so it stays signed in; Reels settings can sign out). Each command runs a short script in the page (`ReelsScript`): next and previous scroll to the reel after or before, pause and sound act on the `<video>` nearest the middle, and like presses the nearest button labelled Like or Unlike. Defaults: swipe up for the next reel, swipe down for the one before, tap index to pause or play, double tap middle to like, tap and hold middle for sound. Each takes one gesture or a combo of finger and swipe steps. The gestures are Reels' only while its screen is in front and Runes is active (a web view doesn't play with the phone locked), and the screen stays awake. The page fills the screen: the bar is hidden, Instagram's tab bar under the reels hangs off the bottom edge (it comes back for comments and on other pages), and back, reload and settings sit over the reel. A script added to every page (`ReelsScript.keeper`) keeps the reel in the middle playing with sound, the others paused and the next one loading, and asks again for a reel that stops loading; Instagram's own sound button and the sound gesture still turn sound off. The web view is kept for the app's life and loaded as Applications opens once Reels has been used, so the screen opens on a playing reel. The scripts depend on Instagram's markup and have been checked signed out only; in DEBUG builds the page can be inspected from Safari → Develop.

The Score Live Activity displays game progress on the Lock Screen. When regular mappings are active, it displays band status.

The Home Screen widgets open one or both apps.

## Staying connected

- **Never gives up on ordinary errors.** Only an identity or ownership rejection (or OS pairing mismatch) turns auto-connect off, and so does the person pressing Disconnect. Transport, protocol and locked-Keychain errors back off 1, 2, 4, 8, 16, then 20 s indefinitely; each wait holds a background task so the timer can fire.
- **Pending connects, not timers.** When the link drops, the transport immediately leaves `CBCentralManager.connect()` pending, with `CBConnectPeripheralOptionEnableAutoReconnect`. A pending connect has no deadline, so the band reconnects whenever it returns, even while the app is suspended. Only setup steps after the link is up have a 60 s deadline. Background scans look for the advertised `FD5F` service, not `FEB8`.
- **Band pulse.** The subscription to `2D41DA7A`/`2D41DA7C` (see `Documentation/WakeTest.md`) is kept. If it stops for 30 s, the app shows a gentle "Gestures may pause while your phone is locked" with **Reconnect**.
- **Battery** comes from the standard battery service (`180F/2A19`, read + notify). **Hand** comes from the same `read_hand` RPC the Mac app uses; if the band rejects it twice, it is never asked again.
- **Gesture sequences.** The band numbers raw gestures and derived interactions with two separate counters. The journal now tracks each one separately. In the 2026-11-08 export, 2,368 "discontinuity" rows came from comparing the two counters; split per stream, 0 of 3,076 gestures were discontinuous.
- **Live Activity** is minimal (state only) and has no expiry reminder. It does not affect background execution and could be dropped.

### Band picker (AccessorySetupKit)

`Transport/AccessoryPicker.swift` implements the system picker but is **off by default**. Turn it on by adding `NSAccessorySetupKitSupports = [Bluetooth]` and `NSAccessorySetupBluetoothServices = [FD5F]` to Info.plist. Trade-off: on iOS 26 only AccessorySetupKit apps are relaunched after a force quit, but in that mode Core Bluetooth can only reach accessories chosen in the picker. That would likely break the Core Bluetooth link to the Mac (`Relay/`). Without the keys, onboarding uses the in-app scan.

## Import the Mac identity by QR

On the Mac, disconnect the band, then run `swift Tools/ShowMacIdentity.swift <Mac-device-ID>`. On iPhone, choose your band and pick **Use my Mac’s setup instead** (onboarding) or **Settings → Advanced → Use my Mac’s band setup**. The QR **contains the private authentication key**, so keep it out of screenshots. The imported identity replaces the saved one only after it authenticates.

## Journal

**Settings → Advanced → Export journal.** The journal is two rotating 2 MiB segments, excluded from backup and free of tokens and private keys. It records gestures, connection transitions, lifecycle, sanitized errors, battery, hand, pulse and per-stream sequence discontinuities.

## Command-line builds

With full Xcode installed, simulator compilation requires no team:

```sh
xcodebuild -project RunesIOS.xcodeproj -scheme RunesIOS -configuration Debug -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

For an unsigned device compilation:

```sh
xcodebuild -project RunesIOS.xcodeproj -scheme RunesIOS -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

To install a standalone signed build, select your phone, edit the scheme's **Run → Info → Build Configuration** to **Release**, uncheck **Debug executable**, then Run. Stop the Xcode session and launch Runes from the phone's Home Screen. It does not use a Mac development server. Keep the same bundle ID and signing team between rebuilds to preserve the phone's Keychain identity.

## Structure and provenance

- `RunesIOS/Protocol`: bounded protobuf/DataX decoding, AirShield records, mutual trust, RPC and gesture subscription.
- `RunesIOS/Transport`: Core Bluetooth and L2CAP stream I/O on the session run loop.
- `RunesIOS/Authentication`: Meta service exchange, isolated login, persisted ownership ceremony.
- `RunesIOS/Session`: connection lifecycle, observable UI adapter, typed gestures, and Live Activity management.
- `RunesIOS/Persistence`: protected Keychain identity storage and rotating local journal.
- `RunesIOS/Views`: connection, gestures, packet details, and diagnostics.
- `Shared` / `RunesActivity`: ActivityKit attributes and Lock Screen/Dynamic Island presentation.

Protocol reference: the installed **meta-neural-py 0.1.0a1** source, captured as SHA-256 entries in `Documentation/ProtocolReference.sha256`. The Swift implementation is a port of the required paths, not an official Meta mobile SDK. Third-party attribution is in `THIRD_PARTY_NOTICES.md`. No neighboring repository is needed at runtime or build time.

Use the checked-in Xcode project. The original project generator predates this fork.

## Checks

```sh
swiftc -module-cache-path /private/tmp/runes-swift-module-cache RunesIOS/Session/Models.swift RunesIOS/Protocol/Wire.swift RunesIOS/Persistence/IdentityStore.swift Tools/ConnectionPolicyTests.swift -o /private/tmp/runes-connection-policy-tests && /private/tmp/runes-connection-policy-tests
swiftc -module-cache-path /private/tmp/runes-swift-module-cache RunesIOS/Session/Models.swift RunesIOS/Session/BandStatus.swift RunesIOS/Protocol/Wire.swift RunesIOS/Persistence/IdentityStore.swift Tests/SessionPolicyTests.swift -o /private/tmp/runes-session-policy-tests && /private/tmp/runes-session-policy-tests
swiftc -module-cache-path /private/tmp/runes-swift-module-cache RunesIOS/Session/Models.swift RunesIOS/Protocol/Wire.swift RunesIOS/Persistence/IdentityStore.swift RunesIOS/Mappings/MappingModel.swift RunesIOS/Mappings/AirGesture.swift RunesIOS/Mappings/MappingEngine.swift Tests/MappingEngineTests.swift -o /private/tmp/runes-mapping-tests && /private/tmp/runes-mapping-tests
```

Run Tools/check-dial.sh for local checks. Score and trigger rule checks include compilation commands at the top of their test files.

Test Bluetooth, background operation and gestures on a physical phone.
