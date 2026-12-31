## Kinesis KO 0.5.0-4 · macOS 14+ · Apple Silicon & Intel

[한국어 사용 설명서](https://github.com/incago/kinesis-ko/blob/kinesis-ko-v0.5.0-4/README.md) · [English guide](https://github.com/incago/kinesis-ko/blob/kinesis-ko-v0.5.0-4/README.en.md) · [Upstream Kinesis](https://github.com/callbacked/kinesis)

### 한국어

**Kinesis-KO-0.5.0-4-macOS-universal.zip**을 내려받아 압축을 풀고 기존 앱을 종료한 후 응용 프로그램 폴더에 복사하세요. Xcode는 필요 없습니다.

- 원본 Kinesis 0.5.0 기반의 비공식 한국어 포크입니다. 공개용 빌드 번호는 9입니다.
- **등록 키 이전** · 밴드가 연결된 Mac에서 **밴드 → 다른 Mac에서 사용 → 등록 키 암호화 내보내기…**를 선택하세요. 12자 이상의 암호를 설정하고 `Kinesis.kinesiskey` 파일을 다른 Mac으로 옮기세요. 연결을 끊고 받는 Mac에서 **암호화된 등록 키 가져오기… → 연결**을 선택하세요. 암호는 파일과 따로 보관하고 두 Mac에서 확인한 뒤 파일을 삭제하세요.
- **등록 재검색** · 등록이 멈추면 취소한 뒤 **등록할 밴드 다시 검색…**을 사용하세요. 유효한 Meta 로그인을 유지하며 본인이 확인한 밴드만 등록합니다. 새 등록은 다른 Mac의 연결에 영향을 줄 수 있습니다.
- **밴드 설정** · 연결 상태에 맞춰 내보내기, 가져오기, 재시도 중지를 표시합니다. Bluetooth 페어링 정보가 지워졌을 때 시스템 설정으로 이동할 수 있습니다.

두 Mac 사이의 실제 전환은 아직 검증되지 않았습니다. 한 번에 한 Mac만 연결하고 필요하면 macOS에서 Bluetooth 페어링을 다시 진행하세요. [제품 사진 및 스크린샷 속 사진의 라이선스 예외](https://github.com/incago/kinesis-ko/blob/kinesis-ko-v0.5.0-4/Sources/Kinesis/Resources/Band-image-source.txt)를 유지합니다.

**서명 및 개인정보** · 이 ZIP은 임시 서명이며 Apple 공증을 받지 않았습니다. macOS가 실행을 차단하거나 권한을 다시 요청할 수 있습니다. [Apple 안내](https://support.apple.com/ko-kr/guide/mac-help/mh40616/mac)를 확인하세요. 이전 앱과 설정 및 키체인 항목 이름을 공유하므로 동시에 실행하지 마세요. 개인 패턴은 교체 전에 직접 저장하세요.

### English

Kinesis KO is a community fork of Kinesis 0.5.0. Download the universal ZIP, save your patterns, quit Kinesis and move the extracted app to Applications.

- **Encrypted key transfer** · On the connected Mac choose **Band → Use on another Mac → Export encrypted key…**. Set a unique password of at least 12 characters. Transfer `Kinesis.kinesiskey` securely, disconnect and choose **Import encrypted key…** on the other Mac. Keep the password separate and delete the file once verified.
- **Registration recovery** · Cancel a stalled registration and choose **Scan again for registration…** to reuse a valid Meta session. Confirm the device before registering. A new enrollment may displace another Mac.
- **Band settings** · Actions now follow connection status. A removed Bluetooth pairing has a direct link to System Settings.

Switching between two physical Macs remains unverified. Connect one Mac at a time. macOS may require Bluetooth pairing again. This ad hoc signed build has no Apple notarization. macOS may restrict launch or prompt for permissions. The Meta Neural Band photo credited to Meta via Gizmodo, including its appearance in screenshots, remains outside the MIT license.

### SHA-256

Download the ZIP and SHA256SUMS to the same folder and run the following command there.

```sh
shasum -a 256 -c SHA256SUMS
```
