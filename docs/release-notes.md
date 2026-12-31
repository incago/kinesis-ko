## Kinesis KO 0.5.0-5 · macOS 14+ · Apple Silicon & Intel

[한국어 사용 설명서](https://github.com/incago/kinesis-ko/blob/kinesis-ko-v0.5.0-5/README.md) · [English guide](https://github.com/incago/kinesis-ko/blob/kinesis-ko-v0.5.0-5/README.en.md) · [Upstream Kinesis](https://github.com/callbacked/kinesis)

### 한국어

**Kinesis-KO-0.5.0-5-macOS-universal.zip**을 내려받아 압축을 풀고 기존 앱을 종료한 후 응용 프로그램 폴더에 복사하세요. Xcode는 필요 없습니다.

- 원본 Kinesis 0.5.0 기반의 비공식 한국어 포크입니다. 공개용 빌드 번호는 10입니다.
- **충전 중 센서 경고 숨김** · 밴드를 충전하는 동안 센서 신호가 없어도 빨간 경고를 표시하지 않습니다. 왼쪽 아래에서 배터리 잔량과 충전 상태를 계속 확인할 수 있습니다.
- 충전기를 분리한 뒤에도 센서 신호가 없으면 기존 안내가 다시 표시됩니다. Bluetooth 연결 문제와 약한 신호에 대한 경고는 유지됩니다.
- 사용 설명서에 Meta 로그인이 필요한 이유, 두 Mac에서 등록 키를 공유하는 방법과 Bluetooth 연결 문제 해결 절차를 추가했습니다.

두 Mac 사이의 실제 전환은 아직 검증되지 않았습니다. 한 번에 한 Mac만 연결하고 필요하면 macOS에서 Bluetooth 페어링을 다시 진행하세요. [제품 사진 및 스크린샷 속 사진의 라이선스 예외](https://github.com/incago/kinesis-ko/blob/kinesis-ko-v0.5.0-5/Sources/Kinesis/Resources/Band-image-source.txt)를 유지합니다.

**서명 및 개인정보** · 이 ZIP은 임시 서명이며 Apple 공증을 받지 않았습니다. macOS가 실행을 차단하거나 권한을 다시 요청할 수 있습니다. [Apple 안내](https://support.apple.com/ko-kr/guide/mac-help/mh40616/mac)를 확인하세요. 이전 앱과 설정 및 키체인 항목 이름을 공유하므로 동시에 실행하지 마세요. 개인 패턴은 교체 전에 직접 저장하세요.

### English

Kinesis KO is a community fork of Kinesis 0.5.0. Download the universal ZIP, save your patterns, quit Kinesis and move the extracted app to Applications.

- **Quieter charging** · The sidebar hides the red sensor inactivity warning while the band reports that it is charging. Battery level and charging status remain visible.
- If the sensors are still quiet after unplugging, the usual guidance returns. Bluetooth connection and weak signal warnings remain available.
- The guides now explain Meta sign-in, sharing an encrypted registration key between two Macs and troubleshooting Bluetooth pairing.

Switching between two physical Macs remains unverified. Connect one Mac at a time. macOS may require Bluetooth pairing again. This ad hoc signed build has no Apple notarization. macOS may restrict launch or prompt for permissions. The Meta Neural Band photo credited to Meta via Gizmodo, including its appearance in screenshots, remains outside the MIT license.

### SHA-256

Download the ZIP and SHA256SUMS to the same folder and run the following command there.

```sh
shasum -a 256 -c SHA256SUMS
```
