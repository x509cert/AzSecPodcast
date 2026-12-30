# AzSecPodcast
Files that make up The Azure Security Podcast Site.

EN: https://azuresecuritypodcast.azurewebsites.net/

ES: https://azsecuritypodcast.net/es

## Publishing episodes

Run `.\New-Episode.ps1` in PowerShell 7 on Windows to open the desktop editor. **Ctrl+N** starts a new episode with the next number, today's date and the usual hosts. **Ctrl+F** searches by number, title or byline. Select a result or press Enter to open the first match.

- Enter guests one per line: `Name | LinkedIn URL or slug | X handle`. Both social fields are optional. Use `Name | | handle` for X only.
- Finish the description and optional news sentences in plain text. For older episodes whose introductions don't match the template, the editor shows the original HTML instead. In that mode the byline and show notes are independent: update both if a name changes.
- Paste links one per line as `https://example.com/article Article title`. Edit, reorder or remove lines directly. New episodes get a transcript link automatically. Existing recording links, transcripts and custom list items stay outside this field.
- **Ctrl+S** saves locally to `data\episodes.json` and regenerates the library, episode pages and sitemap. It does not run Git. **Publish to GitHub** is a separate, confirmed commit and push of the saved episode and shared generated files. If you edit several episodes locally, review and publish the changes together using Git.

**Fetch audio on save** looks up the numeric RSS.com ID for the audio URL, duration and transcript availability. It defaults on for new episodes. Turn it off to work offline. Changing the ID removes the previous recording's audio metadata. If the recording isn't available yet, the page keeps the RSS.com player. Run `.\New-Episode.ps1 sync -RefreshAudio` once the recording appears, or to refresh all recordings.

For the original prompts, run `.\New-Episode.ps1 -Console` (the default outside Windows). `.\New-Episode.ps1 edit` still adds one news link in the console. Use `.\New-Episode.ps1 -Help` for command help.

`data\episodes.json` is the source of truth. Keep it newest-first. `guests` contains names and optional LinkedIn links; `hosts` supplies the byline for episodes without guests. An optional `teaser` overrides the summary in the expanded library row. After editing the data or the shared header and sidebar in `index.html`, run `.\New-Episode.ps1 sync` from the repository root. This does not need network access.

Select **Main topics** for subjects the episode covers in depth. Hover over a topic for examples. Use **Attacks & Threats** for what attackers do and **Security Operations** for how defenders detect and respond. Choose **PQC and Cryptography** for how encryption works and **Data Security** for protecting stored or shared data. Select both when the episode covers both. Leave everything unchecked if none apply.

In the console, separate topics with commas. Names, examples and previous labels are case-insensitive and aliases are combined: `machine learning, AI, database, SQL, pqc, quantum` saves `AI`, `Data Security` and `PQC and Cryptography` once each. Use the displayed names, not aliases, when editing JSON directly.

The library shows a filter only after a saved episode uses that topic. **All** includes untagged episodes, and text search works within the selected topic.

Episode 22 (`Never Recorded`) is a read-only placeholder with `"placeholder": true` and an empty date. It counts toward the library total but has no recording and is skipped during audio refresh.

Publish the generated JSON, `episodes\` pages (including the archive and updated neighboring links), and `sitemap.xml` together. Edit the generator rather than individual episode pages. Preview the library using an HTTP server at the repository root, not a `file:` URL. The [episode archive](https://azuresecuritypodcast.azurewebsites.net/episodes/) and native audio controls work without JavaScript.

If the public hostname changes, update `$siteUrl` in `New-Episode.ps1`, `index.html`, `bios.html`, `robots.txt`, and existing player homepage links in `data\episodes.json` before running `sync`.
