#requires -Version 5.1
param()
$ErrorActionPreference = 'Stop'
function File-Sha256([string]$Path) { $sha=[Security.Cryptography.SHA256]::Create(); try { [BitConverter]::ToString($sha.ComputeHash([IO.File]::ReadAllBytes($Path))).Replace('-','') } finally { $sha.Dispose() } }
$root = Split-Path $PSScriptRoot -Parent
Set-Location $root
New-Item -ItemType Directory -Force build,dist | Out-Null
$source = Join-Path $root 'src\Video.ps1'
$bytes = [IO.File]::ReadAllBytes($source)
if ($bytes.Length -lt 1000 -or $bytes[0] -ne 239 -or $bytes[1] -ne 187 -or $bytes[2] -ne 191) { throw 'PowerShell source must have UTF-8 BOM.' }
$tokens=$null; $errors=$null
$null=[Management.Automation.Language.Parser]::ParseFile($source,[ref]$tokens,[ref]$errors)
if ($errors.Count) { throw ($errors | Out-String) }
$compiler = Join-Path ([Runtime.InteropServices.RuntimeEnvironment]::GetRuntimeDirectory()) 'csc.exe'
if (-not (Test-Path $compiler)) { throw 'Run this build with Windows PowerShell 5.1 x64 (.NET Framework compiler required).' }
$output = 'dist\Video-dlya-nikogo.exe'
$hash=(File-Sha256 $source)
[IO.File]::WriteAllText((Join-Path $root 'build\payload.sha256'),$hash,[Text.Encoding]::ASCII)
$arguments=@('/nologo','/target:winexe','/platform:x64','/optimize+',('/out:'+$output),'/reference:System.Windows.Forms.dll',('/resource:'+$source+',payload'),'/resource:build\payload.sha256,payload.sha256')
$arguments+=('/reference:'+[PSObject].Assembly.Location)
& $compiler @arguments 'src\Launcher.cs'
if ($LASTEXITCODE -ne 0) { throw 'Compiler failed.' }
$process=Start-Process -FilePath (Join-Path $root $output) -ArgumentList '--self-check' -PassThru -WindowStyle Hidden
if (-not $process.WaitForExit(30000)) { $process.Kill(); throw 'EXE self-check timed out.' }
$process.Refresh()
if ($process.ExitCode -ne 0) { throw "EXE self-check failed: $($process.ExitCode)" }
$sum=(File-Sha256 (Join-Path $root $output)).ToLowerInvariant()+'  '+(Split-Path $output -Leaf)
[IO.File]::WriteAllText((Join-Path $root ($output+'.sha256')),$sum+"`r`n",[Text.Encoding]::ASCII)
Write-Host "Built and verified $output"
