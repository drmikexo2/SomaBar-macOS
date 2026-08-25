import Foundation

/// App settings, stored in UserDefaults.
///
/// Booleans are stored as "1"/"0" strings (the historical format). Keys live
/// in the `Key` registry so a typo can't silently orphan a setting.
enum Prefs {
    private static let prefix = "com.somabar."

    /// Every key the app stores.
    enum Key: String {
        case defaultsV2 = "defaults_v2"
        case lastStationId = "last_station_id"
        case favoriteStationIds = "favorite_station_ids"
        case recentStations = "recent_stations"
        case quality
        case notifyTrackChanges = "notify_track_changes"
        case notifyChannelSwitch = "notify_channel_switch"
        case outputDeviceUID = "output_device_uid"
        case globalHotkeys = "global_hotkeys"
        case sleepTimerQuits = "sleep_timer_quits"
        case menuBarShowPlayState = "menubar_show_playstate"
        case menuBarShowSite = "menubar_show_site"
        case menuBarShowStation = "menubar_show_station"
        case menuBarShowArtist = "menubar_show_artist"
        case menuBarShowSong = "menubar_show_song"
        case menuBarComponentOrder = "menubar_component_order"
        case allStationsExpanded = "all_stations_expanded"
        case recentStationsExpanded = "recent_stations_expanded"
        case sleepTimerCustomMinutes = "sleep_timer_custom_minutes"
        case lastFMSessionKey = "lastfm_session_key"
        case lastFMUsername = "lastfm_username"
        case pendingUpdateVersion = "pending_update_version"
        case pendingUpdateBuild = "pending_update_build"
        case pendingUpdateAttempts = "pending_update_attempts"
    }

    // MARK: - Typed accessors

    static func string(_ key: Key) -> String? {
        read(key: key.rawValue)
    }

    static func set(_ value: String?, for key: Key) {
        if let value {
            save(key: key.rawValue, value: value)
        } else {
            delete(key: key.rawValue)
        }
    }

    /// Booleans store as "1"/"0"; a missing key yields `default`.
    static func bool(_ key: Key, default defaultValue: Bool) -> Bool {
        guard let raw = read(key: key.rawValue) else { return defaultValue }
        return raw != "0"
    }

    static func set(_ value: Bool, for key: Key) {
        save(key: key.rawValue, value: value ? "1" : "0")
    }

    static func int(_ key: Key) -> Int? {
        read(key: key.rawValue).flatMap(Int.init)
    }

    static func set(_ value: Int, for key: Key) {
        save(key: key.rawValue, value: String(value))
    }

    /// String sets store comma-joined; channel slugs never contain commas.
    static func stringSet(_ key: Key) -> Set<String> {
        Set((read(key: key.rawValue) ?? "")
            .split(separator: ",")
            .map(String.init))
    }

    static func set(_ value: Set<String>, for key: Key) {
        save(key: key.rawValue, value: value.sorted().joined(separator: ","))
    }

    /// Order-preserving variant of the comma-joined format, for values where
    /// position matters (the manual favorites order). Reads the legacy
    /// set-format value cleanly: those were stored sorted, so they load as
    /// alphabetical order. Duplicates keep their first occurrence.
    static func stringArray(_ key: Key) -> [String] {
        var seen = Set<String>()
        return (read(key: key.rawValue) ?? "")
            .split(separator: ",")
            .map(String.init)
            .filter { seen.insert($0).inserted }
    }

    static func set(_ value: [String], for key: Key) {
        save(key: key.rawValue, value: value.joined(separator: ","))
    }

    // MARK: - Raw storage

    private static func save(key: String, value: String) {
        migrateIfNeeded()
        UserDefaults.standard.set(value, forKey: prefix + key)
    }

    private static func read(key: String) -> String? {
        migrateIfNeeded()
        return UserDefaults.standard.string(forKey: prefix + key)
    }

    private static func delete(key: String) {
        migrateIfNeeded()
        UserDefaults.standard.removeObject(forKey: prefix + key)
    }

    // Migration paths use raw access to avoid recursively invoking themselves.
    static func rawRead(_ key: String) -> String? {
        UserDefaults.standard.string(forKey: prefix + key)
    }

    static func rawSave(_ key: String, _ value: String) {
        UserDefaults.standard.set(value, forKey: prefix + key)
    }

    static func rawDelete(_ key: String) {
        UserDefaults.standard.removeObject(forKey: prefix + key)
    }

    // MARK: - Migration

    /// New installs show the site component. Existing installs retain their
    /// previous effective layout until the user enables the new SomaFM pill.
    /// The marker makes the prefix scan a one-time operation.
    private static func migrateIfNeeded() {
        guard rawRead(Key.defaultsV2.rawValue) == nil else { return }

        let markerKey = prefix + Key.defaultsV2.rawValue
        let existingInstall = UserDefaults.standard.dictionaryRepresentation().keys.contains {
            $0.hasPrefix(prefix) && $0 != markerKey
        }
        if existingInstall, rawRead(Key.menuBarShowSite.rawValue) == nil {
            rawSave(Key.menuBarShowSite.rawValue, "0")
        }
        rawSave(Key.defaultsV2.rawValue, "1")
    }
}
