# COMMON

Cloudia를 고치는 에이전트가 함께 따르는 규칙이다. 행동 계약의 본문은 `docs/SPEC.md`다.

1. 프로젝트 형태는 Swift, SwiftPM 단일 실행 파일이다. 외부 의존성은 없다. Xcode 프로젝트 파일은 만들지 않는다.
2. 명령은 `swift build`, `swift run`, `swift test`다.
3. 동시성 규칙은 하나다. 모든 상태와 AppKit, AX, CGEvent 호출은 `@MainActor`다. 에이전트 루프는 `Task` 하나다. 메인 밖에서 도는 것은 ScreenCaptureKit 캡처, CLI 대기, 오디오 탭 콜백 세 가지뿐이다.
   - 새 `actor`, `DispatchQueue`, 락, `Task.detached`를 만들지 않는다.
   - 동시에 둘 이상의 루프 `Task`가 없다. `AppModel.start()`는 `phase`가 `idle` 또는 `ended`일 때만 시작한다.
   - 메인 스레드에서 블로킹 대기를 하지 않는다. 지연은 `try await Task.sleep(for:)`다.
   - 모든 `await` 뒤에 `try Task.checkCancellation()`을 부른다.
   - 시스템 프레임워크에 넘기는 콜백에는 `@Sendable`을 명시한다. 빠뜨리면 클로저가 MainActor 격리를 물려받아 백그라운드 호출 때 런타임에서 죽는다. 해당 콜백은 `SFSpeechRecognizer.requestAuthorization`, `AVCaptureDevice.requestAccess`, `installTap`, `Process.terminationHandler`다.
4. 좌표는 포인트다. 메인 디스플레이(`CGMainDisplayID()`)의 전역 좌표이며 원점은 왼쪽 위, y는 아래로 커진다. `CGEvent`와 AX가 쓰는 좌표와 같다. 변환하지 않는다. 스크린샷은 포인트 크기와 같은 픽셀 크기로 찍는다. 이미지 1픽셀이 1포인트다. AppKit 창만 원점이 왼쪽 아래다. `appKitY = mainHeight - y` 변환은 `CursorOverlay`와 `BotPanel` 경계에서만 한다. `NSScreen.main`을 쓰지 않는다. `NSScreen.screens[0]`을 쓴다.
5. 액션 타입이나 드라이버 플래그를 바꾸면 `docs/SPEC.md`와 테스트를 함께 바꾼다.
6. `SafetyGuard`를 우회하는 실행 경로를 만들지 않는다. 에이전트 커서가 화면에 보이지 않으면 이벤트를 게시하지 않는다.
7. 로그와 테스트 자료에 실제 스크린샷, 토큰, 개인 정보를 넣지 않는다.
8. 주석은 코드가 보여 주지 못하는 이유만 한 줄로 쓴다.
9. 커밋 하나에 논리 변경 하나. push는 대호의 허락을 받은 뒤에만 한다.
10. 자동 테스트에서 실제 CLI를 부르지 않는다.
