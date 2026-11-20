import Cocoa

// SpotifyBar v0.3 — experimental system-wide Touch Bar mode, plus v0.2 music UI.
// The normal mode uses public AppKit. Optional Always On mode uses
// PRIVATE macOS Touch Bar interfaces, which can change or break in updates.

private struct Playback {
    let title: String
    let artist: String
    let position: Double   // seconds
    let duration: Double   // seconds
    let artworkURL: String
    let isPlaying: Bool

    var key: String { "\(title)|\(artist)|\(Int(duration))|\(artworkURL)" }
}

private struct TimedLyric {
    let seconds: Double
    let line: String
}

private struct LyricsRecord: Decodable {
    let duration: Double?
    let syncedLyrics: String?
}

private enum SpotifyReader {
    static func read() -> Playback? {
        // The artwork URL is optional. Lack of artwork must not break song updates.
        let source = """
        if application "Spotify" is running then
            tell application "Spotify"
                if player state is not stopped then
                    set coverLink to ""
                    try
                        set coverLink to (artwork url of current track as text)
                    end try
                    set playingText to (player state as text)
                    return (name of current track as text) & "###" & (artist of current track as text) & "###" & (player position as text) & "###" & (duration of current track as text) & "###" & coverLink & "###" & playingText
                end if
            end tell
        end if
        return ""
        """
        var error: NSDictionary?
        guard let text = NSAppleScript(source: source)?
            .executeAndReturnError(&error).stringValue,
            !text.isEmpty else { return nil }

        let parts = text.components(separatedBy: "###")
        guard parts.count == 6,
              let position = Double(parts[2]),
              let millis = Double(parts[3]) else { return nil }
        return Playback(title: parts[0], artist: parts[1], position: position,
                        duration: millis / 1000, artworkURL: parts[4],
                        isPlaying: parts[5].lowercased() == "playing")
    }
}

private enum LyricParser {
    static func parse(_ lrc: String) -> [TimedLyric] {
        guard let regex = try? NSRegularExpression(pattern: #"\[(\d+):(\d+(?:\.\d+)?)\]"#)
        else { return [] }
        var lines: [TimedLyric] = []
        for rawLine in lrc.components(separatedBy: .newlines) {
            let range = NSRange(rawLine.startIndex..<rawLine.endIndex, in: rawLine)
            let matches = regex.matches(in: rawLine, range: range)
            guard !matches.isEmpty else { continue }
            let words = regex.stringByReplacingMatches(in: rawLine, range: range, withTemplate: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !words.isEmpty else { continue }
            let nsLine = rawLine as NSString
            for match in matches {
                guard let minutes = Double(nsLine.substring(with: match.range(at: 1))),
                      let seconds = Double(nsLine.substring(with: match.range(at: 2))) else { continue }
                lines.append(TimedLyric(seconds: minutes * 60 + seconds, line: words))
            }
        }
        return lines.sorted { $0.seconds < $1.seconds }
    }
}

final class SpotifyBarViewController: NSViewController, NSTouchBarDelegate {
    private static let playerIdentifier = NSTouchBarItem.Identifier("local.spotifybar.player.v2")
    private let accent = NSColor(calibratedRed: 0.22, green: 0.92, blue: 0.47, alpha: 1)

    // Main window; doubles as a status display if the Touch Bar is hidden.
    private let screenArt = NSImageView()
    private let screenSong = NSTextField(labelWithString: "Waiting for Spotify…")
    private let screenArtist = NSTextField(labelWithString: "Play something in the Spotify desktop app")
    private let screenLyric = NSTextField(labelWithString: "♫ Your live lyrics will appear here")
    private let screenStatus = NSTextField(labelWithString: "Click this window to show the custom Touch Bar")
    private let widthPicker = NSPopUpButton(frame: .zero, pullsDown: false)
    private let alwaysOnCheck = NSButton(checkboxWithTitle: "Keep Touch Bar visible across apps (experimental)", target: nil, action: nil)

    // Touch Bar UI is a single item, so the lyric block can center in the space left of the song.
    private var barArt: NSImageView?
    private var barSong: NSTextField?
    private var barArtist: NSTextField?
    private var barLyric: NSTextField?
    private var touchBarContentWidth: CGFloat = 740
    private var persistentBar: NSTouchBar?
    private var latestArtwork: NSImage?

    private var timer: Timer?
    private var trackKey = ""
    private var currentPlayback: Playback?
    private var lines: [TimedLyric] = []
    private var loadingLyrics = false
    private var lyricsUnavailable = false

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 740, height: 310))
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor(calibratedRed: 0.09, green: 0.1, blue: 0.1, alpha: 1).cgColor

        let headline = NSTextField(labelWithString: "SpotifyBar 💚")
        headline.font = .systemFont(ofSize: 22, weight: .bold)
        headline.textColor = accent

        for label in [screenSong, screenArtist, screenLyric, screenStatus] {
            label.lineBreakMode = .byTruncatingTail
            label.translatesAutoresizingMaskIntoConstraints = false
        }
        screenSong.font = .systemFont(ofSize: 17, weight: .semibold)
        screenSong.textColor = .white
        screenArtist.font = .systemFont(ofSize: 13)
        screenArtist.textColor = .lightGray
        screenLyric.font = .systemFont(ofSize: 19, weight: .medium)
        screenLyric.textColor = accent
        screenLyric.alignment = .center
        screenStatus.font = .systemFont(ofSize: 11)
        screenStatus.textColor = .gray
        screenStatus.alignment = .center

        screenArt.imageScaling = .scaleProportionallyUpOrDown
        screenArt.wantsLayer = true
        screenArt.layer?.cornerRadius = 7
        screenArt.layer?.masksToBounds = true
        screenArt.layer?.backgroundColor = NSColor.darkGray.cgColor

        widthPicker.addItems(withTitles: ["Compact (600)", "Standard (740)", "Wide (840)"])
        widthPicker.selectItem(at: 1)
        widthPicker.target = self
        widthPicker.action = #selector(changeTouchBarWidth(_:))
        widthPicker.toolTip = "Pick a Touch Bar width that fits your Mac and Control Strip"
        alwaysOnCheck.target = self
        alwaysOnCheck.action = #selector(toggleAlwaysOn(_:))
        alwaysOnCheck.toolTip = "Uses unsupported private macOS APIs. Uncheck to restore normal Touch Bar behavior."


        let widthLabel = NSTextField(labelWithString: "Touch Bar width:")
        widthLabel.font = .systemFont(ofSize: 12)
        widthLabel.textColor = .lightGray

        for item in [headline, screenArt, screenSong, screenArtist, screenLyric,
                     screenStatus, widthLabel, widthPicker, alwaysOnCheck] {
            item.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(item)
        }
        NSLayoutConstraint.activate([
            headline.topAnchor.constraint(equalTo: root.topAnchor, constant: 22),
            headline.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 30),

            screenArt.topAnchor.constraint(equalTo: headline.bottomAnchor, constant: 20),
            screenArt.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 30),
            screenArt.widthAnchor.constraint(equalToConstant: 64),
            screenArt.heightAnchor.constraint(equalToConstant: 64),

            screenSong.leadingAnchor.constraint(equalTo: screenArt.trailingAnchor, constant: 14),
            screenSong.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -30),
            screenSong.topAnchor.constraint(equalTo: screenArt.topAnchor, constant: 7),
            screenArtist.leadingAnchor.constraint(equalTo: screenSong.leadingAnchor),
            screenArtist.trailingAnchor.constraint(equalTo: screenSong.trailingAnchor),
            screenArtist.topAnchor.constraint(equalTo: screenSong.bottomAnchor, constant: 6),

            screenLyric.topAnchor.constraint(equalTo: screenArt.bottomAnchor, constant: 22),
            screenLyric.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 25),
            screenLyric.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -25),

            alwaysOnCheck.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 28),
            alwaysOnCheck.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -60),
            widthLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 30),
            widthLabel.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -24),
            widthPicker.leadingAnchor.constraint(equalTo: widthLabel.trailingAnchor, constant: 8),
            widthPicker.centerYAnchor.constraint(equalTo: widthLabel.centerYAnchor),
            screenStatus.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22),
            screenStatus.centerYAnchor.constraint(equalTo: widthLabel.centerYAnchor),
            screenStatus.leadingAnchor.constraint(greaterThanOrEqualTo: widthPicker.trailingAnchor, constant: 14)
        ])
        view = root
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        installTouchBar()
        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 0.65, repeats: true) { [weak self] _ in
                self?.pollSpotify()
            }
            pollSpotify()
        }
    }

    private func installTouchBar() {
        // Restore old bar before creating a new one (including when changing width).
        PersistentTouchBar.stop()
        persistentBar = nil
        barArt = nil
        barSong = nil
        barArtist = nil
        barLyric = nil
        view.window?.touchBar = nil

        guard let newBar = makeTouchBar() else { return }
        if alwaysOnCheck.state == .on {
            // Keep a strong reference. The Touch Bar service may ask for the item later.
            persistentBar = newBar
            if !PersistentTouchBar.start(with: newBar) {
                persistentBar = nil
                alwaysOnCheck.state = .off
                view.window?.touchBar = newBar
                let alert = NSAlert()
                alert.messageText = "Always On is unavailable on this macOS"
                alert.informativeText = "Your normal SpotifyBar still works. The private Touch Bar feature is not supported here. No security setting was changed."
                alert.runModal()
            }
        } else {
            view.window?.touchBar = newBar
        }
        refreshUI()
    }

    @objc private func toggleAlwaysOn(_ sender: NSButton) {
        installTouchBar()
    }

    func tearDown() {
        PersistentTouchBar.stop()
        persistentBar = nil
    }

    @objc private func changeTouchBarWidth(_ sender: NSPopUpButton) {
        switch sender.indexOfSelectedItem {
        case 0: touchBarContentWidth = 600
        case 2: touchBarContentWidth = 840
        default: touchBarContentWidth = 740
        }
        installTouchBar()
    }

    override func makeTouchBar() -> NSTouchBar? {
        // Do not let the normal responder-chain bar steal our live UI views
        // while the independently presented system-modal Touch Bar is active.
        if alwaysOnCheck.state == .on && persistentBar != nil { return nil }
        let bar = NSTouchBar()
        bar.delegate = self
        bar.defaultItemIdentifiers = [Self.playerIdentifier]
        return bar
    }

    func touchBar(_ touchBar: NSTouchBar,
                  makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        guard identifier == Self.playerIdentifier else { return nil }
        let item = NSCustomTouchBarItem(identifier: identifier)
        let wrapper = NSView(frame: NSRect(x: 0, y: 0, width: touchBarContentWidth, height: 30))
        wrapper.translatesAutoresizingMaskIntoConstraints = false
        // Desired width — macOS may still reserve portions for Escape/Control Strip.
        wrapper.widthAnchor.constraint(equalToConstant: touchBarContentWidth).isActive = true
        wrapper.heightAnchor.constraint(equalToConstant: 30).isActive = true

        let art = NSImageView()
        art.imageScaling = .scaleProportionallyUpOrDown
        art.wantsLayer = true
        art.layer?.cornerRadius = 4
        art.layer?.masksToBounds = true

        let song = NSTextField(labelWithString: "SpotifyBar")
        song.font = .systemFont(ofSize: 11, weight: .semibold)
        song.textColor = .white
        song.lineBreakMode = .byTruncatingTail

        let artist = NSTextField(labelWithString: "♪")
        artist.font = .systemFont(ofSize: 9)
        artist.textColor = .lightGray
        artist.lineBreakMode = .byTruncatingTail

        let separator = NSBox()
        separator.boxType = .custom
        separator.fillColor = NSColor(white: 0.38, alpha: 0.65)
        separator.borderWidth = 0

        let lyric = NSTextField(labelWithString: "♫ Waiting for Spotify")
        lyric.font = .systemFont(ofSize: 13, weight: .medium)
        lyric.textColor = accent
        lyric.alignment = .center
        lyric.lineBreakMode = .byTruncatingTail

        for element in [art, song, artist, separator, lyric] {
            element.translatesAutoresizingMaskIntoConstraints = false
            wrapper.addSubview(element)
        }
        NSLayoutConstraint.activate([
            art.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor, constant: 3),
            art.centerYAnchor.constraint(equalTo: wrapper.centerYAnchor),
            art.widthAnchor.constraint(equalToConstant: 26),
            art.heightAnchor.constraint(equalToConstant: 26),

            song.leadingAnchor.constraint(equalTo: art.trailingAnchor, constant: 7),
            song.trailingAnchor.constraint(equalTo: separator.leadingAnchor, constant: -8),
            song.topAnchor.constraint(equalTo: wrapper.topAnchor, constant: 3),
            artist.leadingAnchor.constraint(equalTo: song.leadingAnchor),
            artist.trailingAnchor.constraint(equalTo: song.trailingAnchor),
            artist.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor, constant: -3),

            separator.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor, constant: 205),
            separator.centerYAnchor.constraint(equalTo: wrapper.centerYAnchor),
            separator.widthAnchor.constraint(equalToConstant: 1),
            separator.heightAnchor.constraint(equalToConstant: 20),

            lyric.leadingAnchor.constraint(equalTo: separator.trailingAnchor, constant: 10),
            lyric.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor, constant: -8),
            lyric.centerYAnchor.constraint(equalTo: wrapper.centerYAnchor)
        ])
        item.view = wrapper
        barArt = art
        barSong = song
        barArtist = artist
        barLyric = lyric
        return item
    }

    private func pollSpotify() {
        guard let playback = SpotifyReader.read() else {
            if currentPlayback != nil {
                currentPlayback = nil
                trackKey = ""
                lines = []
                latestArtwork = nil
                loadingLyrics = false
                lyricsUnavailable = false
            }
            refreshUI()
            return
        }
        currentPlayback = playback
        if playback.key != trackKey {
            trackKey = playback.key
            lines = []
            latestArtwork = nil
            loadingLyrics = true
            lyricsUnavailable = false
            fetchArtwork(for: playback)
            fetchLyrics(for: playback)
        }
        refreshUI()
    }

    private func refreshUI() {
        guard let playing = currentPlayback else {
            screenSong.stringValue = "Nothing playing"
            screenArtist.stringValue = "Open the Spotify desktop app"
            screenLyric.stringValue = "♫ Play a song to begin"
            screenStatus.stringValue = "Keep this window active"
            screenArt.image = nil
            barArt?.image = nil
            barSong?.stringValue = "SpotifyBar"
            barArtist?.stringValue = "No song"
            barLyric?.stringValue = "♫ Play something in Spotify"
            return
        }

        let lyricLine: String
        if let matched = lines.last(where: { $0.seconds <= playing.position }) {
            lyricLine = matched.line
        } else if loadingLyrics {
            lyricLine = "♫ Looking for synced lyrics…"
        } else if lyricsUnavailable {
            lyricLine = "♫ No timed lyrics found"
        } else {
            lyricLine = "♫ Waiting for first line…"
        }

        screenSong.stringValue = playing.title
        screenArtist.stringValue = playing.artist
        screenLyric.stringValue = lyricLine
        screenStatus.stringValue = playing.isPlaying ? "Live lyrics" : "Paused"
        screenArt.image = latestArtwork

        barSong?.stringValue = playing.title
        barArtist?.stringValue = playing.artist
        barArt?.image = latestArtwork
        barLyric?.stringValue = lyricLine

        // Shrink only very long lyric lines so more of the sentence stays visible.
        // The lyrics are centered inside their own region, beside title/artist.
        let usableWidth = max(250, touchBarContentWidth - 225)
        var size: CGFloat = 13
        while size > 9 {
            let font = NSFont.systemFont(ofSize: size, weight: .medium)
            let estimated = (lyricLine as NSString).size(withAttributes: [.font: font]).width
            if estimated <= usableWidth { break }
            size -= 0.5
        }
        barLyric?.font = .systemFont(ofSize: size, weight: .medium)
    }

    private func fetchArtwork(for playback: Playback) {
        let key = playback.key
        // Spotify provides a cover-art URL through its local AppleScript interface.
        guard let url = URL(string: playback.artworkURL),
              url.scheme?.lowercased() == "https" else { return }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        URLSession.shared.dataTask(with: request) { [weak self] data, _, _ in
            let image = data.flatMap(NSImage.init(data:))
            DispatchQueue.main.async {
                guard let self = self, self.trackKey == key else { return }
                self.latestArtwork = image
                self.refreshUI()
            }
        }.resume()
    }

    private func fetchLyrics(for playback: Playback) {
        var query = URLComponents(string: "https://lrclib.net/api/search")!
        query.queryItems = [
            URLQueryItem(name: "track_name", value: playback.title),
            URLQueryItem(name: "artist_name", value: playback.artist)
        ]
        guard let url = query.url else { return }
        let key = playback.key
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.setValue("SpotifyBar/0.2 (personal Touch Bar lyric display)",
                         forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: request) { [weak self] data, _, _ in
            let records = data.flatMap { try? JSONDecoder().decode([LyricsRecord].self, from: $0) } ?? []
            let timed = records.filter { !($0.syncedLyrics ?? "").isEmpty }
            let closest = timed.min { first, second in
                abs((first.duration ?? playback.duration) - playback.duration) <
                abs((second.duration ?? playback.duration) - playback.duration)
            }
            let parsed = LyricParser.parse(closest?.syncedLyrics ?? "")
            DispatchQueue.main.async {
                guard let self = self, self.trackKey == key else { return }
                self.lines = parsed
                self.loadingLyrics = false
                self.lyricsUnavailable = parsed.isEmpty
                self.refreshUI()
            }
        }.resume()
    }
}

@main
final class SpotifyBarApp: NSObject, NSApplicationDelegate {
    private var window: NSWindow!
    private var controller: SpotifyBarViewController!
    private static let retainedDelegate = SpotifyBarApp()

    static func main() {
        let app = NSApplication.shared
        app.delegate = retainedDelegate
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        controller = SpotifyBarViewController()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 740, height: 310),
                          styleMask: [.titled, .closable, .miniaturizable],
                          backing: .buffered, defer: false)
        window.title = "SpotifyBar 💚 v0.3"
        window.contentViewController = controller
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        controller?.tearDown()
    }
}
