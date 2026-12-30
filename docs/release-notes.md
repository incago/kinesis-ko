## Kinesis KO 0.5.0-3 · macOS 14+ · Apple Silicon & Intel

[한국어 사용 설명서](https://github.com/incago/kinesis-ko/blob/kinesis-ko-v0.5.0-3/README.md) · [English guide](https://github.com/incago/kinesis-ko/blob/kinesis-ko-v0.5.0-3/README.en.md) · [Upstream Kinesis](https://github.com/callbacked/kinesis)

### 한국어

**Kinesis-KO-0.5.0-3-macOS-universal.zip**을 내려받아 압축을 풀고 기존 앱을 종료한 후 응용 프로그램 폴더에 복사하세요. Xcode는 필요 없습니다.

- 원본 Kinesis 0.5.0 기반의 비공식 한국어 포크입니다. 공개용 빌드 번호는 8입니다.
- 사이드바에 원본 Kinesis의 Meta Neural Band 제품 사진을 복원했습니다. 사진 제공은 Meta, 게시 매체는 Gizmodo입니다. 사진과 스크린샷에 포함된 해당 사진 부분은 MIT 라이선스 적용 대상에서 제외합니다. [출처와 고지](https://github.com/incago/kinesis-ko/blob/kinesis-ko-v0.5.0-3/Sources/Kinesis/Resources/Band-image-source.txt)
- 한국어·영어 README에 모의 기기로 캡처한 홈, 문장 학습, 자모 입력 화면과 원본 대비 변경점을 추가했습니다.
- 기존 등록 키로 인증에 성공한 Bluetooth 식별자를 기억합니다. 새 Mac으로 등록 정보가 자동 이전되지는 않습니다.
- 밴드 → 개발자 모드 → 필기 → 한글에서 [문장 학습과 자모 입력](https://github.com/incago/kinesis-ko/blob/kinesis-ko-v0.5.0-3/docs/hangul.md)을 시험하세요. 펌웨어에 따라 필기를 사용할 수 없으며 앱 내 펌웨어 설치는 실험 단계입니다.

**서명 및 개인정보** · 이 ZIP은 임시 서명이며 Apple 공증을 받지 않았습니다. macOS가 실행을 차단하거나 권한을 다시 요청할 수 있습니다. [Apple 안내](https://support.apple.com/ko-kr/guide/mac-help/mh40616/mac)를 확인하세요. 이전 앱과 설정 및 키체인 항목 이름을 공유하므로 동시에 실행하지 마세요. 개인 패턴은 교체 전에 직접 저장하세요.

### English

This community fork of Kinesis 0.5.0 adds Korean language support, personal Hangul templates, Bluetooth route recovery and a consistent sidebar layout. Download the universal ZIP, quit Kinesis and move the extracted app to Applications. This build restores the upstream Meta Neural Band photo and adds bilingual documentation with screenshots of a simulated band. The image, credited to Meta via Gizmodo, is excluded from the MIT license wherever it appears. The public build uses ad hoc signing. It is not notarized. macOS may restrict launch or prompt again for permissions. Keep your Keychain entries and personal profiles private. Firmware installation remains experimental.

### SHA-256

Download the ZIP and SHA256SUMS to the same folder and run the following command there.

```sh
shasum -a 256 -c SHA256SUMS
```
