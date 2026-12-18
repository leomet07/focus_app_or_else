import Foundation

/// Decides which blocked app (if any) a running process belongs to.
///
/// A process matches a blocked app when either
/// - its bundle ID equals the app's bundle ID, or
/// - any `.app` bundle in its executable path is named after the app, e.g. `Discord.app` for "Discord"
///   (case-insensitive).
///
/// The name rule catches apps that ship several bundles or swap them out on update. Discord, for example,
/// keeps a launcher stub in /Applications and runs the real client (Electron or the newer "Phoenix" build) from
/// `~/Library/Application Support/discord/<version>/Discord.app`. Helpers nested inside a matching
/// bundle (`Discord.app/Contents/Frameworks/Discord Helper.app/...`) match too.
public struct AppMatcher: Sendable {
    public let apps: [BlockedApp]

    public init(apps: [BlockedApp]) {
        self.apps = apps
    }

    public func match(bundleID: String?, executablePath: String?) -> BlockedApp? {
        if let bundleID, let app = apps.first(where: { $0.bundleID == bundleID }) {
            return app
        }
        guard let executablePath else { return nil }
        let bundleNames = Self.appBundleNames(in: executablePath)
        guard !bundleNames.isEmpty else { return nil }
        return apps.first { app in
            let name = app.name.lowercased()
            return !name.isEmpty && bundleNames.contains(name)
        }
    }

    /// Lowercased names of every `.app` directory in `path`, without the extension.
    /// "/Applications/Discord.app/Contents/MacOS/Discord" → ["discord"].
    ///
    /// Empty when the process's innermost bundle isn't an app, e.g. an app extension or XPC service
    /// (`Messages.app/Contents/PlugIns/Foo.appex/...`): those serve other apps and the system, so they're left alone.
    static func appBundleNames(in path: String) -> Set<String> {
        var names = Set<String>()
        var innermostIsApp = false
        for component in path.split(separator: "/") {
            let lower = component.lowercased()
            guard let dot = lower.lastIndex(of: "."), lower.index(after: dot) < lower.endIndex, dot > lower.startIndex else { continue }
            let ext = lower[lower.index(after: dot)...]
            guard bundleExtensions.contains(String(ext)) else { continue }
            innermostIsApp = ext == "app"
            if innermostIsApp { names.insert(String(lower[..<dot])) }
        }
        return innermostIsApp ? names : []
    }

    private static let bundleExtensions: Set<String> = [
        "app", "appex", "xpc", "framework", "bundle", "plugin", "kext", "systemextension",
    ]
}
