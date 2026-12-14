#requires -Version 5.1
param([switch]$NoShow)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms,System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
Add-Type -TypeDefinition @'
using System;
using System.Diagnostics;
using System.Collections.Concurrent;
using System.Text;
public sealed class MediaJob : IDisposable {
 public readonly ConcurrentQueue<string> Lines = new ConcurrentQueue<string>();
 public Process P;
 public string PrivateTemp { get; private set; }
 public bool CleanupFailed { get; private set; }
 private string tempParent;
 public void Start(string exe, string args) { Start(exe,args,false); }
 public void Start(string exe, string args, bool browserSession) { Start(exe,args,browserSession,null); }
 public void Start(string exe, string args, bool browserSession, string sessionCookies) {
  var i = new ProcessStartInfo(exe,args) { UseShellExecute=false, CreateNoWindow=true, RedirectStandardOutput=true, RedirectStandardError=true, StandardOutputEncoding=Encoding.UTF8, StandardErrorEncoding=Encoding.UTF8 };
  if(browserSession) {
   tempParent=System.IO.Path.GetFullPath(System.IO.Path.GetTempPath());
   PrivateTemp=System.IO.Path.Combine(tempParent,"VideoDlyaNikogo-session-"+Guid.NewGuid().ToString("N"));
   System.IO.Directory.CreateDirectory(PrivateTemp);
   i.EnvironmentVariables["TEMP"]=PrivateTemp; i.EnvironmentVariables["TMP"]=PrivateTemp;
   if(sessionCookies!=null){var cookieFile=System.IO.Path.Combine(PrivateTemp,"browser-session.txt");System.IO.File.WriteAllText(cookieFile,sessionCookies,new UTF8Encoding(false));i.Arguments=i.Arguments.Replace("__VDN_SESSION_COOKIES__",cookieFile);}
  }
  P = new Process(); P.StartInfo=i;
  P.OutputDataReceived += (s,e)=>{if(e.Data!=null)Lines.Enqueue(e.Data);};
  P.ErrorDataReceived += (s,e)=>{if(e.Data!=null)Lines.Enqueue(e.Data);};
  if(!P.Start())throw new Exception("Process start failed"); P.BeginOutputReadLine(); P.BeginErrorReadLine();
 }
 public string Next(){string s;return Lines.TryDequeue(out s)?s:null;}
 public bool Exited { get {return P.HasExited;} }
 public int Complete(){P.WaitForExit();return P.ExitCode;}
 public void Stop(){if(P==null||P.HasExited)return; using(var k=Process.Start(new ProcessStartInfo(System.IO.Path.Combine(Environment.SystemDirectory,"taskkill.exe"),"/PID "+P.Id+" /T /F"){UseShellExecute=false,CreateNoWindow=true})){k.WaitForExit(3000);} if(!P.HasExited)P.Kill();P.WaitForExit(3000);}
 public void Dispose(){
  bool stopped=P==null;
  if(P!=null){try{stopped=P.HasExited;}catch(InvalidOperationException){stopped=true;}P.Dispose();}
  if(PrivateTemp==null)return;
  if(!stopped){CleanupFailed=true;return;}
  // Only remove this job's generated child of its original TEMP directory.
  string full=System.IO.Path.GetFullPath(PrivateTemp);
  if(!String.Equals(System.IO.Path.GetDirectoryName(full).TrimEnd('\\'),tempParent.TrimEnd('\\'),StringComparison.OrdinalIgnoreCase) || !System.IO.Path.GetFileName(full).StartsWith("VideoDlyaNikogo-session-",StringComparison.Ordinal)){CleanupFailed=true;return;}
  for(int attempt=0;attempt<3;attempt++){
   try{if(System.IO.Directory.Exists(full))System.IO.Directory.Delete(full,true);return;}
   catch(System.IO.IOException){}catch(UnauthorizedAccessException){}
   System.Threading.Thread.Sleep(100);
  }
  CleanupFailed=true;
 }
}
'@
# Browser session use is opt-in per operation; no credentials are stored in settings.
$script:runtimeCache=@{}; $script:runtime=$null; $script:diagnostic=$null
$script:browserGrant=$null; $script:privateLogValues=New-Object 'System.Collections.Generic.List[string]'
$script:extensionSession=$null;$script:preparedExtensionSession=$null
$script:nameEdited=$false;$script:settingAutoName=$false;$script:lastLinkEdit=Get-Date;$script:attemptedTitleUrl=''
$script:job=$null; $script:queue=New-Object 'System.Collections.Generic.Queue[object]'; $script:cancelled=$false; $script:manifest=$null; $script:both=$false; $script:phase=''; $script:current=$null; $script:audioTemps=New-Object 'System.Collections.Generic.List[string]'
$script:homeDir=if($env:VIDEO_PORTABLE_HOME){$env:VIDEO_PORTABLE_HOME}else{$PSScriptRoot}
$script:settingsPath=Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'VideoDlyaNikogo\settings.json'
$script:settings=@{}
try{if(Test-Path -LiteralPath $script:settingsPath){$j=Get-Content -LiteralPath $script:settingsPath -Raw -Encoding UTF8|ConvertFrom-Json;foreach($p in $j.PSObject.Properties){$script:settings[$p.Name]=$p.Value}}}catch{}
function Color($s){[Drawing.ColorTranslator]::FromHtml($s)}
$bg=Color '#10151F';$panel=Color '#192331';$ink=Color '#E9EFF8';$muted=Color '#A6B6C9';$accent=Color '#51D6BA';$field=Color '#243245'
$f=New-Object Windows.Forms.Form;$f.Text='Видео для никого  •  v0.2.0';$f.StartPosition='CenterScreen';$f.ClientSize=New-Object Drawing.Size(1120,790);$f.BackColor=$bg;$f.ForeColor=$ink;$f.Font=New-Object Drawing.Font('Segoe UI',10);$f.AutoScaleMode='Dpi';$f.AutoScroll=$true;$f.MaximizeBox=$false;$f.FormBorderStyle='Sizable';$f.AutoScrollMinSize=New-Object Drawing.Size(1120,790);$f.MinimumSize=New-Object Drawing.Size(700,500)
function Place($parent,$control,$x,$y,$w,$h){$control.Location=New-Object Drawing.Point($x,$y);$control.Size=New-Object Drawing.Size($w,$h);$parent.Controls.Add($control);$control}
function Label($parent,$text,$x,$y,$w,$h=24,$size=10,$color=$muted){$c=New-Object Windows.Forms.Label;$c.Text=$text;$c.ForeColor=$color;$c.Font=New-Object Drawing.Font('Segoe UI',$size);Place $parent $c $x $y $w $h}
function Box($parent,$text,$x,$y,$w,$h=27){$c=New-Object Windows.Forms.TextBox;$c.Text=$text;$c.BackColor=$field;$c.ForeColor=$ink;$c.BorderStyle='FixedSingle';Place $parent $c $x $y $w $h}
function Combo($parent,$items,$index,$x,$y,$w){$c=New-Object Windows.Forms.ComboBox;$c.DropDownStyle='DropDownList';$c.BackColor=$field;$c.ForeColor=$ink;[void]$c.Items.AddRange([object[]]$items);$c.SelectedIndex=$index;Place $parent $c $x $y $w 29}
function Button($parent,$text,$x,$y,$w,$h=34,$primary=$false){$c=New-Object Windows.Forms.Button;$c.Text=$text;$c.FlatStyle='Flat';$c.FlatAppearance.BorderSize=0;$c.BackColor=if($primary){$accent}else{$field};$c.ForeColor=if($primary){$bg}else{$ink};$c.Cursor=[Windows.Forms.Cursors]::Hand;Place $parent $c $x $y $w $h}
function Check($parent,$text,$x,$y,$w,$checked=$false){$c=New-Object Windows.Forms.CheckBox;$c.Text=$text;$c.ForeColor=$ink;$c.Checked=$checked;Place $parent $c $x $y $w 26}
function Panel($parent,$x,$y,$w,$h){$c=New-Object Windows.Forms.Panel;$c.BackColor=$panel;Place $parent $c $x $y $w $h}
$null=Label $f 'ВИДЕО ДЛЯ НИКОГО' 24 16 690 45 26 $ink
$null=Label $f 'ЛОКАЛЬНАЯ МЕДИАТЕКА  /  VIDEO · AUDIO · BOTH' 28 62 700 24 10 $accent
$dep=Label $f 'Проверка инструментов…' 740 30 350 45 10 $muted
$inputPanel=Panel $f 24 94 1072 113
$null=Label $inputPanel 'Ссылка на ролик или плейлист' 16 8 600
$url=Box $inputPanel '' 16 35 840 28
$paste=Button $inputPanel 'Вставить' 868 32 91
$inspect=Button $inputPanel 'Форматы' 968 32 88
$null=Label $inputPanel 'Получайте только материалы, которые разрешено сохранять.' 16 75 1000 24 9
$left=Panel $f 24 220 522 447
$right=Panel $f 558 220 538 447
$tabs=New-Object Windows.Forms.TabControl;$tabs.Location=New-Object Drawing.Point(10,10);$tabs.Size=New-Object Drawing.Size(502,427);$left.Controls.Add($tabs)
$basic=New-Object Windows.Forms.TabPage;$basic.Text='Основные';$basic.BackColor=$panel;$basic.ForeColor=$ink
$advanced=New-Object Windows.Forms.TabPage;$advanced.Text='Дополнительно';$advanced.BackColor=$panel;$advanced.ForeColor=$ink
$tabs.TabPages.Add($basic);$tabs.TabPages.Add($advanced)
$authTab=New-Object Windows.Forms.TabPage;$authTab.Text='Авторизация';$authTab.BackColor=$panel;$authTab.ForeColor=$ink;$tabs.TabPages.Add($authTab)
$extensionTab=New-Object Windows.Forms.TabPage;$extensionTab.Text='Расширение';$extensionTab.BackColor=$panel;$extensionTab.ForeColor=$ink;$tabs.TabPages.Add($extensionTab)
$null=Label $extensionTab 'Настройка расширения без магазина' 12 10 468 28 12 $accent
$extensionBrowser=Combo $extensionTab @('Chrome','Opera','Firefox','Edge') 0 12 47 468
$extensionPrepare=Button $extensionTab 'Подготовить' 12 90 145
$extensionFolder=Button $extensionTab 'Открыть папку' 167 90 150
$extensionPage=Button $extensionTab 'Инструкция' 327 90 153
$extensionStatus=Label $extensionTab 'Все файлы уже встроены в Portable EXE.' 12 135 468 48 10 $ink
$extensionHelp=Label $extensionTab '' 12 190 468 140 10 $muted
$extensionForget=Button $extensionTab 'Забыть полученный сеанс' 12 340 468
$useBrowser=Check $authTab 'Использовать вход на сайт из браузера' 12 10 470
$authMethod=Combo $authTab @('Чтение профиля браузера','Сеанс из расширения') 0 12 45 468
$null=Label $authTab 'Браузер (для чтения профиля)' 12 85 468
$authBrowser=Combo $authTab @('Выберите браузер','Chrome','Edge','Firefox','Opera','Brave','Vivaldi','Chromium') 0 12 110 468
$null=Label $authTab 'Профиль: имя или полный путь (необязательно)' 12 150 468
$authProfile=Box $authTab '' 12 176 355
$authBrowse=Button $authTab 'Папка…' 377 173 103
$null=Label $authTab 'При ошибках чтения/DPAPI используйте вкладку «Расширение». Полученный от него сеанс применяется только к переданной ссылке и одной операции, не более 5 минут.' 12 215 468 72 9
$null=Label $authTab 'Перед действием требуется отдельное согласие. Временные файлы удаляются при завершении/отмене; аварийный выход может оставить файлы в TEMP. Пустой профиль выбирается самим yt-dlp.' 12 300 468 90 9
$null=Label $basic 'Что сохранить' 12 10 470
$mode=Combo $basic @('Видео со звуком','Только аудио','Видео + отдельное аудио') 0 12 34 468
$null=Label $basic 'Разрешение (максимум)' 12 72 225
$null=Label $basic 'Контейнер видео' 254 72 225
$res=Combo $basic @('Лучшее','2160p / 4K','1440p / 2K','1080p / Full HD','720p / HD','480p','360p') 0 12 96 225
$container=Combo $basic @('MP4 (совместимый H.264)','MP4 (любой кодек)','MKV','WebM') 0 254 96 226
$null=Label $basic 'Аудиоформат' 12 133 225
$null=Label $basic 'Качество аудио' 254 133 225
$audio=Combo $basic @('MP3','M4A','OPUS','FLAC','WAV') 0 12 157 225
$quality=Combo $basic @('Лучшее (VBR / исходник)','320 kbps','256 kbps','192 kbps','128 kbps','96 kbps') 0 254 157 226
$null=Label $basic 'Куда сохранить' 12 193 460
$videosDir=[Environment]::GetFolderPath('MyVideos');if(-not $videosDir){$videosDir=Join-Path $env:USERPROFILE 'Videos'};$defaultFolder=Join-Path $videosDir 'Видео для никого'
$folder=Box $basic $(if($script:settings.folder){[string]$script:settings.folder}else{$defaultFolder}) 12 217 368
$browse=Button $basic 'Обзор…' 389 214 91
$null=Label $basic 'Имя файла (из названия по ссылке; можно изменить)' 12 252 470
$name=Box $basic '' 12 276 468
$hint=Label $basic 'Совместимый MP4 выбирает H.264/AAC; для 4K лучше MKV.' 12 315 468 56 10 $muted
$playlist=Check $advanced 'Скачать весь плейлист' 12 10 470
$null=Label $advanced 'Диапазон плейлиста (пример: 1-5,8)' 12 40 470
$range=Box $advanced '' 12 64 468
$null=Label $advanced 'ID форматов из списка (пример: 137+140)' 12 99 470
$format=Box $advanced '' 12 123 468
$metadata=Check $advanced 'Добавить метаданные' 12 157 240 $true
$thumb=Check $advanced 'Сохранить обложку' 254 157 225
$subs=Check $advanced 'Субтитры в SRT (отдельно)' 12 185 260
$lang=Box $advanced 'ru,en' 277 184 203
$autosubs=Check $advanced 'Включая автосубтитры' 12 215 460
$null=Label $advanced 'Лимит скорости' 12 250 225
$null=Label $advanced 'Параллельные фрагменты' 254 250 225
$speed=Combo $advanced @('Без лимита','1M','2M','5M','10M') 0 12 274 225
$frags=Combo $advanced @('1','2','4','8') 1 254 274 226
$null=Label $advanced 'Повторные попытки' 12 312 225
$retries=Combo $advanced @('3','10','20') 1 12 337 225
$null=Label $advanced 'Не перезаписываем существующие файлы; .part можно докачать.' 254 313 226 66 9
$null=Label $right 'ЖУРНАЛ  /  LIVE' 14 12 400 28 13 $accent
$log=New-Object Windows.Forms.RichTextBox;$log.ReadOnly=$true;$log.BackColor=Color '#0C121C';$log.ForeColor=$ink;$log.BorderStyle='None';$log.Font=New-Object Drawing.Font('Consolas',9);$log.WordWrap=$false;[void](Place $right $log 14 46 510 338)
$copy=Button $right 'Копировать лог' 14 395 142
$clear=Button $right 'Очистить' 164 395 103
$toolsBtn=Button $right 'Инструменты…' 373 395 151
$status=Label $f 'Готово к работе' 24 677 1072 26 11 $ink
$bar=New-Object Windows.Forms.ProgressBar;$bar.Minimum=0;$bar.Maximum=100;[void](Place $f $bar 24 708 1072 12)
$start=Button $f 'Скачать' 24 735 265 40 $true
$cancel=Button $f 'Остановить' 299 735 156 40;$cancel.Enabled=$false
$open=Button $f 'Открыть папку' 465 735 160 40
$null=Label $f 'v0.2.0  •  Windows x64  •  Локальные инструменты' 650 746 446 24 9
function Protect-LogText([string]$Text){
    $safe=[regex]::Replace($Text,'(?im)\b(Cookie|Set-Cookie|Authorization|Proxy-Authorization)\s*:[^\r\n]*','$1: [скрыто]')
    foreach($value in $script:privateLogValues){if($value){$safe=$safe.Replace($value,'[профиль скрыт]')}}
    return $safe
}
function Say([string]$s){$s=Protect-LogText $s;if($log.TextLength -gt 180000){$log.Select(0,60000);$log.SelectedText=''};$log.AppendText($s+[Environment]::NewLine);$log.SelectionStart=$log.TextLength;$log.ScrollToCaret()}
function ErrorBox([string]$s){Say ('[ОШИБКА] '+$s);[void][Windows.Forms.MessageBox]::Show($f,$s,'Видео для никого','OK','Warning')}
function Refresh-Path{$paths=@($env:Path,[Environment]::GetEnvironmentVariable('Path','Machine'),[Environment]::GetEnvironmentVariable('Path','User'),(Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links'));$env:Path=(($paths -join ';') -split ';' | Where-Object { $_ } | Select-Object -Unique) -join ';'}
function Find-Tool([string]$n){
    $local=Join-Path $script:homeDir ($n+'.exe')
    if(Test-Path -LiteralPath $local -PathType Leaf){return $local}
    $c=Get-Command ($n+'.exe') -CommandType Application -ErrorAction SilentlyContinue|Select-Object -First 1
    if($c){return $c.Source}
    # Existing WinGet packages may not yet be present in this process's PATH.
    if($n -eq 'deno'){
        foreach($candidate in @((Join-Path $env:USERPROFILE '.deno\bin\deno.exe'),(Join-Path $env:ProgramFiles 'Deno\deno.exe'))){
            if(Test-Path -LiteralPath $candidate -PathType Leaf){return $candidate}
        }
    }
    $package= switch($n){'yt-dlp'{'yt-dlp.yt-dlp_*'} 'ffmpeg'{@('Gyan.FFmpeg_*','yt-dlp.FFmpeg_*')} 'ffprobe'{@('Gyan.FFmpeg_*','yt-dlp.FFmpeg_*')} 'deno'{'DenoLand.Deno_*'} 'node'{'OpenJS.NodeJS*'} default{$null}}
    if($package){
        foreach($packages in @((Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages'),(Join-Path $env:ProgramData 'Microsoft\WinGet\Packages'))){
            foreach($pattern in @($package)){
                $found=Get-ChildItem -Path (Join-Path $packages $pattern) -Filter ($n+'.exe') -File -Recurse -ErrorAction SilentlyContinue|Select-Object -First 1
                if($found){return $found.FullName}
            }
        }
    }
    return $null
}
function Get-RuntimeInfo([string]$Name,[string]$Path){
    if(-not $Path){return $null}
    $item=Get-Item -LiteralPath $Path -ErrorAction SilentlyContinue
    if(-not $item){return $null}
    $key=$Name+'|'+$Path+'|'+$item.Length+'|'+$item.LastWriteTimeUtc.Ticks
    if($script:runtimeCache.ContainsKey($key)){return $script:runtimeCache[$key]}
    $info=[pscustomobject]@{Name=$Name;Path=$Path;Version=$null;Supported=$false}
    $process=New-Object Diagnostics.Process
    try{
        $process.StartInfo=New-Object Diagnostics.ProcessStartInfo($Path,'--version')
        $process.StartInfo.UseShellExecute=$false; $process.StartInfo.CreateNoWindow=$true
        $process.StartInfo.RedirectStandardOutput=$true; $process.StartInfo.RedirectStandardError=$true
        if($process.Start()){
            if(-not $process.WaitForExit(5000)){$process.Kill()}else{
                $output=$process.StandardOutput.ReadToEnd()
                if($process.ExitCode -eq 0 -and $output -match '(?im)^(?:deno\s+|v)(\d+\.\d+\.\d+)'){
                    $info.Version=[version]$Matches[1]
                    $minimum=if($Name -eq 'deno'){[version]'2.3.0'}else{[version]'22.0.0'}
                    $info.Supported=$info.Version -ge $minimum
                }
            }
        }
    }catch{}finally{$process.Dispose()}
    $script:runtimeCache[$key]=$info
    return $info
}
function Select-JsRuntime($Deno,$Node){
    if($Deno -and $Deno.Supported){return $Deno}
    if($Node -and $Node.Supported){return $Node}
    return $null
}
function Detect{
    Refresh-Path
    $script:yt=Find-Tool 'yt-dlp';$script:ff=Find-Tool 'ffmpeg';$script:probe=Find-Tool 'ffprobe'
    $script:deno=Find-Tool 'deno'; $script:node=Find-Tool 'node'
    $script:denoInfo=Get-RuntimeInfo 'deno' $script:deno
    $script:nodeInfo=if($script:denoInfo -and $script:denoInfo.Supported){$null}else{Get-RuntimeInfo 'node' $script:node}
    $script:runtime=Select-JsRuntime $script:denoInfo $script:nodeInfo
    $js=if($script:runtime){$script:runtime.Name+' '+$script:runtime.Version}else{'нет подходящего'}
    $dep.Text=('yt-dlp: {0}   FFmpeg: {1}   JS: {2}' -f $(if($script:yt){'OK'}else{'нет'}),$(if($script:ff -and $script:probe){'OK'}else{'нет'}),$js)
    $dep.ForeColor=if($script:yt -and $script:ff -and $script:probe -and $script:runtime){$accent}else{$muted}
}
function Test-NeedsJsRuntime([string]$Value){
    [uri]$parsed=$null
    if(-not [uri]::TryCreate($Value,[UriKind]::Absolute,[ref]$parsed)){return $false}
    $site=$parsed.DnsSafeHost.TrimEnd('.').ToLowerInvariant()
    return ($site -eq 'youtu.be' -or $site -eq 'youtube.com' -or $site.EndsWith('.youtube.com') -or $site -eq 'youtube-nocookie.com' -or $site.EndsWith('.youtube-nocookie.com'))
}
function Assert-RequestPrerequisites([string]$Value){
    if((Test-NeedsJsRuntime $Value) -and -not $script:runtime){
        throw 'Для ссылок этого сайта нужен Deno 2.3+ или Node.js 22+. Нажмите «Инструменты…», установите/обновите Deno и повторите запрос. Наличие движка не отменяет требования сайта о входе.'
    }
}
function Get-BrowserChoice {
    if($authMethod.SelectedIndex -eq 1){
        if(-not $script:extensionSession -or (([datetime]::UtcNow)-$script:extensionSession.ReceivedUtc).TotalMinutes -ge 5){$script:extensionSession=$null;throw 'Передайте свежий сеанс из расширения на странице нужного ролика.'}
        return [pscustomobject]@{Browser='расширение';Profile='';Selector='';Session=$script:extensionSession}
    }
    $names=@('','chrome','edge','firefox','opera','brave','vivaldi','chromium')
    $browser=$names[$authBrowser.SelectedIndex]
    if(-not $browser){throw 'На вкладке «Авторизация» выберите браузер, в котором вы авторизованы.'}
    $profile=$authProfile.Text.Trim()
    if($profile.Length -gt 1024 -or $profile -match '[\x00-\x1f]' -or $profile.Contains('::')){throw 'Укажите имя или путь к одному профилю без управляющих символов и разделителя ::.'}
    $selector=$browser
    if($profile){$selector+=':'+$profile}
    return [pscustomobject]@{Browser=$browser;Profile=$profile;Selector=$selector}
}
function Get-BrowserConsentText($Choice,[uri]$Target,[string]$Operation){
    $action=if($Operation -eq 'formats'){'получение названия и списка форматов'}else{'скачивание выбранного ролика/плейлиста'}
    $profile=if($Choice.Profile){$Choice.Profile}else{'автоматический выбор yt-dlp (возможно, последний использованный профиль)'}
    if($Choice.Browser -eq 'расширение'){return "Разрешить $action с сеансом, переданным расширением?`r`n`r`nСсылка: $($Target.AbsoluteUri)`r`n`r`nБудут использованы только переданные cookies этого сайта. База браузера не читается. Для yt-dlp создаётся временный cookie-файл в папке операции; после завершения/отмены он удаляется. После аварии файлы могут остаться в TEMP.`r`n`r`nДа — использовать сеанс только для этой операции. Нет — отменить запрос. Вход не гарантирует доступ к материалу."}
    if($Choice.Browser -eq 'firefox'){$profile+='; cookies всех контейнеров этого профиля'}
    return "Разрешить $action с вашим входом в браузере?`r`n`r`nБраузер: $($Choice.Browser)`r`nПрофиль: $profile`r`nСайт запроса: $($Target.DnsSafeHost)`r`nСсылка: $($Target.AbsoluteUri)`r`n`r`nyt-dlp прочитает cookies выбранного профиля. База может содержать cookies других сайтов; при запросах подходящие cookies передаются серверам источника и его медиасервисов. Лучше использовать отдельный профиль только для нужного аккаунта.`r`n`r`nCookie-файл не экспортируется. yt-dlp может временно скопировать базу в папку операции; она удаляется после завершения/отмены. Аварийный выход может оставить файлы в TEMP. Значения cookies не показываются в журнале. Согласие и выбор профиля не сохраняются после закрытия приложения.`r`n`r`nДа — разрешить только эту операцию. Нет — отменить операцию без чтения cookies. Для следующего запроса потребуется новое согласие. Авторизация не гарантирует доступ к материалу."
}
function Confirm-BrowserSession($Choice,[uri]$Target,[string]$Operation){
    $message=Get-BrowserConsentText $Choice $Target $Operation
    return ([Windows.Forms.MessageBox]::Show($f,$message,'Разрешить доступ к сеансу браузера?','YesNo','Warning','Button2') -eq 'Yes')
}
function Request-BrowserAuthorization([string]$Value,[string]$Operation){
    $script:browserGrant=$null
    if(-not $useBrowser.Checked){return $null}
    if($Operation -notin @('formats','download')){throw 'Неизвестная операция авторизации.'}
    [uri]$target=$Value
    if($target.Scheme -ne 'https'){throw 'Вход из браузера поддерживается только для HTTPS-ссылок. Для других ссылок выключите его на вкладке «Авторизация».'}
    $choice=Get-BrowserChoice
    if($choice.Browser -eq 'расширение' -and -not [string]::Equals($choice.Session.url,$target.AbsoluteUri,[StringComparison]::Ordinal)){throw 'Сеанс расширения относится к другой ссылке. Передайте текущую страницу заново.'}
    if(-not (Confirm-BrowserSession $choice $target $Operation)){
        throw (New-Object OperationCanceledException('Авторизация отменена. Запрос не запускался.'))
    }
    $script:browserGrant=[pscustomobject]@{Id=[guid]::NewGuid().ToString('N');Target=$target.AbsoluteUri;Operation=$Operation;Choice=$choice}
    return $script:browserGrant
}
function Get-BrowserAuthorizationArgs($Authorization,[string]$Value,[string]$Operation){
    if($null -eq $Authorization){$script:browserGrant=$null;return @('--no-cookies-from-browser')}
    $granted=$script:browserGrant; $script:browserGrant=$null
    if($null -eq $granted -or -not [object]::ReferenceEquals($Authorization,$granted) -or -not [string]::Equals($granted.Target,$Value,[StringComparison]::Ordinal) -or $granted.Operation -ne $Operation){throw 'Согласие на авторизацию отсутствует, уже использовано или относится к другой операции. Повторите запрос.'}
    if($granted.Choice.Browser -eq 'расширение'){
        if((([datetime]::UtcNow)-$granted.Choice.Session.ReceivedUtc).TotalMinutes -ge 5){$script:extensionSession=$null;throw 'Сеанс расширения истёк. Передайте его заново.'}
        $script:preparedExtensionSession=$granted.Choice.Session;$script:extensionSession=$null
        return @('--no-cookies-from-browser','--cookies','__VDN_SESSION_COOKIES__')
    }
    if($granted.Choice.Profile){$script:privateLogValues.Add($granted.Choice.Selector);$script:privateLogValues.Add($granted.Choice.Profile)}
    return @('--cookies-from-browser',$granted.Choice.Selector)
}
function Handle-RequestError($Exception){
    $script:browserGrant=$null;$script:preparedExtensionSession=$null;$script:queue.Clear()
    if($Exception -is [OperationCanceledException]){$status.Text=$Exception.Message;Say $Exception.Message;return}
    ErrorBox $Exception.Message
}
function Get-TaskLogArguments([string[]]$Arguments){
    $safe=New-Object 'System.Collections.Generic.List[string]'
    for($i=0;$i -lt $Arguments.Count;$i++){
        $safe.Add((Quote-Arg $Arguments[$i]))
        if($Arguments[$i] -in @('--cookies-from-browser','--cookies') -and $i+1 -lt $Arguments.Count){$i++;$safe.Add((Quote-Arg '[данные сеанса скрыты]'))}
    }
    return ($safe -join ' ')
}
function Dispose-MediaJob {
    if(-not $script:job){return}
    $completed=$script:job; $script:job=$null; $completed.Dispose()
    if($completed.CleanupFailed){
        $script:sessionCleanupFailed=$true
        Say ('[СЕАНС] Не удалось удалить временную папку операции: '+$completed.PrivateTemp+'. Удалите её вручную после завершения приложения.')
    }
}
function Get-RequestArgs($Authorization=$null,[string]$Value='',[string]$Operation=''){
    $a=@('--ignore-config','--encoding','utf-8','--no-colors','--no-cache-dir','--no-cookies')
    $a+=@(Get-BrowserAuthorizationArgs $Authorization $Value $Operation)
    if($script:runtime){$a+=@('--js-runtimes',($script:runtime.Name+':'+$script:runtime.Path))}
    return $a
}
function Get-FormatArgs($Authorization=$null,[string]$Value='') { @(Get-RequestArgs $Authorization $Value 'formats')+@('--no-playlist','-F') }
function Get-TitleLookupArgs { @('--skip-download','--simulate','--no-playlist','--playlist-items','1','--print','__VDN_TITLE__%(title)j') }
function Get-SafeVideoName([string]$Title){
    $value=[regex]::Replace($Title,'[<>:"/\\|?*\x00-\x1f]','_').Trim().TrimEnd('.')
    if($value.Length -gt 120){$value=$value.Substring(0,120);if([char]::IsHighSurrogate($value[$value.Length-1])){$value=$value.Substring(0,$value.Length-1)}}
    $value=$value.TrimEnd(' ','.')
    if(-not $value){$value='Видео'}
    if($value -match '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)'){$value='_'+$value}
    return $value
}
function Set-VideoTitle([string]$Title,[string]$SourceUrl){
    if($script:nameEdited -or -not $SourceUrl){return}
    [uri]$currentUrl=$null
    if(-not [uri]::TryCreate($url.Text.Trim(),[UriKind]::Absolute,[ref]$currentUrl) -or -not [string]::Equals($currentUrl.AbsoluteUri,$SourceUrl,[StringComparison]::Ordinal)){return}
    $script:settingAutoName=$true
    try{$name.Text=Get-SafeVideoName $Title}finally{$script:settingAutoName=$false}
}
function Receive-TitleLine([string]$Line,[string]$SourceUrl){
    if(-not $Line.StartsWith('__VDN_TITLE__')){return $false}
    try{
        $title=$Line.Substring(13)|ConvertFrom-Json
        if($title -is [string] -and $title.Trim()){Set-VideoTitle $title $SourceUrl}
    }catch{Say '[НАЗВАНИЕ] Не удалось прочитать название; имя можно ввести вручную.'}
    return $true
}
function Add-FormatTasks($Authorization,[string]$Value){
    # One consent covers this bounded metadata+formats operation for the same URL.
    $base=@(Get-RequestArgs $Authorization $Value 'formats')
    Add-Task $script:yt ($base+@(Get-TitleLookupArgs)+@('--',$Value)) 'Получение названия' '' '' $Value
    Add-Task $script:yt ($base+@('--no-playlist','-F','--',$Value)) 'Получение списка форматов' '' '' $Value
}
function Start-TitleLookup([string]$Value){
    if($script:job -or $useBrowser.Checked -or -not $script:yt){return}
    $script:attemptedTitleUrl=$Value
    Assert-RequestPrerequisites $Value
    $script:queue.Clear();$script:both=$false
    $base=@(Get-RequestArgs $null $Value 'title')
    Add-Task $script:yt ($base+@(Get-TitleLookupArgs)+@('--',$Value)) 'Получение названия' '' '' $Value
    Start-Queue
}
function Get-ToolDiagnostic([string]$Line){
    if($Line -match '(?i)failed to decrypt with DPAPI|app.bound.*(?:encrypt|cookie)|(?:failed|unable) to decrypt.*cookie'){
        return [pscustomobject]@{Priority=120;Message='Не удалось расшифровать cookies выбранного браузера.';Help='Защита Windows/браузера может не позволять yt-dlp прочитать этот профиль. Приложение не отключает защиту и не получает повышенные права. Можно выбрать другой поддерживаемый браузер/профиль, в котором вы сами вошли в аккаунт.'}
    }
    if($Line -match '(?i)could not copy.*cookie database|cookie.*database.*(?:locked|in use)'){
        return [pscustomobject]@{Priority=120;Message='База cookies браузера занята или недоступна.';Help='Закройте выбранный браузер самостоятельно и повторите запрос с новым согласием. Программа не закрывает браузер и не меняет его настройки.'}
    }
    if($Line -match '(?i)could not find.*cookies database|could not find.*browser.*profile|no browser profiles found'){
        return [pscustomobject]@{Priority=120;Message='Cookies выбранного браузера/профиля не найдены.';Help='Проверьте выбор на вкладке «Авторизация». Укажите профиль, в котором вы уже авторизованы; для Opera GX может понадобиться полный путь к профилю.'}
    }
    if($Line -match '(?i)Sign in to confirm.*not a bot|LOGIN_REQUIRED|login required|confirm you.re not a bot'){
        return [pscustomobject]@{Priority=100;Message='Сайт требует подтверждения входа; доступ к видео не получен.';Help='Проверьте ссылку в браузере. На вкладке «Авторизация» можно разрешить использование уже выполненного входа для одной операции. Если авторизация уже использовалась и отказ остался, этот сеанс не дал доступа; повторные попытки не гарантируют результат.'}
    }
    if($Line -match '(?i)No supported JavaScript runtime|JavaScript runtime.*not supported|challenge solving failed'){
        return [pscustomobject]@{Priority=60;Message='yt-dlp не смог использовать JavaScript-движок.';Help='Нажмите «Инструменты…» и обновите yt-dlp и Deno. Требуется Deno 2.3+ или Node.js 22+. Требование входа на сайт решается отдельно.'}
    }
    if($Line -match '(?i)ERROR:.*(?:DRM|digital rights management)'){
        return [pscustomobject]@{Priority=90;Message='Источник защищён DRM; этот режим не поддерживается.';Help='Используйте разрешённую загрузку, предоставленную владельцем материала или сайтом.'}
    }
    if($Line -match '(?i)ERROR:.*(?:private video|video unavailable|members.only)'){
        return [pscustomobject]@{Priority=80;Message='Материал недоступен или требует отдельного доступа.';Help='Проверьте доступность материала в браузере. Программа не предоставляет недостающие права доступа.'}
    }
    if($Line -match '(?i)ERROR:.*HTTP Error 403'){
        return [pscustomobject]@{Priority=70;Message='Сайт отказал в доступе (HTTP 403).';Help='Обновите yt-dlp через «Инструменты…». Если отказ сохраняется, проверьте доступность материала на самом сайте.'}
    }
    return $null
}
function Observe-ToolLine([string]$Line){
    $diagnostic=Get-ToolDiagnostic $Line
    if($diagnostic -and (-not $script:diagnostic -or $diagnostic.Priority -gt $script:diagnostic.Priority)){$script:diagnostic=$diagnostic}
}
function Get-JobErrorMessage([int]$Code){
    if($script:diagnostic){Say ('[ПОДСКАЗКА] '+$script:diagnostic.Help);return $script:diagnostic.Message}
    return "Ошибка инструмента: код $Code. Подробности в журнале."
}
function Quote-Arg([string]$s){# Windows CommandLineToArgvW-compatible quoting; no shell invocation.
  '"'+([regex]::Replace([regex]::Replace($s,'(\\*)"','$1$1\"'),'(\\+)$','$1$1'))+'"'
}
function Valid-Url{ [Uri]$u=$null;if(-not [Uri]::TryCreate($url.Text.Trim(),[UriKind]::Absolute,[ref]$u) -or $u.Scheme -notin @('http','https') -or -not $u.Host){throw 'Вставьте корректную ссылку http:// или https://.'};$u.AbsoluteUri }
function Set-Busy([bool]$b){foreach($c in @($start,$inspect,$toolsBtn,$paste,$url,$tabs,$browse)){$c.Enabled=-not $b};$cancel.Enabled=$b}
function Add-Task([string]$exe,[string[]]$argv,[string]$label,[string]$tempPath='', [string]$finalPath='', [string]$sourceUrl=''){
    $session=$null
    if($argv -contains '__VDN_SESSION_COOKIES__'){
        $session=$script:preparedExtensionSession
        if(-not $session -or -not [string]::Equals($session.url,$sourceUrl,[StringComparison]::Ordinal)){throw 'Сеанс расширения не соответствует ссылке.'}
    }
    $script:queue.Enqueue([pscustomobject]@{Exe=$exe;Args=$argv;Label=$label;TempPath=$tempPath;FinalPath=$finalPath;SourceUrl=$sourceUrl;Session=$session})
}
function Clean-Manifest{if($script:manifest -and (Test-Path -LiteralPath $script:manifest)){Remove-Item -LiteralPath $script:manifest -Force -ErrorAction SilentlyContinue};$script:manifest=$null}
function Save-Settings{try{$dir=Split-Path -Parent $script:settingsPath;[void](New-Item -ItemType Directory -Force -Path $dir);@{folder=$folder.Text}|ConvertTo-Json|Set-Content -LiteralPath $script:settingsPath -Encoding UTF8}catch{Say '[Параметры] Не удалось сохранить папку.'}}
function Clean-AudioTemps{foreach($p in $script:audioTemps){if(Test-Path -LiteralPath $p){Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue}};$script:audioTemps.Clear()}
function Finish-Job([bool]$ok,[string]$msg){$script:browserGrant=$null;$script:preparedExtensionSession=$null;$script:current=$null;if($ok -and $script:sessionCleanupFailed){$msg='Операция завершена; временная папка сеанса не удалена. См. журнал.'};$script:queue.Clear();Clean-AudioTemps;Clean-Manifest;$script:both=$false;$status.Text=$msg;$bar.Style='Continuous';$bar.Value=if($ok){100}else{0};Set-Busy $false;Say ('[ИТОГ] '+$msg);Detect}
function Next-Task{
    if($script:queue.Count -eq 0){
        if($script:phase -like 'WinGet:*'){
            $script:runtimeCache.Clear(); Detect
            if(-not ($script:yt -and $script:ff -and $script:probe -and $script:runtime)){
                Finish-Job $false 'После WinGet не все инструменты найдены или поддерживаются. Проверьте журнал и пути к EXE.'
            }else{Finish-Job $true 'Инструменты готовы. Можно повторить запрос.'}
        }else{Finish-Job $true 'Операция завершена. Проверьте журнал и папку.'}
        return
    }
    $t=$script:queue.Dequeue();$script:current=$t;$script:phase=$t.Label;$script:diagnostic=$null
    $status.Text=$t.Label;$bar.Style='Marquee';$argLine=Get-TaskLogArguments $t.Args
    Say ('> '+(Quote-Arg $t.Exe)+' '+$argLine);$script:job=New-Object MediaJob
    try{
        $cookieText=$null
        if($t.Session){
            if((([datetime]::UtcNow)-$t.Session.ReceivedUtc).TotalMinutes -ge 5){throw 'Сеанс расширения истёк. Передайте его заново.'}
            $cookieText=[VideoBridge.Protocol]::CookiesText($t.Session)
        }
        $script:job.Start($t.Exe,(($t.Args|ForEach-Object{Quote-Arg $_}) -join ' '),($t.Args -contains '--cookies-from-browser' -or $t.Args -contains '--cookies'),$cookieText)
    }catch{Dispose-MediaJob;$script:job=$null;Finish-Job $false $_.Exception.Message}finally{$cookieText=$null}
}
function Start-Queue{$script:browserGrant=$null;$script:sessionCleanupFailed=$false;$script:cancelled=$false;Set-Busy $true;$bar.Value=0;Next-Task}
function Get-VideoArgs{ $h=@('','2160','1440','1080','720','480','360')[$res.SelectedIndex];$cap=if($h){'[height<='+$h+']'}else{''};$ctr=@('mp4','mp4','mkv','webm')[$container.SelectedIndex];switch($container.SelectedIndex){0{$sel="bv[ext=mp4][vcodec^=?avc1]$cap+ba[ext=m4a]/b[ext=mp4][vcodec^=?avc1]$cap"};1{$sel="bv[ext=mp4]$cap+ba[ext=m4a]/b[ext=mp4]$cap"};2{$sel="bv$cap+ba/b$cap"};3{$sel="bv[ext=webm]$cap+ba[ext=webm]/b[ext=webm]$cap"}};if($format.Text.Trim()){$sel=$format.Text.Trim()};@('-f',$sel,'--merge-output-format',$ctr,'--remux-video',$ctr) }
function Get-CommonArgs($Authorization=$null,[string]$Value=''){ $a=@(Get-RequestArgs $Authorization $Value 'download')+@('--print','after_move:__VDN_TITLE__%(title)j','--no-simulate','--no-quiet','--newline','--progress','--continue','--no-overwrites','--no-post-overwrites','--windows-filenames','--retries',[string]$retries.SelectedItem,'--fragment-retries',[string]$retries.SelectedItem,'--concurrent-fragments',[string]$frags.SelectedItem);if($script:ff){$a+=@('--ffmpeg-location',(Split-Path -Parent $script:ff))};if($playlist.Checked){$a+='--yes-playlist';if($range.Text.Trim()){$a+=@('--playlist-items',$range.Text.Trim())}}else{$a+='--no-playlist'};if($speed.SelectedIndex -gt 0){$a+=@('--limit-rate',[string]$speed.SelectedItem)};$a }
function Audio-Quality{ @('0','320K','256K','192K','128K','96K')[$quality.SelectedIndex] }
function Add-AudioTasks{ $paths=@(Get-Content -LiteralPath $script:manifest -Encoding UTF8|ForEach-Object{try{$_|ConvertFrom-Json}catch{Say '[Аудио] Не удалось прочитать одну запись файла.'}}|Select-Object -Unique);if($paths.Count -eq 0){throw 'Не получены пути готовых видеофайлов.'};$ext=([string]$audio.SelectedItem).ToLowerInvariant();$q=Audio-Quality;$index=0;foreach($p in $paths){$index++;if(-not (Test-Path -LiteralPath $p -PathType Leaf)){throw "Файл видео не найден: $p"};$out=[IO.Path]::ChangeExtension($p,$ext);if(Test-Path -LiteralPath $out){Say "[ПРОПУСК] Уже существует: $out";continue};$a=@('-hide_banner','-nostdin','-n','-i',$p,'-vn','-map','0:a:0');switch($ext){'mp3'{$a+=@('-c:a','libmp3lame');if($q -eq '0'){$a+=@('-q:a','0')}else{$a+=@('-b:a',$q)}};'m4a'{$a+=@('-c:a','aac','-b:a',$(if($q -eq '0'){'256k'}else{$q}))};'opus'{$a+=@('-c:a','libopus','-b:a',$(if($q -eq '0'){'160k'}else{$q}))};'flac'{$a+=@('-c:a','flac')};'wav'{$a+=@('-c:a','pcm_s16le')}};if(-not $metadata.Checked){$a+=@('-map_metadata','-1')};$tempOut=Join-Path ([IO.Path]::GetDirectoryName($out)) ('.video-audio-'+[guid]::NewGuid().ToString('N')+'.'+$ext);$script:audioTemps.Add($tempOut);$a+=@('-progress','pipe:1','-nostats',$tempOut);Add-Task $script:ff $a "Аудио $index/$($paths.Count): $([IO.Path]::GetFileName($out))" $tempOut $out}}
function Drain{if(-not $script:job){return};for($i=0;$i -lt 400;$i++){$line=$script:job.Next();if($null -eq $line){break};if(Receive-TitleLine $line $script:current.SourceUrl){continue};Say $line;Observe-ToolLine $line;if($line -match '^\[download\]\s+([0-9]+(?:\.[0-9]+)?)%'){$bar.Style='Continuous';$bar.Value=[Math]::Min(100,[int][double]::Parse($Matches[1],[Globalization.CultureInfo]::InvariantCulture));$status.Text=$line.Trim()}elseif($line -match '^\[(Merger|VideoRemuxer|ExtractAudio|Metadata|EmbedSubtitle|ThumbnailsConvertor)\]'){$bar.Style='Marquee';$status.Text=$line}}}
$timer=New-Object Windows.Forms.Timer;$timer.Interval=180;$timer.Add_Tick({if(-not $script:job){return};try{Drain;if($script:job.Exited){$code=$script:job.Complete();Drain;Dispose-MediaJob;$script:job=$null;Say "[КОД ВЫХОДА] $code";if($script:cancelled){Finish-Job $false 'Остановлено пользователем. Частичные файлы сохранены.';return};if($code -eq -1978335189 -and $script:phase -like 'WinGet:*'){Say '[Инструменты] Для этого пакета обновлений нет.';$code=0};if($code -ne 0){Finish-Job $false (Get-JobErrorMessage $code);return};if($script:current.TempPath){if(-not (Test-Path -LiteralPath $script:current.TempPath -PathType Leaf)){throw 'FFmpeg не создал выходной файл.'};[IO.File]::Move($script:current.TempPath,$script:current.FinalPath);Say ('[ГОТОВО] '+$script:current.FinalPath)};if($script:both -and $script:phase -eq 'Загрузка видео'){$script:both=$false;Add-AudioTasks};Next-Task}}catch{if($script:job){try{$script:job.Stop();Dispose-MediaJob}catch{};$script:job=$null};Finish-Job $false $_.Exception.Message}})
$start.Add_Click({try{Detect;if(-not ($script:yt -and $script:ff -and $script:probe)){throw 'Нужны yt-dlp, FFmpeg и ffprobe. Нажмите Инструменты.'};$u=Valid-Url;Assert-RequestPrerequisites $u;if($playlist.Checked -and [Windows.Forms.MessageBox]::Show($f,'Скачать несколько роликов? Проверьте диапазон и свободное место.','Плейлист','YesNo','Question') -ne 'Yes'){return};if($playlist.Checked -and $script:nameEdited -and $name.Text.Trim()){throw 'Для плейлиста оставьте имя пустым, чтобы файлы не конфликтовали.'};if($range.Text.Trim() -and $range.Text -notmatch '^[0-9, :\-]+$'){throw 'Неверный диапазон плейлиста.'};if($format.Text.Trim() -and $format.Text -notmatch '^[A-Za-z0-9+_.,:/\-]+$'){throw 'Введите ID формата, например 137+140.'};$dest=[IO.Path]::GetFullPath($folder.Text.Trim());if(-not [IO.Path]::IsPathRooted($folder.Text.Trim())){throw 'Укажите абсолютный путь.'};[void](New-Item -ItemType Directory -Path $dest -Force);$folder.Text=$dest;$base=if($playlist.Checked -and -not $script:nameEdited){''}else{$name.Text.Trim()};if($base -match '[<>:"/\\|?*]' -or $base.EndsWith('.') -or $base -match '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)'){throw 'Недопустимое имя файла.'};$template=if($base){$base.Replace('%','%%')+'.%(ext)s'}elseif($playlist.Checked){'%(title).150B [%(id)s].%(ext)s'}else{'%(title).150B.%(ext)s'};$grant=Request-BrowserAuthorization $u 'download';$a=@(Get-CommonArgs $grant $u)+@('-P',$dest,'-o',$template);if($metadata.Checked){$a+='--embed-metadata'};if($thumb.Checked){$a+='--write-thumbnail'};if($subs.Checked){if(-not $lang.Text.Trim()){throw 'Укажите языки субтитров.'};$a+=@('--write-subs','--sub-langs',$lang.Text.Trim(),'--convert-subs','srt');if($autosubs.Checked){$a+='--write-auto-subs'}};$script:queue.Clear();$script:both=$mode.SelectedIndex -eq 2;Clean-Manifest;if($mode.SelectedIndex -eq 1){$selector=if($format.Text.Trim()){$format.Text.Trim()}else{'bestaudio/best'};$a+=@('-f',$selector,'-x','--audio-format',([string]$audio.SelectedItem).ToLowerInvariant());if($audio.SelectedItem -notin @('FLAC','WAV')){$a+=@('--audio-quality',(Audio-Quality))};$label='Загрузка аудио'}else{$a+=@(Get-VideoArgs);$label='Загрузка видео';if($script:both){$script:manifest=Join-Path ([IO.Path]::GetTempPath()) ('video-'+[guid]::NewGuid().ToString('N')+'.jsonl');$a+=@('--no-simulate','--print-to-file','after_move:%(filepath)j',$script:manifest)}};Save-Settings;Add-Task $script:yt ($a+@('--',$u)) $label '' '' $u;Start-Queue}catch{Clean-Manifest;Handle-RequestError $_.Exception}})
$inspect.Add_Click({try{Detect;if(-not $script:yt){throw 'Не найден yt-dlp.'};$u=Valid-Url;Assert-RequestPrerequisites $u;$script:queue.Clear();$script:both=$false;$grant=Request-BrowserAuthorization $u 'formats';Add-FormatTasks $grant $u;Start-Queue}catch{Handle-RequestError $_.Exception}})
$toolsBtn.Add_Click({try{Detect;Say ('yt-dlp: '+$script:yt);Say ('ffmpeg: '+$script:ff);Say ('ffprobe: '+$script:probe);Say ('deno: '+$script:deno);Say ('node: '+$script:node);if($script:runtime){Say ('JS: '+$script:runtime.Name+' '+$script:runtime.Version)};$missing=@();if(-not $script:yt){$missing+='yt-dlp.yt-dlp'};if(-not ($script:ff -and $script:probe)){$missing+='Gyan.FFmpeg'};if(-not $script:runtime){$missing+='DenoLand.Deno'};$action=if($missing.Count){'install'}else{'upgrade'};$ids=if($missing.Count){$missing}else{@('yt-dlp.yt-dlp','Gyan.FFmpeg')+@(if($script:deno){'DenoLand.Deno'})};$prompt=if($missing.Count){'Установить отсутствующие инструменты через WinGet?'}else{'Проверить обновления инструментов через WinGet?'};if([Windows.Forms.MessageBox]::Show($f,($prompt+"`n"+($ids -join "`n")),'Инструменты','YesNo','Question') -ne 'Yes'){return};$wg=Find-Tool 'winget';if(-not $wg){throw 'WinGet не найден. Установите App Installer или положите exe инструментов рядом с приложением.'};$script:queue.Clear();$script:both=$false;foreach($id in $ids){Add-Task $wg @($action,'--id',$id,'-e','--source','winget','--accept-package-agreements','--accept-source-agreements','--disable-interactivity') "WinGet: $id"};Start-Queue}catch{ErrorBox $_.Exception.Message}})
$paste.Add_Click({try{if([Windows.Forms.Clipboard]::ContainsText()){$url.Text=[Windows.Forms.Clipboard]::GetText().Trim()}}catch{ErrorBox $_.Exception.Message}})
$browse.Add_Click({$d=New-Object Windows.Forms.FolderBrowserDialog;try{if(Test-Path -LiteralPath $folder.Text){$d.SelectedPath=$folder.Text};if($d.ShowDialog($f) -eq 'OK'){$folder.Text=$d.SelectedPath}}finally{$d.Dispose()}})
$open.Add_Click({try{if(-not (Test-Path -LiteralPath $folder.Text -PathType Container)){throw 'Папка пока не создана.'};Start-Process explorer.exe -ArgumentList (Quote-Arg ([IO.Path]::GetFullPath($folder.Text)))}catch{ErrorBox $_.Exception.Message}})
$copy.Add_Click({if($log.Text){[Windows.Forms.Clipboard]::SetText($log.Text)}});$clear.Add_Click({$log.Clear()})
$cancel.Add_Click({if($script:job){$script:cancelled=$true;$script:queue.Clear();$status.Text='Остановка…';try{$script:job.Stop()}catch{ErrorBox $_.Exception.Message}}})
$mode.Add_SelectedIndexChanged({$v=$mode.SelectedIndex -ne 1;$a=$mode.SelectedIndex -ne 0;$res.Enabled=$v;$container.Enabled=$v;$audio.Enabled=$a;$quality.Enabled=($a -and $audio.SelectedItem -notin @('WAV','FLAC'));$hint.Text=if($mode.SelectedIndex -eq 2){'Видео загружается один раз, отдельный звук создаётся из него.'}elseif($mode.SelectedIndex -eq 1){'Конвертация в MP3/FLAC не улучшает качество источника.'}else{'Совместимый MP4 выбирает H.264/AAC; для 4K лучше MKV.'}})
$playlist.Add_CheckedChanged({$range.Enabled=$playlist.Checked});$subs.Add_CheckedChanged({$lang.Enabled=$subs.Checked;$autosubs.Enabled=$subs.Checked})
$audio.Add_SelectedIndexChanged({$quality.Enabled=($mode.SelectedIndex -ne 0 -and $audio.SelectedItem -notin @('WAV','FLAC'))})
$f.Add_FormClosing({param($sender,$e)if($script:job){if([Windows.Forms.MessageBox]::Show($f,'Остановить текущую операцию и закрыть окно?','Выход','YesNo','Question') -ne 'Yes'){$e.Cancel=$true;return};try{$script:job.Stop();Dispose-MediaJob}catch{};$script:job=$null};$titleTimer.Stop();$timer.Stop();Clean-Manifest;Clean-AudioTemps;Save-Settings})
function Update-AuthControls {
    $authMethod.Enabled=$useBrowser.Checked
    $readProfile=$useBrowser.Checked -and $authMethod.SelectedIndex -eq 0
    $authBrowser.Enabled=$readProfile;$authProfile.Enabled=$readProfile;$authBrowse.Enabled=$readProfile
}
$useBrowser.Add_CheckedChanged({Update-AuthControls})
$authMethod.Add_SelectedIndexChanged({Update-AuthControls})
$authBrowse.Add_Click({
    $picker=New-Object Windows.Forms.FolderBrowserDialog
    $picker.Description='Выберите папку профиля браузера, где вы уже авторизованы. Cookies будут прочитаны только после отдельного согласия на операцию.'
    $picker.ShowNewFolderButton=$false
    try{if($picker.ShowDialog($f) -eq 'OK'){$authProfile.Text=$picker.SelectedPath}}finally{$picker.Dispose()}
})
Update-AuthControls
$name.Add_TextChanged({if(-not $script:settingAutoName){$script:nameEdited=-not [string]::IsNullOrWhiteSpace($name.Text)}})
$url.Add_TextChanged({
    $script:lastLinkEdit=Get-Date;$script:attemptedTitleUrl=''
    if(-not $script:nameEdited){$script:settingAutoName=$true;try{$name.Clear()}finally{$script:settingAutoName=$false}}
})
$titleTimer=New-Object Windows.Forms.Timer;$titleTimer.Interval=400
$titleTimer.Add_Tick({
    if($script:job -or $useBrowser.Checked -or $script:nameEdited -or ((Get-Date)-$script:lastLinkEdit).TotalMilliseconds -lt 1200){return}
    try{$value=Valid-Url}catch{return}
    if([string]::Equals($script:attemptedTitleUrl,$value,[StringComparison]::Ordinal)){return}
    try{Start-TitleLookup $value}catch{$script:attemptedTitleUrl=$value;Say ('[НАЗВАНИЕ] '+$_.Exception.Message)}
})
$audio.Enabled=$false;$quality.Enabled=$false;$range.Enabled=$false;$lang.Enabled=$false;$autosubs.Enabled=$false
Detect;Say 'Вставьте ссылку, выберите режим и папку. Для просмотра доступных дорожек нажмите «Форматы».';Say 'Вход из браузера используется только после отдельного согласия на вкладке «Авторизация». DRM не обходится.'
function Get-ExtensionBrowser { @('chrome','opera','firefox','edge')[$extensionBrowser.SelectedIndex] }
function Update-ExtensionHelp {
    $browser=Get-ExtensionBrowser
    $extensionHelp.Text=if($browser -eq 'firefox'){'1. Нажмите «Подготовить». 2. Откройте about:debugging → Этот Firefox → Загрузить временное дополнение → manifest.json из открытой папки. Без подписи установка действует до перезапуска браузера. 3. На странице ролика нажмите значок расширения и разрешите разовую передачу.'}else{'1. Нажмите «Подготовить». 2. Откройте страницу расширений выбранного браузера. Включите режим разработчика → Загрузить распакованное расширение → выберите открытую папку. 3. На странице ролика нажмите значок расширения и разрешите разовую передачу. Приложение должно быть открыто.'}
    if('VideoBridge.Setup' -as [type]){$extensionStatus.Text=[VideoBridge.Setup]::Status($browser)}else{$extensionStatus.Text='Настройка доступна из собранного Portable EXE.'}
}
$extensionBrowser.Add_SelectedIndexChanged({Update-ExtensionHelp})
$extensionPrepare.Add_Click({try{
    if(-not ('VideoBridge.Setup' -as [type])){throw 'Запустите собранный Portable EXE.'}
    $path=[VideoBridge.Setup]::PrepareEmbedded((Get-ExtensionBrowser));Update-ExtensionHelp
    Start-Process explorer.exe -ArgumentList (Quote-Arg $path)
    [void][Windows.Forms.MessageBox]::Show($f,('Файлы расширения и модуль связи подготовлены. Теперь загрузите расширение вручную в выбранном браузере.'+"`r`n`r`n"+$extensionHelp.Text),'Настройка расширения','OK','Information')
}catch{ErrorBox $_.Exception.Message}})
$extensionFolder.Add_Click({try{
    if(-not ('VideoBridge.Setup' -as [type])){throw 'Запустите Portable EXE.'}
    $path=[VideoBridge.Setup]::Folder((Get-ExtensionBrowser));if(-not (Test-Path -LiteralPath $path)){throw 'Сначала нажмите «Подготовить».'}
    Start-Process explorer.exe -ArgumentList (Quote-Arg $path)
}catch{ErrorBox $_.Exception.Message}})
$extensionPage.Add_Click({try{
    [void][Windows.Forms.MessageBox]::Show($f,$extensionHelp.Text,'Установка в браузере','OK','Information')
    if('VideoBridge.Setup' -as [type]){[VideoBridge.Setup]::OpenPage((Get-ExtensionBrowser))}
}catch{ErrorBox $_.Exception.Message}})
$extensionForget.Add_Click({$script:extensionSession=$null;$extensionStatus.Text='Полученный сеанс удалён из памяти.'})
Update-ExtensionHelp
$bridgeTimer=New-Object Windows.Forms.Timer;$bridgeTimer.Interval=500
$bridgeTimer.Add_Tick({
    if($script:extensionSession -and (([datetime]::UtcNow)-$script:extensionSession.ReceivedUtc).TotalMinutes -ge 5){$script:extensionSession=$null;$extensionStatus.Text='Срок сеанса истёк. Передайте страницу заново.'}
    if($script:job -or -not ('VideoBridge.Inbox' -as [type])){return}
    $session=[VideoBridge.Inbox]::Take();if(-not $session){return}
    if((([datetime]::UtcNow)-$session.ReceivedUtc).TotalMinutes -ge 5){return}
    $bridgeTimer.Stop()
    try{
        $text="Расширение передало название, ссылку и cookies текущего сайта:`r`n$($session.url)`r`n`r`nДа — принять сеанс в память на 5 минут и подставить ссылку. Перед запросом потребуется отдельное согласие. Нет — удалить переданные данные. Скачивание автоматически не начинается."
        if([Windows.Forms.MessageBox]::Show($f,$text,'Принять сеанс из расширения?','YesNo','Question','Button2') -eq 'Yes'){
            $useBrowser.Checked=$true;$authMethod.SelectedIndex=1;$url.Text=$session.url
            Set-VideoTitle $session.title $session.url
            $script:extensionSession=$session;$extensionStatus.Text='Сеанс принят на 5 минут, для одной операции.';$tabs.SelectedTab=$authTab
        }
    }finally{$bridgeTimer.Start()}
})
$f.Add_FormClosed({$bridgeTimer.Stop();$script:extensionSession=$null;$script:preparedExtensionSession=$null;if('VideoBridge.Inbox' -as [type]){[VideoBridge.Inbox]::Stop()}})
if ($NoShow) { return }
if('VideoBridge.Inbox' -as [type]){[void][VideoBridge.Inbox]::Start();$bridgeTimer.Start()}
$timer.Start();$titleTimer.Start();[void]$f.ShowDialog();$bridgeTimer.Dispose();$titleTimer.Dispose();$timer.Dispose();$f.Dispose()
