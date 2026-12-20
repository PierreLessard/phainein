# Phainein

A personal WebKit browser for iPhone, designed first for iPhone Duo. The page is the
whole screen; chrome appears only when you ask for it.

## Layout

```
App/                      iOS app (UIKit browser surface, SwiftUI for sheets)
  Browser/                BrowserViewController (+WebKit delegates, +Menus), fold-aware root view
  Browser/Chrome/         SummonHandle (outer), ControlStrip (inner), AddressBar, Glass
  Model/                  AppEnvironment, TabManager, WebViewFactory, ConfigStore, AppFiles
  Services/               ContentBlocker, UserContentLoader, Perf (signposts)
PhaineinCore/             Swift package, Foundation only: tested on macOS and Linux
  Omnibox/                address-field input → URL or search
  Blocking/               Adblock syntax → WebKit content-rule JSON (sections, chunking)
  Config/                 config.json5 model, parse and render
  Session/                tab snapshot + crash-safe store
  UserContent/            user script/style headers, match patterns, URL guards
  Sources/phainein-rules  CLI: compile a filter list on a desktop and print stats
Support/                  Info.plist, xcconfig, TestFlight export options
design/mockups.html       design direction
```

No third-party dependencies.

## How the pieces fit

- **One scene, one full-bleed `WKWebView` per tab.** Folding the Duo keeps the scene and only
  changes size class, so the tab, scroll position and a half-typed address survive without
  extra code. Session restore (`interactionState`, written atomically, private tabs never
  written) covers the app being killed.
- **Layout by size class.** On the compact outer display there is one glass handle in the
  thumb corner: tap opens the address field, long press opens the menu, a sideways swipe
  changes tab and a swipe up opens the tab list. On the regular inner display there is a
  44-pt vertical strip on the edge you choose, which slides away on scroll. When the device
  is partially folded, the address field moves off the crease (`UIView.reservedRegions`,
  iOS 27.1).
- **Blocking.** The app downloads EasyList and EasyPrivacy weekly (ETag-aware). PhaineinCore
  converts them off the main thread, `WKContentRuleListStore` compiles the result to
  bytecode, and later launches only *look up* the compiled lists. Per-site off/on attaches
  or detaches the lists on that tab's content controller before the main-frame load, so it
  never needs a recompile.
- **Editable files.** These live in Files › On My iPhone › Phainein: `config.json5`,
  `scripts/*.js` and `styles/*.css`. They are re-read whenever you return to the app, so a
  change needs no rebuild.

## Measured so far

On the devbox (x86-64, release build), `phainein-rules`:

| list        | filters | WebKit rules | skipped | convert |
|-------------|--------:|-------------:|--------:|--------:|
| EasyList    | 83,192  | 64,223 (1 list) | 592 | 1.2 s |
| EasyPrivacy | 57,118  | 57,024 (1 list) | 91  | 0.8 s |

Both lists fit under WebKit's 150,000-rules-per-list cap. CI compiles them with real WebKit
and prints WebKit's compile time. On the phone, check launch → first commit, tab switch and
rule compile in Instruments (Points of Interest) or with
`log stream --predicate 'subsystem == "dev.phainein"'`.

## Running it

- **Core tests:** `swift test --package-path PhaineinCore` (macOS or Linux).
- **On the phone, free, no computer:** every green push to `main` publishes an unsigned
  [`Phainein.ipa`](https://github.com/PierreLessard/phainein/releases/download/latest/Phainein.ipa) to the rolling `latest` release.
  Install [SideInstaller](https://github.com/FrizzleM/SideInstaller) from its official source
  (iOS 27+, on-device). Then open [this link](https://sideinstaller.net/open.html?url=https%3A%2F%2Fgithub.com%2FPierreLessard%2Fphainein%2Freleases%2Fdownload%2Flatest%2FPhainein.ipa) on the phone. SideInstaller signs the app
  with your free Apple ID and installs it. A free signature lasts 7 days, so refresh it in
  SideInstaller or schedule its **Refresh All Apps** Shortcuts action daily. Open the same link
  to update. A free Apple ID allows 3 sideloaded apps at once.
- **From a Mac:** open `Phainein.xcodeproj` in Xcode 27.1+. Create
  `Support/Signing.local.xcconfig` with `DEVELOPMENT_TEAM = …` and
  `PRODUCT_BUNDLE_IDENTIFIER = …`, then Run.
- **TestFlight (paid account):** CI builds every push on GitHub's `xcode-27` runner. Running the
  workflow manually with "testflight" checked archives the app and uploads it to TestFlight
  (internal testing, no App Review). It needs these repo secrets:
  - `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8_BASE64`: an App Store Connect API key with
    the Admin role, so it can create cloud signing certificates
  - `TEAM_ID`, `BUNDLE_ID`

  It also needs an app record for that bundle ID in App Store Connect.

## Roadmap

1. **Walking skeleton** (this): full-screen web view, summonable address field, blocking,
   per-site toggle, tabs and private tabs, session restore, downloads, uploads, popups,
   auth, JS dialogs, find, share, editable config and scripts.
2. Real tab switcher (gesture-driven card grid), address-field suggestions from history
   and bookmarks, minimal history and bookmarks.
3. Polish pass on the device: gesture feel, haptics, fold transitions, memory budget for
   background tabs, launch-time budget.
