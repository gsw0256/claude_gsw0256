# 기존 에어풀 자동화(C:\에어풀자동화)의 옛 드라이브 경로를 지금 경로로 바꿈
#  옛 경로: I:\공유 드라이브\에어풀공조 드라이브\이운재 폴더\★클로드 통합 폴더
#  새 경로: (지금 이 PC에서 찾은) X:\공유 드라이브\에어풀공조 드라이브\이운재 폴더\1.클로드 통합 폴더
#  바꿀 곳을 먼저 보여 주고 Y를 눌러야 바꿉니다. 원본은 백업 폴더에 복사해 둡니다.
param([string]$Folder = 'C:\에어풀자동화')

. "$PSScriptRoot\common.ps1"
$ErrorActionPreference = 'Stop'
function Pause-Exit([int]$code = 0) { Write-Host ''; Read-Host '엔터를 누르면 창이 닫힙니다' | Out-Null; exit $code }

$cfg = Get-AfConfig
$log = New-Object System.Text.StringBuilder
function Say([string]$t) { [void]$log.AppendLine($t); Write-Host $t }

# 지금 이 PC의 통합 폴더 찾기
$newRoot = $null
foreach ($drv in [System.IO.DriveInfo]::GetDrives()) {
    try { if (-not $drv.IsReady) { continue } } catch { continue }
    $p = Join-Path $drv.RootDirectory.FullName '공유 드라이브\에어풀공조 드라이브\이운재 폴더\1.클로드 통합 폴더'
    if (Test-Path -LiteralPath $p) { $newRoot = $p; break }
}
if (-not $newRoot) { Write-Host '「1.클로드 통합 폴더」를 찾지 못했습니다. Google Drive가 켜져 있는지 확인하세요.' -ForegroundColor Red; Pause-Exit 1 }
if (-not (Test-Path -LiteralPath $Folder)) { Write-Host "$Folder 폴더가 없습니다." -ForegroundColor Red; Pause-Exit 1 }

# 옛 경로 (구분자 \ \\ / 모두)
$sep = '(\\\\|\\|/)'
$oldPattern = "(?i)[A-Z]:$sep" + '공유 드라이브' + $sep + '에어풀공조 드라이브' + $sep + '이운재 폴더' + $sep + '★클로드 통합 폴더'
$newParts = $newRoot.Split('\')

Say ("[경로 고치기] {0}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm'))
Say ("새 경로: {0}" -f $newRoot)
Say ''
$targets = @()
foreach ($f in @(Get-ChildItem -LiteralPath $Folder -File | Where-Object { $_.Extension -in '.py', '.json', '.ps1' })) {
    $bytes = [System.IO.File]::ReadAllBytes($f.FullName)
    $bom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
    try { $text = (New-Object System.Text.UTF8Encoding($false, $true)).GetString($bytes, $(if ($bom) { 3 } else { 0 }), $bytes.Length - $(if ($bom) { 3 } else { 0 })) }
    catch { Say ("  {0}: UTF-8이 아니어서 건너뜀" -f $f.Name); continue }
    $ms = [regex]::Matches($text, $oldPattern)
    if ($ms.Count -eq 0) { continue }
    $targets += [pscustomobject]@{ File = $f; Text = $text; Bom = $bom; Count = $ms.Count }
    Say ("  {0}: {1}곳" -f $f.Name, $ms.Count)
    foreach ($m in $ms) { Say ("     {0}" -f $m.Value) }
}
if ($targets.Count -eq 0) { Say '바꿀 옛 경로가 없습니다. 이미 고쳐졌거나 다른 원인입니다.'; Pause-Exit 0 }

Write-Host ''
$ans = Read-Host '위 경로를 새 경로로 바꿀까요? 원본은 백업합니다 (Y/N)'
if ($ans -notmatch '^[Yy]') { Write-Host '취소했습니다. 아무것도 바뀌지 않았습니다.'; Pause-Exit 0 }

$backup = Join-Path $Folder ('backup_경로수정_{0}' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Path $backup -Force | Out-Null
foreach ($t in $targets) {
    Copy-Item -LiteralPath $t.File.FullName -Destination $backup -Force
    $new = [regex]::Replace($t.Text, $oldPattern, {
        param($m)
        $s = $m.Groups[1].Value      # 원래 코드가 쓰던 구분자 그대로
        $newParts -join $s
    })
    $enc = New-Object System.Text.UTF8Encoding($t.Bom)
    [System.IO.File]::WriteAllText($t.File.FullName, $new, $enc)
    Say ("  고침: {0} ({1}곳)" -f $t.File.Name, $t.Count)
}
Say ("백업: {0}" -f $backup)
Say '되돌리려면 백업 폴더의 파일을 C:\에어풀자동화 로 다시 복사하면 됩니다.'

$outDir = Join-Path $script:AfRoot '점검결과'
New-Item -ItemType Directory -Path $outDir -Force | Out-Null
$out = Join-Path $outDir ('경로수정_{0}_{1}.txt' -f $env:COMPUTERNAME, (Get-Date -Format 'yyyyMMdd-HHmm'))
[System.IO.File]::WriteAllText($out, $log.ToString(), (New-Object System.Text.UTF8Encoding($true)))
Write-Host ''
Write-Host "기록: $out" -ForegroundColor Green
Pause-Exit 0
