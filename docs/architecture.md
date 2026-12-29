# 모듈 경계와 참조 규칙

**Swift 패키지 하나에 앱 코드 타깃 7개**가 있습니다. 각 타깃은 별도 Swift 모듈로 컴파일됩니다. 배포물은 `yodaka.app` 하나입니다. `swift build --target Targeting`은 `WindowAccess`와 `Targeting`만 빌드합니다.

## 직접 참조

화살표는 호출하는 쪽에서 가져올 수 있는 모듈을 가리킵니다. [Package.swift](../Package.swift)의 타깃 의존성이 기준입니다. 테스트와 빌드 도구는 아래 앱 그래프 밖에 있습니다.

```mermaid
flowchart TD
    Yodaka --> Interaction
    Yodaka --> Keyboard
    Interaction --> Keyboard
    Interaction --> Targeting
    Interaction --> Scrolling
    Interaction --> DisplayClock
    Targeting --> WindowAccess
    Scrolling --> WindowAccess
    Scrolling --> DisplayClock
```

## 무엇을 함께 바꾸는가

같은 상태를 관리하고 함께 바뀌는 동작을 한곳에 둡니다. 다른 모듈이 알아야 하는 것은 요청할 작업과 받을 결과입니다.

| 모듈 | 호출자가 쓰는 역할 | 안에서 결정하는 것 |
| --- | --- | --- |
| [Yodaka](../src/App/Controller.swift) | 앱 진입점, 내보내기 없음 | 전역 단축키 등록, 설정 저장, 메뉴, 권한 안내 |
| [Interaction](../src/Interaction/Interface.swift) | `InteractionSession`에 모드 전환, 사전 탐색, 중단, 닫기 요청 | 패널 수명, 키 입력, 라벨·격자, 확대, 포인터 전송 |
| [Targeting](../src/Targeting/Interface.swift) | `TargetFinder`가 후보를 알리고 `HintScope.select`가 선택을 검증·실행 | 접근성 트리, Rex 컨트롤, 캐시, 링크 주소, 확대 보정, AXPress 판단 |
| [Scrolling](../src/Scrolling/Interface.swift) | `ScrollSession`에 키를 보내고 영역·이동·종료 이벤트를 수신 | 영역 탐색, 가속·정지, 포커스 검증, 휠 전송 |
| [WindowAccess](../src/WindowAccess/Interface.swift) | `WindowScope`와 `AX`로 창 상태와 접근성 요소 조회 | 주 창·포커스 창 구분, 문서 변경 판정, Chromium 준비 대기 |
| [Keyboard](../src/Keyboard/Interface.swift) | `KeyLayout`으로 키 코드의 문자·위치 조회 | 물리 키 배열과 역방향 조회표 |
| [DisplayClock](../src/DisplayClock/Interface.swift) | `DisplayFrames`에서 최신 화면 갱신 시각 수신 | OS별 디스플레이 링크·타이머 선택과 밀린 프레임 생략 |

- 패널이 닫히면 키 입력, 진행 중인 탐색, 스크롤이 함께 끝납니다. 이 수명은 `Interaction`이 관리합니다.
- Rex 설정의 선택 가능 여부가 바뀌면 `Targeting`에서 고칩니다. 라벨 배치는 `Interaction`이 후보의 식별자와 좌표로 결정합니다. 화면 코드는 원본 접근성 요소나 URL을 꺼낼 수 없습니다.
- 클릭과 스크롤은 현재 창을 확인하는 규칙만 공유합니다. 한쪽이 다른 쪽의 후보나 캐시를 직접 읽을 수 없습니다.
- 전역 단축키와 격자는 물리 키 해석을 공유합니다. 각 입력 처리기가 `NSEvent`에서 코드만 추출하므로 `Keyboard`에는 AppKit이 필요하지 않습니다.

## 코드 작성 관례

다른 모듈이 사용할 역할은 모듈 루트의 `Interface.swift`에 `package`로 모읍니다. 구현에는 `internal`이나 `private`을 쓰고 앱은 역할을 내보내지 않습니다. 선언 위치와 공개 범위가 적절한지는 코드 리뷰에서 확인합니다.

## 빌드에서 막는 규칙

[Package.swift](../Package.swift)에서 앱 타깃 7개에 Swift 컴파일러 검사 두 가지를 켭니다.

- `InternalImportsByDefault`로 일반 `import`의 접근 수준을 `internal`로 설정합니다. 예를 들어 `Interaction`은 `Targeting.Hint`를 내부에서 쓸 수 있지만 `package` 함수의 반환값으로 내보내면 컴파일이 실패합니다.
- `MemberImportVisibility`는 멤버를 정의한 모듈을 해당 파일에서 직접 가져왔는지 확인합니다.

[ModuleRules](../Plugins/ModuleRules/Plugin.swift)는 [SwiftSyntax 검사기](../scripts/check-module.swift)로 앱 타깃의 모든 Swift 파일에서 `import`를 확인합니다. 비활성 `#if` 안도 검사하며 문자열과 주석은 무시합니다.

| 진단 | 실패하는 예 | 수정 방법 |
| --- | --- | --- |
| `YDK001` | 앱의 `import Targeting`, `Keyboard`의 `import AppKit` | 직접 의존하는 역할로 요청하거나 해당 판단을 소유 모듈로 옮깁니다. |
| `YDK002` | `@testable import`, `@_exported import`, 프로젝트 모듈의 `package import`와 `public import` | 프로젝트 모듈은 일반 `import`로 가져옵니다. 내부 접근이 필요한 테스트는 `YodakaTests`에 둡니다. |
| Swift 컴파일 오류 | `Interaction`에서 `hint.element` 접근 | `HintScope.select`처럼 모듈이 제공하는 동작을 사용합니다. |

모듈별 직접 의존성은 [Package.swift](../Package.swift), 필요한 Apple 프레임워크는 [검사기](../scripts/check-module.swift)에서 관리합니다. Swift와 Foundation은 공통 허용합니다. 허용된 모듈에는 `@preconcurrency import`를 쓸 수 있습니다. `NSScreen`처럼 계약에 필요한 시스템 타입은 `package import AppKit`으로 가져옵니다.

## 검증

```sh
swift build                       # 일반 빌드에도 경계 검사 적용
swift build --target Scrolling    # 선택한 모듈과 그 의존성만 빌드
./scripts/test-modules.py         # 임시 복사본에 위반 코드를 넣고 오류와 복구 확인
./scripts/test-scan.sh            # 화면을 열지 않는 테스트
./build.sh                        # AppKit 테스트, 릴리스 빌드, 서명된 앱 확인
```

`YodakaTests`에서만 기존 내부 동작 검증에 `@testable`을 씁니다. [역할 테스트](../Tests/ModuleTests.swift)는 일반 import로 실행합니다. [CI](../.github/workflows/checks.yml)는 PR과 main 푸시에서 경계 위반 테스트, 화면 없는 테스트, 서명 전 릴리스 빌드를 실행합니다.
