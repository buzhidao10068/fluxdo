[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string] $ExpectedGuestName,
    [string] $OldInstaller = (Join-Path $PSScriptRoot '..\..\..\build\windows-upgrade\old-0.2.29-setup.exe'),
    [string] $CandidateInstaller = (Join-Path $PSScriptRoot '..\..\..\build\windows-upgrade\candidate-0.2.31-setup.exe'),
    [string] $EvidenceRoot = (Join-Path $PSScriptRoot 'guest-evidence'),
    [switch] $ObserveUi,
    [switch] $Unattended,
    [ValidateRange(15, 60)]
    [int] $SettleSeconds = 20
)

$ErrorActionPreference = 'Stop'
$expectedOldHash = 'AC937F8C6486A5AACE7C3D9C72E7EEDD2F8A69598B055EC8ABD491F6F49CD3AB'
$expectedCandidateHash = '85D64E75CA91FCB818D59DABF7FD2155FB18B348DE0F6C49987B4F59DA420811'
$expectedCandidateExeHash = '48B7DFC748AE72D64535226DFC179BE84DB297E21652337C68130CBE977C54CB'
$expectedOldAppId = '{A1B2C3D4-E5F6-7890-ABCD-EF1234567890}_is1'
$installDir = Join-Path $env:ProgramFiles 'FluxDO'
$uninstallKeyPath = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\$expectedOldAppId"
$schemes = @('discourse', 'fluxdo')
$runId = (Get-Date -Format 'yyyyMMdd-HHmmss')
$runDir = Join-Path $EvidenceRoot $runId
$traceStarted = $false

function Assert-Guest {
    if ($env:COMPUTERNAME -ne $ExpectedGuestName) {
        throw "Guest guard failed: COMPUTERNAME '$env:COMPUTERNAME' != expected '$ExpectedGuestName'. Run only in the disposable Windows VM."
    }
    $computer = Get-CimInstance Win32_ComputerSystem
    $identity = "$($computer.Manufacturer) $($computer.Model)"
    $recognizedVm = $identity -match '(?i)VMware|VirtualBox|KVM|QEMU|Virtual Machine|Hyper-V|Parallels'
    if (-not $recognizedVm) { throw "Guest guard failed: unrecognized VM hardware '$identity'. No installers were run." }
    if (-not [Environment]::UserInteractive) { throw 'Run from an interactive desktop session.' }
    if ((Get-Process -Id $PID).SessionId -eq 0) { throw 'Session 0 cannot provide desktop observations.' }
    if ($Unattended) {
        $principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
        if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Unattended mode requires an already elevated interactive guest session.' }
        if ($ObserveUi) { throw 'Unattended and ObserveUi cannot be combined.' }
    }
    if (-not (Test-Path -LiteralPath $env:ProgramFiles)) { throw 'Expected Program Files install root is missing.' }
}

function Save-Screenshot([string] $Name) {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    $bounds = [System.Windows.Forms.SystemInformation]::VirtualScreen
    $bitmap = New-Object System.Drawing.Bitmap($bounds.Width, $bounds.Height)
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    try {
        $graphics.CopyFromScreen($bounds.Location, [System.Drawing.Point]::Empty, $bounds.Size)
        $bitmap.Save((Join-Path $runDir "$Name.png"), [System.Drawing.Imaging.ImageFormat]::Png)
    } finally {
        $graphics.Dispose()
        $bitmap.Dispose()
    }
}

function Get-UserDataRoots {
    # 文档目录由 path_provider 使用；应用支持目录从实际程序版本资源推导。
    [Environment]::GetFolderPath('MyDocuments')
    $exe = Join-Path $installDir 'fluxdo.exe'
    if (Test-Path -LiteralPath $exe) {
        $version = (Get-Item -LiteralPath $exe).VersionInfo
        if ($version.ProductName) {
            foreach ($base in @($env:APPDATA, $env:LOCALAPPDATA)) {
                $companyRoot = if ($version.CompanyName) { Join-Path $base $version.CompanyName } else { $base }
                Join-Path $companyRoot $version.ProductName
            }
        }
    }
}

$userDataRoots = @()
function Save-UserData([string] $Name) {
    # 保留旧版目录，确保候选更改产品名称后仍采集旧数据。
    $script:userDataRoots = @(@($script:userDataRoots) + @(Get-UserDataRoots) | Sort-Object -Unique)
    $inventory = @()
    foreach ($root in $script:userDataRoots) {
        if (-not (Test-Path -LiteralPath $root)) { continue }
        $scanErrors = @()
        $files = @(Get-ChildItem -LiteralPath $root -File -Recurse -Force -ErrorAction SilentlyContinue -ErrorVariable scanErrors)
        foreach ($scanError in $scanErrors) { $inventory += [pscustomobject]@{ root = $root; error = $scanError.ToString() } }
        foreach ($file in $files) {
            $relative = $file.FullName.Substring($root.Length).TrimStart('\')
            $record = [ordered]@{ root = $root; relativePath = $relative; length = $file.Length; lastWriteTimeUtc = $file.LastWriteTimeUtc.ToString('o'); hash = $null; error = $null }
            try {
                $record.hash = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash
                if ($relative -match '(^|\\)logs(\\|$)' -or $file.Extension -in '.log', '.jsonl') {
                    $rootIndex = [Array]::IndexOf($script:userDataRoots, $root)
                    $destination = Join-Path $runDir ("$Name-logs\root-$rootIndex\$relative")
                    New-Item -ItemType Directory -Path (Split-Path -Parent $destination) -Force | Out-Null
                    Copy-Item -LiteralPath $file.FullName -Destination $destination
                }
            } catch { $record.error = $_.Exception.Message }
            $inventory += [pscustomobject]$record
        }
    }
    [ordered]@{ capturedAt = (Get-Date).ToString('o'); roots = $script:userDataRoots; files = $inventory } |
        ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $runDir "$Name-user-data.json") -Encoding UTF8
}

function Get-RegistryValue([string] $Path) {
    $item = Get-ItemProperty -LiteralPath $Path -ErrorAction SilentlyContinue
    if ($null -eq $item) { return $null }
    return $item
}

function Get-ProtocolSnapshot {
    $snapshot = [ordered]@{}
    foreach ($scheme in $schemes) {
        $hkcuPath = "HKCU:\Software\Classes\$scheme"
        $hkcrPath = "Registry::HKEY_CLASSES_ROOT\$scheme"
        $effectiveCommand = if (Test-Path -LiteralPath "$hkcrPath\shell\open\command") { (Get-Item -LiteralPath "$hkcrPath\shell\open\command").GetValue('') } else { $null }
        $snapshot[$scheme] = [ordered]@{
            hkcuExists = Test-Path -LiteralPath $hkcuPath
            hkcu = if (Test-Path -LiteralPath $hkcuPath) {
                $key = Get-Item -LiteralPath $hkcuPath
                [ordered]@{ default = $key.GetValue(''); urlProtocol = $key.GetValue('URL Protocol') }
            } else { $null }
            hkcuCommand = if (Test-Path -LiteralPath "$hkcuPath\shell\open\command") { (Get-Item -LiteralPath "$hkcuPath\shell\open\command").GetValue('') } else { $null }
            hkcrExists = Test-Path -LiteralPath $hkcrPath
            effectiveCommand = $effectiveCommand
            capabilities = Get-ItemProperty -LiteralPath "HKCU:\Software\Microsoft\Windows\Shell\Associations\UrlAssociations\$scheme\UserChoice" -ErrorAction SilentlyContinue | Select-Object ProgId, Hash
        }
    }
    return $snapshot
}

function Get-AppSnapshot {
    $uninstall = Get-RegistryValue $uninstallKeyPath
    $exe = Join-Path $installDir 'fluxdo.exe'
    [ordered]@{
        computerName = $env:COMPUTERNAME
        timestamp = (Get-Date).ToString('o')
        installDir = $installDir
        exeExists = Test-Path -LiteralPath $exe
        exeHash = if (Test-Path -LiteralPath $exe) { (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash } else { $null }
        exeVersion = if (Test-Path -LiteralPath $exe) { (Get-Item -LiteralPath $exe).VersionInfo.ProductVersion } else { $null }
        exeFileVersion = if (Test-Path -LiteralPath $exe) { (Get-Item -LiteralPath $exe).VersionInfo.FileVersion } else { $null }
        uninstall = if ($uninstall) { $uninstall | Select-Object DisplayName, DisplayVersion, InstallLocation, UninstallString, QuietUninstallString, Publisher } else { $null }
        protocols = Get-ProtocolSnapshot
        startMenuLinks = @(Get-ChildItem -LiteralPath "$env:ProgramData\Microsoft\Windows\Start Menu\Programs" -Filter '*.lnk' -Recurse -ErrorAction SilentlyContinue | ForEach-Object {
            $shell = New-Object -ComObject WScript.Shell
            $shortcut = $shell.CreateShortcut($_.FullName)
            [pscustomobject]@{ path = $_.FullName; target = $shortcut.TargetPath; arguments = $shortcut.Arguments }
        } | Where-Object { $_.target -like '*\FluxDO\fluxdo.exe' })
        userDataEvidence = 'See matching phase-user-data.json and phase-logs directory.'
    }
}

function Save-Snapshot([string] $Name) {
    $snapshot = Get-AppSnapshot
    $snapshot | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath (Join-Path $runDir "$Name.json") -Encoding UTF8
    foreach ($scheme in $schemes) {
        $nativePath = "HKCU\Software\Classes\$scheme"
        if (Test-Path -LiteralPath "HKCU:\Software\Classes\$scheme") {
            & reg.exe export $nativePath (Join-Path $runDir "$Name-$scheme.reg") /y | Out-File -LiteralPath (Join-Path $runDir "$Name-$scheme-export.txt") -Encoding utf8
            if ($LASTEXITCODE -ne 0) { throw "reg export failed for $scheme (exit $LASTEXITCODE)" }
        } else { 'Key absent' | Set-Content -LiteralPath (Join-Path $runDir "$Name-$scheme-export.txt") }
    }
    Save-UserData $Name
}

function Invoke-Installer([string] $Path, [string] $Phase) {
    $arguments = '/ALLUSERS /DIR="{0}" /SUPPRESSMSGBOXES /SP- /NORESTART /LOG="{1}"' -f $installDir, (Join-Path $runDir "$Phase-install.log")
    if ($Unattended) {
        $arguments += ' /VERYSILENT'
        $proc = Start-Process -FilePath $Path -ArgumentList $arguments -WindowStyle Hidden -PassThru
    } else { $proc = Start-Process -FilePath $Path -ArgumentList $arguments -Verb RunAs -PassThru }
    if ($ObserveUi) {
        Write-Host "Installer $Phase is running. Complete its UAC/GUI prompts, then return here. PID=$($proc.Id)"
    }
    if (-not $proc.WaitForExit(600000)) {
        Save-Screenshot "$Phase-installer-timeout"
        throw "$Phase installer did not exit within 10 minutes. Preserve the guest for diagnosis; do not continue."
    }
    $proc.Refresh()
    if ($proc.ExitCode -ne 0) { throw "$Phase installer exited with code $($proc.ExitCode); see $Phase-install.log" }
}

function Get-AppProcesses {
    @(Get-CimInstance Win32_Process -Filter "Name='fluxdo.exe'" | Select-Object ProcessId, ParentProcessId, ExecutablePath, CommandLine, CreationDate)
}

function Get-VisibleWindows {
    Get-Process -Name fluxdo -ErrorAction SilentlyContinue | ForEach-Object {
        [pscustomobject]@{ Id = $_.Id; MainWindowTitle = $_.MainWindowTitle; MainWindowHandle = $_.MainWindowHandle.ToInt64() }
    }
}

function Stop-App {
    Get-Process -Name fluxdo -ErrorAction SilentlyContinue | Stop-Process
    $deadline = (Get-Date).AddSeconds(25)
    while ((Get-AppProcesses).Count -gt 0 -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 250 }
    if ((Get-AppProcesses).Count -gt 0) { throw 'FluxDO did not exit; cannot establish a stopped-app baseline.' }
}

function Assert-RunningCandidate {
    $processes = @(Get-AppProcesses)
    $candidateExe = Join-Path $installDir 'fluxdo.exe'
    if ($processes.Count -eq 0) { throw 'Running-mode precondition failed: no candidate process exists.' }
    foreach ($process in $processes) {
        if ($process.ExecutablePath -ne $candidateExe) { throw "Unexpected FluxDO process path: $($process.ExecutablePath)" }
    }
    if (@(Get-VisibleWindows | Where-Object { $_.MainWindowHandle -ne 0 }).Count -eq 0) {
        throw 'Running-mode precondition failed: candidate has no visible main window.'
    }
}

function Invoke-ProtocolDispatch([string] $Scheme, [string] $Mode) {
    $before = @(Get-AppProcesses)
    if ($Mode -eq 'cold') {
        Stop-App
        $before = @()
    } else { Assert-RunningCandidate }
    $uri = if ($Scheme -eq 'discourse') { 'discourse://linux.do/t/-/1?f03=f04-upgrade' } else { 'fluxdo://topic/1?f03=f04-upgrade' }
    $startTime = Get-Date
    $source = "FluxLocProtocol-$PID-$Scheme-$Mode"
    Register-CimIndicationEvent -Query "SELECT * FROM Win32_ProcessStartTrace WHERE ProcessName = 'fluxdo.exe'" -SourceIdentifier $source | Out-Null
    $newProcesses = @()
    $samples = @()
    $dispatchError = $null
    try {
        Save-Screenshot "dispatch-$Mode-$Scheme-before"
        Start-Process -FilePath $uri -ErrorAction Stop
        $deadline = (Get-Date).AddSeconds($SettleSeconds)
        $nextSample = Get-Date
        while ((Get-Date) -lt $deadline) {
            foreach ($startEvent in @(Get-Event -SourceIdentifier $source -ErrorAction SilentlyContinue)) {
                $eventProcessId = [int]$startEvent.SourceEventArgs.NewEvent.ProcessID
                $processRecord = Get-CimInstance Win32_Process -Filter "ProcessId=$eventProcessId" -ErrorAction SilentlyContinue
                $newProcesses += [pscustomobject]@{
                    ProcessId = $eventProcessId
                    ParentProcessId = [int]$startEvent.SourceEventArgs.NewEvent.ParentProcessID
                    ObservedAt = (Get-Date).ToString('o')
                    ExecutablePath = if ($processRecord) { $processRecord.ExecutablePath } else { $null }
                    CommandLine = if ($processRecord) { $processRecord.CommandLine } else { $null }
                    ProcessExitedBeforeCapture = ($null -eq $processRecord)
                }
                Remove-Event -EventIdentifier $startEvent.EventIdentifier -ErrorAction SilentlyContinue
            }
            if ((Get-Date) -ge $nextSample) {
                $processes = @(Get-AppProcesses)
                $samples += [pscustomobject]@{
                    timestamp = (Get-Date).ToString('o')
                    processes = $processes
                    windows = @(Get-VisibleWindows)
                    tcpConnections = @(Get-NetTCPConnection -ErrorAction SilentlyContinue | Where-Object { $_.OwningProcess -in $processes.ProcessId } | Select-Object OwningProcess, State, RemoteAddress, RemotePort)
                }
                Save-Screenshot "dispatch-$Mode-$Scheme-sample-$($samples.Count)"
                $nextSample = (Get-Date).AddSeconds(5)
            }
            Start-Sleep -Milliseconds 250
        }
    } catch { $dispatchError = $_.Exception.Message }
    finally {
        Unregister-Event -SourceIdentifier $source -ErrorAction SilentlyContinue
        Get-Event -SourceIdentifier $source -ErrorAction SilentlyContinue | Remove-Event -ErrorAction SilentlyContinue
    }
    Save-Screenshot "dispatch-$Mode-$Scheme-after"
    Save-Snapshot "dispatch-$Mode-$Scheme-state"
    $record = [ordered]@{
        phase = $Mode
        scheme = $Scheme
        uri = $uri
        dispatchedAt = $startTime.ToString('o')
        observedUntil = (Get-Date).ToString('o')
        requestedSettleSeconds = $SettleSeconds
        error = $dispatchError
        samples = $samples
        protocols = Get-ProtocolSnapshot
        beforeProcesses = $before
        newlyCreatedProcesses = $newProcesses
        currentProcesses = Get-AppProcesses
        visibleWindows = @(Get-VisibleWindows)
        result = if ($newProcesses.Count) { 'new_process_observed' } else { 'no_new_process_observed' }
        behaviorVerdict = 'requires_screenshot_log_and_network_review'
    }
    # Start-Process on a URI launches the default handler but may normalize or reject URI punctuation;
    # capture the actual process command line and registry command alongside requested URI.
    $record | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $runDir "dispatch-$Mode-$Scheme.json") -Encoding UTF8
    if ($dispatchError) { throw "$Mode/$Scheme observation failed: $dispatchError" }
    if ($ObserveUi) {
        Write-Host "Inspect the visible FluxDO window for $uri; record whether it showed NodeLoc, old Linux.do content, or an error. Press Enter to continue."
        [void](Read-Host)
    }
}

Assert-Guest
if (-not (Test-Path -LiteralPath $OldInstaller)) { throw "Missing old installer: $OldInstaller" }
if (-not (Test-Path -LiteralPath $CandidateInstaller)) { throw "Missing candidate installer: $CandidateInstaller" }
if ((Get-FileHash -LiteralPath $CandidateInstaller -Algorithm SHA256).Hash -ne $expectedCandidateHash) { throw 'Candidate installer hash does not match the reviewed 0.2.31 artifact.' }
if ((Get-FileHash -LiteralPath $OldInstaller -Algorithm SHA256).Hash -ne $expectedOldHash) { throw 'Old installer hash does not match the reviewed 0.2.29 artifact.' }

New-Item -ItemType Directory -Path $runDir -Force | Out-Null
if (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'observations-template.md')) {
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'observations-template.md') -Destination (Join-Path $runDir 'observations.md')
} else {
    'Pending review: compare old baseline and all four dispatch screenshots, app logs, registry snapshots and network trace. No automatic claim of absence of Linux.do requests is made.' | Set-Content -LiteralPath (Join-Path $runDir 'observations.md') -Encoding UTF8
}
$meta = [ordered]@{
    scriptVersion = 2
    startedAt = (Get-Date).ToString('o')
    computerName = $env:COMPUTERNAME
    hardware = Get-CimInstance Win32_ComputerSystem | Select-Object Manufacturer, Model, HypervisorPresent
    powershellVersion = $PSVersionTable.PSVersion.ToString()
    oldInstallerHash = (Get-FileHash -LiteralPath $OldInstaller -Algorithm SHA256).Hash
    candidateInstallerHash = (Get-FileHash -LiteralPath $CandidateInstaller -Algorithm SHA256).Hash
    expectedCandidateExecutableHash = $expectedCandidateExeHash
    expectedAppId = $expectedOldAppId
    observeUi = [bool]$ObserveUi
    unattended = [bool]$Unattended
    settleSeconds = $SettleSeconds
    userName = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    sessionId = (Get-Process -Id $PID).SessionId
    behaviorVerdict = 'pending_review'
}
$meta | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $runDir 'run.json') -Encoding UTF8

try {
    # Validate guest is pristine. Do not clear keys or change UserChoice; stop instead.
    foreach ($scheme in $schemes) {
        if (Test-Path -LiteralPath "HKCU:\Software\Classes\$scheme") { throw "Guest is not pristine: HKCU protocol key '$scheme' already exists. Use a fresh VM snapshot." }
        if (Test-Path -LiteralPath "Registry::HKEY_CLASSES_ROOT\$scheme") { throw "Guest is not pristine: effective HKCR protocol '$scheme' already exists." }
        $choice = Get-ItemProperty -LiteralPath "HKCU:\Software\Microsoft\Windows\Shell\Associations\UrlAssociations\$scheme\UserChoice" -ErrorAction SilentlyContinue
        if ($choice) { throw "Guest has existing UserChoice for '$scheme'; use a fresh VM, do not alter handler choice." }
    }
    if (Test-Path -LiteralPath $uninstallKeyPath) { throw 'FluxDO AppId already installed. Use a clean guest snapshot.' }
    if (Test-Path -LiteralPath "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\$expectedOldAppId") { throw 'FluxDO already installed for this user. Use a clean guest snapshot.' }
    if (Test-Path -LiteralPath $installDir) { throw "Install directory already exists: $installDir. Use a clean guest snapshot." }
    Save-Snapshot 'host-before'

    Invoke-Installer -Path $OldInstaller -Phase 'old-0.2.29'
    if (-not (Test-Path -LiteralPath (Join-Path $installDir 'fluxdo.exe'))) { throw 'Old installer did not install into the expected common Program Files path.' }
    if ((Get-Item -LiteralPath (Join-Path $installDir 'fluxdo.exe')).VersionInfo.ProductVersion -notmatch '^0\.2\.29') { throw 'Installed old executable is not version 0.2.29.' }
    # Registration was performed by old client startup code, not the installer.
    Start-Process -FilePath (Join-Path $installDir 'fluxdo.exe')
    if ($ObserveUi) {
        Write-Host 'Let the old 0.2.29 client finish startup so its own code can register both schemes. Inspect the first-run GUI, then press Enter.'
        [void](Read-Host)
    } else {
        $registrationDeadline = (Get-Date).AddSeconds(90)
        while ((Get-Date) -lt $registrationDeadline) {
            if ((Test-Path -LiteralPath 'HKCU:\Software\Classes\discourse\shell\open\command') -and
                (Test-Path -LiteralPath 'HKCU:\Software\Classes\fluxdo\shell\open\command')) { break }
            Start-Sleep -Seconds 2
        }
    }
    foreach ($scheme in $schemes) {
        if (-not (Test-Path -LiteralPath "HKCU:\Software\Classes\$scheme\shell\open\command")) { throw "Old client failed to naturally create $scheme handler. Cannot proceed with upgrade test." }
        $command = (Get-Item -LiteralPath "HKCU:\Software\Classes\$scheme\shell\open\command").GetValue('')
        if ($command -notlike ('*"' + (Join-Path $installDir 'fluxdo.exe') + '"*')) { throw "Unexpected natural handler for ${scheme}: $command" }
    }
    if (-not (Test-Path -LiteralPath $uninstallKeyPath)) { throw 'Old installer did not create the expected HKLM AppId uninstall record.' }
    if ((Get-RegistryValue $uninstallKeyPath).DisplayVersion -notmatch '^0\.2\.29') { throw 'Old HKLM uninstall version is not 0.2.29.' }
    Start-Sleep -Seconds $SettleSeconds
    Save-Screenshot 'old-running-baseline'
    Save-Snapshot 'old-running-baseline'
    Stop-App
    Start-Sleep -Seconds 3
    Save-Snapshot 'old-installed'

    # 仅追踪升级及候选运行期；旧版日志另存，避免把旧版请求误判为候选行为。
    $traceFile = Join-Path $runDir 'network.etl'
    try {
        & netsh.exe trace start scenario=InternetClient capture=yes report=no persistent=no maxsize=128 tracefile=$traceFile | Out-File (Join-Path $runDir 'network-trace-start.txt')
        if ($LASTEXITCODE -eq 0) { $traceStarted = $true }
        else { "netsh trace start exited with code $LASTEXITCODE; see network-trace-start.txt" | Set-Content (Join-Path $runDir 'network-trace-unavailable.txt') }
    } catch { $_ | Out-File (Join-Path $runDir 'network-trace-unavailable.txt') }
    Save-Snapshot 'pre-upgrade'

    Invoke-Installer -Path $CandidateInstaller -Phase 'candidate-0.2.31'
    $candidateExe = Join-Path $installDir 'fluxdo.exe'
    if ((Get-FileHash -LiteralPath $candidateExe -Algorithm SHA256).Hash -ne $expectedCandidateExeHash) { throw 'Installed candidate executable hash mismatch.' }
    if ((Get-Item -LiteralPath $candidateExe).VersionInfo.FileVersion -notmatch '^0\.2\.31') { throw 'Installed candidate file version is not 0.2.31.' }
    $uninstallAfter = Get-RegistryValue $uninstallKeyPath
    if ($uninstallAfter.DisplayVersion -notmatch '^0\.2\.31') { throw "Uninstall display version did not update to 0.2.31: $($uninstallAfter.DisplayVersion)" }
    Save-Snapshot 'post-upgrade'

    foreach ($mode in @('cold', 'running')) {
        foreach ($scheme in $schemes) {
            if ($mode -eq 'running' -and (Get-AppProcesses).Count -eq 0) {
                Start-Process -FilePath $candidateExe
                Start-Sleep -Seconds $SettleSeconds
            }
            Invoke-ProtocolDispatch -Scheme $scheme -Mode $mode
        }
    }

    if ($ObserveUi) {
        Start-Process -FilePath $candidateExe
        Write-Host 'Check app logs and confirm there was no old Linux.do screen or old-site request in the upgraded candidate; capture observations in observations.md. Press Enter after checking.'
        [void](Read-Host)
    }
    $meta.finishedAt = (Get-Date).ToString('o')
    $meta.result = 'evidence_collected_review_required'
}
catch {
    $meta.finishedAt = (Get-Date).ToString('o')
    $meta.result = 'failed'
    $meta.error = $_.Exception.Message
    $_ | Out-String | Set-Content -LiteralPath (Join-Path $runDir 'failure.txt') -Encoding UTF8
    try { Save-Screenshot 'failure' } catch { $_ | Out-File (Join-Path $runDir 'failure-screenshot-error.txt') }
    throw
}
finally {
    if ($traceStarted) {
        try {
            & netsh.exe trace stop | Out-File (Join-Path $runDir 'network-trace-stop.txt')
            if ($LASTEXITCODE -ne 0) { throw "netsh trace stop exited with code $LASTEXITCODE" }
        } catch { $_ | Out-File (Join-Path $runDir 'network-trace-stop-error.txt') }
    }
    try { Save-Snapshot 'final-state' } catch { $_ | Out-File (Join-Path $runDir 'final-snapshot-error.txt') }
    $meta | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $runDir 'run.json') -Encoding UTF8
}

Write-Host "Evidence saved to $runDir"
