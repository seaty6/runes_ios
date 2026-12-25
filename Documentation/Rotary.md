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

Double-tap middle applies the selected seat and heat level from Settings → Tesla. The default is front left, low. Add a Seat heater off action to another gesture if desired. Double-tap index has an empty Apple Shortcut action. Enter the exact Shortcut name and allow notifications for tap-to-run delivery while locked. To authorize driving directly over Bluetooth, choose Tesla → Vehicle → Authorize remote drive. This requires confirmation in the foreground.

## Configure Tesla commands

Open a gesture, choose Add action, then select a category under Tesla. You can also edit an existing Tesla action. Settings → Tesla holds shared values for the seat, heater level, charge limit, charging current, daily charging time, departure time, and HomeLink coordinates. Editing a setting stores a preference. Triggering a mapping sends the command. Vehicle equipment and permissions determine which actions work.

Requests marked with a hand require confirmation in Runes within 15 seconds. Valet mode prompts for a four-digit PIN each time. A cancelled or expired request is dropped. Confirm the result on the vehicle, especially for climate keeper modes.

## Set a dial

Each profile has three rotate rows in Gestures. Thumb tap, double tap, hold, and hold + rotate start unassigned. Thumb release is available in spells. Check Diagnostics for the events emitted by your band before assigning commands. Choose a temperature zone, car volume, foreground phone brightness, or Off. A dial owns the hold until disabled. Hold steady until ready, then turn. Sensitivity and direction are in Settings → Rotary dial. The first six degrees filter small movements. Car commands run while turning at up to five requests per second with one outstanding at a time. Slow vehicle responses over 500 ms stop the current dial. Release drops pending values. Already transmitted commands may complete later. The rate of physical changes must be checked on the actual car. Single-launch Shortcuts and phone volume are excluded from the dials.

**Settings → Diagnostics** shows the most recent 500 events. Filter by gesture, dial, command, Tesla or band. Freeze pauses display updates while logging continues. To test sensitivity, check the recognized finger and number of steps, then compare vehicle send and acknowledgment timestamps. These times measure app events and vehicle replies. Clear deletes the local event history.

## Power and diagnostics

The dial is opt-in. Its orientation request lasts only for a pinch, capped at 12 seconds. Other motion combos or Mac relay subscribers can independently request streams. For lowest demand leave only tap, swipe and hold mappings active.

**Settings → Raw EMG → Start live EMG** requests all eight channels for at most two minutes. It displays the latest half-second and does not write data. Each trace is centered at its own mean. Stop, leave the view, lock, or disconnect to release the viewer request.

## Build and verify

Run Tools/check-dial.sh with Swift available. On Mac use Tools/build-personal.sh with TEAM, DEVICE and BUNDLE in the environment. Keep BUNDLE stable across updates. The script runs synthetic tests and builds a signed Release app and extension with automatic provisioning. It checks both signatures, bundle IDs and device profiles, then archives build/Runes.ipa. Pass --install to deploy and launch the same app.

On hardware, test a stationary pinch, both directions, reversal, a lost release, foreground and locked Shortcut handoff, a disconnect and reconnect, and EMG start and stop. Verify that the Linux host can reconnect after disconnecting the phone.

## Switch profiles from Shortcuts

In Shortcuts → Automation, choose Bluetooth, select the paired AirPods or the car’s audio connection, and choose Run Immediately if offered. Add **Set Runes Profile** and select a profile from the picker. Create one automation per device. The action stores the profile ID so a rename preserves the selection. If you delete a profile, choose its replacement in Shortcuts.

**Get Current Runes Profile** returns the active name for If conditions. **Is Runes Connected to Tesla** checks the current Bluetooth key connection without scanning. This connection is independent of the car’s audio pairing.

Selecting a Tesla profile, running a Tesla action, or starting a Tesla dial attempts to connect with the saved key. A new connection needs an unlocked phone. After a locked connection attempt, unlocking can establish the session. Repeat the gesture to issue the command. Runes retries a failed connection once before sending a command. Two failed handshakes during a foreground gesture can offer key-card pairing with the existing key. Approve only while parked. Once approved, the next gesture also verifies the key. The first dial may take a few seconds to become ready. Release cancels the adjustment. Runes never replays a submitted command automatically.

These Shortcuts actions run in the background. In the other direction, a gesture mapped to a named Apple Shortcut uses the Shortcuts URL while Runes is on screen. The default background behavior is a notification to tap. You can opt into the notification bridge for hands-free use.

## Test the notification bridge on iOS 27

1. In Runes → Settings → Shortcut Bridge, turn on the bridge and allow notifications. Keep notifications on immediate delivery.
2. In Shortcuts, create one personal automation using **When I Receive a Notification**. Select Runes and filter the title to **Runes Bridge**. Allow automatic execution and enable **Allow Running When Locked** in the automation shortcut’s privacy settings.
3. Add **Get Pending Shortcut** from Runes. Call the output Request. Add **Acknowledge Shortcut** from Runes. In the Request ID field, select the output of Get Pending Shortcut and choose its **Request ID** property.
4. In Runes, tap **Schedule test in 10 seconds**, lock the phone immediately and wait 20 seconds without tapping the notification. Check Shortcut Bridge and Diagnostics. **Test acknowledged** means both actions ran. An acknowledgment proves control returned to the automation, not the outcome of a downstream service.
5. Between the two actions add **If** on the request’s **Is Test** property. In the false branch add **Run Shortcut**. Hold the shortcut parameter to select a variable, then choose the request’s **Shortcut Name** property. Pass **Text Input** as the input. Keep the acknowledgment after End If. If the picker requires a Shortcut object, use Get My Shortcuts and match the name exactly before running it.
6. Map a gesture to a harmless shortcut and test in the background. Individual actions may still require permission or unlocking.

Requests are consumed once in arrival order. Tapping an unclaimed request manually uses the Shortcuts URL and may require unlocking. Pickup expires in 45 seconds. Acknowledgments expire five minutes after pickup. Expired entries are pruned on the next bridge interaction. Use Clear pending requests to clear the queue. Unclaimed requests and inputs are stored locally, so avoid putting secrets in the text input.


## Choose delivery per Shortcut action

In Gestures, open the mapping and tap an individual Shortcut action. Its name, text input, and delivery choice are stored independently. Existing actions retain Automatic.

- **Automatic** opens Shortcuts in the foreground. In the background it follows the Bridge automatic actions setting, falling back to a notification tap when disabled.
- **Always use bridge** uses the shared automation even in the foreground. This choice overrides the automatic setting.
- **Dedicated notification** uses the Shortcut name in the notification title. Tap **Copy title and edit Shortcut**. In Shortcuts add the Runes notification trigger to the existing Shortcut and filter Title to the copied value. Save the mapping back in Runes. No shared bridge actions are needed. Use unique names and update the filter if you rename a Shortcut. The name can be visible on the Lock Screen. This mode has no text input or acknowledgment.
- **Tap to run** posts a separate manual notification for each request.
- **Foreground only** skips the action when Runes is in the background.

For several actions, choose Add action multiple times. Runes submits requests in order. Shortcuts can finish asynchronously. Use one parent Apple Shortcut for steps that depend on each other's output or completion.
