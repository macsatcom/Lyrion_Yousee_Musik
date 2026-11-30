# AGENTS.md

## Commands
- Tests (no LMS needed): `prove -Ilib -It/lib t`
- LMS compile check (plain `perl -c` fails: XS mismatch, `main::` constants): `tools/lms-compile-check.sh` runs inside the `lmscommunity/lyrionmusicserver` image; see README for the docker command.
- Package: `scripts/build.sh <version>` (tests, zip, SHA1, `build/repo.xml` from `repo.xml.in`). Writes only `build/` (gitignored); never modifies tracked files.
- Release: add `## <version>` to CHANGELOG.md, push tag `plugin-v<version>`; `.github/workflows/release.yml` tests, builds and runs `gh release create`.

## Layout (lib/Plugins/Music247e)
- Pure modules (testable without LMS): Accounts, API, Auth, Menus, Parser, PlayReport, Queries, Services, Token, Stream/*.
- LMS-bound (only loadable in LMS): Plugin, Settings, ProtocolHandler, HTTP, Prefs. Dependencies are injected into pure modules.
- install.xml must use the `<extension>` manifest format (the repo.xml format is ignored by LMS).
- `initPlugin` must pass `is_app => 1` (like Spotty) or the plugin never appears in "My Apps"; a CLI query of the plugin's own tag still works, so test with `["apps",0,100]`.

## Playback architecture
- 247e streams are HLS with AES-128 + MPEG-TS. Decrypted in pure Perl (Stream/AES.pm): LMS ships no AES module, PlayHLS lacks AES, static johnvansickle ffmpeg segfaults on DNS.
- TS is converted to ADTS and served as `aac`. Decryption is sliced to ≤64KB per timer tick to avoid blocking LMS.
- IV = media sequence number.
- The playback URL expires after ~30 min; Pipeline has a refresh path, ProtocolHandler caches URLs for 25 min.
- Login is screen-scraping and fragile. Reference: Music Assistant providers `music247e`, `yousee`, `telmore`.

## Library import (Importer.pm)
- install.xml needs `<importmodule>` and `<onlineLibrary>true</onlineLibrary>`; the enable pref is `plugin.onlinelibrary:enable_PLUGIN_MUSIC247E` (named after `<name>`).
- `startScan` runs in the separate scanner process: no event loop, so it uses SyncHTTP (LWP, blocking) and an API timer that sleeps. It logs in with the password and its own Auth (`refresh_token` undef, no-op `on_refresh_token`); it must never write prefs.
- `needsUpdate` runs in the server (called via `Plugin->onlineLibraryNeedsUpdate`) with the normal async sessions; it compares a fingerprint the scanner stored in `Slim::Utils::Cache`.
- Scan loop and needsUpdate logic are pure in LibraryScan.pm (t/15); Importer only wires LMS calls.
- Playlists use `music247e-playlist://` (CONTENT_TYPE `ssp`) so `deleteRemovedTracks` (prefix `music247e://`) doesn't delete them; PlaylistHandler is registered so LMS doesn't treat that URL as a file.
- If any account fails, `deleteRemovedTracks` is skipped so its tracks aren't wiped.

## Secrets and ignored files
- `secrets.txt` (gitignored, `user=`/`pass=`) is for local spike scripts only. Never commit or print it.
- `docs/superpowers/` and `.superpowers/` are gitignored.
- Never log tokens, passwords or signed URLs.

## Live testing gotchas
- The LMS container must map 9000:9000 and 3483 so players can fetch audio.
- squeezelite `-o -` writes unpaced output; never redirect it to a file.
