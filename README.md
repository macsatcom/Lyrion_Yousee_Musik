# YouSee/Telmore Musik for Lyrion Music Server

![Downloads](https://img.shields.io/github/downloads/macsatcom/Lyrion_Yousee_Musik/total)

A Lyrion Music Server (LMS) plugin that lets you search, browse and stream **YouSee Musik** and **Telmore Musik** (both powered by 24/7 Entertainment, "247e") on your Squeezebox-compatible players.

> **Unofficial — not affiliated with YouSee, Telmore or 24/7 Entertainment.** You need your own valid subscription.

## Prerequisites
- Lyrion Music Server 8.0 or newer. Nothing else: no extra plugins, no ffmpeg, no binaries.

## Install
1. In LMS go to **Settings → Plugins**.
2. Under **Additional repositories** add:
   `https://github.com/macsatcom/Lyrion_Yousee_Musik/releases/latest/download/repo.xml`
3. Apply, tick **YouSee/Telmore Musik**, apply again and restart LMS.

## Accounts
Open **Settings → Plugins**, find *YouSee/Telmore Musik* and click its **Settings** link (also reachable via the plugin dropdown under Settings → Advanced).
- Account passwords are stored in plain text in the LMS prefs file (normal for LMS plugins).
- You can add several accounts. For each: service (YouSee or Telmore), username, password and quality (320 or 192 kbps).
- Use the "add" row and press Save; the plugin test-logs in and shows the status next to the account.
- With more than one account, each player chooses its account via **Select account** in the plugin menu.
- **Telmore is experimental.**

## Library integration
Your saved albums, artists and playlists can be imported into Lyrion's own music library (LMS 8.0+), like Spotty does for Spotify.
- Turn it on under Settings → Online Music Library ("YouSee/Telmore Musik").
- In the plugin's settings, each account has an "Include in Lyrion's library" checkbox (on by default).
- Start a rescan (Settings → Basic Settings → Rescan → Online music library, or a full rescan). Lyrion also checks for library changes regularly and rescans by itself.
- Albums, artists and playlists appear in Lyrion's normal browse menus; playlists are named "YouSee Musik: …". Saved single tracks are not imported. Tracks that can't be streamed are skipped.
- Each scan logs in with your password (it never touches the saved login token). Telmore is experimental here too.

## Troubleshooting
- Login errors are shown as the account status in the settings page.
- Enable debug logging for category `plugin.music247e` (Settings → Advanced → Logging). Passwords, tokens and signed URLs are never logged.
- Running LMS in Docker: the player fetches audio from LMS, so it must be able to reach LMS on port 9000 (and 3483 for the player protocol).
- Login works by scraping the providers' web pages, so it can break if they change them.

## Dansk resumé
Plugin til Lyrion Music Server, der giver adgang til YouSee Musik og Telmore Musik: søg, gennemse og afspil. Uofficielt og ikke tilknyttet YouSee, Telmore eller 24/7 Entertainment. Kræver LMS 8.0 eller nyere. Tilføj repo-URL'en ovenfor under Indstillinger → Plugins → Yderligere repositories, og tilføj dine konti under plugin'ets indstillinger. Telmore er eksperimentel.

## Development
- Tests (no LMS needed): `prove -Ilib -It/lib t`
- Compile check inside the LMS Docker image: `docker run --rm -v $PWD/lib/Plugins/Music247e:/plug/Plugins/Music247e:ro -v $PWD/tools:/chk:ro --entrypoint sh lmscommunity/lyrionmusicserver:stable /chk/lms-compile-check.sh`
- Package: `scripts/build.sh <version>` (runs tests, writes `build/Music247e-<version>.zip` and `build/repo.xml` from `repo.xml.in`, prints SHA1; tracked files are not modified).

## Releasing
1. Add a `## <version>` section to `CHANGELOG.md` and commit.
2. Tag and push: `git tag plugin-v<version> && git push origin plugin-v<version>`.
3. The `Release` workflow runs tests and the LMS compile check, builds the zip and `repo.xml`, and publishes a GitHub release. Users get it via the `releases/latest/download/repo.xml` URL.

## License
GPL-2.0, see `LICENSE`.
