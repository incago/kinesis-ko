## Kinesis KO 0.5.0-6 · macOS 14+ · Apple Silicon & Intel

[한국어 사용 설명서](https://github.com/incago/kinesis-ko/blob/kinesis-ko-v0.5.0-6/README.md) · [English guide](https://github.com/incago/kinesis-ko/blob/kinesis-ko-v0.5.0-6/README.en.md) · [Upstream Kinesis](https://github.com/callbacked/kinesis)

### 한국어

**Kinesis-KO-0.5.0-6-macOS-universal.zip**을 내려받아 압축을 풀어 주세요. 보관할 학습 패턴을 저장하고 메뉴 막대에서 기존 앱을 종료한 뒤 새 Kinesis.app을 응용 프로그램 폴더에 복사하세요.

- **홈**에서 12개 제스처와 지정된 동작을 한눈에 확인할 수 있습니다. 동작을 설정하지 않은 항목도 ‘미지정’으로 표시됩니다.
- **이벤트**에서 제스처 수신 시각과 밴드가 보낸 손가락, 기본 동작, 파생 동작을 확인할 수 있습니다. 최근 100개를 메모리에만 두고 화면을 나가거나 연결이 끊기면 지웁니다. 단축키 없이 시험하려면 **Mac 제어 일시 정지**를 누르세요. 이벤트 목록의 표시 정지는 Mac 제어에 영향을 주지 않습니다.
- **제스처**에서 검지와 중지의 길게 누르기와 회전을 따로 설정할 수 있습니다. 한 손가락에 두 동작을 모두 지정하면 손목을 돌리지 않고 손가락을 뗄 때 길게 누르기가 실행됩니다. 회전 동작에 가로·세로 스크롤, 확대·축소, 탭·창·데스크탑 전환을 추가했습니다.
- 중지 회전의 기본 동작은 세로 스크롤입니다. 이전에 중지 길게 누르기를 설정했다면 중지 회전은 꺼진 상태로 시작합니다.

이 빌드는 Kinesis 0.5.0 기반의 비공식 한국어 포크입니다. 빌드 번호는 11입니다. 임시 서명으로 배포하며 Apple 공증을 받지 않았습니다. macOS가 실행을 차단하거나 권한을 다시 요청할 수 있습니다. [Apple 안내](https://support.apple.com/ko-kr/guide/mac-help/mh40616/mac)를 참고하세요. 기존 앱과 설정 및 키체인 항목을 공유하므로 동시에 실행하지 마세요. [제품 사진과 스크린샷 속 사진의 라이선스 예외](https://github.com/incago/kinesis-ko/blob/kinesis-ko-v0.5.0-6/Sources/Kinesis/Resources/Band-image-source.txt)를 유지합니다.

### English

Download the universal ZIP above. Save your training patterns, quit the existing app from the menu bar and move the extracted Kinesis.app to Applications.

- **Overview** shows all 12 gestures, including unassigned ones.
- **Events** shows each gesture’s arrival time, finger, action and derived action. It keeps the latest 100 entries in memory until you leave the page or disconnect. To try gestures without triggering shortcuts, pause Mac controls. Pausing the list only stops display updates.
- **Gestures** lets you configure holds and turns separately for the index and middle fingers. When both are assigned to one finger, release without turning to trigger the hold. Turns now support vertical and horizontal scrolling, zoom, and switching tabs, windows or desktops.
- Middle-finger turns default to vertical scrolling. If you previously assigned a middle-finger hold, turns on that finger start disabled.

Kinesis KO is a community fork of Kinesis 0.5.0. Build 11 is ad hoc signed and has no Apple notarization. macOS may restrict launch or prompt for permissions. Run one copy at a time because the apps share settings and Keychain entries. The Meta Neural Band photo credited to Meta via Gizmodo, including its appearance in screenshots, remains outside the MIT license.

### SHA-256

ZIP과 SHA256SUMS를 같은 폴더에 내려받고 그 폴더에서 아래 명령을 실행하세요. Download both files to the same folder and run this command there.

```sh
shasum -a 256 -c SHA256SUMS
```
