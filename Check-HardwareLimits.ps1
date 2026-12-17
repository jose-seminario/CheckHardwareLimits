<#
.SYNOPSIS
    Auditor interactivo de solo lectura para detectar cuellos de botella de BIOS y hardware en Windows 10/11.
.DESCRIPTION
    TECHMONSTER // AUDITOR DE BIOS & HARDWARE
    Script 100% de solo lectura (sin cambios en el Registro ni configuracion de Windows).
    Lee metricas reales en tiempo real mediante CIM/WMI, audita todos los ajustes clave
    de BIOS (RAM XMP/EXPO, CSM/UEFI, Above 4G Decoding, Resizable BAR/SAM, CPU PBO/Turbo Limits
    y Plan de Energia) y guarda 'bios_baseline.json' localmente para comparar Antes vs Despues.
#>

try {
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    $OutputEncoding = [System.Text.Encoding]::UTF8
} catch {}

$ErrorActionPreference = 'SilentlyContinue'

$ScriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }
$BaselinePath = Join-Path -Path $ScriptDir -ChildPath 'bios_baseline.json'
$LineWidth = 54
$Divider = ('=' * $LineWidth)
$SubDivider = ('-' * $LineWidth)
$BoxTop = '+' + ('-' * ($LineWidth - 2)) + '+'

#region Utilidades visuales e interactivas
function Test-InteractiveRawUI {
    try {
        if ($Host.Name -ne 'ConsoleHost') { return $false }
        $null = $Host.UI.RawUI.WindowSize
        $null = [Console]::KeyAvailable
        return $true
    } catch {
        return $false
    }
}

function Write-BoxLine {
    param(
        [string]$Text,
        [System.ConsoleColor]$Color = 'Cyan'
    )
    $pad = [math]::Max(0, $LineWidth - 4 - $Text.Length)
    Write-Host ('|  ' + $Text + (' ' * $pad) + '|') -ForegroundColor $Color
}

function Show-Header {
    param([string]$Subtitle = 'Solo Lectura | Tiempo Real | Win 10/11')
    Clear-Host
    Write-Host $BoxTop -ForegroundColor Cyan
    Write-BoxLine -Text 'TECHMONSTER // AUDITOR DE BIOS & HARDWARE' -Color Cyan
    Write-BoxLine -Text $Subtitle -Color DarkCyan
    Write-Host $BoxTop -ForegroundColor Cyan
}

function Show-ScanProgress {
    param([string]$Message = 'Escaneando hardware en tiempo real...')
    Write-Host ''
    Write-Host "  $Message" -ForegroundColor Yellow
    $steps = @('Placa/BIOS', 'Memoria RAM', 'CPU/Energia', 'Firmware UEFI', 'GPU/PCI BAR')
    $total = $steps.Count
    for ($i = 0; $i -lt $total; $i++) {
        $pct = [int]((($i + 1) / $total) * 100)
        $filled = [int]((($i + 1) / $total) * 20)
        $bar = ('#' * $filled) + ('.' * (20 - $filled))
        Write-Host ("`r  [{0}] {1,3}% - {2,-15}" -f $bar, $pct, $steps[$i]) -NoNewline -ForegroundColor Cyan
        Start-Sleep -Milliseconds 85
    }
    Write-Host ''
}

function Write-SectionTitle {
    param([string]$Title)
    Write-Host ''
    Write-Host "+-- $Title " -NoNewline -ForegroundColor Cyan
    $fillLen = [math]::Max(2, $LineWidth - 5 - $Title.Length)
    Write-Host ('-' * $fillLen) -ForegroundColor DarkCyan
}

function Write-StatusLine {
    param(
        [string]$Label,
        [string]$Value,
        [ValidateSet('OPTIMO', 'LIMITADO', 'INFO', 'MEJORA')]
        [string]$Status = 'INFO'
    )

    Write-Host ("  {0,-17}: " -f $Label) -NoNewline -ForegroundColor Gray
    Write-Host ("{0} " -f $Value) -NoNewline -ForegroundColor White

    switch ($Status) {
        'OPTIMO'   { Write-Host '[ÓPTIMO]' -ForegroundColor Green }
        'LIMITADO' { Write-Host '[LIMITADO]' -ForegroundColor Red }
        'MEJORA'   { Write-Host '[MEJORADO]' -ForegroundColor Green }
        default    { Write-Host '[INFO]' -ForegroundColor Yellow }
    }
}

function Wait-PostAction {
    Write-Host ''
    Write-Host $SubDivider -ForegroundColor DarkGray
    if (Test-InteractiveRawUI) {
        Write-Host '  [M] Volver al menú   |   [ENTER] Salir' -ForegroundColor Cyan
        while ($true) {
            $k = $Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown')
            if ($k.VirtualKeyCode -eq 13 -or $k.Character -eq 'q' -or $k.Character -eq 'Q' -or $k.VirtualKeyCode -eq 27) {
                return 'EXIT'
            }
            if ($k.Character -eq 'm' -or $k.Character -eq 'M') {
                return 'MENU'
            }
        }
    } else {
        $resp = (Read-Host '  Escribe M para menú o pulsa ENTER para salir').Trim().ToUpper()
        if ($resp -eq 'M') { return 'MENU' }
        return 'EXIT'
    }
}
#endregion

#region Recoleccion de Hardware en Tiempo Real (Solo Lectura)
function Convert-ToDecimalSafe {
    param($Value)
    try {
        if ($null -eq $Value) { return [decimal]0 }
        $str = [string]$Value
        if ($str -match '^0x([0-9a-fA-F]+)$') {
            return [decimal][Convert]::ToUInt64($Matches[1], 16)
        }
        return [decimal]$Value
    } catch {
        return [decimal]0
    }
}

function Get-BoardAndBiosInfo {
    $board = @(Get-CimInstance -ClassName Win32_BaseBoard -ErrorAction SilentlyContinue) | Select-Object -First 1
    $bios = @(Get-CimInstance -ClassName Win32_BIOS -ErrorAction SilentlyContinue) | Select-Object -First 1

    $boardName = 'No detectada'
    if ($null -ne $board) {
        $mfg = ([string]$board.Manufacturer).Trim()
        $prod = ([string]$board.Product).Trim()
        $combined = ("$mfg $prod" -replace '\s+', ' ').Trim()
        if ($combined) { $boardName = $combined }
    }

    $biosVer = 'N/D'
    if ($null -ne $bios -and $bios.SMBIOSBIOSVersion) {
        $biosVer = ([string]$bios.SMBIOSBIOSVersion).Trim()
    }

    return [PSCustomObject]@{
        BoardName   = $boardName
        BiosVersion = $biosVer
    }
}

function Get-RamAudit {
    $modules = @(Get-CimInstance -ClassName Win32_PhysicalMemory -ErrorAction SilentlyContinue)
    $count = $modules.Count

    if ($count -eq 0) {
        return [PSCustomObject]@{
            TotalGB       = 0
            ModuleCount   = 0
            ChannelMode   = 'No detectado'
            ChannelStatus = 'INFO'
            RamType       = 'Desconocido'
            ActiveMhz     = 0
            NominalMhz    = 0
            SpeedStatus   = 'INFO'
            NeedsXmpExpo  = $false
        }
    }

    $totalBytes = ($modules | Measure-Object -Property Capacity -Sum).Sum
    $totalGB = [math]::Round(($totalBytes / 1GB), 1)
    if ($totalGB -eq [math]::Floor($totalGB)) {
        $totalGB = [int]$totalGB
    }

    $activeList = @($modules | Where-Object { $_.ConfiguredClockSpeed -gt 0 } | ForEach-Object { [int]$_.ConfiguredClockSpeed })
    $nominalList = @($modules | Where-Object { $_.Speed -gt 0 } | ForEach-Object { [int]$_.Speed })

    $activeMhz = if ($activeList.Count -gt 0) { [int]($activeList | Measure-Object -Minimum).Minimum } else { 0 }
    $nominalMhz = if ($nominalList.Count -gt 0) { [int]($nominalList | Measure-Object -Minimum).Minimum } else { 0 }

    if ($activeMhz -eq 0 -and $nominalMhz -gt 0) {
        $activeMhz = $nominalMhz
    }

    $smbiosType = 0
    foreach ($m in $modules) {
        if ($m.SMBIOSMemoryType -gt 0) {
            $smbiosType = [int]$m.SMBIOSMemoryType
            break
        }
        if ($m.MemoryType -gt 0) {
            $smbiosType = [int]$m.MemoryType
        }
    }

    $ramType = switch ($smbiosType) {
        24 { 'DDR3' }
        26 { 'DDR4' }
        30 { 'LPDDR4' }
        34 { 'DDR5' }
        35 { 'LPDDR5' }
        default { 'Desconocido' }
    }

    $channelMode = switch ($count) {
        1 { 'Single Channel (1 módulo)' }
        2 { 'Dual Channel (2 módulos)' }
        3 { 'Asimétrico / Flex (3 módulos)' }
        4 { 'Dual / Quad Channel (4 módulos)' }
        default { "Multi-Canal ($count módulos)" }
    }
    $channelStatus = if ($count -eq 2 -or $count -ge 4) { 'OPTIMO' } elseif ($count -eq 1 -or $count -eq 3) { 'LIMITADO' } else { 'INFO' }

    $speedStatus = 'OPTIMO'
    $needsXmpExpo = $false

    if ($activeMhz -eq 0) {
        $speedStatus = 'INFO'
    } elseif ($ramType -eq 'DDR4' -and $activeMhz -le 2400) {
        $speedStatus = 'LIMITADO'
        $needsXmpExpo = $true
    } elseif ($ramType -eq 'DDR5' -and $activeMhz -le 4800) {
        $speedStatus = 'LIMITADO'
        $needsXmpExpo = $true
    } elseif ($ramType -eq 'Desconocido' -and $activeMhz -le 2400) {
        $speedStatus = 'LIMITADO'
        $needsXmpExpo = $true
    } elseif ($nominalMhz -gt 0 -and $activeMhz -lt $nominalMhz) {
        $speedStatus = 'LIMITADO'
        $needsXmpExpo = $true
    }

    return [PSCustomObject]@{
        TotalGB       = $totalGB
        ModuleCount   = $count
        ChannelMode   = $channelMode
        ChannelStatus = $channelStatus
        RamType       = $ramType
        ActiveMhz     = $activeMhz
        NominalMhz    = $nominalMhz
        SpeedStatus   = $speedStatus
        NeedsXmpExpo  = $needsXmpExpo
    }
}

function Get-CpuLiveTelemetry {
    param([int]$BaseMaxMhz = 0)

    $liveMhz = 0
    $cpuLoad = 0

    try {
        $perf = @(Get-CimInstance -ClassName Win32_PerfFormattedData_Counters_ProcessorInformation -Filter "Name = '_Total'" -ErrorAction SilentlyContinue) | Select-Object -First 1
        if ($null -ne $perf) {
            $cpuLoad = [int]$perf.PercentProcessorTime
            $pctPerf = [int]$perf.PercentProcessorPerformance
            $refFreq = if ($perf.ProcessorFrequency -gt 0) { [int]$perf.ProcessorFrequency } else { $BaseMaxMhz }
            if ($pctPerf -gt 0 -and $refFreq -gt 0) {
                $liveMhz = [int][math]::Round(($refFreq * ($pctPerf / 100.0)), 0)
            }
        }
    } catch {}

    if ($liveMhz -eq 0) {
        $cpuNow = @(Get-CimInstance -ClassName Win32_Processor -ErrorAction SilentlyContinue) | Select-Object -First 1
        if ($null -ne $cpuNow -and $cpuNow.CurrentClockSpeed -gt 0) {
            $liveMhz = [int]$cpuNow.CurrentClockSpeed
        }
        if ($null -ne $cpuNow -and $null -ne $cpuNow.LoadPercentage) {
            $cpuLoad = [int]$cpuNow.LoadPercentage
        }
    }

    return [PSCustomObject]@{
        LiveMhz = $liveMhz
        LoadPct = $cpuLoad
    }
}

function Get-ActivePowerPlan {
    $planName = 'No detectado'
    $planGuid = ''
    $powerStatus = 'INFO'

    try {
        $powerRaw = (& powercfg /getactivescheme 2>$null) -join ' '
        if ($powerRaw -match '([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})') {
            $planGuid = $Matches[1].ToLower()
        }
        if ($powerRaw -match '\((.+)\)\s*$') {
            $planName = $Matches[1].Trim()
        }

        $isPowerSaver = ($planGuid -eq 'a1841308-3541-4fab-bc81-f71556f20b4a') -or
                        ($planName -match 'Economizador|Power\s*saver|Ahorro')

        if ($planGuid -ne '' -or $planName -ne 'No detectado') {
            $powerStatus = if ($isPowerSaver) { 'LIMITADO' } else { 'OPTIMO' }
        }
    } catch {}

    return [PSCustomObject]@{
        PlanName    = $planName
        PlanGuid    = $planGuid
        PowerStatus = $powerStatus
    }
}

function Get-CpuAndPowerAudit {
    $cpus = @(Get-CimInstance -ClassName Win32_Processor -ErrorAction SilentlyContinue)
    $cpuName = 'No detectado'
    $brand = 'Otro'
    $cores = 0
    $threads = 0
    $maxMhz = 0

    if ($cpus.Count -gt 0) {
        $cpuName = ($cpus[0].Name -replace '\s+', ' ').Trim()
        $mfg = [string]$cpus[0].Manufacturer
        foreach ($c in $cpus) {
            $cores += [int]$c.NumberOfCores
            $threads += [int]$c.NumberOfLogicalProcessors
            if ([int]$c.MaxClockSpeed -gt $maxMhz) {
                $maxMhz = [int]$c.MaxClockSpeed
            }
        }

        if ($mfg -match 'AMD|AuthenticAMD' -or $cpuName -match 'AMD|Ryzen|Threadripper|Athlon|EPYC') {
            $brand = 'AMD'
        } elseif ($mfg -match 'Intel|GenuineIntel' -or $cpuName -match 'Intel|Core|Pentium|Celeron|Xeon') {
            $brand = 'Intel'
        }
    }

    $live = Get-CpuLiveTelemetry -BaseMaxMhz $maxMhz
    $power = Get-ActivePowerPlan

    return [PSCustomObject]@{
        Name        = $cpuName
        Brand       = $brand
        Cores       = $cores
        Threads     = $threads
        MaxClockMhz = $maxMhz
        LiveMhz     = $live.LiveMhz
        LoadPct     = $live.LoadPct
        PlanName    = $power.PlanName
        PlanGuid    = $power.PlanGuid
        PowerStatus = $power.PowerStatus
    }
}

function Get-BootAudit {
    $fwType = [string]$env:firmware_type
    $secureBoot = 'No disponible'

    try {
        $sb = Confirm-SecureBootUEFI -ErrorAction Stop
        $secureBoot = if ($sb) { 'Activado' } else { 'Desactivado' }
        if ([string]::IsNullOrWhiteSpace($fwType)) {
            $fwType = 'UEFI'
        }
    } catch {
        $secureBoot = 'No verificado (sin admin)'
    }

    if ([string]::IsNullOrWhiteSpace($fwType)) {
        $fwDisplay = 'Desconocido'
        $bootStatus = 'INFO'
    } elseif ($fwType -match 'UEFI') {
        $fwDisplay = 'UEFI'
        $bootStatus = 'OPTIMO'
    } else {
        $fwDisplay = 'Legacy / CSM'
        $bootStatus = 'LIMITADO'
    }

    return [PSCustomObject]@{
        FirmwareType = $fwDisplay
        SecureBoot   = $secureBoot
        Status       = $bootStatus
    }
}

function Get-NvidiaBar1MB {
    param([string]$GpuName = '')

    $candidates = @()
    $cmd = Get-Command -Name 'nvidia-smi.exe' -ErrorAction SilentlyContinue
    if ($null -ne $cmd -and $cmd.Source) { $candidates += $cmd.Source }
    $candidates += (Join-Path -Path $env:SystemRoot -ChildPath 'System32\nvidia-smi.exe')
    $candidates += (Join-Path -Path $env:ProgramFiles -ChildPath 'NVIDIA Corporation\NVSMI\nvidia-smi.exe')

    $exePath = $candidates | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -First 1
    if (-not $exePath) { return 0 }

    try {
        $raw = (& $exePath -q 2>$null) -join "`n"
        if (-not $raw) { return 0 }

        $sections = $raw -split '(?m)^GPU\s+[0-9a-fA-F:]+.*$'
        $bestBar = 0
        foreach ($sec in $sections) {
            if ($GpuName -and $sec -match 'Product Name\s*:\s*(.+)') {
                $prod = $Matches[1].Trim()
                if ($prod -and ($GpuName -notmatch [regex]::Escape($prod)) -and ($prod -notmatch [regex]::Escape($GpuName))) {
                    continue
                }
            }
            if ($sec -match 'BAR1 Memory Usage[\s\S]*?Total\s*:\s*(\d+)\s*MiB') {
                $val = [int]$Matches[1]
                if ($val -gt $bestBar) { $bestBar = $val }
            }
        }

        if ($bestBar -eq 0 -and $raw -match 'BAR1 Memory Usage[\s\S]*?Total\s*:\s*(\d+)\s*MiB') {
            $bestBar = [int]$Matches[1]
        }
        return $bestBar
    } catch {
        return 0
    }
}

function Get-GpuMaxPciBarMB {
    param(
        [string]$PnpDeviceId,
        [string]$GpuName = ''
    )

    if ([string]::IsNullOrWhiteSpace($PnpDeviceId)) { return 0 }

    if ($PnpDeviceId -match 'VEN_10DE') {
        $nvBar = Get-NvidiaBar1MB -GpuName $GpuName
        if ($nvBar -gt 0) { return $nvBar }
    }

    $maxBytes = [decimal]0
    $escapedId = $PnpDeviceId.Replace('\', '\\').Replace("'", "\'")

    try {
        $pnpEntity = @(Get-CimInstance -ClassName Win32_PnPEntity -Filter "PNPDeviceID = '$escapedId'" -ErrorAction SilentlyContinue) | Select-Object -First 1
        if ($null -ne $pnpEntity) {
            $memRanges = @(Get-CimAssociatedInstance -InputObject $pnpEntity -ResultClassName Win32_DeviceMemoryAddress -ErrorAction SilentlyContinue)
            foreach ($mem in $memRanges) {
                $start = Convert-ToDecimalSafe $mem.StartingAddress
                $end = Convert-ToDecimalSafe $mem.EndingAddress
                if ($end -ge $start -and $end -gt 0) {
                    $size = ($end - $start) + 1
                    if ($size -gt $maxBytes) {
                        $maxBytes = $size
                    }
                }
            }
        }
    } catch {}

    if ($maxBytes -gt 0) {
        return [math]::Round(($maxBytes / 1MB), 0)
    }
    return 0
}

function Get-GpuAudit {
    $controllers = @(Get-CimInstance -ClassName Win32_VideoController -ErrorAction SilentlyContinue)

    $physicalGpus = @($controllers | Where-Object {
        $_.Name -notmatch 'Microsoft Basic|Virtual|Parsec|TeamViewer|Citrix|Remote|Mirror|VNC|SpaceDesk'
    })
    if ($physicalGpus.Count -eq 0) {
        $physicalGpus = $controllers
    }

    if ($physicalGpus.Count -eq 0) {
        return [PSCustomObject]@{
            Name         = 'No detectada'
            IsIntegrated = $false
            MaxPciBarMB  = 0
            HasReBar     = $false
            Status       = 'INFO'
        }
    }

    $candidates = @()
    foreach ($gpu in $physicalGpus) {
        $gpuName = ([string]$gpu.Name).Trim()
        $barMB = Get-GpuMaxPciBarMB -PnpDeviceId $gpu.PNPDeviceID -GpuName $gpuName
        $isIntegratedName = ($gpuName -match 'UHD Graphics|HD Graphics|Iris|Radeon\(TM\) Graphics|^AMD Radeon Graphics$')
        $isDiscreteVendor = ($gpu.PNPDeviceID -match 'VEN_10DE') -or
                            ($gpu.PNPDeviceID -match 'VEN_1002' -and $gpuName -match '\b(RX|R9|R7|R5|VII|Pro|Vega|XT|XTX|Fury|FirePro|Instinct)\b') -or
                            ($gpu.PNPDeviceID -match 'VEN_8086' -and $gpuName -match '\bArc\b')
        $isIntegrated = $isIntegratedName -and (-not $isDiscreteVendor)
        $score = if ($isDiscreteVendor) { 1000000 + $barMB } elseif ($gpu.PNPDeviceID -match '^PCI\\') { 1000 + $barMB } else { $barMB }

        $candidates += [PSCustomObject]@{
            Name         = $gpuName
            PnpId        = [string]$gpu.PNPDeviceID
            IsIntegrated = $isIntegrated
            MaxPciBarMB  = [int]$barMB
            Score        = $score
        }
    }

    $primary = $candidates | Sort-Object -Property Score -Descending | Select-Object -First 1

    if ($primary.PnpId -notmatch '^PCI\\' -or $primary.MaxPciBarMB -eq 0) {
        return [PSCustomObject]@{
            Name         = $primary.Name
            IsIntegrated = $primary.IsIntegrated
            MaxPciBarMB  = [int]$primary.MaxPciBarMB
            HasReBar     = $false
            Status       = 'INFO'
        }
    }

    # Real Resizable BAR / SAM windows are >= 512 MB (avoids 256+32=288 MB combined MMIO false positives)
    $hasReBar = ($primary.MaxPciBarMB -ge 512)
    $status = if ($primary.IsIntegrated -and -not $hasReBar) {
        'INFO'
    } elseif ($hasReBar) {
        'OPTIMO'
    } else {
        'LIMITADO'
    }

    return [PSCustomObject]@{
        Name         = $primary.Name
        IsIntegrated = $primary.IsIntegrated
        MaxPciBarMB  = [int]$primary.MaxPciBarMB
        HasReBar     = $hasReBar
        Status       = $status
    }
}

function Get-FullHardwareAudit {
    return [PSCustomObject]@{
        Timestamp    = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
        ComputerName = $env:COMPUTERNAME
        Board        = Get-BoardAndBiosInfo
        Ram          = Get-RamAudit
        Cpu          = Get-CpuAndPowerAudit
        Boot         = Get-BootAudit
        Gpu          = Get-GpuAudit
    }
}
#endregion

#region Presentacion, Guia BIOS y Modos
function Show-AuditReport {
    param([PSCustomObject]$Audit)

    Write-Host "  Equipo: $($Audit.ComputerName) | BIOS: $($Audit.Board.BiosVersion)" -ForegroundColor DarkGray
    Write-Host "  Placa : $($Audit.Board.BoardName)" -ForegroundColor DarkGray

    # 1. MEMORIA RAM
    Write-SectionTitle '1. MEMORIA RAM'
    $ramTypeLabel = if ($Audit.Ram.RamType -ne 'Desconocido') { " ($($Audit.Ram.RamType))" } else { '' }
    Write-StatusLine -Label 'Capacidad Total' -Value "$($Audit.Ram.TotalGB) GB$ramTypeLabel" -Status 'INFO'

    $speedText = if ($Audit.Ram.ActiveMhz -gt 0) {
        if ($Audit.Ram.NominalMhz -gt 0 -and $Audit.Ram.NominalMhz -ne $Audit.Ram.ActiveMhz) {
            "$($Audit.Ram.ActiveMhz) MHz (Nom: $($Audit.Ram.NominalMhz) MHz)"
        } else {
            "$($Audit.Ram.ActiveMhz) MHz"
        }
    } else {
        'No reportada'
    }
    Write-StatusLine -Label 'Velocidad Activa' -Value $speedText -Status $Audit.Ram.SpeedStatus
    Write-StatusLine -Label 'Configuración' -Value $Audit.Ram.ChannelMode -Status $Audit.Ram.ChannelStatus

    # 2. GPU, CSM Y RESIZABLE BAR
    Write-SectionTitle '2. GPU, CSM Y RESIZABLE BAR'
    Write-Host "  GPU Principal    : $($Audit.Gpu.Name)" -ForegroundColor White
    Write-StatusLine -Label 'Arranque / CSM' -Value $Audit.Boot.FirmwareType -Status $Audit.Boot.Status
    if ($Audit.Gpu.Status -eq 'INFO') {
        $barDetail = if ($Audit.Gpu.IsIntegrated -and $Audit.Gpu.MaxPciBarMB -gt 0) {
            "Integrada (Bloque $($Audit.Gpu.MaxPciBarMB) MB)"
        } else {
            'No disponible / Integrada'
        }
        Write-StatusLine -Label 'Bloque VRAM PCI' -Value $barDetail -Status 'INFO'
    } elseif ($Audit.Gpu.HasReBar) {
        Write-StatusLine -Label 'Bloque VRAM PCI' -Value "$($Audit.Gpu.MaxPciBarMB) MB (ReBAR/SAM Activo)" -Status 'OPTIMO'
    } elseif ($Audit.Gpu.MaxPciBarMB -le 256) {
        Write-StatusLine -Label 'Bloque VRAM PCI' -Value "$($Audit.Gpu.MaxPciBarMB) MB (Capado a 256 MB)" -Status 'LIMITADO'
    } else {
        Write-StatusLine -Label 'Bloque VRAM PCI' -Value "Sin ReBAR/SAM (Ventana $($Audit.Gpu.MaxPciBarMB) MB)" -Status 'LIMITADO'
    }

    # 3. CPU Y POTENCIA
    Write-SectionTitle '3. PROCESADOR Y ENERGÍA'
    Write-Host "  CPU              : $($Audit.Cpu.Name)" -ForegroundColor White
    $liveStr = if ($Audit.Cpu.LiveMhz -gt 0) { "$($Audit.Cpu.LiveMhz) MHz en vivo ($($Audit.Cpu.LoadPct)% uso)" } else { 'N/D' }
    Write-StatusLine -Label 'Reloj en Vivo' -Value $liveStr -Status 'INFO'
    Write-StatusLine -Label 'Núcleos / Base' -Value "$($Audit.Cpu.Cores)C / $($Audit.Cpu.Threads)T | Base: $($Audit.Cpu.MaxClockMhz) MHz" -Status 'INFO'
    Write-StatusLine -Label 'Plan de Energía' -Value $Audit.Cpu.PlanName -Status $Audit.Cpu.PowerStatus
}

function Show-BiosRecommendations {
    param([PSCustomObject]$Audit)

    Write-SectionTitle "GUÍA BIOS PARA TU CPU ($($Audit.Cpu.Brand))"
    Write-Host '  Entra a la BIOS al encender con [Supr] o [F2]:' -ForegroundColor DarkGray

    $hasIssues = $false

    if ($Audit.Ram.NeedsXmpExpo) {
        $hasIssues = $true
        $profileName = if ($Audit.Cpu.Brand -eq 'AMD') { 'EXPO o DOCP' } else { 'XMP' }
        Write-Host "  [!] RAM limitada a $($Audit.Ram.ActiveMhz) MHz:" -ForegroundColor Red
        Write-Host "      -> Activa $profileName (sin tocar voltajes)." -ForegroundColor Yellow
    }

    if ($Audit.Ram.ChannelStatus -eq 'LIMITADO') {
        $hasIssues = $true
        Write-Host "  [!] $($Audit.Ram.ChannelMode):" -ForegroundColor Red
        Write-Host '      -> Usa 2 módulos en slots A2/B2 (Dual Channel).' -ForegroundColor Yellow
    }

    if ($Audit.Boot.Status -eq 'LIMITADO' -or $Audit.Gpu.Status -eq 'LIMITADO') {
        $hasIssues = $true
        $barTerm = if ($Audit.Cpu.Brand -eq 'AMD') { 'Resizable BAR / SAM' } else { 'Resizable BAR' }
        Write-Host '  [!] Freno de GPU / VRAM (256 MB o CSM):' -ForegroundColor Red
        Write-Host '      -> 1) Apaga CSM (Modo UEFI puro)' -ForegroundColor Yellow
        Write-Host '      -> 2) Enciende Above 4G Decoding' -ForegroundColor Yellow
        Write-Host "      -> 3) Activa $barTerm" -ForegroundColor Yellow
    }

    if ($Audit.Cpu.Brand -eq 'Intel') {
        Write-Host '  [*] Potencia CPU Intel (sin tocar voltajes):' -ForegroundColor Cyan
        Write-Host '      -> Libera Turbo Power Limits (PL1 / PL2).' -ForegroundColor White
    } elseif ($Audit.Cpu.Brand -eq 'AMD') {
        Write-Host '  [*] Potencia CPU AMD (sin tocar voltajes):' -ForegroundColor Cyan
        Write-Host '      -> Activa Precision Boost Overdrive (PBO).' -ForegroundColor White
    }

    if ($Audit.Cpu.PowerStatus -eq 'LIMITADO') {
        $hasIssues = $true
        Write-Host '  [!] Windows en plan Economizador:' -ForegroundColor Red
        Write-Host '      -> Cambia a "Equilibrado" o "Alto rendimiento".' -ForegroundColor Yellow
    }

    if (-not $hasIssues) {
        Write-Host '  [OK] Tu equipo no muestra frenos críticos de BIOS.' -ForegroundColor Green
    }

    Write-Host ''
    Write-Host '  [PASO FINAL] Guarda en la BIOS con [F10].' -ForegroundColor Cyan
    Write-Host '               Al volver, abre este script y elige [2].' -ForegroundColor Cyan
}

function Invoke-OptionBeforeBios {
    Show-Header 'Escaneando antes de entrar a BIOS'
    Show-ScanProgress 'Leyendo hardware en tiempo real...'

    $audit = Get-FullHardwareAudit

    Show-Header 'Diagnóstico Inicial (ANTES DE BIOS)'
    Show-AuditReport -Audit $audit
    Show-BiosRecommendations -Audit $audit

    Write-SectionTitle 'LÍNEA BASE GUARDADA'
    try {
        $audit | ConvertTo-Json -Depth 5 | Out-File -FilePath $BaselinePath -Encoding UTF8 -Force
        Write-Host '  [OK] Estado guardado en:' -ForegroundColor Green
        Write-Host "       $BaselinePath" -ForegroundColor Gray
    } catch {
        Write-Host '  [AVISO] No se pudo guardar bios_baseline.json aquí.' -ForegroundColor Yellow
    }
}

function Show-ComparisonItem {
    param(
        [string]$Label,
        [string]$BeforeText,
        [string]$AfterText,
        [bool]$Improved,
        [string]$AfterStatus = 'INFO',
        [string]$DeltaNote = ''
    )

    Write-Host "  $Label" -ForegroundColor Cyan
    Write-Host "    Antes  : $BeforeText" -ForegroundColor Gray
    if ($Improved) {
        $suffix = if ($DeltaNote) { " ($DeltaNote)" } else { '' }
        Write-Host "    Después: $AfterText$suffix [MEJORADO]" -ForegroundColor Green
    } elseif ($AfterStatus -eq 'OPTIMO') {
        Write-Host "    Después: $AfterText [ÓPTIMO]" -ForegroundColor DarkGreen
    } elseif ($AfterStatus -eq 'LIMITADO') {
        Write-Host "    Después: $AfterText [LIMITADO]" -ForegroundColor Red
    } else {
        Write-Host "    Después: $AfterText (Sin cambios)" -ForegroundColor Gray
    }
}

function Invoke-OptionAfterBios {
    Show-Header 'Verificando mejoras después de BIOS'

    if (-not (Test-Path -LiteralPath $BaselinePath)) {
        Write-SectionTitle 'FALTA ESTADO INICIAL'
        Write-Host '  [!] No se encontró "bios_baseline.json".' -ForegroundColor Red
        Write-Host '  Ejecuta primero la opción [1] ANTES DE LA BIOS' -ForegroundColor Yellow
        Write-Host '  para guardar el diagnóstico inicial.' -ForegroundColor Yellow
        return
    }

    try {
        $before = Get-Content -LiteralPath $BaselinePath -Raw -Encoding UTF8 | ConvertFrom-Json
    } catch {
        Write-Host '  [!] Error al leer bios_baseline.json. Ejecuta [1] otra vez.' -ForegroundColor Red
        return
    }

    Show-ScanProgress 'Re-evaluando hardware en tiempo real...'
    $after = Get-FullHardwareAudit

    Show-Header 'Comparativa: ANTES vs. DESPUÉS'
    Write-Host "  Antes : $($before.Timestamp)" -ForegroundColor DarkGray
    Write-Host "  Ahora : $($after.Timestamp)" -ForegroundColor DarkGray

    Write-SectionTitle 'RESULTADOS DESBLOQUEADOS'

    $improvements = 0

    # 1. RAM MHz
    $ramImproved = ([int]$after.Ram.ActiveMhz -gt [int]$before.Ram.ActiveMhz) -or
                   ($before.Ram.SpeedStatus -eq 'LIMITADO' -and $after.Ram.SpeedStatus -eq 'OPTIMO')
    if ($ramImproved) { $improvements++ }
    $mhzDiff = [int]$after.Ram.ActiveMhz - [int]$before.Ram.ActiveMhz
    $ramDelta = if ($mhzDiff -gt 0) { "+$mhzDiff MHz" } else { 'Perfil activado' }
    Show-ComparisonItem -Label 'Velocidad RAM (XMP / EXPO)' `
                        -BeforeText "$($before.Ram.ActiveMhz) MHz [$($before.Ram.SpeedStatus)]" `
                        -AfterText "$($after.Ram.ActiveMhz) MHz [$($after.Ram.SpeedStatus)]" `
                        -Improved $ramImproved `
                        -AfterStatus $after.Ram.SpeedStatus `
                        -DeltaNote $ramDelta

    # 2. Canal RAM
    $chanImproved = ($before.Ram.ChannelStatus -eq 'LIMITADO' -and $after.Ram.ChannelStatus -eq 'OPTIMO') -or
                    ([int]$after.Ram.ModuleCount -gt [int]$before.Ram.ModuleCount)
    if ($chanImproved) { $improvements++ }
    Show-ComparisonItem -Label 'Canal de RAM' `
                        -BeforeText "$($before.Ram.ChannelMode)" `
                        -AfterText "$($after.Ram.ChannelMode)" `
                        -Improved $chanImproved `
                        -AfterStatus $after.Ram.ChannelStatus `
                        -DeltaNote 'Canal ampliado'

    # 3. Resizable BAR / SAM
    $rebarImproved = (-not [bool]$before.Gpu.HasReBar) -and ([bool]$after.Gpu.HasReBar)
    if ($rebarImproved) { $improvements++ }
    $beforeBarTxt = if ($before.Gpu.Status -eq 'INFO') { 'N/D / Integrada' } elseif ($before.Gpu.HasReBar) { "Activo ($($before.Gpu.MaxPciBarMB) MB)" } else { "Capado ($($before.Gpu.MaxPciBarMB) MB)" }
    $afterBarTxt = if ($after.Gpu.Status -eq 'INFO') { 'N/D / Integrada' } elseif ($after.Gpu.HasReBar) { "Activo ($($after.Gpu.MaxPciBarMB) MB)" } else { "Capado ($($after.Gpu.MaxPciBarMB) MB)" }
    Show-ComparisonItem -Label 'Resizable BAR / SAM' `
                        -BeforeText $beforeBarTxt `
                        -AfterText $afterBarTxt `
                        -Improved $rebarImproved `
                        -AfterStatus $after.Gpu.Status `
                        -DeltaNote 'Desbloqueado'

    # 4. Modo UEFI (sin CSM)
    $uefiImproved = ($before.Boot.Status -eq 'LIMITADO') -and ($after.Boot.Status -eq 'OPTIMO')
    if ($uefiImproved) { $improvements++ }
    Show-ComparisonItem -Label 'Arranque (UEFI / CSM)' `
                        -BeforeText "$($before.Boot.FirmwareType)" `
                        -AfterText "$($after.Boot.FirmwareType)" `
                        -Improved $uefiImproved `
                        -AfterStatus $after.Boot.Status `
                        -DeltaNote 'CSM apagado'

    # 5. Plan de Energia
    $powerImproved = ($before.Cpu.PowerStatus -eq 'LIMITADO') -and ($after.Cpu.PowerStatus -eq 'OPTIMO')
    if ($powerImproved) { $improvements++ }
    Show-ComparisonItem -Label 'Plan de Energía Windows' `
                        -BeforeText "$($before.Cpu.PlanName)" `
                        -AfterText "$($after.Cpu.PlanName)" `
                        -Improved $powerImproved `
                        -AfterStatus $after.Cpu.PowerStatus `
                        -DeltaNote 'Plan óptimo'

    # 6. CPU en Vivo
    $beforeLive = if ($null -ne $before.Cpu.LiveMhz -and [int]$before.Cpu.LiveMhz -gt 0) { "$($before.Cpu.LiveMhz) MHz" } else { "$($before.Cpu.MaxClockMhz) MHz" }
    $afterLive = if ($after.Cpu.LiveMhz -gt 0) { "$($after.Cpu.LiveMhz) MHz" } else { "$($after.Cpu.MaxClockMhz) MHz" }
    $cpuBaseImproved = ([int]$after.Cpu.MaxClockMhz -gt [int]$before.Cpu.MaxClockMhz)
    Show-ComparisonItem -Label 'CPU Frecuencia (En Vivo / Base)' `
                        -BeforeText "$beforeLive (Base: $($before.Cpu.MaxClockMhz) MHz)" `
                        -AfterText "$afterLive (Base: $($after.Cpu.MaxClockMhz) MHz)" `
                        -Improved $cpuBaseImproved `
                        -AfterStatus 'INFO'

    Write-SectionTitle 'RESUMEN FINAL'
    if ($improvements -gt 0) {
        Write-Host "  [OK] $improvements mejora(s) confirmada(s) tras configurar BIOS." -ForegroundColor Green
    } else {
        Write-Host '  [!] Sin cambios frente al baseline inicial.' -ForegroundColor Yellow
        Write-Host '      Revisa si guardaste cambios en la BIOS con [F10].' -ForegroundColor Gray
    }
}

function Invoke-OptionLiveMonitor {
    $isRaw = Test-InteractiveRawUI
    $baseAudit = Get-FullHardwareAudit
    $ramNow = $baseAudit.Ram
    $gpuNow = $baseAudit.Gpu
    $bootNow = $baseAudit.Boot
    $iterations = if ($isRaw) { 999999 } else { 2 }

    try {
        if ($isRaw) { [Console]::CursorVisible = $false }
        Clear-Host
        $monitorTop = if ($isRaw) { [Console]::WindowTop } else { 0 }

        for ($iter = 0; $iter -lt $iterations; $iter++) {
            $liveCpu = Get-CpuLiveTelemetry -BaseMaxMhz $baseAudit.Cpu.MaxClockMhz
            $powerNow = Get-ActivePowerPlan

            try {
                if ($isRaw) { [Console]::SetCursorPosition(0, $monitorTop) } else { Clear-Host }
            } catch {
                Clear-Host
                $monitorTop = if ($isRaw) { [Console]::WindowTop } else { 0 }
            }

            Write-Host $BoxTop -ForegroundColor Cyan
            Write-BoxLine -Text 'TECHMONSTER // MONITOR EN TIEMPO REAL' -Color Cyan
            $ts = (Get-Date).ToString('HH:mm:ss')
            Write-BoxLine -Text "Hora: $ts  |  Solo Lectura en Vivo" -Color DarkCyan
            Write-Host $BoxTop -ForegroundColor Cyan
            Write-Host ''

            # Barra dinamica CPU
            $pctBar = [math]::Min(20, [math]::Max(0, [int]($liveCpu.LoadPct / 5)))
            $cpuBar = ('|' * $pctBar) + ('.' * (20 - $pctBar))
            Write-Host '  [CPU EN VIVO]' -ForegroundColor Cyan
            Write-Host ("  Modelo : {0}" -f $baseAudit.Cpu.Name) -ForegroundColor White
            Write-Host ("  Reloj  : {0,4} MHz  (Base: {1} MHz)      " -f $liveCpu.LiveMhz, $baseAudit.Cpu.MaxClockMhz) -ForegroundColor Green
            Write-Host ("  Carga  : [{0}] {1,3}%          " -f $cpuBar, $liveCpu.LoadPct) -ForegroundColor Yellow
            Write-Host ("  Plan   : {0,-32}" -f $powerNow.PlanName) -ForegroundColor $(if ($powerNow.PowerStatus -eq 'LIMITADO') { 'Red' } else { 'Green' })
            Write-Host ''

            Write-Host '  [MEMORIA RAM]' -ForegroundColor Cyan
            Write-Host ("  Estado : {0} GB {1} @ {2} MHz [{3}]   " -f $ramNow.TotalGB, $ramNow.RamType, $ramNow.ActiveMhz, $ramNow.SpeedStatus) -ForegroundColor $(if ($ramNow.SpeedStatus -eq 'LIMITADO') { 'Red' } else { 'Green' })
            Write-Host ("  Canal  : {0,-34}" -f $ramNow.ChannelMode) -ForegroundColor $(if ($ramNow.ChannelStatus -eq 'LIMITADO') { 'Red' } else { 'Green' })
            Write-Host ''

            Write-Host '  [GPU / ARRANQUE]' -ForegroundColor Cyan
            Write-Host ("  GPU    : {0,-38}" -f $gpuNow.Name) -ForegroundColor White
            $barShow = if ($gpuNow.Status -eq 'INFO') { "Integrada ($($gpuNow.MaxPciBarMB) MB)" } elseif ($gpuNow.HasReBar) { "ReBAR ACTIVO ($($gpuNow.MaxPciBarMB) MB)" } else { "ReBAR INACTIVO ($($gpuNow.MaxPciBarMB) MB)" }
            Write-Host ("  PCI    : {0,-38}" -f $barShow) -ForegroundColor $(if ($gpuNow.Status -eq 'LIMITADO') { 'Red' } elseif ($gpuNow.Status -eq 'OPTIMO') { 'Green' } else { 'Yellow' })
            Write-Host ("  Boot   : {0,-38}" -f $bootNow.FirmwareType) -ForegroundColor $(if ($bootNow.Status -eq 'LIMITADO') { 'Red' } else { 'Green' })
            Write-Host ''
            Write-Host $SubDivider -ForegroundColor DarkGray
            Write-Host '  Refrescando cada 1s... Pulsa cualquier tecla para volver' -ForegroundColor Cyan

            if ($isRaw) {
                for ($w = 0; $w -lt 9; $w++) {
                    if ([Console]::KeyAvailable) {
                        $null = [Console]::ReadKey($true)
                        return
                    }
                    Start-Sleep -Milliseconds 100
                }
            } else {
                Start-Sleep -Milliseconds 600
            }
        }
    } finally {
        if ($isRaw) {
            try { [Console]::CursorVisible = $true } catch {}
        }
    }
}
#endregion

#region Menu Interactivo Principal
function Show-InteractiveMenu {
    $options = @(
        [PSCustomObject]@{ Key = '1'; Title = '[1] ANTES DE LA BIOS';  Desc = 'Auditar frenos y guardar baseline' }
        [PSCustomObject]@{ Key = '2'; Title = '[2] DESPUÉS DE LA BIOS'; Desc = 'Comparar mejoras ANTES vs DESPUÉS' }
        [PSCustomObject]@{ Key = '3'; Title = '[3] MONITOR EN VIVO';    Desc = 'Ver CPU, RAM y ReBAR en tiempo real' }
        [PSCustomObject]@{ Key = 'Q'; Title = '[Q] SALIR';              Desc = 'Cerrar auditor de hardware' }
    )

    $hasBaseline = Test-Path -LiteralPath $BaselinePath
    $baselineText = if ($hasBaseline) { 'Baseline detectado: bios_baseline.json (Listo para [2])' } else { 'Sin baseline previo: ejecuta [1] antes de ir a BIOS' }

    if (-not (Test-InteractiveRawUI)) {
        Show-Header
        Write-Host "  $baselineText" -ForegroundColor $(if ($hasBaseline) { 'Green' } else { 'Yellow' })
        Write-Host ''
        foreach ($opt in $options) {
            Write-Host "  $($opt.Title)" -ForegroundColor Cyan
            Write-Host "      $($opt.Desc)" -ForegroundColor Gray
        }
        Write-Host ''
        Write-Host $SubDivider -ForegroundColor DarkGray
        while ($true) {
            $pick = (Read-Host '  Elige una opción (1 / 2 / 3 / Q)').Trim().ToUpper()
            if ($pick -in @('1', '2', '3', 'Q')) { return $pick }
            Write-Host '  Opción inválida. Escribe 1, 2, 3 o Q.' -ForegroundColor Yellow
        }
    }

    $selected = 0
    try {
        [Console]::CursorVisible = $false
        Show-Header
        Write-Host "  $baselineText" -ForegroundColor $(if ($hasBaseline) { 'Green' } else { 'Yellow' })
        Write-Host '  Usa Flechas [Arriba/Abajo] + [ENTER] o tecla [1/2/3/Q]' -ForegroundColor DarkGray
        Write-Host ''
        $menuTop = [Console]::CursorTop

        while ($true) {
            try {
                [Console]::SetCursorPosition(0, $menuTop)
            } catch {
                Show-Header
                $menuTop = [Console]::CursorTop
            }

            for ($i = 0; $i -lt $options.Count; $i++) {
                $opt = $options[$i]
                $isSel = ($i -eq $selected)
                $pointer = if ($isSel) { ' >> ' } else { '    ' }
                $fgTitle = if ($isSel) { 'Black' } else { 'Cyan' }
                $bgTitle = if ($isSel) { 'Cyan' } else { [Console]::BackgroundColor }
                $fgDesc = if ($isSel) { 'White' } else { 'DarkGray' }

                Write-Host $pointer -NoNewline -ForegroundColor Green
                $lineTitle = ("{0,-46}" -f $opt.Title)
                if ($isSel) {
                    Write-Host $lineTitle -ForegroundColor $fgTitle -BackgroundColor $bgTitle
                } else {
                    Write-Host $lineTitle -ForegroundColor Cyan
                }
                Write-Host ("       {0,-45}" -f $opt.Desc) -ForegroundColor $fgDesc
                Write-Host ''
            }

            Write-Host $SubDivider -ForegroundColor DarkGray

            $key = $Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown')
            switch ($key.VirtualKeyCode) {
                38 { $selected = if ($selected -gt 0) { $selected - 1 } else { $options.Count - 1 } } # Up
                40 { $selected = if ($selected -lt ($options.Count - 1)) { $selected + 1 } else { 0 } } # Down
                13 { return $options[$selected].Key } # Enter
                27 { return 'Q' } # Esc
                default {
                    $ch = ([string]$key.Character).ToUpper()
                    if ($ch -in @('1', '2', '3', 'Q')) { return $ch }
                }
            }
        }
    } finally {
        try { [Console]::CursorVisible = $true } catch {}
    }
}

try {
    while ($true) {
        $choice = Show-InteractiveMenu
        switch ($choice) {
            '1' {
                Invoke-OptionBeforeBios
                if ((Wait-PostAction) -eq 'EXIT') { return }
            }
            '2' {
                Invoke-OptionAfterBios
                if ((Wait-PostAction) -eq 'EXIT') { return }
            }
            '3' {
                Invoke-OptionLiveMonitor
            }
            'Q' {
                Clear-Host
                return
            }
        }
    }
} catch {
    Write-Host ''
    Write-Host "  [ERROR] $($_.Exception.Message)" -ForegroundColor Red
    try { Read-Host '  Pulsa ENTER para cerrar' | Out-Null } catch {}
    exit 1
}
#endregion
