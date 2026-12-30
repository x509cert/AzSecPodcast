# Loaded by New-Episode.ps1 after the shared episode and site helpers are defined.
Add-Type -AssemblyName PresentationFramework

function Get-GuestLine($Guest) {
    $line = $Guest.name
    if ($Guest.PSObject.Properties['linkedin'] -or $Guest.PSObject.Properties['twitter']) {
        $line += ' | ' + $Guest.PSObject.Properties['linkedin']?.Value
    }
    if ($Guest.PSObject.Properties['twitter']?.Value) { $line += ' | ' + $Guest.twitter }
    return $line
}

function Read-GuestLines([string]$Text, $Original) {
    foreach ($line in $Text -split '\r?\n') {
        if (-not $line.Trim()) { continue }
        $same = $Original | Where-Object { $_ -and (Get-GuestLine $_) -ceq $line } | Select-Object -First 1
        if ($same) { $same; continue }
        $name, $linkedin, $twitter, $extra = $line.Trim() -split '\s*\|\s*'
        if (-not $name -or $null -ne $extra) { throw 'Guests: enter a name, optionally followed by | LinkedIn URL | X handle.' }
        if ($linkedin -and $linkedin -match '^[\w-]+$') { $linkedin = "https://linkedin.com/in/$linkedin" }
        if ($linkedin -and -not (Test-HttpUrl $linkedin)) { throw "Check the LinkedIn URL for $name." }
        if ($twitter -and $twitter -notmatch '^@?[a-zA-Z0-9_]+$') { throw "Check the X handle for $name." }
        [pscustomobject]@{ name = $name; linkedin = [string]$linkedin; twitter = ([string]$twitter).TrimStart('@') }
    }
}

function Split-EpisodeHtml($Episode) {
    $html = $Episode.contentHtml
    # Keep the player, comments, custom list items and spacing out of the text editors.
    $boundary = [regex]::Match($Html, '(?i)<span class="podcast-player-wrap">|<iframe|<h5>Links</h5>')
    if (-not $boundary.Success) { throw 'Unrecognized show notes. Use the source JSON to edit this episode.' }
    $notes = $Html.Substring(0, $boundary.Index) -replace '(?s)(?:\s|<br\s*/?>|<!--[^>]*-->)+$', ''
    $tail = $Html.Substring($notes.Length)
    $list = [regex]::Match($tail, '(?is)<h5>Links</h5>.*?<ul>(?<items>.*?)</ul>')
    $items = $list.Groups['items']
    $slots = @(foreach ($item in [regex]::Matches($items.Value, '(?is)<li>.*?</li>')) {
        if ($item.Value -cnotmatch '^<li><a target="_blank" rel="noreferrer" href=(["''])(https?://[^\s"''<>]+)\1>([^<\r\n]+)</a></li>$') { continue }
        $url = [Net.WebUtility]::HtmlDecode($Matches[2])
        $label = [Net.WebUtility]::HtmlDecode($Matches[3])
        if ($url -match '^https://rss\.com/podcasts/azsecpodcast/' -or $label -match '^\s*Transcript\b') { continue }
        [pscustomobject]@{ Line = "$url $label"; Index = $item.Index; Html = $item.Value }
    })
    $parts = @{ Notes = $notes; Tail = $tail; Items = $items; Slots = $slots; Intro = $null }

    # Only offer sentence fields when the generator reproduces the full intro exactly.
    if ($notes -cmatch '^In this episode ([^<\r\n]+?) talk (?:with|about) ') {
        $hostsText = [Net.WebUtility]::HtmlDecode($Matches[1])
        $hostsByline = $Episode.PSObject.Properties['hosts']?.Value
        $guests = $Episode.PSObject.Properties['guests']?.Value ?? @()
        $intro = Get-EpisodeIntro $hostsText $guests
        if ($notes.StartsWith($intro, [StringComparison]::Ordinal) -and (-not $hostsByline -or $hostsByline -ceq $hostsText)) {
            $description, $news = $notes.Substring($intro.Length) -csplit [regex]::Escape($newsIntro), 2
            if ($description -and "$description$news" -notmatch '<') {
                $parts.Intro = $intro
                $parts.Hosts = $hostsText
                $parts.Description = $description
                $parts.News = $news
            }
        }
    }
    return $parts
}

function Read-LinkLines([string]$Text, $Parts) {
    $lineNumber = 0
    foreach ($line in $Text -split '\r?\n') {
        $lineNumber++
        if (-not $line.Trim()) { continue }
        if ($Parts -and $Parts.Slots.Count -and $line -cin $Parts.Slots.Line) {
            ($Parts.Slots | Where-Object Line -CEQ $line | Select-Object -First 1).Html
            continue
        }
        $url, $label = $line.Trim() -split '\s+', 2
        if (-not $label -or -not (Test-HttpUrl $url) -or (Test-ContainsUrl $label)) {
            throw "Link ${lineNumber}: enter an HTTP(S) URL, a space, then a title without another URL."
        }
        if ($label -match '^Transcript\b') { throw "Link ${lineNumber}: transcript links are managed separately." }
        if ($Parts) { New-EpisodeLink $url $label }
        else { @{ url = $url; text = $label } }
    }
}

function Update-EpisodeLinks($Parts, [string[]]$Links) {
    $items = $Parts.Items.Value
    $slots = $Parts.Slots
    # Work backwards so offsets still address the original markup.
    if ($Links.Count -gt $slots.Count) {
        $newline = if ($items.Contains("`r`n")) { "`r`n" } else { "`n" }
        $indent = $newline + '                     '
        $extra = $Links[$slots.Count..($Links.Count - 1)] -join $indent
        $items = $items.Insert($items.TrimEnd().Length, "$indent$extra")
    }
    for ($i = $slots.Count - 1; $i -ge 0; $i--) {
        $slot = $slots[$i]
        $items = $items.Remove($slot.Index, $slot.Html.Length)
        if ($i -lt $Links.Count) { $items = $items.Insert($slot.Index, $Links[$i]) }
    }
    return $Parts.Tail.Remove($Parts.Items.Index, $Parts.Items.Length).Insert($Parts.Items.Index, $items)
}

function Set-EpisodeField($Episode, $Name, $Value) {
    if ($Value) { $Episode | Add-Member -Force -NotePropertyName $Name -NotePropertyValue $Value }
    else { $Episode.PSObject.Properties.Remove($Name) }
}

function Get-EditorRecord($Library) {
    $before = $state.Before
    $number = 0
    if ($ui.Number.Text -notmatch '^[1-9][0-9]*$' -or -not [int]::TryParse($ui.Number.Text, [ref]$number)) {
        throw 'Enter a positive episode number.'
    }
    $title = $ui.Title.Text.Trim()
    if (-not $title) { throw 'Enter an episode title.' }
    $date = $ui.Date.Text.Trim()
    if (-not $state.Current -or $date -cne $before.Date) {
        $parsed = [datetime]::MinValue
        $plainDate = $date -replace '(\d+)(st|nd|rd|th)\b', '$1'
        if (-not [datetime]::TryParseExact($plainDate, [string[]]@('MMMM d, yyyy','MMM d, yyyy','yyyy-MM-dd'),
                [cultureinfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$parsed)) {
            throw 'Enter a date such as December 22nd, 2026 or 2026-12-22.'
        }
        $date = Get-EpisodeDisplayDate $parsed
    }
    $id = $ui.Rss.Text.Trim()
    if ($id -notmatch '^[1-9][0-9]*$') { throw 'Enter the numeric RSS.com recording ID.' }
    if (-not $state.Current -or $id -ne $before.Rss) {
        foreach ($other in $Library.episodes) {
            if ((Get-RecordingUrl $other) -eq "https://rss.com/podcasts/azsecpodcast/$id/") {
                throw "RSS.com ID $id is already used by episode $($other.number)."
            }
        }
    }
    $hostsText = $ui.Hosts.Text.Trim()
    $topics = @($topicBoxes | Where-Object IsChecked | ForEach-Object Content)
    if (-not $ui.Notes.Text.Trim()) { throw 'Enter the episode description.' }
    if (-not $state.Current) {
        if ($number -le $Library.episodes[0].number) { throw 'Choose a number above the latest episode, or select an existing episode to edit.' }
        if (Test-Path -LiteralPath (Join-Path $repoRoot "data\$(Get-EpisodeFileName $number)")) {
            throw "A standalone episode file already exists for $number. Review it before saving."
        }
        if (-not $hostsText) { throw 'Enter at least one host.' }
        $record = New-EpisodeRecord -EpisodeNumber $number -EpisodeDate $date -EpisodeTitle $title `
            -EpisodeTopics $topics -HostString $hostsText -Guests @(Read-GuestLines $ui.Guests.Text) `
            -DescriptionRest ([Net.WebUtility]::HtmlEncode($ui.Notes.Text.Trim())) `
            -NewsDescription ([Net.WebUtility]::HtmlEncode($ui.News.Text.Trim())) `
            -RssId $id -RssShortName (Get-EpisodeShortName $title $number) -Links @(Read-LinkLines $ui.Links.Text)
        $Library.episodes = @($record) + $Library.episodes
    } else {
        $record = $Library.episodes | Where-Object number -eq $state.Current
        if ($record.PSObject.Properties['placeholder']?.Value -or $number -ne $record.number) { throw 'This episode number cannot be edited.' }
        if ($ui.Title.Text -cne $before.Title) { $record.title = $title }
        if ($ui.Date.Text -cne $before.Date) { $record.date = $date }
        $parts = $state.Parts
        $peopleChanged = $ui.Hosts.Text -cne $before.Hosts -or $ui.Guests.Text -cne $before.Guests
        $guests = $record.PSObject.Properties['guests']?.Value ?? @()
        if ($ui.Guests.Text -cne $before.Guests) {
            $guests = @(Read-GuestLines $ui.Guests.Text $guests)
            Set-EpisodeField $record guests $guests
        }
        if ($ui.Hosts.Text -cne $before.Hosts -or ($parts.Intro -and $peopleChanged -and -not $guests.Count)) {
            Set-EpisodeField $record hosts $hostsText
        }
        if (($topics -join ',') -cne $before.Topics) { Set-EpisodeField $record topics $topics }
        $tail = $parts.Tail
        if ($ui.Links.Text -cne $before.Links) {
            $tail = Update-EpisodeLinks $parts @(Read-LinkLines $ui.Links.Text $parts)
        }
        if ($id -ne $before.Rss) {
            $tail = $tail -replace "(https://(?:player\.rss\.com/|rss\.com/podcasts/)azsecpodcast/)$($before.Rss)\b", ('${1}' + $id)
            foreach ($key in 'audioUrl','duration','hasTranscript') { $record.PSObject.Properties.Remove($key) }
        }
        $notes = $parts.Notes
        if ($parts.Intro) {
            if (-not $hostsText) { throw 'Enter at least one host.' }
            $intro = if ($peopleChanged) { Get-EpisodeIntro $hostsText $guests } else { $parts.Intro }
            $description = if ($ui.Notes.Text -cne $before.Notes) { [Net.WebUtility]::HtmlEncode($ui.Notes.Text.Trim()) } else { $parts.Description }
            $news = if ($ui.News.Text -cne $before.News) { [Net.WebUtility]::HtmlEncode($ui.News.Text.Trim()) } else { $parts.News }
            $notes = $intro + $description
            if ($news) { $notes += $newsIntro + $news }
        } elseif ($ui.Notes.Text -cne $before.Notes) {
            $notes = $ui.Notes.Text
        }
        $record.contentHtml = $notes + $tail
        if ((Get-RecordingUrl $record) -ne "https://rss.com/podcasts/azsecpodcast/$id/") {
            throw 'The show notes conflict with the recording ID. Check the RSS.com links.'
        }
    }
    if ($ui.Teaser.Text -cne $before.Teaser) { Set-EpisodeField $record teaser $ui.Teaser.Text.Trim() }
    return $record
}

function Show-Status([string]$Message, [switch]$Problem) {
    $ui.Status.Foreground = if ($Problem) { '#A02D16' } else { '#335673' }
    $ui.Status.Text = $Message
}

function Update-Dirty {
    if ($state.Loading) { return }
    $selected = @($topicBoxes | Where-Object IsChecked | ForEach-Object Content)
    $ui.TopicCount.Text = "$($selected.Count) of $($topicBoxes.Count) selected"
    $ui.TopicSummary.Text = $selected -join ', '
    $dirty = ($ui.Fetch.IsChecked -ne $state.Before.Fetch) -or ($selected -join ',') -cne $state.Before.Topics
    foreach ($field in $textFields) {
        if ($ui[$field].Text -cne $state.Before[$field]) { $dirty = $true; break }
    }
    $state.Dirty = $dirty
    $ui.Save.IsEnabled = $ui.Fields.IsEnabled -and ($dirty -or $ui.Fetch.IsChecked)
    $ui.Publish.IsEnabled = -not $dirty -and $state.Current -and $state.Current -eq $state.Saved
    if ($dirty) { Show-Status 'Unsaved changes' }
    else { Show-Status $state.Message }
}

function Confirm-Discard {
    return -not $state.Dirty -or [Windows.MessageBox]::Show($window, 'Discard your unsaved changes?',
        'Episode editor', 'YesNo', 'Warning', 'No') -eq 'Yes'
}

function Update-Library {
    $query = $ui.Search.Text.Trim()
    $entries = @($state.Entries | Where-Object { $_.Search.Contains($query, [StringComparison]::OrdinalIgnoreCase) })
    $state.Selecting = $true
    try {
        $ui.Library.ItemsSource = $entries
        $ui.Library.SelectedItem = $entries | Where-Object Number -eq $state.Current
        if ($ui.Library.SelectedItem) { $ui.Library.ScrollIntoView($ui.Library.SelectedItem) }
        $ui.Count.Text = "$($entries.Count) episodes  /  number, title or byline"
    } finally { $state.Selecting = $false }
}

function Set-Library([string]$Source) {
    $state.Source = $Source
    $state.Library = $Source | ConvertFrom-Json
    $state.Entries = @(foreach ($episode in $state.Library.episodes) {
        [pscustomobject]@{
            Number = $episode.number
            Caption = "#$($episode.number)    $($episode.date)"
            Title = $episode.title
            Search = "$($episode.number) $($episode.title) $(Get-Byline $episode)"
        }
    })
}

function Open-Record([int]$Number = 0) {
    if (-not (Confirm-Discard)) { Update-Library; return }
    $episode = $state.Library.episodes | Where-Object number -eq $Number
    $placeholder = $episode -and $episode.PSObject.Properties['placeholder']?.Value
    $parts = if ($episode -and -not $placeholder) { Split-EpisodeHtml $episode }
    $state.Loading = $true
    try {
        $state.Current = $Number
        $state.Parts = $parts
        $state.Before = @{}
        foreach ($field in $textFields) { $ui[$field].Clear() }
        $ui.Fields.IsEnabled = -not $placeholder
        $ui.Number.IsReadOnly = $Number -gt 0
        $ui.Fetch.IsChecked = $Number -eq 0
        $ui.Links.IsReadOnly = $Number -and -not ($parts -and $parts.Items.Success)
        $topics = @()
        if ($episode) {
            $ui.Heading.Text = "Edit episode $Number"
            $ui.Number.Text = $Number
            $ui.Title.Text = $episode.title
            $ui.Date.Text = $episode.date
            $ui.Hosts.Text = $episode.PSObject.Properties['hosts']?.Value
            $ui.HostHint.Text = 'Byline when there are no guests'
            $ui.Guests.Text = @($episode.PSObject.Properties['guests']?.Value | Where-Object { $_ } | ForEach-Object { Get-GuestLine $_ }) -join "`r`n"
            $ui.Teaser.Text = $episode.PSObject.Properties['teaser']?.Value
            $topics = $episode.PSObject.Properties['topics']?.Value
            $ui.NotesLabel.Content = 'Show _notes (original HTML)'
            $ui.NotesHint.Text = 'Byline changes do not rewrite these notes. Edit names and social links here too if needed.'
            $ui.NewsPanel.Visibility = 'Collapsed'
            [Windows.Controls.Grid]::SetColumnSpan($ui.DescriptionPanel, 2)
            $ui.LinksHint.Text = 'One URL and title per line. Recording, transcript and custom markup stay in place.'
            $state.Message = 'Editing locally. The original player and custom markup are retained.'
            if ($placeholder) {
                $ui.Heading.Text = "Episode $Number  /  Read-only placeholder"
                $ui.Notes.Text = $episode.contentHtml
                $state.Message = 'This episode was never recorded.'
            } else {
                $ui.Rss.Text = (Get-RecordingUrl $episode).TrimEnd('/').Split('/')[-1]
                $ui.Notes.Text = $parts.Notes
                $ui.Links.Text = @($parts.Slots | ForEach-Object Line) -join "`r`n"
                if (-not $parts.Items.Success) { $ui.LinksHint.Text = 'Custom link section preserved. Edit it in the source JSON.' }
            }
        } else {
            $ui.Heading.Text = 'New episode'
            $ui.Number.Text = [int]$state.Library.episodes[0].number + 1
            $ui.Date.Text = Get-EpisodeDisplayDate (Get-Date)
            $ui.Hosts.Text = 'Michael and Mark'
            $ui.LinksHint.Text = 'Paste one per line: https://example.com/article Article title. The transcript is added automatically.'
            $state.Message = 'Save updates the local library and pages. Publishing is separate.'
        }
        if (-not $episode -or ($parts -and $parts.Intro)) {
            if ($parts) {
                $ui.Hosts.Text = $parts.Hosts
                $ui.Notes.Text = [Net.WebUtility]::HtmlDecode($parts.Description)
                $ui.News.Text = [Net.WebUtility]::HtmlDecode($parts.News)
            }
            $ui.HostHint.Text = 'As spoken in the introduction'
            $ui.NotesLabel.Content = 'In this episode, we talk _about...'
            $ui.NotesHint.Text = 'Finish the sentences in plain text. The introduction includes your hosts and guests. News is optional.'
            $ui.NewsPanel.Visibility = 'Visible'
            [Windows.Controls.Grid]::SetColumnSpan($ui.DescriptionPanel, 1)
        }
        $ui.GuestHint.Text = 'Name | LinkedIn URL or slug | X handle (both optional)'
        foreach ($box in $topicBoxes) { $box.IsChecked = $box.Content -in $topics }
        foreach ($field in $textFields) { $state.Before[$field] = $ui[$field].Text }
        $state.Before.Topics = ($topicBoxes | Where-Object IsChecked | ForEach-Object Content) -join ','
        $state.Before.Fetch = $ui.Fetch.IsChecked
        $ui.Scroll.ScrollToTop()
        Update-Library
    } finally { $state.Loading = $false }
    Update-Dirty
    if (-not $Number) { [void]$ui.Title.Focus() }
}

function Assert-CurrentSource {
    if ([IO.File]::ReadAllText($jsonPath) -cne $state.Source) {
        throw 'episodes.json changed on disk. Copy your edits and reopen the editor before saving or publishing.'
    }
}

function Save-Record {
    if (-not $ui.Save.IsEnabled) { return }
    $window.Cursor = 'Wait'
    try {
        Assert-CurrentSource
        $library = $state.Source | ConvertFrom-Json
        $record = Get-EditorRecord $library
        $warnings = @()
        if ($ui.Fetch.IsChecked) { Set-NewEpisodeAudio $record -WarningVariable warnings }
        $source = ($library | ConvertTo-Json -Depth 100) + [Environment]::NewLine
        $temp = "$jsonPath.$([guid]::NewGuid()).tmp"
        try {
            [IO.File]::WriteAllText($temp, $source)
            Assert-CurrentSource
            [IO.File]::Move($temp, $jsonPath, $true)
        } finally { [IO.File]::Delete($temp) }
        $state.Saved = 0
        $state.Dirty = $false
        Set-Library $source
        $ui.Search.Clear()
        Open-Record $record.number
        try { Sync-EpisodeDataFiles }
        catch { throw "Episode saved, but page generation failed. Run .\New-Episode.ps1 sync after fixing: $_" }
        $state.Saved = $record.number
        $state.Message = "Episode $($record.number) saved locally. Library and pages updated."
        if ($warnings.Count) { $state.Message += " $($warnings -join ' ')" }
        Update-Dirty
    } catch { Show-Status $_.Exception.Message -Problem }
    finally { $window.ClearValue([Windows.FrameworkElement]::CursorProperty) }
}

function Publish-Record {
    if (-not $ui.Publish.IsEnabled) { return }
    $question = "Commit episode $($state.Current), including all changes to its shared library and generated files, and push the current branch to GitHub? This can deploy the site."
    if ([Windows.MessageBox]::Show($window, $question, 'Publish episode', 'YesNo', 'Warning', 'No') -ne 'Yes') { return }
    try {
        Assert-CurrentSource
        $episode = $state.Library.episodes | Where-Object number -eq $state.Current
        $names = if ($episode.PSObject.Properties['guests']) { (Get-Byline $episode) -replace '^With ', '' }
        Publish-EpisodeToGitHub -EpisodeNumber $episode.number -EpisodeTitle $episode.title -GuestNames $names -Confirmed
        $state.Saved = 0
        $state.Message = "Episode $($episode.number) published to GitHub."
        Update-Dirty
    } catch { Show-Status $_.Exception.Message -Problem }
}

$jsonPath = Join-Path $repoRoot 'data\episodes.json'
$state = @{ Loading = $true; Selecting = $false; Dirty = $false; Saved = 0 }
Set-Library ([IO.File]::ReadAllText($jsonPath))
$xaml = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'EpisodeEditor.xaml'))
$window = [Windows.Markup.XamlReader]::Parse($xaml)
$window.Height = [math]::Min($window.Height, [Windows.SystemParameters]::WorkArea.Height)
$window.Width = [math]::Min($window.Width, [Windows.SystemParameters]::WorkArea.Width)
$ui = @{}
foreach ($match in [regex]::Matches($xaml, 'x:Name="(\w+)"')) {
    $name = $match.Groups[1].Value
    $ui[$name] = $window.FindName($name)
}
$mark = Join-Path $repoRoot 'images\podcast-mark.png'
if (Test-Path -LiteralPath $mark) { $ui.Mark.Source = [Windows.Media.Imaging.BitmapImage]::new([uri]$mark) }
$ui.Topics.Add_SizeChanged({
    $ui.Topics.Columns = [math]::Max(1.0, [math]::Floor($ui.Topics.ActualWidth / 198))
})
$topicBoxes = foreach ($topic in $availableTopics) {
    $box = [Windows.Controls.CheckBox]::new()
    $box.Content = $topic
    $box.ToolTip = $topicExamples[$topic] -join ', '
    $box.Add_Checked({ Update-Dirty })
    $box.Add_Unchecked({ Update-Dirty })
    [void]$ui.Topics.Children.Add($box)
    $box
}
$textFields = 'Title','Number','Date','Rss','Teaser','Hosts','Guests','Notes','News','Links'
foreach ($field in $textFields) { $ui[$field].Add_TextChanged({ Update-Dirty }) }
$ui.Fetch.Add_Click({ Update-Dirty })
$ui.Search.Add_TextChanged({ Update-Library })
$ui.Search.Add_KeyDown({
    if ($_.Key -eq 'Enter' -and $ui.Library.Items.Count) { Open-Record $ui.Library.Items[0].Number }
})
$ui.Library.Add_SelectionChanged({
    if (-not $state.Selecting -and $ui.Library.SelectedItem) { Open-Record $ui.Library.SelectedItem.Number }
})
$ui.New.Add_Click({ Open-Record })
$ui.Save.Add_Click({ Save-Record })
$ui.Publish.Add_Click({ Publish-Record })
$window.Add_Closing({ if (-not (Confirm-Discard)) { $_.Cancel = $true } })
$window.Add_PreviewKeyDown({
    param($sender, $keyEvent)
    if ([Windows.Input.Keyboard]::Modifiers -ne 'Control') { return }
    switch ($keyEvent.Key) {
        'S' { $keyEvent.Handled = $true; Save-Record }
        'N' { $keyEvent.Handled = $true; Open-Record }
        'F' { $keyEvent.Handled = $true; [void]$ui.Search.Focus(); $ui.Search.SelectAll() }
    }
})
$window.Add_ContentRendered({ [void]$ui.Title.Focus() })
Open-Record
[void]$window.ShowDialog()
