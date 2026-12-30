# Kinesis KO

Control your Mac with a Meta Neural Band and practice Korean handwriting on a desk. Build a personal set of consonant and vowel patterns, choose matching letters and copy the composed Hangul text.

**[Download for macOS](https://github.com/incago/kinesis-ko/releases/latest)** · [한국어](README.md) · [Original Kinesis](https://github.com/callbacked/kinesis)

## Where this fork starts

Kinesis KO is an independent community fork of [callbacked/kinesis](https://github.com/callbacked/kinesis), based on [the 0.5.0 handwriting commit](https://github.com/callbacked/kinesis/commit/5c78485f48c0758e2ce46ee11d3aaa070d827b75). The upstream project provides the native Bluetooth connection, gesture mappings, menu bar controls and experimental English handwriting. The original authors and Meta do not maintain or endorse this distribution.

This fork adds Korean and English UI selection, a compact sidebar, device model discovery, active mode requests and Korean handwriting practice. If a remembered Bluetooth identifier stops responding, the app looks for a unique matching band name. It remembers the new route only after the existing enrollment is accepted and the input stream opens. This does not transfer enrollment to a different Mac.

## Install and connect

1. On macOS 14 or later, download the universal macOS ZIP for Apple Silicon or Intel. Save any patterns you want to keep, quit existing copies of Kinesis and move the extracted app to Applications. The ZIP contains an ad hoc signed app without Apple notarization. macOS may block it. [Apple’s guidance](https://support.apple.com/guide/mac-help/mh40616/mac)
2. Open the globe menu and choose **English**. Allow Bluetooth. If you have already enrolled this Mac, try **Connect** first. For a first enrollment, hold the band button for about three seconds until the white light flashes, then release it. Choose **Pair band**, sign in through Meta and accept the macOS pairing request for your device.
3. Grant Kinesis Accessibility access under System Settings → Privacy & Security to use Mac shortcuts. Enable controls and try a swipe. You can enable automatic connection under **Band**.

The fork and upstream app share a bundle identifier, preferences and Keychain service names. Use one copy at a time. Signing changes may prompt you to grant permissions again. Enrolling another Mac may displace the previous owner. Avoid resetting the band or deleting an existing enrollment to troubleshoot a connection.

## Try Hangul

Enable developer mode under **Band**, then choose **Write → 한글**. The training panel uses Korean labels. Turn on handwriting, select **문장 학습** and try “나도 가”. Press Space in the focused window to begin, write each syllable with a one-second pause between syllables, skip spaces and press Space again. Review the splits before applying patterns. **패턴 등록** lets you practice a single letter. Under **자모 입력**, write one letter at a time, select a candidate and use **복사** to copy composed text. Free-form Korean sentence transcription is outside the scope of this experiment.

## Privacy and limitations

- Normal release builds do not write raw sensor streams to disk. **저장** explicitly exports personal handwriting patterns as JSON. Keep those files private. Debug and `--dev` builds include recording tools.
- Enrollment uses Meta services. Kinesis stores the login session and pairing identity in the Mac Keychain. Firmware lookups send device information and version details to Meta. Never post credentials, captures or device identifiers in issues.
- Handwriting depends on firmware and model availability. The experimental firmware installation path has not been verified end to end on hardware. Prefer official updates.

## Build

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

[MIT license](LICENSE). Thanks to [callbacked/kinesis](https://github.com/callbacked/kinesis) for the original app and [Kinesis V2](https://github.com/weisser-dev/kinesis-v2) for the active mode and model discovery work. Firmware support draws on [896kb/band-core](https://gitlab.com/896kb/band-core) under its [MIT license](Packaging/LICENSE-band-core). The [hand model license](Sources/Kinesis/Resources/Hand-LICENSE.txt) is included. The wristband illustration uses SwiftUI shapes.
