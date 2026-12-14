#requires -Version 5.1
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Web.Extensions,System.IO.Compression
$exe=(Resolve-Path (Join-Path $PSScriptRoot '..\dist\Video-dlya-nikogo.exe')).Path
$null=[Reflection.Assembly]::LoadFile($exe)
. (Join-Path $PSScriptRoot '..\src\Video.ps1') -NoShow
function Assert($condition,$message){if(-not $condition){throw $message}}
function Reject($action,$message){$denied=$false;try{& $action}catch{$denied=$true};Assert $denied $message}
$scratch=Join-Path ([IO.Path]::GetTempPath()) ('Video-bridge-test-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($scratch)
$script:settingsPath=Join-Path $scratch 'settings.json'
$json='{"version":1,"action":"session","url":"https://media.example.org/watch","title":"Synthetic video","cookies":[{"domain":".media.example.org","name":"TEST","value":"SYNTHETIC-ONLY","path":"/","secure":true,"httpOnly":true,"hostOnly":false}]}'
function Native-Message([string]$message,[string]$origin){
    $info=New-Object Diagnostics.ProcessStartInfo($exe,$origin)
    $info.UseShellExecute=$false;$info.CreateNoWindow=$true;$info.RedirectStandardInput=$true;$info.RedirectStandardOutput=$true
    # Native messaging is binary framed UTF-8; a console-dependent BOM corrupts its length prefix.
    $process=New-Object Diagnostics.Process;$process.StartInfo=$info
    try{
        # .NET Framework has no ProcessStartInfo.StandardInputEncoding. Start captures Console.InputEncoding.
        $previousEncoding=[Console]::InputEncoding
        try{[Console]::InputEncoding=New-Object Text.UTF8Encoding($false);[void]$process.Start()}finally{[Console]::InputEncoding=$previousEncoding}
        [VideoBridge.Protocol]::Write($process.StandardInput.BaseStream,$message);$process.StandardInput.Close()
        if(-not $process.WaitForExit(10000)){$process.Kill();throw 'Native host timed out.'}
        return ([VideoBridge.Protocol]::Read($process.StandardOutput.BaseStream)|ConvertFrom-Json)
    }finally{$process.Dispose()}
}
function Wait-BridgeJob {
    $deadline=(Get-Date).AddSeconds(15)
    while($script:job -and (Get-Date) -lt $deadline){[Windows.Forms.Application]::DoEvents();Start-Sleep -Milliseconds 35}
    Assert (-not $script:job) 'Fixture did not finish.'
}
try{
    $session=[VideoBridge.Protocol]::Parse($json)
    Assert (([VideoBridge.Protocol]::CookiesText($session)) -match '#HttpOnly_\.media.example.org\tTRUE\t/\tTRUE\t0\tTEST\tSYNTHETIC-ONLY') 'Netscape serialization failed.'
    Reject {[VideoBridge.Protocol]::Parse($json.Replace('.media.example.org','evil.example.net'))} 'Foreign domain accepted.'
    Reject {[VideoBridge.Protocol]::Parse($json.Replace('https:','http:'))} 'Insecure URL accepted.'
    Reject {[VideoBridge.Protocol]::Parse($json.Replace('SYNTHETIC-ONLY','value\nInjected'))} 'Cookie newline injection accepted.'
    Reject {[VideoBridge.Protocol]::Parse($json.Replace('media.example.org/watch','user:pass@media.example.org/watch'))} 'URL credentials accepted.'
    $memory=New-Object IO.MemoryStream(,[BitConverter]::GetBytes(1048577))
    Reject {[VideoBridge.Protocol]::Read($memory)} 'Oversized frame accepted.';$memory.Dispose()
    $archive=[VideoBridge.Setup]::EmbeddedArchive();$unpack=Join-Path $scratch 'extension'
    [VideoBridge.Setup]::ExtractArchive($archive,$unpack);[VideoBridge.Setup]::ExtractArchive($archive,$unpack)
    Assert (@(Get-ChildItem -LiteralPath $unpack -Recurse -File).Count -eq 8) 'EXE does not contain both complete extension variants.'
    [IO.File]::WriteAllText((Join-Path $unpack 'chromium\popup.js'),'USER FILE')
    Reject {[VideoBridge.Setup]::ExtractArchive($archive,$unpack)} 'Extraction overwrote a changed file.'
    $zipMemory=New-Object IO.MemoryStream;$zip=New-Object IO.Compression.ZipArchive($zipMemory,[IO.Compression.ZipArchiveMode]::Create,$true)
    $entry=$zip.CreateEntry('../escape.txt');$entry.Open().Dispose();$zip.Dispose()
    Reject {[VideoBridge.Setup]::ExtractArchive($zipMemory.ToArray(),$unpack)} 'Archive traversal accepted.';$zipMemory.Dispose()
    foreach($browser in @('chrome','opera','firefox','edge')){Assert ([VideoBridge.Setup]::Key($browser) -match 'NativeMessagingHosts') 'Missing browser registration mapping.'}
    [void][VideoBridge.Inbox]::Start()
    $reply=Native-Message '{"version":1,"action":"ping"}' ('chrome-extension://'+[VideoBridge.Protocol]::ChromeId+'/')
    Assert $reply.ok ('Native stdio/pipe ping failed: '+$reply.message+'; inbox: '+[VideoBridge.Inbox]::LastError)
    $reply=Native-Message $json ('chrome-extension://'+[VideoBridge.Protocol]::ChromeId+'/')
    Assert $reply.ok 'Native session transfer failed.'
    $reply=Native-Message $json ('chrome-extension://'+[VideoBridge.Protocol]::ChromeId+'/')
    Assert (-not $reply.ok) 'Pending session was overwritten.'
    Assert (([VideoBridge.Inbox]::Take()).url -eq $session.url) 'Native inbox lost session.'
    $reply=Native-Message '{"version":1,"action":"ping"}' 'chrome-extension://aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa/'
    Assert (-not $reply.ok) 'Foreign extension identity accepted.'
    $reply=Native-Message '{"version":1,"action":"ping"}' ([VideoBridge.Protocol]::FirefoxId)
    Assert $reply.ok 'Firefox native invocation failed.'
    [VideoBridge.Inbox]::Stop()
    $fixture=Join-Path $scratch 'bridge-fixture.exe'
    Add-Type -OutputAssembly $fixture -OutputType ConsoleApplication -TypeDefinition @'
using System;
using System.IO;
using System.Linq;
using System.Threading;
public static class Fixture {
 public static void Main(string[] args){
  int i=Array.IndexOf(args,"--cookies");
  if(i<0||args.Contains("--cookies-from-browser")){Environment.Exit(3);return;}
  string file=args[i+1],temp=Environment.GetEnvironmentVariable("TEMP");
  if(Path.GetDirectoryName(file)!=temp||!File.ReadAllText(file).Contains("SYNTHETIC-ONLY")){Environment.Exit(4);return;}
  Console.WriteLine("Cookie: SYNTHETIC-ONLY");
  if(args.Contains("--wait"))Thread.Sleep(20000);
 }
}
'@
    function Detect {$script:yt=$fixture}
    Detect
    function Confirm-BrowserSession($Choice,[uri]$Target,[string]$Operation){return $script:allowSession}
    $f.Show();$timer.Start();$useBrowser.Checked=$true;$authMethod.SelectedIndex=1;$url.Text=$session.url
    $script:extensionSession=$session;$script:allowSession=$false
    Reject {Request-BrowserAuthorization $session.url 'formats'} 'Refusing extension session still grants access.'
    $script:allowSession=$true
    Reject {Request-BrowserAuthorization ($session.url+'?other') 'formats'} 'Session used for a different URL.'
    $grant=Request-BrowserAuthorization $session.url 'formats';Add-FormatTasks $grant $session.url
    Assert ($script:queue.Count -eq 2 -and -not $script:extensionSession) 'Session was not consumed for bounded format operation.'
    Start-Queue;$temporary=$script:job.PrivateTemp;Wait-BridgeJob
    Assert ($bar.Value -eq 100 -and -not (Test-Path -LiteralPath $temporary)) ('Session file handoff or cleanup failed: '+$status.Text)
    Assert (-not $script:preparedExtensionSession -and -not $script:current -and $log.Text -notmatch 'SYNTHETIC-ONLY') 'Session retained or logged after completion.'
    $script:extensionSession=[VideoBridge.Protocol]::Parse($json);$grant=Request-BrowserAuthorization $session.url 'download'
    $arguments=@(Get-CommonArgs $grant $session.url)+@('--wait')
    Add-Task $fixture $arguments 'Cancel bridge fixture' '' '' $session.url;Start-Queue
    $temporary=$script:job.PrivateTemp
    Assert (Test-Path -LiteralPath (Join-Path $temporary 'browser-session.txt')) 'Missing per-operation cookie file.'
    $cancel.PerformClick();Wait-BridgeJob
    Assert (-not (Test-Path -LiteralPath $temporary)) 'Session cookie file survived cancellation.'
    $script:extensionSession=[VideoBridge.Protocol]::Parse($json);$script:extensionSession.ReceivedUtc=[datetime]::UtcNow.AddMinutes(-6)
    Reject {Request-BrowserAuthorization $session.url 'download'} 'Expired session accepted.'
    Write-Host 'PASS embedded variants, safe extraction, validation, native stdio/pipe for Chromium and Firefox, bounded consent, expiry, temp cookie handoff and cleanup on success/cancel'
}finally{
    [VideoBridge.Inbox]::Stop()
    if($script:job){$script:job.Stop();Dispose-MediaJob}
    $timer.Stop();$bridgeTimer.Dispose();$titleTimer.Dispose();$timer.Dispose();$f.Dispose()
    # This directory was created above with an unguessable name for this test only.
    $resolved=[IO.Path]::GetFullPath($scratch)
    if([IO.Path]::GetDirectoryName($resolved) -eq [IO.Path]::GetTempPath().TrimEnd('\') -and [IO.Path]::GetFileName($resolved).StartsWith('Video-bridge-test-')){Remove-Item -LiteralPath $resolved -Recurse -Force}
}
