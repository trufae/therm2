# Developing Therm2

Requires macOS 13 or newer and Swift 6.2 or newer (Xcode 26+).

```sh
make          # optimized, ad-hoc signed build/Therm2.app
make run
make test
make dmg      # universal release app + DMG and SHA-256 checksum in build/
make install  # Copy Therm2.app into /Applications
```

Without Xcode (Command Line Tools only), `make`, `make run`, and `make install` detect the
missing `actool`, say so, and pack the committed `Resources/Assets.xcassets` PNGs with
`iconutil`, so the icon has no Liquid Glass variant. `make noxcode` or `THERM2_NO_XCODE=1`
forces that build, and `THERM2_NO_XCODE=0` requires Xcode; `make dmg` requires it unless
`THERM2_NO_XCODE=1` is set. The Command Line Tools must still provide Swift 6.2 and
the macOS 26 SDK or newer: the `#available` checks only guard at run time, so
`NSGlassEffectView` does not compile against an older SDK.

Use `make debug` for a debug app bundle, then attach Xcode or LLDB to the running app.
The first build downloads dependencies; `Package.resolved` pins the resolution.

## Dependency patches

Therm2 pins SwiftTerm at `8350003206be3cb48506ded21ca0d6af8dacf97d`.
`make`, `make debug`, and `make test` apply the dependency patches after resolution.
`make prepare` applies them without building. Preparation accepts a clean checkout or
one with earlier patches applied, and stops if the SwiftTerm revision or patch state is
unexpected. A direct `swift build` requires a prepared checkout.

When updating the pin, compare each patch with the linked SwiftTerm PR. Remove a
patch once the pinned revision includes its behavior and the Therm2 tests pass.

| Patch | Upstream coverage and local behavior |
| --- | --- |
| [Horizontal scrolling](../patches/swiftterm-horizontal-scroll.patch) | [#813](https://github.com/migueldeicaza/SwiftTerm/pull/813) shares the report budget across both axes of a diagonal gesture. |
| [Foreground brightness](../patches/swiftterm-foreground-brightness.patch) | [#812](https://github.com/migueldeicaza/SwiftTerm/pull/812) dims text and explicit underline colors while preserving minimum contrast. |
| [Unlimited history](../patches/swiftterm-unlimited-scrollback.patch) | [#934](https://github.com/migueldeicaza/SwiftTerm/pull/934) grows history on demand and shrinks the ring when history is cleared. |
| [Row release](../patches/swiftterm-release-trimmed-history.patch) | [#933](https://github.com/migueldeicaza/SwiftTerm/pull/933) releases trimmed rows and updates image counts even when ring capacity stays fixed. |
| [Numeric links](../patches/swiftterm-link-compatibility.patch) | Therm2 treats targets such as `vscode:123` as URLs even if a matching file exists. `TerminalPane.pointerShowsHand` handles OSC 22 cursor precedence separately. |
| [Page keys](../patches/swiftterm-page-keys.patch) | Therm2 sends Page Up and Page Down to the program. Shift with those keys scrolls locally in legacy mode. |
| [Keyboard routing](../patches/swiftterm-keyboard-routing.patch) | The router identifies Escape, Return, Tab and Backspace by key code and retains press identity for Kitty releases. [#918](https://github.com/migueldeicaza/SwiftTerm/pull/918) covers Shift-Tab and [#935](https://github.com/migueldeicaza/SwiftTerm/pull/935) covers Escape event encoding. Neither covers the full router patch. |

Limited mode keeps 0–1,000,000 lines above the visible screen. The default is
1,000. Changes apply to existing panes, and reducing the limit discards the
oldest excess lines.

Local links, including OSC 8 targets, resolve against the pane's current shell directory,
independently of the new-session directory preference. Existing absolute paths take
precedence; a missing `/patches/example.patch` also tries `patches/example.patch` under
that directory. Tilde paths and line/column suffixes are supported. Resolved files still
pass through SwiftTerm's checks before opening; URLs with schemes keep their usual behavior.
Activatable links show a pointing hand; modifier-gated links use it while Command is held.
SwiftTerm's Command-hover preview shows the resolved OSC 8 target and marks blocked links.
Deferred `openDefault()` calls use the pane directory at the time they run.

## Metal renderer

Metal is the default renderer. SwiftTerm's Metal renderer uses GPU
surfaces and a glyph atlas per pane, and can use less memory during frequent
full-screen redraws. Toggle **Use Metal rendering** in Preferences to switch
renderers while sessions are running. The choice is saved for future launches.

To start a new instance in Metal mode regardless of the saved preference, launch with `THERM2_METAL=1`:

```sh
THERM2_METAL=1 build/Therm2.app/Contents/MacOS/Therm2
```

The launch flag does not save a preference. Metal falls back to Core Graphics
if initialization fails.

## Microphone

Programs running in Therm2 can request microphone access. Allow Therm2 when macOS
prompts. You can change this in System Settings → Privacy & Security → Microphone.
After installing a build with microphone support, quit and reopen Therm2 before
retrying. If a previous denial prevents a new prompt, run:

```sh
tccutil reset Microphone com.pancake.therm2
```

## Releases

```sh
./version.sh         # print the app version from Resources/Info.plist
./version.sh 0.2.0   # set X.Y.Z and increment CFBundleVersion
make dmg             # build/Therm2-0.2.0-universal.dmg and .dmg.sha256
```

Setting the current version again leaves the build number unchanged. Commit the
version change, then push a tag matching the numeric version printed by
`./version.sh` exactly. CI tests the app and builds a universal DMG containing
an ad-hoc-signed app. When Developer ID signing and notarization succeed, CI
publishes the signed, stapled DMG with its checksum. If Apple credentials are
missing or the signing job fails, CI publishes the original DMG and its checksum.

Branch and pull request builds use `make dmg` to produce an ad-hoc-signed app
in a DMG. Successful `main` builds update the continuous prerelease. CI keeps
DMGs and checksums as Actions artifacts for 30 days. Publishing uses the built-in
`GITHUB_TOKEN`.

### Configure release signing

In the Therm2 repository, go to **Settings → Environments → release** and
restrict deployments to tags matching `[0-9]*`. Add these environment secrets.
The names and formats are the same as in Parla and iaito.

| Secret | Value |
| --- | --- |
| `APPLE_DEVELOPER_CERTIFICATE_P12_BASE64` | Base64-encoded Developer ID Application certificate and private key exported together as a `.p12` |
| `APPLE_DEVELOPER_CERTIFICATE_PASSWORD` | Password set when exporting the `.p12` |
| `APPLE_DEVELOPER_ID` | Apple Account email for notarization |
| `APPLE_TEAM_ID` | Apple Developer Team ID for the certificate and notary account |
| `APPLE_APP_SPECIFIC_PASSWORD` | App-specific password for that Apple Account |

You can reuse the existing Developer ID Application export for the same team.
On macOS, `base64 -i /path/to/DeveloperID.p12 | pbcopy` copies the value for the
first secret. If necessary, generate an app-specific password in your Apple Account.
[Apple's app-specific password instructions](https://support.apple.com/en-us/102654)

## Icon artwork

The vector source is [`Resources/AppIcon.icon/Assets/prompt.svg`](../Resources/AppIcon.icon/Assets/prompt.svg).
The Icon Composer document's `icon.json` supplies the background and styling.

```sh
make icons
# Or use another SVG and output directory:
./scripts/generate-icons.sh path/to/prompt.svg build/custom-icons
```

The script creates the Icon Composer document, a full-size `AppIcon.icns`,
`Assets.car`, an `.iconset`, and all ten macOS PNG entries (16–1024 pixels, including
Retina sizes) in `Assets.xcassets/AppIcon.appiconset`. Output defaults to `build/icons`.
`make` and `make run` reuse these exports until an SVG or styling edit; each build
replaces only the app bundle so macOS notices the new icon. `make clean` is not needed.

## Drag and drop

File drops insert shell-quoted paths with a trailing space and honor bracketed paste.
Screenshot thumbnails and other promised files, as well as raw bitmap images, are
saved in private `Therm2-Drop-*` directories under the macOS temporary directory.
These files remain available after the pane closes, until macOS cleans temporary files.

## Tests

`make test` checks nested split insertion/collapse, view release, focus cycling, minimum
sizes, divider limits, title sanitation, and local directory handling. It also feeds real
AppKit wheel events through SwiftTerm and checks horizontal/vertical mouse reports,
cursor-key fallback, fractional travel, gesture boundaries, modifiers, and scrollback.
Mouse focus, text-field focus preservation, and accumulated pinch zoom are covered too.
Renderer checks cover whole-pane dimming for opaque windows and text dimming with optional
default background dimming for glassy windows, as well as restoring colors when focus changes. Cursor-color checks feed OSC 12 and OSC 112
through the parser and verify rendered colors and restoration without real-time animation.
Preferences persistence and bundled font registration are covered. A real PTY test checks directory inheritance without
OSC 7, matching kernel window size, and SIGWINCH delivery when a pane is split.
Link tests cover relative and leading-slash paths, absolute-path precedence, pane-local
resolution, shell directory changes, deferred link requests, source-location suffixes,
and preservation of file and URL validation. Rendering checks also exercise bold white
and explicit underline colors with dimming in both shaped and plain text paths.
Rendering throughput and resident memory still need profiling on representative
workloads and displays.
