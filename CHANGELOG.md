# Changelog

## 1.5

### Menu bar appearance

The menu bar label is now edited directly in Settings. Drag Station, Site, Artist, and Song title to arrange the two-line layout, click any value to show or hide it, and right-click to restore the default order. The simulation uses live values and matches the rendered label, while the playback indicator and SomaBar logo remain fixed.

The SomaBar icon now matches neighboring menu bar items more closely, with spacing measured from the visible glyph. Site labels can be included alongside station metadata.

### Settings and system integration

Notification settings now report the real macOS permission state and provide a direct link to System Settings when notifications are disabled. Related notification controls and keyboard shortcut help have clearer spacing.

Custom sleep timers accept fractional minutes and retain their saved value.

## 1.0.1

### Station browsing

Search now shows a clear empty state when no stations match, with a one-click way to return to the full catalog.

### Station controls

Favorite stars are brighter and easier to distinguish in light mode. Station descriptions remain available over the station details, while the playback and favorite control areas stay tooltip-free so they are easier to use.

## 1.0

### SomaFM in the menu bar

SomaBar 1.0 puts the complete SomaFM catalog in a fast native station picker with search, favorites, recently played stations, and live listener counts. The menu bar can show playback state, station, artist, and song in whatever combination fits your workspace.

### Listening that keeps up

Playback selects the best available stream for each quality setting and recovers from server failures, network changes, and system sleep. Global shortcuts, media keys, AirPlay output selection, notifications, launch at login, and a sleep timer make the app comfortable to leave running all day.

### Your listening history

Local history tracks daily and all-time listening, likes, and dislikes without requiring an account. SomaBar can export a stats.fm-compatible history file and scrobble to Last.fm with an offline queue.

### A SomaFM-inspired identity

The new app and menu bar icons use a crisp lowercase OCR-A mark in SomaFM red. Station rows and tooltips now surface cleaner metadata, exact listener counts, and descriptions that size correctly.

## 0.1.0

Initial release of SomaBar, a SomaFM menu bar player for macOS.

- All SomaFM stations with search, local favorites, and recently played
- Now playing in the menu bar with ICY stream titles and album enrichment
- Four stream qualities (MP3 highest, AAC 128k, AAC+ 64k, AAC+ 32k)
- Self-healing streams with reconnect and sleep/wake recovery
- Global shortcuts, media keys, and macOS Now Playing integration
- Track change and station switch notifications with station artwork
- Listening history with liked/disliked songs and stats.fm export
- Last.fm scrobbling with an offline queue
- Sleep timer, output device picker with AirPlay, launch at login
- Sparkle automatic updates
