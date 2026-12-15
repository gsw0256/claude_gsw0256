# 에어풀 서버PC 전원 자동화 되돌리기 (관리자 권한 필요)
# 예약 작업을 지우고, 설치 전에 백업한 전원 설정으로 돌립니다. 재부팅·종료는 하지 않습니다.

. "$PSScriptRoot\common.ps1"
$ErrorActionPreference = 'Continue'

function Pause-Exit([int]$code = 0) { Write-Host ''; Read-Host '엔터를 누르면 창이 닫힙니다' | Out-Null; exit $code }

if (-not (Test-AfAdmin)) { Write-Host '관리자 권한이 필요합니다. 「9_되돌리기.bat」로 실행해 주세요.' -ForegroundColor Red; Pause-Exit 1 }

$cfg = Get-AfConfig
$installDir = [string]$cfg.InstallDir
Write-Host ''
Write-Host '되돌릴 내용:' -ForegroundColor Cyan
Write-Host '  - 예약 작업 \AIRFULL\NightPower, \AIRFULL\MorningCheck 삭제'
Write-Host ("  - 전원 설정을 {0}\backup\settings_before.json 기준으로 복구" -f $installDir)
Write-Host '  - 바탕화면 바로가기 2개 삭제'
Write-Host '  - 설치 때 꺼 둔 기존 예약 작업(예: 에어풀_전원_절전_0000)을 다시 켬'
Write-Host ("  - {0} 폴더(기록)는 남겨 둠" -f $installDir)
$ans = Read-Host '진행할까요? (Y/N)'
if ($ans -notmatch '^[Yy]') { Write-Host '취소했습니다.'; Pause-Exit 0 }

foreach ($n in @('NightPower', 'MorningCheck')) {
    try { Unregister-ScheduledTask -TaskPath '\AIRFULL\' -TaskName $n -Confirm:$false -ErrorAction Stop; Write-Host "  예약 작업 삭제: $n" } catch { Write-Host "  예약 작업 없음: $n" }
}

$before = Join-Path $installDir 'backup\settings_before.json'
if (Test-Path -LiteralPath $before) {
    $b = [System.IO.File]::ReadAllText($before, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
    if ($null -ne $b.StandbyAC) { & powercfg.exe /setacvalueindex SCHEME_CURRENT $script:AfSubSleep $script:AfStandbyIdle $b.StandbyAC }
    if ($null -ne $b.HibernateAC) { & powercfg.exe /setacvalueindex SCHEME_CURRENT $script:AfSubSleep $script:AfHibernateIdle $b.HibernateAC }
    if ($null -ne $b.RtcWakeAC) { & powercfg.exe /setacvalueindex SCHEME_CURRENT $script:AfSubSleep $script:AfRtcWake $b.RtcWakeAC }
    & powercfg.exe /setactive SCHEME_CURRENT
    if ($null -ne $b.HiberbootEnabled) {
        Set-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -Name 'HiberbootEnabled' -Value ([int]$b.HiberbootEnabled) -Type DWord
    }
    $hibNow = Get-AfRegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' 'HibernateEnabled'
    if ($b.HibernateEnabled -eq 0 -and $hibNow -eq 1) { & powercfg.exe /hibernate off }
    $ux = 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings'
    if ($null -ne $b.ActiveHoursStart) { Set-ItemProperty -LiteralPath $ux -Name 'ActiveHoursStart' -Value ([int]$b.ActiveHoursStart) -Type DWord }
    if ($null -ne $b.ActiveHoursEnd) { Set-ItemProperty -LiteralPath $ux -Name 'ActiveHoursEnd' -Value ([int]$b.ActiveHoursEnd) -Type DWord }
    Write-Host '  전원 설정 복구 완료'
} else {
    Write-Host '  백업 파일이 없어 전원 설정은 그대로 두었습니다.'
}

$dtFile = Join-Path $installDir 'backup\disabled_tasks.json'
if (Test-Path -LiteralPath $dtFile) {
    $raw = ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText($dtFile, [System.Text.Encoding]::UTF8))
    foreach ($x in $raw) {
        try {
            Enable-ScheduledTask -TaskPath $x.TaskPath -TaskName $x.TaskName -ErrorAction Stop | Out-Null
            Write-Host ("  기존 예약 작업 다시 켬: {0}{1}" -f $x.TaskPath, $x.TaskName)
        } catch { Write-Host ("  기존 예약 작업을 찾지 못함: {0}{1}" -f $x.TaskPath, $x.TaskName) }
    }
    Move-Item -LiteralPath $dtFile -Destination (Join-Path $installDir ('backup\disabled_tasks_restored_{0}.json' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))) -Force
}

$desk = Join-Path $env:PUBLIC 'Desktop'
foreach ($f in @('오늘밤 끄지 않기.lnk', '서버PC 상태 보기.lnk')) {
    $p = Join-Path $desk $f
    if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force; Write-Host "  바로가기 삭제: $f" }
}
Write-AfLog '되돌리기 완료' 'install'
Write-Host ''
Write-Host '되돌리기 완료. 재부팅·종료는 하지 않았습니다.' -ForegroundColor Green
Pause-Exit 0
