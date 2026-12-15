# 에어풀 서버PC 공통 함수 (Windows PowerShell 5.1)
# 다른 스크립트가 맨 위에서 . "$PSScriptRoot\common.ps1" 로 불러 씁니다.

$ErrorActionPreference = 'Stop'

# 설정 파일(config.json)이 있는 폴더 = scripts 폴더의 상위 폴더
$script:AfRoot = Split-Path -Parent $PSScriptRoot
$script:AfLogDir = Join-Path $script:AfRoot 'logs'
$script:AfStateDir = Join-Path $script:AfRoot 'state'

# powercfg 설정 GUID (절전 하위 그룹)
$script:AfSubSleep = '238c9fa8-0aad-41ed-83f4-97be242c8f20'
$script:AfStandbyIdle = '29f6c1db-86da-48c5-9fdb-f2b67b1f44da'
$script:AfHibernateIdle = '9d7815a6-7ee4-497e-8888-515a05f02364'
$script:AfRtcWake = 'bd3b718a-0680-4d9d-8ab2-e1d2b4ac806d'

$script:AfUtf8NoBom = New-Object System.Text.UTF8Encoding($false)

function Get-AfConfig {
    $path = Join-Path $script:AfRoot 'config.json'
    if (-not (Test-Path -LiteralPath $path)) { throw "설정 파일이 없습니다: $path" }
    $raw = [System.IO.File]::ReadAllText($path, [System.Text.Encoding]::UTF8)
    return ($raw | ConvertFrom-Json)
}

function Get-AfProp {
    param($Object, [string]$Name, $Default = $null)
    if ($null -eq $Object) { return $Default }
    $p = $Object.PSObject.Properties[$Name]
    if ($null -eq $p -or $null -eq $p.Value) { return $Default }
    return $p.Value
}

function Write-AfLog {
    param([string]$Message, [string]$Name = 'power')
    if (-not (Test-Path -LiteralPath $script:AfLogDir)) {
        New-Item -ItemType Directory -Path $script:AfLogDir -Force | Out-Null
    }
    $file = Join-Path $script:AfLogDir ('{0}-{1}.log' -f $Name, (Get-Date -Format 'yyyy-MM'))
    $line = '{0}  {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
    [System.IO.File]::AppendAllText($file, $line + "`r`n", $script:AfUtf8NoBom)
    Write-Host $line
}

function Test-AfAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $p = New-Object Security.Principal.WindowsPrincipal($id)
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# "01:00" -> 오늘 01:00 (DateTime)
function ConvertTo-AfTime {
    param([string]$HHmm, [datetime]$Base = (Get-Date))
    $parts = $HHmm.Split(':')
    return $Base.Date.AddHours([int]$parts[0]).AddMinutes([int]$parts[1])
}

function ConvertTo-AfMinutes {
    param([string]$HHmm)
    $parts = $HHmm.Split(':')
    return ([int]$parts[0]) * 60 + [int]$parts[1]
}

# 지금 시각이 [시작, 끝) 구간 안인지 (자정을 넘는 구간도 처리)
function Test-AfInWindow {
    param([datetime]$Now, [int]$StartMinutes, [int]$EndMinutes)
    $m = $Now.Hour * 60 + $Now.Minute
    $s = (($StartMinutes % 1440) + 1440) % 1440
    $e = (($EndMinutes % 1440) + 1440) % 1440
    if ($s -le $e) { return ($m -ge $s -and $m -lt $e) }
    return ($m -ge $s -or $m -lt $e)
}

# 구글 드라이브의 "1.클로드 통합 폴더\서버PC_상태" 위치 찾기 (드라이브 문자가 PC마다 다름)
function Find-AfDriveStatusDir {
    param($Config, [switch]$Create)
    $folder = Get-AfProp $Config 'DriveStatusFolder' '서버PC_상태'
    foreach ($drv in [System.IO.DriveInfo]::GetDrives()) {
        try { if (-not $drv.IsReady) { continue } } catch { continue }
        foreach ($rel in @(Get-AfProp $Config 'DriveRootCandidates' @())) {
            $base = Join-Path $drv.RootDirectory.FullName $rel
            if (Test-Path -LiteralPath $base) {
                $dir = Join-Path $base $folder
                if ($Create -and -not (Test-Path -LiteralPath $dir)) {
                    New-Item -ItemType Directory -Path $dir -Force | Out-Null
                }
                return $dir
            }
        }
    }
    return $null
}

function Get-AfIdleMinutes {
    if (-not ('AfIdle' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class AfIdle {
    [StructLayout(LayoutKind.Sequential)]
    struct LASTINPUTINFO { public uint cbSize; public uint dwTime; }
    [DllImport("user32.dll")] static extern bool GetLastInputInfo(ref LASTINPUTINFO plii);
    [DllImport("kernel32.dll")] static extern uint GetTickCount();
    public static double IdleMinutes() {
        LASTINPUTINFO l = new LASTINPUTINFO();
        l.cbSize = (uint)Marshal.SizeOf(typeof(LASTINPUTINFO));
        if (!GetLastInputInfo(ref l)) return -1;
        uint diff = unchecked(GetTickCount() - l.dwTime);
        return diff / 60000.0;
    }
}
'@
    }
    return [AfIdle]::IdleMinutes()
}

function Get-AfPowerSetting {
    param([string]$Setting, [string]$Sub = $script:AfSubSleep)
    $out = (& powercfg.exe /q SCHEME_CURRENT $Sub $Setting 2>&1 | Out-String)
    $m = [regex]::Matches($out, '0x[0-9a-fA-F]{8}')
    if ($m.Count -ge 2) {
        return [pscustomobject]@{
            AC = [Convert]::ToInt64($m[$m.Count - 2].Value, 16)
            DC = [Convert]::ToInt64($m[$m.Count - 1].Value, 16)
        }
    }
    return $null
}

function Get-AfRegValue {
    param([string]$Path, [string]$Name)
    try {
        $item = Get-ItemProperty -LiteralPath $Path -Name $Name -ErrorAction Stop
        return $item.$Name
    } catch { return $null }
}

# 야간 종료를 보류하는 깃발 파일
#   PC:   C:\AirfullServer\HOLD (오늘 밤 1회), HOLD_ALWAYS (해제할 때까지)
#   드라이브: 서버PC_상태\종료보류.* (오늘 밤 1회), 종료보류_계속.* (해제할 때까지)
function Get-AfHoldFlags {
    param($Config)
    $flags = @()
    foreach ($pair in @(@('HOLD', $false), @('HOLD_ALWAYS', $true))) {
        $p = Join-Path $script:AfRoot $pair[0]
        if (Test-Path -LiteralPath $p) { $flags += [pscustomobject]@{ Path = $p; Persistent = $pair[1]; Where = 'PC' } }
    }
    $dir = Find-AfDriveStatusDir $Config
    if ($dir -and (Test-Path -LiteralPath $dir)) {
        foreach ($f in @(Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue)) {
            if ($f.BaseName -eq '종료보류') { $flags += [pscustomobject]@{ Path = $f.FullName; Persistent = $false; Where = '드라이브' } }
            elseif ($f.BaseName -eq '종료보류_계속') { $flags += [pscustomobject]@{ Path = $f.FullName; Persistent = $true; Where = '드라이브' } }
        }
    }
    return $flags
}

# 중요한 작업이 돌고 있는지 확인. 이유 목록을 돌려줍니다(비어 있으면 꺼도 됨).
function Get-AfBusyReasons {
    param($Config, [switch]$Quick)
    $reasons = @()

    $idleLimit = [double](Get-AfProp $Config 'IdleMinutes' 10)
    if ($idleLimit -gt 0) {
        try {
            $idle = Get-AfIdleMinutes
            if ($idle -ge 0 -and $idle -lt $idleLimit) {
                $reasons += ('누군가 PC를 쓰는 중 (마지막 입력 {0:N0}분 전)' -f $idle)
            }
        } catch { }
    }

    $procs = @(Get-CimInstance Win32_Process | Where-Object { $_.ProcessId -ne $PID } |
        Select-Object ProcessId, Name, CommandLine, ExecutablePath)

    foreach ($pat in @(Get-AfProp $Config 'AlwaysBusyPatterns' @())) {
        $hit = @($procs | Where-Object { ($_.Name -match $pat) -or ($_.CommandLine -and $_.CommandLine -match $pat) })
        if ($hit.Count -gt 0) { $reasons += ('작업 프로그램 실행 중: {0} ({1}개)' -f $hit[0].Name, $hit.Count) }
    }

    $cands = @()
    foreach ($pat in @(Get-AfProp $Config 'BusyIfActivePatterns' @())) {
        $cands += @($procs | Where-Object {
            (($_.Name -match $pat) -or ($_.CommandLine -and $_.CommandLine -match $pat)) -and
            -not ($_.CommandLine -and $_.CommandLine -match 'night_guard\.ps1|morning_check\.ps1|check\.ps1')
        })
    }
    $cands = @($cands | Sort-Object ProcessId -Unique)
    if ($cands.Count -gt 0) {
        $sample = [int](Get-AfProp $Config 'CpuSampleSeconds' 60)
        if ($Quick) { $sample = 10 }
        $limit = [double](Get-AfProp $Config 'CpuActiveSeconds' 5) * $sample / 60.0
        $before = @{}
        foreach ($c in $cands) {
            try { $p = Get-Process -Id $c.ProcessId -ErrorAction Stop; $before[[int]$c.ProcessId] = $p.TotalProcessorTime.TotalSeconds } catch { }
        }
        Start-Sleep -Seconds $sample
        $active = @{}
        foreach ($c in $cands) {
            $id = [int]$c.ProcessId
            if (-not $before.ContainsKey($id)) { continue }
            try {
                $p = Get-Process -Id $id -ErrorAction Stop
                $delta = $p.TotalProcessorTime.TotalSeconds - $before[$id]
                if ($delta -ge $limit) {
                    if (-not $active.ContainsKey($c.Name)) { $active[$c.Name] = 0.0 }
                    $active[$c.Name] += $delta
                }
            } catch { }
        }
        foreach ($k in $active.Keys) {
            $reasons += ('작업 중인 프로그램: {0} (최근 {1}초 동안 CPU {2:N1}초 사용)' -f $k, $sample, $active[$k])
        }
    }
    return $reasons
}

function Save-AfState {
    param([string]$Name, $Data)
    if (-not (Test-Path -LiteralPath $script:AfStateDir)) { New-Item -ItemType Directory -Path $script:AfStateDir -Force | Out-Null }
    $json = $Data | ConvertTo-Json -Depth 6
    [System.IO.File]::WriteAllText((Join-Path $script:AfStateDir "$Name.json"), $json, $script:AfUtf8NoBom)
}

function Read-AfState {
    param([string]$Name)
    $p = Join-Path $script:AfStateDir "$Name.json"
    if (-not (Test-Path -LiteralPath $p)) { return $null }
    try { return ([System.IO.File]::ReadAllText($p, [System.Text.Encoding]::UTF8) | ConvertFrom-Json) } catch { return $null }
}

# 상태 보고서(마크다운)를 PC와 구글 드라이브에 씁니다.
function Write-AfStatusReport {
    param($Config, [string]$Event = '')
    $night = Read-AfState 'last_night'
    $morning = Read-AfState 'last_morning'
    $os = Get-CimInstance Win32_OperatingSystem
    $boot = $os.LastBootUpTime
    $mode = Get-AfProp $Config 'PowerMode' 'Shutdown'
    $modeText = if ($mode -eq 'Hibernate') { '최대 절전 → Windows 깨우기 타이머' } else { '종료 → BIOS 자동 켜짐' }

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine("# 서버PC 상태 — $env:COMPUTERNAME")
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine(('갱신: {0} (자동 기록 — 직접 고치지 마세요)' -f (Get-Date -Format 'yyyy-MM-dd HH:mm')))
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine(('- 전원 일정: 매일 {0} 끄기 → {1} 켜기 ({2})' -f $Config.OffTime, $Config.OnTime, $modeText))
    [void]$sb.AppendLine(('- 마지막 부팅: {0}' -f $boot.ToString('yyyy-MM-dd HH:mm')))
    if ($Event) { [void]$sb.AppendLine("- 방금 일어난 일: $Event") }
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('## 지난밤 자동 종료')
    if ($night) {
        [void]$sb.AppendLine(('- {0} · {1}' -f $night.Time, $night.Result))
        foreach ($r in @($night.Reasons)) { if ($r) { [void]$sb.AppendLine("  - $r") } }
    } else { [void]$sb.AppendLine('- 기록 없음') }
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('## 아침 점검')
    if ($morning) {
        [void]$sb.AppendLine(('- {0} · 인터넷 {1}' -f $morning.Time, $morning.Network))
        [void]$sb.AppendLine('')
        [void]$sb.AppendLine('| 프로그램 | 상태 |')
        [void]$sb.AppendLine('|---|---|')
        foreach ($a in @($morning.Apps)) { [void]$sb.AppendLine(('| {0} | {1} |' -f $a.Name, $a.Status)) }
    } else { [void]$sb.AppendLine('- 기록 없음') }
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('## 오늘 밤 끄지 않게 하려면 (휴대폰에서도 가능)')
    [void]$sb.AppendLine('- 이 폴더에 이름이 `종료보류` 인 파일을 만드세요 → 오늘 밤 1회만 건너뜀 (확장자 상관없음)')
    [void]$sb.AppendLine('- `종료보류_계속` → 파일을 지울 때까지 계속 건너뜀')
    [void]$sb.AppendLine('- 사무실 PC 바탕화면의 「오늘밤 끄지 않기」를 눌러도 됩니다')
    $text = $sb.ToString()

    if (-not (Test-Path -LiteralPath $script:AfStateDir)) { New-Item -ItemType Directory -Path $script:AfStateDir -Force | Out-Null }
    [System.IO.File]::WriteAllText((Join-Path $script:AfStateDir 'status.md'), $text, $script:AfUtf8NoBom)

    try {
        $dir = Find-AfDriveStatusDir $Config -Create
        if ($dir) {
            [System.IO.File]::WriteAllText((Join-Path $dir ("서버PC_상태_{0}.md" -f $env:COMPUTERNAME)), $text, $script:AfUtf8NoBom)
            if ($Event) {
                $hist = Join-Path $dir ("서버PC_기록_{0}_{1}.md" -f $env:COMPUTERNAME, (Get-Date -Format 'yyyy-MM'))
                [System.IO.File]::AppendAllText($hist, ('- {0} {1}' -f (Get-Date -Format 'MM-dd HH:mm'), $Event) + "`n", $script:AfUtf8NoBom)
            }
        } else {
            Write-AfLog '구글 드라이브 폴더를 찾지 못해 상태 파일은 PC에만 저장했습니다.'
        }
    } catch {
        Write-AfLog ('구글 드라이브에 상태를 쓰지 못했습니다: ' + $_.Exception.Message)
    }
}

function Get-AfInteractiveUser {
    try {
        $ex = Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" | Select-Object -First 1
        if ($ex) {
            $o = Invoke-CimMethod -InputObject $ex -MethodName GetOwner
            if ($o.User) { return ('{0}\{1}' -f $o.Domain, $o.User) }
        }
    } catch { }
    return ('{0}\{1}' -f $env:USERDOMAIN, $env:USERNAME)
}

function Get-AfAppProcesses {
    param($App)
    $ps = @(Get-Process -Name $App.Process -ErrorAction SilentlyContinue)
    $match = Get-AfProp $App 'PathMatch' ''
    if ($match) {
        $ps = @($ps | Where-Object { $path = $null; try { $path = $_.Path } catch { }; ($null -eq $path) -or ($path -match $match) })
    }
    return $ps
}

# 크롬·엣지로 만든 "웹 앱" 바로가기(예: 시작 메뉴\Chrome 앱\Claude.lnk)는 진짜 앱이 아니므로 고르지 않음
$script:AfWebAppLinkPattern = '(?i)\\(Chrome|Edge|Microsoft Edge)\s*(앱|Apps)\\'

function Find-AfAppLauncher {
    param($App)
    foreach ($p in @(Get-AfProp $App 'Paths' @())) {
        $x = [Environment]::ExpandEnvironmentVariables($p)
        $found = @(Get-Item -Path $x -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
        if ($found.Count -gt 0) { return $found[0].FullName }
    }
    # 시작 메뉴 앱 목록(스토어 설치 앱 포함). 웹 앱(AppID에 _crx_)은 제외
    $startName = Get-AfProp $App 'StartAppName' ''
    if ($startName) {
        try {
            $sa = @(Get-StartApps -ErrorAction Stop | Where-Object { $_.Name -eq $startName -and $_.AppID -notmatch '_crx_' })
            if ($sa.Count -gt 0) { return ('shell:AppsFolder\' + $sa[0].AppID) }
        } catch { }
    }
    $name = Get-AfProp $App 'ShortcutName' ''
    if ($name) {
        $dirs = @(
            (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'),
            (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs')
        )
        $all = @()
        foreach ($d in $dirs) { if (Test-Path -LiteralPath $d) { $all += @(Get-ChildItem -LiteralPath $d -Filter '*.lnk' -Recurse -ErrorAction SilentlyContinue) } }
        $all = @($all | Where-Object { $_.FullName -notmatch $script:AfWebAppLinkPattern })
        $exact = @($all | Where-Object { $_.BaseName -eq $name })
        if ($exact.Count -gt 0) { return $exact[0].FullName }
        $like = @($all | Where-Object { $_.BaseName -like "*$name*" })
        if ($like.Count -gt 0) { return $like[0].FullName }
    }
    return $null
}

function Start-AfApp {
    param([string]$Launcher)
    if ($Launcher -like 'shell:*') {
        Start-Process -FilePath (Join-Path $env:SystemRoot 'explorer.exe') -ArgumentList $Launcher | Out-Null
    } else {
        Start-Process -FilePath $Launcher | Out-Null
    }
}

# 예약 작업 결과 코드 → 쉬운 말
function Get-AfTaskResultText {
    param([long]$Code)
    # 0x800710E0 같은 큰 값이 음수로 들어와도 같은 16진수로 비교되게 맞춤
    $hex = '{0:X}' -f ([uint32]($Code -band [long]4294967295))
    switch ($hex) {
        '0' { return '성공' }
        '1' { return '스크립트가 오류로 끝남(코드 1)' }
        '2' { return '파일·경로를 못 찾았거나 오류(코드 2)' }
        '41300' { return '대기 중' }
        '41301' { return '실행 중' }
        '41303' { return '아직 실행된 적 없음' }
        '41306' { return '중간에 멈춤' }
        '40010004' { return '강제로 끝남(종료·재시작 때 잘림)' }
        '800710E0' { return '실행 거부(조건·권한)' }
        '80070002' { return '실행 파일 없음' }
        '8007010B' { return '작업 폴더 없음' }
        default { return ('기타 코드 0x' + $hex) }
    }
}
