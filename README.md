# SomaBar

SomaBar lives in the menu bar: pick any of SomaFM's ~46 channels, see what's playing at a glance, and control playback without switching apps. Built entirely in Swift — no Electron, no web views. It is a sister project of [DIBar](https://github.com/drmikexo2/DIBar-macOS) (a DI.FM menu bar player).

SomaBar is a small, native player built to use very little memory and CPU. Your music stays one click away without another browser tab or a full-size player taking over your desktop.

## Features

- **All SomaFM channels** with genre browsing, instant search, live listener counts, favorites, and a recently played list
- **Now playing in the menu bar** — artist and song rendered right in the status item, with a play-state glyph and controls for showing or hiding each component
- **Four stream qualities** — MP3 highest (up to 320k), AAC 128k, AAC+ 64k, AAC+ 32k
- **Self-healing playback** — automatic failover across SomaFM's redundant stream servers, reconnect with backoff, and recovery after sleep or network loss
- **Global hotkeys** (⌃⌥⌘ P / ← / →) and media-key support with macOS Now Playing integration
- **Track-change and channel-switch notifications** with channel artwork
- **Listening history** — private local SQLite history with daily and all-time totals, liked and disliked songs, and a stats.fm-compatible `endsong.json` export
- **Last.fm scrobbling** that also feeds Airbuds, with an offline queue for interrupted connections
- **Local song ratings** — thumbs up and down kept on your Mac, with no SomaFM account required
- **Sleep timer**, output-device picker with AirPlay, launch at login, and Sparkle automatic updates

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
