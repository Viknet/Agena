# Agena

A lightweight, native browser for the [Gemini protocol](https://geminiprotocol.net/docs/) and Gopher on macOS, iOS and iPadOS. It is written in SwiftUI, uses no web views and has no third-party dependencies.

## Features

- Tabs that adapt to the width: a strip on Mac and iPad, a grid on iPhone. Drag tabs to change their order. Several windows on Mac and iPad, each with its own tabs: drag a tab onto another window, or out of the strip on a Mac. The address field can be dragged as well, and the tab bar can stay visible for a single tab. Hold New Tab for closed tabs. Open windows and tabs are restored at launch. Swipe from the screen edges, or with two fingers on a Mac trackpad, for Back and Forward. On an iPhone, swiping the address bar sideways switches tabs. Recent and neighbouring tabs stay laid out, so switching to them is immediate. On a Mac, a middle click opens a link in a background tab or closes a tab.
- Back, Forward, and Up to the enclosing folder.
- Page styles: themes, fonts, colors for light and dark, alignment, justified text and several link styles. Zoom by pinching or with ⌘+ and ⌘−.
- Handoff: continue reading a page on another of your devices, at the same position.
- Bookmarks that sync through iCloud, searchable history and address suggestions.
- Gopher menus, texts, searches and files. An open lock marks these pages, because Gopher isn't encrypted.
- Input prompts, redirects, images, and downloads with Save and Share.
- An icon before the address shows how the site is protected, and opens details about the server's certificate and your own.
- Trust on first use: Agena remembers each server's certificate and stops before sending anything if it changes.
- Client certificates for sites with accounts: create, choose, import and export them. Each one is sent only to the places you pick, and iCloud Keychain syncs them in builds signed with an Apple developer account.
- Answers to private prompts are never written to disk.

## Building

Requires Xcode 27.1 or later, and runs on macOS 26, iOS 26 and iPadOS 26 or later. Open `Agena.xcodeproj` and run the `Agena` scheme. Release builds for the Mac are universal: they run natively on Apple silicon and Intel. Debug builds contain only the architecture of your own Mac.

```sh
swift test --package-path Packages/AgenaCore     # protocol, gemtext, trust, storage
swift test --package-path Packages/AgenaCore -c release -Xswiftc -enable-testing   # the same, optimized
xcodebuild -scheme Agena -destination platform=macOS -only-testing:AgenaTests test
xcodebuild -scheme AgenaUITests -destination 'platform=iOS Simulator,name=iPhone Duo' test
```

### Signing and iCloud

The Mac app builds and runs without a developer account or any changes. iCloud is off then: bookmarks stay on the Mac, and certificates in its own keychain. To run on an iPhone or iPad, choose your own team and bundle identifier in Xcode.

Syncing needs a paid Apple developer account and a bundle identifier of your own with the iCloud capability. Put your settings in `Config/Local.xcconfig`, which Git ignores:

```
DEVELOPMENT_TEAM = YOURTEAMID
CODE_SIGN_IDENTITY[sdk=macosx*] = Apple Development
AGENA_USES_ICLOUD = YES
AGENA_MAC_ENTITLEMENTS = Config/Agena.entitlements
AGENA_IOS_ENTITLEMENTS = Config/Agena-iOS.entitlements
```

## Layout

| Path | Contents |
| --- | --- |
| `Packages/AgenaCore` | Protocol client, gemtext parser, certificate trust, client certificates, storage and sync. No UI. |
| `Agena/App` | `AppModel` (what all windows share, and the list of windows), menus |
| `Agena/Browser` | `BrowserModel` (one window) and `Tab`, toolbar, address field, tab containers |
| `Agena/Page` | Views for each kind of page |
| `Agena/Library` | Bookmarks, history and client certificates |
| `Agena/Platform` | Platform differences, and everything specific to the iPhone Duo fold |

To add another tab layout, such as a vertical sidebar, add a case to `TabPresentation` and a container view that uses `TabItemView`.

## Limitations

- Servers with Ed25519 or ML-DSA certificates can't be opened, because Apple's TLS doesn't support them.
- Text is selectable within a block. Use View Source to select across a whole page.

## Privacy

Agena collects no data. See [PRIVACY.md](PRIVACY.md).

## Credits

The *Lagrange* theme follows the look of [Lagrange](https://gmi.skyjake.fi/lagrange/), a Gemini browser by Jaakko Keränen. It shares no code with it.

## License

[MIT](LICENSE)
