# 원격 교정 연결 (Firebase) 설정

악보에서 코드를 고치면 같은 방에 있는 기기에는 곧바로 반영됩니다. 이 설정을 하면 다른 곳에서 같은 곡의 악보를 열어 둔 팀원에게도 1초 안팎으로 반영됩니다.

- 오가는 것은 방 안에서 주고받는 것과 같습니다. 코드 교정, 가사 교정, 그리기, 그리고 「어떤 악보를 가졌는지」 알리는 신호입니다.
- 세션 리더의 페이지 따라가기는 방 안에서만 됩니다.

설정하지 않으면(기본값) 앱은 지금처럼 같은 방의 기기끼리만 주고받습니다.

## 1. Firebase 프로젝트

1. [Firebase 콘솔](https://console.firebase.google.com)에서 프로젝트를 만듭니다. Google Analytics는 필요 없습니다.
2. **Authentication → 로그인 방법 → 익명**을 사용 설정합니다.
3. **Realtime Database → 데이터베이스 만들기**를 누릅니다.
   - 위치는 가까운 곳을 고릅니다.
   - 「잠금 모드」로 시작합니다.
4. **Realtime Database → 규칙**에 아래 규칙을 붙여 넣고 게시합니다.
5. **프로젝트 설정 → 일반**에서 **웹 API 키**를 확인합니다.
   - Google Cloud Console에서 이 키를 앱의 번들 ID로 제한해 두는 것이 좋습니다.
   - 이때 허용할 API는 **Identity Toolkit API**와 **Token Service API**입니다.

## 2. Secrets.xcconfig

`Secrets.xcconfig`는 저장소에 올리지 않는 파일입니다. 여기에 두 값을 넣습니다.

```
FIREBASE_DB_URL = your-project-default-rtdb.firebaseio.com
FIREBASE_API_KEY = (웹 API 키)
```

`FIREBASE_DB_URL`에는 **호스트만** 적습니다. xcconfig에서는 `//`부터 주석으로 읽히므로 `https://`를 붙이면 값이 잘립니다.

## 3. 규칙

```json
{
  "rules": {
    "teams": {
      "$team": {
        "charts": {
          "$chart": {
            "log": {
              ".read": "auth != null",
              "$message": {
                ".write": "auth != null && $team.matches(/^[0-9a-f]{12}$/) && !data.exists() && newData.exists()",
                ".validate": "newData.hasChildren(['kind', 'fileId', 'key', 'sender', 'from']) && newData.child('kind').val().matches(/^(delta|lyrics|chords|digest|ink|want)$/)",
                "xfdf": { ".validate": "newData.isString() && newData.val().length < 98304" },
                "rich": {
                  "data": { ".validate": "newData.isString() && newData.val().length < 98304" }
                }
              }
            }
          }
        }
      }
    }
  }
}
```

**허용하는 것**
- 앱에 익명으로 로그인한 기기는 `/teams/<팀>/charts/<악보>/log` 아래에서만 읽고 쓸 수 있습니다.
- 쓰기는 메시지를 하나씩 **새로 추가하는 것만** 됩니다. 이미 있는 메시지를 고치거나 지울 수 없습니다.
- 메시지 하나의 크기는 약 96 KB까지입니다. 이보다 큰 그리기는 방 안에서만 오갑니다.
- `/teams` 목록 자체는 읽을 수 없습니다.

**저장되는 곳**
- 팀은 팀 시트 ID를 해시로 만든 12자리 값으로만 구분합니다. 시트 ID 자체는 Firebase에 저장되지 않습니다.

## 알아 둘 것

- **교정은 실시간으로만 전달됩니다.** 고칠 때 악보를 열어 둔 기기에만 갑니다.
  - 나중에 여는 사람에게는 지금처럼 「콘티 올리기」(매니페스트)나 PDF로 전달됩니다.
  - 앱은 지난 메시지를 다시 읽지 않습니다.
- **기록이 쌓입니다.** 메시지는 지우지 않고 계속 쌓입니다.
  - 한 팀이 쓰는 양으로는 무료 요금제(Spark, 1 GB)에 오래 들어갑니다.
  - 정리가 필요하면 콘솔에서 `teams` 아래를 지우면 됩니다. 앱은 지난 기록이 필요하지 않습니다.
- **익명 로그인의 한계가 있습니다.** 앱 안에 든 키를 꺼낸 사람은 익명으로 로그인할 수 있습니다.
  - 그래도 12자리 팀 값을 모르면 그 팀의 경로를 찾을 수 없습니다.
  - 그런 사람이 할 수 있는 일은 메시지를 덧붙이는 것뿐이고, 지우거나 고칠 수는 없습니다.
- **개인정보 처리방침을 먼저 고쳐야 합니다.** 이 기능을 켜면 교정, 그리기, 표시 이름이 Google Firebase를 거칩니다.
  - 지금 처리방침(4. 근처 팀원 기기와의 연결)에는 「인터넷이나 서버를 거치지 않는다」고 적혀 있습니다.
  - 켜기 전에 이 부분을 고쳐야 합니다.
