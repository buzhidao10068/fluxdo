param(
  [Alias('OutputDirectory')]
  [string]$EvidenceDirectory = (Join-Path $env:USERPROFILE 'FluxLoc-Upgrade-Test-Evidence'),
  [switch]$LibraryOnly
)

$ErrorActionPreference = 'Stop'
$script:ProtocolSchemes = @('discourse', 'fluxdo')
$script:ProtocolTestCommand = '"D:\Apps\FluxLocUpgradeTest\FluxLoc.exe" "%1"'
$script:ProtocolInstallPath = 'D:\Apps\FluxLocUpgradeTest'

function Get-ProtocolRegistrySnapshot([string]$Scheme) {
  $base = "HKCU:\Software\Classes\$Scheme"
  $rows = [Collections.Generic.List[object]]::new()
  if (-not (Test-Path -LiteralPath $base)) { return @() }
  $queue = [Collections.Generic.Queue[string]]::new()
  $queue.Enqueue('')
  while ($queue.Count -gt 0) {
    $relative = $queue.Dequeue()
    $path = if ($relative) { Join-Path $base $relative } else { $base }
    $key = Get-Item -LiteralPath $path
    $rows.Add([ordered]@{ type = 'key'; path = $relative })
    foreach ($name in $key.GetValueNames()) {
      $kind = $key.GetValueKind($name).ToString()
      $data = $key.GetValue($name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
      if ($data -is [byte[]]) { $data = [Convert]::ToBase64String($data) }
      $rows.Add([ordered]@{ type = 'value'; path = $relative; name = $name; kind = $kind; data = $data })
    }
    foreach ($subkey in $key.GetSubKeyNames()) {
      $queue.Enqueue($(if ($relative) { Join-Path $relative $subkey } else { $subkey }))
    }
  }
  return $rows | Sort-Object { $_.type }, { ([string]$_.path).ToLowerInvariant() }, { ([string]$_.name).ToLowerInvariant() }
}

function Get-ProtocolBaseline([string]$Evidence) {
  $path = Join-Path $Evidence 'baseline.json'
  $hashPath = Join-Path $Evidence 'baseline.sha256'
  if (-not (Test-Path -LiteralPath $path -PathType Leaf) -or -not (Test-Path -LiteralPath $hashPath -PathType Leaf)) {
    throw "A complete baseline is required in $Evidence"
  }
  $actualHash = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
  $expectedHash = (Get-Content -LiteralPath $hashPath -Raw).Trim()
  if ($actualHash -ne $expectedHash) { throw 'Baseline integrity check failed.' }
  $baseline = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
  $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
  if ($baseline.userSid -ne $sid) { throw "Baseline SID does not match current user SID $sid." }
  if ($baseline.expectedTestInstallPath -ne $script:ProtocolInstallPath) { throw 'Baseline test install path is invalid.' }
  return $baseline
}

if (-not $LibraryOnly) {
  $profile = [IO.Path]::GetFullPath($env:USERPROFILE).TrimEnd('\')
  $output = [IO.Path]::GetFullPath($EvidenceDirectory).TrimEnd('\')
  if (-not $output.StartsWith("$profile\", [StringComparison]::OrdinalIgnoreCase)) { throw "Evidence must be under this user's profile: $profile" }
  if (-not (Test-Path -LiteralPath $output -PathType Container)) { throw "Evidence directory must already exist: $output" }
  if ((Get-ChildItem -LiteralPath $output -Force | Measure-Object).Count -ne 0) { throw "Evidence directory must be empty: $output" }
  $protocols = [ordered]@{}
  foreach ($scheme in $script:ProtocolSchemes) {
    $choice = "HKCU:\Software\Microsoft\Windows\Shell\Associations\UrlAssociations\$scheme\UserChoice"
    if (Test-Path -LiteralPath $choice) { throw "Refusing to test while $choice exists." }
    $relative = "Software\Classes\$scheme"
    $regPath = "HKCU\$relative"
    $exists = Test-Path -LiteralPath "HKCU:\$relative"
    $backupFile = $null; $backupHash = $null
    if ($exists) {
      $backupFile = "$scheme-before.reg"
      & reg.exe export $regPath (Join-Path $output $backupFile) /y *> $null
      if ($LASTEXITCODE -ne 0) { throw "Could not export $regPath" }
      $backupHash = (Get-FileHash -LiteralPath (Join-Path $output $backupFile) -Algorithm SHA256).Hash
    }
    $snapshot = @(Get-ProtocolRegistrySnapshot $scheme)

    $protocols[$scheme] = [ordered]@{ relativeKey = $relative; existed = $exists; backupFile = $backupFile; backupSha256 = $backupHash; snapshot = $snapshot }
  }
  $baseline = [ordered]@{
    schemaVersion = 2; capturedAt = (Get-Date).ToString('o')
    userName = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    userSid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    userProfile = $profile; expectedTestInstallPath = $script:ProtocolInstallPath
    protocols = $protocols
  }
  $jsonPath = Join-Path $output 'baseline.json'
  $baseline | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath $jsonPath -Encoding UTF8
  $hash = (Get-FileHash -LiteralPath $jsonPath -Algorithm SHA256).Hash
  Set-Content -LiteralPath (Join-Path $output 'baseline.sha256') -Value $hash -NoNewline -Encoding ASCII
  Write-Output "Captured complete protocol baseline for $($baseline.userName) (SID $($baseline.userSid)) at $output"
}
