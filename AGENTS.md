# AGENTS.md

## Commands
- Tests (no LMS needed): `prove -Ilib -It/lib t`
- LMS compile check (plain `perl -c` fails: XS mismatch, `main::` constants): `tools/lms-compile-check.sh` runs inside the `lmscommunity/lyrionmusicserver` image; see README for the docker command.
- Package: `scripts/build.sh <version>` (tests, install.xml version, zip, SHA1, repo.xml). Zip is gitignored; never commit it.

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

## Secrets and ignored files
- `secrets.txt` (gitignored, `user=`/`pass=`) is for local spike scripts only. Never commit or print it.
- `docs/superpowers/` and `.superpowers/` are gitignored.
- Never log tokens, passwords or signed URLs.

## Live testing gotchas
- The LMS container must map 9000:9000 and 3483 so players can fetch audio.
- squeezelite `-o -` writes unpaced output; never redirect it to a file.
