import Foundation
import CoreGraphics
import AudioToolbox

/// Curated Line 6 Audio Unit plugins supported by Pluck.
public enum SupportedPlugin: String, CaseIterable, Identifiable, Sendable, Hashable {
    case helixNative = "helix-native"
    case helixStadiumNative = "helix-stadium-native"

    public var id: String { rawValue }

    /// Full display name used in status messages, window title, menus, and diagnostics.
    public var displayName: String {
        switch self {
        case .helixNative:
            return "Helix Native"
        case .helixStadiumNative:
            return "Helix Stadium Native"
        }
    }

    /// Compact label for the toolbar segmented switcher.
    public var shortName: String {
        switch self {
        case .helixNative:
            return "Helix Native"
        case .helixStadiumNative:
            return "Helix Stadium"
        }
    }

    /// Smallest editor size, in points, at which the plugin's layout stays complete. The plugins
    /// declare no minimum of their own; see docs/plugin-editor-sizing.md for how these were chosen.
    public var minimumEditorSize: CGSize {
        switch self {
        case .helixNative:
            // Logic Pro's smallest Helix Native window: every header button stays visible.
            return CGSize(width: 954, height: 425)
        case .helixStadiumNative:
            // Stadium's breakpoint where its block browser shows, with three amp knobs beside the
            // default-width amp list. At 852 pt and narrower, Stadium hides the browser when it
            // opens at that size. Deliberately unchanged when Stadium's own sidebar opens.
            return CGSize(width: 853, height: 600)
        }
    }

    /// Minimum editor size when no supported plugin is installed: the smallest in each direction.
    public static var fallbackMinimumEditorSize: CGSize {
        CGSize(width: allCases.map(\.minimumEditorSize.width).min() ?? 0,
               height: allCases.map(\.minimumEditorSize.height).min() ?? 0)
    }

    /// Key that, with ⌘, selects this plugin from the Plugin menu; shown in the title-bar
    /// switcher's tooltips.
    public var menuShortcutKey: Character {
        switch self {
        case .helixNative:
            return "1"
        case .helixStadiumNative:
            return "2"
        }
    }

    /// Audio Unit component description matching the plugin's `Info.plist`.
    public var componentDescription: AudioComponentDescription {
        switch self {
        case .helixNative:
            return AudioComponentDescription(
                componentType: kAudioUnitType_MusicEffect,
                componentSubType: 0x36485041,      // '6HPA'
                componentManufacturer: 0x4c534958, // 'LSIX'
                componentFlags: 0,
                componentFlagsMask: 0
            )
        case .helixStadiumNative:
            return AudioComponentDescription(
                componentType: kAudioUnitType_MusicEffect,
                componentSubType: 0x36433633,      // '6C63'
                componentManufacturer: 0x4c534958, // 'LSIX'
                componentFlags: 0,
                componentFlagsMask: 0
            )
        }
    }

    /// Filename used for per-plugin AU `fullState` persistence under `Application Support/Pluck`.
    public var stateFilename: String {
        switch self {
        case .helixNative:
            return "preset-helix-native.plist"
        case .helixStadiumNative:
            return "preset-helix-stadium.plist"
        }
    }

    /// Legacy single-plugin state filename used prior to multi-plugin support.
    public var legacyStateFilename: String? {
        switch self {
        case .helixNative:
            return "preset.plist"
        case .helixStadiumNative:
            return nil
        }
    }

    /// Resolves which plugin should be active on launch given installed plugins, saved preference,
    /// and whether a legacy `preset.plist` exists from an earlier single-plugin install.
    public static func resolveInitialPlugin(
        available: [SupportedPlugin],
        savedRawValue: String?,
        hasLegacyHelixPreset: Bool
    ) -> SupportedPlugin? {
        guard !available.isEmpty else { return nil }
        if let savedRaw = savedRawValue,
           let saved = SupportedPlugin(rawValue: savedRaw),
           available.contains(saved) {
            return saved
        }
        if available.contains(.helixNative) && available.contains(.helixStadiumNative) {
            return hasLegacyHelixPreset ? .helixNative : .helixStadiumNative
        }
        return available.first
    }
}

/// Verifies that an Audio Unit v2 `.component` bundle matching a given `AudioComponentDescription`
/// actually exists on disk with an executable binary.
///
/// macOS's `AudioComponentRegistrar` caches registered AUv2 components until logout or restart, so
/// `AudioComponentFindNext` can keep reporting a deleted `.component` bundle as installed. Checking
/// the standard `Audio/Plug-Ins/Components` directories filters out stale registrations without
/// loading (`dlopen`) any plugin binary into the process.
enum AudioComponentBundleLocator {
    /// Standard macOS directories where third-party AUv2 `.component` bundles are installed.
    static func defaultSearchDirectories(fileManager: FileManager = .default) -> [URL] {
        fileManager
            .urls(for: .libraryDirectory, in: [.localDomainMask, .userDomainMask])
            .map { $0.appendingPathComponent("Audio/Plug-Ins/Components", isDirectory: true) }
    }

    /// Returns `true` if any `.component` bundle in `directories` declares an `AudioComponents`
    /// entry matching `description` (type, subtype, manufacturer) and has its executable on disk.
    static func hasInstalledBundle(
        matching description: AudioComponentDescription,
        in directories: [URL] = defaultSearchDirectories(),
        fileManager: FileManager = .default
    ) -> Bool {
        for directory in directories {
            guard let entries = try? fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }
            for entry in entries where entry.pathExtension.caseInsensitiveCompare("component") == .orderedSame {
                if bundleMatches(at: entry, description: description, fileManager: fileManager) {
                    return true
                }
            }
        }
        return false
    }

    /// Decodes a 4-character Audio Unit code (e.g. `"aumf"`, `"6HPA"`, `"LSIX"`) into an `OSType`.
    static func fourCharCode(from value: Any?) -> OSType? {
        if let string = value as? String {
            guard let data = string.data(using: .macOSRoman), data.count == 4 else { return nil }
            return data.reduce(OSType(0)) { ($0 << 8) | OSType($1) }
        }
        if let number = value as? NSNumber {
            return OSType(truncating: number)
        }
        return nil
    }

    private static func bundleMatches(
        at bundleURL: URL,
        description: AudioComponentDescription,
        fileManager: FileManager
    ) -> Bool {
        let resolvedURL = bundleURL.resolvingSymlinksInPath()
        let infoURL = resolvedURL.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: infoURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let components = plist["AudioComponents"] as? [[String: Any]] else {
            return false
        }

        let declaresMatchingComponent = components.contains { entry in
            fourCharCode(from: entry["type"]) == description.componentType &&
            fourCharCode(from: entry["subtype"]) == description.componentSubType &&
            fourCharCode(from: entry["manufacturer"]) == description.componentManufacturer
        }
        guard declaresMatchingComponent else { return false }

        guard let executableName = plist["CFBundleExecutable"] as? String, !executableName.isEmpty else {
            return false
        }
        let executableURL = resolvedURL
            .appendingPathComponent("Contents/MacOS", isDirectory: true)
            .appendingPathComponent(executableName)
        return fileManager.fileExists(atPath: executableURL.path)
    }
}
