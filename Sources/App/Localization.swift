import Foundation

enum AppLanguage: String, CaseIterable {
    case english = "en"
    case simplifiedChinese = "zh-Hans"

    // Only the first preference is authoritative. An unsupported language falls
    // back to English even when Simplified Chinese is a secondary preference.
    static func resolve(_ preferences: [String]) -> AppLanguage {
        guard let first = preferences.first else { return .english }
        let language = Locale.Language(identifier: first)
        if language.languageCode?.identifier == "zh", language.script?.identifier == "Hans" {
            return .simplifiedChinese
        }
        return .english
    }

    static let current = resolve(UserDefaults.standard.stringArray(forKey: "AppleLanguages") ?? Locale.preferredLanguages)

    private var resources: Bundle? {
        #if PHONOCOVE_CLI
            let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources")
        #else
            guard let root = Bundle.main.resourceURL else { return nil }
        #endif
        return Bundle(url: root.appendingPathComponent(rawValue + ".lproj"))
    }

    private static let englishResources = english.resources
    private static let selectedResources = current.resources

    static func string(_ key: String) -> String {
        if let text = selectedResources?.localizedString(forKey: key, value: nil, table: nil), text != key {
            return text
        }
        return englishResources?.localizedString(forKey: key, value: nil, table: nil) ?? key
    }
}

// Translator-controlled positional placeholders let languages reorder values.
// Filenames and metadata are always arguments, never format strings.
func L(_ key: String, _ values: Any...) -> String {
    let format = AppLanguage.string(key)
    guard !values.isEmpty else { return format }
    return String(format: format, arguments: values.map { String(describing: $0) as NSString })
}

func trackCountText(_ count: Int) -> String {
    count == 1 ? L("library.oneTrack") : L("library.trackCount", count.formatted())
}

func playCountText(_ count: Int) -> String {
    count == 1 ? L("library.onePlay") : L("library.playCount", count.formatted())
}

// The library uses a stable fallback value in old indexes and grouping keys.
func artistDisplayName(_ value: String) -> String {
    value == "未知艺人" ? L("library.unknownArtist") : value
}

func songCountText(_ count: Int) -> String {
    count == 1 ? L("artist.oneSong") : L("artist.trackCount", count.formatted())
}

func albumCountText(_ count: Int) -> String {
    count == 1 ? L("library.oneAlbum") : L("library.albumCount", count.formatted())
}

func artistCountText(_ count: Int) -> String {
    count == 1 ? L("library.oneArtist") : L("library.artistCount", count.formatted())
}
