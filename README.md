# Music Library Live

A Mac app that reads the Music app's library and keeps it up to date as the library changes.

- **All playlists**: every playlist as a sortable table (songs, time, plays, never played, last played, latest add). Double-click to open one.
- **Song tables** for every playlist, folder and library view (files on this Mac, not in a playlist, never played, favorites, recently added), with play counts, sources, the playlists each song is in, and Finder's **Created** date for local files.
- **Actions**: play, show in Music, reveal in Finder, copy a list, export CSV to Downloads.
- **Live**: watches the Music library file and re-reads within about 30 seconds of a change.

## Install

1. Download `Music Library Live.zip` from the newest release that has one, unzip it and drag the app to Applications.
2. Open it. macOS blocks it the first time because it isn't from an identified developer: go to **System Settings › Privacy & Security** and click **Open Anyway**.
3. When asked whether Music Library Live may control **Music**, click **OK**.

On an account limited to approved websites, add `api.github.com`, `github.com` and `release-assets.githubusercontent.com` to its allowed websites so updates can download.

## Updates

The app shell rarely changes. The page it shows (`page/index.html`) updates itself: at launch and every 6 hours the app asks GitHub's API for the newest `page-vN` release, downloads its `page.json`, checks its Ed25519 signature against the public key built into the app, and loads it. Pages not signed with the key on the maintainer's Mac are rejected. **Check for Updates…** in the app menu checks right away.

## Layout

| Path | What it is |
| --- | --- |
| `page/index.html` | The whole interface: one HTML file, no build step. |
| `page/VERSION`, `page/MIN_SHELL` | Page version, and the oldest app shell it works with. |
| `app/main.swift` | The Mac shell: web view, native bridge, updater. |
| `app/SHELL_VERSION`, `app/public-key.txt` | Shell version and the public key apps trust. |
| `tools/mll-sign.swift` | Makes the signing key, signs and verifies `page.json`. |
| `scripts/` | `setup-signing.sh`, `build-app.sh`, `release.sh`. |

## Maintaining

```sh
scripts/setup-signing.sh                 # once per Mac that releases
scripts/build-app.sh                     # build dist/Music Library Live.zip to try locally
scripts/release.sh "What changed"        # ship a page update
scripts/release.sh "What changed" --app  # also attach a new app zip (shell changes, new installs)
```

Logs: `~/Library/Logs/Music Library Live.log`.
