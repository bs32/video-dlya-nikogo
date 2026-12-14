#requires -Version 5.1
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\src\Video.ps1') -NoShow
function Assert($condition,$message){if(-not $condition){throw $message}}
$scratch=Join-Path ([IO.Path]::GetTempPath()) ('Video-auth-test-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($scratch)
$script:settingsPath=Join-Path $scratch 'settings.json'
$script:consentTest=@{Allowed=$false;Count=0}
function Confirm-BrowserSession($Choice,[uri]$Target,[string]$Operation){$script:consentTest.Count++;return $script:consentTest.Allowed}
function Wait-TestJob {
    $deadline=(Get-Date).AddSeconds(15)
    while($script:job -and (Get-Date) -lt $deadline){[Windows.Forms.Application]::DoEvents();Start-Sleep -Milliseconds 40}
    Assert (-not $script:job) 'Fixture did not finish.'
}
try{
    Assert (-not $useBrowser.Checked) 'Browser access must default to off.'
    foreach($arguments in @(@(Get-FormatArgs),@(Get-CommonArgs))){
        Assert ($arguments -contains '--no-cookies-from-browser' -and $arguments -notcontains '--cookies-from-browser') 'Default request reads a browser.'
        Assert ($arguments -contains '--no-cookies' -and $arguments -contains '--no-cache-dir') 'Cookie-file export/cache guard missing.'
    }
    $fixture=Join-Path $scratch 'auth-fixture.exe'
    Add-Type -OutputAssembly $fixture -OutputType ConsoleApplication -TypeDefinition @'
using System;
using System.IO;
using System.Linq;
using System.Threading;
public static class AuthFixture {
 public static void Main(string[] args) {
  int index=Array.IndexOf(args,"--cookies-from-browser");
  if(index<0 || index+1>=args.Length || args[index+1]!=@"chrome:C:\Profiles\Тест пользователя"){Environment.Exit(3);return;}
  string temporary=Environment.GetEnvironmentVariable("TEMP");
  if(!Path.GetFileName(temporary).StartsWith("VideoDlyaNikogo-session-")){Environment.Exit(4);return;}
  File.WriteAllText(Path.Combine(temporary,"cookies.synthetic"),"SYNTHETIC TEST DATA ONLY");
  Console.WriteLine(args[index+1]);
  Console.WriteLine("Cookie: TEST-COOKIE-SECRET");
  Console.WriteLine("Authorization: TEST-AUTH-SECRET");
  if(args.Contains("--wait"))Thread.Sleep(20000);
 }
}
'@
    # Hold the fake executable fixed so no real browser/profile is ever read.
    function Detect {$script:yt=$fixture}
    $script:yt=$fixture
    $f.Show();$timer.Start()
    $url.Text='https://www.youtube.com/watch?v=example'
    $useBrowser.Checked=$true
    $invalid=$false;try{$null=Request-BrowserAuthorization $url.Text 'formats'}catch{$invalid=$true}
    Assert ($invalid -and $script:consentTest.Count -eq 0) 'Missing browser was not rejected before consent.'
    $authBrowser.SelectedIndex=1;$authProfile.Text='C:\Profiles\Тест пользователя'
    $inspect.PerformClick()
    Assert ($null -eq $script:job -and $script:queue.Count -eq 0 -and $null -eq $script:browserGrant) 'Refusing consent launched a process.'
    Assert ($status.Text -match 'отменена' -and $script:consentTest.Count -eq 1) 'Refused consent was not reported.'
    $script:consentTest.Allowed=$true
    $inspect.PerformClick()
    Assert ($null -ne $script:job) 'Approved request did not start.'
    $privateTemp=$script:job.PrivateTemp
    Assert ($privateTemp -and (Test-Path -LiteralPath $privateTemp)) 'Authenticated job does not isolate TEMP.'
    Wait-TestJob
    Assert ($bar.Value -eq 100) 'Argument handoff to fixture failed.'
    Assert (-not (Test-Path -LiteralPath $privateTemp)) 'Temporary session data survived completion.'
    Assert ($log.Text -notmatch 'TEST-COOKIE-SECRET|TEST-AUTH-SECRET|Тест пользователя') 'Session/profile information leaked to log.'
    $grant=Request-BrowserAuthorization $url.Text 'formats'
    $denied=$false;try{$null=Get-FormatArgs $grant 'https://www.youtube.com/watch?v=another'}catch{$denied=$true}
    Assert $denied 'Consent was reused for another URL.'
    $grant=Request-BrowserAuthorization $url.Text 'formats'
    $denied=$false;try{$null=Get-FormatArgs $grant 'https://www.youtube.com/watch?v=EXAMPLE'}catch{$denied=$true}
    Assert $denied 'Case-sensitive video ID was not bound to consent.'
    $grant=Request-BrowserAuthorization $url.Text 'formats'
    $denied=$false;try{$null=Get-CommonArgs $grant $url.Text}catch{$denied=$true}
    Assert $denied 'Format consent was reused for downloading.'
    $grant=Request-BrowserAuthorization $url.Text 'formats';$null=Get-FormatArgs $grant $url.Text
    $denied=$false;try{$null=Get-FormatArgs $grant $url.Text}catch{$denied=$true}
    Assert $denied 'Consumed consent was reused.'
    $grant=Request-BrowserAuthorization $url.Text 'formats'
    $arguments=@(Get-FormatArgs $grant $url.Text)+@('--wait')
    Add-Task $fixture $arguments 'Cancellation fixture';Start-Queue
    $privateTemp=$script:job.PrivateTemp
    $deadline=(Get-Date).AddSeconds(10)
    while(-not (Test-Path -LiteralPath (Join-Path $privateTemp 'cookies.synthetic')) -and (Get-Date) -lt $deadline){[Windows.Forms.Application]::DoEvents();Start-Sleep -Milliseconds 40}
    Assert (Test-Path -LiteralPath (Join-Path $privateTemp 'cookies.synthetic')) 'Cancellation fixture did not create its temporary marker.'
    $cancel.PerformClick();Wait-TestJob
    Assert (-not (Test-Path -LiteralPath $privateTemp)) 'Temporary session data survived cancellation.'
    $folder.Text=$scratch;Save-Settings
    $saved=Get-Content -LiteralPath $script:settingsPath -Raw | ConvertFrom-Json
    Assert (@($saved.PSObject.Properties.Name).Count -eq 1 -and $saved.folder -eq $scratch) 'Authorization/profile persisted in settings.'
    $text=Get-BrowserConsentText (Get-BrowserChoice) ([uri]$url.Text) 'formats'
    Assert ($text -match 'других сайтов' -and $text -match 'Нет — отменить' -and $text -match 'TEMP') 'Consent omits data scope or cancellation/temporary-file details.'
    Assert ((Get-ToolDiagnostic 'ERROR: Failed to decrypt with DPAPI').Priority -gt 100) 'Browser decryption error lost to generic login failure.'
    Write-Host 'PASS default off, explicit/refused consent, single operation/URL, safe argument handoff, redaction, settings privacy, TEMP cleanup on success/cancel'
}finally{
    if($script:job){$script:job.Stop();Dispose-MediaJob}
    $timer.Stop();$timer.Dispose();$f.Dispose()
    foreach($file in @('auth-fixture.exe','settings.json')){if(Test-Path -LiteralPath (Join-Path $scratch $file)){[IO.File]::Delete((Join-Path $scratch $file))}}
    if(Test-Path -LiteralPath $scratch){[IO.Directory]::Delete($scratch)}
}
