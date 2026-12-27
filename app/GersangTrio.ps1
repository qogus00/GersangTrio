# ─────────────────────────────────────────────────────────────
#  거상 트리오  -  3계정 한 번에 접속 + 빠른 패치
#  화면은 ui.html, 실제 작업(로그인 자동화·게임 실행·패치)은 이 스크립트가 담당
#  원본 아이디어/로직: GersangStation Mini (https://github.com/byungmeo/GersangStation)
# ─────────────────────────────────────────────────────────────
$ErrorActionPreference = 'Stop'
$AppDir  = Split-Path -Parent $PSCommandPath
$BaseDir = Split-Path -Parent $AppDir
$DataDir = Join-Path $BaseDir 'data'
$LibDir  = Join-Path $DataDir 'lib'
$SettingsFile = Join-Path $DataDir 'settings.json'
$LogFile = Join-Path $DataDir 'trio.log'
[void][IO.Directory]::CreateDirectory($DataDir)

# ── 관리자 권한으로 다시 실행 (다클라 심볼릭 링크·거상 스타터 실행에 필요, 원본도 관리자 실행) ──
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    try { Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$PSCommandPath`"" } catch { }
    exit
}

Add-Type -AssemblyName System.Windows.Forms, System.Drawing, System.Security, System.IO.Compression, System.IO.Compression.FileSystem
Get-ChildItem -Path $AppDir -File | Unblock-File -ErrorAction SilentlyContinue   # 인터넷에서 받은 파일 차단 해제
Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class TrioNative {
    [DllImport("kernel32", SetLastError = true, CharSet = CharSet.Unicode)] public static extern IntPtr LoadLibrary(string path);
    [DllImport("user32")] public static extern bool SetProcessDPIAware();
}
'@
[void][TrioNative]::SetProcessDPIAware()
try {
    Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class TrioFlash {
    [StructLayout(LayoutKind.Sequential)] struct FLASHWINFO { public uint cbSize; public IntPtr hwnd; public uint dwFlags; public uint uCount; public uint dwTimeout; }
    [DllImport("user32")] static extern bool FlashWindowEx(ref FLASHWINFO pwfi);
    // 작업표시줄 단추만 깜빡임 (FLASHW_TRAY), 창을 앞으로 가져오면 멈춤 (FLASHW_TIMERNOFG) - 포커스는 빼앗지 않음
    public static void Start(IntPtr h) {
        FLASHWINFO f = new FLASHWINFO(); f.cbSize = (uint)Marshal.SizeOf(typeof(FLASHWINFO));
        f.hwnd = h; f.dwFlags = 2 | 12; f.uCount = uint.MaxValue; f.dwTimeout = 0; FlashWindowEx(ref f);
    }
}
'@
} catch { }
[Windows.Forms.Application]::EnableVisualStyles()

function Write-Log([string]$text) {
    try { Add-Content -Path $LogFile -Value ("[{0:yyyy-MM-dd HH:mm:ss}] {1}" -f (Get-Date), $text) -Encoding UTF8 } catch { }
}
Write-Log '===== 거상 트리오 시작 ====='


# ── 한 번만 실행 : 이미 켜져 있으면(알림 영역 포함) 그 창을 앞으로 불러오고 종료 ──
$created = $false
$script:Mutex = [Threading.Mutex]::new($true, 'Local\GersangTrio_Single', [ref]$created)
$script:ShowEvt = New-Object Threading.EventWaitHandle($false, [Threading.EventResetMode]::AutoReset, 'Local\GersangTrio_Show')
if (-not $created) {
    $got = $false
    try { $got = $script:Mutex.WaitOne(3000) } catch [Threading.AbandonedMutexException] { $got = $true }   # 재시작 중인 이전 창이 끝나길 잠깐 기다림
    if (-not $got) { [void]$script:ShowEvt.Set(); exit }
}

# ── 업데이트 알림 (간단 패치) ──
#    깃허브 최신 릴리스(태그 v1.2.3)가 지금 버전보다 높으면 변경 내용과 함께 알림 →
#    [예] 를 누르면 그 태그의 patch.json(파일별 SHA-256 목록)과 비교해 바뀐 파일만 받아 교체 후 다시 실행
#    (data 폴더 = 계정·비밀번호·설정은 건드리지 않음. 패치가 안 되면 새 설치 파일로 업데이트 안내)
function Get-WebText([string]$url, [int]$timeoutMs = 6000) {
    $req = [Net.HttpWebRequest]::Create($url)
    $req.Timeout = $timeoutMs; $req.ReadWriteTimeout = $timeoutMs
    $req.UserAgent = 'GersangTrio'
    $req.Accept = 'application/vnd.github+json'
    $req.Headers.Add('Cache-Control', 'no-cache')
    $res = $req.GetResponse()
    try { return (New-Object IO.StreamReader($res.GetResponseStream(), [Text.Encoding]::UTF8)).ReadToEnd() } finally { $res.Close() }
}
# 릴리스 설명에서 '… 변경 내용' 아래 목록(- 항목)만 뽑음 (없으면 설명 안의 - 항목 전체)
function Get-ReleaseHighlights([string]$body, [int]$max = 8) {
    $out = New-Object Collections.ArrayList
    if (-not $body) { return @() }
    $lines = @($body -split "`r?`n")
    $in = $false
    foreach ($l in $lines) {
        $t = $l.Trim()
        if ($t -match '^#') { $in = ($t -match '변경\s*내용'); continue }   # 제목 줄 : '… 변경 내용' 제목 아래만 모음
        if ($t -notmatch '^[-*]\s' -and $t -match '변경\s*내용') { $in = $true; continue }   # '#' 없이 쓴 제목 (항목 문장 안의 '변경 내용'은 제외)
        if ($in -and $t -match '^[-*]\s+(.+)$') { [void]$out.Add(($Matches[1] -replace '\*\*', '').Trim()) }
    }
    if ($out.Count -eq 0) { foreach ($l in $lines) { if ($l.Trim() -match '^[-*]\s+(.+)$') { [void]$out.Add(($Matches[1] -replace '\*\*', '').Trim()) } } }
    return @($out | Select-Object -First $max)
}
function Get-LocalAppVersion {
    try { return [version]([IO.File]::ReadAllText((Join-Path $AppDir 'version.txt')).Trim()) } catch { return [version]'0.0.0' }
}
function Show-TopMessage([string]$text, [string]$title, [string]$buttons = 'OK', [string]$icon = 'Information', $at = $null) {
    # 보이지 않는 '항상 위' 창을 주인으로 삼아 메시지 상자를 모든 창보다 앞에 띄움 ($at: 상자를 띄울 화면 위치)
    $pos = $(if ($at) { $at } else { New-Object Drawing.Point(-32000, -32000) })
    $owner = New-Object Windows.Forms.Form -Property @{ TopMost = $true; ShowInTaskbar = $false; FormBorderStyle = 'None'; Opacity = 0 }
    $owner.StartPosition = 'Manual'; $owner.Location = $pos; $owner.Size = New-Object Drawing.Size(1, 1)
    $owner.Show(); $owner.Activate()
    try { return [Windows.Forms.MessageBox]::Show($owner, $text, $title, $buttons, $icon) } finally { $owner.Close(); $owner.Dispose() }
}
function Show-WaitForm([string]$text) {
    $f = New-Object Windows.Forms.Form -Property @{ Text = '거상 트리오 - 업데이트'; TopMost = $true; StartPosition = 'CenterScreen'; FormBorderStyle = 'FixedDialog'; MaximizeBox = $false; MinimizeBox = $false; ControlBox = $false; ClientSize = (New-Object Drawing.Size(360, 70)) }
    $l = New-Object Windows.Forms.Label -Property @{ Text = $text; AutoSize = $false; Dock = 'Fill'; TextAlign = 'MiddleCenter' }
    $f.Controls.Add($l); $f.Show(); $f.Refresh()
    return $f
}
function Get-Sha256([string]$path) {
    if (-not (Test-Path -LiteralPath $path)) { return '' }
    return (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLower()
}
function Restart-Trio {
    Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$PSCommandPath`""
    try { $script:Mutex.ReleaseMutex() } catch { }
    exit
}
# 패치가 불가능할 때 : 최신 설치 파일을 받아 실행 (같은 폴더에 덮어씀)
function Invoke-SetupUpdate($rel, [string]$repo, [version]$remoteVer) {
    $url = ''
    foreach ($a in @($rel.assets)) { if ([string]$a.name -like '*.exe') { $url = [string]$a.browser_download_url; break } }
    if (-not $url) { [void](Show-TopMessage "새 설치 파일을 찾지 못했습니다.`n직접 받기: https://github.com/$repo/releases/latest" '거상 트리오 - 업데이트' 'OK' 'Warning'); return }
    $setup = Join-Path ([IO.Path]::GetTempPath()) "GersangTrio_Setup_$remoteVer.exe"
    $w = Show-WaitForm "새 설치 파일(v$remoteVer)을 내려받는 중입니다..."
    try { $wc = New-Object Net.WebClient; $wc.Headers.Add('User-Agent', 'GersangTrio'); $wc.DownloadFile($url, $setup) }
    catch { Write-Log "설치 파일 받기 실패: $($_.Exception.Message)"; $setup = '' }
    finally { $w.Close(); $w.Dispose() }
    if (-not $setup -or (Get-Item $setup).Length -lt 100KB) { [void](Show-TopMessage "새 설치 파일을 내려받지 못했습니다. 지금 버전으로 실행합니다." '거상 트리오 - 업데이트' 'OK' 'Warning'); return }
    Unblock-File $setup -ErrorAction SilentlyContinue
    Write-Log "새 설치 파일 실행: $setup"
    Start-Process -FilePath $setup -ArgumentList "/UPDATE /D=$BaseDir"
    try { $script:Mutex.ReleaseMutex() } catch { }
    exit
}
function Invoke-UpdateCheck {
    # 실행 중 [업데이트] 버튼으로 다시 켜진 경우 → 다시 묻지 않고 바로 패치
    $auto = ($env:GERSANGTRIO_AUTOUPDATE -eq '1')
    Remove-Item Env:GERSANGTRIO_AUTOUPDATE -ErrorAction SilentlyContinue
    $cfgFile = Join-Path $AppDir 'update.json'
    if (-not (Test-Path $cfgFile)) { return }
    $cfg = [IO.File]::ReadAllText($cfgFile, [Text.Encoding]::UTF8) | ConvertFrom-Json
    $repo = [string]$cfg.repo
    if (-not $repo) { return }
    $localVer = Get-LocalAppVersion
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

    # 1) 최신 릴리스 확인 (Draft·Pre-release 제외)
    $rel = (Get-WebText "https://api.github.com/repos/$repo/releases/latest") | ConvertFrom-Json
    $tag = ([string]$rel.tag_name).Trim()
    if ($tag -notmatch '(\d+\.\d+(\.\d+)?)') { throw "릴리스 태그에서 버전을 읽을 수 없습니다: $tag" }
    $remoteVer = [version]$Matches[1]
    if ($remoteVer -le $localVer) { return }
    Write-Log "업데이트 발견: v$localVer → v$remoteVer"

    # 2) 패치 목록(patch.json)과 내 파일 비교 → 바뀐 파일만 고름
    $raw = "https://raw.githubusercontent.com/$repo/$tag"
    $changed = New-Object Collections.ArrayList; $removed = New-Object Collections.ArrayList
    $manifest = $null; $needSetup = $false
    try { $manifest = (Get-WebText "$raw/patch.json?t=$([DateTime]::Now.Ticks)") | ConvertFrom-Json } catch { Write-Log "patch.json 읽기 실패: $($_.Exception.Message)" }
    if ($manifest) {
        if ($manifest.minVersion -and $localVer -lt [version][string]$manifest.minVersion) { $needSetup = $true }
        foreach ($p in $manifest.files.PSObject.Properties) {
            $rel_path = [string]$p.Name
            if ($rel_path -match '(^|[\\/])\.\.([\\/]|$)' -or $rel_path -match '^[\\/]|:' -or $rel_path -like 'data/*') { continue }   # 설치 폴더 밖·data 폴더는 패치 안 함
            $local = Join-Path $BaseDir ($rel_path -replace '/', '\')
            if ((Get-Sha256 $local) -ne ([string]$p.Value).ToLower()) { [void]$changed.Add($rel_path) }
        }
        foreach ($d in @($manifest.delete)) {
            $dp = [string]$d
            if (-not $dp -or $dp -match '\.\.' -or $dp -match '^[\\/]|:' -or $dp -like 'data/*') { continue }
            if (Test-Path -LiteralPath (Join-Path $BaseDir ($dp -replace '/', '\'))) { [void]$removed.Add($dp) }
        }
    } else { $needSetup = $true }

    # 3) 알림
    $notes = ((Get-ReleaseHighlights ([string]$rel.body) 10) | ForEach-Object { '· ' + $_ }) -join "`n"
    $msg = "거상 트리오 새 버전이 나왔습니다.`n`n  현재 버전 : v$localVer`n  새 버전   : v$remoteVer"
    if ($notes) { $msg += "`n`n[변경 내용]`n$notes" }
    if ($needSetup) { $msg += "`n`n이번 버전은 새 설치 파일로 업데이트해야 합니다.`n지금 설치 파일을 받아 실행할까요?" }
    else {
        $names = @($changed | ForEach-Object { '  · ' + $_ }) + @($removed | ForEach-Object { '  · (삭제) ' + $_ })
        $msg += "`n`n[패치할 파일 $($changed.Count + $removed.Count)개]`n" + (($names | Select-Object -First 10) -join "`n")
        if ($names.Count -gt 10) { $msg += "`n  · 외 $($names.Count - 10)개" }
        $msg += "`n`n지금 패치할까요?`n(계정·비밀번호·설정은 그대로 유지됩니다)"
    }
    $ans = $(if ($auto) { 'Yes' } else { Show-TopMessage $msg '거상 트리오 - 업데이트 알림' 'YesNo' 'Information' })
    if ($ans -ne 'Yes') { Write-Log "업데이트 보류 (사용자 선택): v$remoteVer"; return }
    if ($needSetup) { Invoke-SetupUpdate $rel $repo $remoteVer; return }

    # 4) 바뀐 파일만 임시 폴더로 받아 SHA-256 확인 → 모두 맞으면 한꺼번에 교체
    $tmp = Join-Path $DataDir 'patch_tmp'
    if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force }
    [void][IO.Directory]::CreateDirectory($tmp)
    $w = Show-WaitForm "패치 파일을 내려받는 중입니다... ($($changed.Count)개)"
    $fail = ''
    try {
        $wc = New-Object Net.WebClient; $wc.Headers.Add('User-Agent', 'GersangTrio')
        foreach ($f in $changed) {
            $enc = (($f -split '/') | ForEach-Object { [Uri]::EscapeDataString($_) }) -join '/'
            $dst = Join-Path $tmp ($f -replace '/', '\')
            [void][IO.Directory]::CreateDirectory((Split-Path -Parent $dst))
            $wc.DownloadFile("$raw/$enc", $dst)
            $want = ([string]$manifest.files.$f).ToLower()
            if ((Get-Sha256 $dst) -ne $want) { $fail = "파일 확인 실패: $f"; break }
        }
    } catch { $fail = $_.Exception.Message }
    finally { $w.Close(); $w.Dispose() }
    if ($fail) {
        Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        Write-Log "패치 실패: $fail"
        $a2 = Show-TopMessage "패치 파일을 받지 못했습니다.`n($fail)`n`n대신 새 설치 파일로 업데이트할까요?`n[아니요] 를 누르면 지금 버전으로 실행합니다." '거상 트리오 - 업데이트' 'YesNo' 'Warning'
        if ($a2 -eq 'Yes') { Invoke-SetupUpdate $rel $repo $remoteVer }
        return
    }
    foreach ($f in $changed) {
        $src = Join-Path $tmp ($f -replace '/', '\'); $dst = Join-Path $BaseDir ($f -replace '/', '\')
        [void][IO.Directory]::CreateDirectory((Split-Path -Parent $dst))
        Copy-Item -LiteralPath $src -Destination $dst -Force
        Unblock-File -LiteralPath $dst -ErrorAction SilentlyContinue
    }
    foreach ($d in $removed) { Remove-Item -LiteralPath (Join-Path $BaseDir ($d -replace '/', '\')) -Force -ErrorAction SilentlyContinue }
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
    [IO.File]::WriteAllText((Join-Path $AppDir 'version.txt'), "$remoteVer")   # patch.json 에 version.txt 가 없어도 버전은 올림
    try { Set-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\GersangTrio' -Name DisplayVersion -Value "$remoteVer" -ErrorAction Stop } catch { }
    [IO.File]::WriteAllText((Join-Path $DataDir 'update_pending.txt'), "$localVer→$remoteVer")
    Write-Log "패치 완료: v$localVer → v$remoteVer ($($changed.Count)개 교체, $($removed.Count)개 삭제), 다시 시작"
    Restart-Trio
}
try { Invoke-UpdateCheck } catch { Write-Log "업데이트 확인 건너뜀: $($_.Exception.Message)" }

# ── WebView2 라이브러리 준비 (최초 1회 NuGet 에서 내려받음) ──
function Get-ProcArch {
    $a = ''
    try { $a = [Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture.ToString() } catch { }
    if (-not $a) { $a = $(if ([Environment]::Is64BitProcess) { 'X64' } else { 'X86' }) }
    switch ($a) { 'X64' { 'win-x64' } 'Arm64' { 'win-arm64' } default { 'win-x86' } }
}
function Get-PeMachine([string]$path) {   # DLL 이 x64/x86/ARM64 중 무엇용인지
    try {
        $b = [IO.File]::ReadAllBytes($path)
        $pe = [BitConverter]::ToInt32($b, 0x3C)
        return [int][BitConverter]::ToUInt16($b, $pe + 4)
    } catch { return 0 }
}
function Ensure-WebView2Lib([bool]$force = $false) {
    $arch = Get-ProcArch
    $want = @{ 'win-x64' = 0x8664; 'win-x86' = 0x14C; 'win-arm64' = 0xAA64 }[$arch]
    $core = Join-Path $LibDir 'Microsoft.Web.WebView2.Core.dll'
    $winf = Join-Path $LibDir 'Microsoft.Web.WebView2.WinForms.dll'
    $load = Join-Path $LibDir 'WebView2Loader.dll'
    $stamp = Join-Path $LibDir 'layout2.txt'
    if (-not $force -and (Test-Path $core) -and (Test-Path $winf) -and (Test-Path $stamp) -and ((Get-PeMachine $load) -eq $want)) { return }
    Write-Log "WebView2 구성 요소 준비 ($arch)"
    if (Test-Path $LibDir) { Remove-Item $LibDir -Recurse -Force -ErrorAction SilentlyContinue }
    [void][IO.Directory]::CreateDirectory($LibDir)
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $nupkg = Join-Path $DataDir 'webview2.nupkg'
    (New-Object Net.WebClient).DownloadFile('https://www.nuget.org/api/v2/package/Microsoft.Web.WebView2/1.0.2903.40', $nupkg)
    $zip = [IO.Compression.ZipFile]::OpenRead($nupkg)
    try {
        foreach ($en in $zip.Entries) {
            $fn = $en.FullName
            if ($fn -match '^lib/net462/Microsoft\.Web\.WebView2\.(Core|WinForms)\.dll$') {
                [IO.Compression.ZipFileExtensions]::ExtractToFile($en, (Join-Path $LibDir $en.Name), $true)
            }
            elseif ($fn -match '^runtimes/(win-[a-z0-9]+)/native/WebView2Loader\.dll$') {   # 모든 아키텍처 보관 (원래 NuGet 구조)
                $dir = Join-Path $LibDir ("runtimes\{0}\native" -f $Matches[1])
                [void][IO.Directory]::CreateDirectory($dir)
                [IO.Compression.ZipFileExtensions]::ExtractToFile($en, (Join-Path $dir 'WebView2Loader.dll'), $true)
            }
        }
    } finally { $zip.Dispose() }
    if (-not (Test-Path $core)) {   # 구버전 패키지 구조 대비
        $zip = [IO.Compression.ZipFile]::OpenRead($nupkg)
        try { foreach ($en in $zip.Entries) { if ($en.FullName -match '^lib/net4[0-9]*/Microsoft\.Web\.WebView2\.(Core|WinForms)\.dll$') { [IO.Compression.ZipFileExtensions]::ExtractToFile($en, (Join-Path $LibDir $en.Name), $true) } } } finally { $zip.Dispose() }
    }
    Copy-Item (Join-Path $LibDir "runtimes\$arch\native\WebView2Loader.dll") $load -Force
    Remove-Item $nupkg -Force -ErrorAction SilentlyContinue
    Get-ChildItem $LibDir -Recurse -File | Unblock-File -ErrorAction SilentlyContinue
    if ((Get-PeMachine $load) -ne $want) { throw "WebView2Loader.dll 형식이 맞지 않습니다 ($arch)" }
    [IO.File]::WriteAllText($stamp, "1.0.2903.40 $arch")
}
try {
    Ensure-WebView2Lib
    if ([TrioNative]::LoadLibrary((Join-Path $LibDir 'WebView2Loader.dll')) -eq [IntPtr]::Zero) {
        Ensure-WebView2Lib $true   # 불러오기 실패 → 다시 받기
        if ([TrioNative]::LoadLibrary((Join-Path $LibDir 'WebView2Loader.dll')) -eq [IntPtr]::Zero) { throw "WebView2Loader.dll 을 불러오지 못했습니다 (오류 $([Runtime.InteropServices.Marshal]::GetLastWin32Error()))" }
    }
    Write-Log ("프로세스 {0} / WebView2Loader 0x{1:X}" -f (Get-ProcArch), (Get-PeMachine (Join-Path $LibDir 'WebView2Loader.dll')))
    Add-Type -Path (Join-Path $LibDir 'Microsoft.Web.WebView2.Core.dll')
    Add-Type -Path (Join-Path $LibDir 'Microsoft.Web.WebView2.WinForms.dll')
} catch {
    Write-Log "WebView2 준비 실패: $($_.Exception.Message)"
    [Windows.Forms.MessageBox]::Show("화면 구성 요소(WebView2)를 준비하지 못했습니다.`n인터넷 연결을 확인한 뒤 다시 실행해주세요.`n`n$($_.Exception.Message)", '거상 트리오', 'OK', 'Error') | Out-Null
    exit
}

# ── 상수 ──
$UrlMain   = 'https://www.gersang.co.kr/main/index.gs?'
$UrlLogout = 'https://www.gersang.co.kr/member/logoutProc.gs'
$UrlStarterSetup = 'https://akgersang.xdn.kinxcdn.com//PatchFile/Gersang_Web/GersangStarterSetup.exe'
$WorkerPath = Join-Path $AppDir 'patch-worker.ps1'

# ─────────────────────────────────────────────────────────────
#  설정 (data\settings.json) - 비밀번호는 Windows DPAPI(현재 사용자)로 암호화
# ─────────────────────────────────────────────────────────────
function Protect-Text([string]$s) {
    [Convert]::ToBase64String([Security.Cryptography.ProtectedData]::Protect([Text.Encoding]::UTF8.GetBytes($s), $null, [Security.Cryptography.DataProtectionScope]::CurrentUser))
}
function Unprotect-Text([string]$s) {
    [Text.Encoding]::UTF8.GetString([Security.Cryptography.ProtectedData]::Unprotect([Convert]::FromBase64String($s), $null, [Security.Cryptography.DataProtectionScope]::CurrentUser))
}

function New-DefaultSettings {
    @{
        clientPaths   = @('', '', '')
        accounts      = (New-Object Collections.ArrayList)
        presets       = @(1..4 | ForEach-Object { @{ name = "프리셋 $_"; slots = @('', '', ''); clientPaths = @('', '', ''); server = 'main' } })
        server        = 'main'
        currentPreset = 0
        deleteAfter   = $true
        autoLaunch    = $true
        uiScale       = 1.0
        uiTheme       = 'gold'          # 트리오 디자인 테마 (gold·mono·blue·green·beige·user)
        uiThemeUser   = '#7a5c99'       # '사용자' 테마 색상
        winBounds     = ''              # 트리오 창 위치·크기 "x,y,너비,높이" (옮기거나 크기를 바꾸면 자동 저장)
        followDisplay = $true
        lastAccounts  = @('', '', '')
        lastByPath    = @{}
        sessions      = @('', '', '')
        sessionsAt    = @('', '', '')   # 클라별 '실제로 로그인한 시각' (게임 실행 인증 만료 판단용)
        reloginHours  = 2.0             # 로그인한 지 이 시간이 지나면 게임 실행 전에 다시 로그인 (FA055 방지)
    }
}

function Get-ServerInfo([string]$server) {
    if ($server -eq 'test') { return @{ Name = '테섭'; Ini = 'GerSangKRTest.ini'; Reg = 'TestPath'; Socket = 'test'; Patch = 'Test_Server' } }
    return @{ Name = '본섭'; Ini = 'GerSangKR.ini'; Reg = 'InstallPath'; Socket = 'main'; Patch = 'Gersang_Server' }
}
function Detect-Server([string]$path) {   # 폴더 안의 ini 로 본섭/테섭 판별
    if ($path -and (Test-Path (Join-Path $path 'GerSangKRTest.ini')) -and -not (Test-Path (Join-Path $path 'GerSangKR.ini'))) { return 'test' }
    if ($path -and (Test-Path (Join-Path $path 'GerSangKR.ini'))) { return 'main' }
    return $null
}

function To-Paths3($arr) {
    $a = @($arr)
    return @(0..2 | ForEach-Object { if ($_ -lt $a.Count -and $a[$_]) { [string]$a[$_] } else { '' } })
}
# 프리셋마다 클라 경로를 따로 가짐 (비어 있으면 기존 공통 경로로 채움)
function Normalize-Presets($s) {
    foreach ($pr in $s.presets) {
        if (-not $pr.clientPaths -or -not (@($pr.clientPaths) -join '')) { $pr.clientPaths = @($s.clientPaths) }
        else { $pr.clientPaths = To-Paths3 $pr.clientPaths }
    }
}

function Load-Settings {
    $s = New-DefaultSettings
    if (-not (Test-Path $SettingsFile)) { return $s }
    try {
        $j = [IO.File]::ReadAllText($SettingsFile, [Text.Encoding]::UTF8) | ConvertFrom-Json
        if ($j.clientPaths) { $cp = @($j.clientPaths); $s.clientPaths = @(0..2 | ForEach-Object { if ($_ -lt $cp.Count -and $cp[$_]) { [string]$cp[$_] } else { '' } }) }
        foreach ($a in @($j.accounts)) {
            if ($a -and $a.id) { [void]$s.accounts.Add(@{ id = [string]$a.id; pw = [string]$a.pw; nick = [string]$a.nick; otp = [bool]$a.otp }) }
        }
        if ($j.presets) {
            $ps = @($j.presets)
            $s.presets = @(0..3 | ForEach-Object {
                $i = $_
                if ($i -lt $ps.Count -and $ps[$i]) {
                    $sl = @($ps[$i].slots)
                    @{ name = [string]$ps[$i].name; slots = @(0..2 | ForEach-Object { if ($_ -lt $sl.Count -and $sl[$_]) { [string]$sl[$_] } else { '' } }); clientPaths = $(if ($ps[$i].clientPaths) { To-Paths3 $ps[$i].clientPaths } else { $null }); server = $(if ($ps[$i].server -eq 'test') { 'test' } else { 'main' }) }
                } else { @{ name = "프리셋 $($i+1)"; slots = @('', '', ''); clientPaths = $null; server = 'main' } }
            })
        }
        if ($null -ne $j.currentPreset) { $s.currentPreset = [int]$j.currentPreset }
        if ($null -ne $j.deleteAfter) { $s.deleteAfter = [bool]$j.deleteAfter }
        if ($null -ne $j.autoLaunch) { $s.autoLaunch = [bool]$j.autoLaunch }
        if ($null -ne $j.uiScale) { $s.uiScale = [double]$j.uiScale }
        if ($j.uiTheme) { $s.uiTheme = [string]$j.uiTheme }
        if ($j.uiThemeUser -and [string]$j.uiThemeUser -match '^#[0-9a-fA-F]{6}$') { $s.uiThemeUser = [string]$j.uiThemeUser }
        if ($j.winBounds) { $s.winBounds = [string]$j.winBounds }
        if ($null -ne $j.followDisplay) { $s.followDisplay = [bool]$j.followDisplay }
        if ($j.sessionsAt) { $sa = @($j.sessionsAt); $s.sessionsAt = @(0..2 | ForEach-Object { if ($_ -lt $sa.Count -and $sa[$_]) { [string]$sa[$_] } else { '' } }) }
        if ($null -ne $j.reloginHours -and [double]$j.reloginHours -gt 0) { $s.reloginHours = [double]$j.reloginHours }
        if ($j.sessions) { $se = @($j.sessions); $s.sessions = @(0..2 | ForEach-Object { if ($_ -lt $se.Count -and $se[$_]) { [string]$se[$_] } else { '' } }) }
        if ($j.lastByPath) { foreach ($pp in $j.lastByPath.PSObject.Properties) { $s.lastByPath[$pp.Name] = [string]$pp.Value } }
        if ($j.lastAccounts) { $la = @($j.lastAccounts); $s.lastAccounts = @(0..2 | ForEach-Object { if ($_ -lt $la.Count -and $la[$_]) { [string]$la[$_] } else { '' } }) }
    } catch { Write-Log "설정 읽기 실패: $($_.Exception.Message)" }
    if ($s.currentPreset -lt 0 -or $s.currentPreset -gt 3) { $s.currentPreset = 0 }
    Normalize-Presets $s
    # 예전 '클라 번호별' 화면 설정 기록 → '폴더별' 기록으로 옮김
    for ($i = 0; $i -lt 3; $i++) { if ($s.lastAccounts[$i] -and $s.clientPaths[$i] -and -not $s.lastByPath.ContainsKey($s.clientPaths[$i].ToLower())) { $s.lastByPath[$s.clientPaths[$i].ToLower()] = $s.lastAccounts[$i] } }
    foreach ($pr in $s.presets) { if ($pr.server -ne 'test') { $pr.server = 'main' } }
    $s.clientPaths = @($s.presets[$s.currentPreset].clientPaths)   # 지금 쓰는 경로 = 선택된 프리셋의 경로
    $s.server = $s.presets[$s.currentPreset].server
    return $s
}
function Sync-ActivePaths {
    $script:Settings.clientPaths = @($script:Settings.presets[$script:Settings.currentPreset].clientPaths)
    $script:Settings.server = [string]$script:Settings.presets[$script:Settings.currentPreset].server
    $script:PidDir = @{}; $script:RunningPrev = ''
}

function Save-Settings {
    $json = ConvertTo-Json -InputObject $script:Settings -Depth 8
    [IO.File]::WriteAllText($SettingsFile, $json, (New-Object Text.UTF8Encoding($false)))
}

function Find-Account([string]$id) {
    foreach ($a in $script:Settings.accounts) { if ($a.id -ieq $id) { return $a } }
    return $null
}

function Get-FullPath([string]$p) {
    if ([string]::IsNullOrWhiteSpace($p)) { return '' }
    try { return [IO.Path]::GetFullPath($p.Trim()).TrimEnd('\') } catch { return $p.Trim() }
}

$script:Settings = Load-Settings

# ─────────────────────────────────────────────────────────────
#  화면 ↔ 스크립트 통신
# ─────────────────────────────────────────────────────────────
$script:UiReady = $false
$script:Version = @{ current = $null; latest = $null }

function Send-UI($obj) {
    if (-not $script:UiReady) { return }
    try { $script:UiWv.CoreWebView2.PostWebMessageAsJson((ConvertTo-Json -InputObject $obj -Depth 8 -Compress)) } catch { Write-Log "Send-UI 실패: $($_.Exception.Message)" }
}
function Log([string]$text, [string]$level = 'info') {
    Write-Log $text
    Send-UI @{ type = 'log'; text = $text; level = $level; time = (Get-Date).ToString('HH:mm:ss') }
}
function Toast([string]$text, [string]$level = 'info') { Send-UI @{ type = 'toast'; text = $text; level = $level } }

function Get-StarterPath {
    try {
        $v = (Get-ItemProperty -Path 'Registry::HKEY_CLASSES_ROOT\Gersang\shell\open\command' -ErrorAction Stop).'(default)'
        if ($v -match '^\s*"([^"]+)"') { $v = $Matches[1] } else { $v = ($v -replace '"', '') -replace '\s+%\d.*$', '' }
        if (Test-Path $v) { return $v }
    } catch { }
    return $null
}

function Send-State {
    $accs = @(foreach ($a in $script:Settings.accounts) { @{ id = $a.id; nick = $a.nick; otp = [bool]$a.otp; hasPw = -not [string]::IsNullOrEmpty($a.pw) } })
    Send-UI @{
        type = 'state'
        clientPaths = $script:Settings.clientPaths
        presets = $script:Settings.presets
        currentPreset = $script:Settings.currentPreset
        deleteAfter = $script:Settings.deleteAfter
        autoLaunch = $script:Settings.autoLaunch
        uiScale = $script:Settings.uiScale
        uiTheme = $script:Settings.uiTheme
        uiThemeUser = $script:Settings.uiThemeUser
        server = $script:Settings.server
        followDisplay = $script:Settings.followDisplay
        accounts = $accs
        version = $script:Version
        starterOk = [bool](Get-StarterPath)
        appVersion = $(try { [IO.File]::ReadAllText((Join-Path $AppDir 'version.txt')).Trim() } catch { '' })
    }
}

# ─────────────────────────────────────────────────────────────
#  기존 거상스테이션(GersangStation.dll.config) 설정 가져오기
#  - 비밀번호는 같은 PC·같은 Windows 계정이면 그대로 복호화 가능(동일 DPAPI 방식)
# ─────────────────────────────────────────────────────────────
function Import-StationConfig([string]$path) {
    [xml]$x = [IO.File]::ReadAllText($path, [Text.Encoding]::UTF8)
    $map = @{}
    foreach ($n in $x.configuration.appSettings.add) { $map[[string]$n.key] = [string]$n.value }
    $ids = @(([string]$map['account_list']).Split(';') | Where-Object { $_ })
    $added = 0; $badPw = 0
    foreach ($id in $ids) {
        $pw = [string]$map[$id]
        try { [void](Unprotect-Text $pw) } catch { $badPw++; $pw = '' }
        $nick = [string]$map["${id}_nickname"]
        $exist = Find-Account $id
        if ($exist) { if ($pw) { $exist.pw = $pw }; if ($nick) { $exist.nick = $nick } }
        else { [void]$script:Settings.accounts.Add(@{ id = $id; pw = $pw; nick = $(if ($nick) { $nick } else { $id }); otp = $true }); $added++ }
    }
    $imp = @(1..3 | ForEach-Object { $p = [string]$map["client_path_$_"]; if ($p) { Get-FullPath $p } else { '' } })
    if ($imp -join '') {
        foreach ($pr in $script:Settings.presets) { if (-not (@($pr.clientPaths) -join '')) { $pr.clientPaths = @($imp) } }
        $script:Settings.presets[$script:Settings.currentPreset].clientPaths = @($imp)
    }
    foreach ($pi in 1..4) {
        $v = [string]$map["current_comboBox_index_preset_$pi"]
        if (-not $v) { continue }
        $idx = $v.Split(';')
        $script:Settings.presets[$pi - 1].slots = @(0..2 | ForEach-Object {
            $k = 0; [void][int]::TryParse($idx[$_], [ref]$k)
            if ($k -ge 1 -and $k -le $ids.Count) { $ids[$k - 1] } else { '' }   # 0=미선택, 그 뒤는 SNS(미지원)
        })
    }
    $cp = 0; if ([int]::TryParse([string]$map['current_preset'], [ref]$cp) -and $cp -ge 1 -and $cp -le 4) { $script:Settings.currentPreset = $cp - 1 }
    if ($imp -join '') { $script:Settings.presets[$script:Settings.currentPreset].clientPaths = @($imp); $script:Settings.presets[$script:Settings.currentPreset].server = 'main' }
    # 거상스테이션의 테섭 경로 → 본섭 경로와 같은 빈 프리셋(또는 마지막 프리셋)에 테섭으로 등록
    $impT = @(1..3 | ForEach-Object { $p = [string]$map["client_path_test_$_"]; if ($p) { Get-FullPath $p } else { '' } })
    if ($impT -join '') {
        $tgt = $null
        foreach ($pr in $script:Settings.presets) { if ($pr.server -eq 'test') { $tgt = $pr; break } }
        if (-not $tgt) { for ($k = 3; $k -ge 0; $k--) { if ($k -ne $script:Settings.currentPreset -and -not (@($script:Settings.presets[$k].slots) -join '')) { $tgt = $script:Settings.presets[$k]; break } } }
        if (-not $tgt) { $tgt = $script:Settings.presets[3] }
        $tgt.clientPaths = @($impT); $tgt.server = 'test'
        if ($tgt.name -like '프리셋 *') { $tgt.name = '테섭' }
        Log "거상스테이션의 테섭 클라 경로를 '$($tgt.name)' 프리셋에 등록했습니다." 'ok'
    }
    Sync-ActivePaths
    Save-Settings
    $msg = "거상스테이션 설정을 가져왔습니다. (새 계정 $added개, 클라 경로·프리셋 포함)"
    if ($badPw) { $msg += " / 비밀번호 $badPw개는 이 PC에서 풀 수 없어 다시 입력이 필요합니다." }
    Log $msg 'ok'
    Send-State
}

# ─────────────────────────────────────────────────────────────
#  내 설정 백업 파일 (.trio) - 계정·비밀번호·클라 경로·프리셋을 한 파일로
#  백업 비밀번호로 AES-256 암호화 → 다른 PC·다른 Windows 계정에서도 불러오기 가능
# ─────────────────────────────────────────────────────────────
function Get-BackupKeys([string]$pass, [byte[]]$salt) {
    $kdf = New-Object Security.Cryptography.Rfc2898DeriveBytes -ArgumentList $pass, $salt, 200000
    $k = $kdf.GetBytes(32); $m = $kdf.GetBytes(32); $kdf.Dispose()
    return @{ Key = $k; Mac = $m }
}
function Get-Hmac([byte[]]$key, [byte[]]$data) {
    $h = New-Object Security.Cryptography.HMACSHA256 -ArgumentList (, $key)
    try { return $h.ComputeHash($data) } finally { $h.Dispose() }
}

function Export-Backup([string]$path, [string]$pass) {
    $bad = 0
    $accs = @(foreach ($a in $script:Settings.accounts) {
        $pw = ''; try { if ($a.pw) { $pw = Unprotect-Text $a.pw } } catch { $bad++ }
        @{ id = $a.id; nick = $a.nick; otp = [bool]$a.otp; pw = $pw }
    })
    $payload = @{ format = 'GersangTrioBackup'; v = 1; created = (Get-Date).ToString('yyyy-MM-dd HH:mm'); accounts = $accs
        clientPaths = $script:Settings.clientPaths; presets = $script:Settings.presets; currentPreset = $script:Settings.currentPreset
        deleteAfter = $script:Settings.deleteAfter }
    $plain = [Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject $payload -Depth 8 -Compress))
    $salt = New-Object byte[] 16; [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($salt)
    $keys = Get-BackupKeys $pass $salt
    $aes = [Security.Cryptography.Aes]::Create(); $aes.Key = $keys.Key; $aes.GenerateIV()
    $enc = $aes.CreateEncryptor(); $ct = $enc.TransformFinalBlock($plain, 0, $plain.Length); $iv = $aes.IV; $aes.Dispose()
    [Array]::Clear($plain, 0, $plain.Length)
    $mac = Get-Hmac $keys.Mac ([byte[]]($salt + $iv + $ct))
    $file = @{ format = 'GersangTrioBackup'; v = 1; created = $payload.created; accounts = $accs.Count
        salt = [Convert]::ToBase64String($salt); iv = [Convert]::ToBase64String($iv); data = [Convert]::ToBase64String($ct); mac = [Convert]::ToBase64String($mac) }
    [IO.File]::WriteAllText($path, (ConvertTo-Json -InputObject $file -Depth 3), (New-Object Text.UTF8Encoding($false)))
    $msg = "내 설정을 저장했습니다: $path (계정 $($accs.Count)개)"
    if ($bad) { $msg += " / 비밀번호 $bad개는 이 PC에서 풀 수 없어 빈 값으로 저장됨" }
    Log $msg 'ok'; Toast '설정 파일을 저장했습니다.' 'ok'
}

function Import-Backup([string]$path, [string]$pass) {
    $f = [IO.File]::ReadAllText($path, [Text.Encoding]::UTF8) | ConvertFrom-Json
    if ($f.format -ne 'GersangTrioBackup') { throw '거상 트리오 설정 파일이 아닙니다' }
    $salt = [Convert]::FromBase64String($f.salt); $iv = [Convert]::FromBase64String($f.iv); $ct = [Convert]::FromBase64String($f.data)
    $keys = Get-BackupKeys $pass $salt
    $mac = Get-Hmac $keys.Mac ([byte[]]($salt + $iv + $ct))
    if ([Convert]::ToBase64String($mac) -ne [string]$f.mac) { throw '백업 비밀번호가 맞지 않습니다' }
    $aes = [Security.Cryptography.Aes]::Create(); $aes.Key = $keys.Key; $aes.IV = $iv
    $dec = $aes.CreateDecryptor(); $plain = $dec.TransformFinalBlock($ct, 0, $ct.Length); $aes.Dispose()
    $j = [Text.Encoding]::UTF8.GetString($plain) | ConvertFrom-Json
    [Array]::Clear($plain, 0, $plain.Length)
    $n = 0
    foreach ($a in @($j.accounts)) {
        if (-not $a -or -not $a.id) { continue }
        $enc = $(if ($a.pw) { Protect-Text ([string]$a.pw) } else { '' })
        $exist = Find-Account ([string]$a.id)
        if ($exist) { if ($enc) { $exist.pw = $enc }; $exist.nick = [string]$a.nick; $exist.otp = [bool]$a.otp }
        else { [void]$script:Settings.accounts.Add(@{ id = [string]$a.id; pw = $enc; nick = [string]$a.nick; otp = [bool]$a.otp }) }
        $n++
    }
    $glob = @((To-Paths3 $j.clientPaths) | ForEach-Object { Get-FullPath $_ })
    if ($j.presets) {
        $ps = @($j.presets)
        for ($i = 0; $i -lt 4 -and $i -lt $ps.Count; $i++) {
            $pp = $(if ($ps[$i].clientPaths -and (@($ps[$i].clientPaths) -join '')) { @((To-Paths3 $ps[$i].clientPaths) | ForEach-Object { Get-FullPath $_ }) } else { $glob })
            $script:Settings.presets[$i] = @{ name = [string]$ps[$i].name; slots = To-Paths3 $ps[$i].slots; clientPaths = @($pp); server = $(if ($ps[$i].server -eq 'test') { 'test' } else { 'main' }) }
        }
    }
    if ($null -ne $j.currentPreset) { $script:Settings.currentPreset = [int]$j.currentPreset }
    Sync-ActivePaths
    if ($null -ne $j.deleteAfter) { $script:Settings.deleteAfter = [bool]$j.deleteAfter }
    Save-Settings
    Log "설정 파일을 불러왔습니다 (계정 $n개, $($f.created) 저장본)" 'ok'
    Toast '설정을 불러왔습니다.' 'ok'
    Send-State; $script:RunningPrev = ''
    if ($script:Settings.clientPaths[0]) { Start-Worker 'version' }
}

# ─────────────────────────────────────────────────────────────
#  클라이언트 경로 검사 / 실행 중인 클라 확인
# ─────────────────────────────────────────────────────────────
function Test-ClientPath([int]$i) {
    $p = $script:Settings.clientPaths[$i]
    if ([string]::IsNullOrWhiteSpace($p)) { return '클라 경로가 지정되지 않았습니다' }
    if (-not (Test-Path (Join-Path $p 'Run.exe'))) { return "Run.exe 가 없습니다 ($p)" }
    if (-not (Test-Path (Join-Path $p 'Online\Map'))) { return "Online\Map 폴더가 없습니다 ($p)" }
    $si = Get-ServerInfo $script:Settings.server
    if (-not (Test-Path (Join-Path $p $si.Ini))) { return "$($si.Name) 클라 경로가 아닙니다 ($p) - 설정에서 프리셋의 서버(본섭/테섭)를 확인해주세요" }
    return $null
}

$script:RunningPrev = ''
$script:PidDir = @{}
function Get-RunningSlots {
    $res = @($false, $false, $false)
    try {
        $procs = [Diagnostics.Process]::GetProcessesByName('Gersang')
        if ($procs.Length -eq 0) { $script:PidDir.Clear(); return $res }
        foreach ($pr in $procs) {
            $dir = $script:PidDir[$pr.Id]
            if ($null -eq $dir) {
                $dir = ''; try { $dir = [IO.Path]::GetDirectoryName($pr.MainModule.FileName).TrimEnd('\') } catch { }
                if (-not $dir) {   # 보안 모듈로 접근이 막히면 WMI 로 1회 조회 (PID 별 캐시)
                    try { $ep = (Get-CimInstance Win32_Process -Filter "ProcessId=$($pr.Id)").ExecutablePath; if ($ep) { $dir = [IO.Path]::GetDirectoryName($ep).TrimEnd('\') } } catch { }
                }
                $script:PidDir[$pr.Id] = $dir
            }
            if (-not $dir) { continue }
            for ($i = 0; $i -lt 3; $i++) {
                $cp = $script:Settings.clientPaths[$i]
                if ($cp -and ($dir -ieq $cp)) { $res[$i] = $true }
            }
        }
    } catch { }
    return $res
}

# ─────────────────────────────────────────────────────────────
#  로그인 세션 (클라마다 독립된 브라우저 저장소 → 3계정 동시 로그인 가능)
# ─────────────────────────────────────────────────────────────
$script:Slots = @(0, 1, 2 | ForEach-Object {
    [pscustomobject]@{
        Index = $_; Wv = $null; Ready = $false
        State = 'idle'; Since = [datetime]::Now; StartAt = [datetime]::MaxValue; RetryAt = [datetime]::MaxValue
        Account = $null; Otp = ''; Tries = 0; LoggedIn = $false; LoggedAs = ''; ReadyAt = [datetime]::MinValue; Pre = $false; KeepAt = [datetime]::Now.AddMinutes(4); LoginAt = [datetime]::MinValue
        DialogArgs = $null; Deferral = $null
    }
})
$script:Run = $null
foreach ($sl in $script:Slots) {
    $sl.LoggedAs = [string]$script:Settings.sessions[$sl.Index]   # 지난번 로그인 계정 복원(쿠키 유지)
    $t = [datetime]::MinValue
    if ($sl.LoggedAs -and [datetime]::TryParse([string]$script:Settings.sessionsAt[$sl.Index], [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind, [ref]$t)) { $sl.LoginAt = $t }
}

function Set-Session($slot, [string]$id) {
    $slot.LoggedAs = $id
    if (-not $id) { $slot.LoginAt = [datetime]::MinValue; $script:Settings.sessionsAt[$slot.Index] = ''; Send-UI @{ type = 'verify'; slot = $slot.Index; ok = $null } }
    if ($script:Settings.sessions[$slot.Index] -ne $id) { $script:Settings.sessions[$slot.Index] = $id; Save-Settings }
}
# 아이디·비밀번호(·OTP)로 실제 로그인에 성공한 시각 기록
function Mark-Login($slot) {
    $slot.LoginAt = [datetime]::Now
    $script:Settings.sessionsAt[$slot.Index] = $slot.LoginAt.ToString('o')
    Save-Settings
}
# 홈페이지 로그인은 새로고침으로 유지되지만, 게임 실행 인증은 실제 로그인 시각 기준으로 만료됨 (FA055 '홈페이지에서 재로그인 후 게임을 실행')
# → 로그인한 지 reloginHours 가 지났으면 게임 실행 전에 다시 로그인
function Test-LoginFresh($slot) {
    if ($slot.LoginAt -eq [datetime]::MinValue) { return $false }
    return (([datetime]::Now - $slot.LoginAt).TotalHours -lt [double]$script:Settings.reloginHours)
}
# 현재 선택된 계정이 그 클라 창에 로그인돼 있는지 화면에 알림
function Send-SessionState {
    $preset = $script:Settings.presets[$script:Settings.currentPreset]
    foreach ($sl in $script:Slots) {
        if ($BusyStates -contains $sl.State -or $sl.State -eq 'launching') { continue }
        $id = [string]$preset.slots[$sl.Index]
        $ok = [bool]($id -and $sl.LoggedIn -and ($sl.LoggedAs -ieq $id))
        if ($ok -and -not (Test-LoginFresh $sl) -and $sl.State -ne 'launched') {   # 로그인은 유지 중이지만 게임 실행에는 재로그인 필요
            Send-UI @{ type = 'verify'; slot = $sl.Index; ok = $null }
            if (@('idle', 'ready', 'home', 'skipped', 'failed') -contains $sl.State) { $sl.State = 'idle'; Send-UI @{ type = 'slot'; slot = $sl.Index; state = 'idle'; text = '로그인 오래됨 · 접속 시 다시 로그인 (OTP 입력)' } }
            continue
        }
        Send-UI @{ type = 'verify'; slot = $sl.Index; ok = $(if ($ok) { $true } else { $null }) }
        if ($ok -and @('idle', 'ready', 'home', 'launched', 'skipped', 'failed') -contains $sl.State) {
            if ($sl.State -ne 'launched') { $sl.State = 'ready' }
            Send-UI @{ type = 'slot'; slot = $sl.Index; state = $sl.State; text = $(if ($sl.State -eq 'launched') { '접속 완료 · 로그인 유지 중' } else { '로그인 유지 중 ✓' }) }
        }
    }
}

function Get-Slot($sender) {
    foreach ($sl in $script:Slots) {
        if ([object]::ReferenceEquals($sl.Wv, $sender)) { return $sl }
        if ($sl.Wv -and $sl.Wv.CoreWebView2 -and [object]::ReferenceEquals($sl.Wv.CoreWebView2, $sender)) { return $sl }
    }
    return $null
}

$StateText = @{
    idle = '대기'; queued = '접속 준비'; loggingOut = '연결 중'; submitted = '로그인 중'
    needOtp = 'OTP 입력 대기'; otpSent = 'OTP 확인 중'; waitRetry = '5초 후 재시도'; checking = '로그인 유지 확인 중'; ready = '로그인 완료'; verified = 'OTP 확인 완료'
    launching = '게임 실행 중'; launched = '접속 완료'; home = '홈페이지 로그인됨'; failed = '실패'; skipped = '건너뜀'
}
function Set-SlotState($slot, [string]$state, [string]$detail = '') {
    $slot.State = $state
    $slot.Since = [datetime]::Now
    $text = $StateText[$state]
    if ($detail) { $text = "$text - $detail" }
    Send-UI @{ type = 'slot'; slot = $slot.Index; state = $state; text = $text }
    if ($state -eq 'failed' -and $slot.Pre) { Send-UI @{ type = 'verify'; slot = $slot.Index; ok = $false } }
    if ($state -eq 'failed') { Log ("[{0}클라] 실패: {1}" -f ($slot.Index + 1), $detail) 'err' }
}

function Invoke-Js($slot, [string]$js) {
    try { [void]$slot.Wv.CoreWebView2.ExecuteScriptAsync($js) } catch { Write-Log "JS 실행 실패: $($_.Exception.Message)" }
}
function JsStr([string]$s) { return (ConvertTo-Json -InputObject $s -Compress) }

$ReporterJs = @'
(function(){try{
 var q=function(s){return document.querySelector(s)};
 var out=!!(q("a[href*='logoutProc']")||Array.prototype.some.call(document.querySelectorAll('a,button'),function(a){return (a.textContent||'').replace(/\s/g,'')==='로그아웃'}));
 chrome.webview.postMessage({t:'page',url:location.href,loggedIn:out,loginForm:!!document.getElementById('GSuserID'),otp:!!document.getElementById('GSotpNo')});
}catch(e){chrome.webview.postMessage({t:'err',m:String(e)})}})();
'@

function Submit-Login($slot) {
    $pw = ''
    try { $pw = Unprotect-Text $slot.Account.pw } catch {
        Set-SlotState $slot 'failed' '비밀번호를 풀 수 없습니다(다른 PC/계정에서 만든 설정). 계정 설정에서 비밀번호를 다시 입력해주세요.'
        return
    }
    $js = @"
(function(){var i=document.getElementById('GSuserID'),p=document.getElementById('GSuserPW'),b=document.getElementById('btn_Login');
if(!i||!p){chrome.webview.postMessage({t:'err',m:'로그인 입력란을 찾지 못했습니다'});return;}
i.value=$(JsStr $slot.Account.id);p.value=$(JsStr $pw);
if(b){b.click();}else{(i.form||document.forms[0]).submit();}})();
"@
    $pw = $null
    Set-SlotState $slot 'submitted'
    Invoke-Js $slot $js
}

function Submit-Otp($slot) {
    $code = $slot.Otp
    $slot.Otp = ''   # OTP 는 1회용
    $js = @"
(function(){var o=document.getElementById('GSotpNo');if(!o){chrome.webview.postMessage({t:'err',m:'OTP 입력란을 찾지 못했습니다'});return;}
o.value=$(JsStr $code);var f=document.querySelector('form[action="otpProc.gs"]')||o.form;
if(f){f.submit();}else{var b=document.getElementById('btn_Send');if(b)b.click();}})();
"@
    Set-SlotState $slot 'otpSent'
    Invoke-Js $slot $js
}

function Ask-Otp($slot, [string]$reason) {
    Set-SlotState $slot 'needOtp' $reason
    Send-UI @{ type = 'needOtp'; slot = $slot.Index; reason = $reason }
}

function On-Page($slot, $pg) {
    $url = [string]$pg.url
    if ($url -match 'gersang\.co\.kr') {
        $was = $slot.LoggedIn -and $slot.LoggedAs
        $slot.LoggedIn = [bool]$pg.loggedIn
        if (-not $slot.LoggedIn -and $slot.LoggedAs -and $url -match 'main/index\.gs') {
            if ($was -and @('idle', 'ready', 'home', 'launched') -contains $slot.State) { Log ("[{0}클라] {1} 홈페이지 로그인이 만료되었습니다 (다음 접속 때 OTP 필요)" -f ($slot.Index + 1), $slot.LoggedAs) 'warn' }
            Set-Session $slot ''
            if (@('idle', 'ready', 'home') -contains $slot.State) { $slot.State = 'idle' }
            Send-SessionState
        }
        elseif ($slot.LoggedIn -and $slot.LoggedAs -and @('idle', 'ready', 'home', 'launched') -contains $slot.State -and $slot.State -ne 'checking') { Send-SessionState }
    }
    if ($slot.State -eq 'checking') {   # 접속 전 로그인 유지 확인
        if ($pg.loggedIn) { $slot.ReadyAt = [datetime]::Now; Set-SlotState $slot 'ready' '로그인 유지 확인'; Send-UI @{ type = 'verify'; slot = $slot.Index; ok = $true } }
        elseif ($pg.loginForm) { Set-Session $slot ''; Submit-Login $slot }
        return
    }
    $busy = @('loggingOut', 'submitted', 'otpSent', 'needOtp', 'waitRetry') -contains $slot.State
    if (-not $busy) { return }

    if ($url -match 'pw_reset\.gs') {   # 비밀번호 변경 안내 → '다음에 변경하기'
        Invoke-Js $slot "(function(){var m=location.href.split('returnUrl=')[1];var a=m&&document.querySelector('a[href*=""'+m+'""]');if(a)a.click();else location.href='$UrlMain';})();"
        return
    }
    if ($url -match 'member/convert\.gs') { $slot.Wv.CoreWebView2.Navigate($UrlMain); return }
    if ($url -match 'loginCertUp\.gs') { Set-SlotState $slot 'failed' '휴대폰 본인인증 필요 (크롬/엣지에서 거상 홈페이지에 한 번 로그인해 인증 완료 후 다시 시도)'; return }
    if ($url -match 'signup\.gs') { Set-SlotState $slot 'failed' '가입되지 않은 계정입니다'; return }

    if ($pg.otp -or $url -match 'otp\.gs') {
        if ($slot.Otp -and $slot.Otp.Length -eq 8) { Submit-Otp $slot }
        else { Ask-Otp $slot '휴대폰 OTP 번호 8자리를 입력해주세요' }
        return
    }

    switch ($slot.State) {
        'loggingOut' {
            if ($pg.loginForm) { Submit-Login $slot }
            elseif ($pg.loggedIn) {
                $slot.Tries++
                if ($slot.Tries -gt 3) { Set-SlotState $slot 'failed' '기존 로그인을 해제하지 못했습니다' }
                else { $slot.Wv.CoreWebView2.Navigate($UrlLogout) }
            }
            elseif ($url -notmatch 'main/index\.gs') { $slot.Wv.CoreWebView2.Navigate($UrlMain) }
        }
        { $_ -eq 'submitted' -or $_ -eq 'otpSent' } {
            if ($pg.loggedIn) {
                Set-Session $slot $slot.Account.id
                Mark-Login $slot
                $slot.ReadyAt = [datetime]::Now
                Set-SlotState $slot 'ready'
                if ($slot.Pre) { Send-UI @{ type = 'slot'; slot = $slot.Index; state = 'ready'; text = 'OTP 확인 ✓' } }
                Send-UI @{ type = 'verify'; slot = $slot.Index; ok = $true }
                Log ("[{0}클라] {1} 로그인 완료{2}" -f ($slot.Index + 1), $slot.Account.id, $(if ($slot.Pre) { ' (OTP 확인됨)' } else { '' })) 'ok'
            }
            elseif ($pg.loginForm -and $url -match 'main/index\.gs') {
                Set-SlotState $slot 'failed' '로그인되지 않았습니다 (아이디/비밀번호 확인)'
            }
        }
    }
}

function On-Dialog($sender, $e) {
    $slot = Get-Slot $sender
    if (-not $slot) { return }
    $msg = [string]$e.Message
    $n = $slot.Index + 1
    if ($e.Kind -eq [Microsoft.Web.WebView2.Core.CoreWebView2ScriptDialogKind]::Confirm) {
        # 확인창은 트리오 본창이 아니라 모든 창보다 앞에 띄움 (홈페이지 창에 가려지지 않게)
        [void]$script:PageDialogs.Add(@{ Slot = $slot; Args = $e; Deferral = $e.GetDeferral(); Message = $msg; Confirm = $true })
        return
    }
    if ($msg -like '*5초 후에 재로그인*') {
        $slot.RetryAt = [datetime]::Now.AddSeconds(5.5)
        Set-SlotState $slot 'waitRetry'
    }
    elseif ($msg -like '*인증번호가 다릅니다*') {
        $slot.Otp = ''
        Send-UI @{ type = 'verify'; slot = $slot.Index; ok = $false }
        Ask-Otp $slot 'OTP 번호가 틀렸거나 시간이 지났습니다. 새 번호를 입력해주세요'
    }
    elseif ($msg -like '*아이디 또는 비밀번호*') {
        Set-SlotState $slot 'failed' '아이디 또는 비밀번호 오류'
    }
    else {
        Log "[${n}클라] 홈페이지 알림: $msg" 'warn'
        if ($script:SessionForm.Visible) {   # 홈페이지 창을 보고 있을 때는 알림도 맨 앞 메시지 상자로 표시
            [void]$script:PageDialogs.Add(@{ Slot = $slot; Args = $e; Deferral = $e.GetDeferral(); Message = $msg; Confirm = $false })
        }
    }
}

# 홈페이지 확인창·알림 표시 (타이머에서 하나씩 처리 - WebView2 이벤트 안에서 바로 띄우지 않음)
$script:PageDialogs = New-Object Collections.ArrayList
$script:PageDialogBusy = $false
function Show-NextPageDialog {
    if ($script:PageDialogBusy -or $script:PageDialogs.Count -eq 0) { return }
    $d = $script:PageDialogs[0]; $script:PageDialogs.RemoveAt(0)
    $f = $script:SessionForm
    $front = ($f.Visible -and $f.WindowState -ne 'Minimized' -and [object]::ReferenceEquals([Windows.Forms.Form]::ActiveForm, $f))
    if (-not $front) {
        # 게임 등 다른 창을 쓰는 중 → 메시지 상자를 띄우지 않음 (키보드 포커스를 빼앗지 않게). 확인창은 '취소'로 처리
        if ($d.Confirm) { Log ("[{0}클라] 홈페이지 창을 보고 있지 않아 확인창을 취소했습니다: {1}" -f ($d.Slot.Index + 1), $d.Message) 'warn' }
        try { $d.Deferral.Complete() } catch { }
        return
    }
    $script:PageDialogBusy = $true
    try {
        $at = $null
        if ($f.Visible -and $f.WindowState -ne 'Minimized') { $at = New-Object Drawing.Point(($f.Left + [int]($f.Width / 2)), ($f.Top + [int]($f.Height / 3))) }
        $title = "거상 홈페이지 - $($d.Slot.Index + 1)클라"
        if ($d.Confirm) {
            $ans = Show-TopMessage $d.Message $title 'OKCancel' 'Question' $at
            if ($ans -eq 'OK') { try { $d.Args.Accept() } catch { } }
        }
        else { [void](Show-TopMessage $d.Message $title 'OK' 'Information' $at) }
    } catch { Write-Log "홈페이지 메시지 표시 오류: $($_.Exception.Message)" }
    finally {
        try { $d.Deferral.Complete() } catch { }
        $script:PageDialogBusy = $false
    }
}

function On-SlotInit($sender, $e) {
    $slot = Get-Slot $sender
    if (-not $slot) { return }
    if (-not $e.IsSuccess) { Log ("[{0}클라] 로그인 창 초기화 실패: {1}" -f ($slot.Index + 1), $e.InitializationException.Message) 'err'; return }
    $core = $sender.CoreWebView2
    $core.Settings.AreDefaultScriptDialogsEnabled = $false
    $core.Settings.IsStatusBarEnabled = $false
    $core.add_ScriptDialogOpening({ param($s, $ev) try { On-Dialog $s $ev } catch { Write-Log "Dialog 오류: $($_.Exception.Message)" } })
    $core.add_DOMContentLoaded({ param($s, $ev) try { $sl = Get-Slot $s; if ($sl) { Invoke-Js $sl $ReporterJs } } catch { Write-Log "DOM 오류: $($_.Exception.Message)" } })
    $core.add_WebMessageReceived({ param($s, $ev)
        try {
            $sl = Get-Slot $s; if (-not $sl) { return }
            $m = $ev.WebMessageAsJson | ConvertFrom-Json
            if ($m.t -eq 'page') { On-Page $sl $m }
            elseif ($m.t -eq 'err') { Log ("[{0}클라] {1}" -f ($sl.Index + 1), $m.m) 'warn' }
        } catch { Write-Log "Slot 메시지 오류: $($_.Exception.Message)" }
    })
    $slot.Ready = $true
    $core.Navigate($UrlMain)
}

# ─────────────────────────────────────────────────────────────
#  한 번에 접속 : ① 3계정 동시 로그인(OTP 포함) → ② 순서대로 게임 실행
# ─────────────────────────────────────────────────────────────
$script:LastLoginStart = [datetime]::MinValue
function Next-LoginStart {   # 여러 계정이 동시에 몰리지 않게 1.2초 간격
    $t = [datetime]::Now
    $min = $script:LastLoginStart.AddMilliseconds(1200)
    if ($min -gt $t) { $t = $min }
    $script:LastLoginStart = $t
    return $t
}
$BusyStates = @('queued', 'checking', 'loggingOut', 'submitted', 'otpSent', 'needOtp', 'waitRetry')

function Prepare-Slot([int]$i, [string]$id) {
    # 공통 검사 → 계정 객체 반환 (문제가 있으면 $null)
    $sl = $script:Slots[$i]
    $err = Test-ClientPath $i
    if ($err) { Set-SlotState $sl 'failed' $err; return $null }
    $acc = Find-Account $id
    if (-not $acc -or -not $acc.pw) { Set-SlotState $sl 'failed' "계정 정보(비밀번호)가 없습니다: $id"; return $null }
    if (-not $sl.Ready) { Set-SlotState $sl 'failed' '로그인 창이 아직 준비되지 않았습니다'; return $null }
    return $acc
}

# OTP 8자리 입력 즉시 : 그 계정만 미리 로그인해서 OTP 가 맞는지 바로 확인
function Start-PreLogin([int]$i, [string]$otp) {
    $sl = $script:Slots[$i]
    $otp = $otp -replace '\D', ''
    $id = [string]$script:Settings.presets[$script:Settings.currentPreset].slots[$i]
    if (-not $id) { return }
    if ($BusyStates -contains $sl.State -and $sl.Account -and ($sl.Account.id -ieq $id)) {
        $sl.Otp = $otp
        if ($sl.State -eq 'needOtp' -and $otp.Length -eq 8) { Submit-Otp $sl }
        return
    }
    if ($sl.LoggedIn -and ($sl.LoggedAs -ieq $id) -and $BusyStates -notcontains $sl.State -and (Test-LoginFresh $sl)) { Send-UI @{ type = 'verify'; slot = $i; ok = $true }; return }   # 이미 확인됨
    if ($script:Run -and $script:Run.Phase -ne 'done') { return }
    $acc = Prepare-Slot $i $id
    if (-not $acc) { Send-UI @{ type = 'verify'; slot = $i; ok = $false }; return }
    $sl.Account = $acc; $sl.Otp = $otp; $sl.Tries = 0; $sl.Pre = $true
    $sl.StartAt = Next-LoginStart
    Set-SlotState $sl 'queued' 'OTP 확인 중'
}

function Start-Run($slotIdx, $otps, [bool]$loginOnly = $false) {
    if ($script:Run -and $script:Run.Phase -ne 'done') { Toast '이미 접속을 진행하고 있습니다.' 'warn'; return }
    $starter = Get-StarterPath
    if (-not $starter -and -not $loginOnly) {
        Log '거상 게임 스타터(GersangGameStarter)가 설치되어 있지 않습니다. 설치 후 다시 시도해주세요.' 'err'
        Send-UI @{ type = 'starterMissing'; url = $UrlStarterSetup }
        return
    }
    $preset = $script:Settings.presets[$script:Settings.currentPreset]
    $running = Get-RunningSlots
    $targets = @()
    foreach ($i in @($slotIdx)) {
        $i = [int]$i
        $sl = $script:Slots[$i]
        $id = [string]$preset.slots[$i]
        if (-not $id) { continue }
        if ($running[$i] -and -not $loginOnly) { Log ("[{0}클라] 이미 게임이 실행 중이라 건너뜁니다." -f ($i + 1)) 'warn'; continue }
        $otp = if ($otps -and $i -lt @($otps).Count) { ([string]@($otps)[$i]) -replace '\D', '' } else { '' }
        # ① 이미 그 계정으로 로그인된 창 → 로그인 유지 확인만 (OTP 다시 묻지 않음)
        $fresh = $loginOnly -or (Test-LoginFresh $sl)   # 홈페이지 열기는 유지된 로그인 그대로 사용
        if ($sl.LoggedIn -and ($sl.LoggedAs -ieq $id) -and $BusyStates -notcontains $sl.State -and -not $fresh) {
            $h = $(if ($sl.LoginAt -ne [datetime]::MinValue) { '{0:N1}시간 전' -f ([datetime]::Now - $sl.LoginAt).TotalHours } else { '시각 모름' })
            Log ("[{0}클라] 로그인한 지 오래되어({1}) 게임 실행 전에 다시 로그인합니다. (OTP 필요)" -f ($i + 1), $h) 'warn'
            Send-UI @{ type = 'verify'; slot = $i; ok = $null }
        }
        if ($sl.LoggedIn -and ($sl.LoggedAs -ieq $id) -and $BusyStates -notcontains $sl.State -and $fresh) {
            $sl.Account = Find-Account $id; $sl.Otp = $otp; $sl.Tries = 0; $sl.Pre = $false
            Set-SlotState $sl 'checking'
            $sl.Wv.CoreWebView2.Navigate($UrlMain)
            $targets += $sl; continue
        }
        # ② 지금 확인 중인 계정 → 그대로 기다림
        if ($BusyStates -contains $sl.State -and $sl.Account -and ($sl.Account.id -ieq $id)) {
            if ($otp.Length -eq 8 -and -not $sl.Otp) { $sl.Otp = $otp }
            $targets += $sl; continue
        }
        # ③ 새로 로그인
        $acc = Prepare-Slot $i $id
        if (-not $acc) { continue }
        $sl.Account = $acc; $sl.Otp = $otp; $sl.Tries = 0; $sl.Pre = $false
        $sl.StartAt = Next-LoginStart
        Set-SlotState $sl 'queued'
        $targets += $sl
    }
    if ($targets.Count -eq 0) { Log '접속할 계정이 없습니다. (계정 선택·경로·실행 상태를 확인해주세요)' 'warn'; Send-UI @{ type = 'runDone' }; return }

    if (-not $loginOnly) { Sync-DisplayProfiles $targets }   # 계정별 화면 설정 적용
    $script:Run = @{ Phase = 'login'; LoginOnly = $loginOnly; Slots = $targets; Queue = $null; Current = $null; NextAt = [datetime]::MinValue; WaitPortSince = $null }
    Log ("접속 시작: {0}" -f (($targets | ForEach-Object { "$($_.Index + 1)클라($($_.Account.id))" }) -join ', ')) 'info'
    Send-UI @{ type = 'runStart' }
}

# ─────────────────────────────────────────────────────────────
#  계정별 화면 설정 : 클라마다 따로 쓰는 Assets\Config 폴더를 계정별로 보관했다가
#  그 계정이 실행되는 클라에 넣어줌 → 1·2·3클라에 계정 순서를 바꿔도 화면 설정이 계정을 따라감
#  ① 대상 클라들의 현재 설정을 '마지막으로 그 클라를 쓴 계정'에 먼저 모두 저장
#  ② 그 다음 각 클라에 이번에 실행할 계정의 설정을 넣음 (저장을 먼저 끝내야 서로 바꿔도 안전)
# ─────────────────────────────────────────────────────────────
$ProfileDir = Join-Path $DataDir 'profiles'
function Get-ConfigDir([int]$i) { Join-Path $script:Settings.clientPaths[$i] 'Assets\Config' }
function Get-ProfileConfig([string]$id) { Join-Path (Join-Path $ProfileDir ($id.ToLower() -replace '[\\/:*?"<>|]', '_')) 'Config' }
function Mirror-Dir([string]$src, [string]$dst) {
    # dst 를 src 와 똑같이 (링크 폴더는 건드리지 않음)
    [void][IO.Directory]::CreateDirectory($dst)
    $srcFiles = @{}
    foreach ($f in [IO.Directory]::GetFiles($src)) { $n = [IO.Path]::GetFileName($f); $srcFiles[$n.ToLower()] = 1; [IO.File]::Copy($f, (Join-Path $dst $n), $true) }
    foreach ($f in [IO.Directory]::GetFiles($dst)) { if (-not $srcFiles.ContainsKey([IO.Path]::GetFileName($f).ToLower())) { [IO.File]::Delete($f) } }
    foreach ($d in [IO.Directory]::GetDirectories($src)) { Mirror-Dir $d (Join-Path $dst ([IO.Path]::GetFileName($d))) }
}
function Sync-DisplayProfiles($targets) {
    if (-not $script:Settings.followDisplay) { return }
    $last = $script:Settings.lastByPath
    $plan = @()
    foreach ($sl in $targets) {
        $i = $sl.Index; $cfg = Get-ConfigDir $i
        if (-not [IO.Directory]::Exists($cfg) -or (([IO.File]::GetAttributes($cfg) -band [IO.FileAttributes]::ReparsePoint) -ne 0)) { continue }
        $key = $script:Settings.clientPaths[$i].ToLower()
        $plan += @{ I = $i; Key = $key; Cfg = $cfg; Prev = [string]$last[$key]; Next = [string]$sl.Account.id }
    }
    # ① 저장
    foreach ($p in $plan) {
        if (-not $p.Prev) { continue }
        try { Mirror-Dir $p.Cfg (Get-ProfileConfig $p.Prev) } catch { Log ("[{0}클라] 화면 설정 저장 실패: {1}" -f ($p.I + 1), $_.Exception.Message) 'warn' }
    }
    # ② 적용
    foreach ($p in $plan) {
        $prof = Get-ProfileConfig $p.Next
        try {
            if ([IO.Directory]::Exists($prof)) {
                if ($p.Prev -ine $p.Next) { Mirror-Dir $prof $p.Cfg; Log ("[{0}클라] {1} 계정의 화면 설정 적용" -f ($p.I + 1), $p.Next) }
            } else {
                Mirror-Dir $p.Cfg $prof   # 처음 보는 계정: 지금 이 클라 설정을 그 계정의 설정으로 등록
                Log ("[{0}클라] {1} 계정 화면 설정 처음 등록 (현재 {0}클라 설정 기준)" -f ($p.I + 1), $p.Next)
            }
            $last[$p.Key] = $p.Next
        } catch { Log ("[{0}클라] 화면 설정 적용 실패: {1}" -f ($p.I + 1), $_.Exception.Message) 'warn' }
    }
    Save-Settings
}

function Test-Port1818 {
    try {
        $l = New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback, 1818)
        $l.ExclusiveAddressUse = $true; $l.Start(); $l.Stop(); return $true
    } catch { return $false }
}

function Launch-Slot($slot) {
    $path = $script:Settings.clientPaths[$slot.Index]
    $key = 'HKCU:\SOFTWARE\JOYON\Gersang\Korean'
    if (-not (Test-Path $key)) { [void](New-Item -Path $key -Force) }
    $si = Get-ServerInfo $script:Settings.server
    Set-ItemProperty -Path $key -Name $si.Reg -Value $path   # 스타터가 이 경로의 클라를 실행 (본섭 InstallPath / 테섭 TestPath)
    Invoke-Js $slot "try{ if(typeof socketStart==='function'){ startRetry = setTimeout(""socketStart('$($si.Socket)')"", 2000); } else { chrome.webview.postMessage({t:'err',m:'게임 실행 함수(socketStart)를 찾지 못했습니다'}); } }catch(e){chrome.webview.postMessage({t:'err',m:String(e)})}"
    $proc = Start-Process -FilePath (Get-StarterPath) -PassThru
    Set-SlotState $slot 'launching'
    Log ("[{0}클라] {1} 게임 실행 ({2})" -f ($slot.Index + 1), $si.Name, $path)
    $script:Run.Current = @{ Slot = $slot; Proc = $proc; T0 = [datetime]::Now; SeenAt = $null }
}

function Tick-Slots {
    $now = [datetime]::Now
    foreach ($sl in $script:Slots) {
        switch ($sl.State) {
            'queued' {
                if ($now -ge $sl.StartAt) {
                    Set-SlotState $sl 'loggingOut'
                    if ($sl.LoggedIn) { Set-Session $sl ''; $sl.Wv.CoreWebView2.Navigate($UrlLogout) }   # 다른 계정 로그인 중 → 로그아웃 후 로그인
                    else { $sl.Wv.CoreWebView2.Navigate($UrlMain) }
                }
            }
            'waitRetry' {
                if ($now -ge $sl.RetryAt) { $sl.RetryAt = [datetime]::MaxValue; Set-SlotState $sl 'loggingOut'; $sl.Wv.CoreWebView2.Navigate($UrlMain) }
            }
            { @('checking', 'loggingOut', 'submitted', 'otpSent') -contains $_ } {
                if (($now - $sl.Since).TotalSeconds -gt 45) { Set-SlotState $sl 'failed' '홈페이지 응답 시간 초과'; Send-UI @{ type = 'verify'; slot = $sl.Index; ok = $false } }
            }
        }
    }
}

# ── 실행 중 업데이트 확인 : 켜진 뒤 3분, 이후 30분마다 깃허브 최신 릴리스 확인
#    새 버전이면 트리오 창 위쪽 [업데이트] 버튼 + 알림 영역 풍선으로 알림 (게임 포커스는 건드리지 않음)
#    [업데이트] → 트리오만 다시 켜서 바뀐 파일 패치 (실행 중인 게임은 그대로)
$script:UpdCheckAt = [datetime]::Now.AddMinutes(3)
$script:UpdTask = $null; $script:UpdWc = $null; $script:UpdStarted = [datetime]::MinValue
$script:UpdAvail = $null
$script:RestartForUpdate = $false
function Get-UpdateRepo {
    try { return [string](([IO.File]::ReadAllText((Join-Path $AppDir 'update.json'), [Text.Encoding]::UTF8) | ConvertFrom-Json).repo) } catch { return '' }
}
function Send-UpdateAvail {
    if ($script:UpdAvail) { Send-UI @{ type = 'updateAvail'; ver = "$($script:UpdAvail.Ver)"; notes = $script:UpdAvail.Notes } }
}
function Tick-UpdateCheck {
    $now = [datetime]::Now
    if ($script:UpdTask) {
        if (-not $script:UpdTask.IsCompleted) {
            if (($now - $script:UpdStarted).TotalSeconds -gt 30) { try { $script:UpdWc.CancelAsync() } catch { } }
            return
        }
        $t = $script:UpdTask; $script:UpdTask = $null
        try { $script:UpdWc.Dispose() } catch { }
        if ($t.Status -ne 'RanToCompletion') { Write-Log "업데이트 확인 실패: $(if ($t.Exception) { $t.Exception.GetBaseException().Message })"; return }
        try {
            $rel = $t.Result | ConvertFrom-Json
            $tag = ([string]$rel.tag_name).Trim()
            if ($rel.draft -or $rel.prerelease -or $tag -notmatch '(\d+\.\d+(\.\d+)?)') { return }
            $ver = [version]$Matches[1]
            if ($ver -le (Get-LocalAppVersion)) { return }
            if ($script:UpdAvail -and $script:UpdAvail.Ver -eq $ver) { return }   # 이미 알림
            $notes = ((Get-ReleaseHighlights ([string]$rel.body) 10) | ForEach-Object { '· ' + $_ }) -join "`n"
            $script:UpdAvail = @{ Ver = $ver; Notes = $notes }
            Log "거상 트리오 새 버전 v$ver 이 있습니다. 위쪽 [업데이트] 를 누르면 패치합니다. (실행 중인 게임은 그대로)" 'ok'
            Send-UpdateAvail
            try { $script:Tray.ShowBalloonTip(6000, '거상 트리오 - 새 버전', "v$ver 업데이트가 있습니다. 알림 영역 아이콘 우클릭 → [업데이트] 또는 트리오 창 위쪽 [업데이트]", 'Info') } catch { }
            try { Start-UpdateAttention "$ver" } catch { }
        } catch { Write-Log "업데이트 확인 오류: $($_.Exception.Message)" }
        return
    }
    if ($now -lt $script:UpdCheckAt) { return }
    $script:UpdCheckAt = $now.AddMinutes(30)
    $repo = Get-UpdateRepo
    if (-not $repo) { return }
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $wc = New-Object Net.WebClient
        $wc.Encoding = [Text.Encoding]::UTF8
        $wc.Headers.Add('User-Agent', 'GersangTrio'); $wc.Headers.Add('Accept', 'application/vnd.github+json')
        $script:UpdWc = $wc; $script:UpdStarted = $now
        $script:UpdTask = $wc.DownloadStringTaskAsync("https://api.github.com/repos/$repo/releases/latest?t=$($now.Ticks)")
    } catch { Write-Log "업데이트 확인 시작 실패: $($_.Exception.Message)"; $script:UpdTask = $null }
}
# 업데이트 직후 : 그 버전의 주요 변경 내용을 깃허브에서 받아 진행 기록에 표시
$script:NotesTask = $null; $script:NotesWc = $null; $script:NotesStarted = [datetime]::MinValue
function Start-NotesFetch([string]$tag) {
    $repo = Get-UpdateRepo
    if (-not $repo -or $script:NotesTask) { return }
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $wc = New-Object Net.WebClient
        $wc.Encoding = [Text.Encoding]::UTF8
        $wc.Headers.Add('User-Agent', 'GersangTrio'); $wc.Headers.Add('Accept', 'application/vnd.github+json')
        $script:NotesWc = $wc; $script:NotesStarted = [datetime]::Now
        $script:NotesTask = $wc.DownloadStringTaskAsync("https://api.github.com/repos/$repo/releases/tags/$tag")
    } catch { $script:NotesTask = $null }
}
function Tick-NotesFetch {
    if (-not $script:NotesTask) { return }
    if (-not $script:NotesTask.IsCompleted) {
        if (([datetime]::Now - $script:NotesStarted).TotalSeconds -gt 20) { try { $script:NotesWc.CancelAsync() } catch { } }
        return
    }
    $t = $script:NotesTask; $script:NotesTask = $null
    try { $script:NotesWc.Dispose() } catch { }
    if ($t.Status -ne 'RanToCompletion') { return }
    try {
        $rel = $t.Result | ConvertFrom-Json
        $hl = @(Get-ReleaseHighlights ([string]$rel.body) 8)
        if ($hl.Count -gt 0) {
            Log "[주요 변경 내용 - $([string]$rel.tag_name)]" 'info'
            foreach ($h in $hl) { Log "  · $h" 'info' }
        }
    } catch { Write-Log "변경 내용 읽기 실패: $($_.Exception.Message)" }
}
function Start-AppUpdate {
    $busy = ''
    if (-not $script:UpdAvail) { $busy = '새 버전 정보가 없습니다.' }
    elseif ($script:Run -and $script:Run.Phase -ne 'done') { $busy = '접속이 진행 중입니다. 끝난 뒤 다시 눌러주세요.' }
    elseif ($script:Job) { $busy = '게임 패치가 진행 중입니다. 끝난 뒤 다시 눌러주세요.' }
    if ($busy) {
        Toast $busy 'warn'
        if (-not $script:Form.Visible) { try { $script:Tray.ShowBalloonTip(4000, '거상 트리오 - 업데이트', $busy, 'Warning') } catch { } }
        return
    }
    Log "v$($script:UpdAvail.Ver) 업데이트를 위해 거상 트리오를 다시 시작합니다. (실행 중인 게임은 그대로 유지)" 'info'
    $script:RestartForUpdate = $true
    $script:Exiting = $true
    $script:Form.Close()
}

function Tick-KeepAlive {
    $now = [datetime]::Now
    $cur = $(if ($script:Run -and $script:Run.Current) { $script:Run.Current.Slot } else { $null })
    foreach ($sl in $script:Slots) {
        if ($now -lt $sl.KeepAt) { continue }
        $sl.KeepAt = $now.AddMinutes(4)
        if (-not ($sl.Ready -and $sl.LoggedIn -and $sl.LoggedAs)) { continue }
        if ($script:SessionForm.Visible -and ($script:SessionShown -lt 0 -or $script:SessionShown -eq $sl.Index)) { continue }   # 홈페이지 창으로 보고 있는 중 → 페이지를 바꾸지 않음
        if ($BusyStates -contains $sl.State -or $sl.State -eq 'launching' -or [object]::ReferenceEquals($sl, $cur)) { continue }
        try { $sl.Wv.CoreWebView2.Navigate($UrlMain) } catch { }
    }
}

function Tick-Run {
    $r = $script:Run
    if (-not $r -or $r.Phase -eq 'done') { return }
    $now = [datetime]::Now

    if ($r.Phase -eq 'login') {
        $pending = @($r.Slots | Where-Object { @('ready', 'failed', 'skipped') -notcontains $_.State })
        if ($pending.Count -gt 0) { return }
        if ($r.LoginOnly) {   # 홈페이지 열기: 게임은 실행하지 않고 로그인된 홈페이지만 보여줌
            $r.Phase = 'done'
            foreach ($sl in $r.Slots) { if ($sl.State -eq 'ready') { Set-SlotState $sl 'home' $sl.Account.id; Show-SessionWindow $sl.Index } }
            Send-UI @{ type = 'runDone' }
            return
        }
        $r.Queue = New-Object Collections.Queue
        foreach ($sl in ($r.Slots | Sort-Object Index)) { if ($sl.State -eq 'ready') { $r.Queue.Enqueue($sl) } }
        $r.Phase = 'launch'
        if ($r.Queue.Count -gt 0) { Log ("로그인 완료 {0}개 → 순서대로 게임을 실행합니다." -f $r.Queue.Count) 'info' }
    }

    if ($r.Phase -eq 'launch') {
        $c = $r.Current
        if ($c) {
            $running = Get-RunningSlots
            if ($running[$c.Slot.Index] -and -not $c.SeenAt) { $c.SeenAt = $now }
            $exited = $false; try { $exited = $c.Proc.HasExited } catch { $exited = $true }
            $doneOk = ($c.SeenAt -and ($now - $c.SeenAt).TotalSeconds -ge 3) -or ($exited -and ($now - $c.T0).TotalSeconds -ge 4)
            if ($doneOk) {
                Set-SlotState $c.Slot 'launched'
                $r.Current = $null
                $r.NextAt = $now.AddSeconds(2)
            }
            elseif (($now - $c.T0).TotalSeconds -gt 120) {
                Set-SlotState $c.Slot 'failed' '게임 실행 확인 시간 초과 (2분)'
                $r.Current = $null; $r.NextAt = $now.AddSeconds(1)
            }
            return
        }
        if ($now -lt $r.NextAt) { return }
        if ($r.Queue.Count -eq 0) {
            $r.Phase = 'done'
            $ok = @($r.Slots | Where-Object { $_.State -eq 'launched' }).Count
            Log ("모든 작업 완료 - 접속 {0} / {1}" -f $ok, $r.Slots.Count) $(if ($ok -eq $r.Slots.Count) { 'ok' } else { 'warn' })
            Send-UI @{ type = 'runDone'; ok = $ok; total = $r.Slots.Count }
            return
        }
        if (-not (Test-Port1818)) {
            if (-not $r.WaitPortSince) { $r.WaitPortSince = $now; Log '게임 실행 통신 포트(1818) 사용 중 - 잠시 기다립니다.' 'warn' }
            if (($now - $r.WaitPortSince).TotalSeconds -lt 20) { return }
            Log '포트 1818 이 계속 사용 중입니다. 다른 거상 실행기(거상스테이션 등)를 종료해주세요.' 'err'
        }
        $r.WaitPortSince = $null
        Launch-Slot ($r.Queue.Dequeue())
    }
}

function Apply-Scale([double]$sc, [bool]$resize = $true) {
    if ($sc -lt 0.8 -or $sc -gt 2.0) { $sc = 1.0 }
    try { $script:UiWv.ZoomFactor = $sc } catch { }
    if (-not $resize) { return }   # 저장된 창 크기가 있으면 크기는 그대로 둠
    $wa = [Windows.Forms.Screen]::FromControl($script:Form).WorkingArea
    $w = [Math]::Min([int](510 * $script:Dpi * $sc), $wa.Width - 20)
    $h = [Math]::Min([int](290 * $script:Dpi * $sc), $wa.Height - 40)
    $script:Form.MinimumSize = New-Object Drawing.Size([int](460 * $script:Dpi * $sc * 0.9), [int](260 * $script:Dpi * $sc * 0.9))
    $script:Form.ClientSize = New-Object Drawing.Size($w, $h)
    if ($script:Form.Right -gt $wa.Right) { $script:Form.Left = [Math]::Max($wa.Left, $wa.Right - $script:Form.Width) }
    if ($script:Form.Bottom -gt $wa.Bottom) { $script:Form.Top = [Math]::Max($wa.Top, $wa.Bottom - $script:Form.Height) }
}

$script:SessionShown = -1
function Show-SessionWindow([int]$only = -1) {
    $f = $script:SessionForm; $t = $script:SessionTable
    $script:SessionShown = $only
    for ($i = 0; $i -lt 3; $i++) {
        $t.ColumnStyles[$i].Width = $(if ($only -lt 0) { 33.33 } elseif ($i -eq $only) { 100 } else { 0 })
    }
    if ($only -lt 0) { $f.Text = '거상 트리오 - 로그인 창 (1클라 | 2클라 | 3클라)'; $w = 1500 }
    else {
        $acc = $script:Slots[$only].LoggedAs
        $f.Text = "거상 홈페이지 - $($only + 1)클라" + $(if ($acc) { " ($acc)" } else { '' }); $w = 1100
    }
    $wa = [Windows.Forms.Screen]::FromControl($script:Form).WorkingArea
    $f.Size = New-Object Drawing.Size([Math]::Min([int]($w * $script:Dpi), $wa.Width - 40), [Math]::Min([int](820 * $script:Dpi), $wa.Height - 40))
    $f.Location = New-Object Drawing.Point(($wa.X + ($wa.Width - $f.Width) / 2), ($wa.Y + ($wa.Height - $f.Height) / 2))
    $f.Show(); $f.Activate()
}

function Open-Homepage([int]$i, [string]$otp) {
    $sl = $script:Slots[$i]
    $id = [string]$script:Settings.presets[$script:Settings.currentPreset].slots[$i]
    if (-not $id) { Toast '계정을 먼저 선택해주세요.' 'warn'; return }
    if ($sl.LoggedIn -and ($sl.LoggedAs -ieq $id)) {   # 이미 그 계정으로 로그인돼 있으면 바로 표시
        $sl.Wv.CoreWebView2.Navigate($UrlMain); Show-SessionWindow $i; return
    }
    if ($script:Run -and $script:Run.Phase -ne 'done') { Toast '접속이 진행 중입니다. 끝난 뒤 다시 눌러주세요.' 'warn'; return }
    $arr = @('', '', ''); $arr[$i] = $otp
    Log ("[{0}클라] {1} 홈페이지 로그인" -f ($i + 1), $id)
    Start-Run @($i) $arr $true
}

function Stop-Run {
    if (-not $script:Run) { return }
    foreach ($sl in $script:Run.Slots) {
        if ($BusyStates -contains $sl.State) { Set-SlotState $sl 'skipped' }
    }
    if ($script:Run.Queue) { $script:Run.Queue.Clear() }
    Log '접속을 중단했습니다.' 'warn'
}

# ─────────────────────────────────────────────────────────────
#  패치 / 버전 확인 / 다클라 재구성 (별도 스레드)
# ─────────────────────────────────────────────────────────────
$script:Job = $null
function Start-Worker([string]$mode, [bool]$force = $false, $paths = $null, [string]$server = '') {
    if ($script:Job) { Toast '다른 작업이 진행 중입니다.' 'warn'; return }
    if (-not $paths) { $paths = $script:Settings.clientPaths }
    if (-not $paths[0]) { Toast '먼저 설정에서 본클라 경로를 지정해주세요.' 'warn'; return }
    if ($mode -ne 'version') {
        if (@(Get-Process -Name Gersang -ErrorAction SilentlyContinue).Count -gt 0) { Toast '거상이 실행 중입니다. 게임을 모두 종료한 뒤 진행해주세요.' 'err'; return }
        $err = Test-ClientPath 0
        if ($err) { Toast "본클라 경로 오류: $err" 'err'; return }
    }
    $status = [hashtable]::Synchronized(@{ Pct = 0; Text = '시작'; Done = $false; Ok = $false; Error = $null; Current = $null; Latest = $null
            Log = [Collections.ArrayList]::Synchronized((New-Object Collections.ArrayList)) })
    if (-not $server) { $server = $script:Settings.server }
    $p = @{ Mode = $mode; Server = (Get-ServerInfo $server).Patch; ClientPaths = @($paths | ForEach-Object { Get-FullPath $_ }); DataDir = $DataDir; Force = $force; DeleteAfter = [bool]$script:Settings.deleteAfter }
    $rs = [runspacefactory]::CreateRunspace(); $rs.Open()
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    [void]$ps.AddScript([IO.File]::ReadAllText($WorkerPath, [Text.Encoding]::UTF8)).AddArgument($status).AddArgument($p)
    $h = $ps.BeginInvoke()
    $script:Job = @{ Mode = $mode; Status = $status; PS = $ps; RS = $rs; Handle = $h; LogIdx = 0 }
    Send-UI @{ type = 'job'; mode = $mode; pct = 0; text = '시작'; busy = $true }
}

function Tick-Job {
    $j = $script:Job
    if (-not $j) { return }
    $st = $j.Status
    while ($j.LogIdx -lt $st.Log.Count) { $line = $st.Log[$j.LogIdx]; $j.LogIdx++; if ($j.Mode -ne 'version') { Log $line } else { Write-Log $line } }
    $sig = "$($st.Pct)|$($st.Text)"
    if ($sig -ne $j.LastSig) { $j.LastSig = $sig; Send-UI @{ type = 'job'; mode = $j.Mode; pct = $st.Pct; text = $st.Text; busy = $true } }
    if (-not $st.Done) { return }
    try { [void]$j.PS.EndInvoke($j.Handle) } catch { }
    $j.PS.Dispose(); $j.RS.Dispose()
    $script:Job = $null
    if ($null -ne $st.Current) { $script:Version.current = [int]$st.Current }
    if ($null -ne $st.Latest) { $script:Version.latest = [int]$st.Latest }
    if (-not $st.Ok) { Log "$($st.Error)" 'err' }
    elseif ($j.Mode -ne 'version') { Log $st.Text 'ok' }
    Send-UI @{ type = 'jobDone'; mode = $j.Mode; ok = [bool]$st.Ok; error = $st.Error; version = $script:Version }
}

# ─────────────────────────────────────────────────────────────
#  화면에서 온 명령 처리
# ─────────────────────────────────────────────────────────────
function On-UiMessage($m) {
    switch ([string]$m.cmd) {
        'init' { $script:UiReady = $true; Apply-Scale $script:Settings.uiScale (-not $script:Settings.winBounds); Send-State; Send-SessionState; Send-UpdateAvail
            # 설치 프로그램이 남긴 '기존 설정 불러오기' 요청 처리
            $fs = Join-Path $DataDir 'import_station.txt'
            if (Test-Path $fs) {
                $pth = ([IO.File]::ReadAllText($fs)).Trim(); Remove-Item $fs -Force
                if ($pth -and (Test-Path $pth)) { try { Import-StationConfig $pth } catch { Log "거상스테이션 설정 가져오기 실패: $($_.Exception.Message)" 'err' } }
            }
            $ft = Join-Path $DataDir 'import_trio.txt'
            if (Test-Path $ft) {
                $pth = ([IO.File]::ReadAllText($ft)).Trim()
                if ($pth -and (Test-Path $pth)) { Send-UI @{ type = 'askImportTrio'; path = $pth } } else { Remove-Item $ft -Force }
            }
            $uf = Join-Path $DataDir 'update_pending.txt'
            if (Test-Path $uf) {
                $pv = ([IO.File]::ReadAllText($uf)).Trim(); Remove-Item $uf -Force -ErrorAction SilentlyContinue
                $want = $null; if ($pv -match '(\d+\.\d+(\.\d+)?)$') { $want = [version]$Matches[1] }
                if ($want -and (Get-LocalAppVersion) -ge $want) { Log "새 버전으로 업데이트되었습니다 (v$($pv -replace '→', ' → v'))" 'ok'; Start-NotesFetch "v$want" }
            }
            $script:RunningPrev = ''; if ($script:Settings.clientPaths[0]) { Start-Worker 'version' } }
        'savePresets' {
            $ps = @($m.presets)
            $old = $script:Settings.currentPreset
            for ($k = 0; $k -lt 4 -and $k -lt $ps.Count; $k++) {
                $pr = $script:Settings.presets[$k]
                $nm = ([string]$ps[$k].name).Trim()
                if ($nm) { $pr.name = $nm.Substring(0, [Math]::Min(12, $nm.Length)) }
                $pr.slots = To-Paths3 $ps[$k].slots
            }
            $script:Settings.currentPreset = [int]$m.currentPreset
            Save-Settings
            if ($old -ne $script:Settings.currentPreset) {   # 프리셋 전환 → 그 프리셋의 클라 경로로
                $prevMain = $script:Settings.clientPaths[0] + '|' + $script:Settings.server
                Sync-ActivePaths; Send-State
                if ($script:Settings.clientPaths[0] -and (($script:Settings.clientPaths[0] + '|' + $script:Settings.server) -ne $prevMain)) { $script:Version = @{ current = $null; latest = $null }; Start-Worker 'version' }
            }
            Send-SessionState
        }
        'savePaths' {   # 프리셋별 이름·클라 경로 저장
            $k = $(if ($null -ne $m.preset) { [int]$m.preset } else { $script:Settings.currentPreset })
            $pr = $script:Settings.presets[$k]
            $cp = @($m.clientPaths)
            $pr.clientPaths = @(0..2 | ForEach-Object { Get-FullPath ([string]$cp[$_]) })
            $nm = ([string]$m.name).Trim(); if ($nm) { $pr.name = $nm.Substring(0, [Math]::Min(12, $nm.Length)) }
            $pr.server = $(if ([string]$m.server -eq 'test') { 'test' } else { 'main' })
            $det = Detect-Server $pr.clientPaths[0]
            if ($det -and $det -ne $pr.server) {
                $pr.server = $det
                Toast ("본클라 폴더가 {0} 클라이언트라서 서버를 '{0}'으로 맞췄습니다." -f (Get-ServerInfo $det).Name) 'warn'
            }
            if ([bool]$m.applyAll) { foreach ($o in $script:Settings.presets) { $o.clientPaths = @($pr.clientPaths); $o.server = $pr.server } }
            Save-Settings
            if ($k -eq $script:Settings.currentPreset -or [bool]$m.applyAll) {
                Sync-ActivePaths
                if ($script:Settings.clientPaths[0]) { $script:Version = @{ current = $null; latest = $null }; Start-Worker 'version' }
            }
            Send-State
            Log ("'{0}' 프리셋: {1} / {2}" -f $pr.name, (Get-ServerInfo $pr.server).Name, (($pr.clientPaths | Where-Object { $_ }) -join ', ')) 'ok'
        }
        'saveOptions' {
            if ($null -ne $m.deleteAfter) { $script:Settings.deleteAfter = [bool]$m.deleteAfter }
            if ($null -ne $m.followDisplay) { $script:Settings.followDisplay = [bool]$m.followDisplay }
            Save-Settings
        }
        'saveAccount' {
            $id = ([string]$m.id).Trim()
            if (-not $id) { Toast '아이디를 입력해주세요.' 'warn'; return }
            $orig = [string]$m.originalId
            $acc = if ($orig) { Find-Account $orig } else { $null }
            if (-not $acc) {
                if (Find-Account $id) { Toast '이미 등록된 아이디입니다.' 'warn'; return }
                if (-not $m.pw) { Toast '비밀번호를 입력해주세요.' 'warn'; return }
                $acc = @{ id = $id; pw = ''; nick = ''; otp = $true }
                [void]$script:Settings.accounts.Add($acc)
            } elseif ($orig -ne $id) {
                foreach ($pr in $script:Settings.presets) { for ($i = 0; $i -lt 3; $i++) { if ($pr.slots[$i] -ieq $orig) { $pr.slots[$i] = $id } } }
            }
            $acc.id = $id
            $acc.nick = $(if ([string]$m.nick) { [string]$m.nick } else { $id })
            $acc.otp = [bool]$m.otp
            if ([string]$m.pw) { $acc.pw = Protect-Text ([string]$m.pw) }
            Save-Settings; Send-State; Toast '계정을 저장했습니다.' 'ok'
        }
        'deleteAccount' {
            $acc = Find-Account ([string]$m.id)
            if ($acc) {
                $script:Settings.accounts.Remove($acc)
                foreach ($pr in $script:Settings.presets) { for ($i = 0; $i -lt 3; $i++) { if ($pr.slots[$i] -ieq $acc.id) { $pr.slots[$i] = '' } } }
                Save-Settings; Send-State
            }
        }
        'moveAccount' {
            $list = $script:Settings.accounts
            $acc = Find-Account ([string]$m.id); if (-not $acc) { return }
            $i = $list.IndexOf($acc); $j = $i + [int]$m.dir
            if ($j -ge 0 -and $j -lt $list.Count) { $list.RemoveAt($i); $list.Insert($j, $acc); Save-Settings; Send-State }
        }
        'importStation' {
            $dlg = New-Object Windows.Forms.OpenFileDialog
            $dlg.Title = '거상스테이션 폴더의 GersangStation.dll.config 파일을 선택하세요'
            $dlg.Filter = '거상스테이션 설정 (GersangStation.dll.config)|GersangStation.dll.config;*.config|모든 파일|*.*'
            if ($dlg.ShowDialog($script:Form) -eq 'OK') {
                try { Import-StationConfig $dlg.FileName } catch { Log "가져오기 실패: $($_.Exception.Message)" 'err' }
            }
        }
        'exportBackup' {
            $dlg = New-Object Windows.Forms.SaveFileDialog
            $dlg.Title = '내 설정 저장'; $dlg.Filter = '거상 트리오 설정 (*.trio)|*.trio'
            $dlg.FileName = "거상트리오_설정_$((Get-Date).ToString('yyyyMMdd')).trio"
            $dlg.InitialDirectory = [Environment]::GetFolderPath('MyDocuments')
            if ($dlg.ShowDialog($script:Form) -eq 'OK') {
                try { Export-Backup $dlg.FileName ([string]$m.pass) } catch { Log "설정 저장 실패: $($_.Exception.Message)" 'err'; Toast '설정 저장 실패' 'err' }
            }
        }
        'importBackup' {
            $dlg = New-Object Windows.Forms.OpenFileDialog
            $dlg.Title = '내 설정 불러오기'; $dlg.Filter = '거상 트리오 설정 (*.trio)|*.trio|모든 파일|*.*'
            $dlg.InitialDirectory = [Environment]::GetFolderPath('MyDocuments')
            if ($dlg.ShowDialog($script:Form) -eq 'OK') {
                try { Import-Backup $dlg.FileName ([string]$m.pass) } catch { Log "설정 불러오기 실패: $($_.Exception.Message)" 'err'; Toast "불러오기 실패: $($_.Exception.Message)" 'err' }
            }
        }
        'importBackupPath' {
            $ft = Join-Path $DataDir 'import_trio.txt'
            if (-not $m.pass) { Remove-Item $ft -Force -ErrorAction SilentlyContinue; return }   # 취소
            try { Import-Backup ([string]$m.path) ([string]$m.pass); Remove-Item $ft -Force -ErrorAction SilentlyContinue }
            catch { Toast "불러오기 실패: $($_.Exception.Message)" 'err'; Send-UI @{ type = 'askImportTrio'; path = [string]$m.path; retry = $true } }
        }
        'pickFolder' {
            $dlg = New-Object Windows.Forms.FolderBrowserDialog
            $dlg.Description = "$([int]$m.slot + 1)클라 거상 설치 폴더를 선택하세요"
            $cur = $script:Settings.clientPaths[[int]$m.slot]
            if ($cur -and (Test-Path $cur)) { $dlg.SelectedPath = $cur }
            if ($dlg.ShowDialog($script:Form) -eq 'OK') { Send-UI @{ type = 'folder'; slot = [int]$m.slot; path = $dlg.SelectedPath } }
        }
        'setTheme' {
            $t = [string]$m.theme
            if (@('gold', 'mono', 'blue', 'green', 'beige', 'user') -contains $t) { $script:Settings.uiTheme = $t }
            if ([string]$m.user -match '^#[0-9a-fA-F]{6}$') { $script:Settings.uiThemeUser = [string]$m.user }
            Save-Settings
        }
        'setScale' { $script:Settings.uiScale = [double]$m.scale; Apply-Scale $script:Settings.uiScale; Save-WinBounds; Save-Settings }
        'checkVersion' { Start-Worker 'version' }
        'patch' { Start-Worker 'patch' ([bool]$m.force) }
        'doUpdate' { Start-AppUpdate }
        'rebuild' {
            $pr = $(if ($null -ne $m.preset) { $script:Settings.presets[[int]$m.preset] } else { $script:Settings.presets[$script:Settings.currentPreset] })
            Start-Worker 'rebuild' $false $pr.clientPaths $pr.server
        }
        'run' { Start-Run $m.slots $m.otps }
        'prelogin' { Start-PreLogin ([int]$m.slot) ([string]$m.code) }
        'otp' {
            $sl = $script:Slots[[int]$m.slot]
            $sl.Otp = ([string]$m.code) -replace '\D', ''
            if ($sl.State -eq 'needOtp' -and $sl.Otp.Length -eq 8) { Submit-Otp $sl }
        }
        'skip' { $sl = $script:Slots[[int]$m.slot]; if (@('ready', 'launched', 'launching') -notcontains $sl.State) { Set-SlotState $sl 'skipped' } }
        'cancel' { Stop-Run }
        'confirmReply' {
            $sl = $script:Slots[[int]$m.slot]
            try { if ([bool]$m.yes -and $sl.DialogArgs) { $sl.DialogArgs.Accept() } } catch { }
            try { if ($sl.Deferral) { $sl.Deferral.Complete() } } catch { }
            $sl.DialogArgs = $null; $sl.Deferral = $null
        }
        'showBrowser' { Show-SessionWindow -1 }
        'homepage' { Open-Homepage ([int]$m.slot) ([string]$m.otp) }
        'openUrl' { Start-Process ([string]$m.url) }
        'openFolder' { $p = $script:Settings.clientPaths[[int]$m.slot]; if ($p -and (Test-Path $p)) { Start-Process explorer.exe $p } }
    }
}

# ─────────────────────────────────────────────────────────────
#  창 구성
# ─────────────────────────────────────────────────────────────
$Form = New-Object Windows.Forms.Form
$Form.Text = '거상 트리오'
$Form.StartPosition = 'CenterScreen'
$g = [Drawing.Graphics]::FromHwnd([IntPtr]::Zero); $script:Dpi = $g.DpiX / 96.0; $g.Dispose()   # 화면 배율(125%·150%) 반영
$wa0 = [Windows.Forms.Screen]::PrimaryScreen.WorkingArea
$Form.ClientSize = New-Object Drawing.Size([Math]::Min([int](510 * $script:Dpi), $wa0.Width - 20), [Math]::Min([int](290 * $script:Dpi), $wa0.Height - 40))
$Form.MinimumSize = New-Object Drawing.Size([int](460 * $script:Dpi), [int](260 * $script:Dpi))
$Form.BackColor = [Drawing.Color]::FromArgb(20, 22, 28)
try { $ico = Join-Path $AppDir 'trio.ico'; if (Test-Path $ico) { $Form.Icon = New-Object Drawing.Icon($ico) } } catch { }
$script:Form = $Form

# 창 위치·크기 기억 : 옮기거나 크기를 바꾸면 저장, 다음 실행 때 그 자리에 표시 (화면 밖이면 가운데)
function Save-WinBounds {
    $f = $script:Form
    if (-not $f -or $f.WindowState -ne 'Normal' -or -not $f.Visible) { return }
    $b = '{0},{1},{2},{3}' -f $f.Left, $f.Top, $f.Width, $f.Height
    if ($b -ne $script:Settings.winBounds) { $script:Settings.winBounds = $b; Save-Settings }
}
try {
    $wb = @(([string]$script:Settings.winBounds) -split ',' | ForEach-Object { [int]$_ })
    if ($wb.Count -eq 4 -and $wb[2] -ge 200 -and $wb[3] -ge 150) {
        $rect = New-Object Drawing.Rectangle($wb[0], $wb[1], $wb[2], $wb[3])
        $onScreen = $false
        foreach ($scr in [Windows.Forms.Screen]::AllScreens) {
            $x = [Drawing.Rectangle]::Intersect($scr.WorkingArea, $rect)
            if ($x.Width -ge 120 -and $x.Height -ge 80) { $onScreen = $true; break }   # 제목 표시줄을 잡을 수 있을 만큼 보이면
        }
        if ($onScreen) { $Form.StartPosition = 'Manual'; $Form.Location = $rect.Location; $Form.Size = $rect.Size }
        else { $script:Settings.winBounds = '' }   # 모니터 구성이 바뀌어 화면 밖이면 기본 위치·크기
    }
} catch { $script:Settings.winBounds = '' }
$Form.add_ResizeEnd({ try { Save-WinBounds } catch { } })

$UiWv = New-Object Microsoft.Web.WebView2.WinForms.WebView2
$cp0 = New-Object Microsoft.Web.WebView2.WinForms.CoreWebView2CreationProperties
$cp0.UserDataFolder = Join-Path $DataDir 'wv_ui'
$UiWv.CreationProperties = $cp0
$UiWv.Dock = 'Fill'
$UiWv.DefaultBackgroundColor = [Drawing.Color]::FromArgb(20, 22, 28)
$Form.Controls.Add($UiWv)
$script:UiWv = $UiWv

$UiWv.add_CoreWebView2InitializationCompleted({ param($s, $e)
    if (-not $e.IsSuccess) {
        Write-Log "UI 초기화 실패: $($e.InitializationException.Message)"
        $r = [Windows.Forms.MessageBox]::Show("화면 구성 요소(WebView2) 초기화에 실패했습니다.`n$($e.InitializationException.Message)`n`n[예] 구성 요소를 다시 받고 재시작`n[아니오] 닫기 (Microsoft Edge WebView2 런타임 설치 필요할 수 있음)", '거상 트리오', 'YesNo', 'Warning')
        if ($r -eq 'Yes') {
            try { Remove-Item (Join-Path $LibDir 'layout2.txt') -Force -ErrorAction SilentlyContinue } catch { }
            $script:Exiting = $true
            Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$PSCommandPath`""
        } else { Start-Process 'https://developer.microsoft.com/microsoft-edge/webview2/' }
        $script:Exiting = $true
        $script:Form.Close()
        return
    }
    $c = $s.CoreWebView2
    $c.Settings.AreDefaultContextMenusEnabled = $false
    $c.Settings.IsZoomControlEnabled = $false
    $c.Settings.IsStatusBarEnabled = $false
    $c.SetVirtualHostNameToFolderMapping('trio.app', $AppDir, [Microsoft.Web.WebView2.Core.CoreWebView2HostResourceAccessKind]::Allow)
    $c.add_WebMessageReceived({ param($s2, $ev)
        try { On-UiMessage ($ev.WebMessageAsJson | ConvertFrom-Json) }
        catch { Log "처리 오류: $($_.Exception.Message)" 'err'; Write-Log $_.ScriptStackTrace }
    })
    $c.Navigate('https://trio.app/ui.html')
})

# 로그인 세션 창 (평소엔 숨김, '로그인 창 보기' 로 확인 가능)
$SessionForm = New-Object Windows.Forms.Form
$SessionForm.Text = '거상 트리오 - 로그인 창 (1클라 | 2클라 | 3클라)'
$SessionForm.StartPosition = 'Manual'
$SessionForm.Location = New-Object Drawing.Point(-32000, -32000)
$SessionForm.Size = New-Object Drawing.Size(1500, 820)
$SessionForm.ShowInTaskbar = $false
$SessionForm.Owner = $Form
$SessionForm.add_FormClosing({ param($s, $e) if ($e.CloseReason -eq 'UserClosing') { $e.Cancel = $true; $s.Hide() } })
$script:SessionForm = $SessionForm
$table = New-Object Windows.Forms.TableLayoutPanel
$table.Dock = 'Fill'; $table.ColumnCount = 3; $table.RowCount = 1
foreach ($i in 0..2) { [void]$table.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle([Windows.Forms.SizeType]::Percent, 33.33))) }
$SessionForm.Controls.Add($table)
$script:SessionTable = $table

foreach ($sl in $script:Slots) {
    $wv = New-Object Microsoft.Web.WebView2.WinForms.WebView2
    $cpx = New-Object Microsoft.Web.WebView2.WinForms.CoreWebView2CreationProperties
    $cpx.UserDataFolder = Join-Path $DataDir ("wv_client{0}" -f ($sl.Index + 1))   # 클라마다 쿠키 분리
    $wv.CreationProperties = $cpx
    $wv.Dock = 'Fill'
    $wv.add_CoreWebView2InitializationCompleted({ param($s, $e) try { On-SlotInit $s $e } catch { Write-Log "Slot 초기화 오류: $($_.Exception.Message)" } })
    $table.Controls.Add($wv, $sl.Index, 0)
    $sl.Wv = $wv
}

# 주기 작업 (로그인/실행 진행, 패치 진행, 실행 중 클라 표시)
$Timer = New-Object Windows.Forms.Timer
$Timer.Interval = 200
$script:TickCount = 0
$Timer.add_Tick({
    try { Show-NextPageDialog } catch { }
    try {
        if ($script:ShowEvt.WaitOne(0)) { Show-Main }   # 실행 파일을 또 눌렀을 때 창 보이기
        Tick-Slots
        if ($script:TickCount % 25 -eq 0) { Tick-KeepAlive }
        if ($script:TickCount % 5 -eq 0) { Tick-UpdateCheck; Tick-NotesFetch }
        if ($script:TickCount % 3 -eq 0) { Tick-TrayBlink }
        if ($script:Run -and $script:Run.Phase -ne 'done') { Tick-Run }
        if ($script:Job) { Tick-Job }
        $script:TickCount++
        if ($script:UiReady -and ($script:TickCount % 10 -eq 0)) {   # 2초마다 실행 중 클라 확인
            $rs = Get-RunningSlots
            $sig = ($rs -join ',')
            if ($sig -ne $script:RunningPrev) { $script:RunningPrev = $sig; Send-UI @{ type = 'running'; slots = $rs } }
        }
    } catch { Write-Log "Tick 오류: $($_.Exception.Message) $($_.ScriptStackTrace)" }
})

# 알림 영역 아이콘 : 닫기(X) → 숨김, 우클릭 → 종료
$script:Exiting = $false
$Tray = New-Object Windows.Forms.NotifyIcon
$Tray.Text = '거상 트리오'
$Tray.Icon = $(if ($Form.Icon) { $Form.Icon } else { [Drawing.SystemIcons]::Application })
$menu = New-Object Windows.Forms.ContextMenuStrip
$miOpen = $menu.Items.Add('열기')
$miOpen.Font = New-Object Drawing.Font($miOpen.Font, [Drawing.FontStyle]::Bold)
[void]$menu.Items.Add('-')
$miExit = $menu.Items.Add('종료')
$Tray.ContextMenuStrip = $menu
$script:Tray = $Tray

# 새 버전 알림 : 알림 영역 아이콘 깜빡임(배지) + 우클릭 메뉴 맨 위 [업데이트 vX 설치] + 작업표시줄 단추 깜빡임
$miUpd = New-Object Windows.Forms.ToolStripMenuItem('업데이트')
$miUpd.Font = New-Object Drawing.Font($miUpd.Font, [Drawing.FontStyle]::Bold)
$miUpd.Available = $false
$miUpdSep = New-Object Windows.Forms.ToolStripSeparator
$miUpdSep.Available = $false
$menu.Items.Insert(0, $miUpdSep); $menu.Items.Insert(0, $miUpd)
$script:MiUpd = $miUpd; $script:MiUpdSep = $miUpdSep
$script:TrayIconNormal = $Tray.Icon
$script:TrayIconBadge = $null
try {
    $bmp = New-Object Drawing.Bitmap(32, 32)
    $gr = [Drawing.Graphics]::FromImage($bmp); $gr.SmoothingMode = 'AntiAlias'
    $gr.DrawIcon($script:TrayIconNormal, (New-Object Drawing.Rectangle(0, 0, 32, 32)))
    $gr.FillEllipse((New-Object Drawing.SolidBrush([Drawing.Color]::FromArgb(255, 230, 172, 52))), 15, 0, 17, 17)
    $gr.DrawEllipse((New-Object Drawing.Pen([Drawing.Color]::White, 2)), 16, 1, 15, 15)
    $gr.Dispose()
    $script:TrayIconBadge = [Drawing.Icon]::FromHandle($bmp.GetHicon())
} catch { }
$script:TrayBlink = $false
function Start-UpdateAttention([string]$ver) {
    $script:MiUpd.Text = "업데이트 v$ver 설치"; $script:MiUpd.Available = $true; $script:MiUpdSep.Available = $true
    $script:Tray.Text = "거상 트리오 - v$ver 업데이트 있음"
    if ($script:TrayIconBadge) { $script:TrayBlink = $true }
    try { if ($script:Form.Visible) { [TrioFlash]::Start($script:Form.Handle) } } catch { }   # 작업표시줄 단추 깜빡임 (창을 앞으로 가져오면 멈춤)
}
function Stop-TrayBlink {   # 깜빡임만 멈추고 배지는 남김 (업데이트가 있다는 표시)
    $script:TrayBlink = $false
    if ($script:TrayIconBadge) { $script:Tray.Icon = $script:TrayIconBadge }
}
function Tick-TrayBlink {
    if (-not $script:TrayBlink) { return }
    $script:Tray.Icon = $(if ([object]::ReferenceEquals($script:Tray.Icon, $script:TrayIconBadge)) { $script:TrayIconNormal } else { $script:TrayIconBadge })
}
$miUpd.add_Click({ Stop-TrayBlink; Start-AppUpdate })
function Show-Main {
    if ($script:TrayBlink) { Stop-TrayBlink }
    $script:Form.Show()
    if ($script:Form.WindowState -eq 'Minimized') { $script:Form.WindowState = 'Normal' }
    $script:Form.Activate()
}
$miOpen.add_Click({ Show-Main })
$Tray.add_MouseDoubleClick({ param($s, $e) if ($e.Button -eq 'Left') { Show-Main } })
$Tray.add_MouseClick({ param($s, $e) if ($e.Button -eq 'Left') { Show-Main } })
$Tray.add_BalloonTipClicked({ Show-Main })
$miExit.add_Click({ $script:Exiting = $true; $script:Form.Close() })
$Tray.Visible = $true
$script:TrayTipShown = $false

$Form.add_Shown({
    [void]$script:UiWv.EnsureCoreWebView2Async($null)
    $script:SessionForm.Show(); $script:SessionForm.Hide()   # 창 핸들 생성 후 숨김
    foreach ($sl in $script:Slots) { [void]$sl.Wv.EnsureCoreWebView2Async($null) }
    $Timer.Start()
})
$Form.add_FormClosing({ param($s, $e)
    try { Save-WinBounds } catch { }
    if (-not $script:Exiting -and $e.CloseReason -eq 'UserClosing') {   # 닫기(X) → 알림 영역으로
        $e.Cancel = $true
        $s.Hide()
        if (-not $script:TrayTipShown) {
            $script:TrayTipShown = $true
            $script:Tray.ShowBalloonTip(2500, '거상 트리오', '알림 영역에서 계속 실행 중입니다. (로그인 유지) 종료는 아이콘 우클릭 → 종료', 'Info')
        }
        return
    }
    try { $script:Tray.Visible = $false; $script:Tray.Dispose() } catch { }
    $Timer.Stop()
    try { Save-Settings } catch { }
    Write-Log '===== 종료 ====='
})

[Windows.Forms.Application]::Run($Form)
foreach ($sl in $script:Slots) { try { $sl.Wv.Dispose() } catch { } }
try { $UiWv.Dispose() } catch { }
if ($script:RestartForUpdate) {   # 실행 중 [업데이트] → 다시 켜면서 바로 패치 (시작 시 업데이트 확인에서 묻지 않음)
    [Environment]::SetEnvironmentVariable('GERSANGTRIO_AUTOUPDATE', '1', 'Process')
    Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$PSCommandPath`""
    try { $script:Mutex.ReleaseMutex() } catch { }
}
