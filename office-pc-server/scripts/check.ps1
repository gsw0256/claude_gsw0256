# 에어풀 서버PC 점검 (읽기 전용 — 아무것도 바꾸지 않고, 재부팅·종료하지 않습니다)
# 결과를 키트 폴더의 「점검결과」 폴더에 텍스트로 저장합니다.
# 키트가 구글 드라이브에 있으면 결과도 드라이브로 올라가서 Claude가 읽을 수 있습니다.

. "$PSScriptRoot\common.ps1"
$ErrorActionPreference = 'Continue'
$cfg = Get-AfConfig
$sb = New-Object System.Text.StringBuilder
$warn = New-Object System.Collections.Generic.List[string]

function Add-Line([string]$t = '') { [void]$sb.AppendLine($t) }
function Add-Head([string]$t) { Add-Line ''; Add-Line ('■ ' + $t); Add-Line ('-' * 60) }
function Add-Warn([string]$t) { $warn.Add($t); Add-Line ('  ⚠ ' + $t) }
function Try-Run([scriptblock]$b) { try { & $b } catch { Add-Line ('  (확인 실패: ' + $_.Exception.Message + ')') } }

$isAdmin = Test-AfAdmin
Add-Line ('에어풀 서버PC 점검 결과 — {0}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm'))
Add-Line ('PC 이름: {0} / 사용자: {1} / 관리자 권한 실행: {2}' -f $env:COMPUTERNAME, (Get-AfInteractiveUser), $isAdmin)
Add-Line ('목표: 매일 {0} 끄기 → {1} 켜기 (설정 방식: {2})' -f $cfg.OffTime, $cfg.OnTime, $cfg.PowerMode)

# 1. 하드웨어·BIOS
Add-Head '1. 하드웨어 · BIOS'
$boardMaker = ''
Try-Run {
    $cs = Get-CimInstance Win32_ComputerSystem
    $bb = Get-CimInstance Win32_BaseBoard
    $bi = Get-CimInstance Win32_BIOS
    $os = Get-CimInstance Win32_OperatingSystem
    $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    $script:boardMaker = [string]$bb.Manufacturer
    $type = switch ([int]$cs.PCSystemType) { 1 { '데스크톱' } 2 { '노트북' } 3 { '워크스테이션' } default { "기타($($cs.PCSystemType))" } }
    Add-Line ('  제조사/모델 : {0} / {1} ({2})' -f $cs.Manufacturer, $cs.Model, $type)
    Add-Line ('  메인보드    : {0} {1}' -f $bb.Manufacturer, $bb.Product)
    Add-Line ('  BIOS        : {0} {1} ({2})' -f $bi.Manufacturer, $bi.SMBIOSBIOSVersion, $(if ($bi.ReleaseDate) { $bi.ReleaseDate.ToString('yyyy-MM-dd') } else { '날짜 모름' }))
    $fw = Get-AfRegValue 'HKLM:\SYSTEM\CurrentControlSet\Control' 'PEFirmwareType'
    Add-Line ('  펌웨어 방식 : {0}' -f $(if ($fw -eq 2) { 'UEFI' } elseif ($fw -eq 1) { 'Legacy BIOS' } else { '모름' }))
    Add-Line ('  CPU / 메모리: {0} / {1:N0} GB' -f $cpu.Name.Trim(), ($cs.TotalPhysicalMemory / 1GB))
    Add-Line ('  Windows     : {0} {1} (빌드 {2})' -f $os.Caption, $os.Version, $os.BuildNumber)
    Add-Line ('  마지막 부팅 : {0} (켜진 지 {1:N1}일)' -f $os.LastBootUpTime.ToString('yyyy-MM-dd HH:mm'), ((Get-Date) - $os.LastBootUpTime).TotalDays)
    if ([int]$cs.PCSystemType -eq 2) { Add-Warn '노트북으로 보입니다. 덮개를 닫으면 절전될 수 있어 서버용으로는 덮개 동작 설정이 필요합니다.' }
    if ($os.Caption -match 'Home') { Add-Warn 'Windows Home 판입니다. 원격 데스크톱(RDP) 서버 기능이 없어 원격 작업은 크롬 원격 데스크톱 등을 써야 합니다.' }
}
$hint = switch -Regex ($boardMaker) {
    'ASUS'               { 'ASUS: Advanced → APM Configuration → 「Power On By RTC」 Enabled, ErP Ready Disabled, 「Restore AC Power Loss」 Power On' }
    'Gigabyte|GIGA'      { 'GIGABYTE: Settings → Platform Power → 「ErP」 Disabled, 「Resume by Alarm」 Enabled, 「AC BACK」 Always On' }
    'Micro-Star|MSI'     { 'MSI: Settings → Advanced → Power Management(ErP Disabled, Restore after AC Power Loss) / Wake Up Event Setup → 「Resume By RTC Alarm」 Enabled' }
    'ASRock'             { 'ASRock: Advanced → ACPI Configuration → 「RTC Alarm Power On」 Enabled, 「Restore on AC/Power Loss」 Power On' }
    'Dell'               { 'Dell: Power Management → 「Auto On Time」 Everyday 06:00, 「Deep Sleep Control」 Disabled, 「AC Recovery」 Power On' }
    'HP|Hewlett'         { 'HP: Advanced → BIOS Power-On(요일·시각 지정), Power Management → 「After Power Loss」 Power On' }
    'LENOVO'             { 'Lenovo: Power → Automatic Power On → 「Wake Up on Alarm」 Daily Event 06:00, 「After Power Loss」 Power On' }
    'Samsung|SAMSUNG'    { '삼성: Advanced → 「Power On by RTC」(있는 경우), 「AC Power Recovery」 On' }
    default              { '메뉴 이름은 보드마다 다릅니다. 「RTC」「Alarm」「Power On」「Wake」가 들어간 항목을 찾고, ErP/EuP는 Disabled로 두세요.' }
}
Add-Line ('  BIOS 메뉴 위치(대략): ' + $hint)

# 2. 전원 기능
Add-Head '2. 전원 기능 (절전·최대 절전·깨우기)'
Try-Run {
    $a = (& powercfg.exe /a 2>&1 | Out-String).Trim()
    Add-Line '  [powercfg /a — 이 PC가 지원하는 절전 상태]'
    foreach ($l in ($a -split "`r?`n")) { Add-Line ('    ' + $l) }
}
Try-Run {
    $hib = Get-AfRegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' 'HibernateEnabled'
    $fast = Get-AfRegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' 'HiberbootEnabled'
    Add-Line ('  최대 절전 사용 : {0}' -f $(if ($hib -eq 1) { '켜짐' } elseif ($hib -eq 0) { '꺼짐' } else { '모름' }))
    Add-Line ('  빠른 시작      : {0}' -f $(if ($fast -eq 1) { '켜짐' } elseif ($fast -eq 0) { '꺼짐' } else { '모름' }))
    if ($cfg.PowerMode -eq 'Shutdown' -and $fast -eq 1) { Add-Line '    → 설치 시 빠른 시작을 끕니다(매일 완전 재시작·BIOS 자동 켜짐 안정성).' }
    $scheme = (& powercfg.exe /getactivescheme 2>&1 | Out-String).Trim()
    Add-Line ('  전원 관리 옵션 : ' + $scheme)
    $st = Get-AfPowerSetting $script:AfStandbyIdle
    $hi = Get-AfPowerSetting $script:AfHibernateIdle
    $rw = Get-AfPowerSetting $script:AfRtcWake
    if ($st) { Add-Line ('  절전 진입(전원 연결 시)     : {0}' -f $(if ($st.AC -eq 0) { '안 함' } else { '{0}분 후' -f [math]::Round($st.AC / 60) })) ; if ($st.AC -ne 0) { Add-Warn '켜져 있어야 할 시간에 자동 절전이 걸립니다. 설치 시 "안 함"으로 바꿉니다.' } }
    if ($hi) { Add-Line ('  최대 절전 진입(전원 연결 시): {0}' -f $(if ($hi.AC -eq 0) { '안 함' } else { '{0}분 후' -f [math]::Round($hi.AC / 60) })) }
    if ($rw) { Add-Line ('  깨우기 타이머 허용          : {0}' -f $(switch ([int]$rw.AC) { 0 { '사용 안 함' } 1 { '사용' } 2 { '중요한 타이머만' } default { $rw.AC } })) }
}
Try-Run {
    $wt = (& powercfg.exe /waketimers 2>&1 | Out-String).Trim()
    Add-Line '  [현재 깨우기 타이머]'
    foreach ($l in ($wt -split "`r?`n")) { Add-Line ('    ' + $l) }
    $lw = (& powercfg.exe /lastwake 2>&1 | Out-String).Trim()
    Add-Line '  [마지막으로 깨운 원인]'
    foreach ($l in ($lw -split "`r?`n")) { Add-Line ('    ' + $l) }
    $armed = (& powercfg.exe /devicequery wake_armed 2>&1 | Out-String).Trim()
    Add-Line '  [PC를 깨울 수 있게 설정된 장치]'
    foreach ($l in ($armed -split "`r?`n")) { Add-Line ('    ' + $l) }
}

# 3. 최근 켜짐·꺼짐 기록
Add-Head '3. 최근 14일 켜짐·꺼짐 기록 (평소 사용 패턴)'
Try-Run {
    $ev = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; Id = 6005, 6006, 6008, 1074, 41, 42, 1; StartTime = (Get-Date).AddDays(-14) } -MaxEvents 300 -ErrorAction Stop |
        Where-Object { $_.Id -ne 1 -or $_.ProviderName -eq 'Microsoft-Windows-Power-Troubleshooter' } |
        Where-Object { $_.Id -ne 42 -or $_.ProviderName -eq 'Microsoft-Windows-Kernel-Power' } |
        Select-Object -First 60)
    foreach ($e in $ev) {
        $kind = switch ($e.Id) { 6005 { '켜짐(부팅)' } 6006 { '정상 종료' } 6008 { '비정상 종료' } 1074 { '종료/재시작 요청' } 41 { '전원 끊김·강제 종료' } 42 { '절전 진입' } 1 { '절전에서 깨어남' } }
        $detail = ''
        if ($e.Id -eq 1074) { $detail = ' — ' + (($e.Message -split "`r?`n")[0]) }
        Add-Line ('  {0}  {1}{2}' -f $e.TimeCreated.ToString('MM-dd HH:mm'), $kind, $detail)
    }
    if ($ev.Count -eq 0) { Add-Line '  기록 없음' }
    if (@($ev | Where-Object { $_.Id -eq 41 -or $_.Id -eq 6008 }).Count -gt 0) { Add-Warn '최근 비정상 종료(정전·강제 종료) 기록이 있습니다. BIOS 「정전 후 자동 켜짐」 설정을 권장합니다.' }
}

# 4. 예약 작업 (Microsoft 기본 작업 제외)
Add-Head ('4. 예약 작업 — 꺼지는 시간({0}~{1})과 겹치는지' -f $cfg.OffTime, $cfg.OnTime)
$offMin = ConvertTo-AfMinutes $cfg.OffTime
$onMin = ConvertTo-AfMinutes $cfg.OnTime
$conflictPatterns = @(Get-AfProp $cfg 'ConflictingTaskPatterns' @())
$okResults = @('0', '41300', '41301', '41303')
Try-Run {
    $tasks = @(Get-ScheduledTask | Where-Object { $_.TaskPath -notlike '\Microsoft\*' } | Sort-Object TaskPath, TaskName)
    if ($tasks.Count -eq 0) { Add-Line '  (사용자 예약 작업 없음)' }
    foreach ($t in $tasks) {
        $info = $null
        try { $info = $t | Get-ScheduledTaskInfo -ErrorAction Stop } catch { }
        Add-Line ('  ▶ {0}{1}  [{2}]' -f $t.TaskPath, $t.TaskName, $t.State)
        $conflict = $false
        foreach ($tr in @($t.Triggers)) {
            if ($null -eq $tr) { continue }
            $cls = $tr.CimClass.CimClassName -replace '^MSFT_Task', '' -replace 'Trigger$', ''
            $when = ''
            if ($tr.StartBoundary -match 'T(\d\d):(\d\d)') {
                $when = "$($Matches[1]):$($Matches[2])"
                $m = [int]$Matches[1] * 60 + [int]$Matches[2]
                if ($cls -in @('Daily', 'Weekly', 'Time', '') -and (Test-AfInWindow ([datetime]::Today.AddMinutes($m)) $offMin $onMin)) { $conflict = $true }
            }
            $extra = ''
            if ($cls -eq 'Weekly' -and $tr.DaysOfWeek) {
                $names = @('일', '월', '화', '수', '목', '금', '토'); $d = @()
                for ($i = 0; $i -lt 7; $i++) { if ($tr.DaysOfWeek -band (1 -shl $i)) { $d += $names[$i] } }
                $extra = ' ' + ($d -join '')
            }
            if ($tr.Repetition -and $tr.Repetition.Interval) { $extra += (' / 반복 ' + $tr.Repetition.Interval) }
            if ($cls -eq 'Idle') { $conflict = $true }
            Add-Line ('      실행 조건: {0} {1}{2}' -f $cls, $when, $extra)
        }
        foreach ($ac in @($t.Actions)) {
            if ($ac.Execute) {
                $line = ('{0} {1}' -f $ac.Execute, $ac.Arguments).Trim()
                if ($line.Length -gt 160) { $line = $line.Substring(0, 160) + '…' }
                Add-Line ('      실행 내용: ' + $line)
            }
        }
        if ($info) {
            $last = if ($info.LastRunTime -and $info.LastRunTime.Year -gt 2000) { $info.LastRunTime.ToString('MM-dd HH:mm') } else { '-' }
            $next = if ($info.NextRunTime) { $info.NextRunTime.ToString('MM-dd HH:mm') } else { '-' }
            Add-Line ('      마지막 실행: {0} (결과 0x{1:X}) / 다음 실행: {2} / 깨우기: {3} / 놓치면 나중에 실행: {4}' -f $last, $info.LastTaskResult, $next, $t.Settings.WakeToRun, $t.Settings.StartWhenAvailable)
        }
        $isAf = ($t.TaskName -match '에어풀|AIRFULL') -or ($t.TaskPath -match '에어풀|AIRFULL')
        $n = $t.TaskName
        $willDisable = ($t.TaskPath -notlike '\AIRFULL\*') -and (@($conflictPatterns | Where-Object { $n -match $_ }).Count -gt 0)
        $resHex = if ($info) { '{0:X}' -f ([uint32]([long]$info.LastTaskResult -band [long]4294967295)) } else { '0' }
        if ($isAf -and $info) { Add-Line ('      결과 뜻: ' + (Get-AfTaskResultText $info.LastTaskResult)) }
        if ($t.State -ne 'Disabled') {
            if ($willDisable) { Add-Warn ("{0} — 새 일정(01:00 종료·06:00 켜짐)과 겹칩니다. 설치할 때 「사용 안 함」으로 바꿉니다." -f $n) }
            elseif ($conflict) { Add-Warn ("{0} — 실행 시각이 꺼져 있는 시간({1}~{2})에 있습니다. 시간 조정이 필요한지 확인하세요." -f $n, $cfg.OffTime, $cfg.OnTime) }
            if ($isAf -and -not $willDisable -and $resHex -notin $okResults) { Add-Warn ("{0} — 마지막 실행 실패: {1} (11번 진단 참고)" -f $n, (Get-AfTaskResultText $info.LastTaskResult)) }
        }
    }
}

# 5. 시작 프로그램
Add-Head '5. 로그인할 때 자동으로 켜지는 프로그램'
Try-Run {
    foreach ($s in @(Get-CimInstance Win32_StartupCommand | Sort-Object Name)) {
        $cmd = [string]$s.Command
        if ($cmd.Length -gt 120) { $cmd = $cmd.Substring(0, 120) + '…' }
        Add-Line ('  {0}  ({1})  {2}' -f $s.Name, $s.Location, $cmd)
    }
}

# 6. 업무 프로그램 설치·실행 상태
Add-Head '6. 업무 프로그램 상태'
foreach ($app in @($cfg.StartupApps)) {
    Try-Run {
        $run = @(Get-AfAppProcesses $app).Count -gt 0
        $where = Find-AfAppLauncher $app
        Add-Line ('  {0,-14} 실행: {1,-4} 위치: {2}' -f $app.Name, $(if ($run) { '예' } else { '아니오' }), $(if ($where) { $where } else { '못 찾음' }))
        if ((Get-AfProp $app 'Required' $false) -and -not $where) { Add-Warn ("{0}을(를) 찾지 못했습니다. 설치 위치를 알려 주세요." -f $app.Name) }
    }
}
foreach ($c in @('claude', 'codex', 'git', 'python', 'node')) {
    $cmd = Get-Command $c -ErrorAction SilentlyContinue | Select-Object -First 1
    Add-Line ('  명령어 {0,-7}: {1}' -f $c, $(if ($cmd) { $cmd.Source } else { '없음' }))
}
$dd = Find-AfDriveStatusDir $cfg
Add-Line ('  구글 드라이브 통합 폴더: {0}' -f $(if ($dd) { Split-Path -Parent $dd } else { '못 찾음' }))
if (-not $dd) { Add-Warn '구글 드라이브의 「1.클로드 통합 폴더」를 찾지 못했습니다. Drive 로그인·폴더 경로를 확인하세요.' }

# 7. 자동 로그인
Add-Head '7. 자동 로그인 (06:00에 켜진 뒤 사람 없이 프로그램이 뜨려면 필요)'
Try-Run {
    $wl = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
    $auto = Get-AfRegValue $wl 'AutoAdminLogon'
    $user = Get-AfRegValue $wl 'DefaultUserName'
    $hasPlain = ((Get-Item -LiteralPath $wl).GetValueNames() -contains 'DefaultPassword')
    Add-Line ('  자동 로그인: {0} / 계정: {1}' -f $(if ($auto -eq '1') { '켜짐' } else { '꺼짐' }), $(if ($user) { $user } else { '-' }))
    if ($auto -ne '1') { Add-Warn '자동 로그인이 꺼져 있습니다. 06:00에 켜져도 로그인 화면에서 멈춰 카톡 수집·Claude 앱이 동작하지 않습니다.' }
    if ($hasPlain) { Add-Warn '레지스트리에 비밀번호가 평문으로 저장돼 있습니다. Sysinternals Autologon(암호화 저장)으로 바꾸는 것을 권장합니다.' }
    $msa = Get-AfRegValue 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\PasswordLess\Device' 'DevicePasswordLessBuildVersion'
    if ($msa -eq 2) { Add-Line '  참고: 「Microsoft 계정에 Windows Hello 로그인만 허용」이 켜져 있으면 자동 로그인 설정 칸이 숨겨집니다.' }
}

# 8. Windows 업데이트
Add-Head '8. Windows 업데이트 (사용 시간·재시작 대기)'
Try-Run {
    $ux = 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings'
    $s = Get-AfRegValue $ux 'ActiveHoursStart'; $e = Get-AfRegValue $ux 'ActiveHoursEnd'; $smart = Get-AfRegValue $ux 'SmartActiveHoursState'
    Add-Line ('  사용 시간: {0}시 ~ {1}시 (자동 조정: {2})' -f $s, $e, $(if ($smart -eq 1) { '켜짐' } else { '꺼짐/모름' }))
    $reboot = (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') -or (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending')
    Add-Line ('  재시작 대기 중인 업데이트: {0}' -f $(if ($reboot) { '있음' } else { '없음' }))
    if ($reboot) { Add-Line '    → 오늘 밤 01:00 종료 때 함께 정리되도록 두면 됩니다(지금 재시작하지 않음).' }
}

# 9. 네트워크·원격
Add-Head '9. 네트워크 · 원격 접속'
Try-Run {
    foreach ($n in @(Get-NetAdapter -Physical -ErrorAction Stop | Where-Object Status -eq 'Up')) {
        $pm = $null; try { $pm = $n | Get-NetAdapterPowerManagement -ErrorAction Stop } catch { }
        Add-Line ('  {0} ({1}) {2} — 매직 패킷 깨우기: {3}' -f $n.Name, $n.InterfaceDescription, $n.LinkSpeed, $(if ($pm) { $pm.WakeOnMagicPacket } else { '확인 불가' }))
    }
    $rdp = Get-AfRegValue 'HKLM:\System\CurrentControlSet\Control\Terminal Server' 'fDenyTSConnections'
    Add-Line ('  원격 데스크톱(RDP): {0}' -f $(if ($rdp -eq 0) { '허용' } else { '꺼짐' }))
    $crd = Get-Service -Name 'chromoting' -ErrorAction SilentlyContinue
    Add-Line ('  크롬 원격 데스크톱: {0}' -f $(if ($crd) { $crd.Status } else { '설치 안 됨' }))
}

# 10. 디스크
Add-Head '10. 디스크'
Try-Run {
    foreach ($v in @(Get-CimInstance Win32_LogicalDisk | Where-Object { $_.DriveType -in 2, 3 })) {
        Add-Line ('  {0} {1,-16} 전체 {2,7:N0} GB / 남음 {3,7:N0} GB' -f $v.DeviceID, $v.VolumeName, ($v.Size / 1GB), ($v.FreeSpace / 1GB))
        if ($v.DeviceID -eq 'C:' -and $v.FreeSpace -lt 30GB) { Add-Warn 'C: 남은 공간이 30GB 미만입니다.' }
    }
}

# 11. 기존 에어풀 자동화 진단
Add-Head '11. 기존 에어풀 자동화 진단 (읽기 전용 — 경로와 최근 오류 줄만 봄)'
function Read-AfTail([string]$Path, [int]$MaxBytes = 65536) {
    $fs = [System.IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite')
    try {
        $head = New-Object byte[] 2
        $isUtf16 = ($fs.Read($head, 0, 2) -eq 2) -and $head[0] -eq 0xFF -and $head[1] -eq 0xFE
        $start = [Math]::Max(0, $fs.Length - $MaxBytes)
        if ($start % 2 -eq 1) { $start++ }
        [void]$fs.Seek($start, 'Begin')
        $buf = New-Object byte[] ([int]($fs.Length - $start))
        [void]$fs.Read($buf, 0, $buf.Length)
    } finally { $fs.Close() }
    if ($isUtf16) { return [System.Text.Encoding]::Unicode.GetString($buf) }
    $off = 0   # 중간부터 읽어서 잘린 UTF-8 글자 조각은 건너뜀
    if ($start -gt 0) { while ($off -lt 3 -and $off -lt $buf.Length -and ($buf[$off] -band 0xC0) -eq 0x80) { $off++ } }
    try { return (New-Object System.Text.UTF8Encoding($false, $true)).GetString($buf, $off, $buf.Length - $off) } catch { return [System.Text.Encoding]::Default.GetString($buf) }
}
function Hide-AfPrivate([string]$s) {
    $s = [regex]::Replace($s, '(01[016789])[-.\s]?\d{3,4}[-.\s]?\d{4}', '$1-****-****')
    $s = [regex]::Replace($s, '[\w.+-]+@[\w-]+\.[\w.]+', '(메일주소)')
    return $s
}
Try-Run {
    $skip = '(?i)\\(\.git|\.venv|venv|env|node_modules|__pycache__|site-packages)\\'
    $afTasks = @(Get-ScheduledTask | Where-Object { $_.TaskPath -notlike '\AIRFULL\*' -and ($_.TaskName -match '에어풀' -or $_.TaskPath -match '에어풀') } | Sort-Object TaskName)
    $folders = New-Object System.Collections.Generic.List[string]
    foreach ($t in $afTasks) {
        foreach ($ac in @($t.Actions)) {
            $a = [string]$ac.Arguments
            $f = $null
            if ($a -match '-File\s+"([^"]+)"') { $f = $Matches[1] } elseif ($a -match '-File\s+(\S+)') { $f = $Matches[1] }
            if (-not $f) { continue }
            if (Test-Path -LiteralPath $f) {
                Add-Line ('  {0} → {1} (있음)' -f $t.TaskName, $f)
                $dir = Split-Path -Parent $f
                if (-not $folders.Contains($dir)) { $folders.Add($dir) }
            } else {
                Add-Line ('  {0} → {1} (없음!)' -f $t.TaskName, $f)
                Add-Warn ("{0} — 실행할 스크립트 파일이 없습니다: {1}" -f $t.TaskName, $f)
            }
        }
    }
    if ($folders.Count -eq 0) { Add-Line '  (에어풀 자동화 스크립트 폴더를 찾지 못함)'; return }

    foreach ($dir in $folders) {
        Add-Line ''
        Add-Line ('  [폴더] ' + $dir)
        foreach ($it in @(Get-ChildItem -LiteralPath $dir -ErrorAction SilentlyContinue | Sort-Object PSIsContainer, Name | Select-Object -First 40)) {
            if ($it.PSIsContainer) { Add-Line ('    📁 {0}' -f $it.Name) }
            else { Add-Line ('    {0,-36} {1,8:N0} KB  {2}' -f $it.Name, [math]::Ceiling($it.Length / 1KB), $it.LastWriteTime.ToString('MM-dd HH:mm')) }
        }

        # (1) 코드·설정 파일 안의 절대 경로 — 없는 드라이브·옛 폴더 이름(★)이면 실패 원인 후보
        Add-Line ''
        Add-Line '  [코드 속 경로 점검]'
        $code = @(Get-ChildItem -LiteralPath $dir -Recurse -Depth 3 -File -Include *.ps1, *.psm1, *.py, *.bat, *.cmd, *.json, *.ini, *.yaml, *.yml, *.toml -ErrorAction SilentlyContinue |
            Where-Object { $_.FullName -notmatch $skip -and $_.Length -lt 512KB })
        $anyPath = $false
        foreach ($cf in $code) {
            $txt = $null
            try { $txt = [System.IO.File]::ReadAllText($cf.FullName) } catch { continue }
            $found = @{}
            foreach ($m in [regex]::Matches($txt, '(?i)(?<![A-Za-z])([A-Z]):(\\\\|\\|/)[^"''\r\n<>|*?`]{0,200}')) {
                $raw = $m.Value -replace '\\\\', '\' -replace '/', '\'
                $raw = ($raw -split '[{$%]')[0].TrimEnd(' ', ',', ')', ']', '+')
                if ($raw.Length -lt 4 -or $raw -match '^(?i)C:\\(Windows|Program Files)') { continue }
                $found[$raw] = $true
            }
            if ($found.Count -eq 0) { continue }
            $anyPath = $true
            $bad = 0; $samples = @()
            foreach ($pth in ($found.Keys | Sort-Object)) {
                $drv = $pth.Substring(0, 2)
                $drvOk = Test-Path -LiteralPath ($drv + '\')
                $exists = $drvOk -and ((Test-Path -LiteralPath $pth) -or (Test-Path -LiteralPath (Split-Path -Parent $pth)))
                $old = $pth -match '★'
                $state = if (-not $drvOk) { "드라이브 $drv 없음" } elseif ($old) { '옛 폴더 이름(★)' } elseif ($exists) { '있음' } else { '없음' }
                if (-not $drvOk -or $old -or -not $exists) { $bad++ }
                if ($samples.Count -lt 4 -and ($state -ne '있음' -or $samples.Count -lt 2)) {
                    $show = if ($pth.Length -gt 110) { $pth.Substring(0, 110) + '…' } else { $pth }
                    $samples += ('      {0}  → {1}' -f $show, $state)
                }
            }
            Add-Line ('    {0} — 경로 {1}곳, 문제 {2}곳' -f $cf.FullName.Substring($dir.Length).TrimStart('\'), $found.Count, $bad)
            foreach ($s in $samples) { Add-Line $s }
            if ($bad -gt 0) { Add-Warn ("{0} — 없는 드라이브·옛 폴더 이름·없는 폴더 경로 {1}곳 (실패 원인 후보)" -f $cf.Name, $bad) }
        }
        if (-not $anyPath) { Add-Line '    (절대 경로 없음)' }

        # (2) 최근 14일 로그의 오류 줄 (전화번호·메일은 가림)
        Add-Line ''
        Add-Line '  [최근 로그의 오류 줄]'
        $logs = @(Get-ChildItem -LiteralPath $dir -Recurse -Depth 3 -File -Include *.log, *log*.txt -ErrorAction SilentlyContinue |
            Where-Object { $_.FullName -notmatch $skip -and $_.LastWriteTime -gt (Get-Date).AddDays(-14) } |
            Sort-Object LastWriteTime -Descending | Select-Object -First 6)
        if ($logs.Count -eq 0) { Add-Line '    (최근 14일 로그 파일 없음)' }
        foreach ($lg in $logs) {
            $lines = @()
            try { $lines = @((Read-AfTail $lg.FullName) -split "`r?`n") } catch { Add-Line ('    {0}: 읽기 실패' -f $lg.Name); continue }
            $err = @($lines | Where-Object { $_ -match '(?i)error|exception|traceback|fail|denied|not found|timeout|오류|실패|에러|찾을 수 없|거부|시간 초과' })
            Add-Line ('    {0} (마지막 기록 {1}) — 오류 줄 {2}개' -f $lg.FullName.Substring($dir.Length).TrimStart('\'), $lg.LastWriteTime.ToString('MM-dd HH:mm'), $err.Count)
            foreach ($e in @($err | Select-Object -Last 6)) {
                $e = Hide-AfPrivate $e.Trim()
                if ($e.Length -gt 220) { $e = $e.Substring(0, 220) + '…' }
                Add-Line ('      | ' + $e)
            }
            $lastLine = @($lines | Where-Object { $_.Trim() }) | Select-Object -Last 1
            if ($lastLine) { $ll = Hide-AfPrivate ([string]$lastLine).Trim(); if ($ll.Length -gt 220) { $ll = $ll.Substring(0, 220) + '…' }; Add-Line ('      마지막 줄: ' + $ll) }
        }
    }
}

# 요약
Add-Head '요약 — 확인이 필요한 것'
if ($warn.Count -eq 0) { Add-Line '  특이사항 없음' } else { $i = 1; foreach ($w in $warn) { Add-Line ('  {0}. {1}' -f $i, $w); $i++ } }
Add-Line ''
Add-Line '이 점검은 읽기 전용입니다. 설정을 바꾸거나 재부팅·종료하지 않았습니다.'

# 저장
$outDir = Join-Path $script:AfRoot '점검결과'
New-Item -ItemType Directory -Path $outDir -Force | Out-Null
$outFile = Join-Path $outDir ('점검_{0}_{1}.txt' -f $env:COMPUTERNAME, (Get-Date -Format 'yyyyMMdd-HHmm'))
[System.IO.File]::WriteAllText($outFile, $sb.ToString(), (New-Object System.Text.UTF8Encoding($true)))
Write-Host $sb.ToString()
Write-Host ''
Write-Host "저장 위치: $outFile" -ForegroundColor Green
try { Start-Process notepad.exe -ArgumentList "`"$outFile`"" } catch { }
