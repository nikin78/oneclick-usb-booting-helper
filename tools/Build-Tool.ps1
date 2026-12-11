[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$version = (Get-Content -LiteralPath (Join-Path $repoRoot 'VERSION') -Raw).Trim()
if ($version -notmatch '^\d+\.\d+\.\d+$') {
    throw "Invalid VERSION: $version"
}

$manifest = Get-Content -LiteralPath (Join-Path $repoRoot 'engine-manifest.json') -Raw | ConvertFrom-Json
$appProject = Join-Path $repoRoot $manifest.appProject
$coreProject = Join-Path $repoRoot $manifest.coreProject
[xml]$appXml = Get-Content -LiteralPath $appProject -Raw
[xml]$coreXml = Get-Content -LiteralPath $coreProject -Raw
if ($manifest.engineVersion -cne $version -or $appXml.Project.PropertyGroup[0].Version -cne $version -or
    $manifest.targetFramework -cne 'net48' -or $appXml.Project.PropertyGroup[0].TargetFramework -cne $manifest.targetFramework -or
    $coreXml.Project.PropertyGroup[0].TargetFramework -cne $manifest.targetFramework -or
    $manifest.apiVersion -cne ($version -replace '\.\d+$', '')) {
    throw 'VERSION, project properties and engine-manifest.json disagree.'
}

$coreDirectory = Join-Path $repoRoot $manifest.coreRoot
if ((Split-Path -Parent $coreProject) -ne $coreDirectory) {
    throw 'coreRoot does not contain the Core project.'
}
$coreFiles = @($coreXml.Project.ItemGroup.Compile | Where-Object { $_ } | ForEach-Object {
    $source = $_.Include.Replace('\', '/')
    if (-not (Test-Path -LiteralPath (Join-Path $coreDirectory $source) -PathType Leaf)) {
        throw "Missing Core source: $source"
    }
    "$($manifest.coreRoot)/$source"
} | Sort-Object)
$declaredFiles = @($manifest.coreFiles | Sort-Object)
$legacySourceFiles = @($manifest.sourceFiles | Sort-Object)
if ($coreFiles.Count -eq 0 -or ($coreFiles -join "`n") -cne ($declaredFiles -join "`n") -or
    ($legacySourceFiles -join "`n") -cne ($declaredFiles -join "`n")) {
    throw 'engine-manifest.json coreFiles does not match the Core project.'
}

$msbuild = (Get-Command MSBuild.exe -ErrorAction SilentlyContinue).Source
if (-not $msbuild -and ${env:ProgramFiles(x86)}) {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    if (Test-Path -LiteralPath $vswhere) {
        $msbuild = & $vswhere -latest -products '*' -requires Microsoft.Component.MSBuild -find 'MSBuild\**\Bin\MSBuild.exe' |
            Select-Object -First 1
    }
}
if (-not $msbuild) {
    $msbuild = @('Framework64', 'Framework') | ForEach-Object {
        $candidate = Join-Path $env:WINDIR "Microsoft.NET\$_\v4.0.30319\MSBuild.exe"
        if (Test-Path -LiteralPath $candidate) { $candidate }
    } | Select-Object -First 1
}
if (-not $msbuild) {
    throw 'MSBuild.exe is required to build the .NET Framework 4.8 solution.'
}

$warningLog = [IO.Path]::GetTempFileName()
try {
    & $msbuild (Join-Path $repoRoot 'OneClickUsbBoot.sln') /nologo /verbosity:minimal /target:Rebuild /fileLogger `
        '/property:Configuration=Release;Platform=AnyCPU;TreatWarningsAsErrors=true' `
        "/fileLoggerParameters:LogFile=$warningLog;WarningsOnly;Encoding=UTF-8"
    if ($LASTEXITCODE -ne 0) { throw "Release build failed ($LASTEXITCODE)." }
    $warnings = @(Get-Content -LiteralPath $warningLog | Where-Object { $_.Trim() })
    if ($warnings.Count -gt 0) { throw ($warnings -join "`r`n") }
} finally {
    Remove-Item -LiteralPath $warningLog -Force
}

$releaseDir = Join-Path (Split-Path -Parent $appProject) 'bin\Release'
$builtExe = Join-Path $releaseDir 'OneClickUsbBoot.exe'
$assembly = [Reflection.Assembly]::ReflectionOnlyLoad([IO.File]::ReadAllBytes($builtExe))
$framework = $assembly.GetCustomAttributesData() | Where-Object {
    $_.AttributeType.FullName -ceq 'System.Runtime.Versioning.TargetFrameworkAttribute'
}
if ($framework.ConstructorArguments[0].Value -cne '.NETFramework,Version=v4.8') {
    throw 'The executable must target .NET Framework 4.8.'
}
$coreVersion = $assembly.GetType('OneClickUsbBoot.Core.Models.BootConstants', $true)
$versionInfo = [Diagnostics.FileVersionInfo]::GetVersionInfo($builtExe)
if ($assembly.GetName().Version.ToString() -cne "$version.0" -or
    $versionInfo.FileVersion -cne "$version.0" -or $versionInfo.ProductVersion -cne $version -or
    $coreVersion.GetField('EngineVersion').GetRawConstantValue() -cne $version -or
    $coreVersion.GetField('ApiVersion').GetRawConstantValue() -cne $manifest.apiVersion) {
    throw 'The executable assembly and engine versions do not match VERSION and engine-manifest.json.'
}

$frameworkReferences = @('mscorlib') + @($manifest.bclReferences)
$externalReferences = @($assembly.GetReferencedAssemblies() | Where-Object {
    $_.Name -cnotin $frameworkReferences -or $_.GetPublicKeyToken().Length -eq 0
})
if ($externalReferences.Count -gt 0 -or @(Get-ChildItem -LiteralPath $releaseDir -Filter '*.dll' -File).Count -gt 0) {
    throw 'Release must be a single exe with only .NET Framework references.'
}

$dist = Join-Path $repoRoot 'dist'
$null = New-Item -Path $dist -ItemType Directory -Force
$exeName = "OneClick_USB_Boot_v$version.exe"
$exePath = Join-Path $dist $exeName
Copy-Item -LiteralPath $builtExe -Destination $exePath -Force
$hash = (Get-FileHash -LiteralPath $exePath -Algorithm SHA256).Hash.ToLowerInvariant()
Set-Content -LiteralPath (Join-Path $dist 'SHA256SUMS.txt') -Encoding ASCII -Value "$hash  $exeName"
Write-Host "[BUILD] $exeName | $((Get-Item -LiteralPath $exePath).Length) bytes | 0 warnings | 0 external DLLs"
