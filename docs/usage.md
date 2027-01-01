# setup + controls

## run it

[Download the macOS ZIP](https://github.com/incago/kinesis-ko/releases/latest). See the [installation and privacy notes](../README.en.md) before opening the app. The public build is ad hoc signed and has no Apple notarization.

to build from source, install xcode with a swift 6 toolchain:

```sh
./scripts/build.sh
open dist/Kinesis.app
```

the build produces a universal app for apple silicon and intel. the app is native swift, including bluetooth, packet decoding, and the dial. no python worker or environment to keep running.

the script uses your apple development signing identity if exactly one is available. you can choose one with `KINESIS_SIGNING_IDENTITY`. without one, it uses ad hoc signing, which can make macos ask for accessibility access again after a rebuild. quit kinesis before rebuilding.

## connect

1. Try **Connect** first if this Mac was previously enrolled. For a new enrollment, make sure you understand that another device may lose access.
2. put your band in pairing mode (hold its button for 3 seconds until it flashes) and click **pair band**. kinesis finds it, signs you in with meta once, and claims it for this mac. it remembers the band afterward.
3. allow bluetooth when macos asks, and accept the bluetooth pairing request. grant kinesis accessibility access to send shortcuts.
4. click **enable controls** and try a gesture.

closing the window keeps the connection in the menu bar. pause controls there whenever you want. quitting disconnects the band. the battery reading refreshes while connected. the column on the left is your band: its state, battery, and one button that always offers the next step, from **pair band** to **connect** to **enable controls**.

the meta sign-in happens once, on meta's own page. the band only trusts an owner that meta has enrolled, so kinesis needs your account to claim it. the session token lives in your keychain. [enrollment notes](enrollment.md) cover the details.

**Forget this band** removes local enrollment keys, local backups and the saved Meta session. Do not use it for routine reconnection.

turn on **start automatically** under **band** to reconnect and enable controls when kinesis opens. it waits for a live connection and accessibility access. pausing or opening quick setup keeps controls paused for the rest of that run, until you enable them again.

the first launch has a short setup: connect, try a swipe, practice a pinch and turn, and allow mac controls. controls stay paused while you practice; the setup dial never changes your volume or brightness. **quick setup**, the arrow icon at the top right of the window, brings it back anytime. you can skip it too.

choose your hand during setup or under **band**. kinesis reads the band's current setting when it connects. changing hands pauses mac controls, updates the band, and checks the setting again before confirming it. move the band to that wrist, then enable controls when you're ready. swipe directions come directly from the band; the app adjusts its own wrist-turn dial for the selected hand.

**overview** shows your gestures, **gestures** holds the assignments, and **band** has the connection details. the appearance menu switches between light, dark, and your system setting.

Turn on **Developer mode** under **Band** to reach Readings, Cursor and Write. Sensor recording tools are limited to development builds. See the [Hangul walkthrough](hangul.md).

The sidebar counts gestures for the current app session. Relaunching resets this counter.

## controls

everything is selectable in the app. the initial mappings are:

| gesture | action |
| --- | --- |
| thumb swipe left / right | previous / next desktop |
| thumb swipe up | mission control |
| thumb swipe down | dismiss with escape |
| index double tap | play / pause |
| middle double tap | mute / unmute |
| index or middle single tap | unassigned |
| index or middle hold | unassigned |
| pinch thumb + index, then turn your wrist | volume |
| pinch thumb + middle, then turn your wrist | vertical scroll |

the dial arms once you have held the pinch for about a fifth of a second, so the two presses of a double tap never turn it. letting go of a turn is not counted as a tap. when a finger has a dial action, its stationary hold fires on release. each dial has its own action, sensitivity and direction. see [turns and holds](../README.en.md#turns-and-holds). release and pinch again after changing its settings. media controls use the mac's current audio output, including connected airpods. brightness uses the normal brightness keys, so external displays may not respond.

desktop and mission control actions use the standard control + arrow shortcuts. those need to be enabled in macos keyboard settings, and desktop switching needs another desktop. dismiss sends escape; outside mission control it can dismiss the current view. window and tab shortcuts act within the current app.

## under the hood

swiftui window and menu bar, corebluetooth for the band connection, and swift decoding of the gesture + motion stream from the poc. developer mode adds raw sEMG readings and local JSONL recording. stale input and duplicate gesture messages are filtered before controls run; reconnects don't replay old gestures.

the app shows which command it sent. that isn't confirmation that another app acted on it. the dial is relative wrist motion, with adjustable sensitivity, rather than a tracked hand pose.

the hand acts out what the band reports, seen from the thumb side the way meta shows these gestures. it pinches for as long as you hold a pinch, turns around the pinch while you turn the dial, and replays a swipe along the index finger. the thumb and the fingertip it meets light up. sixteen dots circle the hand, one for each electrode on the band; while you turn, the ones your wrist points at light up. with reduce motion on, the hand stays still and only lights up. it isn't live finger tracking: the poses are fixed and the band's events choose between them. the mesh comes from [webxr input profiles](https://github.com/immersive-web/webxr-input-profiles), with its mit notice bundled. `scripts/export-hand.py` exports the mesh with its skeleton: the joints, a parent for each, and four bone weights per vertex. [hand reference notes](hand-references.md) cover the research.

The Meta Neural Band product photo is credited to Meta via Gizmodo and excluded from the MIT license. See the [original notice](../Sources/Kinesis/Resources/Band-image-source.txt).

```sh
swift test -Xswiftc -warnings-as-errors
```

[protocol notes and source](protocol.md).

## release files

```sh
./scripts/release.sh
```

this checks the code, builds the app, and writes a source archive and a local app archive under `dist/release/`. local recordings, preferences, research copies, and signing credentials stay out of those archives. [release notes](release-notes.md).

the local app archive stays separate from the public dmg. to make a public release, choose a developer id application identity and notarize the app first. `asc` uses your configured apple api credentials.

```sh
KINESIS_SIGNING_IDENTITY="Developer ID Application: your name (team id)" ./scripts/build.sh
ditto -c -k --keepParent dist/Kinesis.app dist/Kinesis-notary.zip
asc notarization submit --file dist/Kinesis-notary.zip --wait
xcrun stapler staple dist/Kinesis.app
./scripts/dmg.sh dist/Kinesis.app
```

the dmg script requires a stapled app, adds the applications shortcut, signs and notarizes the disk image, and checks gatekeeper before writing `dist/Kinesis-<version>.dmg`. both the app and the disk image carry notarization tickets for offline installation. set `KINESIS_SIGNING_IDENTITY` for this script too if more than one developer id identity is installed.
