# 에어풀 서버PC 야간 자동 종료 (매일 OffTime에 예약 작업으로 실행)
#  1) 종료보류 깃발이 있으면 → 오늘 밤은 끄지 않음
#  2) 중요한 작업이 돌고 있으면 → RetryMinutes마다 다시 확인, DeadlineTime이 지나면 오늘 밤은 끄지 않음
#  3) 한가하면 → 경고 창(WarningSeconds) 후 종료 또는 최대 절전
#  -DryRun : 실제로 끄지 않고 "지금이었다면 어떻게 했을지"만 보여 줍니다 (낮에 시험용)
param([switch]$DryRun, [switch]$Force)

. "$PSScriptRoot\common.ps1"
$cfg = Get-AfConfig
$mode = Get-AfProp $cfg 'PowerMode' 'Shutdown'
$onTime = Get-AfProp $cfg 'OnTime' '06:00'

function Show-AfCountdown {
    param([string]$Title, [string]$Message, [int]$Seconds, [string]$GoText)
    try {
        Add-Type -AssemblyName System.Windows.Forms
        Add-Type -AssemblyName System.Drawing
        $state = @{ Remain = $Seconds }
        $form = New-Object System.Windows.Forms.Form
        $form.Text = $Title
        $form.TopMost = $true
        $form.StartPosition = 'CenterScreen'
        $form.FormBorderStyle = 'FixedDialog'
        $form.MaximizeBox = $false
        $form.MinimizeBox = $false
        $form.ClientSize = New-Object System.Drawing.Size(480, 210)
        $form.Font = New-Object System.Drawing.Font('Malgun Gothic', 10)
        $label = New-Object System.Windows.Forms.Label
        $label.SetBounds(16, 14, 448, 130)
        $form.Controls.Add($label)
        $btnCancel = New-Object System.Windows.Forms.Button
        $btnCancel.Text = '오늘 밤은 끄지 않기'
        $btnCancel.SetBounds(16, 155, 214, 40)
        $btnCancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
        $btnGo = New-Object System.Windows.Forms.Button
        $btnGo.Text = $GoText
        $btnGo.SetBounds(250, 155, 214, 40)
        $btnGo.DialogResult = [System.Windows.Forms.DialogResult]::OK
        $form.Controls.Add($btnCancel)
        $form.Controls.Add($btnGo)
        $form.CancelButton = $btnCancel
        $render = {
            $label.Text = $Message + "`r`n`r`n남은 시간: " + [int][math]::Floor($state.Remain / 60) + '분 ' + ($state.Remain % 60) + '초'
        }
        & $render
        $timer = New-Object System.Windows.Forms.Timer
        $timer.Interval = 1000
        $timer.Add_Tick({
            $state.Remain = $state.Remain - 1
            if ($state.Remain -le 0) {
                $timer.Stop()
                $form.DialogResult = [System.Windows.Forms.DialogResult]::OK
                $form.Close()
            } else { & $render }
        })
        $timer.Start()
        $result = $form.ShowDialog()
        $timer.Stop()
        $form.Dispose()
        return ($result -ne [System.Windows.Forms.DialogResult]::Cancel)
    } catch {
        Write-AfLog ('확인 창을 띄우지 못해 창 없이 진행합니다: ' + $_.Exception.Message)
        return $true
    }
}

function Save-NightResult {
    param([string]$Result, $Reasons = @())
    Save-AfState 'last_night' ([ordered]@{
        Time    = (Get-Date -Format 'yyyy-MM-dd HH:mm')
        Result  = $Result
        Reasons = @($Reasons)
        DryRun  = [bool]$DryRun
    })
    Write-AfStatusReport $cfg ('야간 관리: ' + $Result)
}

$tag = if ($DryRun) { '[시험] ' } else { '' }
Write-AfLog ($tag + "야간 관리 시작 (방식: $mode)")

# ── 시험 실행: 한 번만 점검하고 끝 ──────────────────────────
if ($DryRun) {
    $holds = @(Get-AfHoldFlags $cfg)
    $reasons = @(Get-AfBusyReasons $cfg -Quick)
    if ($holds.Count -gt 0) {
        $verdict = '종료보류 깃발이 있어 끄지 않았을 것입니다: ' + (($holds | ForEach-Object { $_.Where + ' ' + (Split-Path -Leaf $_.Path) }) -join ', ')
    } elseif ($reasons.Count -gt 0) {
        $verdict = "작업 중이라 $($cfg.RetryMinutes)분 뒤 다시 확인했을 것입니다."
    } else {
        $verdict = "한가하므로 경고 창 $($cfg.WarningSeconds)초 뒤 끄기를 진행했을 것입니다."
    }
    Write-AfLog ('[시험] 판정: ' + $verdict)
    foreach ($r in $reasons) { Write-AfLog ('[시험]  - ' + $r) }
    [void](Show-AfCountdown -Title '[시험] 에어풀 서버PC 야간 관리' -Message ("시험 실행입니다. PC는 꺼지지 않습니다.`r`n`r`n판정: " + $verdict) -Seconds 15 -GoText '닫기')
    Save-AfState 'last_dryrun' ([ordered]@{ Time = (Get-Date -Format 'yyyy-MM-dd HH:mm'); Verdict = $verdict; Reasons = @($reasons) })
    Write-AfLog '[시험] 끝 — 아무것도 끄지 않았습니다.'
    return
}

# ── 안전장치: 야간 시간대가 아니면 끄지 않음 ───────────────────
$offMin = ConvertTo-AfMinutes $cfg.OffTime
$deadMin = ConvertTo-AfMinutes $cfg.DeadlineTime
if (-not $Force -and -not (Test-AfInWindow (Get-Date) ($offMin - 10) $deadMin)) {
    Write-AfLog ('야간 시간대({0}~{1})가 아니라서 끄지 않습니다.' -f $cfg.OffTime, $cfg.DeadlineTime)
    return
}
$deadline = ConvertTo-AfTime $cfg.DeadlineTime
if ($deadline -lt (Get-Date)) { $deadline = $deadline.AddDays(1) }

# ── 점검 반복 ─────────────────────────────────────────────
$attempt = 0
$reasons = @()
while ($true) {
    $attempt++
    $holds = @(Get-AfHoldFlags $cfg)
    if ($holds.Count -gt 0) {
        $names = ($holds | ForEach-Object { $_.Where + ' ' + (Split-Path -Leaf $_.Path) }) -join ', '
        foreach ($h in $holds) {
            if (-not $h.Persistent) { try { Remove-Item -LiteralPath $h.Path -Force } catch { } }
        }
        Write-AfLog "종료보류 깃발이 있어 오늘 밤은 끄지 않습니다 ($names)"
        Save-NightResult "끄지 않음 — 종료보류 ($names)"
        return
    }

    $reasons = @(Get-AfBusyReasons $cfg)
    if ($reasons.Count -eq 0) { break }

    $next = (Get-Date).AddMinutes([int]$cfg.RetryMinutes)
    if ($next -ge $deadline) {
        Write-AfLog ("{0}까지 작업이 끝나지 않아 오늘 밤은 끄지 않습니다." -f $cfg.DeadlineTime)
        Save-NightResult ("끄지 않음 — {0}까지 작업 계속" -f $cfg.DeadlineTime) $reasons
        return
    }
    Write-AfLog ("작업 중이라 {0}분 뒤 다시 확인합니다 ({1}회차): {2}" -f $cfg.RetryMinutes, $attempt, ($reasons -join ' / '))
    if ($attempt -eq 1) { Write-AfStatusReport $cfg ('야간 관리: 작업 중이라 종료 미룸 — ' + ($reasons -join ' / ')) }
    Start-Sleep -Seconds ([int]$cfg.RetryMinutes * 60)
}

# ── 경고 창 → 끄기 ────────────────────────────────────────
$what = if ($mode -eq 'Hibernate') { '최대 절전' } else { '종료' }
$msg = "에어풀 서버PC를 곧 $what 합니다.`r`n내일 $onTime 에 자동으로 다시 켜집니다.`r`n`r`n작업 중이면 「오늘 밤은 끄지 않기」를 누르세요."
$go = Show-AfCountdown -Title '에어풀 서버PC 야간 자동 종료' -Message $msg -Seconds ([int]$cfg.WarningSeconds) -GoText "지금 $what"
if (-not $go) {
    Write-AfLog '사용자가 「오늘 밤은 끄지 않기」를 눌렀습니다.'
    Save-NightResult '끄지 않음 — 사용자가 취소'
    return
}

# 경고 창이 떠 있는 동안 보류 깃발이 생겼을 수도 있음
if (@(Get-AfHoldFlags $cfg).Count -gt 0) {
    Write-AfLog '경고 창 도중 종료보류 깃발이 생겨 끄지 않습니다.'
    Save-NightResult '끄지 않음 — 종료보류(경고 중 생성)'
    return
}

Save-NightResult ("{0} 실행 ({1})" -f $what, (Get-Date -Format 'HH:mm'))
Start-Sleep -Seconds 20   # 구글 드라이브가 상태 파일을 올릴 시간
Write-AfLog "$what 명령 실행"
if ($mode -eq 'Hibernate') {
    & shutdown.exe /h
} else {
    & shutdown.exe /s /t 30 /d p:0:0 /c "에어풀 서버PC 야간 자동 종료 — 내일 $onTime 자동 켜짐"
}
