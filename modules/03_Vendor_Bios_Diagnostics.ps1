# ==============================================================================
# Module 03: System Vendor Identification, Multi-Signal BIOS Cross-Verification
#            & Boot Menu Capability Detection
# ==============================================================================

function Resolve-HospitalModelProfile([string]$vendor, [string]$hintVendor, [string]$modelName, [string]$cpuName, [string]$compName) {
 $assetCode = ""
 $assetYear = -1
 if ($compName -and $compName -match "^(?i)[CX](\d{2})\d{3,5}([A-Z0-9]{2})$") {
  $yy = [int]$matches[1]
  $assetYear = if ($yy -le 40) { 2000 + $yy } else { 1900 + $yy }
  $assetCode = $matches[2].ToUpper()
 }
 $h3Legacy = ($assetCode -eq "H3" -and $assetYear -in @(2013, 2014) -and $cpuName -match "\b(?:i5-3470|i7-3770)\b")
 $h3Modern = ($assetCode -eq "H3" -and $assetYear -eq 2024 -and $cpuName -match "\bi5-13500\b")
 $effVendor = if ($vendor -ne "Standard") { $vendor } elseif ($hintVendor -ne "Standard") { $hintVendor } else { "" }
 if (-not $effVendor -and $assetCode) {
  if ($assetCode -in @("S3","S4","S5","S8","S9","NS")) { $effVendor = "Samsung" }
  elseif ($assetCode -in @("H1","H2","H4","HS","H6","H8","H9","HB","HC","HE","NH") -or $h3Legacy -or $h3Modern) { $effVendor = "HP" }
  elseif ($assetCode -in @("D1","D4","D7","D8","DP","DC","ND")) { $effVendor = "Dell" }
  elseif ($assetCode -in @("L6","L7","NL")) { $effVendor = "LG" }
 }

 $genFamily = ""
 $resolvedModel = $modelName
 $isGenericModel = ($resolvedModel -match "^(?i)(Desktop PC|Samsung Desktop System|HP Desktop|Dell System)$")

 if ($effVendor -eq "Samsung") {
  if ($modelName -match "(?i)DB400T9A|DM500T9A" -or $assetCode -eq "S9" -or $cpuName -match "i[3579]-9\d{3}") {
   $genFamily = "SAMSUNG_DB400T"
   if ($isGenericModel -and $assetCode -eq "S9") { $resolvedModel = "Samsung Desktop (S9)" }
  } elseif ($modelName -match "(?i)DB400T8A|DB400T7B|DM500T8A" -or $assetCode -eq "S8" -or $cpuName -match "i[3579]-8\d{3}") {
   $genFamily = "SAMSUNG_DB400T"
   if ($isGenericModel -and $assetCode -eq "S8") { $resolvedModel = "Samsung Desktop (S8)" }
  } elseif ($assetCode -in @("S3","S4","S5") -or $cpuName -match "i[357]-(650|2\d{3})\b") {
   $genFamily = "SAMSUNG_LEGACY"
   if ($isGenericModel) { $resolvedModel = "Samsung Desktop (" + $(if ($assetCode) { $assetCode } else { "Legacy" }) + ")" }
  } else {
   $genFamily = "SAMSUNG_DB400T"
  }
 } elseif ($effVendor -eq "HP" -and $assetCode -eq "H3" -and $isGenericModel) {
  if ($h3Legacy) {
   $genFamily = "HP_PRODESK_G1_G5"
   $resolvedModel = "HP Compaq Pro 6300"
  } elseif ($h3Modern) {
   $genFamily = "HP_G8_G9"
   $resolvedModel = "HP Elite Tower 800 G9"
  }
 } elseif ($effVendor -eq "HP") {
  $isModernCpu = ($cpuName -match "i[3579]-1[0-4]\d{3}|Core\s*(\(TM\)\s*)?Ultra|Core\s+[3579]\s+\d{3}|Ryzen\s+[3579]\s+(?:PRO\s+)?[4-9]\d{3}")
  $isLegacyOrProDeskCpu = ($cpuName -match "i[3579]-[2-9]\d{3}")
  if ($modelName -match "(?i)\bG(6|7|8|9|10|11)\b|Elite\s+Tower\s+[68]00|Pro\s+Tower\s+[24]00|Elite\s+(Mini|SFF)\s+[68]00" -or
      $isModernCpu -or
      ((-not $isLegacyOrProDeskCpu) -and ($assetCode -in @("H1","H2","HB","HC","HE") -or ($assetCode -eq "H3" -and $assetYear -ge 2022)))) {
   $genFamily = "HP_G8_G9"
   if ($isGenericModel) {
    $resolvedModel = if ($assetCode -eq "H1" -or ($assetCode -eq "H2" -and $assetYear -lt 2024)) {
     "HP Desktop ($assetCode)"
    } elseif ($cpuName -match "i[3579]-10\d{3}") {
     "HP EliteDesk 800 G6"
    } elseif ($cpuName -match "i[3579]-1[2-4]\d{3}|Core\s*(\(TM\)\s*)?Ultra" -or ($assetCode -in @("H2","H3") -and $assetYear -ge 2024)) {
     "HP Elite Tower 800 G9"
    } else {
     "HP EliteDesk 800 G8"
    }
   }
  } elseif ($modelName -match "(?i)ProDesk\s+[46]00\s*G[1-5]|EliteDesk\s+[78]00\s*G[1-5]|Compaq\s+(Pro\s+6300|Elite\s+8300)" -or
            $isLegacyOrProDeskCpu -or
            $assetCode -in @("H3","H4","HS","H6","HD","H8","H9","H0")) {
   $genFamily = "HP_PRODESK_G1_G5"
   if ($isGenericModel) {
    $resolvedModel = switch ($assetCode) {
     "H8" { if ($cpuName -match "\bi5-7500\b") { "HP ProDesk 600 G3" } else { "HP ProDesk 600 (H8, G2/G3)" } }
     "H6" { "HP ProDesk 600 G2" }
     "HD" { "HP ProDesk 600 G2 DM" }
     "H4" { "HP ProDesk 600 G1" }
     "HS" { "HP ProDesk 600 G1" }
     default { "HP ProDesk Desktop" }
    }
   }
  }
 } elseif ($effVendor -eq "Dell") {
  if ($modelName -match "(?i)OptiPlex\s*(Tower|Plus|SFF|Micro)?\s*(7010|7020|5090|7090|3090|3080|5080|7080)|Dell\s+Pro\s+(Tower|Max|Slim|Micro)|Precision\s+\d{4}" -or
      $assetCode -in @("D8","DP") -or $cpuName -match "i[3579]-1[0-4]\d{3}|Core\s*(\(TM\)\s*)?Ultra") {
   $genFamily = "DELL_MODERN"
   if ($isGenericModel) {
    $resolvedModel = if ($assetCode -eq "DP") { "Dell Precision Tower (DP)" } elseif ($assetCode -eq "D8") { "Dell Desktop (D8)" } else { "Dell Desktop" }
   }
  } elseif ($modelName -match "(?i)OptiPlex\s*(3070|5070|7070|3060|5060|7060|3050|5050|7050|3040|5040|7040)" -or $assetCode -eq "D1" -or $cpuName -match "i[3579]-[6-9]\d{3}") {
   $genFamily = "DELL_OPTIPLEX_70"
   if ($isGenericModel) { $resolvedModel = if ($assetCode -eq "D1") { "Dell Desktop (D1)" } else { "Dell Desktop" } }
  }
 }

 return [PSCustomObject]@{
  EffectiveVendor = $effVendor
  AssetCode = $assetCode
  AssetYear = $assetYear
  GenFamily = $genFamily
  ModelName = $resolvedModel
 }
}

function ConvertFrom-RawSmbios([byte[]]$data) {
 $result = @{}
 if (-not $data -or $data.Length -lt 8) { return $result }
 $length = [BitConverter]::ToUInt32($data, 4)
 if ($length -gt ($data.Length - 8)) { return $result }
 $limit = 8 + [int]$length
 $fields = @{
  0 = @{ BIOSVendor = 4; BIOSVersion = 5 }
  1 = @{ SystemManufacturer = 4; SystemProductName = 5; SystemVersion = 6; SystemFamily = 26 }
  2 = @{ BaseBoardManufacturer = 4; BaseBoardProduct = 5 }
 }
 $offset = 8
 while ($offset + 4 -le $limit) {
  $recordType = [int]$data[$offset]
  $recordLength = [int]$data[$offset + 1]
  $stringStart = $offset + $recordLength
  if ($recordType -eq 127 -or $recordLength -lt 4 -or $stringStart + 1 -ge $limit) { break }
  $end = $stringStart
  while ($end + 1 -lt $limit -and ($data[$end] -ne 0 -or $data[$end + 1] -ne 0)) { $end++ }
  if ($end + 1 -ge $limit) { break }
  if ($fields.ContainsKey($recordType) -and $end -gt $stringStart) {
   $strings = [Text.Encoding]::UTF8.GetString($data, $stringStart, $end - $stringStart).Split([char]0)
   foreach ($field in $fields[$recordType].GetEnumerator()) {
    if ($field.Value -ge $recordLength -or $result.ContainsKey($field.Key)) { continue }
    $index = [int]$data[$offset + $field.Value]
    if ($index -gt 0 -and $index -le $strings.Length) { $result[$field.Key] = $strings[$index - 1].Trim() }
   }
  }
  $offset = $end + 2
 }
 return $result
}

function Get-SmbiosSystemInfo {
 Initialize-NativeHelpers
 if (-not $script:NativeHelperType) { return @{} }
 $buffer = [IntPtr]::Zero
 try {
  $provider = [uint32]0x52534D42 # 'RSMB'
  $size = $script:NativeHelperType::GetSystemFirmwareTable($provider, 0, $buffer, 0)
  if ($size -lt 8 -or $size -gt 16MB) { return @{} }
  $buffer = [Runtime.InteropServices.Marshal]::AllocHGlobal([int]$size)
  $read = $script:NativeHelperType::GetSystemFirmwareTable($provider, 0, $buffer, $size)
  if ($read -lt 8 -or $read -gt $size) { return @{} }
  $bytes = New-Object byte[] $read
  [Runtime.InteropServices.Marshal]::Copy($buffer, $bytes, 0, [int]$read)
  return (ConvertFrom-RawSmbios $bytes)
 } catch {
  return @{}
 } finally {
  if ($buffer -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::FreeHGlobal($buffer) }
 }
}

function Get-SystemInfo {
 $smbios = Get-SmbiosSystemInfo
 $rb = @{}
 $cpuName = ""
 try {
  $registryBios = Get-ItemProperty -Path "HKLM:\HARDWARE\DESCRIPTION\System\BIOS" -ErrorAction Stop
  foreach ($property in $registryBios.PSObject.Properties) { $rb[$property.Name] = $property.Value }
 } catch {}
 try {
  $cpu = Get-ItemProperty -LiteralPath "HKLM:\HARDWARE\DESCRIPTION\System\CentralProcessor\0" -Name ProcessorNameString -ErrorAction Stop
  $cpuName = ([string]$cpu.ProcessorNameString).Trim()
 } catch {}

 $vendorCandidates = @(
  $rb["SystemManufacturer"], $smbios["SystemManufacturer"],
  $rb["BaseBoardManufacturer"], $smbios["BaseBoardManufacturer"],
  $rb["BIOSVendor"], $smbios["BIOSVendor"]
 )
 $rawVendor = (($vendorCandidates | Where-Object { $_ } | Select-Object -Unique) -join " ").Trim()

 $placeholderRe = "^(?i)(System Product Name|To be filled.*|Default string|All Series|Not Specified|None|OEM|Desktop|Samsung Desktop System|HP Desktop|Dell System|Standard PC.*)$"
 $modelCandidates = @(
  $rb["SystemProductName"], $smbios["SystemProductName"],
  $rb["SystemVersion"], $smbios["SystemVersion"],
  $rb["SystemFamily"], $smbios["SystemFamily"],
  $rb["BaseBoardProduct"], $smbios["BaseBoardProduct"]
 )
 $modelName = "Desktop PC"
 foreach ($mc in $modelCandidates) {
  if ($mc -and $mc.Trim() -ne "" -and ($mc.Trim() -notmatch $placeholderRe)) {
   $modelName = $mc.Trim()
   break
  }
 }

 $vendor = "Standard"
 foreach ($src in @($vendorCandidates + $modelName)) {
  if (-not $src) { continue }
  if ($src -match "(?i)Samsung|\bSEC\b|\bDB400T|\bDM500T") { $vendor = "Samsung"; break }
  if ($src -match "(?i)\bHP\b|Hewlett-Packard|HP Inc|\bProDesk\b|\bEliteDesk\b|\bElite\s+Tower\b") { $vendor = "HP"; break }
  if ($src -match "(?i)\bDell\b|\bOptiPlex\b") { $vendor = "Dell"; break }
 }

 $hintVendor = $vendor
 if ($vendor -eq "Standard") {
  if ($rawVendor -match "(?i)\bLenovo\b|ThinkCentre|ThinkPad") { $hintVendor = "Lenovo" }
  elseif ($rawVendor -match "(?i)\bLG\b|LG Electronics") { $hintVendor = "LG" }
  elseif ($rawVendor -match "(?i)ASUS|ASUSTeK") { $hintVendor = "ASUS" }
  elseif ($rawVendor -match "(?i)ASRock") { $hintVendor = "ASRock" }
  elseif ($rawVendor -match "(?i)Gigabyte") { $hintVendor = "Gigabyte" }
  elseif ($rawVendor -match "(?i)Micro-Star|\bMSI\b") { $hintVendor = "MSI" }
  elseif ($rawVendor -match "(?i)Microsoft Corporation" -and $modelName -match "(?i)Surface") { $hintVendor = "Surface" }
 }

 $hospProf = Resolve-HospitalModelProfile $vendor $hintVendor $modelName $cpuName ([string]$env:COMPUTERNAME)
 if ($vendor -eq "Standard" -and $hospProf.EffectiveVendor -in @("Samsung","HP","Dell")) {
  $vendor = $hospProf.EffectiveVendor
  $hintVendor = $vendor
 } elseif ($hintVendor -eq "Standard" -and $hospProf.EffectiveVendor) {
  $hintVendor = $hospProf.EffectiveVendor
 }
 $modelName = $hospProf.ModelName

 $vendorBiosHint = switch ($hintVendor) {
  "HP" {
   if ($hospProf.GenFamily -eq "HP_G8_G9") {
    U "HP BIOS F10 \u00B7 \uBD80\uD305 \uBA54\uB274 F9 \u00B7 Advanced > Boot Options\uC5D0\uC11C USB Storage Boot \uCCB4\uD06C, Fast Boot \uCCB4\uD06C \uD574\uC81C"
   } elseif ($hospProf.GenFamily -eq "HP_PRODESK_G1_G5") {
    U "HP BIOS Esc/F10 \u00B7 \uBD80\uD305 \uBA54\uB274 F9 \u00B7 Advanced > Boot Options\uC5D0\uC11C USB Storage Boot \uB610\uB294 Removable Media Boot \uD65C\uC131\uD654"
   } else {
    U "HP BIOS F10 \u00B7 \uBD80\uD305 \uBA54\uB274 F9 \u00B7 Advanced > Boot Options\uC5D0\uC11C USB Storage Boot \uD65C\uC131\uD654, Fast Boot \uBE44\uD65C\uC131\uD654"
   }
  }
  "Dell"     { U "Dell BIOS F2 \u00B7 \uBD80\uD305 \uBA54\uB274 F12 \u00B7 Boot Configuration\uC5D0\uC11C Enable USB Boot Support \uCF1C\uAE30, Fastboot\uB294 Thorough \uAD8C\uC7A5" }
  "Samsung"  { U "\uC0BC\uC131 BIOS F2 \u00B7 \uBD80\uD305 \uBA54\uB274 F10/F12 \u00B7 Boot\uC5D0\uC11C Fast BIOS Mode \uB044\uAE30, Secure Boot Control \uB044\uAE30" }
  "Lenovo"   { U "Lenovo BIOS F1 \u00B7 \uBD80\uD305 \uBA54\uB274 F12 \u00B7 Startup\uC5D0\uC11C USB Boot \uCF1C\uAE30, Security\uC5D0\uC11C Secure Boot \uB044\uAE30" }
  "LG"       { U "LG BIOS F2 \u00B7 \uBD80\uD305 \uBA54\uB274 F10 \u00B7 Boot\uC5D0\uC11C Fast Boot \uB044\uAE30, Security\uC5D0\uC11C Secure Boot \uB044\uAE30" }
  "ASUS"     { U "ASUS BIOS F2/Del \u00B7 \uBD80\uD305 \uBA54\uB274 F8 \u00B7 Boot\uC5D0\uC11C Fast Boot \uB044\uAE30, Secure Boot\uB294 Other OS \uC120\uD0DD" }
  "ASRock"   { U "ASRock BIOS F2/Del \u00B7 \uBD80\uD305 \uBA54\uB274 F11 \u00B7 Boot\uC5D0\uC11C Fast Boot \uB044\uAE30, Security\uC5D0\uC11C Secure Boot \uB044\uAE30" }
  "Gigabyte" { U "Gigabyte BIOS Del \u00B7 \uBD80\uD305 \uBA54\uB274 F12 \u00B7 Boot\uC5D0\uC11C Fast Boot \uB044\uAE30, Secure Boot \uB044\uAE30" }
  "MSI"      { U "MSI BIOS Del \u00B7 \uBD80\uD305 \uBA54\uB274 F11 \u00B7 Settings > Boot\uC5D0\uC11C Fast Boot \uB044\uAE30, Secure Boot \uB044\uAE30" }
  "Surface"  { U "Surface UEFI \uBCFC\uB968 \uC5C5+\uC804\uC6D0 \u00B7 Boot Configuration\uC5D0\uC11C USB Storage \uCF1C\uAE30, \uD544\uC694 \uC2DC Secure Boot \uB044\uAE30" }
  default    { U "BIOS F2/Del \u00B7 USB Boot \uCF1C\uAE30, Fast Boot \uB044\uAE30, \uD544\uC694 \uC2DC Secure Boot \uB044\uAE30" }
 }

 $biosGuideShort = switch ($hintVendor) {
  "HP"       { U "HP \u00B7 BIOS F10 \u00B7 \uBD80\uD305 \uBA54\uB274 F9" }
  "Dell"     { U "Dell \u00B7 BIOS F2 \u00B7 \uBD80\uD305 \uBA54\uB274 F12" }
  "Samsung"  { U "\uC0BC\uC131 \u00B7 BIOS F2 \u00B7 \uBD80\uD305 \uBA54\uB274 F10 \uB610\uB294 F12" }
  "Lenovo"   { U "Lenovo \u00B7 BIOS F1 \u00B7 \uBD80\uD305 \uBA54\uB274 F12" }
  "LG"       { U "LG \u00B7 BIOS F2 \u00B7 \uBD80\uD305 \uBA54\uB274 F10" }
  "ASUS"     { U "ASUS \u00B7 BIOS F2/Del \u00B7 \uBD80\uD305 \uBA54\uB274 F8" }
  "ASRock"   { U "ASRock \u00B7 BIOS F2/Del \u00B7 \uBD80\uD305 \uBA54\uB274 F11" }
  "Gigabyte" { U "Gigabyte \u00B7 BIOS Del \u00B7 \uBD80\uD305 \uBA54\uB274 F12" }
  "MSI"      { U "MSI \u00B7 BIOS Del \u00B7 \uBD80\uD305 \uBA54\uB274 F11" }
  "Surface"  { U "Surface \u00B7 UEFI \uBCFC\uB968 \uC5C5+\uC804\uC6D0" }
  default    { U "BIOS F2 \uB610\uB294 Del \u00B7 \uBD80\uD305 \uBA54\uB274 \uB2E8\uCD95\uD0A4" }
 }

 $bootMenuKey = switch ($hintVendor) {
  "HP"       { "F9" }
  "Dell"     { "F12" }
  "Samsung"  { "F10/F12" }
  "Lenovo"   { "F12" }
  "LG"       { "F10" }
  "ASUS"     { "F8" }
  "ASRock"   { "F11" }
  "Gigabyte" { "F12" }
  "MSI"      { "F11" }
  "Surface"  { U "\uBCFC\uB968 \uC5C5+\uC804\uC6D0" }
  default    { "F12/F11/F9" }
 }

 $biosSetupKey = switch ($hintVendor) {
  "HP"       { if ($hospProf.GenFamily -eq "HP_PRODESK_G1_G5") { "Esc/F10" } else { "F10" } }
  "Dell"     { "F2" }
  "Samsung"  { "F2" }
  "Lenovo"   { "F1" }
  "LG"       { "F2" }
  "ASUS"     { "F2/Del" }
  "ASRock"   { "F2/Del" }
  "Gigabyte" { "Del" }
  "MSI"      { "Del" }
  "Surface"  { U "\uBCFC\uB968 \uC5C5+\uC804\uC6D0" }
  default    { "F2/Del" }
 }

 $biosSaveKey = switch ($hintVendor) {
  "Dell"    { "Apply/Exit" }
  "Surface" { "Exit" }
  default   { "F10" }
 }

 $biosShortAction = switch ($hintVendor) {
  "HP"      { U "Advanced > Boot Options\uC5D0\uC11C USB Storage Boot \uCF1C\uAE30, Fast Boot \uB044\uAE30" }
  "Dell"    { U "Boot Configuration\uC5D0\uC11C USB Boot \uCF1C\uAE30, Fastboot\uC740 Thorough \uC124\uC815" }
  "Samsung" { U "Boot\uC5D0\uC11C Fast BIOS Mode \uB044\uAE30, \uD544\uC694 \uC2DC Secure Boot Control \uB044\uAE30" }
  "Lenovo"  { U "Startup\uC5D0\uC11C USB Boot \uCF1C\uAE30, Fast Boot\u00B7Secure Boot \uB044\uAE30" }
  default   { U "USB Boot \uCF1C\uAE30, Fast Boot \uBC0F \uD544\uC694 \uC2DC Secure Boot \uB044\uAE30" }
 }

 return [PSCustomObject]@{
  Vendor = $vendor
  HintVendor = $hintVendor
  ModelName = $modelName
  AssetCode = $hospProf.AssetCode
  GenFamily = $hospProf.GenFamily
  CpuName = $cpuName
  RawVendor = $rawVendor
  BiosVersion = if ($rb["BIOSVersion"]) { [string]$rb["BIOSVersion"] } else { [string]$smbios["BIOSVersion"] }
  BiosHint = $vendorBiosHint
  BiosGuideShort = $biosGuideShort
  BootMenuKey = $bootMenuKey
  BiosSetupKey = $biosSetupKey
  BiosSaveKey = $biosSaveKey
  BiosShortAction = $biosShortAction
 }
}

function Get-NativeFirmwareMode {
 Initialize-NativeHelpers
 if ($script:NativeHelperType) {
  try {
   $firmwareType = [uint32]0
   if ($script:NativeHelperType::GetFirmwareType([ref]$firmwareType)) {
    if ($firmwareType -eq 2) { return "UEFI" }
    if ($firmwareType -eq 1) { return "Legacy" }
   }
  } catch {}
 }
 return "Unknown"
}

# Cross-verify UEFI vs Legacy boot mode AND WinRE Advanced Boot Menu availability
function Get-BootModeDiagnostics($inventory = $null) {
 $apiSignal = Get-NativeFirmwareMode
 $bcdSignal = "Unknown"
 $regSignal = "Unknown"
 $diskSignal = "Unknown"
 $hasRecoverySeq = $false
 $recoveryDisabled = $false
 $signals = New-Object System.Collections.ArrayList
 [void]$signals.Add(("GetFirmwareType = " + $apiSignal))

 $res = Invoke-NativeOem "bcdedit.exe" "/enum {current}"
 $bcdCurrentReadOk = ($res.ExitCode -eq 0)
 $bcdLines = if ($bcdCurrentReadOk) { $res.Lines }
 foreach ($line in $bcdLines) {
  $s = [string]$line
  $t = $s.Trim()
  if ($bcdSignal -eq "Unknown") {
   if ($s -match "winload\.efi") { $bcdSignal = "UEFI" }
   elseif ($s -match "winload\.exe") { $bcdSignal = "Legacy" }
  }
  if ($t -match "(?i)^recoverysequence\s+\{[0-9a-fA-F-]{36}\}") {
   $hasRecoverySeq = $true
  }
  if ($t -match ("(?i)^recoveryenabled\s+(No|" + (U "\uC544\uB2C8\uC624|\uC544\uB2C8\uC694") + ")\b")) {
   $recoveryDisabled = $true
  }
 }
 [void]$signals.Add(("bcdedit /enum {current} = " + $bcdSignal))

 $reagentEnabled = $false
 $reagentDisabled = $false
 try {
  $reXmlPath = Join-Path (Get-NativeSystemDirectory) "Recovery\ReAgent.xml"
  if (Test-Path -LiteralPath $reXmlPath) {
   $reXml = New-Object System.Xml.XmlDocument
   $reXml.XmlResolver = $null
   $reXml.Load($reXmlPath)
   $installState = $reXml.SelectSingleNode("/WindowsRE/InstallState/@state")
   $reagentDisabled = ($installState -and $installState.Value -eq "0")
   $reagentEnabled = ($installState -and $installState.Value -eq "1")
  }
 } catch {}

 $regSource = "none"
 try {
  $regVal = (Get-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Control" -Name "PEFirmwareType" -ErrorAction Stop).PEFirmwareType
  if ([int]$regVal -eq 2) { $regSignal = "UEFI"; $regSource = "PEFirmwareType=2" }
  elseif ([int]$regVal -eq 1) { $regSignal = "Legacy"; $regSource = "PEFirmwareType=1" }
 } catch {}
 if ($regSignal -eq "Unknown") {
  try {
   if (Test-Path "HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State") {
    $regSignal = "UEFI"
    $regSource = "SecureBoot\State exists"
   }
  } catch {}
 }
 [void]$signals.Add(("Registry Firmware = " + $regSignal + " (" + $regSource + ")"))

 try {
  if (-not $inventory) { $inventory = Get-DiskInventory }
  $osDisks = @(Get-DiskNumbersForPath ($env:SystemDrive + "\") $inventory)
  if ($osDisks.Count -eq 1) {
   $diskNumber = $osDisks[0]
   $null = Get-DiskPartitionsNormalized $diskNumber $inventory
   $bootDiskObj = $inventory.Disks | Where-Object { $_.Number -eq $diskNumber } | Select-Object -First 1
   if ($bootDiskObj.PartitionStyle -eq "GPT") { $diskSignal = "UEFI" }
   elseif ($bootDiskObj.PartitionStyle -eq "MBR") { $diskSignal = "Legacy" }
  }
 } catch {}
 [void]$signals.Add(("Boot Disk PartitionStyle = " + $diskSignal))

 $uefiCount = 0
 $legacyCount = 0
 foreach ($sig in @($apiSignal, $bcdSignal, $regSignal, $diskSignal)) {
  if ($sig -eq "UEFI") { $uefiCount++ }
  elseif ($sig -eq "Legacy") { $legacyCount++ }
 }

 $mode = "Unknown"
 $confidence = "Unverifiable"
 if ($uefiCount -gt 0 -and $legacyCount -gt 0) {
  $mode = if ($apiSignal -ne "Unknown") { $apiSignal } elseif ($bcdSignal -ne "Unknown") { $bcdSignal } elseif ($uefiCount -ge $legacyCount) { "UEFI" } else { "Legacy" }
  $confidence = "Conflict"
 } elseif ($uefiCount -gt 0) {
  $mode = "UEFI"
  $confidence = if ($uefiCount -ge 2) { "CrossConfirmed" } else { "SingleSource" }
 } elseif ($legacyCount -gt 0) {
  $mode = "Legacy"
  $confidence = if ($legacyCount -ge 2) { "CrossConfirmed" } else { "SingleSource" }
 }

 $isUefi = ($mode -eq "UEFI")
 $winReReady = if ($bcdCurrentReadOk) {
  $hasRecoverySeq -and (-not $recoveryDisabled) -and (-not $reagentDisabled)
 } else {
  $reagentEnabled
 }
 $canWinReBootMenu = $isUefi -and $winReReady

 return [PSCustomObject]@{
  IsUefi = $isUefi
  Mode = $mode
  Confidence = $confidence
  ApiSignal = $apiSignal
  BcdSignal = $bcdSignal
  RegSignal = $regSignal
  DiskSignal = $diskSignal
  CanBootMenu = $canWinReBootMenu
  Signals = @($signals)
 }
}

function Test-IsUefiBoot {
 return (Get-BootModeDiagnostics).IsUefi
}

function Resolve-HpBiosDiagnostics([array]$hpSettings, [array]$hpOrdered = @()) {
 $usbState = "Unknown"
 $usbDetail = ""
 $fastWarn = $false
 $fastDetail = ""
 $secWmi = "Unavailable"
 $secCompoundLocked = $false
 $thirdPartyCaDisabled = $false
 $portWarn = $false
 $portDetail = ""
 $evidence = New-Object System.Collections.ArrayList

 if ((-not $hpSettings -or $hpSettings.Count -eq 0) -and (-not $hpOrdered -or $hpOrdered.Count -eq 0)) {
  return [PSCustomObject]@{
   UsbState = "UnverifiableHP"
   UsbDetail = U "HP WMI \uC124\uC815 \uBAA9\uB85D \uBE44\uC5B4 \uC788\uC74C"
   FastBootWarn = $false
   FastBootDetail = ""
   SecureBootWmi = "Unavailable"
   ThirdPartyCaDisabled = $false
   PortWarn = $false
   PortDetail = ""
   Evidence = @($evidence)
  }
 }

 $reOnVal  = "^(?i)(Enable|Enabled|Yes|On|Checked|True|Available|Allow|Allowed)$|^(" + (U "\uD65C\uC131|\uD65C\uC131\uD654|\uC0AC\uC6A9|\uC0AC\uC6A9\uD568|\uC608|\uC120\uD0DD\uB428|\uCCB4\uD06C\uB428|\uCCB4\uD06C|\uD5C8\uC6A9") + ")$"
 $reOffVal = "^(?i)(Disable|Disabled|No|Off|Unchecked|False|Hidden|Deny|Denied|Block|Blocked)$|^(" + (U "\uBE44\uD65C\uC131|\uBE44\uD65C\uC131\uD654|\uC0AC\uC6A9\s*\uC548\s*\uD568|\uC544\uB2C8\uC624|\uC544\uB2C8\uC694|\uC120\uD0DD\s*\uC548\s*\uD568|\uCCB4\uD06C\s*\uD574\uC81C|\uCCB4\uD06C\uD574\uC81C\uB428|\uD574\uC81C\uB428|\uC228\uAE40|\uCC28\uB2E8") + ")$"

 $rePrimaryUsbName = "(?i)(USB\s*Storage\s*Boot|Removable\s*Media\s*Boot|External\s*Media\s*Boot|USB\s*Flash\s*Drive\s*Boot|USB\s*Device\s*Boot|UEFI\s*USB\s*Boot|USB\s*Flash\s*Media|Boot\s*from\s*USB|\bUSB\s*Boot\b|" + (U "USB\s*\uC800\uC7A5\uC18C\s*\uBD80\uD305|USB\s*\uC2A4\uD1A0\uB9AC\uC9C0\s*\uBD80\uD305|\uC774\uB3D9\uC2DD\s*\uBBF8\uB514\uC5B4\s*\uBD80\uD305|\uC678\uBD80\s*\uBBF8\uB514\uC5B4\s*\uBD80\uD305|USB\s*\uC7A5\uCE58\s*\uBD80\uD305|USB\s*\uBD80\uD305") + ")"
 $rePrimaryExclude = "(?i)(Legacy|" + (U "\uB808\uAC70\uC2DC") + "|Charge|" + (U "\uCDA9\uC804") + "|Wake|" + (U "\uC808\uC804") + "|Security|Provisioning|Redirection|Network|" + (U "\uB124\uD2B8\uC6CC\uD06C") + "|PXE|Optical|" + (U "\uAD11\uD559") + "|CD|DVD|Order|" + (U "\uC21C\uC11C") + ")"
 $rePortAllName    = "^(?i)(USB\s*Ports?|External\s*USB(\s*Ports?)?|" + (U "USB\s*\uD3EC\uD2B8|\uC678\uBD80\s*USB(\s*\uD3EC\uD2B8)?") + ")$"
 $rePortInfoName   = "(?i)(Legacy.*USB|USB.*Legacy|Front\s*USB|Rear\s*USB|USB\s*Port\s*\d+|" + (U "\uB808\uAC70\uC2DC.*USB|USB.*\uB808\uAC70\uC2DC|\uC804\uBA74\s*USB|\uD6C4\uBA74\s*USB") + ")"
 $reFastBootName   = "^(?i)((HP\s+)?Fast\s*Boot(\s*\(.*\))?|" + (U "\uACE0\uC18D\s*\uBD80\uD305|\uBE60\uB978\s*\uBD80\uD305") + ")$"
 $reSecSimpleName  = "^(?i)(Secure\s*Boot|" + (U "\uBCF4\uC548\s*\uBD80\uD305") + ")$"
 $reSecCompName    = "^(?i)(Configure\s+Legacy\s+Support\s+and\s+Secure\s+Boot|" + (U "\uB808\uAC70\uC2DC\s*\uC9C0\uC6D0\s*\uBC0F\s*\uBCF4\uC548\s*\uBD80\uD305\s*\uAD6C\uC131") + ")$"
 $reLegacySupName  = "^(?i)(Legacy\s*Support|" + (U "\uB808\uAC70\uC2DC\s*\uC9C0\uC6D0") + ")$"

 $primaryEnabled = New-Object System.Collections.ArrayList
 $primaryDisabled = New-Object System.Collections.ArrayList
 $seenKeys = @{}

 foreach ($item in $hpSettings) {
  $name = if ($null -ne $item.Name) { ([string]$item.Name).Trim() } else { "" }
  if (-not $name) { continue }
  $dedupKey = $name.ToLower()
  if ($seenKeys.ContainsKey($dedupKey)) { continue }

  $curVal = if ($null -ne $item.CurrentValue) { ([string](@($item.CurrentValue) -join ",")).Trim() } else { "" }
  $valStr = if ($null -ne $item.Value) { ([string](@($item.Value) -join ",")).Trim() } else { "" }
  $activeVal = ""
  if ($curVal) {
   $activeVal = if ($curVal -match "\*([^,;]+)") { $matches[1].Trim() } else { $curVal }
  } elseif ($valStr) {
   if ($valStr -match "\*([^,;]+)") {
    $activeVal = $matches[1].Trim()
   } elseif ($valStr -notmatch "[,;]") {
    $activeVal = $valStr
   }
  }
  if (-not $activeVal -or $activeVal -match "^(?i)(Not\s*Implemented|N/A)$") { continue }
  $seenKeys[$dedupKey] = $true

  if (($name -match $rePrimaryUsbName) -and ($name -notmatch $rePrimaryExclude)) {
   [void]$evidence.Add(("HP Primary USB: " + $name + " = " + $activeVal))
   if ($activeVal -match $reOffVal) {
    [void]$primaryDisabled.Add(($name + "=" + $activeVal))
   } elseif ($activeVal -match $reOnVal) {
    [void]$primaryEnabled.Add(($name + "=" + $activeVal))
   }
  } elseif ($name -match $rePortAllName) {
   [void]$evidence.Add(("HP All USB Ports: " + $name + " = " + $activeVal))
   if ($activeVal -match $reOffVal) {
    $portWarn = $true
    $portDetail = "HP WMI: " + $name + " = " + $activeVal
   }
  } elseif ($name -match $rePortInfoName) {
   [void]$evidence.Add(("HP Secondary USB/Port: " + $name + " = " + $activeVal))
  }

  if (($name -match $reFastBootName) -and ($name -notmatch "(?i)Memory|SATA")) {
   [void]$evidence.Add(("HP Fast Boot: " + $name + " = " + $activeVal))
   if ($activeVal -match $reOnVal) {
    $fastWarn = $true
    $fastDetail = "HP WMI: " + $name + " = " + $activeVal
   }
  }

  if ($name -match $reSecCompName) {
   [void]$evidence.Add(("HP Secure Boot (Compound): " + $name + " = " + $activeVal))
   if ($activeVal -match "(?i)Secure\s*Boot\s*Disable|Legacy\s*Support\s*Enable" -or $activeVal -match (U "\uBCF4\uC548\s*\uBD80\uD305\s*(\uBE44\uD65C\uC131|\uC0AC\uC6A9\s*\uC548\s*\uD568)")) {
    $secWmi = "Off"
    $secCompoundLocked = $true
   } elseif ($activeVal -match "(?i)Secure\s*Boot\s*Enable" -or $activeVal -match (U "\uBCF4\uC548\s*\uBD80\uD305\s*(\uD65C\uC131|\uC0AC\uC6A9)")) {
    $secWmi = "On"
    $secCompoundLocked = $true
   }
  } elseif ($name -match $reLegacySupName) {
   [void]$evidence.Add(("HP Legacy Support: " + $name + " = " + $activeVal))
   if ($activeVal -match $reOnVal) {
    $secWmi = "Off"
    $secCompoundLocked = $true
   }
  } elseif (-not $secCompoundLocked -and ($name -match $reSecSimpleName)) {
   [void]$evidence.Add(("HP Secure Boot: " + $name + " = " + $activeVal))
   if ($activeVal -match $reOnVal -or $activeVal -match "(?i)Secure\s*Boot\s*Enable") { $secWmi = "On" }
   elseif ($activeVal -match $reOffVal -or $activeVal -match "(?i)Secure\s*Boot\s*Disable") { $secWmi = "Off" }
  }

  if ($name -match "(?i)(Allow\s*Third\s*Party\s*UEFI\s*CA|Microsoft\s*UEFI\s*CA|Third-?Party\s*UEFI)") {
   [void]$evidence.Add(("HP UEFI CA: " + $name + " = " + $activeVal))
   if ($activeVal -match $reOffVal) { $thirdPartyCaDisabled = $true }
  }
 }

 foreach ($ol in $hpOrdered) {
  $oName = if ($null -ne $ol.Name) { ([string]$ol.Name).Trim() } else { "" }
  $oVal = if ($null -ne $ol.Value) { ([string](@($ol.Value) -join ",")).Trim() } else { "" }
  if ($oName -match "(?i)UEFI\s*Boot\s*Order|^Boot\s*Order$|" + (U "\uBD80\uD305\s*\uC21C\uC11C")) {
   [void]$evidence.Add(("HP Boot Order (" + $oName + "): " + $oVal))
  }
 }

 if ($primaryDisabled.Count -gt 0 -and $primaryEnabled.Count -gt 0) {
  $usbState = "Conflict"
  $usbDetail = "HP WMI Conflict: " + (($primaryDisabled + $primaryEnabled) -join "; ")
 } elseif ($primaryDisabled.Count -gt 0) {
  $usbState = "Disabled"
  $usbDetail = "HP WMI: " + ($primaryDisabled -join "; ")
 } elseif ($primaryEnabled.Count -gt 0) {
  $usbState = "Enabled"
  $usbDetail = "HP WMI: " + ($primaryEnabled -join "; ")
 } else {
  $usbState = "UnverifiableHP"
  $usbDetail = ((U "HP WMI \uC5F0\uACB0\uB428 / USB Boot \uD56D\uBAA9 \uBBF8\uBC1C\uACAC (") + $seenKeys.Count + (U "\uAC1C \uC124\uC815 \uC2A4\uCE94)"))
 }

 return [PSCustomObject]@{
  UsbState = $usbState
  UsbDetail = $usbDetail
  FastBootWarn = $fastWarn
  FastBootDetail = $fastDetail
  SecureBootWmi = $secWmi
  ThirdPartyCaDisabled = $thirdPartyCaDisabled
  PortWarn = $portWarn
  PortDetail = $portDetail
  Evidence = @($evidence)
 }
}

function Resolve-DellEnumValue($item) {
 $raw = ""
 if ($null -ne $item.CurrentValue) {
  $raw = (@($item.CurrentValue) -join ",").Trim()
 } elseif ($null -ne $item.AttributeValue) {
  $raw = (@($item.AttributeValue) -join ",").Trim()
 } elseif ($null -ne $item.Value) {
  $raw = (@($item.Value) -join ",").Trim()
 }
 if (-not $raw) { return "" }
 if ($item.PossibleValues -and $item.PossibleValuesDescription) {
  $pVals = @($item.PossibleValues)
  $pDesc = @($item.PossibleValuesDescription)
  for ($i = 0; $i -lt $pVals.Count -and $i -lt $pDesc.Count; $i++) {
   if (([string]$pVals[$i]).Trim() -ieq $raw) {
    return ([string]$pDesc[$i]).Trim()
   }
  }
 }
 return $raw
}

function Resolve-DellBiosDiagnostics([array]$dellSettings) {
 $usbState = "Unknown"
 $usbDetail = ""
 $fastWarn = $false
 $fastDetail = ""
 $fastMode = ""
 $secWmi = "Unavailable"
 $thirdPartyCaDisabled = $false
 $portWarn = $false
 $portDetail = ""
 $evidence = New-Object System.Collections.ArrayList

 if (-not $dellSettings -or $dellSettings.Count -eq 0) {
  return [PSCustomObject]@{
   UsbState = "UnverifiableDell"
   UsbDetail = U "Dell WMI \uC124\uC815 \uBAA9\uB85D \uBE44\uC5B4 \uC788\uC74C"
   FastBootWarn = $false
   FastBootDetail = ""
   FastBootMode = ""
   SecureBootWmi = "Unavailable"
   ThirdPartyCaDisabled = $false
   PortWarn = $false
   PortDetail = ""
   Evidence = @($evidence)
  }
 }

 $primaryEnabled = New-Object System.Collections.ArrayList
 $primaryDisabled = New-Object System.Collections.ArrayList
 $seenAttrs = @{}

 foreach ($item in $dellSettings) {
  $name = if ($null -ne $item.AttributeName) { ([string]$item.AttributeName).Trim() } elseif ($null -ne $item.Name) { ([string]$item.Name).Trim() } else { "" }
  if (-not $name) { continue }
  $aKey = $name.ToLower()
  if ($seenAttrs.ContainsKey($aKey)) { continue }
  $val = Resolve-DellEnumValue $item
  if (-not $val) { continue }
  $seenAttrs[$aKey] = $true

  if (($name -match "(?i)^(EnableUsbBootSupport|UsbBootSupport|UsbBoot|BootUsb|ExternalUsbBoot|EnableExternalUsbBoot|ExtUsbBoot|UsbStorageBoot|UsbPortsBoot)$") -and
      ($name -notmatch "(?i)Wake|PowerShare|Legacy")) {
   [void]$evidence.Add(("Dell Primary USB: " + $name + " = " + $val))
   if ($val -match "(?i)^(Disable|Disabled|Off|None|No|False|DisableUsbBoot)$|Disable") {
    [void]$primaryDisabled.Add(($name + "=" + $val))
   } elseif ($val -match "(?i)^(Enable|Enabled|On|All|AllEnable|Yes|True|EnableUsbBoot)$|Enable") {
    [void]$primaryEnabled.Add(($name + "=" + $val))
   }
  } elseif ($name -match "(?i)^(UsbPortsExternal|ExternalUsbPorts|ExternalUsb|UsbPorts)$") {
   [void]$evidence.Add(("Dell USB Port: " + $name + " = " + $val))
   if ($val -match "(?i)^(Disable|Disabled|Off|None|AllDisable|DisableAllPorts)$") {
    $portWarn = $true
    $portDetail = "Dell WMI: " + $name + " = " + $val
   }
  }

  if ($name -match "(?i)^Fastboot$") {
   [void]$evidence.Add(("Dell Fastboot: " + $name + " = " + $val))
   $fastMode = $val
   if ($val -match "(?i)Minimal") {
    $fastWarn = $true
    $fastDetail = "Dell WMI: Fastboot = " + $val
   }
  }

  if ($name -match "(?i)^(SecureBoot|SecBoot|SecureBootEnable)$") {
   [void]$evidence.Add(("Dell SecureBoot: " + $name + " = " + $val))
   if ($val -match "(?i)Enable|On|True|DeployedMode") { $secWmi = "On" }
   elseif ($val -match "(?i)Disable|Off|False|AuditMode") { $secWmi = "Off" }
  }

  if ($name -match "(?i)^(EnableMicrosoftUefiCa|MicrosoftUefiCa)$") {
   [void]$evidence.Add(("Dell MicrosoftUefiCA: " + $name + " = " + $val))
   if ($val -match "(?i)^(Disable|Disabled|Off|No|False)$") { $thirdPartyCaDisabled = $true }
  }
 }

 if ($primaryDisabled.Count -gt 0 -and $primaryEnabled.Count -gt 0) {
  $usbState = "Conflict"
  $usbDetail = "Dell WMI Conflict: " + (($primaryDisabled + $primaryEnabled) -join "; ")
 } elseif ($primaryDisabled.Count -gt 0) {
  $usbState = "Disabled"
  $usbDetail = "Dell WMI: " + ($primaryDisabled -join "; ")
 } elseif ($primaryEnabled.Count -gt 0) {
  $usbState = "Enabled"
  $usbDetail = "Dell WMI: " + ($primaryEnabled -join "; ")
 } else {
  $usbState = "UnverifiableDell"
  $usbDetail = ((U "Dell WMI \uC5F0\uACB0\uB428 / USB Boot \uD56D\uBAA9 \uBBF8\uBC1C\uACAC (") + $seenAttrs.Count + (U "\uAC1C \uC124\uC815 \uC2A4\uCE94)"))
 }

 return [PSCustomObject]@{
  UsbState = $usbState
  UsbDetail = $usbDetail
  FastBootWarn = $fastWarn
  FastBootDetail = $fastDetail
  FastBootMode = $fastMode
  SecureBootWmi = $secWmi
  ThirdPartyCaDisabled = $thirdPartyCaDisabled
  PortWarn = $portWarn
  PortDetail = $portDetail
  Evidence = @($evidence)
 }
}

function Resolve-LenovoBiosDiagnostics([array]$lenovoSettings) {
 $usbState = "Unknown"
 $usbDetail = ""
 $fastWarn = $false
 $fastDetail = ""
 $secWmi = "Unavailable"
 $evidence = New-Object System.Collections.ArrayList
 $primaryEnabled = New-Object System.Collections.ArrayList
 $primaryDisabled = New-Object System.Collections.ArrayList

 foreach ($item in $lenovoSettings) {
  $cs = if ($null -ne $item.CurrentSetting) { ([string]$item.CurrentSetting).Trim() } else { "" }
  if (-not $cs -or $cs -notmatch "^([^,]+),([^,;]+)") { continue }
  $name = $matches[1].Trim()
  $val = $matches[2].Trim()
  if (-not $name -or -not $val) { continue }
  if ($name -match "(?i)^(USB\s*Boot|USB\s*Boot\s*Support|Boot\s*from\s*USB)$") {
   [void]$evidence.Add(("Lenovo USB: " + $name + " = " + $val))
   if ($val -match "(?i)^(Disable|Disabled|Off|No)$") { [void]$primaryDisabled.Add(($name + "=" + $val)) }
   elseif ($val -match "(?i)^(Enable|Enabled|On|Yes)$") { [void]$primaryEnabled.Add(($name + "=" + $val)) }
  } elseif ($name -match "(?i)^(Quick\s*Boot|Fast\s*Boot)$") {
   [void]$evidence.Add(("Lenovo FastBoot: " + $name + " = " + $val))
   if ($val -match "(?i)^(Enable|Enabled|On|Yes)$") { $fastWarn = $true; $fastDetail = "Lenovo WMI: " + $name + " = " + $val }
  } elseif ($name -match "(?i)^Secure\s*Boot$") {
   [void]$evidence.Add(("Lenovo SecureBoot: " + $name + " = " + $val))
   if ($val -match "(?i)^(Enable|Enabled|On|Yes)$") { $secWmi = "On" }
   elseif ($val -match "(?i)^(Disable|Disabled|Off|No)$") { $secWmi = "Off" }
  }
 }
 if ($primaryDisabled.Count -gt 0) { $usbState = "Disabled"; $usbDetail = "Lenovo WMI: " + ($primaryDisabled -join "; ") }
 elseif ($primaryEnabled.Count -gt 0) { $usbState = "Enabled"; $usbDetail = "Lenovo WMI: " + ($primaryEnabled -join "; ") }
 return [PSCustomObject]@{
  UsbState = $usbState; UsbDetail = $usbDetail; FastBootWarn = $fastWarn; FastBootDetail = $fastDetail; SecureBootWmi = $secWmi; Evidence = @($evidence)
 }
}

function Resolve-SecureBootCrossCheck([string]$apiSignal, [string]$regSignal, [bool]$isLegacyMode = $false) {
 $signals = New-Object System.Collections.ArrayList
 [void]$signals.Add(("Confirm-SecureBootUEFI = " + $apiSignal))
 [void]$signals.Add(("Registry UEFISecureBootEnabled = " + $regSignal))

 $onCount = 0
 $offCount = 0
 foreach ($s in @($apiSignal, $regSignal)) {
  if ($s -eq "On") { $onCount++ }
  elseif ($s -eq "Off") { $offCount++ }
 }

 $state = "Unknown"
 $confidence = "Unverifiable"
 if ($isLegacyMode -and $apiSignal -ne "On") {
  $state = "Off"
  $confidence = "LegacyNotSupported"
 } elseif ($onCount -gt 0 -and $offCount -gt 0) {
  $state = "Conflict"
  $confidence = "Conflict"
 } elseif ($onCount -gt 0) {
  $state = "On"
  $confidence = if ($onCount -ge 2) { "CrossConfirmed" } else { "SingleSource" }
 } elseif ($offCount -gt 0) {
  $state = "Off"
  $confidence = if ($offCount -ge 2) { "CrossConfirmed" } else { "SingleSource" }
 }

 return [PSCustomObject]@{
  State = $state
  IsOnOrRisk = ($state -eq "On" -or $state -eq "Conflict")
  Confidence = $confidence
  Signals = @($signals)
 }
}

function Resolve-BiosCrossCheckVerdict(
 [string]$vendor,
 [string]$wmiState,
 [string]$wmiDetail,
 [bool]$portWarn,
 [string]$portDetail,
 [bool]$nvramHasStrictUsb,
 [int]$physicalUsbCount,
 [int]$matchedNvramCount
) {
 $finalState = $wmiState
 $confidence = "Unverifiable"
 $summary = $wmiDetail
 $hasConflict = $false

 if ($wmiState -eq "Conflict") {
  $finalState = "Conflict"
  $confidence = "Conflict"
  $hasConflict = $true
 } elseif ($wmiState -eq "Enabled") {
  if ($portWarn -and $physicalUsbCount -eq 0 -and (-not $nvramHasStrictUsb) -and $matchedNvramCount -le 0) {
   $finalState = "PortBlocked"
   $confidence = "CrossChecked"
   $summary = $wmiDetail + " | " + $portDetail
  } elseif ($matchedNvramCount -gt 0 -or $nvramHasStrictUsb) {
   $finalState = "Enabled"
   $confidence = "CrossConfirmed"
  } else {
   $finalState = "Enabled"
   $confidence = "WmiOnly"
  }
 } elseif ($wmiState -eq "Disabled") {
  if ($matchedNvramCount -gt 0 -or ($physicalUsbCount -gt 0 -and $nvramHasStrictUsb)) {
   $finalState = "Conflict"
   $confidence = "Conflict"
   $hasConflict = $true
   $summary = $wmiDetail + (U " / \uB2E8, UEFI NVRAM\uC5D0\uC11C USB \uBD80\uD305 \uD56D\uBAA9\uC774 \uC2E4\uC81C \uAC10\uC9C0\uB428")
  } else {
   $finalState = "Disabled"
   $confidence = if ($physicalUsbCount -gt 0) { "CrossConfirmed" } else { "WmiOnly" }
  }
 } else {
  if ($vendor -eq "Samsung") {
   $finalState = if ($physicalUsbCount -gt 0 -and -not ($matchedNvramCount -gt 0 -or $nvramHasStrictUsb)) { "SuspectedDisabled" } else { "UnverifiableAMI" }
   $confidence = if ($matchedNvramCount -gt 0 -or $nvramHasStrictUsb) { "NvramObserved" } else { "Unverifiable" }
   $summary = U "Samsung/AMI BIOS WMI \uBBF8\uC9C0\uC6D0"
  } elseif ($wmiState -in @("UnverifiableHP","UnverifiableDell")) {
   $finalState = if ($physicalUsbCount -gt 0 -and -not ($matchedNvramCount -gt 0 -or $nvramHasStrictUsb)) { "SuspectedDisabled" } else { $wmiState }
   $confidence = if ($matchedNvramCount -gt 0 -or $nvramHasStrictUsb) { "NvramObserved" } else { "Unverifiable" }
  } else {
   $finalState = if ($matchedNvramCount -gt 0 -or $nvramHasStrictUsb) { "UnverifiableNVRAM" } elseif ($physicalUsbCount -gt 0) { "SuspectedDisabled" } else { "UnverifiableAMI" }
   $confidence = if ($matchedNvramCount -gt 0 -or $nvramHasStrictUsb) { "NvramObserved" } else { "Unverifiable" }
   $summary = U "WMI \uBBF8\uC9C0\uC6D0"
  }
 }

 return [PSCustomObject]@{
  UsbBootState = $finalState
  UsbBootConfidence = $confidence
  UsbBootDetail = $summary
  HasSignalConflict = $hasConflict
  IsConfirmedBlocked = ($finalState -in @("Disabled","PortBlocked"))
 }
}

function Get-BiosDiagnostics($sysInfo, [array]$usbDisks, [array]$bcdEntries, [int]$matchedNvramCount = -1, [bool]$firmwareEnumOk = $true, $inventory = $null) {
 if ($null -eq $usbDisks) { $usbDisks = @() }
 $vendor = $sysInfo.Vendor
 $koBootMgr = U "Windows \uBD80\uD305 \uAD00\uB9AC\uC790"
 $unknownDevRe = "^(?i)(unknown|" + (U "\uC54C\s*\uC218\s*\uC5C6\uC74C") + ")(\s|$)"
 $excludeDescPattern = "(?i)(Windows Boot Manager|" + [regex]::Escape($koBootMgr) + "|Hard Drive \(SATA|Hard Drive \(NVMe|PXE|IPV4|IPV6|IP4|IP6|HTTPs?\s*Boot|Network|Onboard NIC|Ethernet|GbE\s+Family|FE\s+Family|\bLAN\b|Wi-?Fi|Bluetooth|Built-in\s+EFI\s+Shell|SupportAssist|Sure\s*Recover|BIOS\s*Connect|Firmware\s*Update)"

 $connectedUsbHints = New-Object System.Collections.ArrayList
 foreach ($ud in $usbDisks) {
  if ($ud -and $ud.FriendlyName) {
   $cn = (([string]$ud.FriendlyName) -replace "(?i)\s+(SCSI|USB|SATA|NVMe|ATA)?\s*Disk\s+Device$", "").Trim()
   if ($cn.Length -ge 3) { [void]$connectedUsbHints.Add([regex]::Escape($cn)) }
  }
 }
 $usbHintRe = if ($connectedUsbHints.Count -gt 0) { ($connectedUsbHints | Select-Object -Unique) -join "|" } else { "" }

 $nvramUsbEntries = @(
  $bcdEntries | Where-Object {
   $desc = [string]$_.Description
   $dev = ([string]$_.Device).Trim()
   $pth = ([string]$_.Path).Trim()
   $isBarePlaceholder = ((-not $dev) -and (-not $pth)) -or ($desc -match "(?i)USB\s*Floppy|Floppy/CD")
   $matchesConnUsb = ($usbHintRe -and ($desc -match $usbHintRe))
   $isInternalBusOnly = (-not $matchesConnUsb) -and ($desc -match "(?i)\b(SATA\d*|NVMe\d*)\b") -and ($desc -notmatch "(?i)\bUSB\b|External|Removable")
   $_.Identifier -ne "{fwbootmgr}" -and $_.Identifier -ne "{bootmgr}" -and
   ($desc -ne $script:FirmwareEntryLabel) -and
   ($desc -ne "SID Aux Tool - WinPE USB") -and
   (-not $isBarePlaceholder) -and
   (-not ($dev -and ($dev -match $unknownDevRe))) -and
   ($desc -notmatch $excludeDescPattern) -and
   (-not $isInternalBusOnly) -and
   ($matchesConnUsb -or ($desc -match "(?i)\bUSB\b|Removable|External|Flash|SanDisk|Ventoy|Phoenix|RTL9210|RTL9220|JMicron|ASMedia|HSEN|FireCuda|ADATA|Kingston|JetFlash|PMAP|UDisk|VendorCo|ProductCode"))
  }
 )
 $nvramHasStrictUsbEntry = ($nvramUsbEntries.Count -gt 0 -or $matchedNvramCount -gt 0)
 $effectiveMatchCount = if ($matchedNvramCount -ge 0) { $matchedNvramCount } else { $nvramUsbEntries.Count }

 $bootModeDiag = Get-BootModeDiagnostics $inventory
 $evidence = New-Object System.Collections.ArrayList
 foreach ($bs in $bootModeDiag.Signals) { [void]$evidence.Add(("BootMode: " + $bs)) }

 $wmiState = "Unknown"
 $wmiDetail = ""
 $fastBootWarn = $false
 $fastBootDetail = ""
 $thirdPartyCaDisabled = $false
 $portWarn = $false
 $portDetail = ""

 if ($vendor -eq "HP") {
  $hpRaw = @()
  $hpOrdered = @()
  foreach ($hpCls in @("HP_BIOSEnumeration", "HPBIOS_BIOSEnumeration", "HP_BIOSSetting")) {
   try {
    $resCls = @(Get-CimInstance -Namespace "root\HP\InstrumentedBIOS" -ClassName $hpCls -ErrorAction Stop)
    if ($resCls.Count -gt 0) { $hpRaw += $resCls }
   } catch {}
  }
  try {
   $hpOrdered = @(Get-CimInstance -Namespace "root\HP\InstrumentedBIOS" -ClassName "HP_BIOSOrderedList" -ErrorAction Stop)
  } catch {}

  if ($hpRaw.Count -gt 0 -or $hpOrdered.Count -gt 0) {
   $hpRes = Resolve-HpBiosDiagnostics $hpRaw $hpOrdered
   $wmiState = $hpRes.UsbState
   $wmiDetail = $hpRes.UsbDetail
   $fastBootWarn = $hpRes.FastBootWarn
   $fastBootDetail = $hpRes.FastBootDetail
   $thirdPartyCaDisabled = [bool]$hpRes.ThirdPartyCaDisabled
   $portWarn = $hpRes.PortWarn
   $portDetail = $hpRes.PortDetail
   foreach ($ev in $hpRes.Evidence) { [void]$evidence.Add($ev) }
  } else {
   $wmiState = "UnverifiableHP"
   $wmiDetail = U "HP WMI \uC870\uD68C \uC2E4\uD328"
  }
 } elseif ($vendor -eq "Dell") {
  $dellRaw = @()
  try { $dellRaw += @(Get-CimInstance -Namespace "root\dcim\sysman" -ClassName "DCIM_BIOSEnumeration" -ErrorAction Stop) } catch {}
  try { $dellRaw += @(Get-CimInstance -Namespace "root\dcim\sysman\biosattributes" -ClassName "EnumerationAttribute" -ErrorAction Stop) } catch {}
  try { $dellRaw += @(Get-CimInstance -Namespace "root\dcim\sysman\biosattributes" -ClassName "BooleanAttribute" -ErrorAction Stop) } catch {}

  if ($dellRaw.Count -gt 0) {
   $dellRes = Resolve-DellBiosDiagnostics $dellRaw
   $wmiState = $dellRes.UsbState
   $wmiDetail = $dellRes.UsbDetail
   $fastBootWarn = $dellRes.FastBootWarn
   $fastBootDetail = $dellRes.FastBootDetail
   if (-not $fastBootWarn -and $dellRes.FastBootMode -match "(?i)^Auto$" -and $usbDisks.Count -gt 0 -and $effectiveMatchCount -eq 0) {
    $fastBootWarn = $true
    $fastBootDetail = "Dell WMI: Fastboot = Auto"
   }
   $thirdPartyCaDisabled = [bool]$dellRes.ThirdPartyCaDisabled
   $portWarn = $dellRes.PortWarn
   $portDetail = $dellRes.PortDetail
   foreach ($ev in $dellRes.Evidence) { [void]$evidence.Add($ev) }
  } else {
   $wmiState = "UnverifiableDell"
   $wmiDetail = U "Dell WMI \uBBF8\uC9C0\uC6D0"
  }
 } elseif ($sysInfo.HintVendor -eq "Lenovo") {
  $lenRaw = @()
  try { $lenRaw = @(Get-CimInstance -Namespace "root\WMI" -ClassName "Lenovo_BiosSetting" -ErrorAction Stop) } catch {}
  if ($lenRaw.Count -gt 0) {
   $lenRes = Resolve-LenovoBiosDiagnostics $lenRaw
   if ($lenRes.UsbState -ne "Unknown") { $wmiState = $lenRes.UsbState; $wmiDetail = $lenRes.UsbDetail }
   $fastBootWarn = $lenRes.FastBootWarn; $fastBootDetail = $lenRes.FastBootDetail
   foreach ($ev in $lenRes.Evidence) { [void]$evidence.Add($ev) }
  }
 }

 $secApi = "Unavailable"
 try {
  $sbVal = Confirm-SecureBootUEFI -ErrorAction Stop
  if ($sbVal -is [bool]) { $secApi = if ($sbVal) { "On" } else { "Off" } }
 } catch {
  $secApi = "Unavailable"
 }
 $secReg = "Unavailable"
 try {
  $regSb = (Get-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State" -Name "UEFISecureBootEnabled" -ErrorAction Stop).UEFISecureBootEnabled
  if ($null -ne $regSb -and $regSb -eq 1) { $secReg = "On" }
  elseif ($null -ne $regSb -and $regSb -eq 0) { $secReg = "Off" }
 } catch {}

 $isLegMode = ($bootModeDiag.Mode -eq "Legacy")
 $secDiag = Resolve-SecureBootCrossCheck $secApi $secReg $isLegMode
 foreach ($ss in $secDiag.Signals) { [void]$evidence.Add(("SecureBoot: " + $ss)) }

 $verdict = Resolve-BiosCrossCheckVerdict `
  $vendor $wmiState $wmiDetail $portWarn $portDetail `
  $nvramHasStrictUsbEntry $usbDisks.Count $effectiveMatchCount
 if ((-not $firmwareEnumOk) -and $verdict.UsbBootState -eq "SuspectedDisabled") {
  $verdict.UsbBootState = "UnverifiableAccess"
  $verdict.UsbBootConfidence = "Unverifiable"
 }

 return [PSCustomObject]@{
  BootMode = $bootModeDiag
  FirmwareEnumOk = $firmwareEnumOk
  SecureBoot = $secDiag.IsOnOrRisk
  SecureBootState = $secDiag.State
  SecureBootConfidence = $secDiag.Confidence
  ThirdPartyUefiCaDisabled = $thirdPartyCaDisabled
  UsbBootState = $verdict.UsbBootState
  UsbBootConfidence = $verdict.UsbBootConfidence
  UsbBootDetail = $verdict.UsbBootDetail
  HasSignalConflict = ($verdict.HasSignalConflict -or $secDiag.State -eq "Conflict" -or $bootModeDiag.Confidence -eq "Conflict")
  IsConfirmedBlocked = $verdict.IsConfirmedBlocked
  FastBootWarn = $fastBootWarn
  FastBootDetail = $fastBootDetail
  PortWarn = $portWarn
  PortDetail = $portDetail
  CanBootMenu = ($bootModeDiag.CanBootMenu -and (-not $verdict.IsConfirmedBlocked))
  BiosHint = $sysInfo.BiosHint
  BiosGuideShort = $sysInfo.BiosGuideShort
  Evidence = @($evidence)
 }
}
