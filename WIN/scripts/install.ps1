# claude-widget (윈도우) — 환경점검 · 테스트 · 실측(probe) 한 바퀴.
#
# **설치할 GUI 앱이 아직 없다.** 윈도우 판은 규칙 층뿐이라(창 없음) 이 스크립트가 하는 일은
# 「이 기계에서 돌 수 있는가」 를 재고 HANDOFF.md 의 [미검증] 줄을 바꾸는 것까지다.
#
# 사용법:
#   powershell -ExecutionPolicy Bypass -File WIN\scripts\install.ps1
#   ... -Distro Ubuntu     배포판이 여럿일 때
#   ... -Send              키 전달까지 잰다 (전용 tmux 세션을 만들고 끝나면 치운다)
#   ... -SkipProbe         점검과 테스트만
#
# 종료코드: 0 전부 통과 · 1 테스트/probe 실패 · 2 사전점검 차단
#
# ⚠️ 이 스크립트는 **윈도우 기계에서 아직 실행되지 않았다** — 만든 기계가 macOS 다.
#    처음 돌린 결과(통과든 실패든)를 WIN/README.md 의 표에 적는 것이 첫 일이다.

param(
    [string]$Distro = "",
    [switch]$Send,
    [switch]$SkipProbe
)

$ErrorActionPreference = "Stop"
$WinRoot = Split-Path -Parent $PSScriptRoot
$blocked = @()

Write-Host "[점검] 환경"

# ── Node 20+ ────────────────────────────────────────────────────────────────
$node = Get-Command node -ErrorAction SilentlyContinue
if (-not $node) {
    $blocked += "Node 20 이상이 없습니다 — https://nodejs.org 에서 LTS 를 설치하세요"
} else {
    $nodeVersion = (& node --version).Trim()          # v22.1.0 형태
    $major = [int]($nodeVersion.TrimStart('v').Split('.')[0])
    if ($major -lt 20) {
        $blocked += "Node 20 이상이 필요합니다 (지금 $nodeVersion)"
    } else {
        Write-Host "  OK  node $nodeVersion"
    }
}

# ── 가상화 — WSL2 가 가능한 기계인가 ────────────────────────────────────────
# 2026-09-22 첫 윈도우 시도(기계 A)가 여기서 끝났다. 배포판을 다 내려받은 **뒤에**
# HCS_E_HYPERV_NOT_INSTALLED 로 죽어서, 그 전까지는 정상으로 보인다.
#
# **한 줄로는 못 가른다 — 같은 날 두 번째 기계(B)에서 이 판정이 틀렸다.**
# 물리 기계에서 VT-x 가 켜져 있는데도 VirtualizationFirmwareEnabled=False 였다.
# 하이퍼바이저가 **이미 떠 있으면** Win32_Processor 가 False 를 보고하기 때문이다.
# 그 기계는 그 뒤 WSL2 로 Ubuntu 를 띄우고 probe 10/10 을 통과했다 — 즉 이 점검이
# 「BIOS 로 가라」 며 막은 기계가 실제로는 **되는 기계**였다.
#
# 그래서 막는 조건을 좁힌다: **게스트이고 VBS 도 안 돌 때만** 막는다. 물리 기계는
# 지표로 막지 않고 아래 WSL 구간이 `wsl.exe` 를 실제로 불러 판정하게 둔다.
# 이 스크립트는 배포판을 내려받지 않으므로 미리 막아서 아낄 것이 없다 —
# 기계 A 가 치른 값(다 받고 죽는 것)은 `wsl --install` 쪽 이야기다.
$virtEnabled = @(Get-CimInstance Win32_Processor | ForEach-Object { $_.VirtualizationFirmwareEnabled })

# VBS 는 Hyper-V 하이퍼바이저 위에서만 돌고, 그 하이퍼바이저는 VT-x 없이 안 뜬다.
# 그러니 **VBS 가 돌고 있으면 VT-x 는 켜져 있다** — Win32_Processor 가 뭐라 하든.
$vbsRunning = $false
try {
    $dg = Get-CimInstance -Namespace root\Microsoft\Windows\DeviceGuard -ClassName Win32_DeviceGuard -ErrorAction Stop
    $vbsRunning = ($dg.VirtualizationBasedSecurityStatus -eq 2)
} catch {
    # 이 클래스가 없는 기계도 있다. 없다고 해서 VT-x 가 꺼진 것은 아니다.
}

if ($virtEnabled -contains $true) {
    Write-Host "  OK  CPU 가상화 (VirtualizationFirmwareEnabled)"
} elseif ($vbsRunning) {
    # 기계 B 가 정확히 여기였다.
    Write-Host "  OK  CPU 가상화 — VBS 가 돌고 있습니다(VirtualizationFirmwareEnabled=False 는 그 때문입니다)"
} elseif (-not ($virtEnabled -contains $false)) {
    # 값이 안 읽히는 기계도 있다. 막지는 않되 조용히 넘기지도 않는다 —
    # 뒤에서 HCS_E_HYPERV_NOT_INSTALLED 가 나면 여기가 원인 후보다.
    Write-Host "  경고 VirtualizationFirmwareEnabled 를 읽지 못했습니다 — 계속하되, WSL2 가 죽으면 여기부터 의심합니다"
} else {
    $cs = Get-CimInstance Win32_ComputerSystem
    $bios = (Get-CimInstance Win32_BIOS).SMBIOSBIOSVersion
    $isGuest = ($cs.Model -match "Virtual Machine|VMware|VirtualBox|KVM|Xen") -or ($bios -match "Hyper-V|VMware|VirtualBox|SeaBIOS")
    if ($isGuest) {
        $blocked += "이 기계는 가상 머신($($cs.Model))인데 중첩 가상화가 닫혀 있습니다 — WSL2 를 못 씁니다.
     게스트 안에서는 켤 수 없습니다. 호스트에서 VM 을 끈 채로:
       Set-VMProcessor -VMName '<VM 이름>' -ExposeVirtualizationExtensions `$true
     또는 WSL1 로: wsl --set-default-version 1 (substrate 가 다르니 잰 값에 «WSL1» 을 밝혀 적습니다)"
    } else {
        # **막지 않는다.** 기계 B 에서 이 자리가 틀렸다. 지표로 판정하는 대신
        # 아래 WSL 구간이 실제로 불러 보게 두고, 거기서 죽으면 이 경고가 단서가 된다.
        Write-Host "  경고 VirtualizationFirmwareEnabled=False 인데 물리 기계입니다 — 막지 않고 아래에서 wsl 을 실제로 불러 봅니다"
        Write-Host "       WSL2 가 «가상화가 활성화되지 않은» 으로 죽으면 그때 펌웨어(BIOS/UEFI)에서 Intel VT-x / AMD-V 를 켜세요"
    }
}

# ── WSL ─────────────────────────────────────────────────────────────────────
# 읽고 쓰는 경로가 WSL 안의 tmux 다. 여기가 막히면 아래는 전부 의미가 없다.
$wsl = Get-Command wsl.exe -ErrorAction SilentlyContinue
if (-not $wsl) {
    $blocked += "wsl.exe 가 없습니다 — 관리자 PowerShell 에서: wsl --install"
} else {
    Write-Host "  OK  wsl.exe"

    # `wsl.exe` **자신의** 출력(목록·오류)은 UTF-16LE 다 — 2026-09-22 실측 확인.
    # 맞춰 읽지 않으면 «L i n u x ㈕ W i n d o w s» 로 깨져 실패 사유를 못 읽는다.
    $prevEncoding = [Console]::OutputEncoding
    try {
        [Console]::OutputEncoding = [System.Text.Encoding]::Unicode
        $distros = (& wsl.exe -l -q) 2>$null | ForEach-Object { $_.Trim() } | Where-Object { $_ }
    } finally {
        [Console]::OutputEncoding = $prevEncoding
    }

    if (-not $distros) {
        $blocked += "WSL 배포판이 없습니다 — wsl --install -d Ubuntu"
    } else {
        Write-Host ("  OK  배포판: " + ($distros -join ", "))
        if (-not $Distro) { $Distro = $distros[0] }

        # ── WSL 안의 tmux ───────────────────────────────────────────────────
        $tmux = (& wsl.exe -d $Distro -e bash -lc "command -v tmux || true") 2>$null
        if (-not ($tmux -join "").Trim()) {
            $blocked += "WSL($Distro) 안에 tmux 가 없습니다 — wsl -d $Distro -e sudo apt install tmux"
        } else {
            $tmuxVersion = ((& wsl.exe -d $Distro -e tmux -V) -join "").Trim()
            Write-Host "  OK  tmux in $Distro ($tmuxVersion)"
        }

        # 없어도 점검은 끝난다 — 쓸 때 필요할 뿐이라 경고로 남긴다.
        $claude = (& wsl.exe -d $Distro -e bash -lc "command -v claude || true") 2>$null
        if (($claude -join "").Trim()) {
            Write-Host "  OK  claude in $Distro"
        } else {
            Write-Host "  경고 WSL($Distro) 안에 claude 가 없습니다 — 받을 물음이 없습니다"
        }
    }
}

if ($blocked.Count -gt 0) {
    Write-Host ""
    Write-Host "차단: 아래를 먼저 해결하세요" -ForegroundColor Red
    $blocked | ForEach-Object { Write-Host "   - $_" -ForegroundColor Red }
    exit 2
}

# ── 테스트 (의존성 0개 — 설치할 것이 없다) ──────────────────────────────────
Write-Host ""
Write-Host "[테스트] npm test"
Push-Location $WinRoot
try {
    & npm test
    if ($LASTEXITCODE -ne 0) {
        Write-Host "테스트 실패 — 파서 규칙이 이 기계에서 다르게 돕니다. 출력을 그대로 남기세요." -ForegroundColor Red
        exit 1
    }
} finally {
    Pop-Location
}

if ($SkipProbe) { Write-Host ""; Write-Host "probe 는 건너뛰었습니다 (-SkipProbe)"; exit 0 }

# ── 실측 — HANDOFF.md 의 [미검증] 을 바꾸는 유일한 수단 ──────────────────────
Write-Host ""
Write-Host "[실측] probe — 읽기만 합니다. -Send 를 주면 키 전달까지 잽니다"
Push-Location $WinRoot
try {
    $probeArgs = @("tools/probe.js", "--distro", $Distro)
    if ($Send) { $probeArgs += "--send" }
    & node @probeArgs
    $probeExit = $LASTEXITCODE
} finally {
    Pop-Location
}

Write-Host ""
if ($probeExit -eq 0) {
    Write-Host "통과. 이 결과를 WIN/README.md 의 [검증된 것 / 안 된 것] 표에 그대로 적으세요."
} else {
    Write-Host "probe 가 실패했습니다(코드 $probeExit). 실패도 산출물입니다 — 출력을 표에 적으세요." -ForegroundColor Yellow
}
exit $probeExit
