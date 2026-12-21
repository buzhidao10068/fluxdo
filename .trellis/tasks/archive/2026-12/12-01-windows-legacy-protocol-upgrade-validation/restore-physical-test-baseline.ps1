param([string]$EvidenceDirectory = (Join-Path $env:USERPROFILE 'FluxLoc-Upgrade-Test-Evidence'))
$ErrorActionPreference = 'Stop'
$requestedEvidence = $EvidenceDirectory
. (Join-Path $PSScriptRoot 'capture-physical-test-baseline.ps1') -LibraryOnly
$EvidenceDirectory = $requestedEvidence
$evidence = [IO.Path]::GetFullPath($EvidenceDirectory).TrimEnd('\')
$profile = [IO.Path]::GetFullPath($env:USERPROFILE).TrimEnd('\')
if (-not $evidence.StartsWith("$profile\", [StringComparison]::OrdinalIgnoreCase)) { throw "Evidence must remain under this user's profile: $profile" }
$baseline = Get-ProtocolBaseline $evidence
$expected = @{
  discourse = @(@{ path = ''; name = ''; kind = 'String'; data = 'URL:discourse Protocol' }, @{ path = ''; name = 'URL Protocol'; kind = 'String'; data = '' }, @{ path = 'shell\open\command'; name = ''; kind = 'String'; data = $script:ProtocolTestCommand })
  fluxdo = @(@{ path = ''; name = ''; kind = 'String'; data = 'URL:fluxdo Protocol' }, @{ path = ''; name = 'URL Protocol'; kind = 'String'; data = '' }, @{ path = 'shell\open\command'; name = ''; kind = 'String'; data = $script:ProtocolTestCommand })
}
$plans = @()
foreach ($scheme in $script:ProtocolSchemes) {
  $entry = $baseline.protocols.$scheme
  if ($null -eq $entry -or $entry.relativeKey -ne "Software\Classes\$scheme") { throw "Invalid $scheme baseline entry." }
  $choice = "HKCU:\Software\Microsoft\Windows\Shell\Associations\UrlAssociations\$scheme\UserChoice"
  if (Test-Path -LiteralPath $choice) { throw "Refusing to restore while $choice exists." }
  if ($entry.existed) {
    $backup = Join-Path $evidence $entry.backupFile
    if (-not (Test-Path -LiteralPath $backup -PathType Leaf) -or (Get-FileHash -LiteralPath $backup -Algorithm SHA256).Hash -ne $entry.backupSha256) { throw "Missing or changed full-key backup for $scheme." }
  }
  $baseRows = @($entry.snapshot)
  $currentRows = @(Get-ProtocolRegistrySnapshot $scheme)
  $allowed = @($baseRows | Where-Object { $_.type -eq 'key' })
  foreach ($path in @('', 'shell', 'shell\open', 'shell\open\command')) {
    if (-not @($allowed | Where-Object { $_.type -eq 'key' -and $_.path -ceq $path }).Count) {
      $allowed += [ordered]@{ type = 'key'; path = $path }
    }
  }
  $fixtureNames = @($expected[$scheme] | ForEach-Object { "$(($_.path).ToLowerInvariant())|$(($_.name).ToLowerInvariant())" })
  foreach ($row in $baseRows | Where-Object { $_.type -eq 'value' }) {
    $fixture = @($expected[$scheme] | Where-Object { $_.path -ceq $row.path -and $_.name -ceq $row.name })
    if ($fixture.Count) {
      $allowed += [ordered]@{ type = 'value'; path = $row.path; name = $row.name; kind = $fixture[0].kind; data = $fixture[0].data }
    } else { $allowed += $row }
  }
  foreach ($fixture in $expected[$scheme]) {
    $baseValue = @($baseRows | Where-Object { $_.type -eq 'value' -and $_.path -ceq $fixture.path -and $_.name -ceq $fixture.name })
    if (-not $baseValue.Count) { $allowed += [ordered]@{ type = 'value'; path = $fixture.path; name = $fixture.name; kind = $fixture.kind; data = $fixture.data } }
  }
  $normalize = { param($rows) ConvertTo-Json -InputObject @($rows | Sort-Object { $_.type }, { ([string]$_.path).ToLowerInvariant() }, { ([string]$_.name).ToLowerInvariant() }) -Depth 10 -Compress }
  $currentJson = & $normalize $currentRows
  $baseJson = & $normalize $baseRows
  $allowedJson = & $normalize $allowed
  $currentValues = @($currentRows | Where-Object type -eq 'value')
  foreach ($fixture in $expected[$scheme]) {
    $currentFixture = @($currentValues | Where-Object { $_.path -ceq $fixture.path -and $_.name -ceq $fixture.name })
    if ($currentFixture.Count -gt 1 -or ($currentFixture.Count -eq 1 -and
        ($currentFixture[0].kind -cne $fixture.kind -or $currentFixture[0].data -cne $fixture.data))) {
      $baseFixture = @($baseRows | Where-Object { $_.type -eq 'value' -and $_.path -ceq $fixture.path -and $_.name -ceq $fixture.name })
      if ($baseFixture.Count -ne 1 -or $currentFixture[0].kind -cne $baseFixture[0].kind -or $currentFixture[0].data -cne $baseFixture[0].data) {
        throw "Fixture value drift detected for $scheme; no keys were changed."
      }
    }
  }
  if ($currentJson -ne $baseJson -and $currentJson -ne $allowedJson) {
    $expectedKeys = @($allowed | Where-Object type -eq 'key' | ForEach-Object { $_.path.ToLowerInvariant() } | Sort-Object -Unique)
    $actualKeys = @($currentRows | Where-Object type -eq 'key' | ForEach-Object { $_.path.ToLowerInvariant() } | Sort-Object -Unique)
    if ((Compare-Object $expectedKeys $actualKeys) -or
        (Compare-Object @($currentValues | Where-Object { -not ($fixtureNames -contains "$($_.path.ToLowerInvariant())|$($_.name.ToLowerInvariant())") } | ForEach-Object { ConvertTo-Json -InputObject $_ -Compress }) @($baseRows | Where-Object { $_.type -eq 'value' -and -not ($fixtureNames -contains "$($_.path.ToLowerInvariant())|$($_.name.ToLowerInvariant())") } | ForEach-Object { ConvertTo-Json -InputObject $_ -Compress }))) {
      throw "Registry drift or foreign value detected under HKCU\Software\Classes\$scheme; no keys were changed."
    }
  }
  $plans += [pscustomobject]@{ scheme = $scheme; baseExisted = [bool]$entry.existed; baseRows = $baseRows; fixture = $expected[$scheme]; root = "HKCU:\Software\Classes\$scheme"; needsRestore = ($currentJson -ne $baseJson) }
}

foreach ($plan in $plans) {
  if (-not $plan.needsRestore) { continue }
  $baseRows = $plan.baseRows
  $baseExisted = $plan.baseExisted
  $scheme = $plan.scheme
  $relativeScheme = "Software\Classes\$scheme"
  foreach ($fixture in $plan.fixture) {
    $relativeKey = if ($fixture.path) { "$relativeScheme\$($fixture.path.Replace('/', '\'))" } else { $relativeScheme }
    $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($relativeKey, $true)
    if ($null -ne $key) {
      try {
      $name = [string]$fixture.name
      if ($key.GetValueNames() -contains $name) { $key.DeleteValue($name, $false) }
      } finally { $key.Dispose() }
    }
  }
  foreach ($fixture in $plan.fixture) {
    $row = @($baseRows | Where-Object { $_.type -eq 'value' -and $_.path -ceq $fixture.path -and $_.name -ceq $fixture.name }) | Select-Object -First 1
    if ($null -eq $row) { continue }
    $relativeKey = if ($row.path) { "$relativeScheme\$($row.path.Replace('/', '\'))" } else { $relativeScheme }
    $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($relativeKey, $true)
    if ($null -eq $key) { $key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($relativeKey, $true) }
    if ($null -eq $key) { throw "Could not open HKCU\$relativeKey for restoration." }
    $value = $row.data
    $kind = [Microsoft.Win32.RegistryValueKind]::$($row.kind)
    if ($kind -eq [Microsoft.Win32.RegistryValueKind]::Binary) { $value = [Convert]::FromBase64String([string]$row.data) }
    elseif ($kind -eq [Microsoft.Win32.RegistryValueKind]::DWord) { $value = [int]$row.data }
    elseif ($kind -eq [Microsoft.Win32.RegistryValueKind]::QWord) { $value = [long]$row.data }
    elseif ($kind -eq [Microsoft.Win32.RegistryValueKind]::MultiString) { $value = [string[]]$row.data }
    try { $key.SetValue([string]$row.name, $value, $kind) } finally { $key.Dispose() }
  }
  foreach ($sub in @('shell\open\command', 'shell\open', 'shell', '')) {
    $path = if ($sub) { Join-Path $plan.root $sub } else { $plan.root }
    if (-not (Test-Path -LiteralPath $path)) { continue }
    $relativeKey = if ($sub) { "$relativeScheme\$sub" } else { $relativeScheme }
    $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($relativeKey, $false)
    if ($null -eq $key) { continue }
    try { $valueCount = $key.ValueCount; $subKeyCount = $key.SubKeyCount } finally { $key.Dispose() }
    $baseHadKey = @($baseRows | Where-Object { $_.type -eq 'key' -and $_.path -ceq $sub }).Count -gt 0
    if (-not $baseHadKey -and $valueCount -eq 0 -and $subKeyCount -eq 0) {
      $parentRelative = if ($sub -match '^(.*)\\[^\\]+$') { "$relativeScheme\$($Matches[1])" } else { $relativeScheme }
      $leafName = if ($sub) { ($sub -split '\\')[-1] } else { $scheme }
      $parentKey = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($parentRelative, $true)
      if ($null -eq $parentKey) { throw "Could not open HKCU\$parentRelative to remove empty fixture key." }
      try { $parentKey.DeleteSubKey($leafName, $false) } finally { $parentKey.Dispose() }
    }
  }
}
$results = [ordered]@{ verifiedAt = (Get-Date).ToString('o'); userSid = $baseline.userSid; protocols = [ordered]@{} }
foreach ($scheme in $script:ProtocolSchemes) {
  $actual = @(Get-ProtocolRegistrySnapshot $scheme)
  $wanted = @($baseline.protocols.$scheme.snapshot)
  if ((ConvertTo-Json -InputObject @($actual) -Depth 10 -Compress) -ne (ConvertTo-Json -InputObject @($wanted) -Depth 10 -Compress)) { throw "Rollback verification failed for $scheme." }
  $results.protocols[$scheme] = [ordered]@{ restoredExactly = $true; snapshot = $actual }
}
$results | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath (Join-Path $evidence 'postrestore-protocols.json') -Encoding UTF8
Write-Output "Restored only the three test fixture values per scheme and verified the original HKCU trees. UserChoice and unrelated values/subkeys were not modified."
