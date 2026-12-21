param(
  [string]$Workspace = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
)

$ErrorActionPreference = 'Stop'
$workspaceRoot = (Resolve-Path -LiteralPath $Workspace).Path
$upgradeRoot = Join-Path $workspaceRoot 'build\windows-upgrade'
$oldPayload = Join-Path $upgradeRoot 'old-0.2.29-payload\{app}'
$candidateRelease = Join-Path $workspaceRoot 'build\windows\x64\runner\Release'
$outputRoot = Join-Path $upgradeRoot 'physical-test'
$distributionRoot = Join-Path $outputRoot 'distribution'
$scriptRoot = $PSScriptRoot

if (-not (Test-Path -LiteralPath (Join-Path $oldPayload 'fluxdo.exe') -PathType Leaf)) {
  throw "Missing extracted legacy executable: $oldPayload\fluxdo.exe"
}
if (-not (Test-Path -LiteralPath (Join-Path $candidateRelease 'FluxLoc.exe') -PathType Leaf)) {
  throw "Missing FluxLoc candidate executable: $candidateRelease\FluxLoc.exe"
}
if (-not (Test-Path -LiteralPath (Join-Path $candidateRelease 'data\app.so') -PathType Leaf)) {
  throw "Missing candidate Flutter payload: $candidateRelease\data\app.so"
}

$legacyExe = Join-Path $oldPayload 'fluxdo.exe'
$legacyVersion = (Get-Item -LiteralPath $legacyExe).VersionInfo.ProductVersion
if ($legacyVersion -notlike '0.2.29*') {
  throw "Expected original FluxDO 0.2.29 executable; found $legacyVersion"
}
$candidateExe = Join-Path $candidateRelease 'FluxLoc.exe'
$candidateVersion = (Get-Item -LiteralPath $candidateExe).VersionInfo.ProductVersion
if ($candidateVersion -ne '0.0.1+1') {
  throw "Expected this branch's FluxLoc 0.0.1+1 executable; found $candidateVersion"
}

$legacyStage = Join-Path $outputRoot 'FluxLoc-legacy-0.2.29-test'
$candidateStage = Join-Path $outputRoot 'FluxLoc-candidate-0.0.1-test'
foreach ($stage in @($legacyStage, $candidateStage)) {
  if (Test-Path -LiteralPath $stage) {
    $resolvedStage = (Resolve-Path -LiteralPath $stage).Path
    if (-not $resolvedStage.StartsWith($outputRoot, [StringComparison]::OrdinalIgnoreCase)) {
      throw "Staging directory resolves outside the generated test output: $resolvedStage"
    }
    Remove-Item -LiteralPath $resolvedStage -Recurse -Force
  }
  New-Item -ItemType Directory -Path $stage -Force | Out-Null
}

Get-ChildItem -LiteralPath $oldPayload -Force | ForEach-Object {
  if ($_.Name -ne 'fluxdo.exe') {
    Copy-Item -LiteralPath $_.FullName -Destination $legacyStage -Recurse
  }
}
Copy-Item -LiteralPath $legacyExe -Destination (Join-Path $legacyStage 'FluxLoc.exe')

Get-ChildItem -LiteralPath $candidateRelease -Force | ForEach-Object {
  if ($_.Name -ne 'fluxdo.exe') {
    Copy-Item -LiteralPath $_.FullName -Destination $candidateStage -Recurse
  }
}

$archives = @(
  [pscustomobject]@{ Stage = $legacyStage; Name = 'FluxLoc-legacy-0.2.29-test.zip' },
  [pscustomobject]@{ Stage = $candidateStage; Name = 'FluxLoc-candidate-0.0.1-test.zip' }
)
foreach ($archive in $archives) {
  $path = Join-Path $outputRoot $archive.Name
  if (Test-Path -LiteralPath $path) {
    Remove-Item -LiteralPath $path -Force
  }
  Compress-Archive -Path (Join-Path $archive.Stage '*') -DestinationPath $path -CompressionLevel Optimal
}

$manifest = [ordered]@{
  generatedAt = (Get-Date).ToString('o')
  purpose = 'Same-user-profile side-by-side protocol-upgrade reproduction with a hash-verified reversible HKCU protocol baseline; not a formal same-AppId FluxDO upgrade.'
  appId = '{6D46580D-DC9D-4F51-BF51-08F145AF8C19}'
  installPath = 'D:\Apps\FluxLocUpgradeTest'
  setupLoader = $false
  protocolPreflight = 'Current Windows account; capture and hash-verify existing HKCU protocol keys; fail if either UserChoice exists; legacy fixture writes only the three historical FluxDO values per scheme; candidate preflights both commands and writes no registry values; restore validates and restores the baseline.'
  legacyProductVersion = $legacyVersion
  legacyExecutableSha256 = (Get-FileHash -LiteralPath $legacyExe -Algorithm SHA256).Hash
  candidateProductVersion = $candidateVersion
  candidateExecutableSha256 = (Get-FileHash -LiteralPath $candidateExe -Algorithm SHA256).Hash
  candidateFlutterPayloadSha256 = (Get-FileHash -LiteralPath (Join-Path $candidateRelease 'data\app.so') -Algorithm SHA256).Hash
  bundles = @($archives | ForEach-Object {
      $path = Join-Path $outputRoot $_.Name
      [ordered]@{
        file = $_.Name
        length = (Get-Item -LiteralPath $path).Length
        sha256 = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
      }
    })
  installers = @(
    [ordered]@{
      file = 'FluxLoc-legacy-0.2.29-test-setup.exe'
      length = (Get-Item -LiteralPath (Join-Path $outputRoot 'FluxLoc-legacy-0.2.29-test-setup.exe')).Length
      sha256 = (Get-FileHash -LiteralPath (Join-Path $outputRoot 'FluxLoc-legacy-0.2.29-test-setup.exe') -Algorithm SHA256).Hash
    },
    [ordered]@{
      file = 'FluxLoc-candidate-0.0.1-test-setup.exe'
      length = (Get-Item -LiteralPath (Join-Path $outputRoot 'FluxLoc-candidate-0.0.1-test-setup.exe')).Length
      sha256 = (Get-FileHash -LiteralPath (Join-Path $outputRoot 'FluxLoc-candidate-0.0.1-test-setup.exe') -Algorithm SHA256).Hash
    }
  )
  installerData = @('FluxLoc-legacy-0.2.29-test-setup-0.bin', 'FluxLoc-legacy-0.2.29-test-setup-1.bin', 'FluxLoc-candidate-0.0.1-test-setup-0.bin', 'FluxLoc-candidate-0.0.1-test-setup-1.bin' | ForEach-Object {
      $path = Join-Path $outputRoot $_
      if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing Inno Setup companion data file: $path" }
      [ordered]@{ file = $_; length = (Get-Item -LiteralPath $path).Length; sha256 = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash }
    })
}
$filesToDistribute = @(
  'FluxLoc-legacy-0.2.29-test-setup.exe',
  'FluxLoc-legacy-0.2.29-test-setup-0.bin',
  'FluxLoc-legacy-0.2.29-test-setup-1.bin',
  'FluxLoc-candidate-0.0.1-test-setup.exe',
  'FluxLoc-candidate-0.0.1-test-setup-0.bin',
  'FluxLoc-candidate-0.0.1-test-setup-1.bin',
  'run-physical-test.ps1',
  'capture-physical-test-baseline.ps1',
  'observe-physical-test-protocols.ps1',
  'restore-physical-test-baseline.ps1',
  'physical-test-runbook.md'
)
New-Item -ItemType Directory -Force -Path $distributionRoot | Out-Null
foreach ($file in $filesToDistribute) {
  $source = if ($file -like '*.ps1' -or $file -like '*.md') { Join-Path $scriptRoot $file } else { Join-Path $outputRoot $file }
  if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { throw "Missing distribution input: $source" }
  Copy-Item -LiteralPath $source -Destination $distributionRoot -Force
}
$manifestPath = Join-Path $outputRoot 'manifest.json'
$manifest | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $manifestPath -Encoding UTF8
Copy-Item -LiteralPath $manifestPath -Destination $distributionRoot -Force
$distributionZip = Join-Path $outputRoot 'FluxLoc-Windows-Protocol-Upgrade-Test.zip'
if (Test-Path -LiteralPath $distributionZip) {
  $resolvedZip = (Resolve-Path -LiteralPath $distributionZip).Path
  if (-not $resolvedZip.StartsWith($outputRoot, [StringComparison]::OrdinalIgnoreCase)) { throw "Distribution ZIP resolves outside test output: $resolvedZip" }
  Remove-Item -LiteralPath $resolvedZip -Force
}
Compress-Archive -Path (Join-Path $distributionRoot '*') -DestinationPath $distributionZip -CompressionLevel Optimal
$manifest.distribution = [ordered]@{ file = [IO.Path]::GetFileName($distributionZip); length = (Get-Item -LiteralPath $distributionZip).Length; sha256 = (Get-FileHash -LiteralPath $distributionZip -Algorithm SHA256).Hash }
$manifest | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $manifestPath -Encoding UTF8
Get-Content -LiteralPath $manifestPath -Encoding UTF8
