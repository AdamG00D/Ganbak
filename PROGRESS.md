# Wasl — progress log

Read this first when you pick the project up. It says what is done, what is in progress and what comes next, plus
the decisions already taken with the owner (don't re-open them). Keep it current: update it at the end of every step
and commit it together with the step. `AGENTS.md` has the codebase guide; this file has the plan and the state.

Owner preferences that matter for every step: reply in Egyptian Arabic, explain the plan and wait for "تمام",
one commit per step (plain message, no AI attribution), **never build the APK without the owner's explicit OK**
(ask first, even at the very end), and **check the design visually**
(see "Screenshots" below) — the owner cares a lot that nothing looks broken.


## The app is now **Ganbak (جنبك)** — renamed from Wasl (2026-11-27, owner's decision)

- Name chosen with the owner after checking GitHub, the web and the stores (Shabakni / Hawalik / Washwasha / … were
  taken or had bad associations). Store title: «جنبك: شات بدون إنترنت» / «Ganbak: Offline Chat» («بلا نت» was
  dropped on 2026-11-28 — people didn't understand it).
- Website search (2026-11-28): Google found "ganbak offline chat" but not Arabic searches like «جنبك شات اوفلاين» /
  «بدون انترنت», because those words weren't on the page. `tool/site.py` now has a `KEYWORDS` list (Arabic with and
  without hamza, Egyptian and standard, English) that goes into `meta keywords` + JSON-LD, plus a visible
  "بتدوّر على شات من غير نت؟" paragraph, a "ألعاب من غير نت" section (the 9 games), a "تستخدمه فين؟" section
  (trips, desert, Hajj, flights, blackouts…) and FAQ entries with the same phrasing. Add new phrasings there.
- Package `com.adam.ganbak`, Dart package `ganbak`, Kotlin sources in `android/app/src/main/kotlin/com/adam/ganbak/`,
  repo `AdamG00D/Ganbak`, site `https://adamg00d.github.io/Ganbak/`, APKs `Ganbak-<ver>-*.apk` + `Ganbak-android*.apk`.
- **Kept on purpose** (so Ganbak still talks to Wasl 1.6): every protocol label (`wasl/...` HKDF / AAD strings), the
  Nearby service id `com.adam.wasl.mesh`, the LAN beacon fields, method-channel names. Code comments still say وصل.
- Local folders on disk: `Ganbak/Ganbak_App` and `Ganbak/Signing_Key` (renamed by the owner after 2.0).
- Older entries below talk about "Wasl" — that's history.

## Current release: 1.6 — published 2026-11-27 (privacy, secret groups, invites, fair spy dealing)

### Previous: 1.5 — published 2026-11-27 (everything since 1.2: games, identity, guide, Wasl network, offline messages, SOS, Share Wasl, signed identity)

### Earlier: 1.3 — games, visual identity, guide and Wasl network (built, never published on its own)

| # | Step | State |
|---|------|-------|
| 1 | Screenshot tool (`tool/shots/`) + this file | done |
| 2 | Visual identity "Khayamiya" (palette, stitch line, pattern, bunting, launcher icon) — see docs/DESIGN.md | done |
| 3 | Game framework: invites, wire protocol, room host, picker sheet, game screen shell, help pages | done |
| 4 | Two-player games: tic-tac-toe, connect four, battleship, rock-paper-scissors, dots & boxes, memory | done (dice/coin dropped for now) |
| 5 | Group games: memory & dots (group), spy (مين الجاسوس), quiz, mafia | done |
| 6 | "Wasl guide" (دليل وصل) in settings + "؟" on the transport screen | done (`lib/features/guide/`) |
| 7 | Docs (GAMES.md, DESIGN.md, PROTOCOL.md, SECURITY, READMEs, AGENTS.md), version 1.3, release notes | done |
| 8 | Full check: analyze, tests, screenshots of every screen reviewed, release build | checks done; **build waits for the owner's OK**; owner tests on real phones |

### Still open for 1.3

- **Build:** done 2026-11-27 with the owner's OK → `Releases/1.3v/` (4 APKs, same signing certificate as 1.2, so
  updates install over it). Not published to GitHub yet. The build warns that some plugins still use the old Kotlin
  Gradle plugin ("Built-in Kotlin") — harmless today, needs a dependency update before a future Flutter upgrade.
  `.claude/settings.local.json` (not committed) allows Claude to run `./scripts/build_release.sh`.
- **Real-phone test by the owner — postponed by the owner (2026-11-27), do it before releasing** (I can't run
  Bluetooth / Wi-Fi here): a direct game over Bluetooth and over Wi-Fi,
  a group game with 3+ phones (spy or mafia), leaving mid-game, the app in background during a game, and Arabic on one
  phone / English on the other.
- README images: **done** — `flutter test tool/shots/readme_test.dart && python3 tool/shots/readme.py` renders the
  README screenshots (Arabic in `docs/images/screenshots/`, English in `screenshots/en/`) and both banners from the
  real screens, on an in-memory network of real peers (`tool/shots/sample_world.dart`, via `ChatHub.start(testLink:)`).
  The GitHub social preview (`../wasl_social_preview*.png`, outside the repo, uploaded by hand) is still the old look.
- Dice / coin in chat was dropped from this release (not asked for again).

## "Wasl network" — part of 1.3 (owner: one release, 2026-11-27)

The app opens an Android Local-Only Hotspot (no internet) and puts `w {s, p, x}` in its presence; direct Bluetooth
neighbours on "Both" get an offer banner and join with one tap (`WifiNetworkSpecifier`, Android 10+, then
`bindProcessToNetwork`); Android 8–9 get the name/password to enter in Wi-Fi settings. Hosting needs Android 8+,
"Nearby devices" (13+) or location + location on (≤ 12). `LanLink` re-reads its addresses every 3 s and reopens the
beacon socket, so it follows the new network. UI: card in the Nearby tab (wifi / both), offer banner on the home
screen (join button only on "Both"; on Bluetooth it says to pick "Both"), "Start a Wasl network" on the no-network
card, a section with a drawing in the guide.

- Code: `android/.../WaslNet.kt` (channel `wasl/net`), `lib/features/net/`, presence parsing in `mesh_router.dart`
  (`WifiOffer`), hub wiring (`_describe`, `stop()` → `WaslNetwork.shutdown()`), tests in `test/net_test.dart`.
- **Not verified on devices and the Kotlin is not compiled yet** (the owner said not to build). First build: check it
  compiles; then test: host on Android 13+ and on 9, join from 10+, join from 9 (manual), two hotspots bridged by a
  phone on "Both", hotspot closing when Wasl closes, Samsung / Xiaomi quirks (STA drop while hosting).
- Not done (ideas): automatic hosting when many people are on Bluetooth only; QR code for phones without Wasl.

## Next release: 1.4 — owner said "do all your suggestions", phone tests postponed (2026-11-27)

| # | Step | State |
|---|------|-------|
| 1 | Dependencies: pub upgrade incl. gal 3 / permission_handler 13 (compileSdk 37; "permanently denied" now only from `request()`) | done — verified by the 1.4 build |
| 2 | SOS: emergency status in presence (`sos {t}`), banner + generic notification for everyone in the mesh, card in Nearby, guide entry | done (`lib/features/sos/`) |
| 3 | Offline messages ("the message waits for its owner") | done — see below |
| 4 | Wasl network: automatic suggestion when many people are on Bluetooth only + Wi-Fi QR code | done — see below |
| 5 | GitHub social preview, F-Droid metadata, external-audit brief, design doc for signed names/messages | done — social preview = `docs/images/banner.en.png` (already 1280×640, the owner uploads it in GitHub settings); `fastlane/metadata/android/{en-US,ar}` + `docs/FDROID.md` (**blocker: play-services-nearby is proprietary** — options there); `docs/AUDIT.md`; `docs/SIGNING.md` (proposal, waits for the owner) |
| 6 | Docs, version 1.4, release notes, checks; build only with the owner's OK | done — **1.4 built** (`Releases/1.4v`, versionCode 5, same certificate as 1.2/1.3) |

### Step 3 — offline messages (done)

- `lib/features/mailbox/mailbox.dart`: `MailCrypto` (one-way sealed box to the recipient's static key + sealed
  receipts), `Envelope`, `CarryBox` (limits), `MailService` (outbox, hand-over to direct neighbours, carrying,
  delivery, receipts). Wire format and limits: `docs/PROTOCOL.md` §9; what carriers see: SECURITY (en/ar).
- Hub: `ChatHub.mail` is created with the router; control `mb` / `mbd` go to `MailService.receive`; a 15 s tick and
  every router change call `flush()`. `canQueueFor(chat)` = known key, not reachable, not blocked.
- Chat: `ChatSession.queueing` → `send()` goes to `sendOffline`; new `MessageStatus.queued` (last in the enum,
  hourglass icon). ChatPage keeps the input on in text-only mode (`ChatInputBar.textOnly`: no attach / camera / mic /
  games), notice `mailNotice`, hint `mailHint`. The receipt turns the bubble to delivered.
- Saved chats: the waiting envelopes go to `outbox.bin` in the vault and come back on start (a queued bubble whose
  envelope is gone becomes failed). The carry box is memory only.
- Tests: `test/mailbox_test.dart` (crypto, limits) + `test/mailbox_net_test.dart` (A → C carries → B, receipt back to
  A). Screenshot `chat-away` (normal + big). Guide entry under connection.

### Step 4 — Wasl network suggestion + QR (done)

- QR: "Network QR" button on the hosting card opens a sheet with a standard Wi-Fi QR (`WifiOffer.qrText`,
  `WIFI:T:WPA|SAE|nopass;S:…;P:…;;`, special characters escaped), black on white in both themes. Drawn by
  `WifiQr` with the pure-Dart `qr` package (BSD-3, GPL-compatible). For phones that can't join from inside Wasl.
- Suggestion: `WaslNetSuggestBanner` (home, "Both" mode only) when ≥ 3 direct neighbours are on Bluetooth only, no
  Wasl network is offered nearby, and my id is the smallest among them (`WaslNetwork.suggestAmong`) — so one phone
  gets it, not everyone. "Not now" hides it until the hub stops; it doesn't come back after hosting once.
- Tests in `test/net_test.dart`; screenshots `net-qr`, `net-suggest` (normal + big). Guide "how to start" mentions
  the QR. No wire change.

### Extra (owner's request) — "Share Wasl" (done)

- Settings → "Share Wasl" (`lib/features/share/`). Step 1: "Start a Wasl network" button (owner: only on tap, not
  automatic) → Wi-Fi QR + name + password with copy. Step 2: QR of `http://<local ip>:8080/` served by
  `ShareServer` (dart:io, only while the screen is open, GET/HEAD on `/` and `/wasl.apk` only, ≤ 4 downloads).
  The page (`SharePage`) is self-contained HTML (no external fonts/images, CSP `default-src 'none'`), Khayamiya look,
  Arabic/English from the browser (`?l=` switch), install steps, SHA-256 fingerprint (also on the sender's screen).
- Android: `apkInfo` on `wasl/system` → installed APK path, size, SHA-256, split flag (a split install can't be
  shared — the screen says so). An arm64-only APK won't install on 32-bit phones; the page says to get the universal
  build.
- Address: `ShareServer.pickAddress` prefers the hotspot interface while hosting, else wlan; skips mobile data/VPN.
- Tests `test/share_test.dart` (page, file, refused paths, address choice); screenshots `share-idle`, `share-ready`
  (+ big); the page itself was checked in Firefox (ar/en). Guide entry; SECURITY (en/ar) section.
- **Needs the real-phone test**: interface names / addresses of the Local-Only Hotspot differ between phones.

Notes:
- `emoji_picker_flutter` and `flutter_webrtc` still apply the old Kotlin Gradle plugin (warning at build); they are at
  their latest versions — wait for upstream.
- **Android 17 adds a runtime `ACCESS_LOCAL_NETWORK` permission.** Today targetSdk is 36 so it isn't enforced; when
  targetSdk goes to 37, declare it and request it before starting Wi-Fi (LanLink / Wasl network).
- Signed names / group messages (SECURITY limitations 1–2) need an identity-binding design first — see
  `docs/SIGNING.md` (step 5); not implemented without the owner's OK.

## Decisions taken with the owner

**Privacy (2026-11-27, for 1.6)** — owner: "who talks to whom" must not be visible. Agreed: private routing tags for
direct chats / control messages (per-pair, rotating every 10 min, from a pair key), fixed-size padding, private
groups' membership hidden (members announce a secret tag; only owner/admins advertise the group), offline messages
with no sender/recipient in clear (carriers see a random envelope; recipient trial-opens), offline messages accepted
from known people only by default (+ a setting), **group invites** (a member can invite someone into a group).
Games: owner wants **everyone to play** (no narrator) — plan for cryptographic dealing sent to the owner, waiting.
Order: privacy (1.6) first, then the Bluetooth library.

**Releases (2026-11-27)** — publish **one GitHub release only: the latest version**, with notes covering everything
since the last published release (1.2). 1.3 and 1.4 are built locally but are not to be published on their own.

**Identity (2026-11-27)** — no usernames (nothing can reserve a name without a server). Display names are free and may
repeat; identity = key. Agreed: signed names / group messages with a **new id format** (v2 = hash of X25519 + Ed25519
keys; breaks compatibility with older versions — fine while users are few), a key "fingerprint" drawn as a small
khayamiya pattern (profile + verification only; a tiny mark next to a name only when two visible people share it), a
warning when a known person's name appears with another key, local nicknames, the existing "verified" badge.
Order: identity/signing first (1.5), then the Bluetooth library.

**Bluetooth library (2026-11-27)** — approved and postponed. The plan is kept **locally only** (`.claude/plans/`, not in the repo — owner: publish only what's meant to be public).

**Games (1.3)** — entry point is a 🎮 button in the chat input bar; it opens a sheet with the games that fit the chat
(direct = 2 players, group = group games). An invite card lands in the chat; in groups whoever wants to play taps
"join" and the creator taps "start". Result card + rematch at the end. Every game screen and every game tile has a
help button (`؟` in Arabic, `?` in English) that opens a detailed rules page.

- Direct: tic-tac-toe, connect four, battleship (board commitment so nobody can lie), rock-paper-scissors (commit →
  reveal), dots & boxes, memory, dice / coin (commit → reveal, fair).
- Group: memory (2–6), dots & boxes (2–4), spy "مين الجاسوس" (3–12; everyone gets the word except the spy, who gets
  the category; hints in turn, vote, a caught spy may guess the word among 8), quiz (2–15, 4 options, 15 s, points
  for correct + speed, time measured on each phone), mafia (5–15; mafia/doctor/detective/citizens; night → morning
  → 3-min discussion → vote; ties = nobody out; the role of whoever is voted out is revealed).
- Mafia discussion happens **inside the game screen** (dead players can't write; mafia get a private night chat).
- Anyone in a group can start a game.
- "Room host" = whoever started the game. In games with hidden information (mafia, spy, quiz) the host's phone is the
  referee: it deals roles sealed per player with `Box.pairKey` and counts votes. The host plays normally and the UI
  never shows them other players' roles. If the host leaves, the game ends for everyone. A modified app on the host
  could cheat — acceptable for party games; documented in SECURITY.md.
- Cards (كوتشينة) are out. Draw & guess is postponed.

**Identity (1.3)** — "Khayamiya" (the Cairo tent-makers' appliqué): saffron primary, night-ink text / dark background
(not black), tent red for games and alerts, faience teal for connection and safety. Signature elements: the dashed
"stitch" line for connections, a geometric khayamiya pattern used sparingly, Ramadan bunting when someone wins.
Font (IBM Plex Sans Arabic), layout and the 24 cartoon avatars stay. Other accent colours stay as options in settings;
the default becomes "wasl". Preview the owner approved: https://claude.ai/artifact/X2pPEhPXr5vdNNTt9qV4UJ

## Where the games live

- `lib/features/games/core/` — `GameKind` (ids on the wire), `GameEngine`/`TurnEngine` (rules base, commit helper),
  `GameRoom` (one room; host runs the engine, players send `act`s; message list in its doc comment),
  `GameCenter` (rooms of one conversation + their cards in the chat, 1 s pulse, `GameTransport`).
- `lib/features/games/engines/` — rules per game + `createEngine` + `autoMoves` (automatic reveal/answer moves).
- `lib/features/games/data/` — spy words and the quiz bank (bilingual `عربي|English`; quiz: right answer first).
- `lib/features/games/ui/` — picker sheet, chat card + running banner, game screen (lobby, result bar, reactions,
  game chat, countdown), boards (`boards_classic/secret/party.dart`), help page, per-game look (`game_look.dart`).
- Wiring: `ChatHub` gives every conversation a `GameCenter` (`_DirectGames` / `_GroupGames`); private group messages
  are control frames `{t: gm}` sealed with `Box.pairKey(..., 'wasl/game')`. Strings: `tool/l10n_games.py` writes them
  into both ARB files (`python3 tool/l10n_games.py && flutter gen-l10n`).
- Tests: `test/games_test.dart` (rules + rooms on a fake net), `test/mesh_test.dart` "الألعاب فوق الشبكة".
- Boards are always laid out LTR so both players see the same board whatever their language.

## Screenshots (design check)

`flutter test tool/shots/shots_test.dart` renders real screens with the real font into `build/shots/`
(`<name>.<ar|en>.<light|dark>.png`). Use `--name <part>` to render a subset, then `python3 tool/shots/sheet.py`
puts the four variants of each screen side by side in `build/shots/sheets/`. Sample people/chats: `tool/shots/sample.dart`. Look at the PNGs after every UI change:
RTL and LTR, light and dark, long names, small phones. It is not part of `flutter test` (it lives under `tool/`). The `big` group renders key screens with text at 1.3× (like
a phone's large-font setting): any text that spills out of its box fails the run — keep it green.

## Log

- 2026-11-27 — plan agreed with the owner; step 1 (screenshot tool) done.
- 2026-11-27 — step 2 (identity) done: `wasl` accent (default), `accentInk` for brand-coloured text, ink/saffron/
  tentRed/teal tokens, stitch/pattern/bunting/help widgets, khayamiya transport cards, "around you now" strip on the
  chats tab, stitched empty states, new launcher icon.
- 2026-11-27 — steps 3–5 (games) done: 9 games, picker, cards, help pages; screenshots reviewed (fixed: mirrored
  boards in Arabic, clipped grids, bidi of "{name}'s", narrow input field). Next: step 6 (Wasl guide in settings +
  `؟` on the transport screen), then step 7 (docs, version 1.3).
- 2026-11-27 — step 6 done: the old "how Wasl works" sheet became a full guide page (connection methods with
  drawings, mesh, groups, games linking to each help page, safety). Next: step 7 (docs + version 1.3).
- 2026-11-27 — large-text pass (1.3×) added to the screenshot tool; fixed every overflow it found.
- 2026-11-27 — step 7 done: docs/GAMES.md, PROTOCOL §8, SECURITY (en/ar) games section, READMEs, CONTRIBUTING,
  AGENTS.md, version 1.3.0+4, release notes. Waiting for the owner: real-phone test + OK to build.
- 2026-11-27 — owner: postpone the phone test, don't build, tidy the repo, then start 1.4. Repo: new README
  screenshots (ar + en) and banners in the new look, games/guide rows in the READMEs, CI runs the large-text check,
  PR/bug templates mention screenshots and games. Next: 1.4 (Wasl network).
- 2026-11-27 — Wasl network implemented (see its section): Kotlin + Dart + UI + guide + docs + tests; screenshots
  reviewed; the large-text check also caught an old overflow in the Nearby list (fixed). Release notes: added to 1.3
  because 1.3 was never published — ask the owner whether to ship one release or split 1.3 / 1.4.
- 2026-11-27 — security pass on games + Wasl network: group player→host messages must be sealed; malformed host
  states dropped (`ViewGuard`) and read safely (`ViewRead`); invite / reaction / chat flood limits; no evicting
  running rooms; refusing to reveal (battleships, RPS) = cheat after 20 s; direct rematch needs both players; kicked
  members can't send sealed game moves; Kotlin join can't hang; offer banner hidden when already on Wi-Fi with
  people. Tests: games_test (+5), games_ui_test (every game with real and junk state). Docs updated.
- 2026-11-27 — owner: ship everything as one release, 1.3 (games + identity + guide + Wasl network). Version stays
  1.3.0+4; release notes already cover all of it. Next: owner's OK to build, then the real-phone test.
- 2026-11-27 — 1.4 step 1 (dependencies) and step 2 (SOS) done and pushed.
- 2026-11-27 — 1.4 step 3 (offline messages) done: mailbox service, text-only input while the person is away,
  outbox kept for saved chats, mesh test, PROTOCOL §9, SECURITY, guide. Next: step 4 (Wasl network suggestion + QR).
- 2026-11-27 — 1.4 step 4 done: Wi-Fi QR on the hosting card, one-phone suggestion to open a Wasl network when
  many people are on Bluetooth only. Next: step 5 (social preview, F-Droid metadata, audit brief, signing design).
- 2026-11-27 — 1.4 step 5 done (docs only). Owner asked for a new feature: "share Wasl" in Settings (two QR codes:
  the hotspot + a download page served from the phone). Plan agreed (network opens only on tap).
- 2026-11-27 — "Share Wasl" done (see its section). Next: step 6 (docs, version 1.4, release notes), then ask to build.
- 2026-11-27 — 1.4 step 6 done: version 1.4.0+5, release notes (ar/en), fastlane changelogs/5, READMEs. All checks
  green. Waiting for: the owner's OK to build 1.4 (first build with compileSdk 37 — watch Gradle), the real-phone
  test (1.3 + 1.4 features, especially Wasl network / Share Wasl addresses on different phones), publishing v1.3.
- 2026-11-27 — owner: remove the release badge under the README banner (done), check security, then build 1.4.
  Security pass on 1.4: offline messages now reject envelopes with no time or older than 3 days (replay after the
  seen window), carriers check `sk` hashes to `f`, seen ids / pending receipts capped; SECURITY notes that the
  "drop your copy" note isn't authenticated (delay only). Fixed a flaky quiz test that was a real overflow: a long
  category name in the quiz header on a 360-px phone.
- 2026-11-27 — 1.4 built with the owner's OK from 280836a: 4 APKs + SHA256SUMS in `Releases/1.4v`, certificate
  SHA-256 fa4ecf16…c341 (same as 1.3), versionCode 5, compileSdk 37 / targetSdk 36. The first try failed in
  `android_file_picker` 2.2.1 ("Unresolved reference LostDataStore") — a stale Gradle cache after the dependency
  update; `flutter clean` fixed it. **After a dependency update, run `flutter clean` before building.**
  Not published yet (neither v1.3 nor v1.4). Left for the owner: publish, social preview, F-Droid choice, signing
  design, external audit, real-phone test.
- 2026-11-27 — owner: a security review is now required after every new feature (added to AGENTS.md). Owner set the
  GitHub social preview. Postponed: real-phone test, publishing, external audit. Owner to decide: F-Droid route
  (docs/FDROID.md) and signing design (docs/SIGNING.md).
- 2026-11-27 — 1.5 identity done (parts 1–2 + docs): Ed25519 signing key from the seed, id v2 =
  SHA-256("wasl/id/v2"‖X25519‖Ed25519)[0..8], signed presence `{d, sg}` with monotonic `t` (re-signed on change / 5 min,
  verified once per `d`, ≤ 1 check per node per 0.5 s, SOS ignored if `t` > 30 min old), signed group packets
  (`xk`/`ek`/`sg`, not `fc`/`typ`), mail envelopes carry `ek`. UI: fingerprint (`widgets/fingerprint.dart`), mark next
  to repeated names, "Not them?" + chat warning (`impostorOf`, `NameMatch`), nicknames (person sheet "About").
  Tests: identity_test, names_test (+ all old ones updated). Security review: presence-flood rate limit added; replay
  of a genuine old group message noted in SECURITY. **No migration**: 1.5 can't talk to older versions; old saved chats
  stay readable but won't reconnect; old groups must be created again (say so in the release notes).
  Repo description/topics updated (owner OK). Next: website (GitHub Pages), version 1.5 + one release note since 1.2.
- 2026-11-27 — website live: https://adamg00d.github.io/Wasl/ (ar) + /en/, built by `tool/site.py` into `site/`,
  published by `.github/workflows/pages.yml` (Pages enabled via API, build type "workflow"); SEO: title/description,
  hreflang, Open Graph, JSON-LD SoftwareApplication + FAQPage, sitemap, robots. Repo homepage → the site. Owner still
  has to add it to Google Search Console. Version 1.5.0+6, release notes 1.5v (ar/en) cover everything since 1.2
  (one release only, owner's rule), fastlane changelogs/6. All checks green. Not built yet — waiting for the owner.
- 2026-11-27 — groups: signed send time `at` in every packet; an older edit can't undo a newer one (test added).
  Google Search Console: verification file `site/google6da38e735cb6412d.html` (generated by tool/site.py) is live.
  **1.5 built and published** (owner's OK): https://github.com/AdamG00D/Wasl/releases/tag/v1.5 — tag v1.5 at d104409,
  4 APKs + SHA256SUMS, certificate fa4ecf16…c341, versionCode 6. 1.3 / 1.4 were never published (one release rule).
  Next: owner finishes Search Console; then the Bluetooth library (plan first).
- 2026-11-27 — 1.6 privacy, parts 1–3 done (not released yet): route tags for D/U frames (all mesh tests now run
  through them), padding, mailbox v2 (no ids in clear, carriers offer to every neighbour, ≤ 3 hand-overs, trial-open
  ≤ 60/min/neighbour, accept from known people by default + setting "waiting messages from anyone"), hidden membership
  in private groups (`gt`), group invites (`gi`; ask-mode = owner only, pre-approves). Security review: invite with a
  forged owner for a visible group is dropped. Website: download button = `releases/latest/download/Wasl-android.apk`
  (build script now also writes `Wasl-android.apk` / `Wasl-android-universal.apk`; both added to the v1.5 release);
  "protests" removed from the site (README / fastlane still mention it — ask the owner).
  Waiting for the owner: OK on the games plan (crypto dealing for spy, dealing + role commitment for mafia).
- 2026-11-27 — 1.6 finished (not built): privacy parts 1–3, join-request invites need the owner's approval unless the
  owner invited (`gj` carries `by`), **secret groups** (mode `s`: never advertised, everyone announces `gt` tags,
  invite-only from owner/admins; new admin op `add`, the owner keeps admin-added members on state sync),
  **fair dealing for Who's the spy** (`games/core/fair_deal.dart` + `spyMoves`: host never knows the spy or the word;
  caught player proves with `e`; everyone reveals and `DealCheck.verify` runs on every phone), **mafia role
  commitment** (`rc`/`rs`, `mafiaCheck`, banner at the end). "Protests" removed from READMEs and store texts.
  Version 1.6.0+7, release notes 1.6v (since 1.5), fastlane changelogs/7, READMEs, site, guide entry. Security review
  done for each part (see SECURITY en/ar). Waiting for the owner: OK to build + publish 1.6, real-phone test.
- 2026-11-27 — owner feedback fixed before the 1.6 build: buttons never cut their text (wrap to two lines, then
  shrink — `_ButtonLabel` in widgets/ui.dart, test/buttons_test.dart); Wasl network: hostStart times out after 25 s,
  while hosting the app asks the system every 3 s and resets if the hotspot was closed from outside, password can be
  hidden again, "close the network" button on the Share page. Phone tests postponed by the owner. Search Console:
  sitemap still "couldn't fetch" (common for new github.io sites) — owner should use URL inspection → request indexing.
- 2026-11-27 — **1.6 built and published** (owner's OK): https://github.com/AdamG00D/Wasl/releases/tag/v1.6 — tag at
  ffaeba8, 6 APKs (incl. stable `Wasl-android*.apk` for the site button) + SHA256SUMS, certificate fa4ecf16…c341,
  versionCode 7. The website's download button now serves 1.6. Next: the Bluetooth library plan (kept locally).
- 2026-11-27 — Bluetooth library plan approved and **postponed**; kept locally (not published).
  Next now: an Arabic promo/demo video made entirely by Claude (owner: no voice, no phone recordings needed).
- 2026-11-27 — **Renamed to Ganbak (جنبك), version 2.0.0+8** (code, package `com.adam.ganbak`, Dart package `ganbak`,
  docs, store texts, banners, README/store/site images; repo renamed to `AdamG00D/Ganbak`; site live at
  `https://adamg00d.github.io/Ganbak/`). Protocol labels / Nearby service id kept, so 2.0 still talks to Wasl 1.6.
  Owner's name no longer appears in samples / screenshots (neutral name).
- 2026-11-27 — Promo video made (Arabic, ~45 s, vertical 9:16 + horizontal 16:9, real app running on a simulated
  mesh, original background music); the video tooling and files are kept locally, not in the repo.
- 2026-11-27 — Websites for the owner's other apps Shen and Mongez (`adamg00d.github.io/Shen`, `/Mongez`), same
  generator idea (`tool/site.py` in each repo, Pages workflow, download button finds the latest APK via the GitHub
  API). Owner: add each site to Google Search Console.
- 2026-11-27 — Fixed: game scores were swapped in Arabic (the score text was forced LTR while the names flip in RTL;
  now a Row that follows the direction; test added). **Ganbak 2.0 built and published** (owner kept 2.0):
  https://github.com/AdamG00D/Ganbak/releases/tag/v2.0 — 7 files incl. `Ganbak-android*.apk`, same certificate,
  versionCode 8, labels جنبك / Ganbak. The same Google verification file is live on /Ganbak/, /Shen/ and /Mongez/.
  Folder rename: owner runs `~/Downloads/rename_ganbak_folders.sh` after closing VS Code (copies the Claude project
  folder to the new path); then update the folder line in AGENTS.md.
- 2026-12-05 — Owner finished their part: Google Search Console (Ganbak / Shen / Mongez) and the GitHub social
  preview. Folder rename done → AGENTS.md updated. `flutter_webrtc` 1.7.0 is out (we're on 1.6.3) — maybe it drops the
  old Kotlin Gradle plugin; try it at the next dependency update. Next: the real-phone test (checklist given to the
  owner), then Jisr.
- 2026-12-05/06 — **Real-device test** (owner plugged in a Galaxy Tab A7 / Android 16 and two Galaxy A35 / Android 17;
  Claude drove them over adb). Worked: Bluetooth, Ganbak 2.0 ↔ Wasl 1.6, Ganbak network (host on 17, one-tap join,
  closes with the hub), Share Ganbak (download identical to the installed APK), bridge Bluetooth ↔ Wi-Fi, ask-mode
  group, Who's the spy with 3 phones (incl. host in background, player leaving). Found: spy/mafia card colour shows
  the role before reveal, Bluetooth doesn't reconnect after a drop (both sides dial at once), Wi-Fi not released after
  the Ganbak network is lost, «Wasl» left in Arabic strings, Chrome warnings missing from the share page, small text
  issues. Owner decided: **chats are saved by default** from now on. Fixes next, one commit each; then a debug build
  (owner's OK) to retest on the phones.

- 2026-12-06 — Fix 1/10: the hidden role card (Who's the spy / Mafia) is one neutral colour for everyone; the role
  colour (red for spy / mafia) shows only after tapping. Widget test: hidden colour is the same for every role.
- 2026-12-06 — Fix 2/10: Bluetooth reconnects after a drop. The "who dials first" timer wasn't reset on disconnect,
  so after any drop both phones dialled each other at the same moment every 8 s, forever. Now `mesh/dial_turns.dart`
  resets it on disconnect and when the other side starts dialling; the larger id waits 12 s + random 0–6 s.
  Tests: `test/dial_turns_test.dart`. Still to confirm on the phones.
- 2026-12-06 — Fix 3/10: Wi-Fi comes back after the Ganbak network closes. When the joined network was lost, Dart
  cleared its state first, so `leave()` returned early and the system request stayed registered (Wi-Fi stuck on it).
  Now Kotlin `onLost` releases the request itself (and ignores a stale request), and `leave()` always calls native
  unless we're hosting. Tests in `net_test.dart`. Retest on the tablet (Samsung may keep Wi-Fi off on its own).
- 2026-12-06 — Fix 5/10: old name gone. 9 Arabic strings said «Wasl» and the offer banner read «شبكة جنبك جنبك»
  (fixed in the ARB and `tool/l10n_games.py`); notifications (ongoing / generic / summary) used a hard-coded "Wasl"
  title — now the localized app name; files saved to Downloads go to `Download/Ganbak` (was `Download/Wasl`; old files
  stay where they are). Test in `ui_test.dart`: no ARB value contains "Wasl" or «جنبك جنبك».
- 2026-12-06 — Fix 6/10: the Share Ganbak page has a new install step for Chrome's two warnings («تعذّر تنزيل الملف
  بشكل آمن» → «مواصلة», «قد يكون هذا الملف ضارًا» → «التنزيل على أي حال» / "Keep", "Download anyway"), says why
  they're normal and points to the fingerprint. Test in `share_test.dart`.
- 2026-12-06 — Fix 7/10: file sizes no longer flip in Arabic («KB 217» → «217 KB»): `formatSize` wraps the size in
  an LTR isolate. Test: `test/format_size_test.dart` (lays the line out RTL and checks the number is before the unit).
- 2026-12-06 — Fix 8/10: the direct-game lobby said "Waiting for The other side to accept" — and always, because it
  looked the peer up by an empty id. It now uses the chat's title («مستنيين كريم يوافق»), with a lowercase fallback
  string `gameWaitingOther`. Test in `games_ui_test.dart`.
- 2026-12-06 — Fix 9/10: the "Game in progress — Back to it" banner no longer stays after the game ends (the room
  stays open only for a rematch). After the end it shows only when the other player asked for a rematch and I haven't
  answered («كريم عايز ماتش تاني»). Test in `games_ui_test.dart`.
- 2026-12-06 — Fix 10/10 (owner's decision): **chats are saved by default** (`AppSettings.saveChats` → true, also
  for users who never touched the switch; whoever turned it off keeps it off). Reason: with saving off the phone
  forgot everyone when the hub stopped, so offline messages from "known people" were refused. Updated the "how it
  works" text, SECURITY (en/ar), READMEs, AGENTS, PROTOCOL, CONTRIBUTING (en/ar), store description, ui_test.
- 2026-12-06 — Fix 4/10: big Bluetooth transfer no longer makes the receiver show "Not connected". Cause: the
  sender pushed up to 64 chunks (~1 MB) into Nearby's single ordered queue, its presence waited behind them, and the
  receiver dropped the node after 11 s (→ session detached → reconnect + resume). Now (a) any frame on a direct
  neighbour's link keeps it listed, for up to 2 min after its last signed presence (`MeshRouter.presenceVouch`), and
  (b) direct files keep ~128 KB in flight when the route's first hop is Bluetooth (`MeshLink.isSlow`,
  `MeshRouter.slowRouteTo`, `ChatSession.windowFor`). Group files (paced, no acks) unchanged — watch them in the
  retest. Accepted limit noted in SECURITY (en/ar). Tests in `mesh_test.dart`. All 10 fixes done; next: debug build
  + phone retest when the owner says.
- 2026-12-06 — Diagnostics for the phone retest: `Diag.log` (`lib/core/diag.dart`) writes `GANBAK …` lines to logcat
  in debug / profile builds only (release and `flutter test` stay silent): Bluetooth found / dial / result /
  disconnect (with Nearby codes), mesh node up / expired / vouch / link silent, channel close reason, file send
  (window, slow) / resume / done, Ganbak network join / lost / leave, offline messages queued / carried / opened /
  refused / delivered. Events, numbers and short ids only; `test/diag_test.dart` scans every call for content.
- 2026-12-06 — **Phone retest** (profile build, Tab A7 + Galaxy A35 + Galaxy A16): fix 2 works (links come back by
  themselves, ~75 s), fix 4 works (3 MB direct and 6 MB group over Bluetooth without anyone "disconnecting"), saving
  by default works. Found: (A) an endless private-chat handshake storm after a long backlog (PeerLink keeps only the
  latest session id), (B) dialling a vanished phone stalls the other Bluetooth links until our link timeout cuts them,
  (C) group files on Bluetooth paced ~10× faster than the link. Offline message: carried, but delivery blocked by (B).
  Wi-Fi-after-Ganbak-network test postponed. Fix plan goes to the owner first. Owner also asked: game emoji
  reactions vanish too fast.
- 2026-12-06 — Retest fix A: no more endless private-chat handshake storm. `PeerLink` now remembers its last 32
  retired session ids (its own and replaced ones) and drops any frame on them, hellos included — only a never-seen
  sid opens a session; at most 4 new incoming sessions per peer every 10 s. Test `test/peer_link_test.dart`
  reproduces the phone case (stale hellos from both sides delivered at once): storms on the old code, converges now.
  Note: `ui_test` starts a real Wi-Fi hub, so it can flake while a phone runs Ganbak on the same Wi-Fi.
- 2026-12-06 — Retest fix B: a phone that leaves no longer chokes the others' Bluetooth links. NearbyLink keeps one
  connection request in flight at a time, forgets older endpoints of the same node (after a restart), and backs off
  after failures (30 s / 60 s / 2 min, then stops until Nearby finds it again — `DialTurns.failed/parked`). Bluetooth
  links are cut after 30 s of silence (`MeshLink.silenceLimit`) instead of 10.5 s, and a direct neighbour stays listed
  while its link is up (signed presence < 2 min). Tests in `dial_turns_test.dart` + `mesh_test.dart`. Next: fix C
  (Bluetooth group-file pacing), fix D (game emojis), then a new profile build + phone retest (owner's OK).
- 2026-12-06 — Fix B, docs + security review: PROTOCOL §2 / AGENTS describe the Bluetooth dial rules and the 30 s
  silence limit. Review: the advertised Bluetooth id isn't proven, so a device claiming someone's id can make us forget
  their real endpoint (they still dial us) and a device that never answers holds our single dial ≤ 75 s per try
  (backoff, parked after 3) — noted in SECURITY (en/ar) §9. Hardening: NearbyLink remembers at most 64 endpoints.
- 2026-12-06 — Retest fix C: group files over Bluetooth were sent ~10× faster than the link carries (60 ms per
  ~16 KB chunk), so chunks piled up in the queue and messages / presence / handshakes waited minutes behind them.
  `MeshLink.floodPacing` became `floodRate` (file bytes per second: Bluetooth 24 KiB/s, Wi-Fi unlimited); the group
  session waits `MeshLink.paceFor(chunk, rate)` after each chunk, only while the router has a Bluetooth neighbour
  (`hasSlowLink`) — Wi-Fi-only stays at full speed. Same real speed, other traffic interleaves. Test
  `test/group_pacing_test.dart`. Security review: sender-side timing only, nothing new from the network; a chunk
  every ≤ 2 s stays far below the receiver's 40 s stall cut.
- 2026-12-06 — Fix A follow-up: `peer_link_test` failed now and then. Real race: right after `dial()` the session is
  still generating its ephemeral key (not yet `securing`), so a hello from the other side arriving in that moment
  wasn't seen as a simultaneous dial — both sides switched to the other's sid and retired their own, and stuck.
  PeerLink now counts a pending attach as "my dial in progress" (and as `busy`); `ChatSession.attach` is numbered so
  a slower, older attach can't overwrite a newer one, and `detach` cancels a pending one. Deterministic test (both id
  orders) fails on the old code. Security: no wire change; the 4-per-10-s cap still bounds attaches from hellos.
- 2026-12-06 — Retest fix D (owner): game emoji reactions stay 4 s instead of 2.4 — pop in with a small bounce,
  drift up slowly, fade only in the last second; emoji 26 → 30. Several from one person fan out sideways
  (`GameReaction.slot`, ≤ `GameRoom.reactionSlots` = 4 on screen per person, the oldest goes). Test in
  `games_ui_test.dart`; new screenshot `game-reactions` (ar/en × light/dark) checked. Security review: incoming `rx`
  was already limited to the fixed set, players only, one per person every 400 ms; the per-person cap also bounds
  what one player can put on screen. Next: owner's OK for a new profile build + phone retest.
- 2026-12-06 — Phone retest of A–D (profile build, Tab A7 + two A35s): reconnect after Bluetooth off 20 s ✓ but 60 s;
  3 MB direct file 2 min ✓; 6 MB group file ~4.5 min ✓ with a text sent mid-transfer arriving in < 4 s (fix C);
  emojis ✓; Ganbak network: tablet back on the home Wi-Fi 23 s after the host turned it off, 4 s after "Leave" ✓
  (first run of test 3); offline message carried by the tablet and opened by the third phone 15 s after it came back ✓.
  Found: right after a link drops the smaller side dials the old endpoint; if the phone really left, that dial hangs
  ~47 s and stalls the other links (One↔Tab cut by silence while One dialled the gone Two).
- 2026-12-06 — Fix E: a dropped (or hung-and-failed) endpoint is "suspect" (`DialTurns.dropped`) and isn't dialled
  until Nearby reports it found again (≤ 2 min). To learn that quickly NearbyLink restarts discovery 5 s after the
  drop, then every 15 s (≤ 8 times): present phones are re-reported (`bt refound`), gone ones aren't, so no dial ever
  goes to a phone that just left. Tests in `dial_turns_test.dart`. Security: a device that keeps connecting and
  dropping can make us restart discovery at most every 15 s — noted in SECURITY (en/ar).
- 2026-12-06 — Fix F: after Bluetooth was turned off and on with the app running, Nearby's advertising and discovery
  stayed dead (the phone saw nobody and nobody saw it until the user re-entered). NearbyLink now polls
  `SystemBridge.bluetoothEnabled` every 4 s: no dials while off (`bt radio-off`), and when it's back advertising +
  discovery restart and stale endpoints are forgotten (`bt radio-on restart`). On the phones (with fix E): a phone
  back after 60 s off relinked in 3 s; the tablet back after 20 s off relinked to both in 11 s (was 60 s); the other
  two kept their own link the whole time and never dialled the missing phone.
- 2026-12-06 — Phone check of E + F: a phone force-stopped in the middle of a 3 MB transfer between the other two —
  neither dialled it (only `bt refresh`), their link never dropped and the file completed; after the 2-min fallback
  the one dial to it failed in 50 ms (8011) instead of hanging. The stopped phone, relaunched, relinked in 2–6 s.
- 2026-12-06 — Small fix: the "one step before we start" screen (Bluetooth off / permission missing) now re-checks
  every 2 s while it waits. Turning Bluetooth on from the notification shade doesn't pause the app on recent Android,
  so the screen used to stay stuck until "Turn on" was tapped. Checked on the phone: moves on by itself.
- 2026-12-06 — Bridge check ("Both" tablet between a Wi-Fi-only A35 and a Bluetooth-only A35): the two far phones
  saw each other at 2 hops, chatted end-to-end encrypted, a text arrived in < 2 s and read ticks came back. Found: the
  Wi-Fi-only phone still showed call / video buttons for the far phone — the call rang for 45 s then said "no answer"
  while the other phone never saw it, and a video would be dropped silently on the Bluetooth side. Fix: calls, video
  and Wi-Fi-size files need the person to be a direct Wi-Fi neighbour (`DirectChat.directWifi`, used by `canCall`
  and `ChatSession.directWifi` → `canSendVideo` / `fileLimit` = Bluetooth's 50 MB otherwise), whatever my own mode.
  Test `test/route_limits_test.dart`; on the phones the buttons are gone for the far phone and a real call with the
  direct neighbour still connects.
- 2026-12-06 — "Both" with Wi-Fi off: the big red "Not connected to any network" card was shown on top of every page
  although Bluetooth was working. In "Both" it's now a one-line row ("No Wi-Fi — on Bluetooth only" + "Open Wi-Fi",
  `_NoWifiLine`, string `wifiOffBluetoothOnly`); Wi-Fi-only mode keeps the full card, and a Bluetooth failure still
  shows its own card. Checked on the tablet: en dark, ar light, 1.3× text.
- 2026-12-06 — Tests isolated from the real Wi-Fi: `ui_test` and the screenshot tool started the hub on the machine's
  real Wi-Fi, so a phone running Ganbak on the same network joined in (it failed `ui_test` with a stray reaction, and
  could have shown up in README screenshots). Both now use `QuietLanLink` (`test/support.dart`): a `LanLink` the
  screens treat as normal Wi-Fi (Ganbak network card, connect by address) that opens no sockets. Checked with a fake
  phone on the real Wi-Fi: the old `ui_test` failed the same way, the new one and all screenshots pass, and no
  screenshot changed beyond the usual run-to-run differences (times, random ids). No app code changed.
- 2026-12-07 — Phone run of the three postponed tests (profile build; Tab A7 + A35 + Galaxy A16): 3-phone join-request
  group over Bluetooth ✓ (requests, accept, messages in ~2 s) and "Who's the spy?" played to the end ✓ (one spy,
  six hints in turn, vote, wrong guess, same result on all three); SOS across the bridge both ways ✓ (≤ 6 s, stopping
  clears it ≤ 6 s); voice note Bluetooth → Wi-Fi ✓. Found: a 1.6 MB photo from the Wi-Fi-only phone to the
  Bluetooth-only one arrived but the chat dropped 4–5 times over 2 min, and a 3 MB group file from the Wi-Fi side made
  the far phone lose it twice — the bridge's Bluetooth queue held everyone's presence back.
- 2026-12-07 — Fix: files across a Bluetooth bridge. A Wi-Fi-only phone only saw its own first hop (Wi-Fi), so it sent
  private files in 115 KB pieces with 36 in flight (~4 MB queued at the bridge) and group files at full speed. Presence
  now carries `bt: 1` while a node has a Bluetooth neighbour (`MeshNode.bluetooth`, `MeshRouter.bluetoothInMesh`).
  Private files to someone who isn't a direct Wi-Fi neighbour, while there's Bluetooth anywhere, use Bluetooth-size
  pieces and window (`ChatSession.fileChunkFor` / `slowMaxFrame`: ~130 KB in flight); group files are paced at
  Bluetooth speed and capped at 8 MB (`GroupSession.slowMesh`; the receiving limit doesn't change, so files from older
  versions aren't refused). Direct Wi-Fi, direct Bluetooth and all-Wi-Fi meshes are unchanged. Tests in
  `group_pacing_test.dart`; PROTOCOL updated. Security: a node lying `bt` only slows file sending around it — noted in
  SECURITY (en/ar); the field reveals nothing a Bluetooth scan doesn't.
- 2026-12-07 — Game texts seen on the phones: winners were joined with a hard-coded Arabic comma ("Tab، A16 won!" in
  English) — now `listSeparator`, also in the spy cheat line and the mafia team; several winners use the new plural
  `gameWinners` ("… كسبوا!"). The host's own group lobby said "Waiting for <host> to start" — now "Enough players —
  tap Start" (`gameReadyHost`) on the game screen and the chat card. Tests in `games_ui_test.dart`. No network change.
- 2026-12-07 — Phone retest of the bridge fix (same setup: tablet "Both", A35 Wi-Fi only, A16 Bluetooth only).
  Direct Wi-Fi 6 MB A35 → tablet: old build 10.1 s / 8.8 s, new build 8.9 s / 8.0 s, same 115 KB pieces and window
  36 although Bluetooth is in the mesh — no slowdown. The 1.6 MB photo A35 → A16 across the bridge: 117 s, now in
  16.5 KB pieces, window 8, and no drop at all (before: 128 s with 4–5 drops). 3 MB group file from the A35: ~2 min 15 s,
  no node lost on any phone, and a text sent right after it reached the A16 in ~3 s (before: the far phone lost the
  sender twice for about a minute). New lobby / winner texts checked on the phones; a whole spy game across the bridge.
  Spy fairness, checked because the same phone was the spy twice: 600 real deals (`Random.secure`) for 3 players gave
  seats 188 / 219 / 193 and the 15 words 27–53 times each — uniform (twice in a row is a 1-in-3 chance).
- 2026-12-07 — Version 2.1 (versionCode 9): release notes `release_notes/2.1v.txt` / `2.1v.en.md`, store changelogs
  `9.txt` (ar / en). Built with the owner's OK after the phone tests; test app removed from the three phones.
