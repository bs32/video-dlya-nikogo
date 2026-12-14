#requires -Version 5.1
param([Parameter(Mandatory=$true)][string]$TestFile)
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\src\Video.ps1') -NoShow
function Assert($condition,$message){if(-not $condition){throw $message}}
function ErrorBox([string]$message){throw $message}
function Wait-TitleJob {
    $deadline=(Get-Date).AddSeconds(60)
    while($script:job -and (Get-Date) -lt $deadline){[Windows.Forms.Application]::DoEvents();Start-Sleep -Milliseconds 40}
    Assert (-not $script:job -and $bar.Value -eq 100) $log.Text
}
$scratch=Join-Path ([IO.Path]::GetTempPath()) ('Video-title-test-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($scratch)
$script:settingsPath=Join-Path $scratch 'settings.json'
try{
    $title='Демонстрация 100%'
    $fixture=Join-Path $scratch ($title+'.mp4')
    Copy-Item -LiteralPath $TestFile -Destination $fixture
    $script:fixtureUri=([uri]$fixture).AbsoluteUri
    $url.Text=$script:fixtureUri
    $f.Show();$timer.Start()
    $arguments=@(Get-RequestArgs)+@(Get-TitleLookupArgs)+@('--enable-file-urls','--',$script:fixtureUri)
    Assert ($arguments -contains '--skip-download' -and $arguments -notcontains '--cookies-from-browser') 'Title lookup downloads media or reads a browser by default.'
    Add-Task $script:yt $arguments 'Получение названия' '' '' $script:fixtureUri;Start-Queue;Wait-TitleJob
    Assert ($name.Text -eq $title -and -not $script:nameEdited) 'Metadata title was not inserted into the filename field.'
    Assert (@(Get-ChildItem $scratch -Filter *.mp4).Count -eq 1) 'Metadata lookup created a media copy.'
    $script:commonBeforeTitleTest=(Get-Command Get-CommonArgs).ScriptBlock
    function Get-CommonArgs($Authorization=$null,[string]$Value='') { & $script:commonBeforeTitleTest $Authorization $Value; '--enable-file-urls' }
    function Valid-Url {$script:fixtureUri}
    $folder.Text=Join-Path $scratch 'output'
    # Browser tab titles can contain a site suffix. Automatic downloads must use source metadata.
    $script:settingAutoName=$true;try{$name.Text='Предварительное название вкладки'}finally{$script:settingAutoName=$false}
    $start.PerformClick();Wait-TitleJob
    Assert (Test-Path -LiteralPath (Join-Path $folder.Text ($title+'.mp4'))) 'Filename differs from displayed title or literal percent was mishandled.'
    $name.Text='Моё имя'
    $null=Receive-TitleLine '__VDN_TITLE__"Another title"' $script:fixtureUri
    Assert ($name.Text -eq 'Моё имя') 'Manual filename was overwritten.'
    $script:nameEdited=$false;$url.Text='https://media.example.org/new'
    Set-VideoTitle 'Late result' 'https://media.example.org/old'
    Assert (-not $name.Text) 'Late metadata for an old link changed the filename.'
    Assert ((Get-SafeVideoName 'CON') -eq '_CON') 'Reserved filename was not sanitized.'
    Assert ((Get-SafeVideoName 'Name: / example?') -notmatch '[:/?]') 'Invalid Windows filename characters remain.'
    $useBrowser.Checked=$true;$script:job=$null
    Start-TitleLookup 'https://media.example.org/test'
    Assert (-not $script:job) 'Background title lookup accessed a browser-enabled session.'
    Write-Host 'PASS real metadata lookup, no media during lookup, title filename with Cyrillic/percent, manual override, stale results and auth-safe background lookup'
}finally{
    if($script:job){$script:job.Stop();Dispose-MediaJob}
    $titleTimer.Stop();$titleTimer.Dispose();$timer.Stop();$timer.Dispose();$f.Dispose()
    foreach($path in @((Join-Path $scratch 'settings.json'),(Join-Path $scratch 'Демонстрация 100%.mp4'),(Join-Path $scratch 'output\Демонстрация 100%.mp4'))){if(Test-Path -LiteralPath $path){[IO.File]::Delete($path)}}
    if(Test-Path -LiteralPath (Join-Path $scratch 'output')){[IO.Directory]::Delete((Join-Path $scratch 'output'))}
    if(Test-Path -LiteralPath $scratch){[IO.Directory]::Delete($scratch)}
}
