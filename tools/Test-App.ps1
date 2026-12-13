#requires -Version 5.1
param([string]$MediaUrl='http://127.0.0.1:18761/logseer-test.mp4', [string]$TestFile, [string]$OutputRoot=(Join-Path $env:TEMP ('Video-test-'+[guid]::NewGuid().ToString('N'))))
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\src\Video.ps1') -NoShow
$script:settingsPath=Join-Path $OutputRoot 'settings.json'
function Assert($condition,$message) { if (-not $condition) { throw $message } }
function ErrorBox([string]$s) { throw $s }
if ($TestFile) {
    $script:fixtureUri=([uri](Get-Item -LiteralPath $TestFile).FullName).AbsoluteUri
    $script:productionCommon=(Get-Command Get-CommonArgs).ScriptBlock
    function Valid-Url { $script:fixtureUri }
    function Get-CommonArgs { & $script:productionCommon; '--enable-file-urls' }
}
function Wait-Job {
    $deadline=(Get-Date).AddSeconds(90)
    while ($script:job -and (Get-Date) -lt $deadline) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 40 }
    Assert (-not $script:job) 'Media job timed out.'
    Assert ($bar.Value -eq 100) $log.Text
}
function Streams($path) {
    $json=& $script:probe -v error -show_streams -of json $path
    Assert ($LASTEXITCODE -eq 0) ('ffprobe failed: '+$path)
    @((($json -join "`n") | ConvertFrom-Json).streams.codec_type)
}
try {
    Assert ($script:yt -and $script:ff -and $script:probe) 'Required tools not detected.'
    Assert ($f.Text -like '*Видео для никого*') 'Russian title missing.'
    Assert ($f.BackColor.R -eq 16) 'Dark theme missing.'
    $f.Show(); $timer.Start()
    $url.Text=$MediaUrl
    if ($TestFile) {
        Add-Task $script:yt @('--ignore-config','--enable-file-urls','--no-playlist','-F','--',$script:fixtureUri) 'Formats fixture'
        Start-Queue
    } else { $inspect.PerformClick() }
    Wait-Job
    foreach($index in 0..2) {
        $mode.SelectedIndex=$index
        $folder.Text=Join-Path $OutputRoot ('mode-'+$index)
        $name.Text='test'
        $start.PerformClick(); Wait-Job
        $video=Join-Path $folder.Text 'test.mp4'; $sound=Join-Path $folder.Text 'test.mp3'
        if ($index -ne 1) { $s=Streams $video; Assert ($s -contains 'video' -and $s -contains 'audio') 'Video lacks video/audio streams.' }
        if ($index -ne 0) { $s=Streams $sound; Assert ($s -contains 'audio' -and $s -notcontains 'video') 'Audio stream test failed.' }
        Write-Host ('PASS mode '+$index)
    }
    $before=(Get-FileHash $video).Hash; $beforeAudio=(Get-FileHash $sound).Hash
    $start.PerformClick(); Wait-Job
    Assert ((Get-FileHash $video).Hash -eq $before) 'Existing video overwritten.'
    Assert ((Get-FileHash $sound).Hash -eq $beforeAudio) 'Existing audio overwritten.'
    Assert ($script:queue.Count -eq 0 -and -not $script:manifest) 'Temporary queue/manifest not cleaned.'
    Write-Host 'PASS formats, dependency detection, three modes, no overwrite, cleanup'
    Write-Host ('Output: '+$OutputRoot)
} finally {
    if ($script:job) { $script:job.Stop(); $script:job.Dispose(); $script:job=$null }
    $timer.Stop(); $timer.Dispose(); $f.Dispose(); Clean-Manifest; Clean-AudioTemps
}
