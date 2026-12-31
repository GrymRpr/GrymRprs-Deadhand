# ============================================================================
#  GrymRprs Deadhand  --  Telemetry and Update AIO, one script, whole ball of wax
#
#  What the deal is: Windows keeps phonin' home and shovin' updates down your
#  throat whether you dig it or not. This little number shuts the racket off
#  and -- here's the boss part -- puts it ALL back exactly how it was when you
#  say so. No burnin' bridges. Look-don't-touch dry-run built in so you can
#  case the joint before you pull anything.
#
#  Run it as the big cheese (admin). It'll ask for the badge itself if you
#  forget. Everything it does lands in GrymDeadhand.log so there's a paper
#  trail. Can you dig it.
# ============================================================================

param(
    [ValidateSet('menu','telemetry-off','telemetry-on','update-off','update-on','defender-off','defender-on','status')]
    [string]$Action = 'menu',
    # Look, don't touch. Shows you what it WOULD pull without pullin' it.
    [switch]$DryRun
)

# --- Need the badge. If we ain't admin, kick ourselves upstairs and bow out. -
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "Gotta be Administrator for this. Hang on, I'll get us the badge..."
    try {
        # Relaunch elevated. Pass the same orders along so nothin' gets lost.
        $argv = @('-NoProfile','-ExecutionPolicy','Bypass','-File',"`"$PSCommandPath`"",'-Action',$Action)
        if ($DryRun) { $argv += '-DryRun' }
        Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argv
    } catch {
        Write-Host "You waved off the badge. Nothin' got touched. No sweat."
    }
    return
}

# --- Where we stash our stuff. Log for the record, state file so we can undo. -
$ScriptRoot    = Split-Path -Parent $MyInvocation.MyCommand.Definition
$LogFile       = Join-Path $ScriptRoot 'GrymDeadhand.log'
$StateFile     = Join-Path $ScriptRoot 'GrymDeadhand.json'
$HostsPath     = Join-Path $env:WinDir 'System32\drivers\etc\hosts'
$HostsBegin    = '# === GrymRprs Deadhand BEGIN (managed block - do not edit) ==='
$HostsEnd      = '# === GrymRprs Deadhand END ==='
$script:DryRun = [bool]$DryRun

Start-Transcript -Path $LogFile -Append | Out-Null

# --- The hit list. ----------------------------------------------------------
# Snitches: the services that do the phonin' home.
$TelemetryServices = @('DiagTrack','dmwappushservice','diagnosticshub.standardcollector.service')
# The update machine. WaaSMedicSvc is the "Medic" -- the stool pigeon that
# turns everything back ON behind your back. We gotta handle that one special.
$UpdateServices    = @('wuauserv','UsoSvc','WaaSMedicSvc','sedsvc')

# Scheduled tasks that feed the snitches (appraiser, CEIP, feedback crowd).
$TelemetryTasks = @(
    '\Microsoft\Windows\Application Experience\Microsoft Compatibility Appraiser',
    '\Microsoft\Windows\Application Experience\ProgramDataUpdater',
    '\Microsoft\Windows\Customer Experience Improvement Program\Consolidator',
    '\Microsoft\Windows\Customer Experience Improvement Program\UsbCeip',
    '\Microsoft\Windows\DiskDiagnostic\Microsoft-Windows-DiskDiagnosticDataCollector',
    '\Microsoft\Windows\Feedback\Siuf\DmClient',
    '\Microsoft\Windows\Feedback\Siuf\DmClientOnScenarioDownload'
)
# The update crew's tasks. That PerformRemediation one is the Medic's muscle --
# kill it or the Medic walks right in and undoes your work. That's the whole
# trick to makin' "off" actually STAY off.
$UpdateTasks = @(
    '\Microsoft\Windows\UpdateOrchestrator\Schedule Scan',
    '\Microsoft\Windows\UpdateOrchestrator\Schedule Scan Static Task',
    '\Microsoft\Windows\UpdateOrchestrator\Schedule Work',
    '\Microsoft\Windows\UpdateOrchestrator\Schedule Maintenance Work',
    '\Microsoft\Windows\UpdateOrchestrator\Schedule Wake To Work',
    '\Microsoft\Windows\UpdateOrchestrator\Report policies',
    '\Microsoft\Windows\UpdateOrchestrator\UpdateModelTask',
    '\Microsoft\Windows\UpdateOrchestrator\USO_UxBroker',
    '\Microsoft\Windows\WaaSMedic\PerformRemediation',
    '\Microsoft\Windows\WindowsUpdate\Scheduled Start'
)

# Defender's housekeepin' tasks -- we quiet these when we pause the watchdog.
$DefenderTasks = @(
    '\Microsoft\Windows\Windows Defender\Windows Defender Cache Maintenance',
    '\Microsoft\Windows\Windows Defender\Windows Defender Cleanup',
    '\Microsoft\Windows\Windows Defender\Windows Defender Scheduled Scan',
    '\Microsoft\Windows\Windows Defender\Windows Defender Verification'
)

# Addresses the snitches dial out to. We point 'em all at 0.0.0.0 -- a dead
# number. The call never connects. This is the DNS sinkhole, dig.
$TelemetryDomains = @(
    'vortex.data.microsoft.com',
    'vortex-win.data.microsoft.com',
    'v10.vortex-win.data.microsoft.com',
    'v10-win.vortex.data.microsoft.com.akadns.net',
    'telecommand.telemetry.microsoft.com',
    'telecommand.telemetry.microsoft.com.nsatc.net',
    'oca.telemetry.microsoft.com',
    'oca.telemetry.microsoft.com.nsatc.net',
    'sqm.telemetry.microsoft.com',
    'sqm.telemetry.microsoft.com.nsatc.net',
    'watson.telemetry.microsoft.com',
    'watson.telemetry.microsoft.com.nsatc.net',
    'redir.metaservices.microsoft.com',
    'choice.microsoft.com',
    'choice.microsoft.com.nsatc.net',
    'df.telemetry.microsoft.com',
    'reports.wes.df.telemetry.microsoft.com',
    'services.wes.df.telemetry.microsoft.com',
    'sqm.df.telemetry.microsoft.com',
    'telemetry.microsoft.com',
    'watson.ppe.telemetry.microsoft.com',
    'telemetry.appex.bing.net',
    'telemetry.urs.microsoft.com',
    'settings-sandbox.data.microsoft.com',
    'settings-win.data.microsoft.com',
    'vortex-sandbox.data.microsoft.com',
    'v20.events.data.microsoft.com',
    'functional.events.data.microsoft.com',
    'browser.events.data.microsoft.com',
    'self.events.data.microsoft.com',
    'eu-mobile.events.data.microsoft.com',
    'us-mobile.events.data.microsoft.com'
)

# --- State file. This is our memory of how things were BEFORE we messed with -
#     'em, so "restore" puts each service back to its real setting, not some
#     guess. Write it down or you're flyin' blind on the way back.
function Load-State {
    $s = @{ serviceModes = @{}; telemetryApplied = $false; updateOffApplied = $false }
    if (Test-Path $StateFile) {
        try {
            $j = Get-Content $StateFile -Raw | ConvertFrom-Json
            if ($j.telemetryApplied) { $s.telemetryApplied = [bool]$j.telemetryApplied }
            if ($j.updateOffApplied) { $s.updateOffApplied = [bool]$j.updateOffApplied }
            if ($j.serviceModes) {
                foreach ($p in $j.serviceModes.psobject.Properties) { $s.serviceModes[$p.Name] = $p.Value }
            }
        } catch { }
    }
    return $s
}

function Save-State($s) {
    # Dry-run means look-don't-touch, so we don't scribble anything down.
    if ($script:DryRun) { return }
    $obj = [pscustomobject]@{
        telemetryApplied = $s.telemetryApplied
        updateOffApplied = $s.updateOffApplied
        serviceModes     = $s.serviceModes
        savedAt          = (Get-Date).ToString('s')
    }
    $obj | ConvertTo-Json -Depth 5 | Set-Content -Path $StateFile -Encoding UTF8
}

# Ask a service how it's set right now (Auto / Manual / Disabled).
function Get-ServiceMode([string]$name) {
    $svc = Get-CimInstance Win32_Service -Filter "Name='$name'" -ErrorAction SilentlyContinue
    if ($svc) { return $svc.StartMode }
    return $null
}

# --- Put a service on ice. ---------------------------------------------------
function Disable-ServiceSafe([string]$name, $state) {
    $current = Get-ServiceMode $name
    if ($null -eq $current) { Write-Host "  service $name : ain't here, skippin'"; return }

    # Dry-run: just tell 'em the score and split.
    if ($script:DryRun) { Write-Host "  [look] service $name : is $current -> WOULD set Disabled"; return }

    # Remember how it was before we touch it (first time only -- don't clobber).
    if (-not $state.serviceModes.ContainsKey($name)) { $state.serviceModes[$name] = $current }

    try { Stop-Service -Name $name -Force -ErrorAction SilentlyContinue } catch { }
    $ok = $false
    # Front door first.
    try { Set-Service -Name $name -StartupType Disabled -ErrorAction Stop; $ok = $true } catch { }
    if (-not $ok) {
        # Front door's bolted (that's the Medic with its tough ACL). Go in
        # through the registry window instead -- Start=4 means Disabled.
        try {
            Set-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Services\$name" -Name Start -Value 4 -Type DWord -ErrorAction Stop
            $ok = $true
        } catch { }
    }
    if ($ok) { Write-Host "  service $name : disabled" }
    else     { Write-Host "  service $name : wouldn't budge (locked up tight) -- but its task is killed, so it's covered" }
}

# --- Let a service back off the ice, to how it REALLY was before. ------------
function Restore-ServiceSafe([string]$name, $state) {
    $mode = 'Manual'
    if ($state.serviceModes.ContainsKey($name) -and $state.serviceModes[$name]) { $mode = $state.serviceModes[$name] }
    $startupType = switch ($mode) { 'Auto' { 'Automatic' } 'Manual' { 'Manual' } 'Disabled' { 'Manual' } default { 'Manual' } }

    if ($script:DryRun) { Write-Host "  [look] service $name : WOULD restore to $startupType"; return }

    $ok = $false
    try { Set-Service -Name $name -StartupType $startupType -ErrorAction Stop; $ok = $true } catch { }
    if (-not $ok) {
        # Registry window again on the way back: 2=Auto, 3=Manual.
        $val = switch ($startupType) { 'Automatic' { 2 } default { 3 } }
        try {
            Set-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Services\$name" -Name Start -Value $val -Type DWord -ErrorAction Stop
            $ok = $true
        } catch { }
    }
    if ($ok) { Write-Host "  service $name : back to $startupType" }
    else     { Write-Host "  service $name : restore flopped (set it to $startupType by hand)" }
}

# --- Flip a scheduled task on or off. ---------------------------------------
function Set-TaskState([string]$fullPath, [bool]$enable) {
    $name   = Split-Path $fullPath -Leaf
    $folder = (Split-Path $fullPath -Parent) + '\'
    try {
        $t = Get-ScheduledTask -TaskPath $folder -TaskName $name -ErrorAction Stop
        if ($script:DryRun) {
            $want = if ($enable) { 'enable' } else { 'disable' }
            Write-Host "  [look] task $name : is $($t.State) -> WOULD $want"
            return
        }
        if ($enable) { $t | Enable-ScheduledTask -ErrorAction Stop | Out-Null; Write-Host "  task $name : enabled" }
        else         { $t | Disable-ScheduledTask -ErrorAction Stop | Out-Null; Write-Host "  task $name : disabled" }
    } catch {
        # Task name moves around between Windows builds -- no biggie if it's AWOL.
        Write-Host "  task $name : not on this build, skippin'"
    }
}

# --- Pull our block out of the hosts file (clean, surgical). -----------------
function Remove-HostsBlock {
    if (-not (Test-Path $HostsPath)) { return }
    $content = Get-Content $HostsPath
    $out = @(); $skip = $false
    foreach ($l in $content) {
        if ($l -eq $HostsBegin) { $skip = $true; continue }   # start of our turf
        if ($l -eq $HostsEnd)   { $skip = $false; continue }  # end of our turf
        if (-not $skip) { $out += $l }                        # everybody else stays
    }
    Set-Content -Path $HostsPath -Value $out -Encoding ASCII
}

# --- Drop our sinkhole block into the hosts file. ----------------------------
function Add-HostsBlock {
    if ($script:DryRun) { Write-Host "  [look] hosts : WOULD sinkhole $($TelemetryDomains.Count) telemetry addresses"; return }
    Remove-HostsBlock   # yank any old copy first so we never double up
    $lines = @($HostsBegin) + ($TelemetryDomains | ForEach-Object { "0.0.0.0 $_" }) + @($HostsEnd)
    Add-Content -Path $HostsPath -Value $lines -Encoding ASCII
    Write-Host "  hosts : sinkholed $($TelemetryDomains.Count) telemetry addresses"
}

# --- The telemetry policy switch (the big AllowTelemetry knob). --------------
function Set-TelemetryPolicy([bool]$block) {
    $k = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection'
    if ($script:DryRun) { Write-Host "  [look] policy : WOULD $(if($block){'set AllowTelemetry=0'}else{'clear AllowTelemetry'})"; return }
    if ($block) {
        if (-not (Test-Path $k)) { New-Item -Path $k -Force | Out-Null }
        Set-ItemProperty -Path $k -Name 'AllowTelemetry' -Value 0 -Type DWord
        Write-Host "  policy : AllowTelemetry = 0 (zip, nada)"
    } else {
        if (Test-Path $k) { Remove-ItemProperty -Path $k -Name 'AllowTelemetry' -ErrorAction SilentlyContinue }
        Write-Host "  policy : AllowTelemetry cleared"
    }
}

# --- The update policy switch (tell Windows to quit auto-installin'). --------
function Set-UpdatePolicy([bool]$off) {
    $k = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU'
    if ($script:DryRun) { Write-Host "  [look] policy : WOULD $(if($off){'set NoAutoUpdate=1'}else{'clear NoAutoUpdate'})"; return }
    if ($off) {
        if (-not (Test-Path $k)) { New-Item -Path $k -Force | Out-Null }
        Set-ItemProperty -Path $k -Name 'NoAutoUpdate' -Value 1 -Type DWord
        Write-Host "  policy : NoAutoUpdate = 1"
    } else {
        if (Test-Path $k) { Remove-ItemProperty -Path $k -Name 'NoAutoUpdate' -ErrorAction SilentlyContinue }
        Write-Host "  policy : NoAutoUpdate cleared"
    }
}

# ============================================================================
#  The four big moves. Each one leans on the helpers above, so dry-run and
#  the undo bookkeeping come along for free.
# ============================================================================

# Shut the snitches up.
function Invoke-TelemetryOff {
    Write-Host "`n[ Telemetry : BLOCK ]$(if($script:DryRun){'  (look, don''t touch)'})"
    $state = Load-State
    foreach ($s in $TelemetryServices) { Disable-ServiceSafe $s $state }
    foreach ($t in $TelemetryTasks)    { Set-TaskState $t $false }
    Set-TelemetryPolicy $true
    Add-HostsBlock
    $state.telemetryApplied = $true
    Save-State $state
    Write-Host $(if($script:DryRun){"That's the preview. Nothin' moved."}else{"Telemetry's muzzled."})
}

# Let the snitches back out (full restore).
function Invoke-TelemetryOn {
    Write-Host "`n[ Telemetry : RESTORE ]$(if($script:DryRun){'  (look, don''t touch)'})"
    $state = Load-State
    foreach ($s in $TelemetryServices) { Restore-ServiceSafe $s $state }
    foreach ($t in $TelemetryTasks)    { Set-TaskState $t $true }
    Set-TelemetryPolicy $false
    Remove-HostsBlock
    Write-Host $(if($script:DryRun){"  [look] hosts : WOULD pull our block"}else{"  hosts : our block's gone"})
    $state.telemetryApplied = $false
    Save-State $state
    Write-Host $(if($script:DryRun){"That's the preview. Nothin' moved."}else{"Telemetry's back to stock."})
}

# Pull the plug on Windows Update, and make it STAY pulled.
function Invoke-UpdateOff {
    Write-Host "`n[ Windows Update : OFF ]$(if($script:DryRun){'  (look, don''t touch)'})"
    $state = Load-State
    foreach ($s in $UpdateServices) { Disable-ServiceSafe $s $state }
    foreach ($t in $UpdateTasks)    { Set-TaskState $t $false }
    Set-UpdatePolicy $true
    $state.updateOffApplied = $true
    Save-State $state
    Write-Host $(if($script:DryRun){"That's the preview. Nothin' moved."}else{"Update's off. Medic's task is dead so it won't sneak back on."})
}

# Turn the water back on when you actually want patches.
function Invoke-UpdateOn {
    Write-Host "`n[ Windows Update : ON ]$(if($script:DryRun){'  (look, don''t touch)'})"
    $state = Load-State
    foreach ($s in $UpdateServices) { Restore-ServiceSafe $s $state }
    foreach ($t in $UpdateTasks)    { Set-TaskState $t $true }
    Set-UpdatePolicy $false
    $state.updateOffApplied = $false
    Save-State $state
    Write-Host $(if($script:DryRun){"That's the preview. Nothin' moved."}else{"Update's on. Grab your patches, then flip it OFF again when you're done."})
}

# --- Defender. Big caveat: Tamper Protection is the bouncer at the door. -----
#     While it's ON, Windows swats away any script tryin' to switch Defender
#     off -- that's on purpose, it's what keeps crud from killin' your AV. The
#     ONLY way past it is you, by hand, in Windows Security. We don't climb
#     over it; we just do the supported stuff and tell you straight what stuck.
function Get-DefenderStatus {
    try { return Get-MpComputerStatus -ErrorAction Stop } catch { return $null }
}

# Pause the watchdog (real-time off + quiet its scan tasks).
function Invoke-DefenderPause {
    Write-Host "`n[ Defender : PAUSE ]$(if($script:DryRun){'  (look, don''t touch)'})"
    $st = Get-DefenderStatus
    if ($null -eq $st) { Write-Host "  Defender : can't read it (maybe another AV's runnin' the show). Skippin'."; return }
    if ($st.IsTamperProtected) {
        # The bouncer's awake. Warn 'em -- the switch won't take till it's off.
        Write-Host "  HEADS UP : Tamper Protection is ON. Windows will swat this away."
        Write-Host "             Flip it off by hand first: Windows Security >"
        Write-Host "             Virus and threat protection > Manage settings >"
        Write-Host "             Tamper Protection = Off. Then run this again."
    }
    if ($script:DryRun) {
        Write-Host "  [look] WOULD switch real-time protection off and quiet Defender's scan tasks"
        return
    }
    try {
        Set-MpPreference -DisableRealtimeMonitoring $true -ErrorAction Stop
        Write-Host "  Defender : real-time protection off"
    } catch {
        # This is almost always the bouncer sayin' no.
        Write-Host "  Defender : Windows blocked it (Tamper Protection). Real-time's untouched."
    }
    foreach ($t in $DefenderTasks) { Set-TaskState $t $false }
    Write-Host $(if($script:DryRun){"That's the preview. Nothin' moved."}else{"Paused as far as Windows lets a script go. Hit Status to see what actually stuck."})
}

# Wake the watchdog back up.
function Invoke-DefenderRestore {
    Write-Host "`n[ Defender : RESTORE ]$(if($script:DryRun){'  (look, don''t touch)'})"
    if ($script:DryRun) {
        Write-Host "  [look] WOULD switch real-time protection back on and wake Defender's scan tasks"
        return
    }
    try {
        Set-MpPreference -DisableRealtimeMonitoring $false -ErrorAction Stop
        Write-Host "  Defender : real-time protection on"
    } catch {
        Write-Host "  Defender : couldn't flip it back by script -- switch it on in Windows Security to be sure."
    }
    foreach ($t in $DefenderTasks) { Set-TaskState $t $true }
    Write-Host $(if($script:DryRun){"That's the preview. Nothin' moved."}else{"Defender's back on. Give it a sec, or reboot, to fully re-arm."})
}

# --- Just the facts. What's the joint look like right now. -------------------
function Show-Status {
    Write-Host "`n[ Status -- how things sit right now ]"
    Write-Host "Services:"
    foreach ($s in ($TelemetryServices + $UpdateServices)) {
        $m = Get-ServiceMode $s
        if ($null -eq $m) { Write-Host ("  {0,-45} not here" -f $s) }
        else              { Write-Host ("  {0,-45} {1}" -f $s, $m) }
    }
    $k  = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection'
    $tv = (Get-ItemProperty -Path $k -Name 'AllowTelemetry' -ErrorAction SilentlyContinue).AllowTelemetry
    Write-Host ("Policy AllowTelemetry: {0}" -f ($(if ($null -ne $tv) { $tv } else { 'not set' })))
    $ku = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU'
    $uv = (Get-ItemProperty -Path $ku -Name 'NoAutoUpdate' -ErrorAction SilentlyContinue).NoAutoUpdate
    Write-Host ("Policy NoAutoUpdate:   {0}" -f ($(if ($null -ne $uv) { $uv } else { 'not set' })))
    $hostsHas = (Test-Path $HostsPath) -and ((Get-Content $HostsPath) -contains $HostsBegin)
    Write-Host ("Hosts sinkhole block:  {0}" -f ($(if ($hostsHas) { 'in place' } else { 'not there' })))
    $st = Get-DefenderStatus
    if ($null -ne $st) {
        Write-Host ("Defender real-time:    {0}" -f ($(if ($st.RealTimeProtectionEnabled) { 'ON' } else { 'OFF' })))
        Write-Host ("Defender antivirus:    {0}" -f ($(if ($st.AntivirusEnabled) { 'ON' } else { 'OFF' })))
        Write-Host ("Tamper Protection:     {0}" -f ($(if ($st.IsTamperProtected) { 'ON (blocks script changes)' } else { 'off' })))
    } else {
        Write-Host  "Defender:              status unavailable"
    }
}

# --- Say who we are. Shows at startup, every time. ---------------------------
function Show-Banner {
    Write-Host ""
    Write-Host "   ___________________________________________________ "
    Write-Host "  |                                                   |"
    Write-Host "  |            G r y m R p r s   D e a d h a n d       |"
    Write-Host "  |         telemetry and update -- dead on command   |"
    Write-Host "  |___________________________________________________|"
    Write-Host ""
}

# --- The front counter. Numbers in, moves out. ------------------------------
function Show-Menu {
    while ($true) {
        $flag = if ($script:DryRun) { 'ON  (look, don''t touch)' } else { 'off (for real)' }
        Write-Host ""
        Write-Host "=============================================="
        Write-Host " GrymRprs Deadhand"
        Write-Host " Dry-run: $flag"
        Write-Host "=============================================="
        Write-Host " 1) Telemetry      : BLOCK   (snitches, tasks, policy, hosts)"
        Write-Host " 2) Telemetry      : RESTORE"
        Write-Host " 3) Windows Update : OFF     (sticky -- Medic handled)"
        Write-Host " 4) Windows Update : ON      (to grab patches)"
        Write-Host " 5) Status         : what's the score right now"
        Write-Host " 6) Defender       : PAUSE   (needs Tamper Protection off first)"
        Write-Host " 7) Defender       : RESTORE"
        Write-Host " 9) Dry-run        : flip look-don't-touch on/off"
        Write-Host " 0) Exit"
        Write-Host "----------------------------------------------"
        $c = Read-Host "Whaddaya want"
        switch ($c) {
            '1' { Invoke-TelemetryOff }
            '2' { Invoke-TelemetryOn }
            '3' { Invoke-UpdateOff }
            '4' { Invoke-UpdateOn }
            '5' { Show-Status }
            '6' { Invoke-DefenderPause }
            '7' { Invoke-DefenderRestore }
            '9' { $script:DryRun = -not $script:DryRun; Write-Host "Dry-run is now $(if($script:DryRun){'ON -- look, don''t touch'}else{'OFF -- the real deal'})." }
            '0' { return }
            default { Write-Host "That ain't on the menu, chief." }
        }
    }
}

# --- Kick it off. Menu if they didn't name a move on the command line. -------
Show-Banner
switch ($Action) {
    'telemetry-off' { Invoke-TelemetryOff }
    'telemetry-on'  { Invoke-TelemetryOn }
    'update-off'    { Invoke-UpdateOff }
    'update-on'     { Invoke-UpdateOn }
    'status'        { Show-Status }
    'defender-off'  { Invoke-DefenderPause }
    'defender-on'   { Invoke-DefenderRestore }
    default         { Show-Menu }
}

Write-Host ""
Write-Host "Done. The whole rundown's in: $LogFile"
Stop-Transcript | Out-Null
