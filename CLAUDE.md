# confessional-christianity-v2: facts

## What it is
confessionalchristianity.com (Next.js 16, App Router, on Vercel) and the **Confessional Christianity** iOS app (SwiftUI,
live on the App Store: 1.0 READY_FOR_SALE, build 2, Aug 2026). Its two pillars are catechizing children through a historic catechism and reflecting on Lord's Day sermon insights through weekly meditation. It also provides the confessions and scripture. Devotions, reading plans, Family Worship, the prayer list and the web
catechism session (`/programs`) were cut in TKL-856; their old URLs 301 in `next.config.ts`. Background: `README.md`, `docs/DOMAIN.md` (id grammar; read
before touching search or routing), `docs/catechism-first-prd.md`.
Linear project: **confessional christianity** (team TKL): https://linear.app/software-studio/project/confessional-christianity-737c8c0f61f0

## Layout
- `src/`: the website (App Router). `content/`: essays, program prayers (markdown/JSON, source of truth).
- `normalized-data/`, `dataMapping/`: confession text and the id → entry map (server-only).
- `scripts/`: Algolia indexing, prayers authoring, `ios/sync-content.mjs` (copies `content/` into the app bundle).
- `ios/App/`: the app. `project.yml` is the XcodeGen spec (the `.xcodeproj` is generated; don't hand-edit it; its top-level `schemes:` block is what writes the shared `ConfessionalChristianity` scheme, so a regenerate keeps `-scheme` working, TKL-1149). `Sources/`, `Widget/` (Home Screen widget, App Group `group.com.confessionalchristianity.app`).
- `ios/DomainKit/`: SwiftPM package with the app's pure logic and bundled content; its tests run on the host Mac.
  `QuoteCard/` is the share-image renderer (TKL-842), with its own copy of the fonts in `QuoteCardFonts/`. Its snapshot
  fixtures are in `Tests/DomainKitTests/Fixtures/QuoteCard/`: re-record `native/` with `QUOTE_CARD_RECORD=1 swift test`
  after an intended visual change; regenerate `prototype/` (the approved TKL-840 design via headless Chrome) with
  `ios/DomainKit/scripts/quote-card-prototype/render.sh`. Lord's Day feed cards share as square PNGs through it
  (TKL-1060, `LordsDayFeedCard.quoteCardContent`/`sharePNG`); their snapshots are in `Fixtures/QuoteCard/lordsDay/`.
- `ios/AppStoreScreenshots/`, `ios/design-assets/`: listing art.
- `infra/`: AWS CDK (TypeScript) for accounts, the Cognito pools (see "Accounts" below and `infra/README.md`).
  `ios/App/Resources/amplify_outputs.{dev,prod}.json` are its generated, committed client configs.

## Setup
- Node 22, `npm ci`.
- Each worktree needs the gitignored `.env.local`: copy it from the main checkout (`cp ../confessional-christianity-v2/.env.local .`). Names are in `.env.example`; never print values.
- Xcode 27, XcodeGen at `/opt/homebrew/bin/xcodegen`. Bundle id `com.confessionalchristianity.app`, team `7GZKY29XJH`, automatic signing. iOS 17.0 target, Swift 6.
- Simulator: **"CC iPhone 17 Pro"** (its own, so runs don't fight barbrabell's shared "iPhone 17 Pro").
- Screenshots without taps (DEBUG launch args, `xcrun simctl launch <dev> com.confessionalchristianity.app -Key value`; the simulator
  runs headless, so there is no window to click): `-VerseReaderFixture verse|long|citations|revelation|notes|end|loading|error` (`revelation` is Rev 2:14, cited by WCoF 20.4; plus
  `-ReaderSettingsSheet YES`, `-ReaderConfessionsSheet YES`, TKL-972, and `-ReaderConfessionsClause YES`, which opens the first citing clause in the library's own entry page inside the sheet with that clause active, TKL-1169),
  `-ReaderChapterReference Rom.8.28`, `-ProofTextSession catechizing-shorter-catechism:32[:Rom.8.30]` (session at Q. 32, optionally
  with the proof-text reader pushed) plus `-ProofTextReaderCard verse|notes|end`, `-LordsDayLandingFixture week|sunday|drafting|review|none|first|offline|error|waiting|keptPlusEmpty` (the Lord's Day landing page in that state from an in-memory store, TKL-1063; `waiting` is typed notes saved offline, waiting for the network with no error card, TKL-1242; `first` is the first-Sunday onboarding, TKL-1167; `-SeedSampleSermon YES` keeps the first-Sunday sample sermon in the app's store, so `-StartTab lordsDay` shows the onboarding's loop-done state; `-LordsDayLandingScroll bottom` opens it scrolled to the "Your journal" section, TKL-1164; `keptPlusEmpty` computes its state from a kept sermon plus an empty pending review, with the "nothing to keep" panel that opens it, TKL-1103; `-LordsDayStackPage N` sets the stack's top page, default 4; `-LordsDayStackSermon N` starts the stack swiped sideways to sermon N, TKL-1096; `-LordsDayReelAt 0:4` opens the reel at sermon 0, page 4; `-LordsDayOpenReel N` opens the Lord's Day tab's own reel (the app's store) at sermon N's cover, TKL-1115, or on page P with `-LordsDayOpenReelPage P`; on a card page `-LordsDayReelEditCard YES` opens its editor, `-LordsDayReelRedrafting YES` shows it redrafting and `-LordsDayReelRemoveCard YES` removes it with Undo showing for 6 s, TKL-1114; `-LordsDayReelBubble YES` shows the scrub bubble; `-LordsDayRailHold YES` holds the dot rail visible, which otherwise shows only while the reel is being swiped or scrubbed (TKL-1149); `-LordsDayReelCards 22` pads the fixture's newest sermon to 22 cards, a 23-page reel with a Scripture quote, TKL-1122), `-LordsDayReviewFixture filling|complete|smyrna|empty|sample|streaming` (reviewing drafted cards, TKL-863; `streaming` sends one page's four cards 3 s apart before its page event, as the server streams them, TKL-1228; `sample` is the first-Sunday "Try it" page with its coach lines, TKL-1167: a coach line shows once ever, so add `-FirstSundayCoachSeen.drafting NO` / `-FirstSundayCoachSeen.review NO` to see it again; `empty` drafts 0 cards and shows Retake, Type instead (TKL-1085) and Discard these notes, TKL-1103: sample drafts replayed into a throwaway
  folder; `filling` stays mid-fill with the reading-step line and paced bar under the drafting line (the server drafts at low thinking and sends no thoughts, TKL-1227; DomainKit `ReadingPace`); add `-LordsDayReviewPages 1` for a one-page read whose step line changes every 4 s; `smyrna` drafts the Revelation 2:8-11 note into an empty note, so its title, preacher and passage come from the drafted `sermon` event, TKL-1061) plus `-LordsDayReviewCard p0-1|drafting` (open at that card), `-LordsDayReviewOpenDetails title|preacher|passage|church|date` (the sermon details sheet open with that field focused, or its calendar shown for `date`, TKL-1085), `-LordsDayReviewApplyDetails "Title|Preacher|Passage|Church"` (saves those details once drafting is done, to show the header after Done), `-LordsDayReviewEditCard p0-0`, `-LordsDayReviewRedrafting p0-0`, `-LordsDayBatchFixture picker|cap|reading|groups|oversized|failed|queue|review|date|allKept|keep|offline|signedOut|rateLimited|unavailable|offlineResume` (batch import, TKL-1108; the last five stop the read after its first six pages with that error, TKL-1109, DomainKit `BatchReadStop`, and `offlineResume` then resumes by itself to the groups: `picker` shows the intro, `cap` shows 30 selected pages, `queue` shows the review pager, `date` opens Edit details on Date, `reading` holds the read in progress, `oversized` merges the sample pages into one group, `failed` shows a retryable page and `allKept` previews the journal summary; seven sample pages read into three sermons on the grouping screen; `review` opens the sermon whose date was guessed; `keep` writes to the app's store, keeps all three and shows the app, so with `-StartTab lordsDay -OpenJournal YES` it is the journal with three imported Sundays), `-LordsDayNotesFixture two|one|typed|unclear|none|search` (a kept sermon's reel on its notes pages, TKL-1231, beside the approved TKL-1230 prototype: `two` photographed pages, `one` page, `typed`, `unclear` the page with `[?]` words, `none` a sermon kept without text so the reel ends at its last card, `search` the page a journal search for "golden chain" opens, highlighted; add `-LordsDayNotesTip YES` for the `[?]` explanation; photographed pages are saved joined by `SermonNotes.pageJoiner`, a form-feed line, since a page keeps its own blank lines; `-JournalOpenNotes first` opens a journal hit as a notes hit does), `-LordsDayCaptureFixture camera|strip|type|details|batchEntry`, `-LordsDayStartCapture YES` (taps Photograph notes on the Lord's Day tab; signed out, it opens Sign in first and the camera after, since drafting needs an account)
  (the notes camera with a sample page), `-LibraryEntry westminster-confession-of-faith:WCoF-2-1` (one library entry page), `-StartTab today|catechism|lordsDay` (open on that tab), `-OpenJournal YES` (with `-StartTab lordsDay`, pushes the sermon journal, TKL-944) plus `-JournalFixture empty|1|50|500` (that many synthetic Lord's Days instead of the store), `-JournalLens time|scripture|topic|insights`, `-JournalQuery <words>`, `-JournalYear 2025`, `-JournalMonth 3`, `-JournalBook Rom`, `-JournalChapter 8`, `-JournalTopic 11`, `-JournalTopicSort count|wcf`, `-JournalZoom years|months|sundays`, `-JournalOpenSermon first` (plus `-JournalSermonFace summary|fairCopy` and `-JournalSermonUnavailableFairCopy YES`), `-JournalInsightsCard 0..5`, `-JournalOpenWrapped YES` (plus `-JournalWrappedSlide 0..5`), `-JournalOpenReel first|<n>` (the reel at that hit's sermon, as its Read button does, TKL-1085); the app logs `year grid ready: N Lord's Days in M ms` (category `journal`), `-OpenSheet settings|addChild` (open that sheet on Today) plus `-AddChildName <name>` (Add a child pre-filled, as if Add was tapped: a seeded name shows the duplicate error) and `-AddChildCatechism CfYC -AddChildStart 12` (its catechism picker and starting question, TKL-1117), `-EditChild <name>` (with `-OpenSheet settings`, opens that child's Edit sheet: rename, change catechism or remove, TKL-1116) plus `-EditChildCatechism CfYC` (that catechism picked) and `-EditChildConfirmRemove YES` (its remove confirmation), `-TodayEditChild <name>` (on Today, that child's Edit as its row's long-press menu opens it, TKL-1214) and, with `-StartTab catechism`, `-CatechismEditChild <name>` (swipes to that child's card and opens its Edit, as tapping the name on the card does); the long-press menu itself can't be opened by a launch arg: `ChildEditGatewayUITests` long-presses it and writes `today-menu-<theme>.png` and the other gateway shots to `TEST_RUNNER_EDIT_SHOTS=<dir>`, named by `TEST_RUNNER_EDIT_THEME=light|dark` (set the simulator's appearance with `simctl ui` per run; `XCUIDevice.appearance` pins a simulator to light, so don't use it; the test seeds guest children, so run it on a signed-out simulator or the guest-merge screen covers it), `-SeedChildren "Samuel:9:WSC,Thomas:12:CfYC"`
  (those children at those questions of those catechisms, catechism optional and WSC by default, only when there are none yet: a fresh install is the empty state), with `-StartTab catechism`: `-CatechismCard N` (swipe to the Nth child's card, 0-based), `-OpenLibrary YES` (the Library) and `-OpenLibraryDocument <slug>` (that document's contents, e.g. `catechism-for-young-children`), `-SeedSermonWeek YES` (the sample sermon
  week, `SampleSermonWeek`, saved to the app's store, only when it has no notes; `-FreshLordsDayStore YES` first clears every Lord's Day note an earlier run left, so UI tests on the shared simulator start from their own seed, TKL-1162; add `-SeedSameDaySermon YES` for a second, older note of the same Sunday, "The Morning Lesson", TKL-1115; the old week feed and `-LordsDayFeedFixture` were retired in TKL-1085: Today then shows the week's sermon stack at the card the Lord's Day tab
  was last on, not a card per weekday, TKL-941; Today's Settings and Add a child pairs: `-SeedChildren "Samuel:9,Thomas:4" -OpenSheet settings|addChild`
  against `render.sh settings-full-<theme>` / `addchild-full-<theme>`), `-EsvOffline YES` (reader,
  verse cards and the cards generator act offline), `-LordsDayCardsEndpoint <url>` (DEBUG-only override for `LiveCardsGenerator`, e.g. a local dev server; Release always hits the hosted endpoint), `-LordsDayReplayDrafts YES` (DEBUG: the tab's drafts replay the Smyrna fixture instead of calling the endpoint, only while online, and capture needs no account; `LordsDayOfflineCaptureUITests` uses it with `-OfflineMode YES` to capture offline, kill, relaunch online and see the note drafted by itself, TKL-1085; screenshots to `TEST_RUNNER_OFFLINE_SHOTS=<dir>`), and
  `-FamilyReadingFixture first|mid|done` (Today's Bible row: nothing read, Genesis 2 read before today, Genesis 3 read today; TKL-1220; the stored place is DomainKit `FamilyReadingState`, synced as the account's one `family_reading` row) and `-FamilyReadingOpen YES` (taps that row: the reader on the next chapter; add `-ProofTextReaderCard verse|end`, and reaching the end page saves the chapter),
  `-SkipNotificationOffer YES` (always pass it: an unanswered notification prompt survives reinstalls until the simulator reboots),
  `-OpenReminders YES` (with `-OpenSheet settings`, opens Reminders), plus
  `-ReminderFixture full|first|off|denied|nonotes|loading|error` (sample settings and scheduling states, without changing saved reminder choices or pending requests),
  `-ReminderFixture full -ReminderAsk YES` (opens the permission explainer),
  `-FireReminder weekday|saturday|resurfaced|catechism` (builds two sample sermon weeks in memory and routes a planner notification; `resurfaced` opens the earlier line), plus
  `-FireReminderWithoutNotes YES` (with `-FireReminder weekday|saturday`, verifies a generic notification opens the Lord’s Day landing page),
  `-OpenSignIn YES` (with `-OpenSheet settings`, opens the sign-in sheet on top), `-SignInStubVerifyDelay 1 -SignInStubApple <address|none>` (with `-OpenSheet settings`, signs in with a stubbed Apple account as if Apple returned that address, showing the "Signed in as …" confirmation, TKL-1254; it also finishes the sign-in from the sign-in sheet wherever that opens, e.g. `-StartTab lordsDay -LordsDayStartCapture YES`, where the sheet shows "Signed in as …" for 1.6 s, closes itself and the capture opens; Apple's address is kept on the phone by DomainKit `AppleAccountEmail`, never written to the pool's `email`), `-OpenSignOutConfirm YES` (with `-OpenSheet settings`, opens the sign-out confirmation sheet; add `-SignOutGooglePage YES` for the line a Google session from before the private sign-in sees, TKL-1258: its sign-out still opens Google's logout page once, DomainKit `GoogleSignOutPage`; a sign-out Amplify refuses keeps the app signed in with its data and shows `SignOutCopy.failed` under Sign out), `-SettingsAutoSignOut YES` (confirms sign-out and clears local synced data once restored, once per launch: with `-OpenSignIn YES` and the `-SignIn…` driver below it shows a sign-out followed at once by a second sign-in, TKL-1252), `-GuestMergeFixture full|loading|error` (the "Keep what's on this phone in your account" merge screen, TKL-1070), `-GuestMergeAutoConfirm YES` (auto-confirms the guest merge screen on first sign-in),
  and for signing in without taps (TKL-928, dev pool only): `-SignInEmail otp-test@cc-dev-mail.barbrabell.com -SignInAutoSend YES -SignInCodeFile /tmp/code.txt`
  sends the code through the sheet, then types and submits each new code written to that host file (2 s later, for a screenshot);
  fill the file from `infra/scripts/inbox-code.sh`.
  The app follows the system light/dark setting (there is no launch arg): `xcrun simctl ui <dev> appearance light|dark`.
- Widgets (TKL-1158): `ios/App/Widget/Sources/` holds "This Lord's Day" (`LordsDayWidget`, small/medium/large + Lock Screen
  rectangular/inline) and `CatechismWidget` (child picked by `SelectChildIntent`, else the active child). On medium and large, a sermon pill (`NextLordsDaySermonIntent`, TKL-1211) cycles the 5 newest kept sermons; the choice is the App Group's `LordsDayWidgetSermonChoice`, reset when a newer sermon is kept. Their timeline and
  links are pure DomainKit (`Widgets.swift`: `LordsDayWidgetTimeline`, `WidgetLink`). A tap opens
  `confessionalchristianity://widget/lords-day/card?note=<id>&card=<n>`, `.../lords-day/review?note=<id>`, `.../lords-day/capture`,
  `.../catechism/child?id=<id>` or `.../catechism/add-child`; check one with `xcrun simctl openurl "CC iPhone 17 Pro" <url>`
  (grant the camera first, `xcrun simctl privacy <dev> grant camera com.confessionalchristianity.app`, or its prompt covers the
  screen). Every widget face at widget size, paired with the approved TKL-1157 prototype (TKL-1159): `-WidgetGallery home0|home1|home2|lock`
  (small + medium, large Lord's Day, large catechism, Lock Screen) with `-WidgetGalleryLordsDay card|waiting|empty`,
  `-WidgetGalleryOutsideVerse YES` (the card is Psalm 71:19, outside the bundled ESV set, drawn from the entry's saved verse text, TKL-1184), `-WidgetGalleryCatechism full|empty`,
  `-WidgetGalleryCard N`, `-WidgetGallerySermon N` (the sermon pill "N+1 of 5" on medium and large, TKL-1211: 1 is the same Sunday's evening service, 2-4 earlier Sundays) and `-WidgetGalleryTinted YES`; the faces live in `ios/App/Sources/Widgets/`, compiled into both the app and the extension.
  Verse text (TKL-1184): the widget never fetches. The app saves a kept verse card's ESV text to the App Group's
  `VerseTexts.json` (DomainKit `StoredVerseTexts`) at keep time and when a card's live fetch fills one in; the widget
  timeline and the cover share read it, then the bundle, then show the citation. `-FreshLordsDayStore YES -SeedOutsideVerse YES`
  keeps last Sunday's sermon with a Psalm 71:19 card through that keep path (needs network once).
  Home Screen screenshots: `WidgetHomeScreenUITests` with `TEST_RUNNER_WIDGET_SHOTS=<dir>`
  `TEST_RUNNER_WIDGET_START_PAGE=N TEST_RUNNER_WIDGET_END_PAGE=M` (gallery pages 0-5, ~3 min each, so run two per call).
- Design: colours, type, shapes and shared components are Chapel, in `ios/App/Sources/DesignSystem.swift`; no hex in screens.
  Pair a screen with the approved home and navigation prototype (TKL-885):
  `ios/scripts/prototype-shots/render.sh today-full-dark out.png [simulator.png]` (states are listed in the script).

## Test (from the repo root)
| Suite | Command | Runtime |
|---|---|---|
| web unit | `npm test` (vitest, 663 tests, incl. `scripts/**/*.test.mjs`; 60 s timeouts for the loaded build Mac) | ~1 s |
| web build | `npm run build` (needs `.env.local`; ESLint enforced) | ~15 s |
| DomainKit | `cd ios/DomainKit && swift test` (759 tests: 530 Swift Testing + 229 XCTest) | ~15 s |
| iOS build | `cd ios/App && xcodegen generate && xcodebuild -scheme ConfessionalChristianity -destination 'platform=iOS Simulator,name=CC iPhone 17 Pro' -skipPackagePluginValidation build` (the flag: amplify-swift 2.64.0's smithy-swift build plugin, TKL-965) | 15+ min cold (AWS SDK), ~1 min warm |
| infra | `cd infra && npm ci && npm test` (vitest: CDK assertions and the sync resolvers, 55 tests) | ~6 s |
| iOS unit (app types) | `cd ios/App && xcodegen generate && xcode-run test -scheme ConfessionalChristianity -destination 'platform=iOS Simulator,name=CC iPhone 17 Pro' -skipPackagePluginValidation -only-testing:ConfessionalChristianityUnitTests` (hosted in the app; `AuthService`'s sign-in error copy for real Amplify errors, TKL-1252; the target depends only on the app: linking the Amplify packages into it too breaks the app's link) | ~1 min warm |
| iOS UI (loop events) | `cd ios/App && xcodegen generate && xcodebuild test -scheme ConfessionalChristianity -destination 'platform=iOS Simulator,name=CC iPhone 17 Pro' -derivedDataPath ../../build/dd -only-testing:ConfessionalChristianityUITests` (not a Verify check; sends real events) | ~3 min |

### Lord's Day loop analytics (TKL-947)
Three events go to PostHog (`https://us.i.posthog.com`, the project whose capture key is `NEXT_PUBLIC_POSTHOG_KEY` on the
old `confessional-christianity-node` Vercel project; the v2 project's copies are empty): `lords_day_sermon_kept`
(`card_count`), `lords_day_day_opened` (once per local day), `lords_day_card_shared` (`kind`). DomainKit's
`LoopAnalytics.captureRequest` is the only place a body is built; `LoopAnalyticsTests` asserts each body byte for byte.
The key (write-only, public by design) is `POSTHOG_KEY` in `ios/App/project.yml`. Every event has `env` = `debug` or
`release`; filter `properties.env = 'release'` for real use. The app logs each send's status (category `analytics`):
`xcrun simctl spawn "CC iPhone 17 Pro" log show --last 10m --predicate 'category == "analytics"'`. PostHog's capture
endpoint answers 200 even to an unknown key; `POST /flags/?v=2` with the key returns 401 when the key is wrong.
Changing what is sent means updating `PrivacyInfo.xcprivacy`, `/privacy` and the App Store privacy answers together
(`test/loopAnalyticsDisclosure.test.ts` checks the first two).

### Lord's Day cards eval (paid, never in `npm test`)
`POST /api/lords-day/cards` (src/lib/lordsDay/handler.ts has the contract) drafts cards from sermon-note photos with
Gemini. Each card is sent as the model closes it (TKL-1228: `cardStream.ts` scans the streamed JSON; cards can precede their page's `page` event). The same call also returns `sermon` (title, preacher, passage, church, serviceDate; each null unless the notes say it,
TKL-1061): a `sermon` stream event per page that names something, merged on `done`; the app fills only the note's empty fields. It also returns the sermon journal's data (TKL-1058, `src/lib/lordsDay/journal.ts`): `journal` per page (`topics`: Westminster Confession chapters 1-33, `fairCopy`: the notes set in type with `# `/`- `/`> ` lines, dropped unless at least 90% of its words are the notes' own) and `done.journal` (`topics` with chapter titles, `keyPoints` and `references` from the cards, `fairCopy` pages joined by a form-feed line); the eval scores both (`topics` truth on ten cases). Server env: `GEMINI_API_KEY`, optional `GEMINI_CARDS_MODEL` (default `gemini-3.8-flash`), optional `GEMINI_CARDS_THINKING` (default `low`, TKL-1227; `default` leaves it to the model), `COGNITO_USER_POOL_ID`,
`COGNITO_CLIENT_ID`. Golden set: `evals/lords-day-cards/` (12 real note photos, `truth.json`). Run from the repo root:
`set -a; source ~/dev/.secrets.env; set +a; npm run eval:cards` (prefix `GEMINI_CARDS_MODEL=<model>` to compare models, `GEMINI_CARDS_THINKING=default` to compare thinking levels,
`EVAL_CASES=sermon-02` for one case); ~1-2 cents per case (12 photos + 3 typed-note cases). Prints per-case PASS/FAIL, time to the first thought and first card, the `sermon` score for cases with `sermon` truth (the run fails if any field is made up) and a total, and writes
`evals/lords-day-cards/results/<model>.json`. A 402 from Gemini means the key's prepaid credits are spent (Maxwell tops up).

## Verify checks
A change lands only with these green: `npm test`, `npm run build`, `swift test` in `ios/DomainKit`, and the iOS build.
A change under `infra/` also needs `cd infra && npm test`.
A UI change also gets a simulator screenshot (iOS) or a browser screenshot (web).

## Land
Fast-forward to `origin/main` (no PRs): branch a worktree from `origin/main`, commit, `git push origin HEAD:main`.
Never commit in the main checkout: it often holds Maxwell's uncommitted work on another branch.

## Deploy
- **Web:** Vercel serves https://confessionalchristianity.com (`server: Vercel`). A push to `main` deploys to production by itself (Vercel git integration; confirmed 2026-11-30: production deploy `dpl_HoDFPBtuEZD2xMYNuMaXViCkcmSy` carries `githubCommitSha` eef3335, source `git`). Post-deploy: `/`, `/library`, `/search` return 200.
- **Maxwell's iPhone 17 Pro:** install **only when he asks** (never after every landing; routine builds reach him on TestFlight), and only with `npm run device-install -- --device 00008150-001035213A44C01C`.
  The dispatcher never installs on the phone (`dispatcher.syncBeforeBuild.repos` is null for this repo in
  `~/dev/factory/factory.config.json`, TKL-1013). Run it from a clean checkout of landed code. It runs `xcodegen generate`
  in `ios/App`, builds Release (`--configuration Debug` for the dev Cognito pool), installs, records each successful
  install with its configuration in the shared git directory, and puts back anything the build changed (with a warning
  that main's committed project lags `project.yml`). Add `--dry-run` to print the plan without building or installing.
- **Subscriptions (Plus):** `appstore/subscriptions.json` is the catalog; `npm run subscriptions -- --dry-run` compares it with
  App Store Connect ("No changes." when they match), and without `--dry-run` it writes the difference from a clean `origin/main`
  (never deletes; `--screenshots` also uploads review screenshots). A real write first takes the per-bundle lock
  `~/dev/factory/state/locks/com.confessionalchristianity.app.subscriptions.lock` (`scripts/ios/subscriptions-lock.py`,
  TKL-1215): a second writer from any worktree exits 1 naming the holder before contacting Apple; dry runs skip it. The code is `@studio/appstore`, vendored at
  `packages/studio-appstore` from studio-platform (TKL-1180): don't edit the copy (`scripts/ios/subscriptions.test.mjs` fails);
  change it in `studio-platform/packages/appstore` and re-vendor with its `npm run vendor -- <this repo>/packages/studio-appstore`.
- **iOS:** `npm run ios:release` (`scripts/ios/release.mjs`, TKL-814) from a worktree of `origin/main`. It reads every build
  ever uploaded from App Store Connect, sets `CURRENT_PROJECT_VERSION` in `ios/App/project.yml` to one above the highest (local
  or uploaded), runs `xcodegen generate`, `xcodebuild archive`, `-exportArchive -allowProvisioningUpdates` to a local `.ipa`,
  `xcrun altool --validate-app`, then `xcrun altool --upload-app`, then polls App Store Connect until the build is `VALID` (up to
  45 min) and prints `RESULT build=N marketing=M signing=S uploaded=yes state=VALID`. Add `--marketing-version 1.2` for a new App
  Store version. `--dry-run` does everything up to and including `altool --validate-app` (a real check against Apple with the
  key) but never uploads or changes a file (~8 min). Logs: `build/release/{archive,export-key,export,validate,upload}.log`.
  It never submits for review or releases. After a real run, commit and push the bumped `project.yml` and regenerated
  `project.pbxproj` (if anything fails before the upload it restores them; after an upload attempt it keeps the bump).
  **Authentication:** the App Store Connect API key (`ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_PATH` in `~/dev/.secrets.env`, same
  team as barbrabell; never printed) authenticates every call to Apple: reading builds, validate, upload and polling.
  **Signing (TKL-880):** the export tries the API key first (`signing=asc-key`). Today Apple refuses it ("not given access to
  cloud-managed distribution certificates") and there is no local `Apple Distribution` identity, so the script falls back to
  cloud signing through the Xcode account signed in on this Mac (`signing=xcode-account`). That fallback is the one remaining
  dependency on the account; it goes away once the key is allowed cloud-managed distribution certificates or this Mac holds an
  `Apple Distribution` identity, with no code change. Versions stay on manual release.
- **iOS build numbers so far** (App Store Connect, checked 2026-12-04): builds **1** and **2** were version `0.1.0` (Aug 2026, expired);
  build **3** is version `1.1` (uploaded 2026-11-20); builds 4-8 are `1.1` too (8 uploaded 2026-11-30 from eef3335; 7 was uploaded 2026-11-28 without a bump commit, so check App Store Connect, not `project.yml`; builds 9-21 were uploaded without bump commits too, builds **22-24** are `1.1` too, and build **25** is `1.1`, uploaded 2026-12-04 from 80376fa with its bump committed as cb1c0d7; 25 is the newest, `VALID` and in internal testing). The `0.1.0` train is closed (a `0.1.0` build was approved), so uploads need a
  `MARKETING_VERSION` above it. The App Store *version record* is `1.0` READY_FOR_SALE and points at build 2, so don't infer the next
  build number from the store version. Next build number is one above the highest ever uploaded, expired or not; query
  `/v1/builds?filter[app]=6797692942` (app id) rather than the builds list on the app, which hides expired builds.
- Internal TestFlight group: **"updates"** (`isInternalGroup: true`, `hasAccessToAllBuilds: true`, so new builds reach it once processed). A tester stays `NOT_INVITED` and gets no email while no build is valid; once one is, send the invite with `POST /v1/betaTesterInvitations`.
- Content changes (`content/`) reach the app only through `npm run ios:sync-content` and a new build (TKL-683 would decouple that).

## Accounts (`infra/`)
Sign-in is the studio pool's (`StudioIdentity-{stage}` in `~/dev/studio-platform`, `confessional` client): email code
(`USER_AUTH` + `EMAIL_OTP`; sign-in codes 8 digits, sign-up codes 6), Apple and Google. Since TKL-965 this repo has no
user pool of its own. CDK app in `infra/`, account `397614038040`, profile `aicoach-dev`, us-east-1. Four stacks:
`ConfessionalChristianityMail-{dev,prod}` (the SES sending domain, used by the studio pool) and `ConfessionalChristianity-{dev,prod}`
(account sync only). Stage from `-c stage=…` (default dev). Nothing is created in the console. Details: `infra/README.md`.
- From `infra/` on a worktree of `origin/main`: `npm test`, then `npx cdk diff --all --profile aicoach-dev -c stage=prod`,
  read it, then `npx cdk deploy --all --profile aicoach-dev -c stage=prod` (dev: drop `-c stage=prod`).
- **Stop** if the diff replaces or removes the sync table or the prod SES identity (both `RETAIN`).
- The old `ConfessionalChristianity-prod` pool (`us-east-1_ZB4P9A9o2`, 0 users, `RETAIN` + deletion protection) is still in the
  prod stack until its next deploy, which **orphans** it (CloudFormation keeps it, out of the stack); deleting it is Maxwell's.
  The dev pool was destroyed on 2026-12-04 (TKL-965).
- After a deploy: `AWS_PROFILE=aicoach-dev npm run outputs [dev|prod]` rewrites `ios/App/Resources/amplify_outputs.{stage}.json`
  and `studio_auth.{stage}.json` (commit them). The IDs aren't secrets.
- Dev: studio pool `Studio-dev` (`us-east-1_7As1IQnUY`, `confessional` client `7j0hcan1l99f805snqr73eci21`), mail from `cc-dev-mail.barbrabell.com`. Codes sent to
  `otp-test@cc-dev-mail.barbrabell.com` land in S3: `AWS_PROFILE=aicoach-dev infra/scripts/inbox-code.sh <since-epoch>` prints
  the newest. Never send codes to made-up outside addresses (bounces hurt the sender). SES has production access (checked 2026-12-03).
- Prod: runs on the studio pool `Studio-prod` (`us-east-1_80qmmpRpD`, `confessional` client `138ua04t4vtitttt5uaq72iji2`, managed in `~/dev/studio-platform`, TKL-1039/TKL-1040/TKL-1041). Sends as `Confessional Christianity <no-reply@confessionalchristianity.com>` through the existing verified SES identity from `ConfessionalChristianityMail-prod` (DNS on Vercel). Regenerate `ios/App/Resources/amplify_outputs.prod.json` via `AWS_PROFILE=aicoach-dev npm run outputs prod` in `infra/` (combines `StudioIdentity-prod` auth with `ConfessionalChristianity-prod`'s `AccountSyncUrl`, TKL-1071).
- **Website (`/account`, TKL-1043):** signs in against the same studio `confessional` client (prod: pool `us-east-1_80qmmpRpD`, client `138ua04t4vtitttt5uaq72iji2`; studio dev: pool `us-east-1_7As1IQnUY`, client `7j0hcan1l99f805snqr73eci21`) via a small zero-dependency Cognito JSON-RPC fetch client (`src/lib/account/`). Public env vars: `NEXT_PUBLIC_COGNITO_USER_POOL_ID` and `NEXT_PUBLIC_COGNITO_CLIENT_ID` (unset → "Accounts are coming soon."). Server-side token verification (`/api/lords-day/cards`, `/api/account/me`) uses `@studio/auth` (`packages/studio-auth/`, vendored from `studio-platform/packages/auth`), reading `STUDIO_USER_POOL_ID` / `STUDIO_CLIENT_ID` with fallback to `COGNITO_USER_POOL_ID` / `COGNITO_CLIENT_ID`.
- **Canonical email (TKL-1239):** one Gmail mailbox is one account. Both sign-in forms send the studio pool's canonical address (Gmail: no dots, nothing after `+`, at `gmail.com`; other domains only trimmed and lowercased): web `normalizeEmail` via `@studio/auth/email` (vendored), iOS `EmailAddress.normalized` (a Swift copy of studio-platform's `StudioEmail.canonical`). Both are tested against `test/fixtures/canonical-email.json`, copied from studio-platform `testdata/canonical-email.json`. The pool refuses any other Gmail form at sign-up ("Sign in with <canonical> …").
- Account sync uses DynamoDB behind Cognito-authorized AppSync (TKL-891, TKL-1071), authorizing tokens from the studio pool's `confessional` client. Account deletion invokes `ConfessionalChristianity-sync-delete-{stage}` from `StudioIdentity-{stage}`'s `DeleteAccount` Lambda (`infra/SYNC.md`).
- **The app (TKL-965):** signs in through studio-platform's StudioKit (`StudioAuth`), vendored at `ios/StudioKit` with a
  `VENDORED.json` hash manifest (`scripts/ios/studiokit-vendor.test.mjs` fails on a hand edit; re-vendor with
  `node scripts/ios/studiokit-vendor.mjs [~/dev/studio-platform]`). amplify-swift `exactVersion: 2.64.0` (StudioKit's pin).
  `AuthService` drives `AmplifyBackend`: email code (sign-up first, 6-digit; existing accounts 8-digit), native Sign in
  with Apple (custom auth through the studio's appleStart, which keeps Apple's refresh token so deletion can revoke it),
  Google on the hosted page (`confessional://auth`; a private browser session, so signing out opens no browser sheet, TKL-1258), and Settings → Delete Account (the studio deletion endpoint, then
  local sign-out and clear). Debug bundles `amplify_outputs.dev.json` + `studio_auth.dev.json` (`Studio-dev`), Release the
  `.prod` pair (`Studio-prod`); `cd infra && AWS_PROFILE=aicoach-dev npm run outputs <dev|prod>` writes both. Without a
  valid amplify file the app is a guest, Settings has no Account section, and `device-install` refuses. Deletion screenshots
  without taps: `-OpenSheet settings -OpenDeleteAccount YES` (signed in) opens the confirmation; add
  `-DeleteAccountAutoConfirm YES` to delete, with `-DeleteAccountStub fail|unauthorized` to force an error instead.
  An Apple account (its address ends `@apple-signin.invalid`) confirms with a fresh Sign in with Apple before deleting,
  and its authorization code goes with the request so the studio endpoint revokes Apple's tokens before deleting
  anything (409 `apple_reauth_required` / 502 `apple_revoke_failed`: nothing deleted, Retry asks Apple again).
  `-DeleteAccountAppleStub confirm|cancel` treats the account as Apple's and stubs that sheet;
  `-DeleteAccountStub appleRevokeFailed` forces the revocation error. Apple's first-time name is kept on the phone
  (DomainKit `PendingAppleName`) until the `name` attribute saves, and retried on the next launch.
  Sign in with Apple logs `apple sign-in confirmed in N ms` (category `auth`, Apple's sheet closing to the confirmed state, TKL-1257); its confirmation reads only the local session.
  Apple and Google can't be finished headless (no Apple ID or Google account on the simulator). A cold iOS
  build compiles the AWS SDK and takes well over 10 minutes.

## Hot reload (checking a UI change without rebuilding)
A SwiftUI edit is checked in about a second, on the screen the app is already on, instead of a rebuild. Use it for
every UI iteration; rebuild only for the edits listed below and for the final check before landing (TKL-1269).

```
cd <this worktree>
node ~/dev/factory/bin/hotreload.js start -- -StartTab lordsDay -SkipNotificationOffer YES   # one build, launches on "CC HotReload iPhone 17 Pro"
# edit a view, then:
node ~/dev/factory/bin/hotreload.js wait ios/App/Sources/LordsDay/LordsDayLandingView.swift   # exit 0 reloaded, 1 did not compile, 2 nothing happened
node ~/dev/factory/bin/hotreload.js shot build/screens/x.png   # screenshot the running app
node ~/dev/factory/bin/hotreload.js status    # what is running, and the last events
node ~/dev/factory/bin/hotreload.js stop
```
- Launch arguments (the DEBUG fixtures in Setup: `-StartTab`, `-LordsDayReviewFixture`, `-SeedChildren`, …) go after
  `--`; always pass `-SkipNotificationOffer YES`. A fixture is set up at launch, so an edit to the fixture itself is a
  rebuild (`start` again), not a reload; edits to the screen it shows reload with the fixture's state intact.
- Its own simulator, "CC HotReload iPhone 17 Pro" (iOS 26.5), so a session never collides with the UI tests on
  "CC iPhone 17 Pro". Its own DerivedData too: the first `start` compiles the AWS SDK cold (15+ min); later ones are
  incremental. The config is `~/dev/factory/factory.config.json` → `hotReload.repos["~/dev/confessional-christianity-v2"]`.
- `start` writes `ios/App/Sources/HotReloadWarmup.swift` (gitignored; the engine drops the first save of a run, which
  is spent on it). Only the worktree that launched the app is watched.

**A view redraws only if its body reads the reload count.** A screen ends its body with `.hotReload()`
(`ios/App/Sources/HotReload.swift`, a copy of `~/dev/factory/templates/hotreload/app/`; nothing in release):
`RootView`, `TodayView`, `CatechismTabView`, `LordsDayTabView`, `LordsDayLandingView`, `LordsDayReelView` and
`ReviewView` have it (`scripts/ios/hot-reload.test.mjs` checks). Add it to a screen you are iterating on if it is
missing: without it the code reloads but the old view keeps drawing.

**What reloads, and what does not.** If you changed what code *does* and it runs again, it reloads; if you changed
what something *is*, rebuild.
- *Instantly*: layout, spacing, colours, fonts, copy, show/hide logic, anything in a `body`.
- *Next time it runs*: method bodies, computed properties, formatting, sorting, tap handlers.
- *On revisit*: `init`, `onAppear`/`.task` and setup code, closures stored during setup, `lazy` values.
- *Rebuild*: a stored property, an enum case, a function signature, generics, launch-time code (fixtures included),
  assets and fonts, `project.yml`, DomainKit's `Package.swift`, macros, and the verification that goes in the handoff
  (the Verify checks' iOS build). `wait` warns on a size change: the reload landed but the state is stale, so rebuild.

The engine (InjectionLite, pinned in the factory) is never linked into the app: `start` inserts it at launch with
`DYLD_INSERT_LIBRARIES`, simulator only, so `project.yml` has no dependency on it and no TestFlight or App Store build
can carry it.

## Gotchas
- The cut prayer list's people table must not come back (TKL-869): `npm run check:removed-refs` (`scripts/checks/removed-refs.mjs`,
  also run by `npm test`) lists every tracked reference to it except the allowed files (the check itself, plus the old migration pair
  and removal test, gone since TKL-904) and exits 1 if there is one. Use it instead of a bare `rg -i` for the table name.
- The Algolia Admin key is for `scripts/` only; the browser gets the search-only key.
