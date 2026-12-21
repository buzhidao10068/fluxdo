$ErrorActionPreference = 'Stop'
$root = (Resolve-Path -LiteralPath $PSScriptRoot).Path
$manifestPath = Join-Path $root 'manifest.json'
if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) { throw 'manifest.json is missing.' }
$manifest = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
$expectedInstall = 'D:\Apps\FluxLocUpgradeTest'
if ($manifest.installPath -ne $expectedInstall) { throw 'Manifest install directory does not match the fixed test path.' }
$profile = [IO.Path]::GetFullPath($env:USERPROFILE).TrimEnd('\')
$localAppData = [IO.Path]::GetFullPath($env:LOCALAPPDATA).TrimEnd('\')
$sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$parent = 'D:\Apps'
if (-not (Test-Path -LiteralPath $parent -PathType Container)) { throw "Test parent directory does not exist: $parent" }
foreach ($path in @($parent, $expectedInstall)) {
  if (Test-Path -LiteralPath $path) {
    if (([IO.File]::GetAttributes($path) -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw "Refusing reparse-point test directory: $path" }
  }
}
if (Test-Path -LiteralPath $expectedInstall) { throw "Test directory already exists. Uninstall and inspect it manually before starting a new run: $expectedInstall" }
foreach ($scheme in @('discourse', 'fluxdo')) {
  $choice = "HKCU:\Software\Microsoft\Windows\Shell\Associations\UrlAssociations\$scheme\UserChoice"
  if (Test-Path -LiteralPath $choice) { throw "Refusing to run because Windows has an explicit UserChoice for $scheme." }
}
$classesKey = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Software\Classes', $true)
if ($null -eq $classesKey) { throw 'HKCU\Software\Classes is not writable; no installer was started.' }
$probeNames = @{}
$schemeExisted = @{}
try {
  foreach ($scheme in @('discourse', 'fluxdo')) {
    $existingSchemeKey = $classesKey.OpenSubKey($scheme, $false)
    $schemeExisted[$scheme] = $null -ne $existingSchemeKey
    if ($null -ne $existingSchemeKey) { $existingSchemeKey.Dispose() }
    $probeName = "FluxLocUpgradeWriteProbe-$([guid]::NewGuid().ToString('N'))"
    $probeNames[$scheme] = $probeName
    $schemeKey = $classesKey.CreateSubKey($scheme, $true)
    if ($null -eq $schemeKey) { throw "Cannot open HKCU\Software\Classes\$scheme for writing." }
    try {
      $probe = $schemeKey.CreateSubKey($probeName, $true)
      if ($null -eq $probe) { throw "Cannot create a reversible write probe under HKCU\Software\Classes\$scheme." }
      $probe.Dispose()
      $schemeKey.DeleteSubKey($probeName, $false)
    } finally { $schemeKey.Dispose() }
    if (-not $schemeExisted[$scheme]) { $classesKey.DeleteSubKey($scheme, $false) }
  }
} catch {
  foreach ($scheme in @('discourse', 'fluxdo')) {
    if (-not $probeNames.ContainsKey($scheme)) { continue }
    $schemeKey = $classesKey.OpenSubKey($scheme, $true)
    if ($null -ne $schemeKey) {
      try { $schemeKey.DeleteSubKey($probeNames[$scheme], $false) } finally { $schemeKey.Dispose() }
    }
    if ($schemeExisted[$scheme] -eq $false) { $classesKey.DeleteSubKey($scheme, $false) }
  }
  throw "Protocol registry write-and-delete preflight failed; no installer was started: $($_.Exception.Message)"
} finally { $classesKey.Dispose() }
$evidenceParent = Join-Path $localAppData 'FluxLoc-Upgrade-Test-Evidence'
if (-not (Test-Path -LiteralPath $evidenceParent)) {
  New-Item -ItemType Directory -Path $evidenceParent -Force | Out-Null
}
if (([IO.File]::GetAttributes($evidenceParent) -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw "Evidence directory is a reparse point: $evidenceParent" }
$runId = '{0}-{1}' -f (Get-Date -Format 'yyyyMMdd-HHmmss'), ([guid]::NewGuid().ToString('N').Substring(0, 8))
$evidence = Join-Path $evidenceParent $runId
New-Item -ItemType Directory -Path $evidence | Out-Null
$entryScript = Join-Path $root 'capture-physical-test-baseline.ps1'
$observeScript = Join-Path $root 'observe-physical-test-protocols.ps1'
$restoreScript = Join-Path $root 'restore-physical-test-baseline.ps1'
$legacySetup = Join-Path $root 'FluxLoc-legacy-0.2.29-test-setup.exe'
$candidateSetup = Join-Path $root 'FluxLoc-candidate-0.0.1-test-setup.exe'
foreach ($bundle in $manifest.installers) {
  $path = Join-Path $root $bundle.file
  if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing installer: $path" }
  if ((Get-Item -LiteralPath $path).Length -ne $bundle.length -or (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ne $bundle.sha256) {
    throw "Installer integrity check failed: $($bundle.file)"
  }
}
$record = [ordered]@{ startedAt = (Get-Date).ToString('o'); userName = [Security.Principal.WindowsIdentity]::GetCurrent().Name; userSid = $sid; profile = $profile; installPath = $expectedInstall; evidence = $evidence; status = 'started'; installers = $manifest.installers }
$baselineReady = $false
try {
  & $entryScript -EvidenceDirectory $evidence
  $baselineReady = $true
  $record | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $evidence 'run.json') -Encoding UTF8
  foreach ($stage in @(@{ name = 'legacy'; setup = $legacySetup }, @{ name = 'candidate'; setup = $candidateSetup })) {
    $env:FLUXLOC_UPGRADE_TEST_STAGE = $stage.name
    $env:FLUXLOC_UPGRADE_TEST_EVIDENCE = $evidence
    $log = Join-Path $evidence "$($stage.name)-installer.log"
    $proc = Start-Process -FilePath $stage.setup -ArgumentList "/LOG=`"$log`" /DIR=`"$expectedInstall`"" -Wait -PassThru
    if ($proc.ExitCode -ne 0) { throw "$($stage.name) installer exited with code $($proc.ExitCode). See $log" }
    if ($stage.name -eq 'legacy') { & $observeScript -Phase PostLegacy -EvidenceDirectory $evidence }
  }
  & $observeScript -Phase PostCandidate -EvidenceDirectory $evidence
  $record.status = 'candidate-installed; protocols-observed'
} catch {
  $record.failure = $_.Exception.Message
  $record.status = 'failed; evidence retained'
} finally {
  Remove-Item Env:\FLUXLOC_UPGRADE_TEST_STAGE -ErrorAction SilentlyContinue
  Remove-Item Env:\FLUXLOC_UPGRADE_TEST_EVIDENCE -ErrorAction SilentlyContinue
  if ($baselineReady) {
    try {
      & $restoreScript -EvidenceDirectory $evidence
      $record.restoreVerified = $true
    } catch {
      $record.restoreVerified = $false
      $record.restoreFailure = $_.Exception.Message
    }
  }
  $record.finishedAt = (Get-Date).ToString('o')
  $record | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $evidence 'run.json') -Encoding UTF8
}
Write-Output "Evidence: $evidence"
Write-Output "Status: $($record.status); registry restore verified: $($record.restoreVerified)"
if ($record.failure) { throw $record.failure }
if (-not $record.restoreVerified) { throw "Protocol baseline restoration was not verified. Keep the evidence directory and inspect restoreFailure: $evidence" }
Write-Output 'The candidate was installed but was not started; no protocol URI was dispatched.'
