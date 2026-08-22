# SomaBar

SomaFM, right where your music controls belong.

SomaBar is a native macOS menu bar player for [SomaFM](https://somafm.com). Open the station list, pick a channel, and get back to what you were doing. The current artist and song can stay visible in the menu bar, with each part of the display available to turn on or off.

Every SomaFM channel is here, organized by genre with search, favorites, and recently played stations. Playback uses the best stream available for your chosen quality and recovers from server trouble, network changes, and sleep without making you babysit it. Global shortcuts, media keys, AirPlay output selection, notifications, and a sleep timer keep the usual controls close at hand.

SomaBar keeps a private listening history on your Mac, including daily and all-time totals and local likes and dislikes. It can export a stats.fm-compatible history file and scrobble to Last.fm, which also makes recent listens available to services such as Airbuds.

The app is written in Swift and uses native macOS frameworks. There is no Electron shell and no web player tucked inside it.

## Download

Download the latest signed and notarized build from the [SomaBar releases page](https://github.com/drmikexo2/SomaBar-macOS/releases/latest). SomaBar requires macOS 14 or newer.

Unzip the download, move SomaBar to Applications, and open it. The app lives in the menu bar rather than the Dock.

## Support SomaFM

SomaFM is commercial-free and entirely listener-supported. If SomaBar becomes part of your day, please [support SomaFM directly](https://somafm.com/support/).

SomaBar is an independent client and is not affiliated with or endorsed by SomaFM.

## Privacy and network use

SomaBar does not require an account. Favorites, ratings, settings, and listening history stay on your Mac. Last.fm is contacted only when you configure scrobbling.

SomaFM no longer offers a public third-party API. SomaBar uses its openly reachable channel listing, published playlists, and song feeds as a polite guest. Requests carry an identifying user agent, channel data is refreshed conservatively, and playback always starts from SomaFM's official playlist URLs.

## Build from source

Building requires macOS 14 or newer and Xcode 15 or newer.

```sh
cp SomaBar/Services/Secrets.swift.example SomaBar/Services/Secrets.swift
xcodebuild -project SomaBar.xcodeproj -scheme SomaBar -destination 'platform=macOS' build
```

Last.fm credentials are optional. With empty credentials the app builds and runs normally, while Settings explains that scrobbling needs a key.

Run the test suite with:

```sh
xcodebuild -project SomaBar.xcodeproj -scheme SomaBar -destination 'platform=macOS' test
```

Release maintainers should follow [RELEASING.md](RELEASING.md).
