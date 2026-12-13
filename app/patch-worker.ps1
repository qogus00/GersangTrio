# ─────────────────────────────────────────────────────────────
#  거상 트리오 - 패치 / 다클라 재구성 작업 (백그라운드 실행)
#  원본: GersangStation Mini (byungmeo) 의 Form_Patcher / ClientCreator 로직을 옮긴 것
# ─────────────────────────────────────────────────────────────
param($Status, $P)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem, System.Net.Http
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
[Net.ServicePointManager]::DefaultConnectionLimit = 16   # 동시 다운로드 허용
$UA = 'Mozilla/4.0 (compatible; MSIE 8.0)'
$Server = $(if ($P.Server) { [string]$P.Server } else { 'Gersang_Server' })   # 본섭 Gersang_Server / 테섭 Test_Server
$UrlInfo  = "https://akgersang.xdn.kinxcdn.com/Gersang/Patch/$Server/Client_info_File/"
$UrlPatch = "https://akgersang.xdn.kinxcdn.com/Gersang/Patch/$Server/Client_Patch_File/"
$UrlVsn   = "https://akgersang.xdn.kinxcdn.com/Gersang/Patch/$Server/Client_Patch_File/Online/vsn.dat.gsz"
$Euckr = [Text.Encoding]::GetEncoding(949)

function Say([int]$pct, [string]$text) {
    if ($pct -ge 0) { $Status.Pct = $pct }
    $Status.Text = $text
    [void]$Status.Log.Add($text)
}

function Read-Vsn([string]$file) {
    $fs = [IO.File]::OpenRead($file)
    try { $br = New-Object IO.BinaryReader($fs); return (-($br.ReadInt32() + 1)) }
    finally { $fs.Close() }
}

function New-Http {
    $h = New-Object Net.Http.HttpClient
    $h.Timeout = [TimeSpan]::FromSeconds(120)
    [void]$h.DefaultRequestHeaders.TryAddWithoutValidation('User-Agent', $UA)
    return $h
}

# zip(.gsz) 을 덮어쓰기로 풀기 (.NET Framework 에는 overwrite 옵션이 없어 직접 구현)
function Expand-Gsz([string]$zipPath, [string]$destDir) {
    $zip = [IO.Compression.ZipFile]::OpenRead($zipPath)
    try {
        foreach ($en in $zip.Entries) {
            $name = $en.FullName -replace '/', '\'
            if ($name.EndsWith('\')) { [void][IO.Directory]::CreateDirectory((Join-Path $destDir $name)); continue }
            $target = [IO.Path]::GetFullPath((Join-Path $destDir $name))
            if (-not $target.StartsWith([IO.Path]::GetFullPath($destDir), [StringComparison]::OrdinalIgnoreCase)) { continue }
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))
            [IO.Compression.ZipFileExtensions]::ExtractToFile($en, $target, $true)
        }
    } finally { $zip.Dispose() }
}

function Get-LatestVersion {
    $bin = Join-Path $P.DataDir 'bin'
    [void][IO.Directory]::CreateDirectory($bin)
    $gsz = Join-Path $bin 'vsn.dat.gsz'
    $h = New-Http
    try {
        $bytes = $h.GetByteArrayAsync($UrlVsn).GetAwaiter().GetResult()
        [IO.File]::WriteAllBytes($gsz, $bytes)
    } finally { $h.Dispose() }
    $vsn = Join-Path $bin 'vsn.dat'
    if (Test-Path $vsn) { Remove-Item $vsn -Force }
    Expand-Gsz $gsz $bin
    return (Read-Vsn $vsn)
}

function Get-CurrentVersion([string]$main) {
    return (Read-Vsn (Join-Path $main 'Online\vsn.dat'))
}

# ── 다클라(심볼릭 링크) 재구성 : ClientCreator.CreateSymbolClient (v34100 이후 레이아웃) ──
function Test-Reparse([string]$path) {
    try { return (([IO.File]::GetAttributes($path) -band [IO.FileAttributes]::ReparsePoint) -ne 0) } catch { return $false }
}
function Ensure-RealDir([string]$dir) {
    if (Test-Reparse $dir) { [IO.Directory]::Delete($dir) }   # 링크만 삭제(비재귀)
    elseif ([IO.File]::Exists($dir)) { [IO.File]::Delete($dir) }
    [void][IO.Directory]::CreateDirectory($dir)
}
function Set-DirLink([string]$src, [string]$dst) {
    if (Test-Reparse $dst) { [IO.Directory]::Delete($dst) }                 # 기존 링크(대상이 사라진 링크 포함) 삭제
    elseif ([IO.Directory]::Exists($dst)) { [IO.Directory]::Delete($dst) }  # 실제 폴더에 내용이 있으면 여기서 예외 → 원본 보호
    elseif ([IO.File]::Exists($dst)) { [IO.File]::Delete($dst) }
    [void](New-Item -ItemType SymbolicLink -Path $dst -Value $src -Force:$false)
    if (-not [IO.Directory]::Exists($dst)) { throw "심볼릭 링크 생성 실패: $dst" }
}
function Copy-Tree([string]$src, [string]$dst, [bool]$overwrite) {
    Ensure-RealDir $dst
    foreach ($f in [IO.Directory]::GetFiles($src)) {
        $t = Join-Path $dst ([IO.Path]::GetFileName($f))
        if (-not $overwrite -and [IO.File]::Exists($t)) { continue }
        [IO.File]::Copy($f, $t, $true)
    }
    foreach ($d in [IO.Directory]::GetDirectories($src)) {
        Copy-Tree $d (Join-Path $dst ([IO.Path]::GetFileName($d))) $overwrite
    }
}

function Build-SymbolClient([string]$org, [string]$dst) {
    $org = $org.TrimEnd('\'); $dst = [IO.Path]::GetFullPath($dst.Trim()).TrimEnd('\')
    if ($dst -ieq $org -or $dst.StartsWith($org + '\', [StringComparison]::OrdinalIgnoreCase) -or $org.StartsWith($dst + '\', [StringComparison]::OrdinalIgnoreCase)) {
        throw "다클라 경로가 본클라 경로와 겹칩니다: $dst"
    }
    $root = [IO.Path]::GetPathRoot($dst)
    $fmt = (New-Object IO.DriveInfo($root)).DriveFormat
    if ($fmt -ne 'NTFS' -and $fmt -ne 'UDF') { throw "다클라를 만들 수 없는 드라이브 형식($fmt) 입니다: $root" }

    $orgOnline = Join-Path $org 'Online'
    $dstMap = Join-Path $dst 'Online\Map'
    if ([IO.Directory]::Exists($dstMap) -and -not (Test-Reparse $dstMap)) {
        throw "$dst 에 복사-붙여넣기로 만든 클라이언트가 있습니다. 삭제 후 다시 시도해주세요."
    }
    [void][IO.Directory]::CreateDirectory($dst)

    # Online : 파일은 복사, 하위 폴더는 링크
    $dstOnline = Join-Path $dst 'Online'
    Ensure-RealDir $dstOnline
    foreach ($f in [IO.Directory]::GetFiles($orgOnline)) { [IO.File]::Copy($f, (Join-Path $dstOnline ([IO.Path]::GetFileName($f))), $true) }
    foreach ($d in [IO.Directory]::GetDirectories($orgOnline)) { Set-DirLink $d (Join-Path $dstOnline ([IO.Path]::GetFileName($d))) }

    # XIGNCODE : 실제 복사
    Copy-Tree (Join-Path $org 'XIGNCODE') (Join-Path $dst 'XIGNCODE') $true

    # 나머지 최상위 폴더 : 링크 (Assets 는 Config 만 개별 보관)
    foreach ($d in [IO.Directory]::GetDirectories($org)) {
        $n = [IO.Path]::GetFileName($d)
        if (@('XIGNCODE', 'Online', 'TempFiles', 'GersangDown') -contains $n) { continue }
        $t = Join-Path $dst $n
        if ($n -ieq 'Assets') {
            Ensure-RealDir $t
            foreach ($f in [IO.Directory]::GetFiles($d)) { [IO.File]::Copy($f, (Join-Path $t ([IO.Path]::GetFileName($f))), $true) }
            foreach ($sd in [IO.Directory]::GetDirectories($d)) {
                $sn = [IO.Path]::GetFileName($sd)
                if ($sn -ieq 'Config') { Copy-Tree $sd (Join-Path $t $sn) $false }   # 클라별 설정은 덮어쓰지 않음
                else { Set-DirLink $sd (Join-Path $t $sn) }
            }
            continue
        }
        Set-DirLink $d $t
    }

    # 최상위 파일 : 복사
    foreach ($f in [IO.Directory]::GetFiles($org)) {
        $ext = [IO.Path]::GetExtension($f).ToLower()
        if (@('.tmp', '.bmp', '.dmp') -contains $ext) { continue }
        [IO.File]::Copy($f, (Join-Path $dst ([IO.Path]::GetFileName($f))), $true)
    }
}

function Rebuild-Clients {
    $org = $P.ClientPaths[0]
    $cur = Get-CurrentVersion $org
    if ($cur -lt 34100) { throw "본클라 버전($cur)이 34100 미만입니다. 거상을 재설치한 뒤 사용해주세요." }
    foreach ($i in 1, 2) {
        $dst = $P.ClientPaths[$i]
        if ([string]::IsNullOrWhiteSpace($dst)) { continue }
        Say -1 "$($i+1)클라 재구성 중... ($dst)"
        Build-SymbolClient $org $dst
        Say -1 "$($i+1)클라 재구성 완료"
    }
}

function Download-All($list) {
    # $list : ArrayList of @{Url; Path}
    $h = New-Http
    $pending = New-Object Collections.ArrayList
    foreach ($x in $list) { [void]$pending.Add($x) }
    $total = $pending.Count; $done = 0
    try {
        for ($round = 0; $round -lt 10 -and $pending.Count -gt 0; $round++) {
            if ($round -gt 0) { Say -1 "실패한 $($pending.Count)개 파일 재시도 ($round)..." ; Start-Sleep -Seconds 2 }
            $failed = New-Object Collections.ArrayList
            for ($i = 0; $i -lt $pending.Count; $i += 8) {
                $batch = @($pending[$i..([Math]::Min($i + 7, $pending.Count - 1))])
                $tasks = @(); foreach ($b in $batch) { $tasks += , $h.GetByteArrayAsync($b.Url) }
                try { [Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]$tasks) } catch { }
                for ($k = 0; $k -lt $batch.Count; $k++) {
                    $t = $tasks[$k]
                    if ($t.Status -eq 'RanToCompletion') {
                        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($batch[$k].Path))
                        [IO.File]::WriteAllBytes($batch[$k].Path, $t.Result)
                        $done++
                    } else { [void]$failed.Add($batch[$k]) }
                }
                $Status.Pct = 10 + [int](50 * $done / [Math]::Max(1, $total))
                $Status.Text = "다운로드 중... ($done / $total)"
            }
            $pending = $failed
        }
    } finally { $h.Dispose() }
    if ($pending.Count -gt 0) { throw "패치 파일 $($pending.Count)개를 받지 못했습니다. 인터넷 연결을 확인 후 다시 시도해주세요." }
}

function Run-Patch {
    $main = $P.ClientPaths[0]
    Say 2 '버전 확인 중...'
    $cur = Get-CurrentVersion $main
    $lat = Get-LatestVersion
    $Status.Current = $cur; $Status.Latest = $lat
    if ($cur -lt 34100 -and $lat -ge 34100) { throw "현재 버전($cur)은 v34100 미만이라 패치가 지원되지 않습니다. 재설치가 필요합니다." }
    $equal = 1
    if ($cur -eq $lat) {
        if (-not $P.Force) { Say 100 "이미 최신 버전입니다. ($cur)"; return }
        $equal = 0
    }

    $patchRoot = Join-Path $P.DataDir 'patch'
    $infoDir = Join-Path $patchRoot 'info'
    $fileDir = Join-Path $patchRoot "$($Server)_$cur-$lat"
    [void][IO.Directory]::CreateDirectory($infoDir); [void][IO.Directory]::CreateDirectory($fileDir)

    Say 5 "패치 목록 받는 중... ($cur → $lat)"
    $h = New-Http
    $infos = @()
    try {
        for ($v = $cur + $equal; $v -le $lat; $v++) {
            $r = $h.GetAsync($UrlInfo + $v).GetAwaiter().GetResult()
            if (-not $r.IsSuccessStatusCode) { continue }
            $bytes = $r.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult()
            $f = Join-Path $infoDir "$($Server)_$v.txt"
            [IO.File]::WriteAllBytes($f, $bytes)
            $infos += $f
        }
    } finally { $h.Dispose() }

    $seen = @{}
    $list = New-Object Collections.ArrayList
    foreach ($f in $infos) {
        $lines = [IO.File]::ReadAllLines($f, $Euckr)
        for ($i = 4; $i -lt $lines.Length; $i++) {
            $row = $lines[$i].Split("`t")
            if ($row[0] -eq ';EOF') { break }
            if ($row.Length -lt 4) { continue }
            $name = $row[1]; $inner = $row[3]
            $url = ($UrlPatch + ($inner -replace '\\', '/').TrimStart('/') + $name)
            $url = $url -replace '(?<!:)/{2,}', '/'
            if ($seen.ContainsKey($url)) { continue }
            $seen[$url] = 1
            $local = Join-Path $fileDir (($inner.Trim('\')) + '\' + $name).TrimStart('\')
            if (-not [IO.File]::Exists($local)) { [void]$list.Add(@{ Url = $url; Path = $local }) }
        }
    }
    Say 10 "다운로드 시작 (파일 $($list.Count)개)"
    Download-All $list

    Say 62 '본클라에 패치 적용 중...'
    foreach ($file in [IO.Directory]::EnumerateFiles($fileDir, '*', [IO.SearchOption]::AllDirectories)) {
        $rel = $file.Substring($fileDir.Length)
        $dest = Join-Path $main ([IO.Path]::GetDirectoryName($rel).TrimStart('\'))
        try { Expand-Gsz $file $dest } catch { [void]$Status.Log.Add("압축 해제 오류: $file  $($_.Exception.Message)") }
    }

    if ($P.ClientPaths[1] -or $P.ClientPaths[2]) {
        Say 82 '2·3클라 재구성 중...'
        Rebuild-Clients
    }
    if ($P.DeleteAfter) { try { [IO.Directory]::Delete($fileDir, $true) } catch { } }
    $Status.Current = Get-CurrentVersion $main
    Say 100 "패치 완료! (현재 버전 $($Status.Current))"
}

try {
    switch ($P.Mode) {
        'version' {
            $Status.Current = $null
            try { $Status.Current = Get-CurrentVersion $P.ClientPaths[0] } catch { }
            $Status.Latest = Get-LatestVersion
            Say 100 '버전 확인 완료'
        }
        'patch'   { Run-Patch }
        'rebuild' { Rebuild-Clients; Say 100 '다클라 재구성 완료' }
    }
    $Status.Ok = $true
} catch {
    $Status.Ok = $false
    $Status.Error = $_.Exception.Message
    [void]$Status.Log.Add("오류: $($_.Exception.Message)")
} finally {
    $Status.Done = $true
}
