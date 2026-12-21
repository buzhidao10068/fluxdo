param(
  [Parameter(Mandatory = $true)][ValidateSet('PostLegacy', 'PostCandidate')][string]$Phase,
  [string]$EvidenceDirectory = (Join-Path $env:USERPROFILE 'FluxLoc-Upgrade-Test-Evidence')
)
$ErrorActionPreference = 'Stop'
$requestedEvidence = $EvidenceDirectory
. (Join-Path $PSScriptRoot 'capture-physical-test-baseline.ps1') -LibraryOnly
$EvidenceDirectory = $requestedEvidence
$evidence = [IO.Path]::GetFullPath($EvidenceDirectory).TrimEnd('\')
$profile = [IO.Path]::GetFullPath($env:USERPROFILE).TrimEnd('\')
if (-not $evidence.StartsWith("$profile\", [StringComparison]::OrdinalIgnoreCase)) { throw "Evidence must remain under this user's profile: $profile" }
$baseline = Get-ProtocolBaseline $evidence
function Get-Snapshot([string]$Scheme) {
  $key = "HKCU:\Software\Classes\$Scheme"
  $effective = "Registry::HKEY_CLASSES_ROOT\$Scheme"
  $choice = "HKCU:\Software\Microsoft\Windows\Shell\Associations\UrlAssociations\$Scheme\UserChoice"
  [ordered]@{
    hkcuClasses = @(Get-ProtocolRegistrySnapshot $Scheme)
    effectiveClasses = if (Test-Path -LiteralPath $effective) { @(Get-ProtocolRegistrySnapshotFromPath $effective) } else { @() }
    userChoice = if (Test-Path -LiteralPath $choice) { (Get-Item -LiteralPath $choice).GetValue('ProgId') } else { $null }
  }
}
function Get-ProtocolRegistrySnapshotFromPath([string]$Base) {
  $rows = [Collections.Generic.List[object]]::new()
  $queue = [Collections.Generic.Queue[string]]::new(); $queue.Enqueue('')
  while ($queue.Count -gt 0) {
    $relative = $queue.Dequeue(); $path = if ($relative) { Join-Path $Base $relative } else { $Base }
    $key = Get-Item -LiteralPath $path
    $rows.Add([ordered]@{ type = 'key'; path = $relative })
    foreach ($name in $key.GetValueNames()) {
      $data = $key.GetValue($name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
      if ($data -is [byte[]]) { $data = [Convert]::ToBase64String($data) }
      $rows.Add([ordered]@{ type = 'value'; path = $relative; name = $name; kind = $key.GetValueKind($name).ToString(); data = $data })
    }
    foreach ($child in $key.GetSubKeyNames()) { $queue.Enqueue($(if ($relative) { Join-Path $relative $child } else { $child })) }
  }
  @($rows | Sort-Object { $_.type }, { ([string]$_.path).ToLowerInvariant() }, { ([string]$_.name).ToLowerInvariant() })
}

$result = [ordered]@{ phase = $Phase; capturedAt = (Get-Date).ToString('o'); userName = [Security.Principal.WindowsIdentity]::GetCurrent().Name; userSid = $baseline.userSid; protocols = [ordered]@{} }
foreach ($scheme in $script:ProtocolSchemes) { $result.protocols[$scheme] = Get-Snapshot $scheme }
if ($Phase -eq 'PostCandidate') {
  $legacyPath = Join-Path $evidence 'postlegacy-protocols.json'
  if (-not (Test-Path -LiteralPath $legacyPath -PathType Leaf)) { throw 'Capture PostLegacy before PostCandidate.' }
  $legacy = Get-Content -LiteralPath $legacyPath -Raw | ConvertFrom-Json
  if ($legacy.userSid -ne $baseline.userSid) { throw 'PostLegacy evidence SID does not match baseline.' }
  $changes = [ordered]@{}
  foreach ($scheme in $script:ProtocolSchemes) {
    $before = ConvertTo-Json -InputObject $legacy.protocols.$scheme -Depth 10 -Compress
    $after = ConvertTo-Json -InputObject $result.protocols[$scheme] -Depth 10 -Compress
    $changes[$scheme] = [ordered]@{ changedSincePostLegacy = ($before -ne $after); postLegacy = $legacy.protocols.$scheme; postCandidate = $result.protocols[$scheme] }
  }
  $result.comparison = $changes
}
$destination = Join-Path $evidence "$($Phase.ToLowerInvariant())-protocols.json"
$result | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath $destination -Encoding UTF8
Write-Output "Saved read-only $Phase evidence to $destination"
