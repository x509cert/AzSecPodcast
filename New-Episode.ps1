<#
.SYNOPSIS
    Creates and edits Azure Security Podcast episodes.

.DESCRIPTION
    Opens the desktop editor on Windows in PowerShell 7. Save locally with
    Ctrl+S. Publish is a separate, confirmed Git commit and push.
    Use -Console for the original prompts (the default outside Windows).

    Pass the optional edit argument to add one news link to an existing
    episode in data\episodes.json, or sync to regenerate episode data,
    episode pages, the all-episodes page and sitemap.xml.

.EXAMPLE
    .\New-Episode.ps1

.EXAMPLE
    .\New-Episode.ps1 -Console

.EXAMPLE
    .\New-Episode.ps1 edit

.EXAMPLE
    .\New-Episode.ps1 sync

.EXAMPLE
    .\New-Episode.ps1 sync -RefreshAudio
#>

param(
    [ValidateSet("edit", "sync")]
    [string]$Mode,

    [switch]$Console,
    [switch]$Help,
    [switch]$RefreshAudio
)

if ($Help) {
    Get-Help $MyInvocation.MyCommand.Path -Detailed
    return
}

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"
if ($RefreshAudio -and $Mode -ne 'sync') { throw 'Use -RefreshAudio with sync.' }

$repoRoot = Split-Path -Parent $MyInvocation.MyCommand.Path

# Public address used for canonical URLs, social metadata and sitemap.xml.
# index.html, bios.html and robots.txt carry the same address by hand.
$siteUrl = "https://azuresecuritypodcast.azurewebsites.net"
$feedUrl = "https://media.rss.com/azsecpodcast/feed.xml"
$transcriptQuery = '?tab=transcript'
# Stored topics share their editor examples with the console lookup.
$topicExamples = @{
    'AI'                  = @('Machine Learning', 'AI agents', 'Copilots')
    'Attacks & Threats'   = @('Hacking', 'Red Teaming', 'Malware & Ransomware', 'Threat Intelligence')
    'Cloud Security'      = @('Azure', 'Cloud Security Posture', 'Containers')
    'Data Security'       = @('Databases & SQL', 'Confidential Computing', 'Data protection')
    'Device Security'     = @('Endpoints', 'IoT', 'Operational technology')
    'Governance & Risk'   = @('Security strategy', 'Governance & Compliance', 'Government & Federal')
    'Identity'            = @('Authentication', 'Permissions', 'Kerberos', 'Microsoft Graph')
    'Linux'               = @('Ubuntu', 'Red Hat Enterprise Linux', 'Azure Linux')
    'Network Security'    = @('Firewalls', 'Network isolation', 'VPNs')
    'PQC and Cryptography' = @('Post-quantum cryptography', 'Encryption', 'Key management')
    'Secure Development'  = @('Application security', 'Software supply chain', 'Rust')
    'Security Operations' = @('Blue Team & Defense', 'Threat Hunting', 'Incident Response')
    'Training & Careers'  = @('Education & Certification', 'Skills', 'Career paths')
    'Windows'             = @('Windows 11', 'Windows Server', 'Windows Hello')
    'Zero Trust'          = @('Least privilege', 'Explicit verification', 'Assume breach')
}
$availableTopics = @($topicExamples.Keys | Sort-Object)
$topicAliases = @{
    'AI'                  = @('artificial intelligence', 'ml')
    'Attacks & Threats'   = @('malware', 'ransomware', 'redteam', 'red team')
    'Data Security'       = @('database', 'databases', 'sql')
    'Governance & Risk'   = @('governance', 'compliance', 'government', 'federal', 'cybersecurity', 'security')
    'Identity'            = @('graph', 'access control')
    'PQC and Cryptography' = @('Cryptography', 'Quantum & PQC', 'quantum', 'pqc')
    'Security Operations' = @('blueteam', 'blue team', 'defense', 'soc')
    'Training & Careers'  = @('education', 'certification', 'learning')
}

function Get-EpisodeDisplayDate([datetime]$Date) {
    $suffix = switch ($Date.Day) {
        {$_ -in 1,21,31} { "st" }
        {$_ -in 2,22}    { "nd" }
        {$_ -in 3,23}    { "rd" }
        default           { "th" }
    }
    return $Date.ToString("MMMM d'$suffix', yyyy", [cultureinfo]::InvariantCulture)
}

function Get-EpisodeShortName([string]$Title, [int]$Number) {
    $short = ($Title -split '\s+' | Where-Object { $_.Length -gt 2 } | ForEach-Object { $_ -replace '[^a-zA-Z0-9]','' } | Select-Object -First 3) -join ''
    if ($short) { return $short }
    return "Ep$Number"
}

function New-EpisodeLink([string]$Url, [string]$Text) {
    $encodedUrl = ConvertTo-HtmlAttributeValue $Url
    $encodedText = [Net.WebUtility]::HtmlEncode($Text)
    return "<li><a target=`"_blank`" rel=`"noreferrer`" href=`"$encodedUrl`">$encodedText</a></li>"
}

function Read-EpisodeTopics {
    $lookup = @{}
    foreach ($topic in $availableTopics) {
        $lookup[$topic] = $topic
        foreach ($alias in $topicExamples[$topic]) { $lookup[$alias] = $topic }
        foreach ($alias in $topicAliases[$topic]) { $lookup[$alias] = $topic }
    }
    Write-Host "Main topics: $($availableTopics -join ', ')"
    while ($true) {
        $answer = Read-Host "Main topics (comma-separated, blank for none)"
        if ([string]::IsNullOrWhiteSpace($answer)) { return }

        $names = $answer.Trim() -split '\s*,\s*'
        $invalid = @($names | Where-Object { -not $lookup.ContainsKey($_) })
        if ($invalid.Count) {
            Write-Host "Unknown or empty topic: $($invalid -join ', '). Choose from the list above." -ForegroundColor Red
            continue
        }
        return $availableTopics | Where-Object { $_ -in $lookup[$names] }
    }
}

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

        [string]$GuestNames,

        [switch]$Confirmed
    )

    if (-not $Confirmed -and (Read-Host "Commit and push this episode to GitHub? (y/N)") -ne 'y') {
        Write-Host "Changes were not committed or pushed." -ForegroundColor Yellow
        return
    }

    if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
        throw "Git is required to commit and push the episode."
    }

    & git -C $repoRoot rev-parse --is-inside-work-tree *> $null
    if ($LASTEXITCODE -ne 0) {
        throw "$repoRoot is not a Git repository."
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

    if ($Confirmed) {
        # A second local save may have changed other episodes in the shared JSON.
        $changed = & git -C $repoRoot status --porcelain --untracked-files=all -- data episodes sitemap.xml
        if ($LASTEXITCODE -ne 0) { throw 'Unable to check the episode files.' }
        foreach ($line in $changed) {
            if ($line.Substring(3).Replace('/', '\') -notin $episodePaths) {
                throw 'Other episode files have changes. Review and publish them together using Git.'
            }
        }
    }
    $gitArguments = @("-C", $repoRoot, "add", "--") + $episodePaths
    & git @gitArguments
    if ($LASTEXITCODE -ne 0) {
        throw "Unable to stage the episode files."
    }

    $diffArguments = @("-C", $repoRoot, "diff", "--cached", "--quiet", "--") + $episodePaths
    & git @diffArguments
    if ($LASTEXITCODE -eq 0) {
        if ($Confirmed) { throw "There are no episode changes to commit or push." }
        Write-Host "There are no episode changes to commit or push." -ForegroundColor Yellow
        return
    }
    if ($LASTEXITCODE -ne 1) {
        throw "Unable to inspect the staged episode files."
    }

    $commitTitle = "Episode $EpisodeNumber - $EpisodeTitle"
    if (-not [string]::IsNullOrWhiteSpace($GuestNames)) {
        $commitTitle += " with $GuestNames"
    }

    $commitArguments = @("-C", $repoRoot, "commit", "-m", $commitTitle, "--") + $episodePaths
    & git @commitArguments
    if ($LASTEXITCODE -ne 0) {
        throw "Unable to commit the episode files."
    }

    & git -C $repoRoot push
    if ($LASTEXITCODE -ne 0) {
        throw "The episode was committed, but the push failed. Run 'git push' after resolving the error."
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

function Get-RecordingUrl($Episode) {
    if ($Episode.PSObject.Properties['placeholder'] -and $Episode.placeholder) { return $null }
    if ($Episode.contentHtml -match 'https://(?:player\.rss\.com/|rss\.com/podcasts/)azsecpodcast/(\d+)') {
        return "https://rss.com/podcasts/azsecpodcast/$($Matches[1])/"
    }
    throw "No RSS.com recording ID for episode $($Episode.number)."
}

function Update-EpisodeAudio([object[]]$Episodes) {
    # Match by RSS ID, not feed position or episode number (some items omit it).
    $response = Invoke-WebRequest -Uri $feedUrl -TimeoutSec 30
    $feed = [xml]::new()
    $feed.Load($response.RawContentStream)
    $items = @{}
    foreach ($item in $feed.SelectNodes('/rss/channel/item')) {
        $items[$item.link.TrimEnd('/')] = $item
    }
    if (-not $items.Count) { throw "No podcast items in $feedUrl." }

    foreach ($episode in $Episodes) {
        $recording = Get-RecordingUrl $episode
        if (-not $recording) { continue }
        $item = $items[$recording.TrimEnd('/')]
        if (-not $item) {
            Write-Warning "Recording $recording not in feed. Keeping existing audio or RSS player. Retry with sync -RefreshAudio."
            continue
        }
        $url = $item.enclosure.url
        $seconds = [int]$item.SelectSingleNode('*[local-name()="duration"]').InnerText
        if ($url -notmatch '^https://content\.rss\.com/\S+$' -or $seconds -le 0) {
            throw "Unexpected audio URL or duration for $recording."
        }
        $episode | Add-Member -Force -NotePropertyMembers ([ordered]@{
            audioUrl = $url
            duration = $seconds
            hasTranscript = $null -ne $item.SelectSingleNode('*[local-name()="transcript"]')
        })
    }
}

function Get-Byline($Episode, [switch]$Html) {
    if (-not $Episode.PSObject.Properties['guests'] -or -not $Episode.guests.Count) {
        if (-not $Episode.PSObject.Properties['hosts']) { return '' }
        if ($Html) { return [Net.WebUtility]::HtmlEncode($Episode.hosts) }
        return $Episode.hosts
    }

    $names = @(foreach ($guest in $Episode.guests) {
        if (-not $Html) { $guest.name; continue }
        $name = [Net.WebUtility]::HtmlEncode($guest.name)
        if ($guest.PSObject.Properties['linkedin'] -and $guest.linkedin -and (Test-HttpUrl $guest.linkedin)) {
            "<a href=""$([Net.WebUtility]::HtmlEncode($guest.linkedin))"">$name <i class=""fa-brands fa-linkedin"" aria-hidden=""true""></i></a>"
        } else {
            "<strong>$name</strong>"
        }
    })
    if ($names.Count -eq 1) { return "With $($names[0])" }
    return 'With ' + ($names[0..($names.Count - 2)] -join ', ') + ' and ' + $names[-1]
}

function Get-LibraryEntry($Episode) {
    $recording = Get-RecordingUrl $Episode
    $entry = [ordered]@{
        number = $Episode.number
        date = $Episode.date
        title = $Episode.title
        file = Get-EpisodeFileName $Episode.number
        byline = Get-Byline $Episode
        summary = Get-EpisodeSummary $Episode.contentHtml
    }
    if (-not $recording) {
        $entry.placeholder = $true
        return $entry
    }
    $entry.recording = $recording
    if ($Episode.PSObject.Properties['topics']) { $entry.topics = $Episode.topics }
    if ($Episode.PSObject.Properties['teaser']) { $entry.teaser = $Episode.teaser }
    if ($Episode.PSObject.Properties['audioUrl']) {
        $entry.audioUrl = $Episode.audioUrl
        $entry.duration = $Episode.duration
    }
    $hasTranscript = if ($Episode.PSObject.Properties['hasTranscript']) {
        $Episode.hasTranscript
    } else {
        $Episode.contentHtml -match '>Transcript\b'
    }
    if ($hasTranscript) { $entry.transcript = "$recording$transcriptQuery" }
    return $entry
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
   <meta property="og:image" content="$siteUrl/images/podcast-cover.png">
   <meta property="og:image:alt" content="The Azure Security Podcast logo">
   <meta name="twitter:card" content="summary">
   <meta name="twitter:site" content="@AzureSecPod">
   <meta name="twitter:title" content="$encodedTitle">
   <meta name="twitter:description" content="$encodedDescription">
   <meta name="twitter:image" content="$siteUrl/images/podcast-cover.png">
   <meta name="twitter:image:alt" content="The Azure Security Podcast logo">
   <link rel="canonical" href="$Url">
   <link rel="alternate" type="application/rss+xml" title="The Azure Security Podcast RSS Feed" href="$feedUrl">
   <link rel="preconnect" href="https://cdnjs.cloudflare.com" crossorigin>
   <link rel="stylesheet" href="https://cdnjs.cloudflare.com/ajax/libs/font-awesome/7.0.0/css/all.min.css" crossorigin>
   <link rel="stylesheet" href="../css/styles.css?v=12">
   <link rel="shortcut icon" href="../images/favicon-aznew.ico">
   <script src="../ui.js?v=14" defer></script>
   <script type="application/ld+json">$jsonLd</script>
</head>
<body>
$sharedLayout
$BodyHtml
   </main>
</body>
</html>
"@

    $pageHtml = $pageHtml -replace '(?m)[ \t]+(?=\r?$)', ''
    Set-Content (Join-Path $pageDirectory $FileName) -Value $pageHtml -Encoding utf8
}

function Write-EpisodeLinkPage {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Episode,

        [Parameter(Mandatory = $true)] [System.Collections.IDictionary]$Entry,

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
    $summary = $Entry.summary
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
        image         = "$siteUrl/images/podcast-cover.png"
        inLanguage    = "en"
    }
    $isoDate = if ($episodeDate) { Get-EpisodeIsoDate -DisplayDate ([string]$Episode.date) }
    if ($isoDate) {
        $structuredData.datePublished = $isoDate
        $shortDate = ([datetime]::ParseExact($isoDate, 'yyyy-MM-dd', $null)).ToString('MMM d, yyyy', [cultureinfo]::InvariantCulture)
        $episodeDate = "<time datetime=""$isoDate"">$shortDate</time>"
    }
    $recordingLink = ''
    if ($Entry.Contains('recording')) {
        $structuredData.sameAs = $Entry.recording
        $recordingLink = "<a class=""recording"" href=""$($Entry.recording)"">Listen on RSS.com ↗</a>"
    }
    $media = [ordered]@{ "@type" = "AudioObject" }
    if ($episodeContent -match 'https://player\.rss\.com/azsecpodcast/\d+') {
        $media.embedUrl = $Matches[0]
    }
    $runtime = ''
    $playerHtml = ''
    if ($Entry.Contains('audioUrl')) {
        $media.contentUrl = $Entry.audioUrl
        $media.duration = "PT$($Entry.duration)S"
        $runtime = '<span>{0}:{1:00}</span>' -f [math]::Floor($Entry.duration / 60), ($Entry.duration % 60)
        $audioUrl = [Net.WebUtility]::HtmlEncode($Entry.audioUrl)
        $playerHtml = "<audio controls preload=""none"" src=""$audioUrl"" data-duration=""$($Entry.duration)"" aria-label=""Episode $episodeNumber""></audio>"
        $episodeContent = $episodeContent -replace '(?s)<span class="podcast-player-wrap">.*?</span>', ''
    }
    if ($media.Count -gt 1) { $structuredData.associatedMedia = $media }

    $transcript = ''
    if ($Entry.Contains('transcript')) {
        $transcript = "<a class=""transcript"" href=""$($Entry.transcript)"">Transcript ↗</a>"
    }
    $episodeContent = $episodeContent -replace '(?is)<li>\s*<a [^>]*>\s*Transcript\b.*?</li>', ''
    $parts = $episodeContent -split '<h5>Links</h5>', 2
    $notes = $parts[0].Trim() -replace '(?:<br\s*/?>\s*|<!--[^>]*-->\s*)+$', ''
    $resources = ''
    if ($parts.Count -eq 2 -and $parts[1] -match '<li\b') {
        $resources = "<section class=""resources""><h2>Links from the episode</h2>$($parts[1].Trim())</section>"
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
    $navHtml = $navLinks -join "$([Environment]::NewLine)            "

    $bodyHtml = @"
      <article class="episode">
         <a class="back" href="$homepageUrl">← All episodes</a>
         <div class="meta"><b>Episode $episodeNumber</b>$episodeDate$runtime</div>
         <h1>$episodeTitle</h1>
         <p class="byline">$(Get-Byline $Episode -Html)</p>
         $playerHtml
         <div class="actions">
            $transcript
            <button class="share" hidden>Share episode</button>
            $recordingLink
         </div>
         <section class="notes">
            <h2>Show notes</h2>
            $notes
         </section>
         $resources
         <nav class="episode-nav" aria-label="More episodes">
            $navHtml
         </nav>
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
        $time = if ($date) { " <time>$date</time>" }
        "            <li><a href=""$(Get-EpisodePageName -EpisodeNumber $episode.number)"">Episode $($episode.number): $title</a>$time</li>"
    }
    $itemsHtml = $items -join [Environment]::NewLine

    $bodyHtml = @"
      <section class="archive">
         <a class="back" href="../">← Search the library</a>
         <h1>All episodes<sup>$($Episodes.Count)</sup></h1>
         <ul>
$itemsHtml
         </ul>
      </section>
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

    foreach ($episode in $episodes) {
        if (-not $episode.PSObject.Properties['topics']) { continue }
        if ($episode.topics -isnot [array] -or @($episode.topics | Where-Object { $_ -cnotin $availableTopics }).Count -or
            @($episode.topics | Select-Object -Unique).Count -ne $episode.topics.Count) {
            throw "Episode $($episode.number): topics must be an array of unique names from: $($availableTopics -join ', ')."
        }
    }

    if ($RefreshAudio) {
        Update-EpisodeAudio $episodes
        $json | ConvertTo-Json -Depth 10 | Set-Content $jsonPath -Encoding utf8
    }
    $homeHtml = Get-Content (Join-Path $repoRoot 'index.html') -Raw -Encoding utf8
    $sharedLayout = [regex]::Match($homeHtml, '(?s)<header class="wrap">.*?</aside>').Value
    if (-not $sharedLayout) { throw 'Missing shared header or sidebar in index.html.' }
    $sharedLayout = '   ' + ($sharedLayout -replace 'href="\./"', 'href="../"' -replace '(href|src)="(bios\.html|images/)', '$1="../$2')

    $indexEpisodes = for ($i = 0; $i -lt $episodes.Count; $i++) {
        $episode = $episodes[$i]
        $episodeNumber = [int]$episode.number
        $episodeFileName = Get-EpisodeFileName -EpisodeNumber $episodeNumber
        $episode | ConvertTo-Json -Depth 10 | Set-Content (Join-Path $dataPath $episodeFileName) -Encoding utf8

        # episodes.json is newest-first
        $newerEpisode = if ($i -gt 0) { $episodes[$i - 1] } else { $null }
        $olderEpisode = if ($i -lt $episodes.Count - 1) { $episodes[$i + 1] } else { $null }
        $entry = Get-LibraryEntry $episode
        Write-EpisodeLinkPage -Episode $episode -Entry $entry -OlderEpisode $olderEpisode -NewerEpisode $newerEpisode
        $entry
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

    $newListItem = "                     $(New-EpisodeLink $url $title)"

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
    Write-Host "✓ Added news item to data\episodes.json and refreshed the episode library" -ForegroundColor Green
}

function Get-EpisodeIntro([string]$HostString, [object[]]$Guests) {
    $sb = [System.Text.StringBuilder]::new()
    $hostsHtml = [Net.WebUtility]::HtmlEncode($HostString)
    if ($Guests.Count) {
        $guestLabel = if ($Guests.Count -eq 1) { "guest" } else { "guests" }
        [void]$sb.Append("In this episode $hostsHtml talk with $guestLabel ")
        for ($i = 0; $i -lt $Guests.Count; $i++) {
            $g = $Guests[$i]
            [void]$sb.Append([Net.WebUtility]::HtmlEncode($g.name))
            $socials = @()
            if ($g.PSObject.Properties['linkedin']?.Value) {
                $url = ConvertTo-HtmlAttributeValue $g.linkedin
                $socials += "<a target=`"_blank`" rel=`"noreferrer`" href='$url'><i class=`"fa-brands fa-linkedin`"></i></a>"
            }
            if ($g.PSObject.Properties['twitter']?.Value) {
                $handle = ConvertTo-HtmlAttributeValue $g.twitter
                $socials += "<a target=`"_blank`" rel=`"noreferrer`" href='https://twitter.com/$handle'><i class=`"fa-brands fa-x-twitter`"></i></a>"
            }
            if ($socials.Count) { [void]$sb.Append("&nbsp;(" + ($socials -join " ") + ")") }
            if ($i -lt $Guests.Count - 2) {
                [void]$sb.Append(", ")
            } elseif ($i -eq $Guests.Count - 2) {
                [void]$sb.Append(" and ")
            }
        }
        [void]$sb.Append("`n                  about ")
    } else {
        [void]$sb.Append("In this episode $hostsHtml talk about ")
    }
    return $sb.ToString()
}

$newsIntro = "`n`n                  <br>`n                  We also discuss Azure Security news about "

function New-EpisodeRecord {
    param(
        [int]$EpisodeNumber, [string]$EpisodeDate, [string]$EpisodeTitle,
        [string[]]$EpisodeTopics, [string]$HostString, [object[]]$Guests,
        [string]$DescriptionRest, [string]$NewsDescription,
        [string]$RssId, [string]$RssShortName, [object[]]$Links
    )

    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.Append((Get-EpisodeIntro $HostString $Guests)).Append($DescriptionRest)
    if ($NewsDescription) { [void]$sb.Append($newsIntro).Append($NewsDescription) }
    [void]$sb.Append("`n`n                  <br><br>`n`n")
    $shortHtml = [Net.WebUtility]::HtmlEncode($RssShortName)
    $player = @"
                  <span class="podcast-player-wrap">
                     <a class="podcast-home" href="$siteUrl/" target="_blank" rel="noreferrer" aria-label="The Azure Security Podcast homepage"></a>
                     <a class="podcast-feed" href="$feedUrl" target="_blank" rel="noreferrer" aria-label="The Azure Security Podcast RSS feed"></a>
                     <iframe loading="lazy" src="https://player.rss.com/azsecpodcast/${RssId}?theme=light" class="podcast-player" title="The Azure Security Podcast" frameborder="0"><a href="https://rss.com/podcasts/azsecpodcast/${RssId}/">$shortHtml</a></iframe>
                  </span>
"@
    [void]$sb.Append("$player`n`n")
    [void]$sb.Append("                  <h5>Links</h5>`n")
    [void]$sb.Append("                  <ul>`n")
    [void]$sb.Append("                     <li><a target=`"_blank`" rel=`"noreferrer`" href='https://rss.com/podcasts/azsecpodcast/${RssId}/$transcriptQuery'>Transcript <i class=`"fa-solid fa-book`"></i></a></li>`n")
    foreach ($link in $Links) {
        [void]$sb.Append("                     $(New-EpisodeLink $link.url $link.text)`n")
    }
    [void]$sb.Append("                  </ul>")

    $record = [PSCustomObject]@{
        number      = $EpisodeNumber
        date        = $EpisodeDate
        title       = $EpisodeTitle
        contentHtml = $sb.ToString()
    }
    if ($EpisodeTopics.Count) {
        $record | Add-Member -NotePropertyName topics -NotePropertyValue $EpisodeTopics
    }
    if ($Guests.Count) {
        $record | Add-Member -NotePropertyName guests -NotePropertyValue $Guests
    } else {
        $record | Add-Member -NotePropertyName hosts -NotePropertyValue $HostString
    }
    return $record
}

function Set-NewEpisodeAudio {
    [CmdletBinding()]
    param($Episode)
    try {
        Update-EpisodeAudio @($Episode)
    } catch [System.Net.Http.HttpRequestException], [System.Threading.Tasks.TaskCanceledException] {
        Write-Warning "RSS feed unavailable: $_ Using the embedded player. Retry with sync -RefreshAudio."
    }
}

if ($Mode -eq "sync") {
    Sync-EpisodeDataFiles
    Write-Host "Refreshed the episode library, episode pages and sitemap.xml." -ForegroundColor Green
    return
}

if ($Mode -eq "edit") {
    Add-NewsItemToEpisodesJson
    return
}

if (-not $Console -and $IsWindows) {
    if ([Threading.Thread]::CurrentThread.ApartmentState -ne 'STA') {
        throw 'The desktop editor requires STA. Run pwsh -STA -File .\New-Episode.ps1 or use -Console.'
    }
    & (Join-Path $repoRoot 'EpisodeEditor.ps1')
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

$defaultDate = Get-EpisodeDisplayDate (Get-Date)
$dateInput = Read-Host "Date [$defaultDate]"
$episodeDate = if ($dateInput) { $dateInput } else { $defaultDate }

$episodeTitle = Read-Host "Episode title"
if (-not $episodeTitle) { Write-Host "Title is required." -ForegroundColor Red; return }
$episodeTopics = @(Read-EpisodeTopics)

# ── Hosts ────────────────────────────────────────────────────────────
Write-Host ""
Write-Host "── Which hosts are on this episode? ──" -ForegroundColor Yellow
$allHosts = @(
    @{ Name = "Michael"; Default = "Y" },
    @{ Name = "Sarah";   Default = "N" },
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
    $guests += [pscustomobject]@{ name = $gName; linkedin = $gLinkedIn; twitter = $gTwitter }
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
if ($rssId -notmatch '^\d+$') { throw 'A numeric RSS.com episode ID is required.' }
# Default short name: first word of each significant title word, no spaces
$defaultShortName = Get-EpisodeShortName $episodeTitle $episodeNumber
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

$newEpisode = New-EpisodeRecord -EpisodeNumber $episodeNumber -EpisodeDate $episodeDate `
    -EpisodeTitle $episodeTitle -EpisodeTopics $episodeTopics -HostString $hostString `
    -Guests $guests -DescriptionRest $descriptionRest -NewsDescription $newsDescription `
    -RssId $rssId -RssShortName $rssShortName -Links $links

$outputFile = Join-Path $repoRoot ("data\" + (Get-EpisodeFileName -EpisodeNumber $episodeNumber))

if (Test-Path -LiteralPath $outputFile) {
    Write-Host "Episode file already exists: $outputFile" -ForegroundColor Red
    Write-Host "Choose a different episode number or remove the existing episode first." -ForegroundColor Red
    return
}

Set-NewEpisodeAudio $newEpisode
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
    Write-Host "✓ Added to episodes.json and refreshed the episode library" -ForegroundColor Green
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
