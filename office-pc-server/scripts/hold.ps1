# 오늘 밤 자동 종료 건너뛰기 (바탕화면 「오늘밤 끄지 않기」)
#  기본      : 오늘 밤 1회만 건너뜀 (HOLD)
#  -Always   : 해제할 때까지 계속 건너뜀 (HOLD_ALWAYS)
#  -Clear    : 건너뛰기 해제
param([switch]$Always, [switch]$Clear)

. "$PSScriptRoot\common.ps1"
Add-Type -AssemblyName System.Windows.Forms

$once = Join-Path $script:AfRoot 'HOLD'
$keep = Join-Path $script:AfRoot 'HOLD_ALWAYS'

if ($Clear) {
    foreach ($p in @($once, $keep)) { if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force } }
    Write-AfLog '종료보류 해제 (PC)'
    [void][System.Windows.Forms.MessageBox]::Show('자동 종료 건너뛰기를 해제했습니다. 오늘 밤부터 정상적으로 꺼집니다.', '에어풀 서버PC')
    return
}

$target = if ($Always) { $keep } else { $once }
[System.IO.File]::WriteAllText($target, (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $script:AfUtf8NoBom)
if ($Always) {
    Write-AfLog '종료보류 설정: 해제할 때까지 (PC)'
    $msg = '해제할 때까지 밤에 자동으로 끄지 않습니다.' + "`r`n" + '해제: C:\AirfullServer\HOLD_ALWAYS 파일 삭제'
} else {
    Write-AfLog '종료보류 설정: 오늘 밤 1회 (PC)'
    $msg = '오늘 밤 자동 종료를 건너뜁니다.' + "`r`n" + '내일 밤부터는 다시 정상적으로 꺼집니다.'
}
[void][System.Windows.Forms.MessageBox]::Show($msg, '에어풀 서버PC')
