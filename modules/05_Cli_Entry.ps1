# ==============================================================================
# Module 05: Command-line entry point and interactive reboot prompts
# ==============================================================================

$script:ToolVersion = "__TOOL_VERSION__"
$script:BuildDate = "__BUILD_DATE__"
$script:BuildCommit = "__BUILD_COMMIT__"

function Parse-CliOptions([array]$rawArgs) {
 $opts = [PSCustomObject]@{
  DryRun = $false
  Status = $false
  Json = $false
  TargetDisk = -1
  Help = $false
  NoPause = $false
  DelaySeconds = 7
  UnknownArg = ""
 }
 $clean = @($rawArgs | Where-Object { $null -ne $_ -and ([string]$_).Trim() -ne "" } | ForEach-Object { ([string]$_).Trim() })
 for ($i = 0; $i -lt $clean.Count; $i++) {
  $a = $clean[$i]
  $delayText = ""
  if ($a -match "^(?i)(--dry-run|/dry-run|--dryrun|/dryrun|-n)$") { $opts.DryRun = $true }
  elseif ($a -match "^(?i)(--status|/status|-s)$") { $opts.Status = $true }
  elseif ($a -eq "--json") { $opts.Json = $true; $opts.NoPause = $true }
  elseif ($a -eq "--target-disk") {
   $diskNumber = 0
   if (($i + 1) -lt $clean.Count -and $clean[$i + 1] -match "^[0-9]+$" -and [int]::TryParse($clean[$i + 1], [ref]$diskNumber)) {
    $i++
    $opts.TargetDisk = $diskNumber
   } else { $opts.UnknownArg = $a }
  }
  elseif ($a -match "^(?i)(--help|/help|-h|/\?)$") { $opts.Help = $true }
  elseif ($a -match "^(?i)(--no-pause|/no-pause|--nopause|/nopause)$") { $opts.NoPause = $true }
  elseif ($a -match "^(?i)(--delay|/delay|-t)$") {
   if (($i + 1) -lt $clean.Count -and $clean[$i + 1] -match "^[0-9]+$") {
    $i++
    $delayText = $clean[$i]
   } else {
    $opts.UnknownArg = $a
   }
  } elseif ($a -match "^(?i)(?:--delay=|/delay=)([0-9]+)$") {
   $delayText = $matches[1]
  } elseif (-not $opts.UnknownArg) {
   $opts.UnknownArg = $a
  }
  if ($delayText) {
   $delayValue = 0
   $opts.DelaySeconds = if ([int]::TryParse($delayText, [ref]$delayValue)) { [Math]::Min(60, $delayValue) } else { 60 }
  }
 }
 if ($opts.Json -and -not ($opts.Status -or $opts.DryRun) -and -not $opts.UnknownArg) { $opts.UnknownArg = "--json" }
 return $opts
}

function Wait-ExitPauseIfNeeded($opts) {
 if ($opts -and $opts.NoPause) { return }
 if (-not (Test-IsStandaloneConsoleWindow)) { return }
 Write-Host ""
 Write-Host (U "\uC885\uB8CC\uD558\uB824\uBA74 \uC544\uBB34 \uD0A4\uB098 \uB204\uB974\uC138\uC694...") -ForegroundColor DarkGray
 try {
  $null = [Console]::ReadKey($true)
 } catch {
  Read-Host | Out-Null
 }
}

function Invoke-CountdownBeforeReboot([int]$seconds) {
 if ($seconds -le 0) { return $true }
 for ($rem = $seconds; $rem -ge 1; $rem--) {
  $lineMsg = "  " + [string]::Format((U "{0}\uCD08 \uD6C4 \uC9C4\uC785\uD569\uB2C8\uB2E4.  [Enter] \uC989\uC2DC \uC9C4\uC785  |  [Esc] \uCDE8\uC18C"), $rem) + "   "
  try {
   Write-Host ("`r" + $lineMsg) -NoNewline -ForegroundColor Cyan
  } catch {
   Write-Host $lineMsg -ForegroundColor Cyan
  }
  for ($t = 0; $t -lt 10; $t++) {
   try {
    if ([Console]::KeyAvailable) {
     $key = [Console]::ReadKey($true)
     if ($key.Key -eq [ConsoleKey]::Escape -or $key.Key -eq [ConsoleKey]::Q) {
      Write-Host ""
      Write-Host ("`n" + (U "[\uC548\uB0B4]") + " " + (U "\uC0AC\uC6A9\uC790 \uC694\uCCAD\uC73C\uB85C \uC7AC\uBD80\uD305\uC774 \uCDE8\uC18C\uB418\uC5C8\uC2B5\uB2C8\uB2E4.")) -ForegroundColor Yellow
      return $false
     }
     if ($key.Key -eq [ConsoleKey]::Enter -or $key.Key -eq [ConsoleKey]::Spacebar) {
      Write-Host ""
      return $true
     }
    }
   } catch {}
   Start-Sleep -Milliseconds 100
  }
 }
 Write-Host ""
 return $true
}

function Get-VendorHotkeyMeta($sysInfo) {
 $bmKey = if ($sysInfo -and $sysInfo.PSObject.Properties["BootMenuKey"] -and $sysInfo.BootMenuKey) { [string]$sysInfo.BootMenuKey } else { "F12/F11/F9" }
 $bsKey = if ($sysInfo -and $sysInfo.PSObject.Properties["BiosSetupKey"] -and $sysInfo.BiosSetupKey) { [string]$sysInfo.BiosSetupKey } else { "F2/Del" }
 $svKey = if ($sysInfo -and $sysInfo.PSObject.Properties["BiosSaveKey"] -and $sysInfo.BiosSaveKey) { [string]$sysInfo.BiosSaveKey } else { "F10" }
 $actTxt = if ($sysInfo -and $sysInfo.PSObject.Properties["BiosShortAction"] -and $sysInfo.BiosShortAction) { [string]$sysInfo.BiosShortAction } else { U "USB Boot \uCF1C\uAE30, Fast Boot \uBC0F \uD544\uC694 \uC2DC Secure Boot \uB044\uAE30" }
 return [PSCustomObject]@{
  BootMenuKey = $bmKey
  BiosSetupKey = $bsKey
  BiosSaveKey = $svKey
  BiosShortAction = $actTxt
 }
}

function Invoke-BiosSetupRebootWithNotice($sysInfo, [string]$titleText, [string]$detailText, $opts) {
 $hk = Get-VendorHotkeyMeta $sysInfo
 Write-Host ""
 Write-Host ((U "[\uC548\uB0B4]") + " " + $titleText) -ForegroundColor Yellow
 if ($detailText) {
  Write-Host (" - " + $detailText) -ForegroundColor White
 }
 Write-Host (" - " + [string]::Format((U "\uC870\uC791 \uC548\uB0B4 : {0} \uD6C4 [{1}] \uC800\uC7A5\u00B7\uC7AC\uC2DC\uC791 (\uBD80\uD2B8 \uBA54\uB274: [{2}])"), $hk.BiosShortAction, $hk.BiosSaveKey, $hk.BootMenuKey)) -ForegroundColor Gray

 if ($opts.DryRun) {
  Write-Host "[DRY-RUN] Action=BIOS_SETUP | Command: shutdown.exe /r /fw /f /t 0" -ForegroundColor Magenta
  return 0
 }

 if (-not (Invoke-CountdownBeforeReboot $opts.DelaySeconds)) {
  Wait-ExitPauseIfNeeded $opts
  return 2
 }

 Remove-StaleToolFirmwareEntries
 Write-Host (U "BIOS \uC14B\uC5C5 \uBA54\uB274\uB85C \uC9C4\uC785\uD569\uB2C8\uB2E4...") -ForegroundColor Cyan
 $fwRes = Invoke-SafeRebootCore "/r /fw /f /t 0"
 if ($fwRes.Success) { return 0 }

 Write-Host ""
 Write-Host ((U "[\uACBD\uACE0]") + " " + (U "\uD604\uC7AC \uD38C\uC6E8\uC5B4(Legacy/CSM)\uB294 \uC790\uB3D9 BIOS \uC9C4\uC785(/fw)\uC744 \uC9C0\uC6D0\uD558\uC9C0 \uC54A\uC2B5\uB2C8\uB2E4.")) -ForegroundColor Red
 Write-Host (" - " + [string]::Format((U "\uC7AC\uC2DC\uC791 \uC9C1\uD6C4 BIOS \uD0A4 [{0}] \uB610\uB294 \uBD80\uD2B8 \uBA54\uB274 \uD0A4 [{1}]\uB97C \uC5F0\uD0C0\uD574 \uC9C1\uC811 \uC9C4\uC785\uD558\uC138\uC694."), $hk.BiosSetupKey, $hk.BootMenuKey)) -ForegroundColor Yellow
 Wait-ExitPauseIfNeeded $opts
 return 1
}

function Invoke-BootMenuRebootWithNotice($sysInfo, $decision, $opts) {
 $hk = Get-VendorHotkeyMeta $sysInfo
 $useBootMenu = ($decision.Action -eq "BOOT_MENU")
 Write-Host ""
 Write-Host ((U "[\uC548\uB0B4]") + " " + $decision.Title) -ForegroundColor Yellow
 if ($decision.Detail) {
  Write-Host (" - " + $decision.Detail) -ForegroundColor White
 }
 if ($useBootMenu) {
  Write-Host (" - " + [string]::Format((U "\uC870\uC791 \uC548\uB0B4 : \uC9C4\uC785 \uD6C4 [\uC7A5\uCE58 \uC0AC\uC6A9]\uC5D0\uC11C USB \uC120\uD0DD (\uBA54\uC778\uBCF4\uB4DC \uBD80\uD2B8 \uBA54\uB274\uB294 \uC7AC\uC2DC\uC791 \uC9C1\uD6C4 [{0}] \uC5F0\uD0C0)"), $hk.BootMenuKey)) -ForegroundColor Gray
 } else {
  Write-Host (" - " + [string]::Format((U "\uC870\uC791 \uC548\uB0B4 : \uBD80\uD305 \uC21C\uC11C \uBCC0\uACBD \uD6C4 [{0}] \uC800\uC7A5\u00B7\uC7AC\uC2DC\uC791 (\uBA54\uC778\uBCF4\uB4DC \uBD80\uD2B8 \uBA54\uB274\uB294 \uC7AC\uC2DC\uC791 \uC9C1\uD6C4 [{1}] \uC5F0\uD0C0)"), $hk.BiosSaveKey, $hk.BootMenuKey)) -ForegroundColor Gray
 }

 if ($opts.DryRun) {
  $cmdLabel = if ($useBootMenu) { "shutdown.exe /r /o /f /t 0" } else { "shutdown.exe /r /fw /f /t 0" }
  Write-Host ("[DRY-RUN] Action=$($decision.Action) | Command: $cmdLabel") -ForegroundColor Magenta
  return 0
 }

 if (-not (Invoke-CountdownBeforeReboot $opts.DelaySeconds)) {
  Wait-ExitPauseIfNeeded $opts
  return 2
 }

 if ($useBootMenu) {
  Write-Host (U "Windows \uACE0\uAE09 \uBD80\uD305 \uBA54\uB274\uB85C \uC9C4\uC785\uD569\uB2C8\uB2E4...") -ForegroundColor Cyan
  $bmRes = Invoke-SafeRebootCore "/r /o /f /t 0"
  if ($bmRes.Success) { return 0 }
  Write-Host ((U "[\uC548\uB0B4]") + " " + (U "\uACE0\uAE09 \uBD80\uD305 \uD638\uCD9C\uC774 \uC2E4\uD328\uD558\uC5EC BIOS \uC14B\uC5C5 \uC9C4\uC785\uC73C\uB85C \uC804\uD658\uD569\uB2C8\uB2E4...")) -ForegroundColor Yellow
 } else {
  Write-Host (U "BIOS \uC14B\uC5C5 \uBA54\uB274\uB85C \uC9C4\uC785\uD569\uB2C8\uB2E4...") -ForegroundColor Cyan
 }

 $fwFallback = Invoke-SafeRebootCore "/r /fw /f /t 0"
 if ($fwFallback.Success) { return 0 }

 Write-Host ""
 Write-Host ((U "[\uACBD\uACE0]") + " " + (U "\uD604\uC7AC \uD38C\uC6E8\uC5B4(Legacy/CSM)\uB294 \uC790\uB3D9 BIOS \uC9C4\uC785(/fw)\uC744 \uC9C0\uC6D0\uD558\uC9C0 \uC54A\uC2B5\uB2C8\uB2E4.")) -ForegroundColor Red
 Write-Host (" - " + [string]::Format((U "\uC7AC\uC2DC\uC791 \uC9C1\uD6C4 BIOS \uD0A4 [{0}] \uB610\uB294 \uBD80\uD2B8 \uBA54\uB274 \uD0A4 [{1}]\uB97C \uC5F0\uD0C0\uD574 \uC9C1\uC811 \uC9C4\uC785\uD558\uC138\uC694."), $hk.BiosSetupKey, $hk.BootMenuKey)) -ForegroundColor Yellow
 Wait-ExitPauseIfNeeded $opts
 return 1
}

# Execute Rule 2 with Advanced Boot and BIOS Setup available as fallbacks.
function Get-CliUsbProfileLabel($usb) {
 if (-not $usb.BootMediaProfile) { return "-" }
 if ($usb.BootMediaDetail) { return ($usb.BootMediaProfile + "/" + $usb.BootMediaDetail) }
 return $usb.BootMediaProfile
}

function Invoke-DirectBootSilentOrFallback($sysInfo, $decision, $opts) {
 if ($opts.DryRun) {
  $targetUsb = $decision.TargetUsb
  $plan = Get-DirectUsbBootPlan $sysInfo $targetUsb @($decision.MatchedNvram)
  $method = if ($plan.PreferredNative) {
   "NATIVE_NVRAM_BOOTSEQUENCE (" + $plan.PreferredNative.Identifier + " : " + $plan.PreferredNative.Description + ")"
  } elseif ($targetUsb.BestEfiRelPath) {
   "DIRECT_EFI_REGISTER (" + $targetUsb.BestBootPartDisplay + $targetUsb.BestEfiRelPath + ")"
  } else {
   "DIRECT_EFI_PROBE (" + $targetUsb.BestBootPartDisplay + ")"
  }
  $paths = (@($plan.Method) + @($plan.FallbackMethods) | Where-Object { $_ }) -join " -> "
  Write-Host ("[DRY-RUN] Rule=2 Action=DIRECT_USB_BOOT | Target=Disk $($targetUsb.DiskNumber) ($($targetUsb.DisplayLabel)) | Profile=$(Get-CliUsbProfileLabel $targetUsb) | Path=$paths | Method=$method | Command: shutdown.exe /r /f /t 0") -ForegroundColor Green
  return 0
 }

 $direct = Invoke-OneClickDirectUsbBoot $sysInfo $decision -Reboot
 if (-not $direct.Registered) {
  $failDetail = [string]::Format((U "\uAC10\uC9C0 \uC0AC\uC720 : UEFI NVRAM \uC77C\uD68C\uC131 \uBD80\uD305 \uB4F1\uB85D \uAC80\uC99D\uC5D0 \uC2E4\uD328\uD588\uC2B5\uB2C8\uB2E4: {0}"), $(if ($direct.Error) { $direct.Error } else { "bcdedit error" }))
  if ($direct.UnsafeToReboot) {
   Write-Host $failDetail -ForegroundColor Red
   Wait-ExitPauseIfNeeded $opts
   return 1
  }
  if ($decision.CanBootMenu) {
   return (Invoke-BootMenuRebootWithNotice $sysInfo ([PSCustomObject]@{
    Action = "BOOT_MENU"
    Title = U "USB \uC9C1\uC811 \uBD80\uD305\uC744 \uB4F1\uB85D\uD560 \uC218 \uC5C6\uC5B4 Windows \uACE0\uAE09 \uBD80\uD305 \uBA54\uB274\uB85C \uC9C4\uC785\uD569\uB2C8\uB2E4."
    Detail = $failDetail
   }) $opts)
  }
  return (Invoke-BiosSetupRebootWithNotice `
   $sysInfo `
   (U "USB \uC9C1\uC811 \uBD80\uD305\uC774 \uC81C\uD55C\uB41C \uC0C1\uD0DC\uAC00 \uAC10\uC9C0\uB418\uC5B4 BIOS \uC14B\uC5C5 \uBA54\uB274\uB85C \uC9C4\uC785\uD569\uB2C8\uB2E4.") `
   $failDetail `
   $opts)
 }

 $rb = $direct.RebootResult
 if ($rb.Success) { return 0 }

 Write-Host ((U "[\uC624\uB958]") + " " + [string]::Format((U "\uC7AC\uBD80\uD305 \uBA85\uB839 \uC2E4\uD589\uC5D0 \uC2E4\uD328\uD588\uC2B5\uB2C8\uB2E4 (ExitCode={0})"), $rb.ExitCode)) -ForegroundColor Red
 if ($rb.Output) { Write-Host (" - " + $rb.Output) -ForegroundColor Yellow }
 Wait-ExitPauseIfNeeded $opts
 return 1
}

function Show-CliHelp {
 Write-Host ("OneClick USB Booting Helper v" + $script:ToolVersion + " (" + $script:BuildDate + ")") -ForegroundColor Cyan
 Write-Host "Usage: OneClick_USB_Boot.bat [--status] [--dry-run] [--json] [--target-disk <number>] [--delay <sec>] [--no-pause] [--help]" -ForegroundColor Gray
 Write-Host "  (no args)   Execute automatic USB boot rules (1~4)"
 Write-Host "  --status    Show detected system, BIOS, USB, and rule evaluation without rebooting"
 Write-Host "  --dry-run   Simulate full execution without modifying NVRAM or rebooting"
 Write-Host "  --json      Print a UTF-8 JSON result for --status or --dry-run"
 Write-Host "  --target-disk N  Evaluate only the specified USB disk number"
 Write-Host "  --delay N   Set countdown seconds (0..60, default: 7) before Advanced Boot / BIOS Setup"
 Write-Host "  --no-pause  Skip exit pause and automatic elevation in diagnostic modes"
}

function Show-CliStatus($snap) {
 $s = $snap.SysInfo
 $d = $snap.BiosDiag
 $dec = $snap.Decision
 Write-Host ("=== OneClick USB Boot Status (v" + $script:ToolVersion + ") ===") -ForegroundColor Cyan
 Write-Host ("System      : [" + $s.HintVendor + "] " + $s.ModelName + " (BIOS: " + $s.BiosSetupKey + " / BootMenu: " + $s.BootMenuKey + ")")
 Write-Host ("Boot Mode   : " + $d.BootMode.Mode + " (" + $d.BootMode.Confidence + ") | AdvBootMenu=" + $d.CanBootMenu)
 Write-Host ("Secure Boot : " + $d.SecureBootState + " (" + $d.SecureBootConfidence + ") | USB Boot=" + $d.UsbBootState + " | FastBootWarn=" + $d.FastBootWarn)
 if ($snap.UsbInfo.PhysicalUsbList.Count -eq 0) {
  Write-Host "USB Disks   : (none)" -ForegroundColor Yellow
 } else {
  foreach ($u in $snap.UsbInfo.PhysicalUsbList) {
   $arrivalLabel = switch ($u.ArrivalState) {
    "AtBoot" { U "\uBD80\uD305 \uC2DC \uC5F0\uACB0" }
    "AfterBoot" { U "\uBD80\uD305 \uD6C4 \uC5F0\uACB0" }
    default { U "\uD655\uC778 \uBD88\uAC00" }
   }
   Write-Host ("USB Disk " + $u.DiskNumber + "  : " + $u.DisplayLabel + " [" + $u.SizeGB + "] | Bootable=" + $u.IsBootable + " | UEFI=" + $u.IsUefiBootable + " | Profile=" + (Get-CliUsbProfileLabel $u) + " | MultiBoot=" + $u.IsMultiBoot + " | Arrival=" + $arrivalLabel + " | Parts=" + $u.Partitions)
  }
 }
 Write-Host ("Decision    : Rule " + $dec.Rule + " -> " + $dec.Action + " (" + $dec.ReasonCode + ")") -ForegroundColor Green
 if ($dec.DirectBootPath) {
  $paths = (@($dec.DirectBootPath) + @($dec.DirectBootFallbacks)) -join " -> "
  Write-Host ("Direct Path : " + $paths)
 }
 if ($dec.Title) { Write-Host ("Message     : " + $dec.Title + $(if ($dec.Detail) { " / " + $dec.Detail } else { "" })) }
}

function Start-OneClickUsbMain {
 try { [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false) } catch {}
 $rawArgs = @(if ($env:ONECLICK_ARG_COUNT) {
  for ($i = 1; $i -le [int]$env:ONECLICK_ARG_COUNT; $i++) { [Environment]::GetEnvironmentVariable("SELF_ARG$i") }
 } else { $env:SELF_ARG1; $env:SELF_ARG2; $env:SELF_ARG3; $env:SELF_ARG4 })
 $opts = Parse-CliOptions $rawArgs

 try {
  if ($opts.Help -and -not $opts.Json) {
   Show-CliHelp
   exit 0
  }

  if ($opts.UnknownArg) {
   if ($opts.Json) {
    ConvertTo-Json -Compress -InputObject @{ ApiVersion = $script:OneClickUsbEngineApiVersion; Error = "INVALID_ARGUMENT"; Argument = $opts.UnknownArg }
    exit 1
   }
   Write-Host ((U "[\uC624\uB958]") + " " + [string]::Format((U "\uC54C \uC218 \uC5C6\uB294 \uC2E4\uD589 \uC635\uC158\uC785\uB2C8\uB2E4: {0}"), $opts.UnknownArg)) -ForegroundColor Red
   Show-CliHelp
   Wait-ExitPauseIfNeeded $opts
   exit 1
  }

  if ([string]$env:SystemDrive -ieq "X:" -and (-not $opts.Status) -and (-not $opts.DryRun)) {
   Write-Host ((U "[\uACBD\uACE0]") + " " + (U "\uD604\uC7AC \uC774\uBBF8 WinPE(X:) \uBD80\uD305 \uD658\uACBD\uC5D0\uC11C \uC2E4\uD589 \uC911\uC785\uB2C8\uB2E4.")) -ForegroundColor Yellow
   Wait-ExitPauseIfNeeded $opts
   exit 1
  }

  $snap = Get-UsbBootFullSnapshot (-not ($opts.Status -or $opts.DryRun)) $opts.TargetDisk
  if ($opts.Json) {
   $jsonResult = [ordered]@{
    EngineVersion = $script:ToolVersion
    ApiVersion = $script:OneClickUsbEngineApiVersion
    Mode = if ($opts.Status) { "status" } else { "dry-run" }
    Snapshot = $snap
   }
   ConvertTo-Json -InputObject $jsonResult -Depth 10 -Compress
   if (-not $opts.Status -and $snap.Decision.Rule -eq 1) { exit 1 }
   exit 0
  }
  if ($opts.Status) {
   Show-CliStatus $snap
   exit 0
  }

  $dec = $snap.Decision
  if ($opts.DryRun -and $dec.Rule -ne 2) {
   foreach ($usb in $dec.BootDisks) {
    Write-Host ("[DRY-RUN] Disk $($usb.DiskNumber) | Profile=$(Get-CliUsbProfileLabel $usb)")
   }
  }
  switch ($dec.Rule) {
   1 {
    Write-Host ((U "[\uACBD\uACE0]") + " " + $dec.Title) -ForegroundColor Red
    if ($dec.Detail) { Write-Host (" - " + $dec.Detail) -ForegroundColor Yellow }
    if (-not $opts.DryRun) { Wait-ExitPauseIfNeeded $opts }
    exit 1
   }
   2 {
    $rc2 = Invoke-DirectBootSilentOrFallback $snap.SysInfo $dec $opts
    exit $rc2
   }
   3 {
    $rc3 = Invoke-BootMenuRebootWithNotice $snap.SysInfo $dec $opts
    exit $rc3
   }
   4 {
    $rc4 = Invoke-BiosSetupRebootWithNotice $snap.SysInfo $dec.Title $dec.Detail $opts
    exit $rc4
   }
  }
 } catch {
  if ($opts.Json) {
   ConvertTo-Json -Compress -InputObject @{ ApiVersion = $script:OneClickUsbEngineApiVersion; Error = $_.Exception.Message }
   exit 1
  }
  Write-Host ((U "[\uC624\uB958]") + " " + $_.Exception.Message) -ForegroundColor Red
  Wait-ExitPauseIfNeeded $opts
  exit 1
 }
}

if (-not $env:ONECLICK_USB_TEST_MODE) {
 Start-OneClickUsbMain
}
