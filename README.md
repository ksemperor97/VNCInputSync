# VNC 한/영 동기화

화면 공유(VNC)로 다른 Mac을 볼 때 원격 Mac의 한/영 상태를 이 Mac과 같게 맞춘다.

- 화면 공유 창 안에서 누른 한/영 키는 원격 Mac에만 들어간다(2026-11-29 확인). 그래서 원격마다 `ssh <원격> inputsource watch`를 열어 두고, 화면 공유가 맨 앞일 때 원격이 바뀌면 이 Mac을 같은 상태로 바꾼다.
- 화면 공유가 맨 앞에 있을 때 이 Mac 쪽에서 한/영이 바뀌면(메뉴 막대 등) 원격을 같은 상태로 바꾼다.
- 화면 공유 창을 누를 때와 새로 연결될 때는 원격을 이 Mac 상태로 한 번 맞춘다.
- 원격 Mac에는 `"ko"`/`"en"` 절댓값을 보낸다. 토글을 보내지 않으므로 키가 빠지거나 두 번 들어가도 어긋나지 않는다.
- 소스: `Sources/Shared/InputState.swift`(공통), `Sources/inputsource/`(원격용), `Sources/vnc-inputsync/`(감시기).
- 원격은 화면 공유 연결의 상대 주소(5900번 포트)를 `~/.ssh/config`의 HostName과 맞춰 찾고, ssh로 `~/.local/bin/inputsource set ko|en`을 실행한다.

## 필요한 것

- 이 Mac과 원격 Mac 모두 macOS 13 이상(빌드 대상. 실제로 써 본 것은 macOS 15와 26, Apple 실리콘과 Intel). 입력 소스는 한국어와 영어(ABC 등) 두 가지를 쓴다고 본다.
- macOS 기본 화면 공유 앱(Screen Sharing)으로 원격에 접속한다.
- 이 Mac에서 원격 Mac으로 비밀번호 없이 ssh 접속이 된다(키 인증). 원격에서 "원격 로그인"을 켠다.
- `~/.ssh/config`에 원격마다 별칭이 있고, `HostName`이 화면 공유로 접속하는 IP 주소와 같다. 예:

  ```
  Host office-mac
    HostName 100.64.0.10
    User me
  ```

- 빌드에 Xcode Command Line Tools(`swiftc`, `lipo`)가 필요하다.

## 설치

```bash
./install.sh local                       # 이 Mac: 감시기를 LaunchAgent(com.sjk.vnc-inputsync)로 상시 실행
./install.sh remote office-mac home-mac  # 원격 Mac: inputsource 복사 (ssh 별칭)
```

기록: `~/Library/Logs/vnc-inputsync.log` (ms 단위 시각). 원격이 바뀐 줄의 `here N ms`는 이 Mac이 받은 뒤 바꾸기까지, `remote→here ~N ms`는 원격 시계 기준이라 시계 차이만큼 틀릴 수 있다.

속도(2026-11-29): 원격은 30 ms마다 상태를 읽고(watch 프로세스 CPU 0.1%), 이 Mac은 감시기 안에서 바로 바꾼다(프로세스를 새로 띄우지 않음). 설치는 복사 뒤 이름 바꾸기로 한다 — 실행 파일을 제자리에서 덮어쓰면 macOS가 다음 실행을 죽인다(exit 137).

제거: `launchctl bootout gui/$(id -u)/com.sjk.vnc-inputsync && rm ~/Library/LaunchAgents/com.sjk.vnc-inputsync.plist ~/.local/bin/vnc-inputsync`

## 한계

- 화면 공유 창이 여러 개 열려 있으면, 어느 창이 앞에 있는지 구분하지 않고 열린 원격 전부를 맞춘다(창 제목을 읽으려면 화면 기록 권한이 필요해서 쓰지 않았다).
- 원격 Mac에서 마우스로 입력 소스를 바꾸면 이 Mac은 따라가지 않는다. 다음에 한/영을 누르거나 창을 다시 누르면 이 Mac 상태로 맞춰진다.
- `~/.ssh/config`에 별칭이 있고 키로 접속되는 Mac만 맞춘다. 별칭이 없는 주소는 기록에 `no ssh alias for <IP>`로 남는다.
