# Personal Runes build

## Connect an existing Air Gestures band

Use one wrist at a time. On the Linux computer, disconnect the chosen band from Air Gestures. Keep its owner and Bluetooth records. Make the band discoverable and select it on iPhone. Choose **Import Linux or Mac setup**. Avoid signing in with Meta or starting enrollment if you want to keep the existing owner.

In a private terminal in the project directory containing the Linux wrist wrapper, use the corresponding side.

    ./band left disconnect
    RunesIOS/Tools/linux-qr.py ./band left

The helper uses the existing export command and libqrencode. It briefly stages a private export in Linux shared memory and displays the owner credential on the alternate terminal screen for up to one minute. Scan only in Runes. Never send the code, put it in a screenshot, or use a recorded terminal. Screen clearing does not invalidate a copied credential.

The iPhone may ask for a Bluetooth bond. Import stages the identity in the Keychain before connecting. A 32-byte export carries only the host identity. Runes can authenticate the host in compatibility mode but cannot verify a band public key in that case. The 97-byte format also supplies the band public key for verification. Check the selected band. If authentication fails, preserve the Linux setup and inspect the connection status before attempting another enrollment.

## Set up the Model Y

While parked, go to **Settings → Tesla**, enter the VIN and choose **Pair with key card**. The app requests a driver key, which can authorize driving. Review the vehicle prompt and authorize with the key card, then tap Verify. The private key stays on the iPhone in its Keychain. To revoke access remove the key in the vehicle’s Locks settings. Use Connect saved key when returning. Starting a connection requires the phone to be unlocked.

Under **Gestures → Car**, index hold and turn adjusts the driver temperature. Middle hold and turn adjusts the passenger temperature. Each pinch reads both temperatures. The driver dial defaults to **Both zones**. Change it in Settings → Tesla. **Link if equal** links the driver dial only when the two starting setpoints match. For independent control, enable Split in the car and choose **Driver only**. The passenger dial preserves the driver setpoint. Driver temperature moves in 1°F steps and passenger temperature in 0.5°C steps. The driver dial spans 59–82°F and the passenger dial spans 15–28°C. A change of direction must persist for 160 ms.

Double-tap middle applies the selected seat and heat level from Settings → Tesla. The default is front left, low. Add a Seat heater off action to another gesture if desired. Double-tap index has an empty Apple Shortcut action. Enter the exact Shortcut name and allow notifications for tap-to-run delivery while locked. This build does not send a remote-start command directly.

## Set a dial

Each profile has two rotate rows in Gestures. Choose a temperature zone, car volume, foreground phone brightness, or Off. A dial owns the hold until disabled. Hold steady until ready, then turn. Sensitivity and direction are in Settings → Rotary dial. The first six degrees filter small movements. Car commands run while turning at up to five requests per second with one outstanding at a time. Slow vehicle responses over 500 ms stop the current dial. Release drops pending values. Already transmitted commands may complete later. The rate of physical changes must be checked on the actual car. Single-launch Shortcuts and phone volume are excluded from the dials.

**Settings → Diagnostics** shows the most recent 500 events. Filter by gesture, dial, command, Tesla or band. Freeze pauses display updates while logging continues. To test sensitivity, check the recognized finger and number of steps, then compare vehicle send and acknowledgment timestamps. These times measure app events and vehicle replies. Clear deletes the local event history.

## Power and diagnostics

The dial is opt-in. Its orientation request lasts only for a pinch, capped at 12 seconds. Other motion combos or Mac relay subscribers can independently request streams. For lowest demand leave only tap, swipe and hold mappings active.

**Settings → Raw EMG → Start live EMG** requests all eight channels for at most two minutes. It displays the latest half-second and does not write data. Each trace is centered at its own mean. Stop, leave the view, lock, or disconnect to release the viewer request.

## Build and verify

Run Tools/check-dial.sh with Swift available. On Mac use Tools/build-personal.sh with TEAM, DEVICE and BUNDLE in the environment. Keep BUNDLE stable across updates. The script runs synthetic tests and builds a signed Release app and extension with automatic provisioning. It checks both signatures, bundle IDs and device profiles, then archives build/Runes.ipa. Pass --install to deploy and launch the same app.

On hardware, test a stationary pinch, both directions, reversal, a lost release, foreground and locked Shortcut handoff, a disconnect and reconnect, and EMG start and stop. Verify that the Linux host can reconnect after disconnecting the phone.
