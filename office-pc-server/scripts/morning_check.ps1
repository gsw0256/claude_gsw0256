# 에어풀 서버PC 아침 점검 (로그인 3분 뒤 + 매일 OnTime에 실행)
#  - 인터넷 연결 대기
#  - Google Drive · Chrome · Claude 앱 · 카카오톡 등이 켜져 있는지 확인하고, 꺼져 있으면 켭니다
#  - 결과를 C:\AirfullServer\state\status.md 와 구글 드라이브 「서버PC_상태」 폴더에 씁니다
#  -NoStart : 켜져 있는지 보기만 하고 프로그램을 켜지는 않습니다
param([switch]$NoStart)

. "$PSScriptRoot\common.ps1"
$cfg = Get-AfConfig
Write-AfLog '아침 점검 시작' -Name 'morning'

# 1) 인터넷 연결 대기 (최대 5분)
$net = '연결 안 됨'
$until = (Get-Date).AddMinutes(5)
while ((Get-Date) -lt $until) {
    try { [void][System.Net.Dns]::GetHostEntry('www.google.com'); $net = '정상'; break } catch { Start-Sleep -Seconds 10 }
}
Write-AfLog "인터넷: $net" -Name 'morning'

# 2) 프로그램 확인·실행
$apps = @()
$problems = @()
foreach ($app in @($cfg.StartupApps)) {
    $running = @(Get-AfAppProcesses $app).Count -gt 0
    $status = $null
    if ($running) {
        $status = '켜져 있음'
    } else {
        $launcher = Find-AfAppLauncher $app
        if (-not $launcher) {
            $status = '설치 안 됨(또는 위치 모름)'
        } elseif (-not (Get-AfProp $app 'AutoStart' $false) -or $NoStart) {
            $status = '꺼져 있음'
        } else {
            try {
                Start-Process -FilePath $launcher | Out-Null
                Start-Sleep -Seconds 20
                if (@(Get-AfAppProcesses $app).Count -gt 0) { $status = '꺼져 있어서 켰음' } else { $status = '켜기 실패' }
            } catch { $status = '켜기 실패: ' + $_.Exception.Message }
        }
    }
    if ((Get-AfProp $app 'Required' $false) -and ($status -notmatch '^켜져 있음|^꺼져 있어서 켰음')) { $problems += "$($app.Name) $status" }
    $apps += [pscustomobject]@{ Name = $app.Name; Status = $status }
    Write-AfLog ("{0}: {1}" -f $app.Name, $status) -Name 'morning'
}

# 3) 구글 드라이브 폴더 확인
$driveDir = Find-AfDriveStatusDir $cfg -Create
if ($driveDir) {
    $apps += [pscustomobject]@{ Name = '드라이브 폴더'; Status = '보임 (' + $driveDir.Substring(0, 2) + ')' }
} else {
    $apps += [pscustomobject]@{ Name = '드라이브 폴더'; Status = '안 보임 — Google Drive 로그인 확인' }
    $problems += '드라이브 폴더 안 보임'
}

Save-AfState 'last_morning' ([ordered]@{
    Time     = (Get-Date -Format 'yyyy-MM-dd HH:mm')
    Network  = $net
    Apps     = @($apps)
    Problems = @($problems)
})

$summary = if ($problems.Count -eq 0) { '아침 점검 정상' } else { '아침 점검 문제: ' + ($problems -join ' / ') }
Write-AfStatusReport $cfg $summary
Write-AfLog $summary -Name 'morning'

if ((Get-AfProp $cfg 'LockAfterStartup' $false) -and -not $NoStart) {
    Start-Sleep -Seconds 30
    & rundll32.exe user32.dll,LockWorkStation
}
