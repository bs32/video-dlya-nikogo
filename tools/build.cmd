@echo off
setlocal
cd /d "%~dp0.."
if not exist build mkdir build
if not exist dist mkdir dist
python tools\embed.py src\Video.ps1 build\payload.h || exit /b 1
if not defined VCToolsInstallDir (
  for /f "usebackq delims=" %%i in (`"%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe" -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath`) do call "%%i\Common7\Tools\VsDevCmd.bat" -arch=x64 -host_arch=x64
)
cl /nologo /TC /O2 /GS- /Zl /Ibuild /c src\launcher.c /Fobuild\launcher.obj || exit /b 1
link /nologo /entry:mainCRTStartup /subsystem:windows /machine:x64 /nodefaultlib /dynamicbase /nxcompat /out:dist\Video-dlya-nikogo.exe build\launcher.obj kernel32.lib user32.lib || exit /b 1
exit /b 0
