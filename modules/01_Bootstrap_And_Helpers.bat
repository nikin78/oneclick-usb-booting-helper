<# :
@echo off
setlocal EnableDelayedExpansion
set "ONECLICK_CMD_LINE=!CMDCMDLINE!"
setlocal DisableDelayedExpansion
set "SELF_PATH=%~f0"
set "ONECLICK_ARG_COUNT=0"
set "ONECLICK_JSON="
set "ONECLICK_DIAGNOSTIC="
set "ONECLICK_NO_PAUSE="
:COLLECT_ARGS
if "%~1"=="" goto :ARGS_READY
set /a ONECLICK_ARG_COUNT+=1 >nul
set "SELF_ARG%ONECLICK_ARG_COUNT%=%~1"
if /i "%~1"=="--json" set "ONECLICK_JSON=1"
for %%A in (--status /status -s --dry-run /dry-run --dryrun /dryrun -n) do if /i "%~1"=="%%A" set "ONECLICK_DIAGNOSTIC=1"
for %%A in (--no-pause /no-pause --nopause /nopause) do if /i "%~1"=="%%A" set "ONECLICK_NO_PAUSE=1"
shift
goto :COLLECT_ARGS

:ARGS_READY
cd /d "%SystemRoot%\System32"

if defined ONECLICK_JSON goto :RUN_ELEVATED
if defined ONECLICK_DIAGNOSTIC if defined ONECLICK_NO_PAUSE goto :RUN_ELEVATED
if /i "%SystemDrive%"=="X:" goto :RUN_ELEVATED
if /i "%SELF_ARG1%"=="--help" goto :RUN_ELEVATED
if /i "%SELF_ARG1%"=="/help" goto :RUN_ELEVATED
if /i "%SELF_ARG1%"=="-h" goto :RUN_ELEVATED
if "%SELF_ARG1%"=="/?" goto :RUN_ELEVATED
net session >nul 2>&1
if %errorlevel% equ 0 goto :RUN_ELEVATED
fltmc >nul 2>&1
if %errorlevel% equ 0 goto :RUN_ELEVATED

"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -Command "$p=$env:SELF_PATH;$cli=@(for($i=1;$i -le [int]$env:ONECLICK_ARG_COUNT;$i++){[Environment]::GetEnvironmentVariable('SELF_ARG'+$i)});$noP=$cli|Where-Object{$_ -match '^(?i)(--no-pause|/no-pause|--nopause|/nopause)$'};$staged=$null;try{$isNet=$p.StartsWith('\\');if(-not $isNet){try{$rt=[IO.Path]::GetPathRoot($p);if($rt -and ([IO.DriveInfo]$rt).DriveType -eq 'Network'){$isNet=$true}}catch{}};$target=$p;if($isNet){$bytes=[IO.File]::ReadAllBytes($p);$dirs=@($env:TEMP,(Join-Path $env:LOCALAPPDATA 'Temp'),(Join-Path $env:PUBLIC 'Documents'))|Where-Object{$_ -and (Test-Path -LiteralPath $_)};foreach($d in $dirs){$owned=$false;try{$rt2=[IO.Path]::GetPathRoot($d);if($rt2 -and ([IO.DriveInfo]$rt2).DriveType -eq 'Network'){continue};$cand=Join-Path $d ('OneClick_USB_Stage_'+[guid]::NewGuid().ToString('N')+'.tmp');$tempFile=[IO.File]::Open($cand,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None);$owned=$true;try{$tempFile.Write($bytes,0,$bytes.Length)}finally{$tempFile.Dispose()};$staged=$cand;break}catch{if($owned){Remove-Item -LiteralPath $cand -Force -ErrorAction SilentlyContinue}}};if(-not $staged){throw 'Cannot stage script from network share to a local temp folder.'};$target=$staged};$q=[string][char]39;$eT=$target.Replace($q,$q+$q);$eO=$p.Replace($q,$q+$q);$argSetup='$env:ONECLICK_ARG_COUNT='+$cli.Count+';';for($i=0;$i -lt $cli.Count;$i++){$argSetup+='$env:SELF_ARG'+($i+1)+'='+$q+$cli[$i].Replace($q,$q+$q)+$q+';'};$stFlag=if($staged){'1'}else{'0'};$del=if($staged){'Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue'}else{''};$run='$p='+$q+$eT+$q+';$env:SELF_PATH='+$q+$eO+$q+';'+$argSetup+'$env:ONECLICK_STAGED='+$q+$stFlag+$q+';$env:ONECLICK_UAC_WINDOW='+$q+'1'+$q+';Set-Location (Join-Path $env:SystemRoot '+$q+'System32'+$q+');try{try{$c=[IO.File]::ReadAllText($p,[Text.Encoding]::ASCII)}finally{'+$del+'};Invoke-Expression $c}catch{Write-Host ('+$q+'[FATAL] '+$q+'+$_.Exception.Message) -ForegroundColor Red;Read-Host '+$q+'Press Enter to exit'+$q+'|Out-Null;exit 1}';$b64=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($run));$psExe=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe';Start-Process -FilePath $psExe -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-EncodedCommand',$b64) -Verb RunAs}catch{if($staged){Remove-Item -LiteralPath $staged -Force -ErrorAction SilentlyContinue};$ex=$_.Exception;$w32=if($ex -is [System.ComponentModel.Win32Exception]){$ex}elseif($ex.InnerException -is [System.ComponentModel.Win32Exception]){$ex.InnerException}else{$null};if($w32 -and $w32.NativeErrorCode -eq 1223){exit 0};Write-Host ('[UAC/LAUNCH ERROR] '+$ex.Message) -ForegroundColor Red;if(-not $noP){Read-Host 'Press Enter to exit'|Out-Null};exit 1}"
exit /b %errorlevel%

:RUN_ELEVATED
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -Command "try{$c=[System.IO.File]::ReadAllText($env:SELF_PATH,[System.Text.Encoding]::ASCII);Invoke-Expression $c}catch{Write-Host ('[FATAL] '+$_.Exception.Message) -ForegroundColor Red;exit 1}"
exit /b %errorlevel%
#>
