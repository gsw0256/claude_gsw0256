# 에어풀 서버PC 전원 자동화 설치 (관리자 권한 필요)
# 적용 전에 바꿀 내용을 모두 보여 주고 Y를 눌러야 진행합니다. 재부팅·종료는 하지 않습니다.

. "$PSScriptRoot\common.ps1"
$ErrorActionPreference = 'Stop'

function Pause-Exit([int]$code = 0) { Write-Host ''; Read-Host '엔터를 누르면 창이 닫힙니다' | Out-Null; exit $code }

if (-not (Test-AfAdmin)) {
    Write-Host '관리자 권한이 필요합니다. 「2_설치하기.bat」로 실행해 주세요.' -ForegroundColor Red
    Pause-Exit 1
}

$kitRoot = $script:AfRoot
$cfg = Get-AfConfig
$installDir = [string]$cfg.InstallDir
$mode = [string]$cfg.PowerMode
if ($mode -notin @('Shutdown', 'Hibernate')) { Write-Host "config.json 의 PowerMode 값이 잘못됐습니다: $mode (Shutdown 또는 Hibernate)" -ForegroundColor Red; Pause-Exit 1 }
$user = Get-AfInteractiveUser
$psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$what = if ($mode -eq 'Hibernate') { '최대 절전' } else { '종료' }

# 새 일정과 겹치는 기존 예약 작업 (예: 00:00 절전, 07:00 깨우기) — 끄기만 하고 지우지 않음
$conflictPatterns = @(Get-AfProp $cfg 'ConflictingTaskPatterns' @())
$conflicts = @()
if ($conflictPatterns.Count -gt 0) {
    $conflicts = @(Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object {
        $n = $_.TaskName
        ($_.State -ne 'Disabled') -and ($_.TaskPath -notlike '\AIRFULL\*') -and (@($conflictPatterns | Where-Object { $n -match $_ }).Count -gt 0)
    })
}
$activeHours = Get-AfProp $cfg 'ActiveHours' $null

Write-Host ''
Write-Host '================ 에어풀 서버PC 전원 자동화 — 적용 계획 ================' -ForegroundColor Cyan
Write-Host (" 대상 PC / 사용자 : {0} / {1}" -f $env:COMPUTERNAME, $user)
Write-Host (" 일정             : 매일 {0} {1} → {2} 자동 켜짐" -f $cfg.OffTime, $what, $cfg.OnTime)
Write-Host ''
Write-Host ' [바꾸는 것]'
Write-Host ("  1. 스크립트를 {0} 에 복사 (예약 작업은 이 PC 안의 복사본만 실행)" -f $installDir)
Write-Host  '  2. 전원 설정(전원 연결 시): 자동 절전 안 함, 자동 최대 절전 안 함, 깨우기 타이머 허용'
if ($mode -eq 'Shutdown' -and $cfg.DisableFastStartup) { Write-Host '     + 빠른 시작 끄기 (매일 깨끗하게 재시작, BIOS 자동 켜짐 안정성)' }
if ($mode -eq 'Hibernate') { Write-Host '     + 최대 절전 기능 켜기' }
Write-Host ("  3. 예약 작업 \AIRFULL\NightPower : 매일 {0} — 작업 중이면 {1}분마다 재확인, {2}가 지나면 그날은 끄지 않음, {3}초 경고 창" -f $cfg.OffTime, $cfg.RetryMinutes, $cfg.DeadlineTime, $cfg.WarningSeconds)
Write-Host ("  4. 예약 작업 \AIRFULL\MorningCheck : 로그인 3분 뒤 + 매일 {0} — 프로그램 확인·실행, 상태 파일 기록{1}" -f $cfg.OnTime, $(if ($mode -eq 'Hibernate') { ' (이 작업이 PC를 깨움)' } else { '' }))
Write-Host  '  5. 바탕화면(공용)에 「오늘밤 끄지 않기」「서버PC 상태 보기」 바로가기'
Write-Host ("  6. 바꾸기 전 설정을 {0}\backup 에 저장 → 「9_되돌리기.bat」로 원상 복구" -f $installDir)
if ($conflicts.Count -gt 0) {
    Write-Host  '  7. 새 일정과 겹치는 기존 예약 작업을 「사용 안 함」으로 바꿈 (삭제 안 함, 되돌리기 때 다시 켬)'
    foreach ($c in $conflicts) { Write-Host ("     - {0}{1}" -f $c.TaskPath, $c.TaskName) }
    Write-Host  '       이유: 00:00 절전이 01:00 야간 점검보다 먼저 PC를 재우고, 07:00 깨우기는 06:00 자동 켜짐으로 대신함'
}
if ($activeHours) { Write-Host ("  8. Windows 업데이트 사용 시간 {0}시~{1}시 (켜져 있는 낮 시간에 업데이트 재시작 막기)" -f $activeHours.Start, $activeHours.End) }
Write-Host ''
Write-Host ' [하지 않는 것] 재부팅·종료 없음 / BIOS 변경 없음 / 자동 로그인·비밀번호 설정 없음 / 7번 외 기존 예약 작업은 그대로'
Write-Host '======================================================================' -ForegroundColor Cyan
Write-Host ''

$ans = Read-Host '이대로 적용할까요? (Y/N)'
if ($ans -notmatch '^[Yy]') { Write-Host '취소했습니다. 아무것도 바뀌지 않았습니다.'; Pause-Exit 0 }

$enableNight = $true
if ($mode -eq 'Shutdown') {
    Write-Host ''
    Write-Host ("BIOS에서 매일 {0} 자동 켜짐(RTC Alarm 등)을 이미 설정하셨나요?" -f $cfg.OnTime) -ForegroundColor Yellow
    Write-Host '  아니라면 야간 종료 작업은 「꺼진 상태」로만 만들어 둡니다. (안 켜지면 카톡 수집이 멈추기 때문)'
    $b = Read-Host 'BIOS 설정 완료? (Y/N)'
    if ($b -notmatch '^[Yy]') { $enableNight = $false }
}

$created = New-Object System.Collections.Generic.List[string]
try {
    # 1) 파일 복사
    foreach ($d in @($installDir, (Join-Path $installDir 'scripts'), (Join-Path $installDir 'backup'), (Join-Path $installDir 'logs'), (Join-Path $installDir 'state'))) {
        if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    }
    $srcScripts = Join-Path $kitRoot 'scripts'
    $dstScripts = Join-Path $installDir 'scripts'
    if ((Resolve-Path -LiteralPath $srcScripts).Path -ne (Resolve-Path -LiteralPath $dstScripts).Path) {
        Copy-Item -Path (Join-Path $srcScripts '*.ps1') -Destination $dstScripts -Force
    }
    $dstCfg = Join-Path $installDir 'config.json'
    $srcCfg = Join-Path $kitRoot 'config.json'
    if ((Test-Path -LiteralPath $dstCfg) -and ((Resolve-Path -LiteralPath $srcCfg).Path -ne (Resolve-Path -LiteralPath $dstCfg).Path)) {
        Copy-Item -LiteralPath $dstCfg -Destination (Join-Path $installDir ('backup\config_{0}.json' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))) -Force
    }
    if ((Resolve-Path -LiteralPath $srcCfg).Path -ne $dstCfg) { Copy-Item -LiteralPath $srcCfg -Destination $dstCfg -Force }
    $created.Add("파일 복사: $installDir")

    # 2) 바꾸기 전 설정 백업 (처음 설치할 때 한 번만 — 되돌리기 기준)
    $before = Join-Path $installDir 'backup\settings_before.json'
    if (-not (Test-Path -LiteralPath $before)) {
        $st = Get-AfPowerSetting $script:AfStandbyIdle
        $hi = Get-AfPowerSetting $script:AfHibernateIdle
        $rw = Get-AfPowerSetting $script:AfRtcWake
        $snap = [ordered]@{
            SavedAt          = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
            Scheme           = ((& powercfg.exe /getactivescheme | Out-String).Trim())
            StandbyAC        = $(if ($st) { $st.AC } else { $null })
            HibernateAC      = $(if ($hi) { $hi.AC } else { $null })
            RtcWakeAC        = $(if ($rw) { $rw.AC } else { $null })
            HiberbootEnabled = Get-AfRegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' 'HiberbootEnabled'
            HibernateEnabled = Get-AfRegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' 'HibernateEnabled'
            ActiveHoursStart = Get-AfRegValue 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings' 'ActiveHoursStart'
            ActiveHoursEnd   = Get-AfRegValue 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings' 'ActiveHoursEnd'
        }
        [System.IO.File]::WriteAllText($before, ($snap | ConvertTo-Json), $script:AfUtf8NoBom)
        $created.Add("기존 설정 백업: $before")
    }

    # 3) 전원 설정
    & powercfg.exe /setacvalueindex SCHEME_CURRENT $script:AfSubSleep $script:AfStandbyIdle 0
    & powercfg.exe /setacvalueindex SCHEME_CURRENT $script:AfSubSleep $script:AfHibernateIdle 0
    & powercfg.exe /setacvalueindex SCHEME_CURRENT $script:AfSubSleep $script:AfRtcWake 1
    & powercfg.exe /setactive SCHEME_CURRENT
    $created.Add('전원 설정: 자동 절전·최대 절전 안 함, 깨우기 타이머 허용')
    if ($mode -eq 'Hibernate') {
        & powercfg.exe /hibernate on
        $created.Add('최대 절전 기능 켜기')
    } elseif ($cfg.DisableFastStartup) {
        Set-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -Name 'HiberbootEnabled' -Value 0 -Type DWord
        $created.Add('빠른 시작 끄기')
    }

    # 3-1) Windows 업데이트 사용 시간
    if ($activeHours) {
        $ux = 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings'
        if (-not (Test-Path -LiteralPath $ux)) { New-Item -Path $ux -Force | Out-Null }
        Set-ItemProperty -LiteralPath $ux -Name 'ActiveHoursStart' -Value ([int]$activeHours.Start) -Type DWord
        Set-ItemProperty -LiteralPath $ux -Name 'ActiveHoursEnd' -Value ([int]$activeHours.End) -Type DWord
        $created.Add(("Windows 업데이트 사용 시간: {0}시~{1}시" -f $activeHours.Start, $activeHours.End))
    }

    # 3-2) 겹치는 기존 예약 작업 끄기 (무엇을 껐는지 기록 → 되돌리기 때 다시 켬)
    if ($conflicts.Count -gt 0) {
        $dtFile = Join-Path $installDir 'backup\disabled_tasks.json'
        $list = New-Object System.Collections.Generic.List[object]
        if (Test-Path -LiteralPath $dtFile) {
            $raw = ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText($dtFile, [System.Text.Encoding]::UTF8))
            foreach ($x in $raw) { $list.Add($x) }
        }
        foreach ($c in $conflicts) {
            Disable-ScheduledTask -TaskPath $c.TaskPath -TaskName $c.TaskName | Out-Null
            $known = @($list | Where-Object { $_.TaskPath -eq $c.TaskPath -and $_.TaskName -eq $c.TaskName }).Count -gt 0
            if (-not $known) { $list.Add([pscustomobject]@{ TaskPath = $c.TaskPath; TaskName = $c.TaskName; DisabledAt = (Get-Date -Format 'yyyy-MM-dd HH:mm') }) }
            $created.Add(("기존 예약 작업 끔(삭제 안 함): {0}{1}" -f $c.TaskPath, $c.TaskName))
        }
        [System.IO.File]::WriteAllText($dtFile, (ConvertTo-Json -InputObject @($list.ToArray()) -Depth 3), $script:AfUtf8NoBom)
    }

    # 4) 예약 작업
    $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited

    $nightArgs = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}"' -f (Join-Path $dstScripts 'night_guard.ps1')
    $nightAction = New-ScheduledTaskAction -Execute $psExe -Argument $nightArgs -WorkingDirectory $installDir
    $nightTrigger = New-ScheduledTaskTrigger -Daily -At (ConvertTo-AfTime $cfg.OffTime)
    $nightSettings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Hours 6) -MultipleInstances IgnoreNew
    $nightSettings.StartWhenAvailable = $false   # 놓친 01:00 작업을 아침에 몰아서 실행하면 안 됨
    Register-ScheduledTask -TaskPath '\AIRFULL\' -TaskName 'NightPower' -Action $nightAction -Trigger $nightTrigger -Principal $principal -Settings $nightSettings `
        -Description "에어풀 서버PC 야간 자동 $what ($($cfg.OffTime)). 작업 중이면 미룸, $($cfg.DeadlineTime) 이후엔 그날 건너뜀." -Force | Out-Null
    if ($enableNight) {
        Enable-ScheduledTask -TaskPath '\AIRFULL\' -TaskName 'NightPower' | Out-Null
        $created.Add("예약 작업 NightPower: 매일 $($cfg.OffTime) (켜짐)")
    } else {
        Disable-ScheduledTask -TaskPath '\AIRFULL\' -TaskName 'NightPower' | Out-Null
        $created.Add("예약 작업 NightPower: 만들어 두고 꺼 둠 — BIOS 설정 후 이 설치를 다시 실행해 Y로 켜세요")
    }

    $mornArgs = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}"' -f (Join-Path $dstScripts 'morning_check.ps1')
    $mornAction = New-ScheduledTaskAction -Execute $psExe -Argument $mornArgs -WorkingDirectory $installDir
    $logonTrigger = New-ScheduledTaskTrigger -AtLogOn -User $user
    $logonTrigger.Delay = 'PT3M'
    $dailyTrigger = New-ScheduledTaskTrigger -Daily -At (ConvertTo-AfTime $cfg.OnTime)
    $mornParams = @{
        AllowStartIfOnBatteries    = $true
        DontStopIfGoingOnBatteries = $true
        StartWhenAvailable         = $true
        ExecutionTimeLimit         = (New-TimeSpan -Minutes 30)
        MultipleInstances          = 'IgnoreNew'
    }
    if ($mode -eq 'Hibernate') { $mornParams['WakeToRun'] = $true }
    $mornSettings = New-ScheduledTaskSettingsSet @mornParams
    Register-ScheduledTask -TaskPath '\AIRFULL\' -TaskName 'MorningCheck' -Action $mornAction -Trigger @($logonTrigger, $dailyTrigger) -Principal $principal -Settings $mornSettings `
        -Description '에어풀 서버PC 아침 점검: Drive·Chrome·Claude 앱 등 확인·실행, 상태 파일 기록' -Force | Out-Null
    $created.Add("예약 작업 MorningCheck: 로그인 3분 뒤 + 매일 $($cfg.OnTime)")

    # 5) 바탕화면 바로가기 (공용 바탕화면)
    $desk = Join-Path $env:PUBLIC 'Desktop'
    $sh = New-Object -ComObject WScript.Shell
    $lnk = $sh.CreateShortcut((Join-Path $desk '오늘밤 끄지 않기.lnk'))
    $lnk.TargetPath = $psExe
    $lnk.Arguments = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}"' -f (Join-Path $dstScripts 'hold.ps1')
    $lnk.WorkingDirectory = $installDir
    $lnk.IconLocation = "$env:SystemRoot\System32\shell32.dll,27"
    $lnk.Description = '오늘 밤 01:00 자동 종료를 한 번 건너뜁니다'
    $lnk.Save()
    $lnk2 = $sh.CreateShortcut((Join-Path $desk '서버PC 상태 보기.lnk'))
    $lnk2.TargetPath = "$env:SystemRoot\System32\notepad.exe"
    $lnk2.Arguments = '"{0}"' -f (Join-Path $installDir 'state\status.md')
    $lnk2.IconLocation = "$env:SystemRoot\System32\shell32.dll,23"
    $lnk2.Save()
    $created.Add("바탕화면 바로가기 2개: $desk")

    Write-AfLog ('설치 완료: ' + ($created -join ' | ')) 'install'
} catch {
    Write-Host ''
    Write-Host ('설치 중 오류: ' + $_.Exception.Message) -ForegroundColor Red
    Write-Host '여기까지 적용된 것:'
    foreach ($c in $created) { Write-Host "  - $c" }
    Write-Host '「9_되돌리기.bat」로 원래대로 돌릴 수 있습니다.'
    Pause-Exit 1
}

Write-Host ''
Write-Host '적용 완료:' -ForegroundColor Green
foreach ($c in $created) { Write-Host "  - $c" }
Write-Host ''
Write-Host '다음 할 일:' -ForegroundColor Yellow
if ($mode -eq 'Shutdown' -and -not $enableNight) { Write-Host ("  - BIOS에서 매일 {0} 자동 켜짐 설정 → 이 설치를 다시 실행하고 BIOS 질문에 Y" -f $cfg.OnTime) }
Write-Host '  - 「3_시험하기(끄지않음).bat」로 판정이 맞는지 확인'
Write-Host '  - 자동 로그인 설정(Sysinternals Autologon) — 안내서 참고'
Write-Host '  - 「1_점검하기.bat」을 한 번 더 실행해 결과를 남겨 주세요 (Claude가 드라이브에서 확인)'
Write-Host '  - 지금 PC는 끄거나 재부팅하지 않았습니다.'
Pause-Exit 0
