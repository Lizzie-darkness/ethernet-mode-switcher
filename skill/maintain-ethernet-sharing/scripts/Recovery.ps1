[CmdletBinding()]
param(
    [ValidateSet('Status','Inspect','History','Install','Update','Pause','Resume','Remove')]
    [string]$Action = 'Status',
    [string]$SourceAdapter,
    [string]$TargetAdapter,
    [switch]$Apply
)
$ErrorActionPreference = 'Stop'
$taskName = 'EthernetModeSwitcher-WifiRecovery'
$key = 'HKLM:\SOFTWARE\EthernetModeSwitcherWifiRecovery'
$scriptFile = Join-Path $PSScriptRoot 'Monitor.ps1'
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)

function Resolve-Adapter($name,$media) {
    $matchesFound = @(Get-NetAdapter -Physical | Where-Object {
        [int]$_.NdisPhysicalMedium -in $media -and (!$name -or $_.Name -eq $name)
    })
    if ($matchesFound.Count -ne 1 -or [WildcardPattern]::ContainsWildcardCharacters($matchesFound[0].Name)) {
        throw 'Indica un adaptador fisico unico por tipo con -SourceAdapter y -TargetAdapter.'
    }
    return $matchesFound[0]
}

function Get-LocalConfig {
    $src = Resolve-Adapter $SourceAdapter @(1,9)
    $dst = Resolve-Adapter $TargetAdapter @(14)
    if ($src.Status -ne 'Up') { throw 'Conecta primero el Wi-Fi que deseas compartir.' }
    $wlan = Join-Path $env:SystemRoot 'System32\netsh.exe'
    $radio = & $wlan wlan show interfaces
    $ssids = @($radio | ForEach-Object { if ($_ -match '^\s*SSID\s*:\s*(.+)$') { $Matches[1].Trim() } })
    if ($ssids.Count -ne 1 -or !($radio -match ('^\s*[^:]+:\s*' + [regex]::Escape($src.InterfaceGuid.ToString().Trim('{}')) + '\s*$'))) {
        throw 'No se pudo identificar un solo Wi-Fi activo. Revisa permisos de ubicacion y adaptadores.'
    }
    $profile = $ssids[0]
    if ($src.Name -eq $dst.Name -or $profile -match '[\r\n]') { throw 'Revisa los adaptadores y el perfil.' }
    if ($profile -match '[*?"]' -or $src.Name -match '["/]' -or $dst.Name -match '["/]') { throw 'Nombre de red o interfaz no admitido.' }
    $profiles = & $wlan wlan show profiles "interface=$($src.Name)"
    if (!($profiles -cmatch ('^\s*[^:]+:\s*' + [regex]::Escape($profile) + '\s*$'))) {
        throw 'Guarda el perfil Wi-Fi con el mismo nombre que el SSID.'
    }
    [pscustomobject]@{Source=$src.Name; Target=$dst.Name; SourceId=$src.InterfaceGuid.ToString()
        TargetId=$dst.InterfaceGuid.ToString(); Profile=$profile}
}

function New-MonitorAction($config) {
    # Store data separately from code. SYSTEM never reads a user-editable file at runtime.
    $data = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(($config | ConvertTo-Json -Compress)))
    $body = Get-Content -LiteralPath $scriptFile -Encoding UTF8 -Raw
    # Leave room for longer adapter names in the Windows command line.
    $body = $body -replace '(?m)^[ \t]*#[^\r\n]*\r?\n','' -replace '(?m)^[ \t]+',''
    $command = '$settings = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String(''' + $data + ''')) | ConvertFrom-Json' +
        [Environment]::NewLine + '& {' + [Environment]::NewLine + $body + [Environment]::NewLine + '} -Config $settings'
    [void][scriptblock]::Create($command)
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
    if ($encoded.Length -gt 31000) { throw 'Monitor demasiado grande para la tarea.' }
    New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -WorkingDirectory "$env:SystemRoot\System32" -Argument "-NoLogo -NoProfile -NonInteractive -WindowStyle Hidden -EncodedCommand $encoded"
}

function Show-Status {
    $record = (Get-ItemProperty -LiteralPath $key -ErrorAction SilentlyContinue).State
    $result = [ordered]@{Administrator=$isAdmin; Monitor=if ($record) { $record | ConvertFrom-Json }; Task='RequiresAdmin'}
    if ($isAdmin) {
        $task = Get-ScheduledTask -TaskPath '\' | Where-Object TaskName -eq $taskName
        $result.Task = 'Absent'
        if ($task) {
            $info = $task | Get-ScheduledTaskInfo
            $result.Task = $task.State.ToString()
            $result.LastResult = $info.LastTaskResult
            $result.NextRun = $info.NextRunTime.ToString('s')
            $result.Version = $task.Description
        }
    }
    [pscustomobject]$result
}

if ($Action -eq 'Status') { Show-Status; return }
if ($Action -eq 'History') {
    (Get-ItemProperty -LiteralPath $key -ErrorAction SilentlyContinue).History
    return
}
if ($Action -eq 'Inspect') {
    $config = Get-LocalConfig
    $config | Select-Object Source,Target
    & $scriptFile -Config $config -Inspect
    if ($isAdmin -and (& $scriptFile -Config $config -CheckSharing)) { 'ICS ready' }
    return
}
if (!$Apply -or !$isAdmin) { throw 'Abre Windows PowerShell como administrador y confirma con -Apply.' }
$task = Get-ScheduledTask -TaskPath '\' | Where-Object TaskName -eq $taskName
if ($task -and ($task.Principal.UserId -notin 'SYSTEM','S-1-5-18' -or !(Test-Path $key))) { throw 'Conflicto de nombre. Revisa la tarea existente.' }
if ($Action -in 'Install','Update') {
    $legacy = @(Get-ScheduledTask -TaskPath '\' | Where-Object {
        $_.State -ne 'Disabled' -and $_.TaskName -match '(ICS-Supervision|WiFi-Recovery)$' -and
            $_.Actions.Arguments -match '(Ensure-.+ICS|Recover-.+WiFi)\.ps1'
    })
    if ($legacy) { throw 'Pausa los monitores anteriores de Wi-Fi e ICS antes de continuar.' }
    if ($Action -eq 'Update' -and (!$task -or $task.State -ne 'Disabled' -or
        ($task | Get-ScheduledTaskInfo).LastTaskResult -eq 267009)) {
        throw 'Pausa la tarea existente y espera a que termine antes de actualizar.'
    }
    $config = Get-LocalConfig
    if ($Action -eq 'Install' -and ($task -or (Test-Path $key))) { throw 'Ya existe un monitor. Revisa Status y retira la copia anterior antes de instalar.' }
    if ((& $scriptFile -Config $config -Inspect) -ne 'Online') { throw 'Comprueba Internet, SSID y DHCP del Wi-Fi.' }
    if (!(& $scriptFile -Config $config -CheckSharing)) { throw 'Verifica Share, cable, roles ICS y direccion privada antes de instalar.' }
    $actionSpec = New-MonitorAction $config
    $description = 'Ethernet Mode Switcher 2.2.2-r1 - Wi-Fi + ICS'
    if ($Action -eq 'Update') {
        # Update in place. Keep triggers, principal, pause state and incident history.
        $task.Actions = @($actionSpec)
        $task.Description = $description
        Set-ScheduledTask -InputObject $task | Out-Null
        $changed = Get-ScheduledTask -TaskPath '\' -TaskName $taskName
        if ($changed.Actions.Arguments -cne $actionSpec.Arguments -or $changed.State -ne 'Disabled') {
            throw 'Comprueba la tarea actualizada antes de reanudar.'
        }
        Show-Status
        return
    }
    $repeat = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 1)
    $boot = New-ScheduledTaskTrigger -AtStartup
    $options = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 3)
    New-Item -Path $key | Out-Null
    try {
        Register-ScheduledTask -TaskPath '\' -TaskName $taskName -Action $actionSpec -Trigger @($repeat,$boot) -Settings $options -User SYSTEM -RunLevel Highest -Description $description | Out-Null
    } catch {
        Remove-Item -LiteralPath $key -ErrorAction SilentlyContinue
        throw
    }
    Start-ScheduledTask -TaskPath '\' -TaskName $taskName
} else {
    if (!$task) { throw 'Tarea ausente. Revisa Status.' }
    switch ($Action) {
        'Pause' { $task | Disable-ScheduledTask | Out-Null }
        'Resume' { $task | Enable-ScheduledTask | Out-Null }
        'Remove' {
            if ($task.State -eq 'Running' -or ($task | Get-ScheduledTaskInfo).LastTaskResult -eq 267009) { throw 'Espera a que termine la comprobacion antes de retirar la tarea.' }
            $task | Unregister-ScheduledTask -Confirm:$false
            Remove-Item -LiteralPath $key
        }
    }
}
Show-Status
