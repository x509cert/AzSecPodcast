# AzSecPodcast
Files that make up The Azure Security Podcast Site.

EN: https://azuresecuritypodcast.azurewebsites.net/

ES: https://azsecuritypodcast.net/es

## Publishing episodes

Run `.\New-Episode.ps1` to add an episode, or `.\New-Episode.ps1 edit` to add a news link. After editing `data\episodes.json` directly, keep it newest-first and run `.\New-Episode.ps1 sync` from the repository root.

Publish the generated JSON, `episodes\` pages (including the archive and updated neighboring links), and `sitemap.xml` together. Edit the generator rather than individual episode pages. The [episode archive](https://azuresecuritypodcast.azurewebsites.net/episodes/) works without JavaScript.

If the public hostname changes, update `$siteUrl` in `New-Episode.ps1`, `index.html`, `bios.html`, `robots.txt`, and existing player homepage links in `data\episodes.json` before running `sync`.
