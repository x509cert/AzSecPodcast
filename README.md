# AzSecPodcast
Files that make up The Azure Security Podcast Site.

EN: https://azuresecuritypodcast.azurewebsites.net/

ES: https://azsecuritypodcast.net/es

## Publishing episodes

Run `.\New-Episode.ps1` in PowerShell 7 to add an episode, or `.\New-Episode.ps1 edit` to add a news link. The script uses the numeric RSS.com ID to look up the audio URL, duration in seconds and transcript availability. If the feed does not contain the episode yet, the episode page keeps the RSS.com player. Run `.\New-Episode.ps1 sync -RefreshAudio` once the recording appears, or to refresh existing recordings from the feed.

`data\episodes.json` is the source of truth. Keep it newest-first. `guests` contains names and optional LinkedIn links; `hosts` supplies the byline for episodes without guests. An optional `teaser` overrides the summary in the expanded library row. After editing the data or the shared header and sidebar in `index.html`, run `.\New-Episode.ps1 sync` from the repository root. This does not need network access.

At the **Main topics** prompt, enter one or more of `AI`, `Cryptography`, `Identity`, and `Zero Trust`, separated by commas. Choose topics the episode covers in depth, not passing mentions. Leave it blank if none apply. To retag an existing episode, edit its optional `"topics": ["AI", "Identity"]` array and run `sync`. The library builds its topic buttons from these tags. **All** includes untagged episodes, and text search works within the selected topic.

Episode 22 (`Never Recorded`) is a numbered placeholder with `"placeholder": true` and an empty date. It counts toward the library total but has no recording and is skipped during audio refresh.

Publish the generated JSON, `episodes\` pages (including the archive and updated neighboring links), and `sitemap.xml` together. Edit the generator rather than individual episode pages. Preview the library using an HTTP server at the repository root, not a `file:` URL. The [episode archive](https://azuresecuritypodcast.azurewebsites.net/episodes/) and native audio controls work without JavaScript.

If the public hostname changes, update `$siteUrl` in `New-Episode.ps1`, `index.html`, `bios.html`, `robots.txt`, and existing player homepage links in `data\episodes.json` before running `sync`.
