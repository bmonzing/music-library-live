# Music Library Live: notes for Claude

Read README.md first. This is a small Mac app (Swift shell + one HTML page) that reads Music.app via
`osascript -l JavaScript` and shows the library. Brian maintains it; his daughter runs it on a
13-inch MacBook Pro (macOS 13, account limited to approved websites, Screen Time on).

## Where changes go

- Almost every change is to `page/index.html`. Keep it one self-contained file: inline CSS and JS,
  no frameworks, no build step, nothing loaded from the network except the Google Fonts lines
  (the build strips those; the app must look fine without them).
- The same page also runs as a Claude artifact installed through the Claude desktop app
  (artifact d1cd38bd-81ad-49e1-8f38-8933dc97902a, "Music library, live"), where it uses Claude's
  `desktop` capability instead of the native bridge. `nativeDesktop()` maps the bridge onto that
  same API shape, so code should only call `D.fs`, `D.childProcess.exec`, `D.os.homedir`,
  `D.shell.showItemInFolder` and `D.clip`. When you have the claude-artifacts tools, update that
  artifact with page/index.html after a release so both stay in step.

## Compatibility rules (these broke real installs before)

- WebKit on macOS 13 is the oldest target. All page code lives inside the one `(() => { ... })();`
  wrapper. Never add top-level `function` declarations or globals: a function named `top` clashed
  with `window.top` and stopped the whole script on macOS 13 with only "Script error." in the log.
- Everything must work offline: no CDN scripts, no remote images or fonts.
- Values from the library are text, never markup: use `esc()` or `textContent`.
- Test with a library of ~19k tracks in mind: the songs table is virtualized; keep it that way.

## The app shell and updates

- `app/main.swift` changes need a new app install on every Mac (new binary = new Gatekeeper and
  Automation prompts), so avoid them. If a page change needs a new bridge command: add it in
  main.swift, bump `app/SHELL_VERSION`, set `page/MIN_SHELL` to that number, and release with
  `--app`. Apps with an older shell skip that page update and log why.
- Releases: `scripts/release.sh "notes"` signs page/index.html with the key in
  `~/.config/music-library-live/signing-key` and publishes `page.json` as a GitHub release
  (`page-vN`). Never commit the private key, and never change `app/public-key.txt`: installed apps
  trust only that key.
- Releasing reaches Brian's daughter's Mac. Ask Brian before running release.sh.
- On a new Mac, put the key from Brian's Passwords app in place before running `scripts/setup-signing.sh`
  (README, "Setting up another Mac to release"), and never display the key: write it with `pbpaste` into the
  file. Without a key, the script stops rather than replace `app/public-key.txt`; never pass it `--new-key`.

## Debugging

`~/Library/Logs/Music Library Live.log` records launches, which page version loaded, update
checks, every library read and any JS errors. Ask Brian to paste it from the affected account.
