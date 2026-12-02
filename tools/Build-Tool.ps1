# ==============================================================================
# Build & Verification Script for OneClick_USB_Boot.bat
# Combines modules/ into a single 100% pure-ASCII CRLF hybrid .bat deliverable
# and runs strict static/syntax/safety checks.
# ==============================================================================
[CmdletBinding()]
param(
    [string]$OutputName = "OneClick_USB_Boot.bat",
    [switch]$VerifyOnly,
    [ValidateSet("", "Major", "Minor", "Patch")]
    [string]$Bump = ""
)

$ErrorActionPreference = "Stop"
$repoRoot = Split-Path -Parent $PSScriptRoot
$modulesDir = Join-Path $repoRoot "modules"
$versionFile = Join-Path $repoRoot "VERSION"
$outputPath = Join-Path $repoRoot $OutputName

if (-not (Test-Path -LiteralPath $versionFile)) {
    throw "Missing VERSION file at $versionFile"
}
$toolVersion = ([System.IO.File]::ReadAllText($versionFile)).Trim()
if ($toolVersion -notmatch '^(\d+)\.(\d+)\.(\d+)$') {
    throw "Invalid SemVer in VERSION file: '$toolVersion' (expected MAJOR.MINOR.PATCH)"
}
if ($Bump -and -not $VerifyOnly) {
    $maj = [int]$matches[1]; $min = [int]$matches[2]; $pat = [int]$matches[3]
    switch ($Bump) {
        "Major" { $maj++; $min = 0; $pat = 0 }
        "Minor" { $min++; $pat = 0 }
        "Patch" { $pat++ }
    }
    $toolVersion = "$maj.$min.$pat"
    $asciiEncTmp = New-Object System.Text.ASCIIEncoding
    [System.IO.File]::WriteAllText($versionFile, ($toolVersion + "`r`n"), $asciiEncTmp)
    Write-Host "[VERSION] Bumped VERSION ($Bump) -> v$toolVersion" -ForegroundColor Yellow
}

$buildDate = (Get-Date).ToString("yyyy-MM-dd")
$buildCommit = "local"
$gitExe = Join-Path $env:ProgramFiles "Git\cmd\git.exe"
if (-not (Test-Path -LiteralPath $gitExe)) {
    $gCmd = Get-Command git -ErrorAction SilentlyContinue
    if ($gCmd) { $gitExe = $gCmd.Source } else { $gitExe = "" }
}
if ($gitExe) {
    try {
        $sha = (& $gitExe -C $repoRoot rev-parse --short HEAD 2>$null)
        if ($sha -and $sha.Trim() -match '^[0-9a-fA-F]{6,12}$') { $buildCommit = $sha.Trim() }
    } catch {}
}

$engineModules = @(
    "01_Engine_Helpers.ps1",
    "02_Disk_And_Usb_Classifier.ps1",
    "03_Vendor_Bios_Diagnostics.ps1",
    "04_Usb_Boot_Engine.ps1"
)
$moduleOrder = @("01_Bootstrap_And_Helpers.bat") + $engineModules + @("05_Cli_Entry.ps1")
$publicFunctions = @(
    "Get-DiskInventory",
    "Get-ClassifiedDisks",
    "Get-DiskPartitionsNormalized",
    "Invoke-WithEspMount",
    "Test-SiblingPartitionsForWinPE",
    "Get-SystemInfo",
    "Get-BootModeDiagnostics",
    "Test-IsUefiBoot",
    "Get-BiosDiagnostics",
    "Get-PhysicalUsbInfo",
    "Find-MatchedUsbNvramEntries",
    "Select-PreferredNativeNvramEntry",
    "Invoke-DirectUsbEfiBootSetup",
    "Invoke-UefiVariableUsbBootSetup",
    "Invoke-OneClickDirectUsbBoot",
    "Resolve-UsbBootDecision",
    "Get-UsbBootFullSnapshot"
)

function Test-PureAsciiBytes {
    param([byte[]]$Bytes, [string]$Label)
    $violations = @()
    $line = 1
    $col = 1
    for ($i = 0; $i -lt $Bytes.Length; $i++) {
        $b = $Bytes[$i]
        if ($b -gt 127) {
            $violations += "${Label}: line $line col $col has non-ASCII byte 0x$($b.ToString('X2'))"
            if ($violations.Count -ge 10) { break }
        }
        if ($b -eq 10) {
            $line++
            $col = 1
        } else {
            $col++
        }
    }
    return $violations
}

function Test-StrictCrlf {
    param([byte[]]$Bytes, [string]$Label)
    $violations = @()
    $line = 1
    for ($i = 0; $i -lt $Bytes.Length; $i++) {
        $b = $Bytes[$i]
        if ($b -eq 10) {
            if ($i -eq 0 -or $Bytes[$i - 1] -ne 13) {
                $violations += "${Label}: bare LF at line $line (offset $i)"
                if ($violations.Count -ge 10) { break }
            }
            $line++
        } elseif ($b -eq 13) {
            if (($i + 1) -ge $Bytes.Length -or $Bytes[$i + 1] -ne 10) {
                $violations += "${Label}: bare CR at line $line (offset $i)"
                if ($violations.Count -ge 10) { break }
            }
        }
    }
    return $violations
}

function Normalize-ToCrlf {
    param([string]$Text)
    $norm = $Text -replace "`r`n", "`n"
    $norm = $norm -replace "`r", "`n"
    $norm = $norm.TrimEnd("`n")
    return ($norm -replace "`n", "`r`n")
}

$allErrors = @()

if (-not $VerifyOnly) {
    $chunks = @()
    foreach ($modName in $moduleOrder) {
        $modPath = Join-Path $modulesDir $modName
        if (-not (Test-Path $modPath)) {
            throw "Missing required module: $modPath"
        }
        $rawBytes = [System.IO.File]::ReadAllBytes($modPath)
        if ($rawBytes.Length -ge 3 -and $rawBytes[0] -eq 0xEF -and $rawBytes[1] -eq 0xBB -and $rawBytes[2] -eq 0xBF) {
            $allErrors += "${modName}: UTF-8 BOM detected (must be pure ASCII without BOM)"
        }
        $allErrors += Test-PureAsciiBytes -Bytes $rawBytes -Label $modName
        $allErrors += Test-StrictCrlf -Bytes $rawBytes -Label $modName

        $rawText = [System.Text.Encoding]::ASCII.GetString($rawBytes)
        $chunks += (Normalize-ToCrlf -Text $rawText)
    }

    $finalText = ($chunks -join "`r`n") + "`r`n"
    $finalText = $finalText.Replace("__TOOL_VERSION__", $toolVersion)
    $finalText = $finalText.Replace("__BUILD_DATE__", $buildDate)
    $finalText = $finalText.Replace("__BUILD_COMMIT__", $buildCommit)
    $asciiEnc = New-Object System.Text.ASCIIEncoding
    [System.IO.File]::WriteAllText($outputPath, $finalText, $asciiEnc)
    Write-Host "[BUILD] Generated $outputPath v$toolVersion ($buildDate / $buildCommit, $($finalText.Length) chars)" -ForegroundColor Cyan
}

if (-not (Test-Path $outputPath)) {
    throw "Target file not found: $outputPath"
}

# 1. Byte-level pure ASCII & no BOM check
$outBytes = [System.IO.File]::ReadAllBytes($outputPath)
if ($outBytes.Length -ge 3 -and $outBytes[0] -eq 0xEF -and $outBytes[1] -eq 0xBB -and $outBytes[2] -eq 0xBF) {
    $allErrors += "${OutputName}: UTF-8 BOM detected"
}
$allErrors += Test-PureAsciiBytes -Bytes $outBytes -Label $OutputName

# 2. Strict CRLF line ending check
$allErrors += Test-StrictCrlf -Bytes $outBytes -Label $OutputName

# 3. Polyglot Batch Wrapper integrity check
$outText = [System.Text.Encoding]::ASCII.GetString($outBytes)
if (-not $outText.StartsWith("<# :`r`n@echo off`r`n")) {
    $allErrors += "${OutputName}: Missing polyglot header '<# :`r`n@echo off'"
}
if ($outText -notmatch 'set "SELF_PATH=%~f0"') {
    $allErrors += "${OutputName}: Missing SELF_PATH=%~f0 wrapper line"
}
if ($outText -notmatch 'cd /d "%SystemRoot%\\System32"') {
    $allErrors += "${OutputName}: Missing System32 working directory lock"
}
if ($outText -notmatch 'net session >nul 2>&1') {
    $allErrors += "${OutputName}: Missing UAC admin check"
}
if ($outText -notmatch '(?m)^#>\r?$') {
    $allErrors += "${OutputName}: Missing closing '#>' comment marker for batch header"
}

# 4. PowerShell AST Syntax Check
$tokens = $null
$parseErrors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseInput($outText, [ref]$tokens, [ref]$parseErrors)
if ($parseErrors -and $parseErrors.Count -gt 0) {
    foreach ($pe in $parseErrors) {
        $allErrors += "${OutputName} PS syntax error at line $($pe.Extent.StartLineNumber) col $($pe.Extent.StartColumnNumber): $($pe.Message)"
    }
}

# 5. Unicode escape check inside U "..." string literals
$uLiterals = [regex]::Matches($outText, '\bU\s+"([^"]+)"')
foreach ($um in $uLiterals) {
    $inner = $um.Groups[1].Value
    if ($inner -match '\\u(?![0-9a-fA-F]{4})') {
        $lineNum = ($outText.Substring(0, $um.Index) -split "`r`n").Count
        $allErrors += "${OutputName}: Malformed \u escape inside U(...) at line $lineNum"
    }
}

# 6. Destructive command safety checks
if ($outText -match '(?i)\bdelete\s+partition\b') {
    $allErrors += "${OutputName}: Forbidden destructive command 'delete partition' detected!"
}
if ($outText -match '(?i)\bformat\s+(fs=|quick|[a-z]:)') {
    $allErrors += "${OutputName}: Forbidden destructive command 'format' detected!"
}

# 7. Version injection & parity check against root VERSION file
if ($outText -match '__TOOL_VERSION__|__BUILD_DATE__|__BUILD_COMMIT__') {
    $allErrors += "${OutputName}: Unreplaced version/build placeholder detected!"
}
if ($outText -notmatch ('\$script:ToolVersion\s*=\s*"' + [regex]::Escape($toolVersion) + '"')) {
    $allErrors += "${OutputName}: Built ToolVersion does not match VERSION file (expected v$toolVersion). Re-run Build-Tool.ps1."
}

$apiVersion = [regex]::Match($outText, '(?m)^\$script:OneClickUsbEngineApiVersion = "([0-9]+\.[0-9]+)"').Groups[1].Value
if (-not $apiVersion) { $allErrors += "Missing engine API version" }
$functionNames = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $false) | ForEach-Object { $_.Name })
foreach ($functionName in $publicFunctions) {
    if ($functionName -notin $functionNames) { $allErrors += "Missing engine function: $functionName" }
}
if ($allErrors.Count -eq 0 -and -not $VerifyOnly) {
    $manifest = [ordered]@{
        engineVersion = $toolVersion
        apiVersion = $apiVersion
        modules = @($engineModules | ForEach-Object { "modules/$_" })
        publicFunctions = $publicFunctions
    }
    $manifestText = ConvertTo-Json -InputObject $manifest -Depth 3
    [IO.File]::WriteAllText((Join-Path $repoRoot "engine-manifest.json"), ((Normalize-ToCrlf $manifestText) + [Environment]::NewLine), [Text.Encoding]::ASCII)
}

$lineCount = ($outText -split "`r`n").Count
if ($allErrors.Count -gt 0) {
    Write-Host "`n[VERIFY FAILED] $($allErrors.Count) error(s) found:" -ForegroundColor Red
    foreach ($e in $allErrors) {
        Write-Host "  - $e" -ForegroundColor Red
    }
    exit 1
} else {
    Write-Host "[VERIFY OK] ${OutputName} v${toolVersion}: $($outBytes.Length) bytes, $lineCount lines | Pure ASCII | Strict CRLF | PS AST OK | Version Parity OK | Safety Rules OK" -ForegroundColor Green
    exit 0
}
