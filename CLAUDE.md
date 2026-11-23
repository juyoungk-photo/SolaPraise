# SolaPraise — working rules

## iPad and iPhone: layout may differ, features may not

**Layout and UI are allowed to be arranged and optimised differently for each
device. Features are not.** Unless an exception is written down explicitly, a
feature is developed for both at the same time and works on both.

Different is fine, and often right:

- iPad draws its own bottom tab bar; iPhone keeps the system one.
- 작업실 is a tab of its own on iPad and lives inside 보관함 on iPhone.
- The 악보 lays sections out side by side on iPad and in one column on iPhone.
- A phone in landscape gives the player the whole height; an iPad does not.

Missing is not. These all shipped broken on one device only, and each was
found by the user rather than by me:

- **말씀 was moved before 찬양 on iPad and not on iPhone.** The order was
  written down twice — `tabItems`, which the iPad bar reads, and the
  `TabView` body, which is what the iPhone bar renders. One got the edit.
- **작업실 was unreachable on iPhone when signed out**, because 보관함
  replaced its whole tab with the sign-in prompt, and on iPhone 작업실 lives
  only inside 보관함.
- **The iPad 악보 had no Key/transpose row and no CCLI footer**, because both
  were `Section`s wrapped in a `Form` inside a `ScrollView`, where a Form
  collapses to nothing.
- **보관함 and 작업실 showed two tab bars on iPad**, because they were the
  last two tab roots still using a large title.

### What this means in practice

1. **Prefer one source of truth over two parallel ones.** The tab bug was not
   a missed edit so much as a structure that required the same edit twice and
   never said so. When a device needs different presentation, branch at the
   presentation, not at the list of what exists.
2. **Verify on both simulators before saying something is done.** Build,
   install and screenshot on an iPhone *and* an iPad. "It builds" is not
   verification, and neither is checking the device the change was written
   for.
3. **Check the states, not just the screen.** Signed out as well as signed in;
   empty as well as populated. 작업실 was present on both devices and
   invisible on one of them only when signed out.
4. **If a feature genuinely should exist on one device only, say so in a code
   comment where it is decided**, with the reason. `showsStudioTab` is the
   model: it states that iPad has room for the tab and that iPhone keeps
   4 tabs rather than 5.

## UI rules

- **The 악보 has three modes, in this order of work:** 일반 (key and
  transposition, comparing with the print) → 편집 (correcting chords and
  marking up) → 연주 (the page alone, to play from). The key can still be
  stepped in 연주 모드 — a song that steps up mid-song — without leaving it.
- **The 악보 never moves when a mode changes.** Entering or leaving 편집,
  그리기 or 연주 모드 leaves the page where it was, the same size: a chord
  is checked against the page as it was, and a player mid-song loses
  their place if it jumps. On iPad the bars float over the page (a little
  of it under them) rather than pushing it; hints and buttons that come
  with a mode take the place of what they replace, at the same height.
- **One tap toggles 연주 모드**, in and out. In 연주 모드 a swipe is read,
  not scrolled — playing, a button is hard to press: sideways turns a page
  (and past the last page, the next song); up or down steps the key a
  semitone. Two fingers scroll a page taller than the screen. Outside 연주
  모드, swiping scrolls as usual.
  The 코드표 is the exception: it is read down, so one finger up or down
  scrolls it even in 연주 모드, and its key is the buttons'.
- **The 코드표 breaks its lines by bars and reads as sentences:** four bars
  to a line, or eight where a phrase runs that long, the pickup leading
  in; two to a line throughout a part that has no room for four. A sung
  line is drawn as a printed chord sheet is — words at their usual
  spacing, chords over their syllables, pushed apart only where chords
  need the room, no barline through the words; bars standing under bars
  was given up for this (user, 2026-11-22). Lines of chords alone (intro,
  interlude) keep their bars, on one set of columns. The block is
  centred. A screen with the width for two columns sets the sections side
  by side, read across and then down. Which lines come out is judged by
  `Tools/bench-chord-chart.swift`.
- **Nothing heavy starts by itself in 연주 모드** — except a 예배's own
  charts, which are read *ahead* so its 연주 모드 never waits: the coming
  week's in the background on the 예배 tab, and the rest of the set while
  its stand is open (`ScoreStandModel.readAhead`). Anywhere else a chart
  not yet read shows as printed; reading chords or a 코드표 waits until
  asked.
- **전체 악보 opens in 연주 모드** (the button and the 콘티 menu's 「전체
  악보로 열기」): it is to play from; one tap brings the bars back.
- **Keys.** Opened from the 예배 tab (전체 악보, a song's 악보), a chart is
  in the latest 콘티 put up's key — every time, whatever was stepped on
  the device to practise. Starting 세션 리더 brings the leader's stand back
  to those keys and the room follows. Found any other way (player,
  작업실, search), a chart opens as printed, or in the key last chosen for
  it on this device. That holds for the person preparing the next 콘티
  too: 전체 악보 opens the one put up, and the stand's 「준비 중」 chip goes
  to the one being made; its keys come from the 순서표.

## Verification

- Both simulators, every time: `iPhone 17` and `iPad Pro 11-inch (M5)`.
- `xcodegen generate` after adding a file, or the build will not see it.
- Prefer a runnable check over an assertion for anything that parses or
  builds a string — those fail silently and look like "no data yet". See
  `Tools/check-sheet-urls.swift`, `check-church-sheet.swift`,
  `check-episode-date.swift`, `check-song-structure.swift`, and
  `check-score-ocr.swift`, which draws a score page and runs the real
  chord recogniser on it.
- Report what was actually verified and what was only reasoned about. Rotation
  and microphone behaviour cannot be driven from here; say so rather than
  implying they were tested.

## When the work is done: onto the connected device

At the end of every piece of work, if one of the user's own devices is
connected — by cable or over the local network, both count — build and
install the new build on it without being asked, so what the user tries
is what was just made. Only a device whose state is `connected`
(`xcrun devicectl list devices`); never one merely `available (paired)`.
Over the network a paired device of someone else's on the same Wi-Fi
can show `connected` too: go by its name, and install only on the
user's own.

    xcodebuild -project SolaPraise.xcodeproj -scheme SolaPraise -configuration Release \
      -destination 'generic/platform=iOS' -derivedDataPath /tmp/claude-501/sp/ddrel \
      -allowProvisioningUpdates build -quiet
    xcrun devicectl device install app --device <Identifier> \
      /tmp/claude-501/sp/ddrel/Build/Products/Release-iphoneos/SolaPraise.app

Release, not Debug: it is what the team will run — faster, and without
the Debug build's stack depth that crashed the stand once — and it
catches code that compiles only under `#if DEBUG`.

Then say it was installed, and on which device. If signing or the
install fails, say so rather than skip it.

## Sanity checks — run them, and grow them

Every serious bug in 예배 준비 was silent: rows written into the wrong
columns, one song added seven times, membership judged by the wrong
account, a failed read that looked like an empty week. So:

1. **Before every commit: `Tools/run-checks.sh`.** It builds and runs every
   `Tools/check-*.swift` from the compile line in each file's own header,
   so a check whose sources stop compiling fails instead of rotting. Add
   `--live` to also audit the real team sheet (read-only, addresses
   masked) — do that before touching anything that writes to the sheet.
2. **워크플로 점검 runs in the app on every load** (`SheetAudit`, shown by
   `SheetHealthView` and the pinned line in 예배 준비). It reads only what
   was loaded and writes nothing; fixes run only from a button.
3. **When a new kind of bug is found, give it a shape in `SheetAudit` and
   a fixture in `Tools/check-sheet-audit.swift`** before or with the fix.
   A clean setup must stay clean there too — an audit that cries wolf is
   ignored.
4. **Accounts.** The YouTube sign-in and the church account are different
   identities to the sheet. Anything that asks "who is this" uses the
   acting account (`TeamStore.actingEmail`: church when connected, else
   the main sign-in). Never judge membership by the YouTube account alone.

## Secrets

`Secrets.xcconfig` is gitignored and must never be committed. The repository
is public: no API keys, no sheet ids, no personal addresses, no church
account handles — in code, comments or commit messages.
