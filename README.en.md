# Kinesis KO

Control your Mac with a Meta Neural Band and practice Korean handwriting on a desk. Build a personal set of consonant and vowel patterns, choose matching letters and copy the composed Hangul text.

**[Download for macOS](https://github.com/incago/kinesis-ko/releases/latest)** · [한국어](README.md) · [Original Kinesis](https://github.com/callbacked/kinesis)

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

If registration stalls after signing in, choose **Cancel → Band → Scan again for registration…** while the white light flashes rapidly. Confirm the only matching band is yours and click **Register this band**. Kinesis reuses a valid Meta session. Registration can disrupt another Mac’s connection. If you have a working owner key, see the transfer steps below first.

## Use one band on two Macs

Use builds with the following controls on both Macs. Start on the Mac that most recently enrolled the band and still connects. Enrolling again on the other Mac can invalidate the working key.

1. While connected, open **Band → Use on another Mac → Export encrypted key…**. Choose a destination and enter a unique password of at least 12 characters twice. Disconnect the band after saving.
2. Transfer the `Kinesis.kinesiskey` file securely to your other Mac. Keep the password separate. Anyone with both can authenticate as the owner.
3. On the receiving Mac, disconnect or choose **Band → Use on another Mac → Stop retries**. If it has no remembered band, skip pairing during setup and choose **Band → Find band for import** while the white light flashes rapidly. Keep only your band nearby and check its name.
4. Choose **Import encrypted key…**, select the file, enter its password and click **Connect**. macOS may also need to pair over Bluetooth. If the address changed, cancel retries and try **Find changed Bluetooth ID → Connect with existing key**.
5. For each switch, disconnect on one Mac and connect on the other. Delete the transfer file after verifying gestures on both Macs.

AES-256-GCM protects the band name, owner key and optional band public key. The password derives a key using PBKDF2-HMAC-SHA256 with 600,000 iterations. The file excludes Meta sessions, Bluetooth identifiers and learned patterns. A different key gets a separate Keychain entry. While disconnected, choose **Return to previous registration** to reselect the previous entry. This leaves the band's ownership unchanged.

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

For a distribution build without a personal signing identity, use `KINESIS_PUBLIC_BUILD=1 ./scripts/build.sh`. This removes local debug paths and selects ad hoc signing.

## Credits

[MIT license](LICENSE). Thanks to [callbacked/kinesis](https://github.com/callbacked/kinesis) for the original app and [Kinesis V2](https://github.com/weisser-dev/kinesis-v2) for the active mode and model discovery work. Firmware support draws on [896kb/band-core](https://gitlab.com/896kb/band-core) under its [MIT license](Packaging/LICENSE-band-core). The [hand model license](Sources/Kinesis/Resources/Hand-LICENSE.txt) is included.

**Image exception.** The [Meta Neural Band product photo](Sources/Kinesis/Resources/neural-band.png) comes unchanged from upstream Kinesis. Credit goes to Meta, as published by Gizmodo. The photo, including its appearance in the screenshots, is excluded from the MIT license. See the [original attribution and notice](Sources/Kinesis/Resources/Band-image-source.txt).
