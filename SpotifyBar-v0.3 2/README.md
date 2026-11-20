# SpotifyBar v0.3 💚 — Always On (experimental)

This builds on your working SpotifyBar v0.2. It retains album artwork, track title,
artist and line-by-line LRCLIB lyrics, and adds an **optional system-wide Touch Bar mode**.

## Run it

1. Stop the previous SpotifyBar in Xcode (square Stop icon).
2. Unzip the v0.3 ZIP **into a separate folder**. Do not merge into v0.2.
3. Open `SpotifyBar.xcodeproj` and press `⌘R` to build and run for My Mac.
4. Play a track in Spotify; confirm title, artist and lyrics are showing.
5. In the SpotifyBar window, enable **Keep Touch Bar visible across apps (experimental)**.
6. Switch to Chrome, Finder, Discord, or Spotify while music keeps playing.
7. Uncheck that box to restore the usual app-specific Touch Bar. The small `♫`
   Control Strip button can also re-open SpotifyBar if its bar is dismissed.
8. Quit SpotifyBar to restore the standard Touch Bar behavior.

## IMPORTANT — unsupported Apple interfaces

**Always On uses Apple's private Touch Bar APIs**: the system-modal bar selector,
`addSystemTrayItem:`, and dynamically loaded DFRFoundation functions. Techniques
used by MTMR and earlier Touch Bar utilities. Apple does not support these APIs
and can change or remove them at any time. The code checks for missing entry
points and falls back to the regular app-only Touch Bar when possible. It may
still malfunction or crash on some macOS versions; **untested on real hardware**.
If the bar gets stuck, quit SpotifyBar; if needed, log out and back in.

This does **not** change Gatekeeper, disable SIP, request administrator access,
install a helper, or download third-party executables. It does use private APIs
locally in your self-built app, which is a compatibility risk, not a malware
verification bypass. It's not suitable for App Store distribution.

By default, Always On is **off**. The usual public-API mode is unchanged.

## Known limitations

- Real system-wide persistence depends on your particular Touch Bar Mac and macOS
  version. It is NOT guaranteed until you run it and test switching apps.
- Touch Bar width can be reduced by macOS Escape and Control Strip space. Try the
  Compact, Standard and Wide presets in the window.
- Showing a persistent bar overrides other apps' Touch Bar controls while active.
- Lyrics require an internet connection and might be unavailable for some tracks.
- The app periodically reads Spotify song metadata via local AppleScript.
- Source passes Swift parser checks here, but cannot be compiled or hardware-
  tested on a Mac in this environment. If Xcode reports errors, share the first error.
