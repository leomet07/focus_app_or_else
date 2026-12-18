import Testing
@testable import AppBlockerCore

@Suite struct AppMatcherTests {
    let matcher = AppMatcher(apps: BlockedApp.defaults)
    let support = "/Users/me/Library/Application Support/discord"

    @Test func matchesByBundleID() {
        #expect(matcher.match(bundleID: "com.hnc.Discord", executablePath: nil)?.name == "Discord")
        #expect(matcher.match(bundleID: "com.apple.Safari", executablePath: "/Applications/Safari.app/Contents/MacOS/Safari") == nil)
    }

    @Test func matchesDiscordBundlesByName() {
        let paths = [
            "/Applications/Discord.app/Contents/MacOS/Discord",
            "\(support)/app-0.0.428/Discord.app/Contents/MacOS/Discord",
            "\(support)/app-0.0.428/launcher/Discord.app/Contents/MacOS/Discord",
            "\(support)/phoenix-2.0.101652/Discord.app/Contents/MacOS/Discord",
            "/Applications/Discord.app/Contents/Frameworks/Discord Helper (Renderer).app/Contents/MacOS/Discord Helper (Renderer)",
            "/Applications/DISCORD.APP/Contents/MacOS/Discord",
        ]
        for path in paths {
            // A future build with a different bundle ID, or no bundle ID at all, still matches.
            #expect(matcher.match(bundleID: "com.discord.phoenix", executablePath: path)?.bundleID == "com.hnc.Discord", "\(path)")
            #expect(matcher.match(bundleID: nil, executablePath: path)?.bundleID == "com.hnc.Discord", "\(path)")
        }
    }

    @Test func doesNotMatchSimilarNames() {
        #expect(matcher.match(bundleID: nil, executablePath: "/Applications/Discord Helper Tool.app/Contents/MacOS/x") == nil)
        #expect(matcher.match(bundleID: nil, executablePath: "\(support)/Discord/bin/discord") == nil)
        #expect(matcher.match(bundleID: nil, executablePath: "/usr/bin/discord.app.sh") == nil)
        #expect(matcher.match(bundleID: nil, executablePath: "/.app/x") == nil)
    }

    @Test func leavesExtensionsAndServicesAlone() {
        let paths = [
            "/System/Applications/Messages.app/Contents/PlugIns/Messages Assistant Extension.appex/Contents/MacOS/Messages Assistant Extension",
            "/System/Applications/Messages.app/Contents/Extensions/MessagesActionExtension.appex/Contents/MacOS/MessagesActionExtension",
            "/Applications/Discord.app/Contents/XPCServices/Foo.xpc/Contents/MacOS/Foo",
            "/Applications/Discord.app/Contents/Frameworks/Electron Framework.framework/Versions/A/Helpers/chrome_crashpad_handler",
        ]
        for path in paths {
            #expect(matcher.match(bundleID: nil, executablePath: path) == nil, "\(path)")
        }
        // The app itself still matches by bundle ID.
        #expect(matcher.match(bundleID: "com.apple.MobileSMS", executablePath: "/System/Applications/Messages.app/Contents/MacOS/Messages")?.name == "Messages")
    }

    @Test func bundleNames() {
        #expect(AppMatcher.appBundleNames(in: "/A/Foo.app/Contents/Frameworks/Bar.app/x") == ["foo", "bar"])
        #expect(AppMatcher.appBundleNames(in: "/A/Foo.app/Contents/PlugIns/Bar.appex/x").isEmpty)
    }
}
