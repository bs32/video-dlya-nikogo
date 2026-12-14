#requires -Version 5.1
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\src\Video.ps1') -NoShow
function Assert($condition,$message){if(-not $condition){throw $message}}
$savedRuntime=$script:runtime
$scratch=Join-Path ([IO.Path]::GetTempPath()) ('Video-diagnostics-'+[guid]::NewGuid().ToString('N'))
try{
    Assert (Test-NeedsJsRuntime 'https://youtu.be/example') 'Short link not recognized.'
    Assert (Test-NeedsJsRuntime 'https://www.youtube.com/watch?v=example') 'Site host not recognized.'
    Assert (-not (Test-NeedsJsRuntime 'https://youtube.com.example.org/test')) 'Unrelated host incorrectly matched.'
    $script:runtime=$null
    $blocked=$false;try{Assert-RequestPrerequisites 'https://www.youtube.com/watch?v=example'}catch{$blocked=$true}
    Assert $blocked 'Site request started without a supported runtime.'
    Assert-RequestPrerequisites 'https://example.org/fixture.mp4'
    $oldDeno=[pscustomobject]@{Name='deno';Supported=$false;Path='C:\old\deno.exe';Version=[version]'2.2.0'}
    $nodeRuntime=[pscustomobject]@{Name='node';Supported=$true;Path='C:\JS tools\node.exe';Version=[version]'22.0.0'}
    $denoRuntime=[pscustomobject]@{Name='deno';Supported=$true;Path='C:\JS tools\deno.exe';Version=[version]'2.3.0'}
    Assert ((Select-JsRuntime $oldDeno $nodeRuntime).Name -eq 'node') 'Node fallback failed.'
    Assert ((Select-JsRuntime $denoRuntime $nodeRuntime).Name -eq 'deno') 'Deno preference failed.'
    foreach($runtime in @($nodeRuntime,$denoRuntime)){
        $script:runtime=$runtime
        Assert-RequestPrerequisites 'https://youtu.be/example'
        foreach($arguments in @(@(Get-FormatArgs),@(Get-CommonArgs))){
            $position=[Array]::IndexOf($arguments,'--js-runtimes')
            Assert ($position -ge 0 -and $arguments[$position+1] -eq ($runtime.Name+':'+$runtime.Path)) 'Formats/download runtime arguments differ.'
            Assert ($arguments -notcontains '--cookies' -and $arguments -notcontains '--cookies-from-browser') 'Unexpected account access.'
        }
    }
    $script:runtime=$savedRuntime
    $script:diagnostic=$null
    Observe-ToolLine 'WARNING: No supported JavaScript runtime could be found.'
    Observe-ToolLine "ERROR: [youtube] example: Sign in to confirm you're not a bot."
    Observe-ToolLine 'WARNING: JavaScript runtime not supported'
    Assert ($script:diagnostic.Priority -eq 100) 'Authentication error was replaced by a weaker warning.'
    Assert ((Get-ToolDiagnostic 'ERROR: This video is DRM protected').Message -match 'DRM') 'DRM error was not classified.'
    Assert ($null -eq (Get-ToolDiagnostic 'Ordinary output')) 'Ordinary output was classified as an error.'
    [void][IO.Directory]::CreateDirectory($scratch)
    $fixture=Join-Path $scratch 'failure.exe'
    Add-Type -OutputAssembly $fixture -OutputType ConsoleApplication -TypeDefinition @'
using System;
public static class FailureFixture {
 public static void Main(string[] args) {
  if(args.Length == 1 && args[0] == "no-updates") { Environment.Exit(-1978335189); return; }
  Console.Error.WriteLine("WARNING: No supported JavaScript runtime could be found.");
  Console.Error.WriteLine("ERROR: [youtube] example: Sign in to confirm you're not a bot.");
  Environment.Exit(1);
 }
}
'@
    $script:queue.Clear(); Add-Task $fixture @() 'Test diagnostic output'; $timer.Start(); Start-Queue
    $deadline=(Get-Date).AddSeconds(15)
    while($script:job -and (Get-Date) -lt $deadline){[Windows.Forms.Application]::DoEvents();Start-Sleep -Milliseconds 40}
    Assert (-not $script:job) 'Fixture did not finish.'
    Assert ($bar.Value -eq 0 -and $status.Text -match 'подтверждения входа') 'Failed job showed a generic result or success.'
    Assert ($log.Text -match '\[ПОДСКАЗКА\]') 'Actionable failure explanation missing from log.'
    Add-Task $fixture @('no-updates') 'WinGet: fixture'; Start-Queue
    $deadline=(Get-Date).AddSeconds(15)
    while($script:job -and (Get-Date) -lt $deadline){[Windows.Forms.Application]::DoEvents();Start-Sleep -Milliseconds 40}
    Assert (-not $script:job -and $bar.Value -eq 100) 'No available updates incorrectly aborted the tools queue.'
    Write-Host 'PASS runtime preflight, Deno/Node selection, shared arguments, diagnostics priority and failed-process UI result'
}finally{
    if($script:job){$script:job.Stop();$script:job.Dispose();$script:job=$null}
    $timer.Stop();$timer.Dispose();$f.Dispose()
    if(Test-Path -LiteralPath (Join-Path $scratch 'failure.exe')){[IO.File]::Delete((Join-Path $scratch 'failure.exe'))}
    if(Test-Path -LiteralPath $scratch){[IO.Directory]::Delete($scratch)}
}
