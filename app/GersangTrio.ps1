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

# ── 바탕화면 바로가기 (첫 실행 때 1회, 폴더를 옮긴 경우 다시 만듦) ──
#    관리자 권한으로 바뀌기 전에 실행해야 실제 사용자의 바탕화면에 만들어짐
function Ensure-DesktopShortcut {
    $flag = Join-Path $DataDir 'shortcut.txt'
    if ((Test-Path $flag) -and ([IO.File]::ReadAllText($flag).Trim() -eq $PSCommandPath)) { return }
    $desk = [Environment]::GetFolderPath('Desktop')
    if (-not $desk) { return }
    $ws = New-Object -ComObject WScript.Shell
    $sc = $ws.CreateShortcut((Join-Path $desk '거상 트리오.lnk'))
    $sc.TargetPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $sc.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$PSCommandPath`""
    $sc.WorkingDirectory = $BaseDir
    $ico = Join-Path $AppDir 'trio.ico'
    if (Test-Path $ico) { $sc.IconLocation = "$ico,0" }
    $sc.Description = '거상 트리오 - 3계정 한 번에 접속'
    $sc.WindowStyle = 7   # 최소화
    $sc.Save()
    [IO.File]::WriteAllText($flag, $PSCommandPath)
}
try { Ensure-DesktopShortcut } catch { }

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
[Windows.Forms.Application]::EnableVisualStyles()

function Write-Log([string]$text) {
    try { Add-Content -Path $LogFile -Value ("[{0:yyyy-MM-dd HH:mm:ss}] {1}" -f (Get-Date), $text) -Encoding UTF8 } catch { }
}
Write-Log '===== 거상 트리오 시작 ====='

# ── 자동 업데이트 : 깃허브의 app\version.txt 가 더 높으면 알림 → 사용자가 [예] 를 누르면
#    새 파일로 교체 후 다시 실행 (data 폴더 = 설정·비밀번호·로그는 건드리지 않음)
function Get-WebText([string]$url, [int]$timeoutMs = 5000) {
    $req = [Net.HttpWebRequest]::Create($url)
    $req.Timeout = $timeoutMs; $req.ReadWriteTimeout = $timeoutMs
    $req.UserAgent = 'GersangTrio'
    $req.Headers.Add('Cache-Control', 'no-cache')
    $res = $req.GetResponse()
    try { return (New-Object IO.StreamReader($res.GetResponseStream(), [Text.Encoding]::UTF8)).ReadToEnd() } finally { $res.Close() }
}
function Invoke-SelfUpdate {
    $cfgFile = Join-Path $AppDir 'update.json'
    if (-not (Test-Path $cfgFile)) { return }
    $cfg = [IO.File]::ReadAllText($cfgFile, [Text.Encoding]::UTF8) | ConvertFrom-Json
    $repo = [string]$cfg.repo; $branch = $(if ($cfg.branch) { [string]$cfg.branch } else { 'main' })
    if (-not $repo) { return }
    $localVer = [version]'0.0.0'
    try { $localVer = [version]([IO.File]::ReadAllText((Join-Path $AppDir 'version.txt')).Trim()) } catch { }
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $raw = "https://raw.githubusercontent.com/$repo/$branch"
    $remoteVer = [version]((Get-WebText "$raw/app/version.txt?t=$([DateTime]::Now.Ticks)").Trim())
    if ($remoteVer -le $localVer) { return }
    Write-Log "업데이트 발견: $localVer → $remoteVer"

    # 변경 내역(app\changelog.txt) 중 새 버전 부분만 보여줌
    $notes = ''
    try {
        $cl = (Get-WebText "$raw/app/changelog.txt?t=$([DateTime]::Now.Ticks)") -split "`r?`n"
        $buf = New-Object Collections.ArrayList; $take = $false
        foreach ($line in $cl) {
            if ($line -match '^\s*\[?v?(\d+\.\d+(\.\d+)?)\]?') {
                $v = [version]$Matches[1]
                $take = ($v -gt $localVer)
            }
            if ($take) { [void]$buf.Add($line) }
        }
        $notes = (($buf | Select-Object -First 25) -join "`n").Trim()
    } catch { }

    $msg = "거상 트리오 새 버전이 있습니다.`n`n  현재 버전 : v$localVer`n  새 버전   : v$remoteVer"
    if ($notes) { $msg += "`n`n[변경 내용]`n$notes" }
    $msg += "`n`n지금 업데이트할까요?`n(설정·계정·비밀번호는 그대로 유지됩니다)"
    $owner = New-Object Windows.Forms.Form -Property @{ TopMost = $true; ShowInTaskbar = $false; StartPosition = 'Manual'; Location = (New-Object Drawing.Point(-32000, -32000)); Size = (New-Object Drawing.Size(1, 1)) }
    $owner.Show()
    $ans = [Windows.Forms.MessageBox]::Show($owner, $msg, '거상 트리오 - 업데이트 알림', 'YesNo', 'Information')
    $owner.Close(); $owner.Dispose()
    if ($ans -ne 'Yes') { Write-Log "업데이트 보류 (사용자 선택): v$remoteVer"; return }

    try {
        $wc = New-Object Net.WebClient
        $wc.Headers.Add('User-Agent', 'GersangTrio')
        $zipPath = Join-Path $DataDir 'update.zip'
        $tmp = Join-Path $DataDir 'update_tmp'
        $wc.DownloadFile("https://codeload.github.com/$repo/zip/refs/heads/$branch", $zipPath)
        if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force }
        [IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $tmp)
        $src = Get-ChildItem $tmp -Directory | Select-Object -First 1   # <repo>-<branch> 폴더
        if (-not $src -or -not (Test-Path (Join-Path $src.FullName 'app\GersangTrio.ps1'))) { throw '업데이트 파일 구조가 올바르지 않습니다' }
        Get-ChildItem $src.FullName -Force | Where-Object { $_.Name -ne 'data' -and $_.Name -ne '.git' } | ForEach-Object {
            Copy-Item -LiteralPath $_.FullName -Destination $BaseDir -Recurse -Force
        }
    } catch {
        Write-Log "업데이트 실패: $($_.Exception.Message)"
        [Windows.Forms.MessageBox]::Show("업데이트하지 못했습니다. 기존 버전으로 실행합니다.`n`n$($_.Exception.Message)", '거상 트리오', 'OK', 'Warning') | Out-Null
        return
    } finally {
        Remove-Item (Join-Path $DataDir 'update_tmp') -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item (Join-Path $DataDir 'update.zip') -Force -ErrorAction SilentlyContinue
    }
    Get-ChildItem $BaseDir -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.FullName -notlike "$DataDir*" } | Unblock-File -ErrorAction SilentlyContinue
    Write-Log "업데이트 완료 → $remoteVer, 다시 시작"
    [IO.File]::WriteAllText((Join-Path $DataDir 'updated.txt'), "$localVer → $remoteVer")
    Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$PSCommandPath`""
    exit
}
try { Invoke-SelfUpdate } catch { Write-Log "업데이트 확인 건너뜀: $($_.Exception.Message)" }

# ── WebView2 라이브러리 준비 (최초 1회 NuGet 에서 내려받음) ──
function Ensure-WebView2Lib {
    $core = Join-Path $LibDir 'Microsoft.Web.WebView2.Core.dll'
    $winf = Join-Path $LibDir 'Microsoft.Web.WebView2.WinForms.dll'
    $load = Join-Path $LibDir 'WebView2Loader.dll'
    if ((Test-Path $core) -and (Test-Path $winf) -and (Test-Path $load)) { return }
    [void][IO.Directory]::CreateDirectory($LibDir)
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $nupkg = Join-Path $DataDir 'webview2.nupkg'
    Write-Log 'WebView2 라이브러리 다운로드'
    (New-Object Net.WebClient).DownloadFile('https://www.nuget.org/api/v2/package/Microsoft.Web.WebView2/1.0.2903.40', $nupkg)
    $arch = if ([Environment]::Is64BitProcess) { 'win-x64' } else { 'win-x86' }
    $zip = [IO.Compression.ZipFile]::OpenRead($nupkg)
    try {
        foreach ($en in $zip.Entries) {
            $fn = $en.FullName
            if (($fn -match '^lib/net4[0-9]*/Microsoft\.Web\.WebView2\.(Core|WinForms)\.dll$') -or ($fn -eq "runtimes/$arch/native/WebView2Loader.dll")) {
                [IO.Compression.ZipFileExtensions]::ExtractToFile($en, (Join-Path $LibDir $en.Name), $true)
            }
        }
    } finally { $zip.Dispose() }
    Remove-Item $nupkg -Force -ErrorAction SilentlyContinue
    Get-ChildItem $LibDir | Unblock-File -ErrorAction SilentlyContinue
}
try {
    Ensure-WebView2Lib
    [void][TrioNative]::LoadLibrary((Join-Path $LibDir 'WebView2Loader.dll'))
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
        presets       = @(1..4 | ForEach-Object { @{ name = "프리셋 $_"; slots = @('', '', '') } })
        currentPreset = 0
        deleteAfter   = $true
        autoLaunch    = $true
        uiScale       = 1.0
        followDisplay = $true
        lastAccounts  = @('', '', '')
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
                    @{ name = [string]$ps[$i].name; slots = @(0..2 | ForEach-Object { if ($_ -lt $sl.Count -and $sl[$_]) { [string]$sl[$_] } else { '' } }) }
                } else { @{ name = "프리셋 $($i+1)"; slots = @('', '', '') } }
            })
        }
        if ($null -ne $j.currentPreset) { $s.currentPreset = [int]$j.currentPreset }
        if ($null -ne $j.deleteAfter) { $s.deleteAfter = [bool]$j.deleteAfter }
        if ($null -ne $j.autoLaunch) { $s.autoLaunch = [bool]$j.autoLaunch }
        if ($null -ne $j.uiScale) { $s.uiScale = [double]$j.uiScale }
        if ($null -ne $j.followDisplay) { $s.followDisplay = [bool]$j.followDisplay }
        if ($j.lastAccounts) { $la = @($j.lastAccounts); $s.lastAccounts = @(0..2 | ForEach-Object { if ($_ -lt $la.Count -and $la[$_]) { [string]$la[$_] } else { '' } }) }
    } catch { Write-Log "설정 읽기 실패: $($_.Exception.Message)" }
    return $s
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
        followDisplay = $script:Settings.followDisplay
        lastAccounts = $script:Settings.lastAccounts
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
    foreach ($i in 1..3) {
        $p = [string]$map["client_path_$i"]
        if ($p) { $script:Settings.clientPaths[$i - 1] = Get-FullPath $p }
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
    $cp = @($j.clientPaths)
    for ($i = 0; $i -lt 3; $i++) { if ($i -lt $cp.Count -and $cp[$i]) { $script:Settings.clientPaths[$i] = Get-FullPath ([string]$cp[$i]) } }
    if ($j.presets) {
        $ps = @($j.presets)
        for ($i = 0; $i -lt 4 -and $i -lt $ps.Count; $i++) {
            $sl = @($ps[$i].slots)
            $script:Settings.presets[$i] = @{ name = [string]$ps[$i].name; slots = @(0..2 | ForEach-Object { if ($_ -lt $sl.Count -and $sl[$_]) { [string]$sl[$_] } else { '' } }) }
        }
    }
    if ($null -ne $j.currentPreset) { $script:Settings.currentPreset = [int]$j.currentPreset }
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
    if (-not (Test-Path (Join-Path $p 'GerSangKR.ini'))) { return "본섭 클라 경로가 아닙니다 ($p)" }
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
        Account = $null; Otp = ''; Tries = 0; LoggedIn = $false; LoggedAs = ''; ReadyAt = [datetime]::MinValue; Pre = $false
        DialogArgs = $null; Deferral = $null
    }
})
$script:Run = $null

function Get-Slot($sender) {
    foreach ($sl in $script:Slots) {
        if ([object]::ReferenceEquals($sl.Wv, $sender)) { return $sl }
        if ($sl.Wv -and $sl.Wv.CoreWebView2 -and [object]::ReferenceEquals($sl.Wv.CoreWebView2, $sender)) { return $sl }
    }
    return $null
}

$StateText = @{
    idle = '대기'; queued = '접속 준비'; loggingOut = '연결 중'; submitted = '로그인 중'
    needOtp = 'OTP 입력 대기'; otpSent = 'OTP 확인 중'; waitRetry = '5초 후 재시도'; ready = '로그인 완료'; verified = 'OTP 확인 완료'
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
    if ($url -match 'gersang\.co\.kr') { $slot.LoggedIn = [bool]$pg.loggedIn; if (-not $slot.LoggedIn) { $slot.LoggedAs = '' } }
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
                $slot.LoggedAs = $slot.Account.id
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
        $slot.DialogArgs = $e
        $slot.Deferral = $e.GetDeferral()
        Send-UI @{ type = 'confirm'; slot = $slot.Index; message = $msg }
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
$BusyStates = @('queued', 'loggingOut', 'submitted', 'otpSent', 'needOtp', 'waitRetry')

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
    if ($sl.State -eq 'ready' -and $sl.LoggedIn -and ($sl.LoggedAs -ieq $id)) { Send-UI @{ type = 'verify'; slot = $i; ok = $true }; return }   # 이미 확인됨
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
        # ① 이미 OTP 확인(로그인)된 계정 → 로그인 생략 (20분 이내)
        if (@('ready', 'launched', 'home') -contains $sl.State -and $sl.LoggedIn -and ($sl.LoggedAs -ieq $id) -and (([datetime]::Now - $sl.ReadyAt).TotalMinutes -lt 20)) {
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
    $last = $script:Settings.lastAccounts
    $plan = @()
    foreach ($sl in $targets) {
        $i = $sl.Index; $cfg = Get-ConfigDir $i
        if (-not [IO.Directory]::Exists($cfg) -or (([IO.File]::GetAttributes($cfg) -band [IO.FileAttributes]::ReparsePoint) -ne 0)) { continue }
        $plan += @{ I = $i; Cfg = $cfg; Prev = [string]$last[$i]; Next = [string]$sl.Account.id }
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
            $last[$p.I] = $p.Next
        } catch { Log ("[{0}클라] 화면 설정 적용 실패: {1}" -f ($p.I + 1), $_.Exception.Message) 'warn' }
    }
    $script:Settings.lastAccounts = $last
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
    Set-ItemProperty -Path $key -Name 'InstallPath' -Value $path   # 스타터가 이 경로의 클라를 실행
    Invoke-Js $slot "try{ if(typeof socketStart==='function'){ startRetry = setTimeout(""socketStart('main')"", 2000); } else { chrome.webview.postMessage({t:'err',m:'게임 실행 함수(socketStart)를 찾지 못했습니다'}); } }catch(e){chrome.webview.postMessage({t:'err',m:String(e)})}"
    $proc = Start-Process -FilePath (Get-StarterPath) -PassThru
    Set-SlotState $slot 'launching'
    Log ("[{0}클라] 게임 실행 ({1})" -f ($slot.Index + 1), $path)
    $script:Run.Current = @{ Slot = $slot; Proc = $proc; T0 = [datetime]::Now; SeenAt = $null }
}

function Tick-Slots {
    $now = [datetime]::Now
    foreach ($sl in $script:Slots) {
        switch ($sl.State) {
            'queued' {
                if ($now -ge $sl.StartAt) { $sl.LoggedAs = ''; Set-SlotState $sl 'loggingOut'; $sl.Wv.CoreWebView2.Navigate($UrlLogout) }
            }
            'waitRetry' {
                if ($now -ge $sl.RetryAt) { $sl.RetryAt = [datetime]::MaxValue; Set-SlotState $sl 'loggingOut'; $sl.Wv.CoreWebView2.Navigate($UrlMain) }
            }
            { @('loggingOut', 'submitted', 'otpSent') -contains $_ } {
                if (($now - $sl.Since).TotalSeconds -gt 45) { Set-SlotState $sl 'failed' '홈페이지 응답 시간 초과'; Send-UI @{ type = 'verify'; slot = $sl.Index; ok = $false } }
            }
        }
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

function Apply-Scale([double]$sc) {
    if ($sc -lt 0.8 -or $sc -gt 2.0) { $sc = 1.0 }
    try { $script:UiWv.ZoomFactor = $sc } catch { }
    $wa = [Windows.Forms.Screen]::FromControl($script:Form).WorkingArea
    $w = [Math]::Min([int](510 * $script:Dpi * $sc), $wa.Width - 20)
    $h = [Math]::Min([int](290 * $script:Dpi * $sc), $wa.Height - 40)
    $script:Form.MinimumSize = New-Object Drawing.Size([int](460 * $script:Dpi * $sc * 0.9), [int](260 * $script:Dpi * $sc * 0.9))
    $script:Form.ClientSize = New-Object Drawing.Size($w, $h)
    if ($script:Form.Right -gt $wa.Right) { $script:Form.Left = [Math]::Max($wa.Left, $wa.Right - $script:Form.Width) }
    if ($script:Form.Bottom -gt $wa.Bottom) { $script:Form.Top = [Math]::Max($wa.Top, $wa.Bottom - $script:Form.Height) }
}

function Show-SessionWindow([int]$only = -1) {
    $f = $script:SessionForm; $t = $script:SessionTable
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
function Start-Worker([string]$mode, [bool]$force = $false) {
    if ($script:Job) { Toast '다른 작업이 진행 중입니다.' 'warn'; return }
    if (-not $script:Settings.clientPaths[0]) { Toast '먼저 설정에서 본클라 경로를 지정해주세요.' 'warn'; return }
    if ($mode -ne 'version') {
        if (@(Get-Process -Name Gersang -ErrorAction SilentlyContinue).Count -gt 0) { Toast '거상이 실행 중입니다. 게임을 모두 종료한 뒤 진행해주세요.' 'err'; return }
        $err = Test-ClientPath 0
        if ($err) { Toast "본클라 경로 오류: $err" 'err'; return }
    }
    $status = [hashtable]::Synchronized(@{ Pct = 0; Text = '시작'; Done = $false; Ok = $false; Error = $null; Current = $null; Latest = $null
            Log = [Collections.ArrayList]::Synchronized((New-Object Collections.ArrayList)) })
    $p = @{ Mode = $mode; ClientPaths = @($script:Settings.clientPaths | ForEach-Object { Get-FullPath $_ }); DataDir = $DataDir; Force = $force; DeleteAfter = [bool]$script:Settings.deleteAfter }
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
        'init' { $script:UiReady = $true; Apply-Scale $script:Settings.uiScale; Send-State
            $uf = Join-Path $DataDir 'updated.txt'
            if (Test-Path $uf) { Log "새 버전으로 자동 업데이트되었습니다 ($([IO.File]::ReadAllText($uf)))" 'ok'; Remove-Item $uf -Force }
            $script:RunningPrev = ''; if ($script:Settings.clientPaths[0]) { Start-Worker 'version' } }
        'savePresets' {
            $ps = @($m.presets)
            $script:Settings.presets = @(0..3 | ForEach-Object {
                $sl = @($ps[$_].slots)
                @{ name = [string]$ps[$_].name; slots = @(0..2 | ForEach-Object { if ($sl[$_]) { [string]$sl[$_] } else { '' } }) }
            })
            $script:Settings.currentPreset = [int]$m.currentPreset
            Save-Settings
        }
        'savePaths' {
            $cp = @($m.clientPaths)
            $script:Settings.clientPaths = @(0..2 | ForEach-Object { Get-FullPath ([string]$cp[$_]) })
            Save-Settings; Send-State; $script:RunningPrev = ''
            if ($script:Settings.clientPaths[0]) { Start-Worker 'version' }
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
        'pickFolder' {
            $dlg = New-Object Windows.Forms.FolderBrowserDialog
            $dlg.Description = "$([int]$m.slot + 1)클라 거상 설치 폴더를 선택하세요"
            $cur = $script:Settings.clientPaths[[int]$m.slot]
            if ($cur -and (Test-Path $cur)) { $dlg.SelectedPath = $cur }
            if ($dlg.ShowDialog($script:Form) -eq 'OK') { Send-UI @{ type = 'folder'; slot = [int]$m.slot; path = $dlg.SelectedPath } }
        }
        'setScale' { $script:Settings.uiScale = [double]$m.scale; Apply-Scale $script:Settings.uiScale; Save-Settings }
        'checkVersion' { Start-Worker 'version' }
        'patch' { Start-Worker 'patch' ([bool]$m.force) }
        'rebuild' { Start-Worker 'rebuild' }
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
try { $ti = Join-Path $AppDir 'trio.ico'; if (Test-Path $ti) { $Form.Icon = New-Object Drawing.Icon($ti) } } catch { }
try { if (-not (Test-Path (Join-Path $AppDir 'trio.ico'))) { $ri = Join-Path $script:Settings.clientPaths[0] 'Run.exe'; if (Test-Path $ri) { $Form.Icon = [Drawing.Icon]::ExtractAssociatedIcon($ri) } } } catch { }
$script:Form = $Form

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
        [Windows.Forms.MessageBox]::Show("WebView2 초기화 실패: $($e.InitializationException.Message)`nMicrosoft Edge WebView2 런타임 설치가 필요할 수 있습니다.", '거상 트리오') | Out-Null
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
    try {
        Tick-Slots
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

$Form.add_Shown({
    [void]$script:UiWv.EnsureCoreWebView2Async($null)
    $script:SessionForm.Show(); $script:SessionForm.Hide()   # 창 핸들 생성 후 숨김
    foreach ($sl in $script:Slots) { [void]$sl.Wv.EnsureCoreWebView2Async($null) }
    $Timer.Start()
})
$Form.add_FormClosing({
    $Timer.Stop()
    try { Save-Settings } catch { }
    Write-Log '===== 종료 ====='
})

[Windows.Forms.Application]::Run($Form)
foreach ($sl in $script:Slots) { try { $sl.Wv.Dispose() } catch { } }
try { $UiWv.Dispose() } catch { }
