# Kinesis KO

Control your Mac with a Meta Neural Band and practice Korean handwriting on a desk. Build a personal set of consonant and vowel patterns, choose matching letters and copy the composed Hangul text.

**[Download for macOS](https://github.com/incago/kinesis-ko/releases/latest)** · [한국어](README.md) · [Original Kinesis](https://github.com/callbacked/kinesis)

[Why sign in with Meta?](#why-does-kinesis-need-a-meta-sign-in) · [Use one band on two Macs](#use-one-band-on-two-macs) · [Troubleshooting](#troubleshooting)

![Kinesis KO overview with gesture mappings and the band sidebar](docs/screenshots/en-overview.png)

## Changes from upstream Kinesis 0.5.0

Kinesis KO is an independent community fork of [callbacked/kinesis](https://github.com/callbacked/kinesis), based on [the 0.5.0 handwriting commit](https://github.com/callbacked/kinesis/commit/5c78485f48c0758e2ce46ee11d3aaa070d827b75). The upstream project provides the native Bluetooth connection, gesture mappings, menu bar controls and experimental English handwriting. The original authors and Meta do not maintain or endorse this distribution.

| Area | Upstream foundation | Additions in Kinesis KO |
| --- | --- | --- |
| Controls | Bluetooth connection, swipes, taps and pinch gestures | Active mode requests and recovery when the Bluetooth identifier changes |
| Writing | Experimental English handwriting | Model discovery, guided Korean sentence practice, personal letter matching and Hangul composition |
| Interface | SwiftUI window, hand visualization and menu bar | Korean and English interface, persistent sidebar and aligned page headers |
| Diagnostics | Enrollment and connection status | Encrypted key transfer, local Keychain backup, model inventory, firmware queries and experimental transfer tools |

After five seconds without a response, Kinesis KO searches for a unique matching band name. It stores the new identifier only after the existing enrollment is accepted and the input stream opens. It does not choose between multiple matches or automatically transfer registration to another Mac.

[Compare this branch with its upstream starting point](https://github.com/incago/kinesis-ko/compare/5c78485f48c0758e2ce46ee11d3aaa070d827b75...main)

## Install and connect

1. On macOS 14 or later, download the universal macOS ZIP for Apple Silicon or Intel. Save any patterns you want to keep, quit existing copies of Kinesis and move the extracted app to Applications. The ZIP contains an ad hoc signed app without Apple notarization. macOS may block it. [Apple’s guidance](https://support.apple.com/guide/mac-help/mh40616/mac)
2. Open the globe menu and choose **English**. Allow Bluetooth. If you have already enrolled this Mac, try **Connect** first. For a first enrollment, hold the band button for about three seconds until the white light flashes, then release it. Choose **Pair band**, sign in through Meta and accept the macOS pairing request for your device.
3. Grant Kinesis Accessibility access under System Settings → Privacy & Security to use Mac shortcuts. Enable controls and try a swipe. You can enable automatic connection under **Band**.

The fork and upstream app share a bundle identifier, preferences and Keychain service names. Use one copy at a time. Signing changes may prompt you to grant permissions again. Enrolling another Mac may displace the previous owner. Avoid resetting the band or deleting an existing enrollment to troubleshoot a connection.

## Live band events

Connect your band and open **Events** in the sidebar. This works with developer mode and live EMG off. To experiment without triggering shortcuts, select **Pause controls** first.

- Select **All** and tap your index finger against your thumb. The newest packets appear first, with the arrival time, finger, action and derived action. One gesture can produce several rows. **Other** includes unknown and unspecified fingers.
- **Pause** skips incoming events in the list and leaves Mac controls unchanged. **Clear** resets the list and count across all filters. The page keeps only the latest 100 entries in memory and clears them when you leave or disconnect.

## Turns and holds

**Overview → Your gestures** always shows all 12 gestures, including four swipes and a tap, double tap, hold and turn for each of the index and middle fingers. Choose actions for **unassigned** entries under **Gestures**.

Thumb swipes and index or middle finger taps, double taps and holds use gesture events from the band. Turns combine pinch events with gyroscope data. All of these work with live EMG off.

In **Gestures → Turn**, choose a separate action, sensitivity and direction for each finger. Pinch your thumb and index or middle finger for about 0.2 seconds, then turn your wrist. Release to stop. Pinch again after changing settings.

- Index turns keep your previous setting and default to volume. Middle turns default to vertical scrolling unless you already assigned a middle hold before upgrading. In that case middle turns start off.
- Choose volume, brightness, vertical or horizontal scrolling, zoom, or tab, window or desktop switching. Zoom and switching depend on the shortcuts supported by the app and macOS.
- In **Gestures → Tap**, assign taps, double taps and holds to either finger. If you assign both a turn and a hold, the hold fires when you release without turning. Air cursor clicks take priority while the cursor is active.

## Why does Kinesis need a Meta sign-in?

**Meta authorizes a new owner registration.** Bluetooth pairing establishes a connection between the Mac and the band. Before the band sends gesture input, Kinesis also has to prove that it holds the registered owner's key.

During enrollment, Kinesis generates a key pair on the Mac and uses your signed-in account to send the public key and band information to Meta. Once the band verifies Meta’s signature and confirms enrollment, Kinesis saves the private key in this Mac’s Keychain. It uses that key on subsequent connections, so you do not have to sign in each time. [Enrollment details](docs/enrollment.md#enrollment-ceremony)

**Signing in with the same Meta account does not restore another Mac’s key.** A new enrollment may invalidate the previous key. If a Mac still connects, export its working key first.

## Use one band on two Macs

**If your home Mac already remembers the same band, keep its registration.** Import `Kinesis.kinesiskey` from your work Mac without choosing **Forget this band**. You create this file yourself. It is separate from the app ZIP.

Install [Kinesis KO 0.5.0-4 or later](https://github.com/incago/kinesis-ko/releases/latest) on both Macs. These steps assume the work Mac currently connects. Reverse the direction if the home Mac has the working key.

### Export on the work Mac

1. While connected, choose **Band → Use on another Mac → Export encrypted key…**.
2. Choose a destination and set a unique file password of at least 12 characters. The default filename is `Kinesis.kinesiskey`.
3. Transfer the file securely to your home Mac and disconnect the band on the work Mac. **Anyone with both the file and password can authenticate as the owner.** Keep the password separate and never upload the file to GitHub.

### Import on the home Mac

1. Open **Band → Use on another Mac**. Disconnect if connected, or choose **Stop retries** if Kinesis is reconnecting.
2. If the same band is listed, continue to step 3. If no band is remembered, skip pairing during setup. Hold the band button for about three seconds and release it when the light flashes white rapidly. Keep only your band nearby, choose **Find band for import** and check its name.
3. Choose **Import encrypted key…**, select `Kinesis.kinesiskey` and enter the password you set during export. Choose **Import key → Connect**. If macOS asks to pair over Bluetooth, verify the band and accept.

For each switch, **disconnect on the current Mac, then connect on the other**. Switching between two physical Macs is still being verified. Delete the transfer file once gestures work on both Macs.

### Troubleshooting

| Symptom | What to do |
| --- | --- |
| `peer removed pairing information` | If the band is still listed under **System Settings → Bluetooth → My Devices**, click ⓘ → **Forget This Device** for that band only. Put it back in pairing mode, click **Connect** in Kinesis and accept the macOS pairing request. Avoid **Forget this band** in Kinesis, which deletes this Mac’s key, backup and Meta session. |
| Band not found after import | Cancel retries and try **Band → Find changed Bluetooth ID → Connect with existing key**. Keep only your band nearby if several share its name. |
| New enrollment stalls after Meta sign-in | Choose **Cancel → Band → Scan again for registration…** while the light flashes white rapidly. Confirm the match is yours and click **Register this band**. Kinesis reuses a valid session. Skip this enrollment step when connecting with an imported key. |

<details>
<summary>File contents and returning to a previous registration</summary>

AES-256-GCM protects the band name, owner key and optional band public key. The password derives a key using PBKDF2-HMAC-SHA256 with 600,000 iterations. The file excludes Meta sessions, Bluetooth identifiers and learned patterns. **Back up in Keychain** creates a recovery copy for this Mac only.

A different imported key gets a separate Keychain entry. While disconnected, choose **Return to previous registration** to reselect the previous entry. This leaves the band's ownership unchanged.

</details>

## Try Hangul

Enable developer mode under **Band**, then choose **Write → 한글**. The training panel uses Korean labels. Turn on handwriting, select **문장 학습** and try “나도 가”. Press Space in the focused window to begin, write each syllable with a one-second pause between syllables, skip spaces and press Space again. Review the splits before applying patterns. **패턴 등록** lets you practice a single letter. Under **자모 입력**, write one letter at a time, select a candidate and use **복사** to copy composed text. Free-form Korean sentence transcription is outside the scope of this experiment.

| Guided sentence practice | Letter candidates |
| --- | --- |
| [![Choosing a Korean sentence for training](docs/screenshots/en-sentence.png)](docs/screenshots/en-sentence.png) | [![Choosing a final consonant to complete 한글](docs/screenshots/en-jamo.png)](docs/screenshots/en-jamo.png) |
| Write one syllable at a time and review the detected boundaries. | Select ㄹ to finish the word 한글. |

Screenshots use a simulated band and synthetic input. They contain no personal handwriting or device data.

## Privacy and limitations

- Normal release builds do not write raw sensor streams to disk. **저장** explicitly exports personal handwriting patterns as JSON. Keep those files private. Debug and `--dev` builds include recording tools.
- Enrollment uses Meta services. Kinesis stores the login session and pairing identity in the Mac Keychain. Firmware lookups send device information and version details to Meta. Never post credentials, captures or device identifiers in issues.
- Handwriting depends on firmware and model availability. The experimental firmware installation path has not been verified end to end on hardware. Prefer official updates.

## Build

[New Mac setup](docs/development.md) and [contributor instructions](AGENTS.md) are available in Korean.

Install Xcode with Swift 6, then run the following commands.

```sh
git clone https://github.com/incago/kinesis-ko.git
cd kinesis-ko
swift test --no-parallel
./scripts/build.sh
open dist/Kinesis.app
```

When granting Accessibility access, select the app at its build path. The standard build produces `dist/Kinesis.app`, local previews (`--stage-only`) produce `dist/preview/Kinesis Dev.app`, and developer builds (`--dev`) produce `dist/Kinesis Dev.app`. These apps share a bundle identifier and band enrollment. Run one at a time.

For a distribution build without a personal signing identity, use `KINESIS_PUBLIC_BUILD=1 ./scripts/build.sh`. This removes local debug paths and selects ad hoc signing.

## Credits

[MIT license](LICENSE). Thanks to [callbacked/kinesis](https://github.com/callbacked/kinesis) for the original app and [Kinesis V2](https://github.com/weisser-dev/kinesis-v2) for the active mode and model discovery work. Firmware support draws on [896kb/band-core](https://gitlab.com/896kb/band-core) under its [MIT license](Packaging/LICENSE-band-core). The [hand model license](Sources/Kinesis/Resources/Hand-LICENSE.txt) is included.

**Image exception.** The [Meta Neural Band product photo](Sources/Kinesis/Resources/neural-band.png) comes unchanged from upstream Kinesis. Credit goes to Meta, as published by Gizmodo. The photo, including its appearance in the screenshots, is excluded from the MIT license. See the [original attribution and notice](Sources/Kinesis/Resources/Band-image-source.txt).
