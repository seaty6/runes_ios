# Personal Runes build

## Connect an existing Air Gestures band

Use one wrist at a time. On the Linux computer, disconnect the chosen band from Air Gestures. Keep its owner and Bluetooth records. Make the band discoverable and select it on iPhone. Choose **Import Linux or Mac setup**. Avoid signing in with Meta or starting enrollment if you want to keep the existing owner.

In a private terminal in the project directory containing the Linux wrist wrapper, use the corresponding side.

    ./band left disconnect
    RunesIOS/Tools/linux-qr.py ./band left

The helper uses the existing export command and libqrencode. It briefly stages a private export in Linux shared memory and displays the owner credential on the alternate terminal screen for up to one minute. Scan only in Runes. Never send the code, put it in a screenshot, or use a recorded terminal. Screen clearing does not invalidate a copied credential.

The iPhone may ask for a Bluetooth bond. Import stages the identity in the Keychain before connecting. A 32-byte export carries only the host identity. Runes can authenticate the host in compatibility mode but cannot verify a band public key in that case. The 97-byte format also supplies the band public key for verification. Check the selected band. If authentication fails, preserve the Linux setup and inspect the connection status before attempting another enrollment.

## Set a dial

In **Settings → Rotary dial** choose Index or Middle. Start with both shortcut fields empty. Hold a pinch until the dial is ready. Turn by at least six degrees, then release. The value stays between 0 and 100. The default is three degrees per point. A hold without a turn is sent to the regular mapping engine at release. Reserve the other finger for combos requiring immediate hold detection.

Enter a Shortcut name exactly. The main action receives the final absolute value once as text on release. Optionally select a second Shortcut for a net decrease. A turn that returns to the initial value does nothing. Left wrist selection mirrors direction. Use Reverse if needed.

To try this safely, create a Shortcut that shows Shortcut Input. Test first with the button in dial settings. For a percentage-based volume action, convert Shortcut Input to a number, divide by 100, then provide the result to Set Volume. Opening Shortcuts takes Runes out of the foreground. Return to Runes for direct launches. When Runes is in the background, allow notifications and tap the latest request to run after authentication. This requires user interaction. Existing web API mappings can make direct requests without launching another app.

## Power and diagnostics

The dial is opt-in. Its orientation request lasts only for a pinch, capped at 12 seconds. Other motion combos, workouts, or Mac relay subscribers can independently request streams. For lowest demand leave only tap, swipe and hold mappings active. Workouts in upstream Runes can record raw EMG during the workout.

**Settings → Raw EMG → Start live EMG** requests all eight channels for at most two minutes. It displays the latest half-second and does not write data. Each trace is centered at its own mean. Stop, leave the view, lock, or disconnect to release the viewer request. Existing workout recordings continue separately.

## Build and verify

Run Tools/check-dial.sh with Swift available. On Mac use Tools/build-personal.sh with TEAM, DEVICE and BUNDLE in the environment. Keep BUNDLE stable across updates. The script runs synthetic tests and builds a signed Release app and extension with automatic provisioning. It checks both signatures, bundle IDs and device profiles, then archives build/Runes.ipa. Pass --install to deploy and launch the same app.

On hardware, test a stationary pinch, both directions, reversal, a lost release, foreground and locked Shortcuts, a disconnect and reconnect, and EMG start and stop without a workout. Verify that the Linux host can reconnect after disconnecting the phone.
