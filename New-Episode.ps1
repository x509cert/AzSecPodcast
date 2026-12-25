<#
.SYNOPSIS
    Adds a new episode to the Azure Security Podcast.

.DESCRIPTION
    Prompts for episode details (number, date, title, guest, description,
    RSS ID, and links), then can prepend the episode to data\episodes.json
    and optionally commit and push the generated episode files to GitHub.
    The script also refreshes data\episodes-index.json and data\EpisodeNNN.json
    files used by the site for lazy-loading episode content.

    Pass the optional edit argument to add one news link to an existing
    episode in data\episodes.json, or sync to regenerate episode data,
    episode pages, the all-episodes page and sitemap.xml.

.EXAMPLE
    .\New-Episode.ps1

.EXAMPLE
    .\New-Episode.ps1 edit

.EXAMPLE
    .\New-Episode.ps1 sync
#>

param(
    [ValidateSet("edit", "sync")]
    [string]$Mode,

    [switch]$Help
)

if ($Help) {
    Get-Help $MyInvocation.MyCommand.Path -Detailed
    return
}

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $MyInvocation.MyCommand.Path

# Public address used for canonical URLs, social metadata and sitemap.xml.
# index.html, bios.html and robots.txt carry the same address by hand.
$siteUrl = "https://azuresecuritypodcast.azurewebsites.net"
$feedUrl = "https://media.rss.com/azsecpodcast/feed.xml"

function Read-RequiredValue {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Prompt,

        [string]$DefaultValue
    )

    $displayPrompt = if ($DefaultValue) { "$Prompt [$DefaultValue]" } else { $Prompt }
    $value = Read-Host $displayPrompt
    if (-not $value -and $DefaultValue) { return $DefaultValue }
    if (-not $value) {
        Write-Host "$Prompt is required." -ForegroundColor Red
        return $null
    }
    return $value
}

function ConvertTo-HtmlAttributeValue {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Value
    )

    return [System.Net.WebUtility]::HtmlEncode($Value)
}

function Test-HttpUrl {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Value
    )

    if ([string]::IsNullOrWhiteSpace($Value) -or $Value -match '\s') {
        return $false
    }

    $uri = $null
    return [System.Uri]::TryCreate($Value, [System.UriKind]::Absolute, [ref]$uri) -and
        $uri.Scheme -in @("http", "https") -and
        -not [string]::IsNullOrWhiteSpace($uri.Host)
}

function Test-ContainsUrl {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Value
    )

    return $Value -match '(?i)(?:https?://|www\.)\S+'
}

function Read-RequiredHttpUrl {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Prompt
    )

    while ($true) {
        $value = Read-Host $Prompt
        if ([string]::IsNullOrWhiteSpace($value)) {
            Write-Host "$Prompt is required." -ForegroundColor Red
            continue
        }

        $value = $value.Trim()
        if (-not (Test-HttpUrl -Value $value)) {
            Write-Host "Enter one complete HTTP or HTTPS URL with no spaces." -ForegroundColor Red
            continue
        }

        return $value
    }
}

function Read-RequiredLinkTitle {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Prompt
    )

    while ($true) {
        $value = Read-Host $Prompt
        if ([string]::IsNullOrWhiteSpace($value)) {
            Write-Host "A title is required." -ForegroundColor Red
            continue
        }

        $value = $value.Trim()
        if (Test-ContainsUrl -Value $value) {
            Write-Host "The title must not contain another URL." -ForegroundColor Red
            continue
        }

        return $value
    }
}

function Get-EpisodeFileName {
    param(
        [Parameter(Mandatory = $true)]
        [int]$EpisodeNumber
    )

    $pad = if ($EpisodeNumber -ge 100) { '{0:D4}' -f $EpisodeNumber } else { '{0:D3}' -f $EpisodeNumber }
    return "Episode$pad.json"
}

function Get-EpisodePageName {
    param(
        [Parameter(Mandatory = $true)]
        [int]$EpisodeNumber
    )

    return [System.IO.Path]::ChangeExtension((Get-EpisodeFileName -EpisodeNumber $EpisodeNumber), ".html")
}

function Publish-EpisodeToGitHub {
    param(
        [Parameter(Mandatory = $true)]
        [int]$EpisodeNumber,

        [Parameter(Mandatory = $true)]
        [string]$EpisodeTitle,

        [string]$GuestNames
    )

    $publish = Read-Host "Commit and push this episode to GitHub? (y/N)"
    if ($publish -ne 'y' -and $publish -ne 'Y') {
        Write-Host "Changes were not committed or pushed." -ForegroundColor Yellow
        return
    }

    if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
        Write-Host "Git is required to commit and push the episode." -ForegroundColor Red
        return
    }

    & git -C $repoRoot rev-parse --is-inside-work-tree *> $null
    if ($LASTEXITCODE -ne 0) {
        Write-Host "$repoRoot is not a Git repository." -ForegroundColor Red
        return
    }

    $episodeFileName = Get-EpisodeFileName -EpisodeNumber $EpisodeNumber
    $episodePageName = Get-EpisodePageName -EpisodeNumber $EpisodeNumber
    $episodePaths = @(
        "data\episodes.json"
        "data\episodes-index.json"
        "data\$episodeFileName"
        "episodes\$episodePageName"
        "episodes\index.html"
        "sitemap.xml"
    )

    # The neighbouring pages link to this episode, so they change with it.
    $indexJson = Get-Content (Join-Path $repoRoot "data\episodes-index.json") -Raw -Encoding utf8 | ConvertFrom-Json
    $numbers = @($indexJson.episodes | ForEach-Object { [int]$_.number })
    $position = [array]::IndexOf($numbers, $EpisodeNumber)
    foreach ($neighbour in @(($position - 1), ($position + 1))) {
        if ($position -ge 0 -and $neighbour -ge 0 -and $neighbour -lt $numbers.Count) {
            $episodePaths += "episodes\$(Get-EpisodePageName -EpisodeNumber $numbers[$neighbour])"
        }
    }

    $gitArguments = @("-C", $repoRoot, "add", "--") + $episodePaths
    & git @gitArguments
    if ($LASTEXITCODE -ne 0) {
        Write-Host "Unable to stage the episode files." -ForegroundColor Red
        return
    }

    $diffArguments = @("-C", $repoRoot, "diff", "--cached", "--quiet", "--") + $episodePaths
    & git @diffArguments
    if ($LASTEXITCODE -eq 0) {
        Write-Host "There are no episode changes to commit or push." -ForegroundColor Yellow
        return
    }
    if ($LASTEXITCODE -ne 1) {
        Write-Host "Unable to inspect the staged episode files." -ForegroundColor Red
        return
    }

    $commitTitle = "Episode $EpisodeNumber - $EpisodeTitle"
    if (-not [string]::IsNullOrWhiteSpace($GuestNames)) {
        $commitTitle += " with $GuestNames"
    }

    $commitArguments = @("-C", $repoRoot, "commit", "-m", $commitTitle, "--") + $episodePaths
    & git @commitArguments
    if ($LASTEXITCODE -ne 0) {
        Write-Host "Unable to commit the episode files." -ForegroundColor Red
        return
    }

    & git -C $repoRoot push
    if ($LASTEXITCODE -ne 0) {
        Write-Host "The episode was committed, but the push failed. Run 'git push' after resolving the error." -ForegroundColor Red
        return
    }

    Write-Host "✓ Committed and pushed: $commitTitle" -ForegroundColor Green
}

function Get-EpisodeSummary {
    # Plain-text summary for meta descriptions: the prose before the player/links.
    param(
        [Parameter(Mandatory = $true)]
        [string]$ContentHtml,

        [int]$MaxLength = 190
    )

    $intro = [regex]::Split($ContentHtml, '(?i)<span class="podcast-player-wrap"|<iframe|<h5')[0]
    $text = [System.Net.WebUtility]::HtmlDecode(($intro -replace '<[^>]+>', ' '))
    $text = $text -replace '\(\s*\)', ' '              # parens left behind by icon-only links
    $text = $text -replace ',?\s+https?://\S+?(?=[.!?]?(?:\s|$))', ''
    $text = ($text -replace '\s+', ' ') -replace '\s+([.,;:!?)])', '$1'
    $text = $text.Trim() -creplace '^In this episode (?=[A-Z])', ''

    if ($text.Length -le $MaxLength) { return $text }

    # Prefer a complete sentence to a clipped fragment of the next news item.
    $sentence = [regex]::Match($text.Substring(0, $MaxLength), '^.{65,}[.!?](?=\s)')
    if ($sentence.Success) { return $sentence.Value }

    $cut = $text.LastIndexOf(' ', $MaxLength - 3)
    if ($cut -lt 1) { $cut = $MaxLength - 3 }
    return $text.Substring(0, $cut).TrimEnd(' ', ',', ';', ':', '-', '.') + '...'
}

function Get-EpisodeIsoDate {
    # Returns yyyy-MM-dd, or $null when the display date cannot be parsed.
    param(
        [Parameter(Mandatory = $true)]
        [string]$DisplayDate
    )

    $parsed = [datetime]::MinValue
    $normalized = $DisplayDate -replace '(\d+)(st|nd|rd|th)\b', '$1'
    $culture = [System.Globalization.CultureInfo]::InvariantCulture
    if ([datetime]::TryParse($normalized, $culture, [System.Globalization.DateTimeStyles]::None, [ref]$parsed)) {
        return $parsed.ToString("yyyy-MM-dd", $culture)
    }

    Write-Warning "Could not parse episode date '$DisplayDate'; it is omitted from structured data."
    return $null
}

function Write-SitePage {
    # Shared shell (metadata, header) for the generated pages under episodes\.
    param(
        [Parameter(Mandatory = $true)] [string]$FileName,
        [Parameter(Mandatory = $true)] [string]$Url,
        [Parameter(Mandatory = $true)] [string]$Title,
        [Parameter(Mandatory = $true)] [string]$Description,
        [Parameter(Mandatory = $true)] [string]$OpenGraphType,
        [Parameter(Mandatory = $true)] [object]$StructuredData,
        [Parameter(Mandatory = $true)] [string]$BodyHtml
    )

    $pageDirectory = Join-Path $repoRoot "episodes"
    if (-not (Test-Path $pageDirectory)) {
        New-Item -ItemType Directory -Path $pageDirectory | Out-Null
    }

    $encodedTitle = [System.Net.WebUtility]::HtmlEncode($Title)
    $encodedDescription = [System.Net.WebUtility]::HtmlEncode($Description)
    # Escape "<" so episode text can never close the script element.
    $jsonLd = ($StructuredData | ConvertTo-Json -Depth 10 -Compress).Replace('<', '\u003c')

    $pageHtml = @"
<!DOCTYPE html>
<html lang="en">
<head>
   <meta charset="utf-8">
   <meta name="viewport" content="width=device-width, initial-scale=1">
   <title>$encodedTitle</title>
   <meta name="description" content="$encodedDescription">
   <meta property="og:site_name" content="The Azure Security Podcast">
   <meta property="og:title" content="$encodedTitle">
   <meta property="og:description" content="$encodedDescription">
   <meta property="og:type" content="$OpenGraphType">
   <meta property="og:url" content="$Url">
   <meta property="og:image" content="$siteUrl/images/Logo2.png">
   <meta property="og:image:alt" content="The Azure Security Podcast logo">
   <meta name="twitter:card" content="summary">
   <meta name="twitter:site" content="@AzureSecPod">
   <meta name="twitter:title" content="$encodedTitle">
   <meta name="twitter:description" content="$encodedDescription">
   <meta name="twitter:image" content="$siteUrl/images/Logo2.png">
   <meta name="twitter:image:alt" content="The Azure Security Podcast logo">
   <link rel="canonical" href="$Url">
   <link rel="alternate" type="application/rss+xml" title="The Azure Security Podcast RSS Feed" href="$feedUrl">
   <link rel="preconnect" href="https://cdnjs.cloudflare.com" crossorigin>
   <link rel="preconnect" href="https://player.rss.com" crossorigin>
   <link rel="stylesheet" href="https://cdnjs.cloudflare.com/ajax/libs/font-awesome/7.0.0/css/all.min.css" crossorigin>
   <link rel="stylesheet" href="../css/styles.css?v=8">
   <link rel="shortcut icon" href="../images/favicon-aznew.ico">
   <script type="application/ld+json">$jsonLd</script>
</head>
<body>
   <section id="hero">
      <div class="row">
         <div class="twelve columns">
            <div class="hero-text">
               <p class="site-title"><a href="../">The Azure Security Podcast</a></p>
            </div>
         </div>
      </div>
   </section>
   <main>
      <section id="features">
$BodyHtml
      </section>
   </main>
</body>
</html>
"@

    Set-Content (Join-Path $pageDirectory $FileName) -Value $pageHtml -Encoding utf8
}

function Write-EpisodeLinkPage {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Episode,

        [object]$OlderEpisode,

        [object]$NewerEpisode
    )

    $episodeNumber = [int]$Episode.number
    $pageFileName = Get-EpisodePageName -EpisodeNumber $episodeNumber
    $pad = if ($episodeNumber -ge 100) { '{0:D4}' -f $episodeNumber } else { '{0:D3}' -f $episodeNumber }
    $anchorId = "ep$pad"
    $episodeTitle = [System.Net.WebUtility]::HtmlEncode([string]$Episode.title)
    $episodeDate = [System.Net.WebUtility]::HtmlEncode([string]$Episode.date)
    $episodeUrl = "$siteUrl/episodes/$pageFileName"
    $homepageUrl = "../#$anchorId"
    $summary = Get-EpisodeSummary -ContentHtml ([string]$Episode.contentHtml)
    if (-not $summary) { $summary = "Episode ${episodeNumber} of The Azure Security Podcast: $($Episode.title)" }

    # contentHtml is written relative to the home page; these pages live one level down.
    $episodeContent = [string]$Episode.contentHtml -replace '(?i)\b(src|href)=(["''])(?=(?:images|misc)/)', '$1=$2../'

    $structuredData = [ordered]@{
        "@context"    = "https://schema.org"
        "@type"       = "PodcastEpisode"
        name          = [string]$Episode.title
        url           = $episodeUrl
        episodeNumber = $episodeNumber
        description   = $summary
        image         = "$siteUrl/images/Logo2.png"
        inLanguage    = "en"
    }
    $isoDate = Get-EpisodeIsoDate -DisplayDate ([string]$Episode.date)
    if ($isoDate) {
        $structuredData.datePublished = $isoDate
        $episodeDate = "<time datetime=""$isoDate"">$episodeDate</time>"
    }
    $player = [regex]::Match($episodeContent, 'https://player\.rss\.com/azsecpodcast/(\d+)')
    if ($player.Success) {
        $structuredData.associatedMedia = [ordered]@{ "@type" = "AudioObject"; embedUrl = $player.Value }
        $structuredData.sameAs = "https://rss.com/podcasts/azsecpodcast/$($player.Groups[1].Value)/"
    } elseif ($episodeContent -match 'https://rss\.com/podcasts/azsecpodcast/\d+') {
        # Early episodes link directly to the recording instead of embedding a player.
        $structuredData.sameAs = "$($Matches[0])/"
    }
    $structuredData.partOfSeries = [ordered]@{
        "@type" = "PodcastSeries"
        "@id"   = "$siteUrl/#series"
        name    = "The Azure Security Podcast"
        url     = "$siteUrl/"
        webFeed = $feedUrl
    }

    $navLinks = @()
    if ($OlderEpisode) {
        $navLinks += "<a rel=""prev"" href=""$(Get-EpisodePageName -EpisodeNumber $OlderEpisode.number)"">&larr; Episode $($OlderEpisode.number): $([System.Net.WebUtility]::HtmlEncode([string]$OlderEpisode.title))</a>"
    }
    $navLinks += '<a href="./">All episodes</a>'
    if ($NewerEpisode) {
        $navLinks += "<a rel=""next"" href=""$(Get-EpisodePageName -EpisodeNumber $NewerEpisode.number)"">Episode $($NewerEpisode.number): $([System.Net.WebUtility]::HtmlEncode([string]$NewerEpisode.title)) &rarr;</a>"
    }
    $navHtml = $navLinks -join "$([Environment]::NewLine)                     "

    $bodyHtml = @"
         <article>
            <div class="row add-bottom">
               <div class="nine columns offset-2">
                  <h1 class="Heading">
                     <span style="font-weight:bold">Episode $episodeNumber</span> - $episodeDate - [$episodeTitle]
                     <a href="$homepageUrl" aria-label="View episode $episodeNumber on the podcast homepage" title="View this episode on the podcast homepage"><i class="fa-solid fa-link" style="font-size: 0.8em; color: #666;"></i></a>
                  </h1>
                  <div class="EpisodeContent">
$episodeContent
                  </div>
                  <nav class="episode-nav" aria-label="More episodes">
                     $navHtml
                  </nav>
               </div>
            </div>
         </article>
"@

    Write-SitePage -FileName $pageFileName -Url $episodeUrl -OpenGraphType "article" -Title "Episode ${episodeNumber}: $($Episode.title) - The Azure Security Podcast" -Description $summary -StructuredData $structuredData -BodyHtml $bodyHtml
}

function Write-EpisodeListPage {
    # Static, crawlable list of every episode (the home page list is rendered by ui.js).
    param(
        [Parameter(Mandatory = $true)]
        [object[]]$Episodes
    )

    $items = foreach ($episode in $Episodes) {
        $title = [System.Net.WebUtility]::HtmlEncode([string]$episode.title)
        $date = [System.Net.WebUtility]::HtmlEncode([string]$episode.date)
        "                     <li><a href=""$(Get-EpisodePageName -EpisodeNumber $episode.number)"">Episode $($episode.number): $title</a> - $date</li>"
    }
    $itemsHtml = $items -join [Environment]::NewLine

    $bodyHtml = @"
         <div class="row add-bottom">
            <div class="nine columns offset-2">
               <h1 class="Heading">All Episodes</h1>
               <ul>
$itemsHtml
               </ul>
            </div>
         </div>
"@

    $url = "$siteUrl/episodes/"
    $description = "Every episode of The Azure Security Podcast: Microsoft Azure security news and interviews on identity, Zero Trust, Sentinel, Defender, AI, cryptography and more."
    $structuredData = [ordered]@{
        "@context"  = "https://schema.org"
        "@type"     = "CollectionPage"
        name        = "All Episodes - The Azure Security Podcast"
        url         = $url
        description = $description
    }

    Write-SitePage -FileName "index.html" -Url $url -OpenGraphType "website" -Title "All Episodes - The Azure Security Podcast" -Description $description -StructuredData $structuredData -BodyHtml $bodyHtml
}

function Write-Sitemap {
    param(
        [Parameter(Mandatory = $true)]
        [object[]]$Episodes
    )

    $urls = @("$siteUrl/", "$siteUrl/bios.html", "$siteUrl/episodes/")
    $urls += foreach ($episode in $Episodes) { "$siteUrl/episodes/$(Get-EpisodePageName -EpisodeNumber $episode.number)" }

    $lines = @('<?xml version="1.0" encoding="UTF-8"?>', '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">')
    $lines += foreach ($url in $urls) { "  <url><loc>$url</loc></url>" }
    $lines += '</urlset>'

    Set-Content (Join-Path $repoRoot "sitemap.xml") -Value $lines -Encoding utf8
}

function Sync-EpisodeDataFiles {
    $dataPath = Join-Path $repoRoot "data"
    $jsonPath = Join-Path $dataPath "episodes.json"
    $indexPath = Join-Path $dataPath "episodes-index.json"
    $json = Get-Content $jsonPath -Raw -Encoding utf8 | ConvertFrom-Json
    $episodes = @($json.episodes)

    $indexEpisodes = for ($i = 0; $i -lt $episodes.Count; $i++) {
        $episode = $episodes[$i]
        $episodeNumber = [int]$episode.number
        $episodeFileName = Get-EpisodeFileName -EpisodeNumber $episodeNumber
        $episode | ConvertTo-Json -Depth 10 | Set-Content (Join-Path $dataPath $episodeFileName) -Encoding utf8

        # episodes.json is newest-first
        $newerEpisode = if ($i -gt 0) { $episodes[$i - 1] } else { $null }
        $olderEpisode = if ($i -lt $episodes.Count - 1) { $episodes[$i + 1] } else { $null }
        Write-EpisodeLinkPage -Episode $episode -OlderEpisode $olderEpisode -NewerEpisode $newerEpisode

        [PSCustomObject]@{
            number = $episodeNumber
            date   = $episode.date
            title  = $episode.title
            file   = $episodeFileName
        }
    }

    [PSCustomObject]@{ episodes = @($indexEpisodes) } | ConvertTo-Json -Depth 10 | Set-Content $indexPath -Encoding utf8
    Write-EpisodeListPage -Episodes $episodes
    Write-Sitemap -Episodes $episodes
}

function Add-NewsItemToEpisodesJson {
    $jsonPath = Join-Path $repoRoot "data\episodes.json"
    $json = Get-Content $jsonPath -Raw -Encoding utf8 | ConvertFrom-Json
    $episodes = @($json.episodes)

    if ($episodes.Count -eq 0) {
        Write-Host "No episodes found in $jsonPath." -ForegroundColor Red
        return
    }

    Write-Host ""
    Write-Host "╔══════════════════════════════════════════╗" -ForegroundColor Cyan
    Write-Host "║       Add Azure Security News Item       ║" -ForegroundColor Cyan
    Write-Host "╚══════════════════════════════════════════╝" -ForegroundColor Cyan
    Write-Host ""

    $defaultEpisodeNumber = [string]$episodes[0].number
    $episodeNumberInput = Read-RequiredValue -Prompt "Episode number" -DefaultValue $defaultEpisodeNumber
    if (-not $episodeNumberInput) { return }
    $episodeNumber = [int]$episodeNumberInput

    $episodeIndex = -1
    for ($i = 0; $i -lt $episodes.Count; $i++) {
        if ([int]$episodes[$i].number -eq $episodeNumber) {
            $episodeIndex = $i
            break
        }
    }

    if ($episodeIndex -lt 0) {
        Write-Host "Episode $episodeNumber was not found in $jsonPath." -ForegroundColor Red
        return
    }

    $episode = $episodes[$episodeIndex]
    Write-Host "Adding news item to episode $($episode.number): $($episode.title)" -ForegroundColor Yellow
    Write-Host ""

    $url = Read-RequiredHttpUrl -Prompt "News item URL"
    $title = Read-RequiredLinkTitle -Prompt "News item title"

    $encodedUrl = ConvertTo-HtmlAttributeValue -Value $url
    $encodedTitle = [System.Net.WebUtility]::HtmlEncode($title)
    $newListItem = "                     <li><a target=`"_blank`" rel=`"noreferrer`" href=`"$encodedUrl`">$encodedTitle</a></li>"

    $contentHtml = [string]$episode.contentHtml
    $closingListMatches = [System.Text.RegularExpressions.Regex]::Matches($contentHtml, "(?im)^[ \t]*</ul>")
    if ($closingListMatches.Count -eq 0) {
        Write-Host "Episode $episodeNumber does not contain a Links list ending with </ul>." -ForegroundColor Red
        return
    }
    $closingListIndex = $closingListMatches[$closingListMatches.Count - 1].Index

    $lineBreak = if ($contentHtml.Contains("`r`n")) { "`r`n" } else { "`n" }
    $updatedContentHtml = $contentHtml.Insert($closingListIndex, "$newListItem$lineBreak")
    $episodes[$episodeIndex].contentHtml = $updatedContentHtml

    [PSCustomObject]@{ episodes = $episodes } | ConvertTo-Json -Depth 10 | Set-Content $jsonPath -Encoding utf8
    Sync-EpisodeDataFiles

    Write-Host ""
    Write-Host "✓ Added news item to data\episodes.json and refreshed lazy-load data files" -ForegroundColor Green
}

if ($Mode -eq "sync") {
    Sync-EpisodeDataFiles
    Write-Host "Refreshed lazy-load data files, episode pages and sitemap.xml." -ForegroundColor Green
    return
}

if ($Mode -eq "edit") {
    Add-NewsItemToEpisodesJson
    return
}

# ── Prompt for episode metadata ─────────────────────────────────────
Write-Host ""
Write-Host "╔══════════════════════════════════════════╗" -ForegroundColor Cyan
Write-Host "║   New Azure Security Podcast Episode     ║" -ForegroundColor Cyan
Write-Host "╚══════════════════════════════════════════╝" -ForegroundColor Cyan
Write-Host ""

$defaultNumber = ""
$numberInput = Read-Host "Episode number"
if (-not $numberInput) { Write-Host "Episode number is required." -ForegroundColor Red; return }
$episodeNumber = [int]$numberInput

$defaultDate = (Get-Date).ToString("MMMM d, yyyy", [System.Globalization.CultureInfo]::InvariantCulture)
# Add ordinal suffix
$day = (Get-Date).Day
$suffix = switch ($day) {
    {$_ -in 1,21,31} { "st" }
    {$_ -in 2,22}    { "nd" }
    {$_ -in 3,23}    { "rd" }
    default           { "th" }
}
$defaultDate = (Get-Date).ToString("MMMM ", [System.Globalization.CultureInfo]::InvariantCulture) + "$day$suffix, " + (Get-Date).ToString("yyyy")
$dateInput = Read-Host "Date [$defaultDate]"
$episodeDate = if ($dateInput) { $dateInput } else { $defaultDate }

$episodeTitle = Read-Host "Episode title"
if (-not $episodeTitle) { Write-Host "Title is required." -ForegroundColor Red; return }

# ── Hosts ────────────────────────────────────────────────────────────
Write-Host ""
Write-Host "── Which hosts are on this episode? ──" -ForegroundColor Yellow
$allHosts = @(
    @{ Name = "Michael"; Default = "Y" },
    @{ Name = "Sarah";   Default = "Y" },
    @{ Name = "Mark";    Default = "Y" },
    @{ Name = "Gladys";  Default = "N" }
)
$selectedHosts = @()
foreach ($h in $allHosts) {
    $prompt = if ($h.Default -eq "Y") { "  $($h.Name)? (Y/n)" } else { "  $($h.Name)? (y/N)" }
    $yn = Read-Host $prompt
    if ($h.Default -eq "Y") {
        if ($yn -ne 'n' -and $yn -ne 'N') { $selectedHosts += $h.Name }
    } else {
        if ($yn -eq 'y' -or $yn -eq 'Y') { $selectedHosts += $h.Name }
    }
}

if ($selectedHosts.Count -eq 0) {
    Write-Host "At least one host is required." -ForegroundColor Red; return
}

# Format host names: "Michael", "Michael and Sarah", "Michael, Sarah and Mark"
if ($selectedHosts.Count -eq 1) {
    $hostString = $selectedHosts[0]
} else {
    $hostString = ($selectedHosts[0..($selectedHosts.Count - 2)] -join ", ") + " and " + $selectedHosts[-1]
}

# ── Guests (optional, one or more) ──────────────────────────────────
Write-Host ""
Write-Host "── Guests (blank name to finish) ──" -ForegroundColor Yellow
$guests = @()
while ($true) {
    $gName = Read-Host "Guest name (blank to finish)"
    if (-not $gName) { break }
    $defaultLinkedIn = "https://linkedin.com/in/"
    $gLinkedInInput = Read-Host "  LinkedIn URL for $gName [$defaultLinkedIn]"
    $gLinkedIn = if ($gLinkedInInput) { $gLinkedInInput } else { "" }
    if ($gLinkedIn -and -not $gLinkedIn.StartsWith("http")) {
        $gLinkedIn = "https://linkedin.com/in/$gLinkedIn"
    }
    # If they just hit enter on the default, skip it (empty means no LinkedIn)
    if ($gLinkedIn -eq "https://linkedin.com/in/") { $gLinkedIn = "" }
    $gTwitter  = Read-Host "  Twitter/X handle for $gName (without @, or blank)"
    $guests += @{ name = $gName; linkedin = $gLinkedIn; twitter = $gTwitter }
    Write-Host "  ✓ Added guest: $gName" -ForegroundColor Green
}

# ── Episode description ─────────────────────────────────────────────
Write-Host ""
if ($guests.Count -gt 0) {
    $guestNames = @($guests | ForEach-Object { $_.name })
    if ($guestNames.Count -eq 1) {
        $guestString = $guestNames[0]
    } else {
        $guestString = ($guestNames[0..($guestNames.Count - 2)] -join ", ") + " and " + $guestNames[-1]
    }
    Write-Host "Description will start with: In this episode $hostString talk with $guestString about..." -ForegroundColor DarkGray
} else {
    Write-Host "Description will start with: In this episode $hostString talk about..." -ForegroundColor DarkGray
}
$descriptionRest = Read-Host "...finish the sentence"
Write-Host "The news section will start with: 'We also discuss Azure Security news about...'" -ForegroundColor DarkGray
$newsDescription = Read-Host "...finish the sentence (or blank to skip)"

# ── RSS.com info ────────────────────────────────────────────────────
Write-Host ""
Write-Host "── RSS.com details ──" -ForegroundColor Yellow
$rssId = Read-Host "RSS.com episode ID (the number from the URL)"
# Default short name: first word of each significant title word, no spaces
$defaultShortName = ($episodeTitle -split '\s+' | Where-Object { $_.Length -gt 2 } | ForEach-Object { $_ -replace '[^a-zA-Z0-9]','' } | Select-Object -First 3) -join ''
if (-not $defaultShortName) { $defaultShortName = "Ep$episodeNumber" }
$rssShortNameInput = Read-Host "RSS.com short name [$defaultShortName]"
$rssShortName = if ($rssShortNameInput) { $rssShortNameInput } else { $defaultShortName }

# ── Links ───────────────────────────────────────────────────────────
Write-Host ""
Write-Host "── Links (enter one per line, blank line to finish) ──" -ForegroundColor Yellow
Write-Host "  Format: URL then text, separated by a space"
Write-Host "  Example: https://example.com/article Article Title Here"
Write-Host ""

$links = @()
while ($true) {
    $linkInput = Read-Host "Link (blank to finish)"
    if ([string]::IsNullOrWhiteSpace($linkInput)) { break }

    $linkMatch = [System.Text.RegularExpressions.Regex]::Match($linkInput, '^\s*(\S+)\s+(.+?)\s*$')
    if (-not $linkMatch.Success) {
        Write-Host "Enter both a URL and a title, separated by a space." -ForegroundColor Red
        continue
    }

    $url = $linkMatch.Groups[1].Value
    $text = $linkMatch.Groups[2].Value
    if (-not (Test-HttpUrl -Value $url)) {
        Write-Host "The first value must be one complete HTTP or HTTPS URL." -ForegroundColor Red
        continue
    }
    if (Test-ContainsUrl -Value $text) {
        Write-Host "Only the first value may be a URL; the title must not contain a URL." -ForegroundColor Red
        continue
    }

    $links += @{ url = $url; text = $text }
    Write-Host "  ✓ Added: $text" -ForegroundColor Green
}

# ── Build contentHtml ───────────────────────────────────────────────
$sb = [System.Text.StringBuilder]::new()

# Opening sentence with hosts + guests, social links inline after each name
if ($guests.Count -gt 0) {
    $guestLabel = if ($guests.Count -eq 1) { "guest" } else { "guests" }
    [void]$sb.Append("In this episode $hostString talk with $guestLabel ")

    for ($i = 0; $i -lt $guests.Count; $i++) {
        $g = $guests[$i]
        # Name
        [void]$sb.Append($g.name)
        # Social links in parens right after name
        $socials = @()
        if ($g.linkedin) {
            $socials += "<a target=`"_blank`" rel=`"noreferrer`" href='$($g.linkedin)'><i class=`"fa-brands fa-linkedin`"></i></a>"
        }
        if ($g.twitter) {
            $socials += "<a target=`"_blank`" rel=`"noreferrer`" href='https://twitter.com/$($g.twitter)'><i class=`"fa-brands fa-x-twitter`"></i></a>"
        }
        if ($socials.Count -gt 0) {
            [void]$sb.Append("&nbsp;(" + ($socials -join " ") + ")")
        }
        # Separator between guests
        if ($i -lt $guests.Count - 2) {
            [void]$sb.Append(", ")
        } elseif ($i -eq $guests.Count - 2) {
            [void]$sb.Append(" and ")
        }
    }
    [void]$sb.Append("`n                  about $descriptionRest")
} else {
    [void]$sb.Append("In this episode $hostString talk about $descriptionRest")
}

if ($newsDescription) {
    [void]$sb.Append("`n`n                  <br>`n                  We also discuss Azure Security news about $newsDescription")
}

[void]$sb.Append("`n`n                  <br><br>`n`n")

# Player embed
$player = @"
                  <span class="podcast-player-wrap">
                     <a class="podcast-home" href="$siteUrl/" target="_blank" rel="noreferrer" aria-label="The Azure Security Podcast homepage"></a>
                     <a class="podcast-feed" href="$feedUrl" target="_blank" rel="noreferrer" aria-label="The Azure Security Podcast RSS feed"></a>
                     <iframe loading="lazy" src="https://player.rss.com/azsecpodcast/${rssId}?theme=light" class="podcast-player" title="The Azure Security Podcast" frameborder="0"><a href="https://rss.com/podcasts/azsecpodcast/${rssId}/">${rssShortName}</a></iframe>
                  </span>
"@
[void]$sb.Append("$player`n`n")

# Links section
[void]$sb.Append("                  <h5>Links</h5>`n")
[void]$sb.Append("                  <ul>`n")
[void]$sb.Append("                     <li><a target=`"_blank`" rel=`"noreferrer`" href='https://rss.com/podcasts/azsecpodcast/${rssId}/#transcript'>Transcript <i class=`"fa-solid fa-book`"></i></a></li>`n")

foreach ($link in $links) {
    $encodedUrl = ConvertTo-HtmlAttributeValue -Value $link.url
    $encodedText = [System.Net.WebUtility]::HtmlEncode([string]$link.text)
    [void]$sb.Append("                     <li><a target=`"_blank`" rel=`"noreferrer`" href=`"$encodedUrl`">$encodedText</a></li>`n")
}

[void]$sb.Append("                  </ul>")

$contentHtml = $sb.ToString()

# ── Write single-episode JSON file ──────────────────────────────────
$newEpisode = [PSCustomObject]@{
    number      = $episodeNumber
    date        = $episodeDate
    title       = $episodeTitle
    contentHtml = $contentHtml
}

$outputFile = Join-Path $repoRoot ("data\" + (Get-EpisodeFileName -EpisodeNumber $episodeNumber))

if (Test-Path -LiteralPath $outputFile) {
    Write-Host "Episode file already exists: $outputFile" -ForegroundColor Red
    Write-Host "Choose a different episode number or remove the existing episode first." -ForegroundColor Red
    return
}

$newEpisode | ConvertTo-Json -Depth 10 | Set-Content $outputFile -Encoding utf8

Write-Host ""
Write-Host "════════════════════════════════════════════" -ForegroundColor Green
Write-Host "  Episode $episodeNumber - $episodeTitle" -ForegroundColor Green
Write-Host "  Saved to: $outputFile" -ForegroundColor Green
Write-Host "════════════════════════════════════════════" -ForegroundColor Green
Write-Host ""

# ── Display the JSON ────────────────────────────────────────────────
Write-Host "── Generated JSON ──" -ForegroundColor Cyan
$newEpisode | ConvertTo-Json -Depth 10 | Write-Host
Write-Host ""

# ── Offer to add to episodes.json ────────────────────────────────────
$addToJson = Read-Host "Add this episode to episodes.json? (y/N)"
if ($addToJson -eq 'y' -or $addToJson -eq 'Y') {

    $jsonPath = Join-Path $repoRoot "data\episodes.json"
    $json = Get-Content $jsonPath -Raw -Encoding utf8 | ConvertFrom-Json
    $episodes = @($json.episodes)
    $updatedEpisodes = @($newEpisode) + $episodes
    [PSCustomObject]@{ episodes = $updatedEpisodes } | ConvertTo-Json -Depth 10 | Set-Content $jsonPath -Encoding utf8
    Sync-EpisodeDataFiles
    Write-Host ""
    Write-Host "✓ Added to episodes.json and refreshed lazy-load data files" -ForegroundColor Green
    Write-Host ""
    $commitGuestNames = if ($guests.Count -gt 0) { $guestString } else { "" }
    Publish-EpisodeToGitHub -EpisodeNumber $episodeNumber -EpisodeTitle $episodeTitle -GuestNames $commitGuestNames
} else {
    $keepEpisode = Read-Host "Keep the standalone episode file? (Y/n)"
    if ($keepEpisode -eq 'n' -or $keepEpisode -eq 'N') {
        $confirmDelete = Read-Host "Delete ${outputFile}? This cannot be undone. (y/N)"
        if ($confirmDelete -eq 'y' -or $confirmDelete -eq 'Y') {
            Remove-Item -LiteralPath $outputFile
            Write-Host "Discarded the generated episode." -ForegroundColor Yellow
        } else {
            Write-Host "Kept $outputFile. It was not added to episodes.json." -ForegroundColor Yellow
        }
    } else {
        Write-Host "Kept $outputFile. You can add it later by merging it into episodes.json." -ForegroundColor Yellow
    }
}
Write-Host ""
