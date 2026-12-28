<#
  WW-ClientLink.ps1  -  명조 클라이언트 심볼릭 링크 도구 v1.2
  [링크 생성] 원본 클라이언트의 Paks / Resources(영상 포함) / (UHD·HD·SD) 폴더를 대상 클라이언트에 심볼릭 링크로 연결해 용량 중복을 없앱니다.
              대상의 기존 폴더는 삭제하지 않고 이름 뒤에 _backup 을 붙여 보관하며, 확인 후 [백업 삭제]로 정리합니다.
  [링크 관리] 클라이언트(최대 4개: 원본 1 + 링크 3)를 등록해 링크 현황을 확인하고, 연결·해제·깨진 링크 정리·백업 삭제·업데이트 후 동기화를 합니다.
  등록 정보는 이 도구가 있는 폴더의 WW-ClientLink.json, 로그는 logs 폴더에 저장됩니다.
  실행: WW-ClientLink.bat 더블클릭 (관리자 권한이 아니면 UAC 창을 띄워 자기 자신을 관리자 권한으로 다시 실행합니다)
#>
param([switch]$NoGui, [switch]$Elevated)   # Elevated: 승격해서 다시 실행한 경우 (도구가 스스로 붙임)

$ErrorActionPreference = 'Stop'
$ToolVersion = '1.2'
$GameDirName = 'Wuthering Waves Game'

# ---------------------------------------------------------------- 관리자 권한 확인 / 자동 상승 (심볼릭 링크 생성에 필요)
if (-not $NoGui) {
    $elevId = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($elevId)

    if (-not $principal.IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator
    )) {
        try {
            # 승격했는데도 관리자가 아니면 계속 다시 실행하게 되므로 멈춘다
            if ($Elevated) { throw '승격한 뒤에도 관리자 권한이 없습니다. 관리자 계정으로 실행해 주세요.' }
            # -WindowStyle 을 여기에도 지정해야 Windows 터미널에서 콘솔 창이 최소화로 남지 않는다
            Start-Process -FilePath 'powershell.exe' `
                -Verb RunAs `
                -WindowStyle Hidden `
                -ErrorAction Stop `
                -ArgumentList @(
                    '-NoProfile',
                    '-ExecutionPolicy', 'Bypass',
                    '-STA',
                    '-WindowStyle', 'Hidden',
                    '-File', "`"$PSCommandPath`"", '-Elevated'
                )
        }
        catch {
            Add-Type -AssemblyName System.Windows.Forms
            $elevMsg = "관리자 권한 승격에 실패하였습니다.`n재실행 후 관리자 권한을 허용하거나 WW-ClientLink.bat 우클릭 후 관리자 권한으로 실행해주세요."
            # UAC 창에서 [아니요]를 누른 경우(1223)가 아니면 원인도 함께 표시한다
            if ($_.Exception.Message -notlike ('*' + (New-Object ComponentModel.Win32Exception(1223)).Message.TrimEnd('.') + '*')) { $elevMsg += "`n`n원인: $($_.Exception.Message)" }

            [void][System.Windows.Forms.MessageBox]::Show(
                $elevMsg,
                '명조 클라이언트 심볼릭 링크 도구',
                'OK',
                'Warning'
            )
        }

        exit
    }
}

# ---------------------------------------------------------------- 공용 함수

function Get-NormPath([string]$p) {
    if ([string]::IsNullOrWhiteSpace($p)) { return '' }
    $p = $p.Trim().Trim('"')
    try { $p = [IO.Path]::GetFullPath($p) } catch { return '' }
    $root = [IO.Path]::GetPathRoot($p)
    if ($p.Length -gt $root.Length) { $p = $p.TrimEnd('\', '/') }
    return $p
}

function Test-Nested([string]$a, [string]$b) {
    $x = $a.TrimEnd('\') + '\'
    $y = $b.TrimEnd('\') + '\'
    return ($x.StartsWith($y, [StringComparison]::OrdinalIgnoreCase) -or $y.StartsWith($x, [StringComparison]::OrdinalIgnoreCase))
}

function Test-IsAdmin {
    try {
        $id = [Security.Principal.WindowsIdentity]::GetCurrent()
        return (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch { return $false }
}

function Get-RunningConflicts([string[]]$dirs) {
    $bases = @()
    foreach ($d in $dirs) {
        $parent = Split-Path $d -Parent
        $root = [IO.Path]::GetPathRoot($parent)
        if ($parent -and ($parent.TrimEnd('\') -ne $root.TrimEnd('\'))) { $bases += $parent } else { $bases += $d }
    }
    $hit = @()
    foreach ($pr in (Get-Process -ErrorAction SilentlyContinue)) {
        $path = $null
        try { $path = $pr.Path } catch { }
        if (-not $path) { continue }
        foreach ($b in $bases) {
            if ($path.StartsWith($b.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) {
                $hit += ('{0} (PID {1})' -f $pr.ProcessName, $pr.Id); break
            }
        }
    }
    return $hit
}

# 런처 폴더 상태: launcher.exe / Wuthering Waves Game 폴더 / Wuthering Waves.exe
function Get-State([string]$p) {
    $n = Get-NormPath $p
    if (-not $n) { return $null }
    if ((Split-Path $n -Leaf) -eq $GameDirName) { $root = Split-Path $n -Parent; $game = $n }
    else { $root = $n; $game = Join-Path $n $GameDirName }
    $ge = Test-Path -LiteralPath $game -PathType Container
    $ne = $false
    if ($ge) { $ne = [bool](Get-ChildItem -LiteralPath $game -Force -ErrorAction SilentlyContinue | Select-Object -First 1) }
    [pscustomobject]@{
        Root       = $root
        Game       = $game
        Launcher   = (Test-Path -LiteralPath (Join-Path $root 'launcher.exe') -PathType Leaf)
        GameExists = $ge
        Exe        = ($ge -and (Test-Path -LiteralPath (Join-Path $game 'Wuthering Waves.exe') -PathType Leaf))
        NonEmpty   = $ne
        Partial    = ((Test-Path -LiteralPath (Join-Path $root 'launcher.exe') -PathType Leaf) -and -not ($ge -and (Test-Path -LiteralPath (Join-Path $game 'Wuthering Waves.exe') -PathType Leaf)) -and $ne)
        Seedable   = ((Test-Path -LiteralPath (Join-Path $root 'launcher.exe') -PathType Leaf) -and -not ($ge -and (Test-Path -LiteralPath (Join-Path $game 'Wuthering Waves.exe') -PathType Leaf)) -and -not $ne)
    }
}
function Get-Game([string]$p) { $st = Get-State $p; if ($st) { return $st.Game } else { return $null } }

# 링크 대상 폴더 목록 (Fixed = 항상 연결, 그 외 = 체크박스로 선택)
$Items = @(
    @{ Key = 'Paks';      Sub = 'Client\Content\Paks';       Label = 'Paks  (공통 리소스)';              Fixed = $true  },
    @{ Key = 'UHD';       Sub = 'Client\Content\UHD';        Label = 'UHD (최고 품질)';                   Quality = '최고 품질'; Fixed = $false },
    @{ Key = 'HD';        Sub = 'Client\Content\HD';         Label = 'HD (고품질)';                        Quality = '고품질'; Fixed = $false },
    @{ Key = 'SD';        Sub = 'Client\Content\SD';         Label = 'SD (표준 품질)';                      Quality = '표준 품질'; Fixed = $false },
    @{ Key = 'Resources'; Sub = 'Client\Saved\Resources';    Label = 'Resources  (버전별 리소스 · 영상)'; Fixed = $true  }
)

# 항목의 백업 폴더 (이름_backup, 이름_backup_날짜시간) 목록
function Get-ItemBackups([string]$game, $it) {
    $full = Join-Path $game $it.Sub
    $parent = Split-Path $full -Parent; $leaf = Split-Path $full -Leaf
    if (-not (Test-Path -LiteralPath $parent -PathType Container)) { return @() }
    $rx = '^' + [regex]::Escape($leaf) + '_backup(_\d{8}_\d{6})?$'
    return @(Get-ChildItem -LiteralPath $parent -Directory -Force -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match $rx -and -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) })
}

# 폴더 안에 파일이 하나도 없는지 (빈 하위 폴더만 있어도 빈 폴더로 본다)
function Test-DirEmpty([string]$p) {
    if (-not (Test-Path -LiteralPath $p -PathType Container)) { return $false }
    return (-not (Get-ChildItem -LiteralPath $p -Recurse -File -Force -ErrorAction SilentlyContinue | Select-Object -First 1))
}

# 대상 폴더를 원본 폴더와 비교 (파일 경로와 크기만 비교, 내용은 읽지 않음)
#  Status: same(전부 일치) / subset(대상 파일이 모두 원본에 있고 크기도 같음, 원본에 더 있음) / differs(원본에 없거나 크기가 다른 파일 있음)
$script:cmpCache = @{}
function Get-DirCompare([string]$srcDir, [string]$dstDir) {
    $key = ($srcDir + '|' + $dstDir).ToLowerInvariant()
    if ($script:cmpCache.ContainsKey($key)) { return $script:cmpCache[$key] }
    $r = @{ Status = 'unknown'; Diff = 0; SrcN = 0; DstN = 0 }
    try {
        $sm = @{}
        $sl = $srcDir.TrimEnd('\').Length + 1
        foreach ($f in (New-Object IO.DirectoryInfo $srcDir).EnumerateFiles('*', [IO.SearchOption]::AllDirectories)) { $sm[$f.FullName.Substring($sl).ToLowerInvariant()] = $f.Length }
        $dl = $dstDir.TrimEnd('\').Length + 1
        $diff = 0; $dn = 0
        foreach ($f in (New-Object IO.DirectoryInfo $dstDir).EnumerateFiles('*', [IO.SearchOption]::AllDirectories)) {
            $dn++
            $k = $f.FullName.Substring($dl).ToLowerInvariant()
            if (-not $sm.ContainsKey($k) -or $sm[$k] -ne $f.Length) { $diff++ }
        }
        $r.SrcN = $sm.Count; $r.DstN = $dn; $r.Diff = $diff
        if ($diff -gt 0) { $r.Status = 'differs' } elseif ($dn -eq $sm.Count) { $r.Status = 'same' } else { $r.Status = 'subset' }
    } catch { }
    $script:cmpCache[$key] = $r
    return $r
}

# 작업 계획: Kind = link / backup+link / replace-empty / relink / skip / error
function Build-Plan([string]$srcGame, [string]$dstGame, [string[]]$keys, $items = $Items) {
    $plan = @()
    foreach ($it in $items) {
        if ($keys -notcontains $it.Key) { continue }
        $src = Join-Path $srcGame $it.Sub; $dst = Join-Path $dstGame $it.Sub
        $li = Get-LinkInfo $dst
        $kind = 'error'
        switch ($li.Kind) {
            'none' { $kind = 'link' }
            'dir'  { if (Test-DirEmpty $dst) { $kind = 'replace-empty' } else { $kind = 'backup+link' } }
            'file' { $kind = 'error' }
            'link' { if ((Get-NormPath $li.Target) -ieq (Get-NormPath $src)) { $kind = 'skip' } else { $kind = 'relink' } }
        }
        $plan += [pscustomobject]@{ Key = $it.Key; Sub = $it.Sub; Src = $src; Dst = $dst; Kind = $kind }
    }
    return $plan
}


# ---------------------------------------------------------------- 설정 / 클라이언트 목록

$AppName    = 'WW-ClientLink'
# (버전 표시 없음: 완성 후 1.0으로 시작)
$MaxClients = 4
$ToolDir      = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }
$SettingsFile = Join-Path $ToolDir 'WW-ClientLink.json'

$script:clients  = @()
$script:checks   = @()
$script:settings = $null
$script:sizeCache = @{}

function Get-DefaultSettings {
    return @{
        Clients         = @()
        Keywords        = @('wuthering', 'wuwa', 'kuro', '명조')
        Depth           = 5      # 탐색 정확도: 3(빠름) / 5(보통) / 7(정확)
        ClientsExpanded = $false
        Checks          = @()    # 클라이언트 점검 목록 (링크 관리와 별개)
    }
}

function Read-Settings {
    $d = Get-DefaultSettings
    if (-not (Test-Path -LiteralPath $SettingsFile)) { return $d }
    try {
        $j = Get-Content -LiteralPath $SettingsFile -Raw -Encoding UTF8 | ConvertFrom-Json
        $cl = @(); $hasSrc = $false
        foreach ($c in @($j.Clients)) {
            if ($c -and $c.Path -and $c.Name -and ($cl.Count -lt $MaxClients)) {
                $role = 'link'
                if ($c.Role -eq 'src' -and -not $hasSrc) { $role = 'src'; $hasSrc = $true }
                $kd = ''; if ($c.Kind) { $kd = [string]$c.Kind }
                $cl += @{ Name = [string]$c.Name; Path = [string]$c.Path; Role = $role; Kind = $kd }
            }
        }
        $d.Clients = $cl
        $d.Checks = @(@($j.Checks) | Where-Object { $_ -and $_.Path -and $_.Name } | ForEach-Object { @{ Name = [string]$_.Name; Path = [string]$_.Path; Kind = [string]$_.Kind; Role = 'check'; Badge = 'none' } })
        $kw = @($j.Keywords | Where-Object { $_ })
        if ($kw.Count -gt 0) { $d.Keywords = $kw }
        $n = 0
        if ($null -ne $j.Depth -and [int]::TryParse([string]$j.Depth, [ref]$n) -and $n -ge 1 -and $n -le 8) { if ($n -le 3) { $d.Depth = 3 } elseif ($n -le 5) { $d.Depth = 5 } else { $d.Depth = 7 } }
        if ($null -ne $j.ClientsExpanded) { $d.ClientsExpanded = [bool]$j.ClientsExpanded }
    } catch { }
    return $d
}

function Save-AppSettings {
    $s = $script:settings
    if (-not $s) { return $false }
    $obj = [ordered]@{
        Clients         = @($script:clients | ForEach-Object { [ordered]@{ Name = $_.Name; Path = $_.Path; Role = $_.Role; Kind = [string]$_.Kind } })
        Keywords        = @($s.Keywords)
        Depth           = [int]$s.Depth
        ClientsExpanded = [bool]$s.ClientsExpanded
        Checks          = @($script:checks | ForEach-Object { [ordered]@{ Name = $_.Name; Path = $_.Path; Kind = [string]$_.Kind } })
    }
    try {
        $tmpf = $SettingsFile + '.tmp'
        ($obj | ConvertTo-Json -Depth 4) | Set-Content -LiteralPath $tmpf -Encoding UTF8
        Move-Item -LiteralPath $tmpf -Destination $SettingsFile -Force -ErrorAction Stop
        return $true
    }
    catch { return $false }
}

# 원본 클라이언트가 맨 앞에 오도록 정렬
function Sort-Clients($list) {
    $l = @($list)
    return @(@($l | Where-Object { $_.Role -eq 'src' }) + @($l | Where-Object { $_.Role -ne 'src' }))
}

# ---------------------------------------------------------------- 클라이언트 종류 (공식 / 구글 / 에픽 / 스팀)
#  1차: 런처 설정 <런처 폴더>\<런처 버전>\Assets\KRApp.conf (Base64 + 바이트마다 XOR 0x63 인 JSON)의 appId 로 판정.
#        런처 설치 때 함께 생기는 파일이라 게임을 받기 전(이식 대상)에도 있음. 키 값 등이 들어 있으므로 읽기만 하고 내용은 로그에 남기지 않음
#  2차: KRLauncher 는 앱 ID 별로 %AppData%\KRLauncher\C<앱ID>\log 에 로그를 남기며, 로그(글자마다 XOR 9)에 설치 경로가 찍혀 있음.
#        어느 앱 ID 의 로그에 이 설치 경로가 나오는지로 종류를 판정 (게임 폴더 JSON 의 appId 는 에픽·스팀이 같아 쓰지 않음)
$script:KRKinds = @(@{ Name = '공식'; Id = '50004' }, @{ Name = '구글'; Id = '50009' }, @{ Name = '에픽'; Id = '50003' }, @{ Name = '스팀'; Id = '50019' })
$script:krCache = @{}
$script:krSrc = @{}
# 런처 설정(KRApp.conf)의 원문. 없거나 읽을 수 없으면 $null (키가 들어 있으므로 화면이나 로그에 남기지 않는다)
function Read-KRAppConfText([string]$root) {
    try {
        $dirs = @(Get-ChildItem -LiteralPath $root -Directory -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^\d+(\.\d+){1,3}$' -and (Test-Path -LiteralPath (Join-Path $_.FullName 'Assets\KRApp.conf') -PathType Leaf) })
        if ($dirs.Count -eq 0) { return $null }
    } catch { return $null }
    # 버전이 높은 폴더부터 차례로 시도: 최신 폴더의 파일이 손상돼 있어도 다음 버전 폴더에서 읽음
    foreach ($d in @($dirs | Sort-Object { [version]$_.Name } -Descending)) {
        try {
            $raw = ([IO.File]::ReadAllText((Join-Path $d.FullName 'Assets\KRApp.conf'))).Trim()
            $pad = (4 - ($raw.Length % 4)) % 4; if ($pad) { $raw += ('=' * $pad) }
            $b = [Convert]::FromBase64String($raw)
            for ($k = 0; $k -lt $b.Length; $k++) { $b[$k] = [byte]($b[$k] -bxor 0x63) }
            $t = [Text.Encoding]::UTF8.GetString($b)
            if ($t -match '"appId"\s*:\s*"\d+"') { return $t }
        } catch { }
    }
    return $null
}
# 런처 설정의 앱 ID. 없거나 읽을 수 없으면 $null
function Get-KRAppConfId([string]$root) {
    $m = [regex]::Match([string](Read-KRAppConfText $root), '"appId"\s*:\s*"(\d+)"')
    if ($m.Success) { return $m.Groups[1].Value }
    return $null
}
# 런처 설정 기준 종류 이름. 없으면 ''
function Get-KRKindConf([string]$root) {
    $id = Get-KRAppConfId $root
    if ($id) { foreach ($k in $script:KRKinds) { if ($k.Id -eq $id) { return $k.Name } } }
    return ''
}
# 마지막 자동 판정의 근거 문구 (화면 안내용)
function Get-KRKindSrcText([string]$root) {
    $n = Get-NormPath $root
    if ($script:krSrc[$n] -eq 'conf') { return '런처 설정 기준' }
    return 'KRLauncher 기록 기준'
}
function Read-SharedBytes([string]$f) {
    $fs = New-Object IO.FileStream($f, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
    try { $b = New-Object byte[] $fs.Length; $n = 0; while ($n -lt $b.Length) { $r = $fs.Read($b, $n, $b.Length - $n); if ($r -le 0) { break }; $n += $r }; return $b } finally { $fs.Dispose() }
}
# 로그의 앞부분만 읽음 (런처 시작 줄에 설치 경로가 찍힘)
function Read-SharedHead([string]$f, [int]$head) {
    $fs = New-Object IO.FileStream($f, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
    try {
        $h = [int][Math]::Min([long]$head, [long]$fs.Length)
        $b = New-Object byte[] $h; $n = 0
        while ($n -lt $h) { $r = $fs.Read($b, $n, $h - $n); if ($r -le 0) { break }; $n += $r }
        return , $b
    } finally { $fs.Dispose() }
}
# (예전 방식) 큰 로그 전체를 읽지 않고 앞부분과 뒷부분만 읽음 (경로는 로그 시작이나 끝 쪽에 찍힘). 반환: byte[] 배열 목록
function Read-SharedParts([string]$f, [int]$head, [int]$tail) {
    $fs = New-Object IO.FileStream($f, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
    try {
        $out = @()
        $len = [long]$fs.Length
        $h = [int][Math]::Min([long]$head, $len)
        $b = New-Object byte[] $h; $n = 0
        while ($n -lt $h) { $r = $fs.Read($b, $n, $h - $n); if ($r -le 0) { break }; $n += $r }
        $out += , $b
        if ($len -gt $h) {
            $start = [Math]::Max([long]$h, $len - [long]$tail)
            $t = [int]($len - $start)
            [void]$fs.Seek($start, [IO.SeekOrigin]::Begin)
            $b2 = New-Object byte[] $t; $n = 0
            while ($n -lt $t) { $r = $fs.Read($b2, $n, $t - $n); if ($r -le 0) { break }; $n += $r }
            $out += , $b2
        }
        return $out
    } finally { $fs.Dispose() }
}
# 설치 폴더(런처 폴더)로 종류 이름을 판정. 못 찾으면 ''
function Get-KRKindAuto([string]$root) {
    $n = Get-NormPath $root
    if (-not $n) { return '' }
    if ($script:krCache.ContainsKey($n)) { return $script:krCache[$n] }
    $res = Get-KRKindConf $root
    if ($res) { $script:krCache[$n] = $res; $script:krSrc[$n] = 'conf'; return $res }
    $script:krSrc[$n] = 'log'
    try {
        $base = Join-Path ([Environment]::GetFolderPath('ApplicationData')) 'KRLauncher'
        $lat = [Text.Encoding]::GetEncoding(28591)
        $pb = [Text.Encoding]::UTF8.GetBytes($n.TrimEnd('\') + '\')
        $pat = New-Object byte[] $pb.Length
        for ($i = 0; $i -lt $pb.Length; $i++) { $pat[$i] = [byte]($pb[$i] -bxor 9) }
        $patS = $lat.GetString($pat)
        $best = 0; $bestName = ''; $tie = $false
        $texts = @{}
        foreach ($k in $script:KRKinds) {
            $dir = Join-Path $base ('C' + $k.Id + '\log')
            if (-not (Test-Path -LiteralPath $dir -PathType Container)) { continue }
            $texts[$k.Name] = @()
            # 시작 줄이 있는 기본 로그(_숫자가 없는 파일)만, 최신 30개의 앞부분(256KB)
            $files = @(Get-ChildItem -LiteralPath $dir -Filter 'App_*.log' -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -notmatch '_\d{3}\.log$' } | Sort-Object LastWriteTime -Descending | Select-Object -First 30)
            foreach ($f in $files) {
                try { $texts[$k.Name] += $lat.GetString((Read-SharedHead $f.FullName 262144)) } catch { }
            }
        }
        # 1차: 대소문자 구분 검색(빠름), 못 찾으면 2차: 대소문자 무시
        foreach ($mode in @([StringComparison]::Ordinal, [StringComparison]::OrdinalIgnoreCase)) {
            $best = 0; $bestName = ''; $tie = $false
            foreach ($k in $script:KRKinds) {
                if (-not $texts.ContainsKey($k.Name)) { continue }
                $cnt = 0
                foreach ($txt in $texts[$k.Name]) {
                    $pos = 0
                    while ($cnt -lt 200) { $pos = $txt.IndexOf($patS, $pos, $mode); if ($pos -lt 0) { break }; $cnt++; $pos += $patS.Length }
                }
                if ($cnt -gt $best) { $best = $cnt; $bestName = $k.Name; $tie = $false } elseif ($cnt -gt 0 -and $cnt -eq $best) { $tie = $true }
            }
            if ($best -gt 0) { break }
        }
        if ($best -gt 0 -and -not $tie) { $res = $bestName }
    } catch { }
    $script:krCache[$n] = $res
    return $res
}
# 등록된 종류(있으면) → 자동 판정 순. 못 찾으면 ''
function Get-ClientKind([string]$root) {
    $n = Get-NormPath $root
    foreach ($c in $script:clients) { if ((Get-NormPath $c.Path) -ieq $n -and $c.Kind) { return [string]$c.Kind } }
    return (Get-KRKindAuto $root)
}
# 종류 선택 라디오 줄 (공식·구글·에픽·스팀·미지정). 반환: 라디오 배열
function New-KindRadios($parent, [int]$x, [int]$y, [string]$sel) {
    $out = @(); $names = @('공식', '구글', '에픽', '스팀', '미지정')
    for ($i = 0; $i -lt 5; $i++) {
        $rb = New-Object Windows.Forms.RadioButton; $rb.Text = $names[$i]
        [void](Add-DlgControl $parent $rb ($x + $i * 66) $y 64 26)
        $out += $rb
    }
    $hit = $false
    foreach ($rb in $out) { if ($rb.Text -eq $sel) { $rb.Checked = $true; $hit = $true } }
    if (-not $hit) { $out[4].Checked = $true }
    return $out
}
function Get-KindFromRadios($rbs) {
    foreach ($rb in $rbs) { if ($rb.Checked -and $rb.Text -ne '미지정') { return [string]$rb.Text } }
    return ''
}

# 기본 이름: 클라이언트 1, 2, ... (사용 중이 아닌 가장 작은 번호)
function Get-DefaultName([string[]]$taken) {
    for ($n = 1; $n -le 99; $n++) {
        $nm = '클라이언트 ' + $n
        if (-not ($taken | Where-Object { $_ -ieq $nm })) { return $nm }
    }
    return '클라이언트'
}

# ---------------------------------------------------------------- 링크 상태

# 경로 상태: none / dir / link / file (link 이면 Target, TargetExists)
function Get-LinkInfo([string]$path) {
    $attr = $null
    try { $attr = [IO.File]::GetAttributes($path) } catch { return @{ Kind = 'none' } }
    if ($attr -band [IO.FileAttributes]::ReparsePoint) {
        $tg = ''
        try { $tg = [string](@((Get-Item -LiteralPath $path -Force -ErrorAction Stop).Target) -join '') } catch { }
        if (-not $tg) {
            try {
                $parent = Split-Path $path -Parent; $leaf = Split-Path $path -Leaf
                $it = Get-ChildItem -LiteralPath $parent -Force -ErrorAction Stop | Where-Object { $_.Name -ieq $leaf } | Select-Object -First 1
                if ($it) { $tg = [string](@($it.Target) -join '') }
            } catch { }
        }
        $exists = $false
        try { if ($tg) { $exists = Test-Path -LiteralPath $tg -PathType Container } else { $exists = Test-Path -LiteralPath $path -PathType Container } } catch { }
        return @{ Kind = 'link'; Target = $tg; TargetExists = $exists }
    }
    if ($attr -band [IO.FileAttributes]::Directory) { return @{ Kind = 'dir' } }
    return @{ Kind = 'file' }
}

# 링크 대상 경로에서 그 클라이언트의 Game 폴더 경로를 추정 (모르면 $null)
function Get-GameFromTarget([string]$target, $it) {
    $t = Get-NormPath $target
    if (-not $t) { return $null }
    $suffix = '\' + $it.Sub
    if ($t.EndsWith($suffix, [StringComparison]::OrdinalIgnoreCase)) { return $t.Substring(0, $t.Length - $suffix.Length) }
    return $null
}


# ---------------------------------------------------------------- 버전 (Game\launcherDownloadConfig.json)
#  {"appId":"50004","version":"3.7.0","bundles":{"UHD":{"version":"3.7.2",...}}}
#  version = 기본(런처) 버전, bundles.*.version = 콘텐츠 버전. 비교에는 콘텐츠 버전(없으면 기본 버전)을 씁니다.

function Get-ClientVersion([string]$game) {
    if (-not $game) { return $null }
    $f = Join-Path $game 'launcherDownloadConfig.json'
    if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { return $null }
    try {
        $j = Get-Content -LiteralPath $f -Raw -Encoding UTF8 | ConvertFrom-Json
        $base = [string]$j.version
        $best = $null
        if ($j.bundles) {
            foreach ($b in $j.bundles.PSObject.Properties) {
                $v = [string]$b.Value.version
                if ($v -match '^\d+\.\d+(\.\d+)?$') {
                    if (-not $best -or ([version]$v) -gt ([version]$best)) { $best = $v }
                }
            }
        }
        if (-not $best -and $base -match '^\d+\.\d+(\.\d+)?$') { $best = $base }
        if (-not $best) { return $null }
        $m = [regex]::Match($best, '^(\d+)\.(\d+)(?:\.(\d+))?')
        $patch = 0; if ($m.Groups[3].Success) { $patch = [int]$m.Groups[3].Value }
        return @{ Base = $base; Content = $best; Major = [int]$m.Groups[1].Value; Minor = [int]$m.Groups[2].Value; Patch = $patch }
    } catch { return $null }
}

# 설치된 팩의 실제 버전: launcherDownload\common 아래 버전 이름 폴더(예: 3.8.0) 중 OriginResource.json 이 들어 있는 가장 높은 것. 없으면 $null
# OriginResource.json 은 그 버전이 설치(업데이트)될 때 남는 기록 파일이다. 사전 다운로드만 받은 폴더에는 패치(.krpdiff)만 있고 이 파일이 없으며,
# 동기화가 사전 다운로드를 옮겨 가도 이 파일은 제자리에 남는다(Move-PreDownload 의 $SyncKeepNames).
# 설정 파일(launcherDownloadConfig.json)은 동기화로 고칠 수 있어 실제 설치 상태와 어긋날 수 있다. 링크를 해제하고 백업을 복원한 클라이언트는
# 설정만 최신이고 이 파일이 있는 가장 높은 폴더는 옛 버전으로 남는다.
function Get-PackVersion([string]$game) {
    if (-not $game) { return $null }
    $dir = Join-Path (Join-Path $game 'launcherDownload') 'common'
    $best = $null
    try {
        foreach ($d in @(Get-ChildItem -LiteralPath $dir -Directory -Force -ErrorAction Stop)) {
            if ($d.Name -notmatch '^\d+\.\d+(\.\d+)?$') { continue }
            if ($best -and ([version]$d.Name) -le ([version]$best)) { continue }
            if (Test-Path -LiteralPath (Join-Path $d.FullName 'OriginResource.json') -PathType Leaf) { $best = $d.Name }
        }
    } catch { return $null }
    if (-not $best) { return $null }
    $m = [regex]::Match($best, '^(\d+)\.(\d+)(?:\.(\d+))?')
    $patch = 0; if ($m.Groups[3].Success) { $patch = [int]$m.Groups[3].Value }
    return @{ Base = ''; Content = $best; Major = [int]$m.Groups[1].Value; Minor = [int]$m.Groups[2].Value; Patch = $patch }
}

# 버전을 읽지 못한 원인 (짧은 문구). 버전을 읽을 수 있으면 빈 문자열
function Get-VersionWhy([string]$game) {
    if (Get-ClientVersion $game) { return '' }
    if (-not $game) { return '게임 폴더 없음' }
    $f = Join-Path $game 'launcherDownloadConfig.json'
    if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { return '설정 파일 없음' }
    try { $null = Get-Content -LiteralPath $f -Raw -Encoding UTF8 | ConvertFrom-Json } catch { return '설정 파일 손상' }
    return '설정 파일에 버전 없음'
}

# 원본 버전($sv)과 대상 버전($dv) 비교 (순수 함수)
#   Level: ok(완전 일치) / patch(3.7 단위는 같고 끝자리만 다름: 허용) / minor(3.7 단위가 다름: 링크 불가) / unknown(확인 불가)
function Compare-ClientVersion($sv, $dv) {
    if (-not $sv -or -not $dv) { return @{ Level = 'unknown'; Line = '–  버전 확인 불가'; Block = '' } }
    if ($sv.Major -ne $dv.Major -or $sv.Minor -ne $dv.Minor) {
        $lower = '대상'
        if (([version]$sv.Content) -lt ([version]$dv.Content)) { $lower = '원본' }
        $blk = ("버전이 달라 링크할 수 없습니다.`r`n원본 {0} / 대상 {1}  ({2}.{3} 단위가 일치해야 함)`r`n`r`n{4} 쪽 버전이 더 낮습니다. 해당 런처를 실행하여 최신 버전으로 업데이트한 뒤 다시 진행하세요.`r`n(링크가 이미 걸린 상태라면 링크 쪽 런처로는 업데이트하지 마세요. 원본을 먼저 업데이트한 뒤 [링크 관리]의 [업데이트 후 동기화]를 사용하세요.)" -f $sv.Content, $dv.Content, $sv.Major, $sv.Minor, $lower)
        return @{ Level = 'minor'; Line = ('✖  버전 불일치 (원본 {0} · 대상 {1})' -f $sv.Content, $dv.Content); Block = $blk }
    }
    if ($sv.Patch -ne $dv.Patch) {
        return @{ Level = 'patch'; Line = ('△  패치 차이 (원본 {0} · 대상 {1})' -f $sv.Content, $dv.Content); Block = '' }
    }
    return @{ Level = 'ok'; Line = ('✔  버전 일치 ({0})' -f $sv.Content); Block = '' }
}

# 링크 클라이언트의 동기화 상태: ok = 원본과 .1 단위(앞 두 자리)까지 같음 / need = 다름 / unknown = 확인 불가
#  끝자리(3.8.0 ↔ 3.8.1)만 다른 마이너 업데이트는 클라이언트가 실행 시 스스로 올리므로 일치로 봅니다.
function Get-SyncState($sv, $dv) {
    if (-not $sv -or -not $dv) { return 'unknown' }
    if ($sv.Major -ne $dv.Major -or $sv.Minor -ne $dv.Minor) { return 'need' }
    return 'ok'
}
# [업데이트 후 동기화] 버튼 활성 조건 (준비만 해 둠, 아직 버튼에 적용하지 않음): 동기화가 필요한 클라이언트가 하나라도 있는가
function Test-UpdateNeeded {
    foreach ($k in @($script:csync.Keys)) { if ($script:csync[$k] -eq 'update') { return $true } }
    return $false
}
function Test-SyncNeeded {
    foreach ($k in @($script:csync.Keys)) { if ($script:csync[$k] -eq 'need') { return $true } }
    return $false
}

# 링크 가능 여부 판정: 버전(Major.Minor)만 비교합니다. (런처의 LocalGameResources.json 은 링크 클라이언트에서 갱신되지 않아 판정에 쓰지 않음)
#  Level: ok / patch(주의) / minor(링크 불가) / unknown.  Tag = 목록 표시용 짧은 문구
function Get-LinkCompat([string]$srcGame, [string]$dstGame, $keys) {
    $sv = Get-ClientVersion $srcGame; $dv = Get-ClientVersion $dstGame
    $vc = Compare-ClientVersion $sv $dv
    $tag = '미확인'
    if ($vc.Level -eq 'ok') { $tag = '버전 일치' } elseif ($vc.Level -eq 'patch') { $tag = '패치 차이' } elseif ($vc.Level -eq 'minor') { $tag = '버전 불일치' }
    return @{ Level = $vc.Level; Line = $vc.Line; Block = $vc.Block; Tag = $tag; Short = '버전 불일치' }
}

# 링크 탐색 판정용: 원본 기준으로 대상의 링크 현황.
# 필수 폴더(Paks, Resources)는 모두, 품질 리소스(UHD/HD/SD)는 원본에 있는 것 중 하나 이상 링크돼 있으면 구성된 것으로 본다.
function Get-LinkProgress([string]$srcGame, [string]$dstGame) {
    $res = @{ Any = $false; Done = $false; Missing = @(); Quality = @(); NeedQuality = $false }
    $qualSrc = 0
    foreach ($key in 'Paks', 'Resources', 'UHD', 'HD', 'SD') {
        $it = $null
        foreach ($x in $Items) { if ($x.Key -eq $key) { $it = $x } }
        if (-not $it) { continue }
        $sp = Join-Path $srcGame $it.Sub
        if ((Get-LinkInfo $sp).Kind -ne 'dir') { continue }
        $isQ = (@('UHD', 'HD', 'SD') -contains $key)
        if ($isQ) { $qualSrc++ }
        $di = Get-LinkInfo (Join-Path $dstGame $it.Sub)
        $ok = [bool]($di.Kind -eq 'link' -and $di.TargetExists -and ((Get-NormPath $di.Target) -ieq (Get-NormPath $sp)))
        if ($ok) { $res.Any = $true; if ($isQ) { $res.Quality += $key } }
        elseif (-not $isQ) { $res.Missing += $key }
    }
    $res.NeedQuality = [bool]($qualSrc -gt 0 -and $res.Quality.Count -eq 0)
    $res.Done = [bool]($res.Any -and $res.Missing.Count -eq 0 -and -not $res.NeedQuality)
    return $res
}

# 확인창에 덧붙일 안내 (문제 없으면 빈 문자열)
function Get-VersionNote($srcGame, $dstGame, [string]$name = '', $keys = $null, [bool]$allowLower = $false) {
    if (-not $keys) { $keys = @('Paks', 'UHD') }
    $cv = Get-LinkCompat $srcGame $dstGame $keys
    $pre = ''; if ($name) { $pre = '[' + $name + '] ' }
    if ($cv.Level -eq 'patch') { return ($pre + $cv.Line + "`r`n    끝자리만 다른 경우는 허용하지만, 이후 업데이트는 원본 -> 링크 순서로 하세요.`r`n") }
    if ($cv.Level -eq 'unknown') { return ($pre + $cv.Line + "`r`n") }
    if ($allowLower -and $cv.Level -eq 'minor') {
        $sv1 = Get-ClientVersion $srcGame; $dv1 = Get-ClientVersion $dstGame
        if ($sv1 -and $dv1 -and (([version]$dv1.Content) -lt ([version]$sv1.Content))) {
            return ($pre + ('△  원본보다 낮은 버전 (원본 {0} · 대상 {1})' -f $sv1.Content, $dv1.Content) + "`r`n링크 후 '동기화 필요' 상태가 됩니다. 런처를 실행하기 전에 [업데이트 후 동기화]를 먼저 진행하세요.`r`n")
        }
    }
    return ''
}

# 링크 현황의 칸 상태 (원본 열 제외)
#   $si = 원본 폴더의 Get-LinkInfo 결과 ($null = 원본 없음), $ci = 이 클라이언트 폴더의 Get-LinkInfo 결과
#   Act: ''(선택 불가) / conn(연결만) / disc(해제만) / both(둘 다)
function Get-CellKind($si, $ci, [string]$srcPath, [bool]$exeOk) {
    $srcReal = [bool]($si -and $si.Kind -eq 'dir')
    if (-not $exeOk) { return @{ Kind = 'noexe'; Act = '' } }
    switch ($ci.Kind) {
        'file' { return @{ Kind = 'bad'; Act = '' } }
        'link' {
            $act = 'disc'; if ($srcReal) { $act = 'both' }
            if (-not $ci.TargetExists) { return @{ Kind = 'broken'; Act = $act } }
            if ($srcReal -and ((Get-NormPath $ci.Target) -ieq (Get-NormPath $srcPath))) { return @{ Kind = 'ok'; Act = 'disc' } }
            return @{ Kind = 'other'; Act = $act }
        }
        'dir' {
            if ($srcReal) { return @{ Kind = 'real'; Act = 'conn' } }
            return @{ Kind = 'real0'; Act = '' }
        }
        default {
            if ($srcReal) { return @{ Kind = 'none'; Act = 'conn' } }
            return @{ Kind = 'na'; Act = '' }
        }
    }
}

# 원본 열의 칸 상태
function Get-SrcCellKind($ci, [bool]$exeOk) {
    if (-not $exeOk) { return 'noexe' }
    switch ($ci.Kind) { 'dir' { return 'src' } 'link' { return 'srclink' } default { return 'srcna' } }
}

function Format-Size([double]$b) {
    if ($b -ge 1GB) { return ('{0:N1} GB' -f ($b / 1GB)) }
    if ($b -ge 1MB) { return ('{0:N0} MB' -f ($b / 1MB)) }
    return ('{0:N0} KB' -f ($b / 1KB))
}

# 폴더 용량/파일 수 (링크 아닌 실제 폴더 전용, 결과는 캐시)
function Get-DirStat([string]$path) {
    $key = $path.ToLowerInvariant()
    if ($script:sizeCache.ContainsKey($key)) { return $script:sizeCache[$key] }
    $bytes = [long]0; $n = 0
    try {
        foreach ($f in [IO.Directory]::EnumerateFiles($path, '*', [IO.SearchOption]::AllDirectories)) {
            try { $bytes += (New-Object IO.FileInfo $f).Length; $n++ } catch { }
        }
    } catch { }
    $r = @{ Bytes = $bytes; Count = $n }
    $script:sizeCache[$key] = $r
    return $r
}

# ---------------------------------------------------------------- 업데이트 후 동기화 (JSON 버전 값 맞추기)
#  원본 클라이언트를 런처로 먼저 업데이트한 뒤, 링크 쪽은 업데이트·사전 다운로드를 돌리지 않습니다.
#  (링크 쪽 런처가 업데이트를 돌리면 링크된 원본 파일을 패치 재료로 옮겨 원본이 망가집니다.)
#  대신 링크 쪽 런처 JSON의 버전 값만 원본 기준으로 맞추고 [게임 복구]를 돌려, 링크되지 않은 부분만 각자 받게 합니다.
#  appId 등 클라이언트마다 다른 값은 건드리지 않으므로 파일을 통째로 덮어쓰지 않고 해당 필드만 바꿉니다.

$SyncMinPre = [long](1GB)        # launcherDownload 전체가 이 크기 이상이면 사전 다운로드(업데이트 패치)가 있다고 판단
$SyncMinDir = [long](100MB)      # 옮길 대상으로 삼는 버전 폴더의 최소 크기 (전체는 1 GB 이상인데 폴더별로는 흩어진 경우도 잡기 위해 더 작게)

function Read-JsonText([string]$f) {
    $bytes = [IO.File]::ReadAllBytes($f)
    $bom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
    $start = 0; if ($bom) { $start = 3 }
    $enc = New-Object Text.UTF8Encoding($false)
    return @{ Text = $enc.GetString($bytes, $start, ($bytes.Length - $start)); Bom = $bom }
}
# 임시 파일에 쓰고 JSON으로 읽히는지 확인한 뒤 교체 (쓰기 도중 실패해도 원본이 반쯤 쓰인 상태로 남지 않게)
function Write-JsonText([string]$f, [string]$text, [bool]$bom) {
    $tmp = $f + '.tmp_sync'
    try {
        [IO.File]::WriteAllText($tmp, $text, (New-Object Text.UTF8Encoding($bom)))
        [void]((Read-JsonText $tmp).Text | ConvertFrom-Json)
        $done = $false
        if (Test-Path -LiteralPath $f -PathType Leaf) {
            try { [IO.File]::Replace($tmp, $f, [NullString]::Value); $done = $true } catch { }
        }
        if (-not $done) { Move-Item -LiteralPath $tmp -Destination $f -Force -ErrorAction Stop }
    } catch {
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
        throw
    }
}

# 원본의 새 버전 값: Bundles = 번들 이름 → 버전, Packs = 팩 이름(common/uhd) → 버전
function Get-SyncSource([string]$srcGame) {
    $r = @{ Bundles = @{}; Packs = @{} }
    $f = Join-Path $srcGame 'launcherDownloadConfig.json'
    if (Test-Path -LiteralPath $f -PathType Leaf) {
        try {
            $j = (Read-JsonText $f).Text | ConvertFrom-Json
            if ($j.bundles) {
                foreach ($b in $j.bundles.PSObject.Properties) {
                    $v = [string]$b.Value.version
                    if ($v -match '^\d+\.\d+(\.\d+)?$') { $r.Bundles[$b.Name] = $v }
                }
            }
        } catch { }
    }
    foreach ($pk in 'common', 'uhd', 'hd', 'sd') {
        $pf = Join-Path $srcGame ('launcherDownloadConfig\' + $pk + '.json')
        if (Test-Path -LiteralPath $pf -PathType Leaf) {
            try {
                $v = [string]((Read-JsonText $pf).Text | ConvertFrom-Json).version
                if ($v -match '^\d+\.\d+(\.\d+)?$') { $r.Packs[$pk] = $v }
            } catch { }
        }
    }
    return $r
}

# 링크 대상 한 곳의 JSON 수정 목록. 반환: @{ Rel; Changes(문구 배열); NewText; Bom } 배열 (바꿀 것이 있는 파일만)
function Get-SyncEdits([string]$dstGame, $sv) {
    $edits = @()
    # 1) launcherDownloadConfig.json : bundles.<이름>.version
    $f1 = Join-Path $dstGame 'launcherDownloadConfig.json'
    if ((Test-Path -LiteralPath $f1 -PathType Leaf) -and $sv.Bundles.Count -gt 0) {
        $t = Read-JsonText $f1; $txt = $t.Text; $ch = @()
        foreach ($name in @($sv.Bundles.Keys)) {
            $rx = '("' + [regex]::Escape($name) + '"\s*:\s*\{[^{}]*?"version"\s*:\s*")([^"]*)(")'
            $m = [regex]::Match($txt, $rx)
            if ($m.Success -and $m.Groups[2].Value -ne $sv.Bundles[$name]) {
                $g = $m.Groups[2]
                $ch += ('bundles.{0}.version  {1} → {2}' -f $name, $g.Value, $sv.Bundles[$name])
                $txt = $txt.Substring(0, $g.Index) + $sv.Bundles[$name] + $txt.Substring($g.Index + $g.Length)
            }
        }
        if ($ch.Count -gt 0) { $edits += @{ Rel = 'launcherDownloadConfig.json'; Changes = $ch; NewText = $txt; Bom = $t.Bom } }
    }
    # 2) launcherDownloadConfig\common.json, uhd.json : version
    foreach ($pk in 'common', 'uhd', 'hd', 'sd') {
        $rel = 'launcherDownloadConfig\' + $pk + '.json'
        $pf = Join-Path $dstGame $rel
        if ($sv.Packs.ContainsKey($pk) -and (Test-Path -LiteralPath $pf -PathType Leaf)) {
            $t = Read-JsonText $pf
            $m = [regex]::Match($t.Text, '("version"\s*:\s*")([^"]*)(")')
            if ($m.Success -and $m.Groups[2].Value -ne $sv.Packs[$pk]) {
                $g = $m.Groups[2]
                $txt = $t.Text.Substring(0, $g.Index) + $sv.Packs[$pk] + $t.Text.Substring($g.Index + $g.Length)
                $edits += @{ Rel = $rel; Changes = @(('version  {0} → {1}' -f $g.Value, $sv.Packs[$pk])); NewText = $txt; Bom = $t.Bom }
            }
        }
    }
    # 3) launcherDownload\launcherDownloadConfig.json : isPreDownload / isPreDownloadComplete 를 false 로 (이미 false 여도 무해)
    $rel = 'launcherDownload\launcherDownloadConfig.json'
    $f3 = Join-Path $dstGame $rel
    if (Test-Path -LiteralPath $f3 -PathType Leaf) {
        $t = Read-JsonText $f3
        $rx = '("(?:isPreDownload|isPreDownloadComplete)"\s*:\s*)true'
        $n = [regex]::Matches($t.Text, $rx).Count
        if ($n -gt 0) {
            $txt = [regex]::Replace($t.Text, $rx, '${1}false')
            $edits += @{ Rel = $rel; Changes = @(('isPreDownload / isPreDownloadComplete  true → false  ({0}곳)' -f $n)); NewText = $txt; Bom = $t.Bom }
        }
    }
    return $edits
}

# 수정 결과 검증: edits(아직 쓰지 않은 수정본 포함)를 적용했다고 가정하고 JSON을 읽어 원본 버전과 맞는지 확인.
#  반환: 문제 설명 문자열 배열 (비어 있으면 정상). 정규식이 구조를 못 잡아 조용히 건너뛴 경우도 여기서 드러납니다.
function Test-SyncEdits([string]$dstGame, $sv, $edits = @()) {
    $probs = @()
    $txtOf = {
        param($rel)
        foreach ($e in $edits) { if ($e.Rel -eq $rel) { return $e.NewText } }
        $f = Join-Path $dstGame $rel
        if (Test-Path -LiteralPath $f -PathType Leaf) { return (Read-JsonText $f).Text }
        return $null
    }
    $t1 = & $txtOf 'launcherDownloadConfig.json'
    if ($t1 -and $sv.Bundles.Count -gt 0) {
        try {
            $j = $t1 | ConvertFrom-Json
            foreach ($name in @($sv.Bundles.Keys)) {
                $pr = $null; if ($j.bundles) { $pr = $j.bundles.PSObject.Properties[$name] }
                if ($pr -and ([string]$pr.Value.version) -ne $sv.Bundles[$name]) {
                    $probs += ('launcherDownloadConfig.json 의 bundles.{0}.version 을 {1} 로 맞추지 못했습니다 (현재 {2}).' -f $name, $sv.Bundles[$name], $pr.Value.version)
                }
            }
        } catch { $probs += 'launcherDownloadConfig.json 을 JSON으로 읽을 수 없습니다.' }
    }
    foreach ($pk in 'common', 'uhd', 'hd', 'sd') {
        $rel = 'launcherDownloadConfig\' + $pk + '.json'
        $t2 = & $txtOf $rel
        if ($t2 -and $sv.Packs.ContainsKey($pk)) {
            try {
                $v = [string]($t2 | ConvertFrom-Json).version
                if ($v -ne $sv.Packs[$pk]) { $probs += ('{0} 의 version 을 {1} 로 맞추지 못했습니다 (현재 {2}).' -f $rel, $sv.Packs[$pk], $v) }
            } catch { $probs += ($rel + ' 을 JSON으로 읽을 수 없습니다.') }
        }
    }
    $t3 = & $txtOf 'launcherDownload\launcherDownloadConfig.json'
    if ($t3) {
        try { [void]($t3 | ConvertFrom-Json) } catch { $probs += 'launcherDownload\launcherDownloadConfig.json 을 JSON으로 읽을 수 없습니다.' }
        if ([regex]::IsMatch($t3, '"isPreDownload(?:Complete)?"\s*:\s*true')) { $probs += 'launcherDownload\launcherDownloadConfig.json 의 사전 다운로드 플래그가 아직 true 입니다.' }
    }
    return $probs
}

function Get-FreshBytes([string]$path) {
    $b = [long]0
    try {
        foreach ($f in [IO.Directory]::EnumerateFiles($path, '*', [IO.SearchOption]::AllDirectories)) {
            try { $b += (New-Object IO.FileInfo $f).Length } catch { }
        }
    } catch { }
    return $b
}

# 사전 다운로드(업데이트 패치) 감지: launcherDownload 전체 크기가 기준($SyncMinPre) 이상이면 있음.
#  메타 파일은 KB~수 MB, 사전 다운로드는 GB 단위라 크기만으로 구분합니다. JSON의 isPreDownload 값은 참고 정보로만 씁니다.
function Get-PreDownloadInfo([string]$game) {
    $r = @{ Bytes = [long]0; Dirs = @(); Flag = $false; Detected = $false; Unresolved = $false }
    $root = Join-Path $game 'launcherDownload'
    if (-not (Test-Path -LiteralPath $root -PathType Container)) { return $r }
    $r.Bytes = Get-FreshBytes $root
    $r.Detected = ($r.Bytes -ge $SyncMinPre)
    if ($r.Detected) {
        # 옮길 대상: launcherDownload\<common|uhd>\<버전> 및 launcherDownload\<버전> 중 SyncMinDir 이상인 폴더
        $cands = @()
        foreach ($pk in 'common', 'uhd') {
            $pd = Join-Path $root $pk
            if (Test-Path -LiteralPath $pd -PathType Container) {
                foreach ($d in @(Get-ChildItem -LiteralPath $pd -Directory -Force -ErrorAction SilentlyContinue)) { $cands += [pscustomobject]@{ Pack = $pk; Dir = $d } }
            }
        }
        foreach ($d in @(Get-ChildItem -LiteralPath $root -Directory -Force -ErrorAction SilentlyContinue)) {
            if ($d.Name -in 'common', 'uhd') { continue }
            $cands += [pscustomobject]@{ Pack = 'root'; Dir = $d }
        }
        foreach ($c in $cands) {
            $b = Get-FreshBytes $c.Dir.FullName
            if ($b -ge $SyncMinDir) { $r.Dirs += [pscustomobject]@{ Pack = $c.Pack; Name = $c.Dir.Name; Path = $c.Dir.FullName; Bytes = $b } }
        }
        $r.Unresolved = ($r.Dirs.Count -eq 0)
    }
    $ff = Join-Path $root 'launcherDownloadConfig.json'
    if (Test-Path -LiteralPath $ff -PathType Leaf) {
        try { $r.Flag = [regex]::IsMatch((Read-JsonText $ff).Text, '"isPreDownload(?:Complete)?"\s*:\s*true') } catch { }
    }
    return $r
}

# 사전 다운로드 패치 파일을 삭제하지 않고 <백업 폴더>\predownload\<팩>\<이름>\ 로 옮김 (같은 드라이브라 즉시)
#  OriginResource.json 은 정상 설치에도 있는 메타 파일이므로 원래 자리에 남기고, 나머지 파일만 폴더 구조를 유지하며 옮깁니다.
$SyncKeepNames = @('OriginResource.json')
function Move-PreDownload([string]$bkRoot, $dirs) {
    $moved = @()
    $done = @()      # 이미 옮긴 파일 (원래 경로, 옮긴 경로) - 중간에 실패하면 되돌리기 위해 기록
    try {
        foreach ($d in $dirs) {
            $dp = Join-Path (Join-Path $bkRoot 'predownload') $d.Pack
            New-Item -ItemType Directory -Force -Path $dp | Out-Null
            $dest = Join-Path $dp $d.Name
            if (Test-Path -LiteralPath $dest) { $dest = $dest + '_' + (Get-Date -Format 'yyyyMMdd_HHmmss') }
            New-Item -ItemType Directory -Force -Path $dest | Out-Null
            $base = $d.Path.TrimEnd('\')
            foreach ($f in @([IO.Directory]::EnumerateFiles($d.Path, '*', [IO.SearchOption]::AllDirectories))) {
                if ($SyncKeepNames -contains [IO.Path]::GetFileName($f)) { continue }
                $rel = $f.Substring($base.Length).TrimStart('\')
                $to = Join-Path $dest $rel
                New-Item -ItemType Directory -Force -Path (Split-Path $to -Parent) | Out-Null
                Move-Item -LiteralPath $f -Destination $to -ErrorAction Stop
                $done += [pscustomobject]@{ From = $f; To = $to }
            }
            # 비게 된 하위 폴더 정리 (파일이 남은 폴더는 그대로 둠)
            foreach ($sd in @(Get-ChildItem -LiteralPath $d.Path -Directory -Recurse -Force -ErrorAction SilentlyContinue | Sort-Object { $_.FullName.Length } -Descending)) {
                if (@(Get-ChildItem -LiteralPath $sd.FullName -Force -ErrorAction SilentlyContinue).Count -eq 0) { Remove-Item -LiteralPath $sd.FullName -Force -ErrorAction SilentlyContinue }
            }
            $moved += $dest
        }
    } catch {
        $err = $_
        # 이미 옮긴 파일을 원래 자리로 되돌려 중간 상태를 남기지 않음 (되돌리지 못한 파일은 백업 폴더에 그대로 있음)
        for ($i = $done.Count - 1; $i -ge 0; $i--) {
            try {
                New-Item -ItemType Directory -Force -Path (Split-Path $done[$i].From -Parent) | Out-Null
                Move-Item -LiteralPath $done[$i].To -Destination $done[$i].From -ErrorAction Stop
            } catch { }
        }
        throw $err
    }
    return $moved
}

# 이 클라이언트의 Paks / Resources 가 원본으로 링크되어 있는가
function Test-LinkedToSource([string]$srcGame, [string]$dstGame) {
    foreach ($key in 'Paks', 'Resources') {
        $it = $null
        foreach ($x in $Items) { if ($x.Key -eq $key) { $it = $x } }
        $li = Get-LinkInfo (Join-Path $dstGame $it.Sub)
        if ($li.Kind -ne 'link') { return $false }
        if ((Get-NormPath $li.Target) -ine (Get-NormPath (Join-Path $srcGame $it.Sub))) { return $false }
    }
    return $true
}

$SyncGuide = "참고 : 용량을 더욱 줄이려면 인게임 설정에서 [리소스 정리] 를 한번 돌려주세요. 지난 리소스가 수십 GB 단위로 쌓여 있을 수 있습니다. 링크가 완료된 클라이언트 간에는 한 곳에서만 정리하여도 모두 반영됩니다. 단, '로그인 시 자동 제거 허용' 옵션은 끄는 것을 권장합니다."

# ---------------------------------------------------------------- 링크 해제 (복원 / 복사 / 비워두기)

function Get-FreeSpace([string]$path) {
    try {
        $root = [IO.Path]::GetPathRoot([IO.Path]::GetFullPath($path))
        if (-not $root) { return [long]-1 }
        return ([long](New-Object IO.DriveInfo($root)).AvailableFreeSpace)
    } catch { return [long]-1 }
}

# 해제 대상 목록($acts: Name, Game, It, Path, Bak)을 보고 선택지별 사용 가능 여부와 안내 문구를 만든다 (순수 함수)
function Get-UnlinkPlan($acts) {
    $acts = @($acts)
    $p = @{ Acts = @(); RestoreOk = $true; RestoreInfo = ''; CopyOk = $true; CopyInfo = ''; Bytes = [long]0 }
    $noBak = 0; $noSrc = 0
    $need = @{}
    foreach ($a in $acts) {
        $li = Get-LinkInfo $a.Path
        $src = ''; $srcOk = $false; $bytes = [long]0
        if ($li.Kind -eq 'link' -and $li.Target) {
            $src = [string]$li.Target
            if (Test-Path -LiteralPath $src -PathType Container) { $srcOk = $true; $bytes = [long](Get-DirStat $src).Bytes }
        }
        if (-not $srcOk) { $noSrc++ }
        if (-not $a.Bak) { $noBak++ }
        $root = ''; try { $root = [IO.Path]::GetPathRoot([IO.Path]::GetFullPath($a.Path)) } catch { }
        if (-not $need.ContainsKey($root)) { $need[$root] = [long]0 }
        $need[$root] += $bytes
        $p.Bytes += $bytes
        $p.Acts += @{ Act = $a; Src = $src; SrcOk = $srcOk; Bytes = $bytes }
    }
    # 백업 복원
    if ($noBak -gt 0) { $p.RestoreOk = $false; $p.RestoreInfo = ('백업 없음 ({0}/{1}칸에 없음)' -f $noBak, $acts.Count) }
    else { $p.RestoreInfo = ('백업 {0}/{0} 있음' -f $acts.Count) }
    # 원본에서 복사
    $margin = [long]1GB
    $short = $false; $freeMin = [long]-1
    foreach ($k in $need.Keys) {
        $free = Get-FreeSpace $k
        if ($free -ge 0 -and ($free - $margin) -lt $need[$k]) { $short = $true }
        if ($free -ge 0 -and ($freeMin -lt 0 -or $free -lt $freeMin)) { $freeMin = $free }
    }
    if ($noSrc -gt 0) { $p.CopyOk = $false; $p.CopyInfo = '원본 폴더를 찾을 수 없음 (깨진 링크)' }
    elseif ($short) { $p.CopyOk = $false; $p.CopyInfo = ('여유 공간 부족 (필요 {0} · 여유 {1})' -f (Format-Size $p.Bytes), (Format-Size $freeMin)) }
    else {
        $fr = ''; if ($freeMin -ge 0) { $fr = ' · 여유 공간 ' + (Format-Size $freeMin) }
        $p.CopyInfo = ('복사 {0}{1}' -f (Format-Size $p.Bytes), $fr)
    }
    return $p
}

# 폴더 통째 복사 (진행률/취소 지원, 끝나면 파일 수·크기로 검증). 반환: Ok / Cancelled / Files / Bytes / Err
function Copy-FolderTree([string]$src, [string]$dst, $OnProgress = $null, $IsCancelled = $null) {
    $r = @{ Ok = $false; Cancelled = $false; Files = 0; Bytes = [long]0; Err = '' }
    try {
        $srcFull = [IO.Path]::GetFullPath($src).TrimEnd('\', '/')
        $dstFull = [IO.Path]::GetFullPath($dst).TrimEnd('\', '/')
        $files = New-Object System.Collections.Generic.List[string]
        $total = [long]0
        foreach ($f in [IO.Directory]::EnumerateFiles($srcFull, '*', [IO.SearchOption]::AllDirectories)) {
            $files.Add($f); $total += (New-Object IO.FileInfo $f).Length
        }
        [void][IO.Directory]::CreateDirectory($dstFull)
        foreach ($d in [IO.Directory]::EnumerateDirectories($srcFull, '*', [IO.SearchOption]::AllDirectories)) {
            [void][IO.Directory]::CreateDirectory([IO.Path]::Combine($dstFull, $d.Substring($srcFull.Length).TrimStart('\', '/')))
        }
        $buf = New-Object byte[] 4194304
        $done = [long]0
        $sw = [Diagnostics.Stopwatch]::StartNew()
        foreach ($f in $files) {
            $rel = $f.Substring($srcFull.Length).TrimStart('\', '/')
            $to = [IO.Path]::Combine($dstFull, $rel)
            $in = $null; $out = $null
            try {
                $in = New-Object IO.FileStream($f, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite, 1048576)
                $out = New-Object IO.FileStream($to, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::None, 1048576)
                while ($true) {
                    $n = $in.Read($buf, 0, $buf.Length)
                    if ($n -le 0) { break }
                    $out.Write($buf, 0, $n)
                    $done += $n
                    if ($sw.ElapsedMilliseconds -ge 150) {
                        $sw.Restart()
                        if ($OnProgress) { & $OnProgress $done $total $rel }
                        if ($IsCancelled -and (& $IsCancelled)) { $r.Cancelled = $true; return $r }
                    }
                }
            } finally {
                if ($out) { $out.Dispose() }
                if ($in) { $in.Dispose() }
            }
            try { [IO.File]::SetLastWriteTimeUtc($to, [IO.File]::GetLastWriteTimeUtc($f)) } catch { }
            if ($IsCancelled -and (& $IsCancelled)) { $r.Cancelled = $true; return $r }
        }
        if ($OnProgress) { & $OnProgress $done $total '' }
        # 검증: 파일 수와 전체 크기
        $cnt = 0; $sum = [long]0
        foreach ($f in [IO.Directory]::EnumerateFiles($dstFull, '*', [IO.SearchOption]::AllDirectories)) { $cnt++; $sum += (New-Object IO.FileInfo $f).Length }
        $r.Files = $cnt; $r.Bytes = $sum
        if ($cnt -ne $files.Count -or $sum -ne $total) { $r.Err = ('검증 실패: 파일 {0}/{1}개, 크기 {2}/{3}' -f $cnt, $files.Count, $sum, $total); return $r }
        $r.Ok = $true
    } catch { $r.Err = $_.Exception.Message }
    return $r
}

# 칸에 표시할 제목/설명 (순수 함수)
function Get-CellLabel([string]$kind, $li, $stat, [bool]$hasSrc) {
    $sz = ''; if ($stat) { $sz = Format-Size $stat.Bytes }
    switch ($kind) {
        'src'     { return @{ Title = '원본 폴더'; Sub = ('{0} · {1}개' -f $sz, $stat.Count) } }
        'srclink' { return @{ Title = '! 원본이 링크'; Sub = [string]$li.Target } }
        'srcna'   { return @{ Title = '없음'; Sub = '원본에 없는 폴더' } }
        'noexe'   { return @{ Title = '클라이언트 없음'; Sub = '' } }
        'ok'      { return @{ Title = '✔ 원본에 연결됨'; Sub = '링크' } }
        'real'    { return @{ Title = '실제 폴더'; Sub = ('연결 가능 · ' + $sz) } }
        'real0'   { if ($hasSrc) { return @{ Title = '실제 폴더'; Sub = '원본에 없음' } } else { return @{ Title = '실제 폴더'; Sub = '원본을 지정하세요' } } }
        'none'    { return @{ Title = '폴더 없음'; Sub = '링크 생성 가능' } }
        'other'   { if ($hasSrc) { return @{ Title = '! 다른 경로로 링크됨'; Sub = [string]$li.Target } } else { return @{ Title = '링크됨'; Sub = [string]$li.Target } } }
        'broken'  { return @{ Title = '✖ 깨진 링크'; Sub = '대상 경로를 찾을 수 없음' } }
        'bad'     { return @{ Title = '! 파일이 있음'; Sub = '링크 불가' } }
        default   { return @{ Title = '—'; Sub = '' } }
    }
}

# 선택한 칸들의 동작 가능 여부: none / conn / disc / either / mixed
function Get-SelMode([string[]]$acts) {
    $hasConn = ($acts -contains 'conn'); $hasDisc = ($acts -contains 'disc'); $hasBoth = ($acts -contains 'both')
    if ($hasConn -and $hasDisc) { return 'mixed' }
    if ($hasConn) { return 'conn' }
    if ($hasDisc) { return 'disc' }
    if ($hasBoth) { return 'either' }
    return 'none'
}

# ---------------------------------------------------------------- 클라이언트 탐색

function Test-ClientRoot([string]$p) {
    $st = Get-State $p
    return [bool]($st -and ($st.Launcher -or $st.Exe))
}

# 이 클라이언트의 Paks / Resources / UHD 상태 요약 (탐색 결과용)
# 필수 폴더(Paks/Resources) 중 링크 상태인 폴더의 키 목록. 비어 있으면 실제 파일을 가진 클라이언트(원본 가능)
function Get-LinkedFixed([string]$game) {
    $out = @()
    if (-not $game) { return $out }
    foreach ($it in $Items) {
        if ($it.Fixed -and (Get-LinkInfo (Join-Path $game $it.Sub)).Kind -eq 'link') { $out += $it.Key }
    }
    return $out
}

function Get-ClientAnalysis([string]$root, [string]$baseGame = '') {
    $st = Get-State $root
    $r = @{ Root = $st.Root; Game = $st.Game; Launcher = $st.Launcher; Exe = $st.Exe; Text = '—'; Color = 'dim'
            LinkGames = @(); Bytes = [long]0; DirN = 0; LinkN = 0; M = 0; Ver = $null; Linked = $false; Seed = [bool]$st.Seedable; Part = [bool]$st.Partial }
    if (-not $st.Exe) { if ($st.Seedable) { $r.Text = '클라이언트 없음 · 이식 가능' } elseif ($st.Partial) { $r.Text = '클라이언트 없음 · 부분 복구 필요' }; return $r }
    $r.Ver = Get-ClientVersion $st.Game
    $r.Linked = (@(Get-LinkedFixed $st.Game).Count -gt 0)
    $tot = 0
    foreach ($key in 'Paks', 'Resources', 'UHD', 'HD', 'SD') {
        $it = $null
        foreach ($x in $Items) { if ($x.Key -eq $key) { $it = $x } }
        $p = Join-Path $st.Game $it.Sub
        if ($baseGame -and ((Get-LinkInfo (Join-Path $baseGame $it.Sub)).Kind -eq 'dir')) { $tot++ }
        $li = Get-LinkInfo $p
        if ($li.Kind -eq 'dir') { $r.DirN++; $r.M++; $r.Bytes += (Get-DirStat $p).Bytes }
        elseif ($li.Kind -eq 'link') {
            $r.LinkN++; $r.M++
            $g = Get-GameFromTarget $li.Target $it
            if ($g -and ($r.LinkGames -notcontains $g)) { $r.LinkGames += $g }
        }
    }
    $den = [Math]::Max($r.M, $tot)
    if ($r.M -eq 0) { $r.Text = '대상 폴더 없음' }
    elseif ($r.LinkN -eq $r.M) {
        $to = ''; if ($r.LinkGames.Count -gt 0) { $to = ' → ' + $r.LinkGames[0] }
        $r.Text = ('링크 {0}/{1}{2}' -f $r.LinkN, $den, $to); $r.Color = 'ok'
    }
    elseif ($r.DirN -eq $r.M) { $r.Text = ('실제 폴더 {0}/{1} · {2}' -f $r.DirN, $den, (Format-Size $r.Bytes)); $r.Color = 'normal' }
    else { $r.Text = ('링크 {0} · 실제 폴더 {1}' -f $r.LinkN, $r.DirN); $r.Color = 'warn' }
    return $r
}

# 탐색 결과 행(Already, An 사용)에 제안 역할을 채운다. 행: @{ Already; An; Role; Tag; Sub }
# 원본과 버전이 달라(Major.Minor) 링크할 수 없는 클라이언트를 새로 등록/선택할 때 한 번 더 묻는 안내.
# 반환: $null(해당 없음) 또는 @{ Tag; Msg }
function Get-RegCaution([string]$srcGame, [string]$dstGame) {
    if (-not $srcGame -or -not $dstGame) { return $null }
    try {
        $cv = Get-LinkCompat $srcGame $dstGame @('Paks', 'UHD')
        if ($cv.Level -ne 'minor') { return $null }
        $sv = Get-ClientVersion $srcGame; $dv = Get-ClientVersion $dstGame
        if (-not $sv -or -not $dv) { return $null }
        $vs = ('원본 {0} · 이 클라이언트 {1}' -f $sv.Content, $dv.Content)
        # 새로 등록하는 낮은 버전은 런처 업데이트가 정석 절차. 강제로 등록하려면 링크 연결 후 동기화 절차를 따라야 한다.
        if (([version]$dv.Content) -lt ([version]$sv.Content)) {
            return @{ Tag = '업데이트 필요'; Msg = ("원본보다 낮은 버전입니다 ({0}).`r`n런처를 실행하여 업데이트를 먼저 하는 것을 권장합니다.`r`n강제 등록하는 경우에는 원본에 링크 연결을 먼저 하고 '업데이트 후 동기화' 절차를 따라야 합니다.`r`n`r`n그래도 선택할까요?" -f $vs) }
        }
        return @{ Tag = '링크 불가'; Msg = ("원본보다 최신 버전입니다 ({0}).`r`n링크하려면 원본을 먼저 업데이트해야 합니다.`r`n`r`n그래도 선택할까요?" -f $vs) }
    } catch { return $null }
}

function Set-RoleSuggestions($rows, [bool]$hasSrc, [string]$srcGame) {
    # 클라이언트 파일은 있는데 버전을 읽지 못한 행은 '미확인'으로 두고 체크할 수 없게 한다 (원본 후보 계산에서도 뺀다)
    $live = @($rows | Where-Object { -not $_.Already -and -not $_.Flat -and -not ($_.An.Exe -and -not $_.An.Ver) })
    foreach ($r in $rows) {
        $r.Lvl = ''; $r.NoPick = $false; $r.NoPickMsg = ''; $r.Caution = ''
        if ($r.Flat) { $r.Role = ''; $r.Tag = '구조 다름'; $r.Sub = '구버전 Steam · 작업 불가'; $r.Lvl = 'bad'; continue }
        if ($r.Already) { $r.Role = ''; $r.Tag = '이미 등록됨'; $r.Sub = '이미 링크 관리 목록에 있음'; continue }
        if ($r.An.Exe -and -not $r.An.Ver) {
            $why = Get-VersionWhy $r.An.Game
            $r.Role = ''; $r.Tag = '미확인'; $r.Lvl = 'bad'; $r.Sub = ('버전 정보 확인 불가 · ' + $why); $r.NoPick = $true
            $r.NoPickMsg = ("버전 정보를 확인할 수 없습니다 ({0}).`r`n`r`n확인할 파일:`r`n{1}" -f $why, (Join-Path $r.An.Game 'launcherDownloadConfig.json'))
            continue
        }
        $r.Role = 'link'; $r.Tag = '링크 대상'; $r.Sub = ''
        if (-not $r.An.Exe) {
            # 클라이언트 파일이 없는 행: 이식/게임 복구가 필요한 상태는 보라색(링크 탐색의 이식 가능과 같은 계열)
            if ($r.An.Seed) { $r.Tag = '이식 필요'; $r.Lvl = 'seed'; $r.Sub = '클라이언트 없음 · 링크 생성 탭에서 이식' }
            elseif ($r.An.Part) { $r.Tag = '부분 복구 필요'; $r.Lvl = 'seed'; $r.Sub = '파일 일부만 있음 · 런처 [게임 복구] 진행' }
            else {
                # 런처도 게임 파일도 없는 행 (탐색 결과로는 나오지 않는 방어용 분기): 선택 불가
                $r.Role = ''; $r.Tag = '클라이언트 없음'; $r.Lvl = 'bad'; $r.Sub = '런처와 게임 파일이 모두 없음'; $r.NoPick = $true
                $r.NoPickMsg = ''
            }
        }
    }
    if ($hasSrc) {
        foreach ($r in $live) {
            if ($r.An.Exe) {
                if ($srcGame -and ($r.An.LinkGames -contains $srcGame)) { $r.Sub = '이미 원본에 연결됨' } else { $r.Sub = '원본에 연결 가능' }
                if ($srcGame -and -not $r.An.Linked -and ($r.An.LinkGames -notcontains $srcGame)) {
                    try {
                        $cv = Get-LinkCompat $srcGame $r.An.Game @('Paks', 'UHD')
                        if ($cv.Level -eq 'unknown') { $r.Tag = '미확인'; $r.Sub = '등록된 원본의 버전 정보 확인 불가'; $r.Lvl = 'bad' }
                        elseif ($cv.Level -eq 'minor') {
                            $cau = Get-RegCaution $srcGame $r.An.Game
                            if ($cau -and $cau.Tag -eq '업데이트 필요') { $r.Tag = '업데이트 필요'; $r.Sub = '런처 실행하여 업데이트'; $r.Lvl = 'minor'; $r.Caution = [string]$cau.Msg }
                            else { $r.Tag = '링크 불가'; $r.Sub = '원본보다 최신 버전'; $r.Lvl = 'minor'; if ($cau) { $r.Caution = [string]$cau.Msg } }
                        }
                    } catch { }
                }
            }
        }
        return
    }
    $srcRow = $null
    $refCount = 0
    foreach ($r in $live) {
        $c = 0
        foreach ($o in $live) { if ($o -ne $r -and ($o.An.LinkGames -contains $r.An.Game)) { $c++ } }
        if ($c -gt 0 -and $c -gt $refCount -and -not $r.An.Linked) { $srcRow = $r; $refCount = $c }
    }
    if ($srcRow) { $srcRow.Sub = ('{0}개 클라이언트가 이 폴더에 연결됨' -f $refCount) }
    else {
        $best = [long]-1
        foreach ($r in $live) {
            if ($r.An.Exe -and $r.An.M -gt 0 -and $r.An.DirN -eq $r.An.M -and $r.An.Bytes -gt $best) { $srcRow = $r; $best = $r.An.Bytes }
        }
        if ($srcRow) { $srcRow.Sub = '클라이언트 중 가장 용량이 큼' }
    }
    if ($srcRow) { $srcRow.Role = 'src'; $srcRow.Tag = '원본 후보' }
    foreach ($r in $live) {
        if ($r -ne $srcRow -and $r.An.Exe -and $srcRow) {
            if ($r.An.LinkGames -contains $srcRow.An.Game) { $r.Sub = '이미 원본 후보에 연결됨' } else { $r.Sub = '원본 후보에 연결 가능' }
        }
    }
}

# 탐색 결과에서 "원본으로 보이는" 행을 고른다. 반환: @{ Row; Why } 또는 $null
#  1) 등록된 원본 클라이언트  2) 다른 클라이언트들이 링크로 가리키는 폴더  3) 실제 폴더를 모두 가진 것 중 가장 큰 것
function Find-SourceRow($rows, [string]$regSrcRoot) {
    $live = @($rows | Where-Object { -not $_.Flat -and $_.An -and -not $_.An.Linked })
    if ($regSrcRoot) {
        foreach ($r in $live) { if ((Get-NormPath $r.Root) -ieq (Get-NormPath $regSrcRoot)) { return @{ Row = $r; Why = '등록된 원본' } } }
    }
    $best = $null; $refCount = 0
    foreach ($r in $live) {
        $c = 0
        foreach ($o in $live) { if ($o -ne $r -and ($o.An.LinkGames -contains $r.An.Game)) { $c++ } }
        if ($c -gt $refCount) { $best = $r; $refCount = $c }
    }
    if ($best) { return @{ Row = $best; Why = ('{0}개가 이 폴더에 링크됨' -f $refCount) } }
    $bytes = [long]-1
    foreach ($r in $live) {
        if ($r.An.Exe -and $r.An.M -gt 0 -and $r.An.DirN -eq $r.An.M -and $r.An.Bytes -gt $bytes) { $best = $r; $bytes = $r.An.Bytes }
    }
    if ($best) { return @{ Row = $best; Why = '실제 폴더를 가진 것 중 가장 큼' } }
    return $null
}

# 1) 흔한 위치 (자동 감지). $onlyRoots 를 주면 그 드라이브만 확인 (예: 'C:\', 'D:\')
function Find-ClientsQuick([string[]]$onlyRoots = $null) {
    $found = New-Object System.Collections.Generic.List[string]
    $drives = @([IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -eq 'Fixed' -and $_.IsReady })
    foreach ($d in $drives) {
        $r = $d.RootDirectory.FullName
        if ($null -ne $onlyRoots -and -not ($onlyRoots | Where-Object { $_ -ieq $r })) { continue }
        foreach ($sub in @('Wuthering Waves', 'Wuthering Waves Game', 'Program Files\Wuthering Waves', 'Program Files (x86)\Wuthering Waves',
                           'Games\Wuthering Waves', 'Game\Wuthering Waves', 'Games\Kuro Games\Wuthering Waves', '명조',
                           'Program Files\Epic Games\WutheringWavesj3oFh', 'Epic Games\WutheringWavesj3oFh', 'WutheringWavesj3oFh')) {
            $p = [IO.Path]::Combine($r, $sub)
            if (Test-ClientRoot $p) {
                $root = (Get-State $p).Root
                if (-not ($found | Where-Object { $_ -ieq $root })) { $found.Add($root) }
            }
        }
    }
    return $found.ToArray()
}

# 2) Steam 라이브러리
function Find-SteamLibraries {
    $found = New-Object System.Collections.Generic.List[string]
    $steam = $null
    try { $steam = (Get-ItemProperty -Path 'HKCU:\Software\Valve\Steam' -ErrorAction Stop).SteamPath } catch { }
    if (-not $steam) { try { $steam = (Get-ItemProperty -Path 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam' -ErrorAction Stop).InstallPath } catch { } }
    if ($steam) {
        $steam = ($steam -replace '/', '\').TrimEnd('\')
        $vdf = [IO.Path]::Combine($steam, 'steamapps\libraryfolders.vdf')
        if (Test-Path -LiteralPath $vdf) {
            $text = Get-Content -LiteralPath $vdf -Raw -Encoding UTF8
            foreach ($m in [regex]::Matches($text, '"path"\s+"([^"]+)"')) {
                $p = ($m.Groups[1].Value -replace '\\\\', '\').TrimEnd('\')
                if ($found -notcontains $p) { $found.Add($p) }
            }
        }
        if ($found.Count -eq 0) { $found.Add($steam) }
    }
    return $found.ToArray()
}

function Find-ClientsSteam {
    $found = New-Object System.Collections.Generic.List[string]
    foreach ($lib in @(Find-SteamLibraries)) {
        $apps = $lib
        if ([IO.Path]::GetFileName($lib.TrimEnd('\')) -ine 'steamapps') { $apps = [IO.Path]::Combine($lib, 'steamapps') }
        $names = New-Object System.Collections.Generic.List[string]
        $acf = [IO.Path]::Combine($apps, 'appmanifest_3513350.acf')
        if (Test-Path -LiteralPath $acf) {
            try {
                $m = [regex]::Match((Get-Content -LiteralPath $acf -Raw -Encoding UTF8), '"installdir"\s+"([^"]+)"')
                if ($m.Success -and $m.Groups[1].Value -and $m.Groups[1].Value -notmatch '[\\/]' -and $m.Groups[1].Value -ne '..') { $names.Add($m.Groups[1].Value) }
            } catch { }
        }
        if ($names -notcontains 'Wuthering Waves') { $names.Add('Wuthering Waves') }
        foreach ($n in $names) {
            $p = [IO.Path]::Combine($apps, 'common', $n)
            if (Test-ClientRoot $p) {
                $root = (Get-State $p).Root
                if (-not ($found | Where-Object { $_ -ieq $root })) { $found.Add($root) }
            }
        }
    }
    return $found.ToArray()
}

# 구버전 Steam 구조(launcher.exe 없이 설치 폴더 바로 아래에 Client 폴더가 있는 형태)도 찾아서 "구조 다름"으로 표시
function Find-ClientsSteamFlat {
    $found = New-Object System.Collections.Generic.List[string]
    foreach ($lib in @(Find-SteamLibraries)) {
        $apps = $lib
        if ([IO.Path]::GetFileName($lib.TrimEnd('\')) -ine 'steamapps') { $apps = [IO.Path]::Combine($lib, 'steamapps') }
        $names = New-Object System.Collections.Generic.List[string]
        $acf = [IO.Path]::Combine($apps, 'appmanifest_3513350.acf')
        if (Test-Path -LiteralPath $acf) {
            try {
                $m = [regex]::Match((Get-Content -LiteralPath $acf -Raw -Encoding UTF8), '"installdir"\s+"([^"]+)"')
                if ($m.Success -and $m.Groups[1].Value -and $m.Groups[1].Value -notmatch '[\\/]' -and $m.Groups[1].Value -ne '..') { $names.Add($m.Groups[1].Value) }
            } catch { }
        }
        if ($names -notcontains 'Wuthering Waves') { $names.Add('Wuthering Waves') }
        foreach ($n in $names) {
            $p = [IO.Path]::Combine($apps, 'common', $n)
            if (Test-ClientRoot $p) { continue }
            if ((Test-Path -LiteralPath (Join-Path $p 'Client') -PathType Container) -or (Test-Path -LiteralPath (Join-Path $p 'Wuthering Waves.exe') -PathType Leaf)) {
                if (-not ($found | Where-Object { $_ -ieq $p })) { $found.Add($p) }
            }
        }
    }
    return $found.ToArray()
}

# 3) 정밀 탐색 (드라이브 루트부터 키워드가 들어간 폴더를 단계별로 확인, 읽기만 함)
$script:DeepSeen = 0
function Find-ClientsDeep {
    param([string[]]$Roots, [string[]]$Keywords, [int]$MaxDepth = 4, [scriptblock]$OnFound, [scriptblock]$OnTick, [scriptblock]$IsCancelled)
    $skipNames = @('Windows', '$Recycle.Bin', 'System Volume Information', 'ProgramData', 'Recovery', 'PerfLogs',
                   'Config.Msi', '$WinREAgent', 'Documents and Settings', 'AppData', 'node_modules', '.git')
    $found = New-Object System.Collections.Generic.List[string]
    $addHit = {
        param($p)
        $root = (Get-State $p).Root
        if (-not ($found | Where-Object { $_ -ieq $root })) {
            $found.Add($root)
            if ($OnFound) { & $OnFound $root }
        }
    }
    $queue = New-Object System.Collections.Generic.Queue[object]
    foreach ($r in $Roots) { if ($r) { $queue.Enqueue(@($r, 0)) } }
    $seen = 0
    while ($queue.Count -gt 0) {
        if ($IsCancelled -and (& $IsCancelled)) { break }
        $item = $queue.Dequeue()
        $dir = [string]$item[0]; $depth = [int]$item[1]
        $seen++
        if ($OnTick -and ($seen % 40 -eq 0)) { & $OnTick $dir $seen }
        $children = $null
        try { $children = [IO.Directory]::GetDirectories($dir) } catch { continue }
        foreach ($c in $children) {
            $name = [IO.Path]::GetFileName($c)
            if ($skipNames -contains $name) { continue }
            $isLink = $false
            try { $isLink = (([IO.File]::GetAttributes($c) -band [IO.FileAttributes]::ReparsePoint) -ne 0) } catch { $isLink = $true }
            if ($isLink) { continue }
            $match = $false
            foreach ($k in $Keywords) {
                if ($k -and $name.IndexOf($k, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $match = $true; break }
            }
            if ($match) {
                if (Test-ClientRoot $c) { & $addHit $c; continue }
                $sub = $null
                try { $sub = [IO.Directory]::GetDirectories($c) } catch { }
                $got = $false
                if ($sub) { foreach ($s in $sub) { if (Test-ClientRoot $s) { & $addHit $s; $got = $true } } }
                if ($got) { continue }
            }
            if (($depth + 1) -lt $MaxDepth) { $queue.Enqueue(@($c, ($depth + 1))) }
        }
    }
    $script:DeepSeen = $seen
    return $found.ToArray()
}


if ($NoGui) { return }

# ---------------------------------------------------------------- STA 보장

if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    $exe = (Get-Process -Id $PID).Path
    Start-Process -FilePath $exe -WindowStyle Hidden -ArgumentList @('-STA', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $PSCommandPath + '"'))
    exit
}

# ---------------------------------------------------------------- 네이티브 도우미 (폴더 선택 대화상자 / 관리자 권한 드래그 허용)

if (-not ('WWCLNative' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class WWCLNative
{
    [DllImport("user32.dll")]
    public static extern bool SetProcessDPIAware();
}

public static class WWCLFolderPicker
{
    [ComImport, Guid("DC1C5A9C-E88A-4dde-A5A1-60F82A20AEF7")]
    class FileOpenDialogRCW { }

    [ComImport, Guid("43826D1E-E718-42EE-BC55-A1E261C37BFE"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IShellItem
    {
        void BindToHandler(IntPtr pbc, ref Guid bhid, ref Guid riid, out IntPtr ppv);
        void GetParent(out IShellItem ppsi);
        void GetDisplayName(uint sigdnName, [MarshalAs(UnmanagedType.LPWStr)] out string ppszName);
        void GetAttributes(uint sfgaoMask, out uint psfgaoAttribs);
        void Compare(IShellItem psi, uint hint, out int piOrder);
    }

    [ComImport, Guid("42f85136-db7e-439c-85f1-e4075d135fc8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IFileOpenDialog
    {
        [PreserveSig] int Show(IntPtr parent);
        void SetFileTypes(uint cFileTypes, IntPtr rgFilterSpec);
        void SetFileTypeIndex(uint iFileType);
        void GetFileTypeIndex(out uint piFileType);
        void Advise(IntPtr pfde, out uint pdwCookie);
        void Unadvise(uint dwCookie);
        void SetOptions(uint fos);
        void GetOptions(out uint pfos);
        void SetDefaultFolder(IShellItem psi);
        void SetFolder(IShellItem psi);
        void GetFolder(out IShellItem ppsi);
        void GetCurrentSelection(out IShellItem ppsi);
        void SetFileName([MarshalAs(UnmanagedType.LPWStr)] string pszName);
        void GetFileName([MarshalAs(UnmanagedType.LPWStr)] out string pszName);
        void SetTitle([MarshalAs(UnmanagedType.LPWStr)] string pszTitle);
        void SetOkButtonLabel([MarshalAs(UnmanagedType.LPWStr)] string pszText);
        void SetFileNameLabel([MarshalAs(UnmanagedType.LPWStr)] string pszLabel);
        void GetResult(out IShellItem ppsi);
        void AddPlace(IShellItem psi, int fdap);
        void SetDefaultExtension([MarshalAs(UnmanagedType.LPWStr)] string pszDefaultExtension);
        void Close(int hr);
        void SetClientGuid(ref Guid guid);
        void ClearClientData();
        void SetFilter(IntPtr pFilter);
        void GetResults(out IntPtr ppenum);
        void GetSelectedItems(out IntPtr ppsai);
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
    static extern void SHCreateItemFromParsingName(string path, IntPtr pbc, ref Guid riid, out IShellItem item);

    // 탐색기 방식 폴더 선택. 취소하면 null
    public static string Pick(IntPtr owner, string title, string initialDir)
    {
        IFileOpenDialog dlg = (IFileOpenDialog)new FileOpenDialogRCW();
        uint opts;
        dlg.GetOptions(out opts);
        dlg.SetOptions(opts | 0x20 | 0x40 | 0x800);   // PICKFOLDERS | FORCEFILESYSTEM | PATHMUSTEXIST
        dlg.SetTitle(title);
        if (!string.IsNullOrEmpty(initialDir) && System.IO.Directory.Exists(initialDir))
        {
            try
            {
                Guid iid = new Guid("43826D1E-E718-42EE-BC55-A1E261C37BFE");
                IShellItem si;
                SHCreateItemFromParsingName(initialDir, IntPtr.Zero, ref iid, out si);
                dlg.SetFolder(si);
            }
            catch { }
        }
        int hr = dlg.Show(owner);
        if (hr != 0) return null;
        IShellItem res;
        dlg.GetResult(out res);
        string path;
        res.GetDisplayName(0x80058000, out path);     // SIGDN_FILESYSPATH
        return path;
    }
}
'@
}
try { [void][WWCLNative]::SetProcessDPIAware() } catch { }

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()

# 알림·확인 창은 모두 이 클래스로 띄운다. 다른 프로그램(탐색기 등)이 활성일 때 MessageBox 를 그냥 띄우면 주인 창이 없어
# '항상 위' 상태의 도구 창에 가려지므로, 주인 창을 정해 주고 항상 맨 위에 표시한다 ('항상 위' 설정과 관계없음).
if (-not ('WWCLMsg' -as [type])) {
    Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Windows.Forms;

public static class WWCLMsg
{
    [DllImport("user32.dll")]
    static extern bool IsWindowEnabled(IntPtr h);

    static IWin32Window Owner()
    {
        Form f = Form.ActiveForm;
        if (f != null && f.Visible) return f;
        for (int i = Application.OpenForms.Count - 1; i >= 0; i--)
        {
            f = Application.OpenForms[i];
            if (f.Visible && IsWindowEnabled(f.Handle)) return f;   // 대화상자가 떠 있으면 그 뒤의 창은 비활성이다
        }
        return null;
    }
    static DialogResult Core(IWin32Window o, string t, string c, MessageBoxButtons b, MessageBoxIcon i, MessageBoxDefaultButton d)
    {
        return MessageBox.Show(o ?? Owner(), t, c, b, i, d, (MessageBoxOptions)(0x40000 | 0x10000));   // MB_TOPMOST | MB_SETFOREGROUND
    }
    public static DialogResult Show(string t, string c, MessageBoxButtons b, MessageBoxIcon i) { return Core(null, t, c, b, i, MessageBoxDefaultButton.Button1); }
    public static DialogResult Show(string t, string c, MessageBoxButtons b, MessageBoxIcon i, MessageBoxDefaultButton d) { return Core(null, t, c, b, i, d); }
    public static DialogResult Show(IWin32Window o, string t, string c, MessageBoxButtons b, MessageBoxIcon i) { return Core(o, t, c, b, i, MessageBoxDefaultButton.Button1); }
    public static DialogResult Show(IWin32Window o, string t, string c, MessageBoxButtons b, MessageBoxIcon i, MessageBoxDefaultButton d) { return Core(o, t, c, b, i, d); }
}
'@
}

# 탐색기에서 폴더 끌어다 놓기. WinForms 의 AllowDrop(OLE 방식)은 일반 권한 탐색기에서 관리자 권한 창으로 놓을 때 Windows 가 막으므로
# 메시지 방식(WM_DROPFILES)으로 받는다. 두 방식은 함께 쓸 수 없어 AllowDrop 은 쓰지 않는다. 메시지는 놓기가 끝난 뒤에 와서 탐색기를 붙잡지 않는다.
if (-not ('WWCLFileDrop' -as [type])) {
    Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows.Forms;

public class WWCLFileDrop : NativeWindow
{
    [DllImport("shell32.dll")] static extern void DragAcceptFiles(IntPtr h, bool accept);
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)] static extern uint DragQueryFile(IntPtr d, uint i, StringBuilder s, uint n);
    [DllImport("shell32.dll")] static extern void DragFinish(IntPtr d);
    [DllImport("user32.dll")] static extern bool ChangeWindowMessageFilterEx(IntPtr h, uint msg, uint action, IntPtr p);
    [DllImport("user32.dll")] static extern bool IsWindowEnabled(IntPtr h);

    readonly Control target;
    public object Tag;
    public string[] Files = new string[0];
    public event EventHandler Dropped;

    public WWCLFileDrop(Control c)
    {
        target = c;
        c.HandleCreated += delegate { Attach(); };
        c.HandleDestroyed += delegate { ReleaseHandle(); };
        if (c.IsHandleCreated) Attach();
    }
    void Attach()
    {
        AssignHandle(target.Handle);
        foreach (uint m in new uint[] { 0x233, 0x4A, 0x49 }) ChangeWindowMessageFilterEx(target.Handle, m, 1, IntPtr.Zero);
        DragAcceptFiles(target.Handle, true);
    }
    protected override void WndProc(ref Message m)
    {
        if (m.Msg != 0x233) { base.WndProc(ref m); return; }
        IntPtr d = m.WParam;
        uint n = DragQueryFile(d, 0xFFFFFFFF, null, 0);
        string[] f = new string[n];
        for (uint i = 0; i < n; i++)
        {
            StringBuilder s = new StringBuilder((int)DragQueryFile(d, i, null, 0) + 1);
            DragQueryFile(d, i, s, (uint)s.Capacity);
            f[i] = s.ToString();
        }
        DragFinish(d);
        m.Result = IntPtr.Zero;
        Form top = target.FindForm();
        if (n == 0 || Dropped == null || (top != null && !IsWindowEnabled(top.Handle))) return;   // 대화상자가 떠 있으면 무시
        Files = f;
        Dropped(this, EventArgs.Empty);
    }
}
'@
}

# 대화상자(모달)가 떠 있으면 메인 창은 비활성이라 클릭 이벤트가 오지 않는다. 비활성 창에도 오는 WM_SETCURSOR(HTERROR)를 받아
# 커서가 지정한 컨트롤 위에 있을 때의 클릭만 따로 알려준다. 메인 창은 계속 비활성으로 두므로 대화상자의 동작은 그대로다.
if (-not ('WWCLDisabledClick' -as [type])) {
    Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing -TypeDefinition @'
using System;
using System.Windows.Forms;

public class WWCLDisabledClick : NativeWindow
{
    readonly Control target;
    public event EventHandler Clicked;
    public WWCLDisabledClick(Control c) { target = c; }

    protected override void WndProc(ref Message m)
    {
        if (m.Msg == 0x20)   // WM_SETCURSOR
        {
            long lp = m.LParam.ToInt64();
            int hit = (short)(lp & 0xFFFF);
            int mouse = (int)((lp >> 16) & 0xFFFF);
            if (hit == -2 && (mouse == 0x200 || mouse == 0x201) && target.Visible && target.RectangleToScreen(target.ClientRectangle).Contains(Cursor.Position))
            {
                Cursor.Current = Cursors.Hand;
                if (mouse == 0x201 && Clicked != null) Clicked(this, EventArgs.Empty);
                m.Result = (IntPtr)1;
                return;
            }
        }
        base.WndProc(ref m);
    }
}
'@
}

# ---------------------------------------------------------------- 디자인 도우미

$cBg      = [Drawing.Color]::FromArgb(243, 243, 243)
$cCard    = [Drawing.Color]::White
$cBorder  = [Drawing.Color]::FromArgb(228, 228, 228)
$cText    = [Drawing.Color]::FromArgb(32, 32, 32)
$cSub     = [Drawing.Color]::FromArgb(96, 96, 96)
$cAccent  = [Drawing.Color]::FromArgb(0, 103, 192)
$cDash    = [Drawing.Color]::FromArgb(154, 160, 166)
$cDanger  = [Drawing.Color]::FromArgb(196, 43, 28)
$cOk      = [Drawing.Color]::FromArgb(16, 124, 16)
$fontBase = New-Object Drawing.Font('Malgun Gothic', 9.5)
$fontBold = New-Object Drawing.Font('Malgun Gothic', 10, [Drawing.FontStyle]::Bold)
$fontNum = New-Object Drawing.Font('Malgun Gothic', 9, [Drawing.FontStyle]::Bold)
$fontTitle = New-Object Drawing.Font('Malgun Gothic', 11.5, [Drawing.FontStyle]::Bold)
$fontBig  = New-Object Drawing.Font('Malgun Gothic', 13)
$fontPath = New-Object Drawing.Font('Malgun Gothic', 10.5)
$fontSmall = New-Object Drawing.Font('Malgun Gothic', 9)

function Set-DoubleBuffered($c) {
    try {
        [Windows.Forms.Control].GetProperty('DoubleBuffered', [Reflection.BindingFlags]'Instance,NonPublic').SetValue($c, $true, $null)
    } catch { }
}

function Get-RoundPath([float]$x, [float]$y, [float]$w, [float]$h, [float]$r) {
    $gp = New-Object Drawing.Drawing2D.GraphicsPath
    $d = $r * 2
    $gp.AddArc($x, $y, $d, $d, 180, 90)
    $gp.AddArc($x + $w - $d, $y, $d, $d, 270, 90)
    $gp.AddArc($x + $w - $d, $y + $h - $d, $d, $d, 0, 90)
    $gp.AddArc($x, $y + $h - $d, $d, $d, 90, 90)
    $gp.CloseFigure()
    return $gp
}

# 카드 패널 목록: 카드는 바탕(회색)을 BackColor 로 두고 흰 면을 직접 그리므로, 위에 얹는 그림 컨트롤은 흰색으로 지워야 함
$script:cardPanels = New-Object Collections.ArrayList
function Get-FaceColor($c) {
    if ($c.Parent -and $script:cardPanels.Contains($c.Parent)) { return $cCard }
    return $c.Parent.BackColor
}
function New-Card {
    $p = New-Object Windows.Forms.Panel
    $null = $script:cardPanels.Add($p)
    $p.BackColor = $cBg
    Set-DoubleBuffered $p
    $p.Add_Paint({
        param($s, $e)
        $g = $e.Graphics
        $g.SmoothingMode = 'AntiAlias'
        $gp = Get-RoundPath 0.5 0.5 ($s.Width - 2) ($s.Height - 2) (S 8)
        $br = New-Object Drawing.SolidBrush($cCard)
        $pen = New-Object Drawing.Pen($cBorder, 1)
        $g.FillPath($br, $gp); $g.DrawPath($pen, $gp)
        $br.Dispose(); $pen.Dispose(); $gp.Dispose()
    })
    $form.Controls.Add($p)
    return $p
}

function New-Text([string]$text, $font, $color, $parent) {
    $l = New-Object Windows.Forms.Label
    $l.Text = $text; $l.Font = $font; $l.ForeColor = $color; $l.BackColor = $cCard; $l.AutoSize = $false
    $parent.Controls.Add($l)
    return $l
}

function Get-TextHeight($label, [int]$width) {
    $sz = $label.GetPreferredSize((New-Object Drawing.Size($width, 0)))
    return [Math]::Max($sz.Height, 20)
}

# 안내 박스 (흰 배경 + 왼쪽 색 포인트 + 아이콘 줄별 표시)
function New-NoteBox($parent, [string[]]$lines, [string]$icon, $accent, $unused1, $unused2) {
    $p = New-Object Windows.Forms.Panel
    $p.BackColor = $cCard
    Set-DoubleBuffered $p
    $isWarn = ($icon -eq '⚠')
    $tc = [Drawing.Color]::FromArgb(52, 68, 92); $bc = [Drawing.Color]::FromArgb(213, 220, 230)
    if ($isWarn) { $tc = [Drawing.Color]::FromArgb(90, 42, 42); $bc = [Drawing.Color]::FromArgb(230, 211, 211) }
    $p.Tag = @{ Lines = $lines; Icon = $icon; Accent = $accent; Text = $tc; Border = $bc }
    $p.Add_Paint({
        param($s, $e)
        $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'; $t = $s.Tag
        $g.Clear((Get-FaceColor $s))
        $gp = Get-RoundPath 0.5 0.5 ($s.Width - 2) ($s.Height - 2) (S 8)
        $g.SetClip($gp)
        $ab = New-Object Drawing.SolidBrush($t.Accent); $g.FillRectangle($ab, 0, 0, (S 5), $s.Height); $ab.Dispose()
        $wb = New-Object Drawing.SolidBrush([Drawing.Color]::White); $g.FillRectangle($wb, (S 5), 0, ($s.Width - (S 5)), $s.Height); $wb.Dispose()
        $g.ResetClip()
        $pen = New-Object Drawing.Pen($t.Border, 1); $g.DrawPath($pen, $gp); $pen.Dispose(); $gp.Dispose()
        $y = S 8
        foreach ($ln in $t.Lines) {
            [Windows.Forms.TextRenderer]::DrawText($g, $t.Icon, $s.Font, (New-Object Drawing.Rectangle((S 16), $y, (S 24), (S 26))), $t.Accent, [Windows.Forms.TextFormatFlags]'HorizontalCenter,VerticalCenter,SingleLine')
            [Windows.Forms.TextRenderer]::DrawText($g, $ln, $s.Font, (New-Object Drawing.Rectangle((S 44), $y, ($s.Width - (S 56)), (S 26))), $t.Text, [Windows.Forms.TextFormatFlags]'Left,VerticalCenter,SingleLine,EndEllipsis')
            $y += S 26
        }
    })
    $p.Add_Resize({ param($s, $e) $s.Invalidate() })
    $parent.Controls.Add($p)
    return $p
}

# 켜기/끄기 스위치 (Tag = @{On; Cb})
function New-Toggle([string]$text, [bool]$on, [scriptblock]$cb, $parent) {
    $t = New-Object Windows.Forms.Panel
    $t.Cursor = 'Hand'; $t.BackColor = $cCard
    Set-DoubleBuffered $t
    $t.Tag = @{ On = $on; Cb = $cb; Text = $text }
    $t.Add_Paint({
        param($s, $e)
        $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'
        $k = $script:sc
        $on = $s.Tag.On
        $g.ScaleTransform($k, $k)
        $pill = Get-RoundPath 1 4 40 22 11
        if ($on) {
            $br = New-Object Drawing.SolidBrush($cAccent); $g.FillPath($br, $pill); $br.Dispose()
            $kb = New-Object Drawing.SolidBrush([Drawing.Color]::White); $g.FillEllipse($kb, 22, 7, 16, 16); $kb.Dispose()
        } else {
            $pen = New-Object Drawing.Pen($cSub, 1.5); $g.DrawPath($pen, $pill); $pen.Dispose()
            $kb = New-Object Drawing.SolidBrush($cSub); $g.FillEllipse($kb, 5, 9, 12, 12); $kb.Dispose()
        }
        $pill.Dispose()
        $g.ResetTransform()
        $x0 = [int](52 * $k)
        $r = New-Object Drawing.Rectangle($x0, 0, ($s.Width - $x0), $s.Height)
        [Windows.Forms.TextRenderer]::DrawText($g, $s.Tag.Text, $fontBase, $r, $cText, [Windows.Forms.TextFormatFlags]'VerticalCenter,Left,SingleLine')
    })
    $t.Add_Click({
        param($s, $e)
        if (-not $s.Enabled) { return }
        $s.Tag.On = -not $s.Tag.On
        $s.Invalidate()
        if ($s.Tag.Cb) { & $s.Tag.Cb }
    })
    $parent.Controls.Add($t)
    return $t
}

function New-Pill([string]$text, $color, $parent) {
    $p = New-Object Windows.Forms.Panel
    $p.BackColor = $cCard; if (-not $script:cardPanels.Contains($parent)) { $p.BackColor = $parent.BackColor }
    Set-DoubleBuffered $p
    $p.Tag = @{ Text = $text; Color = $color }
    $p.Add_Paint({
        param($s, $e)
        $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'; $t = $s.Tag
        $g.Clear((Get-FaceColor $s))
        $gp = Get-RoundPath 0.5 0.5 ($s.Width - 1) ($s.Height - 1) ([float]($s.Height / 2))
        $br = New-Object Drawing.SolidBrush($t.Color); $g.FillPath($br, $gp); $br.Dispose(); $gp.Dispose()
        [Windows.Forms.TextRenderer]::DrawText($g, $t.Text, $fontSmall, (New-Object Drawing.Rectangle(1, 0, $s.Width, $s.Height)), [Drawing.Color]::White, [Windows.Forms.TextFormatFlags]'HorizontalCenter,VerticalCenter,SingleLine,NoPadding')
    })
    $parent.Controls.Add($p)
    return $p
}

function New-FlowArrow($parent) {
    $p = New-Object Windows.Forms.Panel
    $p.BackColor = $cBg
    Set-DoubleBuffered $p
    $p.Add_Paint({
        param($s, $e)
        $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'
        $g.Clear($s.Parent.BackColor)
        $cx = [float]($s.Width / 2); $cy = [float]($s.Height / 2); $u = [float]$script:sc
        $pen = New-Object Drawing.Pen([Drawing.Color]::FromArgb(127, 169, 220), [float](2.4 * $u)); $pen.StartCap = 'Round'; $pen.EndCap = 'Round'; $pen.LineJoin = 'Round'
        $g.DrawLines($pen, [Drawing.PointF[]]@((New-Object Drawing.PointF(($cx - 5 * $u), ($cy - 8 * $u))), (New-Object Drawing.PointF(($cx + 5 * $u), $cy)), (New-Object Drawing.PointF(($cx - 5 * $u), ($cy + 8 * $u)))))
        $pen.Dispose()
    })
    $p.Add_Resize({ param($s, $e) $s.Invalidate() })
    $parent.Controls.Add($p)
    return $p
}

function New-Button([string]$text, [bool]$primary, $parent) {
    $b = New-Object Windows.Forms.Button
    $b.Text = $text; $b.Font = $fontBase; $b.FlatStyle = 'Flat'; $b.Cursor = 'Hand'
    $b.FlatAppearance.BorderSize = 0
    $b.FlatAppearance.MouseOverBackColor = $b.BackColor; $b.FlatAppearance.MouseDownBackColor = $b.BackColor
    $bgc = if ($parent -is [Windows.Forms.Form]) { $cBg } else { $cCard }
    $b.BackColor = $bgc
    $b.Tag = @{ Primary = $primary; Hover = $false; Bg = $bgc; Style = ''; Num = ''; Icon = '' }
    $b.Add_MouseEnter({ param($s, $e) $s.Tag.Hover = $true; $s.Invalidate() })
    $b.Add_MouseLeave({ param($s, $e) $s.Tag.Hover = $false; $s.Invalidate() })
    $b.Add_EnabledChanged({ param($s, $e) $s.Invalidate() })
    $b.Add_Paint({
        param($s, $e)
        $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'
        $t = $s.Tag
        $g.Clear($t.Bg)
        if (-not $s.Enabled) { $fill = [Drawing.Color]::FromArgb(233, 233, 233); $line = $fill; $fore = [Drawing.Color]::FromArgb(150, 150, 150) }
        elseif ($t.Style -eq 'soft') {
            $fill = if ($t.Hover) { [Drawing.Color]::FromArgb(214, 230, 249) } else { [Drawing.Color]::FromArgb(232, 241, 252) }
            $line = $cAccent; $fore = $cAccent
        }
        elseif ($t.Style -eq 'mid') {
            $fill = if ($t.Hover) { [Drawing.Color]::FromArgb(0, 90, 170) } else { $cAccent }
            $line = $fill; $fore = [Drawing.Color]::White
        }
        elseif ($t.Style -eq 'deep') {
            $fill = if ($t.Hover) { [Drawing.Color]::FromArgb(0, 58, 120) } else { [Drawing.Color]::FromArgb(0, 74, 148) }
            $line = $fill; $fore = [Drawing.Color]::White
        }
        elseif ($t.Style -eq 'danger') {
            $fill = if ($t.Hover) { [Drawing.Color]::FromArgb(168, 30, 30) } else { [Drawing.Color]::FromArgb(198, 40, 40) }
            $line = $fill; $fore = [Drawing.Color]::White
        }
        elseif ($t.Primary) {
            $fill = if ($t.Hover) { [Drawing.Color]::FromArgb(0, 90, 170) } else { $cAccent }
            $line = $fill; $fore = [Drawing.Color]::White
        } else {
            $fill = if ($t.Hover) { [Drawing.Color]::FromArgb(243, 247, 252) } else { $cCard }
            $line = if ($t.Hover) { $cAccent } else { $cDash }; $fore = $cText
        }
        $gp = Get-RoundPath 0.5 0.5 ($s.Width - 2) ($s.Height - 2) (S 8)
        $br = New-Object Drawing.SolidBrush($fill); $pen = New-Object Drawing.Pen($line, 1)
        $g.FillPath($br, $gp); $g.DrawPath($pen, $gp)
        $br.Dispose(); $pen.Dispose(); $gp.Dispose()
        $r = New-Object Drawing.Rectangle(0, 0, $s.Width, $s.Height)
        if ($t.Num -or $t.Icon) {
            $u = [float]$script:sc; $d = [int](24 * $u); $gap = [int](10 * $u)
            $tw = [Windows.Forms.TextRenderer]::MeasureText($s.Text, $s.Font).Width
            $x0 = [int](($s.Width - ($d + $gap + $tw)) / 2); $y0 = [int](($s.Height - $d) / 2)
            if ($t.Num) {
                $cf = [Drawing.Color]::White; $cn = $fill
                if (-not $s.Enabled) { $cf = [Drawing.Color]::FromArgb(205, 205, 205); $cn = [Drawing.Color]::White }
                elseif ($t.Style -eq 'soft') { $cf = $cAccent; $cn = [Drawing.Color]::White }
                $cb = New-Object Drawing.SolidBrush($cf); $g.FillEllipse($cb, $x0, $y0, $d, $d); $cb.Dispose()
                [Windows.Forms.TextRenderer]::DrawText($g, [string]$t.Num, $fontNum, (New-Object Drawing.Rectangle($x0, $y0, $d, $d)), $cn, [Windows.Forms.TextFormatFlags]'HorizontalCenter,VerticalCenter,SingleLine,NoPadding')
            } else {
                $ip = New-Object Drawing.Pen($fore, [float](2.2 * $u)); $ip.StartCap = 'Round'; $ip.EndCap = 'Round'; $ip.LineJoin = 'Round'
                $ic = New-Object Drawing.PointF(($x0 + $d / 2), ($y0 + $d / 2)); $rad = 8.5 * $u
                $g.DrawArc($ip, ($ic.X - $rad), ($ic.Y - $rad), (2 * $rad), (2 * $rad), 90, -250)
                $ang = 200 * [Math]::PI / 180
                $tx = $ic.X + $rad * [Math]::Cos($ang); $ty = $ic.Y + $rad * [Math]::Sin($ang)
                $dx = [Math]::Sin($ang) * -1 * -1; $dy = -[Math]::Cos($ang)
                $dx = [Math]::Sin($ang); $dy = -[Math]::Cos($ang)
                $px = -$dy; $py = $dx
                $h = 5 * $u
                $g.DrawLines($ip, [Drawing.PointF[]]@((New-Object Drawing.PointF(($tx - $dx * $h + $px * $h), ($ty - $dy * $h + $py * $h))), (New-Object Drawing.PointF($tx, $ty)), (New-Object Drawing.PointF(($tx - $dx * $h - $px * $h), ($ty - $dy * $h - $py * $h)))))
                $ip.Dispose()
            }
            $r = New-Object Drawing.Rectangle(($x0 + $d + $gap), 0, ($s.Width - ($x0 + $d + $gap)), $s.Height)
            [Windows.Forms.TextRenderer]::DrawText($g, $s.Text, $s.Font, $r, $fore, [Windows.Forms.TextFormatFlags]'Left,VerticalCenter,SingleLine')
        } else {
            [Windows.Forms.TextRenderer]::DrawText($g, $s.Text, $s.Font, $r, $fore, [Windows.Forms.TextFormatFlags]'HorizontalCenter,VerticalCenter,SingleLine')
        }
    })
    $parent.Controls.Add($b)
    return $b
}

# ---------------------------------------------------------------- 상태

$script:paths = @{ src = ''; dst = '' }
$script:info  = @{ src = $null; dst = $null }
$script:ok2 = $false     # [링크 생성] ②(런처 [게임 복구]·실행 확인)를 눌렀는가
$script:busy = $false
$script:undoStack = @()
$script:runRec = @()
$script:lastLog = $null
$script:logFile = $null
$script:autoSize = $true
$script:resetChecks = $true
$script:shownDone = $false

$form = New-Object Windows.Forms.Form
$form.Text = "명조 클라이언트 심볼릭 링크 도구 v$ToolVersion"
$form.Font = $fontBase
$form.BackColor = $cBg
$form.AutoScaleMode = 'None'
$gtmp = $form.CreateGraphics(); $script:sc = $gtmp.DpiX / 96.0; $gtmp.Dispose()
function S([double]$n) { return [int]($n * $script:sc) }
$wa = [Windows.Forms.Screen]::PrimaryScreen.WorkingArea
$form.ClientSize = New-Object Drawing.Size((S 940), (S 900))
$form.MinimumSize = New-Object Drawing.Size((S 930), (S 600))
$form.StartPosition = 'CenterScreen'
$form.TopMost = $true
Set-DoubleBuffered $form

# ---- 상단 바
$cardTop = New-Card
$tglTop = New-Toggle '항상 위' $true { $form.TopMost = $tglTop.Tag.On } $cardTop
$script:topClick = New-Object WWCLDisabledClick($tglTop)
$script:topClick.add_Clicked({ $tglTop.Tag.On = -not $tglTop.Tag.On; $tglTop.Invalidate(); $form.TopMost = $tglTop.Tag.On })
$btnLog = New-Button '최근 로그 열기' $false $cardTop
$btnUpd = New-Button '업데이트 확인' $false $cardTop

# ---- 원본 / 대상 카드
$cardSrc = New-Card
$cardDst = New-Card
$lblArrow = New-Object Windows.Forms.Label
$lblArrow.Text = '→'; $lblArrow.Font = New-Object Drawing.Font('Malgun Gothic', 16); $lblArrow.ForeColor = $cSub
$lblArrow.BackColor = $cBg; $lblArrow.TextAlign = 'MiddleCenter'
$form.Controls.Add($lblArrow)

$sides = @{}
foreach ($pair in @(@('src', '원본', $cardSrc, '링크가 가리킬 실제 파일이 있는 런처의 경로'), @('dst', '대상', $cardDst, '링크를 걸 대상 런처의 경로'))) {
    $side = $pair[0]; $card = $pair[2]
    $title = New-Pill $(if ($side -eq 'src') { '원본' } else { '링크' }) $(if ($side -eq 'src') { $cAccent } else { $cOk }) $card
    $subt = New-Text $pair[3] $fontBase $cSub $card
    $btn = New-Button '폴더 찾기' $false $card
    $box = New-Object Windows.Forms.Panel
    $box.BackColor = $cCard; $box.Cursor = 'Hand'
    Set-DoubleBuffered $box
    $box.Tag = @{ Side = $side; Label = $pair[1] }
    $card.Controls.Add($box)
    $sides[$side] = @{ Title = $title; Sub = $subt; Btn = $btn; Box = $box; Card = $card }
}

# 드롭 박스 그리기
foreach ($side in 'src', 'dst') {
    $sides[$side].Box.Add_Paint({
        param($s, $e)
        $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'
        $tag = $s.Tag
        $fill = $cCard; $line = $cDash
        $gp = Get-RoundPath 2 2 ($s.Width - 5) ($s.Height - 5) (S 12)
        $br = New-Object Drawing.SolidBrush($fill)
        $pen = New-Object Drawing.Pen($line, 2)
        $pen.DashStyle = [Drawing.Drawing2D.DashStyle]::Dash
        $g.FillPath($br, $gp); $g.DrawPath($pen, $gp)
        $br.Dispose(); $pen.Dispose(); $gp.Dispose()
        $inf = $script:info[$tag.Side]
        $flags = [Windows.Forms.TextFormatFlags]'HorizontalCenter,VerticalCenter,WordBreak'
        if (-not $inf) {
            $r = New-Object Drawing.Rectangle((S 12), (S 10), ($s.Width - (S 24)), ($s.Height - (S 52)))
            [Windows.Forms.TextRenderer]::DrawText($g, '폴더를 여기에 드롭하세요', $fontBig, $r, $cText, $flags)
            $r2 = New-Object Drawing.Rectangle((S 12), ($s.Height - (S 44)), ($s.Width - (S 24)), (S 30))
            [Windows.Forms.TextRenderer]::DrawText($g, '또는 클릭해서 폴더 선택  (' + $tag.Label + ' 런처의 설치 폴더)', $fontSmall, $r2, $cSub, [Windows.Forms.TextFormatFlags]'HorizontalCenter,VerticalCenter,SingleLine')
        } else {
            $y0 = S 12; $lh = S 26
            foreach ($ln in $inf.Lines) {
                $rr = New-Object Drawing.Rectangle((S 14), $y0, ($s.Width - (S 28)), $lh)
                [Windows.Forms.TextRenderer]::DrawText($g, $ln.Text, $fontBold, $rr, $ln.Color, [Windows.Forms.TextFormatFlags]'HorizontalCenter,VerticalCenter,SingleLine')
                $y0 += $lh
            }
            $r2 = New-Object Drawing.Rectangle((S 14), ($y0 + (S 4)), ($s.Width - (S 28)), [Math]::Max((S 24), $s.Height - $y0 - (S 10)))
            $wpt = Get-WrappedPath ([string]$inf.Text) $fontPath ($s.Width - (S 32)) 3
            [Windows.Forms.TextRenderer]::DrawText($g, $wpt, $fontPath, $r2, $cText, [Windows.Forms.TextFormatFlags]'HorizontalCenter,Top')
        }
    })
}


# ---------------------------------------------------------------- 체크박스 (Tag = @{On; Cb; Text})

function New-Check([string]$text, [bool]$on, [scriptblock]$cb, $parent) {
    $t = New-Object Windows.Forms.Panel
    $t.Cursor = 'Hand'; $t.BackColor = $cCard
    Set-DoubleBuffered $t
    $t.Tag = @{ On = $on; Cb = $cb; Text = $text }
    $t.Add_Paint({
        param($s, $e)
        $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'
        $k = $script:sc
        $en = $s.Enabled; $on = $s.Tag.On
        $g.ScaleTransform($k, $k)
        $bx = Get-RoundPath 1 6 18 18 4
        if ($on) {
            $col = if ($en) { $cAccent } else { [Drawing.Color]::FromArgb(150, 190, 225) }
            $br = New-Object Drawing.SolidBrush($col); $g.FillPath($br, $bx); $br.Dispose()
            $pen = New-Object Drawing.Pen([Drawing.Color]::White, 2)
            $pts = [Drawing.PointF[]]@((New-Object Drawing.PointF(5, 15)), (New-Object Drawing.PointF(9, 19)), (New-Object Drawing.PointF(16, 11)))
            $g.DrawLines($pen, $pts)
            $pen.Dispose()
        } else {
            $col = if ($en) { $cSub } else { [Drawing.Color]::FromArgb(190, 190, 190) }
            $pen = New-Object Drawing.Pen($col, 1.5); $g.DrawPath($pen, $bx); $pen.Dispose()
        }
        $bx.Dispose(); $g.ResetTransform()
        $x0 = [int](30 * $k)
        $fc = if ($en) { $cText } else { $cSub }
        $r = New-Object Drawing.Rectangle($x0, 0, ($s.Width - $x0), $s.Height)
        [Windows.Forms.TextRenderer]::DrawText($g, $s.Tag.Text, $fontBase, $r, $fc, [Windows.Forms.TextFormatFlags]'VerticalCenter,Left,SingleLine')
    })
    $t.Add_Click({
        param($s, $e)
        if (-not $s.Enabled) { return }
        $s.Tag.On = -not $s.Tag.On
        $s.Invalidate()
        if ($s.Tag.Cb) { & $s.Tag.Cb }
    })
    $t.Add_EnabledChanged({ param($s, $e) $s.Invalidate() })
    $parent.Controls.Add($t)
    return $t
}

# ---------------------------------------------------------------- 상태 표시 (원본/대상 박스)

function Update-Info([string]$side) {
    $p = $script:paths[$side]
    if (-not $p) { $script:info[$side] = $null; return }
    $st = Get-State $p
    if (-not $st) { $script:info[$side] = @{ Text = $p; Lines = @(@{ Text = '!  올바른 경로가 아닙니다'; Color = $cDanger }) }; return }
    $lines = @()
    $kdn = Get-ClientKind $st.Root
    if ($st.Launcher) { $lt = '✔  런처 확인됨'; if ($kdn) { $lt += ' (' + $kdn + ')' }; $lines += @{ Text = $lt; Color = $cOk } }
    elseif ($side -eq 'dst') { $lines += @{ Text = '!  런처 없음 (launcher.exe 없음)'; Color = $cDanger } }
    else { $lines += @{ Text = '–  런처 없음 (launcher.exe 없음)'; Color = $cSub } }
    if ($side -eq 'src') {
        $lk = @(Get-LinkedFixed $st.Game)
        if ($st.Exe -and $lk.Count -gt 0) { $lines += @{ Text = '✔  구성 파일 없음 · 링크 연결됨 (원본 불가)'; Color = (RGB 0 122 140) } }
        elseif ($st.Exe -and -not (Get-ClientVersion $st.Game)) { $lines += @{ Text = ('!  미확인 · 버전 정보 확인 불가 ({0})' -f (Get-VersionWhy $st.Game)); Color = $cDanger } }
        elseif ($st.Exe) { $lines += @{ Text = '✔  구성 파일 확인됨 · 링크 원본 가능'; Color = $cOk } }
        else { $lines += @{ Text = '!  클라이언트 없음'; Color = $cDanger } }
    } else {
        $lk = @(Get-LinkedFixed $st.Game)
        if ($st.Seedable) { $lines += @{ Text = '＋  클라이언트 없음 · 이식 가능'; Color = $cAccent } }
        elseif ($st.Partial) { $lines += @{ Text = '＋  클라이언트 없음 · 부분 복구 필요'; Color = $cAccent } }
        elseif ($st.Exe -and $lk.Count -gt 0) { $lines += @{ Text = '✔  구성 파일 없음 · 링크 연결됨 (추가 연결 가능)'; Color = (RGB 0 122 140) } }
        elseif ($st.Exe) { $lines += @{ Text = '✔  구성 파일 있음 · 링크 가능'; Color = $cOk } }
        else { $lines += @{ Text = '!  클라이언트 없음 · 링크 불가'; Color = $cDanger } }
    }
    if ($side -eq 'dst') {
        $script:verBlock = $false
        $vp = $script:paths.src
        if ($vp -and $st.Exe) {
            $vs = Get-State $vp
            if ($vs -and $vs.Exe) {
                $vcv = Get-LinkCompat $vs.Game $st.Game @('Paks', 'UHD')
                if ($vcv.Level -eq 'minor') {
                    $script:verBlock = $true
                    $sv1 = Get-ClientVersion $vs.Game; $dv1 = Get-ClientVersion $st.Game
                    $hint = '업데이트 필요'
                    if ($sv1 -and $dv1) { if (([version]$dv1.Content) -gt ([version]$sv1.Content)) { $hint = '원본 업데이트 필요 · 원본 런처 실행하여 업데이트' } else { $hint = '런처 실행하여 업데이트' } }
                    $lines += @{ Text = ('✖  {0} · {1}' -f ($vcv.Line -replace '^\S+\s+', ''), $hint); Color = $cDanger }
                } elseif ($vcv.Level -eq 'unknown') {
                    $script:verBlock = $true
                    if (-not (Get-ClientVersion $vs.Game)) { $lines += @{ Text = ('✖  미확인 · 원본의 버전 정보 확인 불가 ({0})' -f (Get-VersionWhy $vs.Game)); Color = $cDanger } }
                    else { $lines += @{ Text = ('✖  미확인 · 버전 정보 확인 불가 ({0})' -f (Get-VersionWhy $st.Game)); Color = $cDanger } }
                }
            }
        }
    }
    $script:info[$side] = @{ Text = $st.Root; Lines = $lines }
}

# ---------------------------------------------------------------- 옵션 카드 (연결할 폴더)

$cardOpt = New-Card
$lblOptTitle = New-Text '연결할 폴더' $fontBold $cText $cardOpt
$lblQ = New-Text '품질 리소스 선택 : 원본에 있는 리소스만 선택이 가능합니다.' $fontSmall $cSub $cardOpt
$rowCtl = @{}
foreach ($it in $Items) {
    $c = New-Check $it.Label $it.Fixed { Reset-Preview } $cardOpt
    if ($it.Fixed) { $c.Enabled = $false }
    $st = New-Text '' $fontSmall $cSub $cardOpt
    $st.TextAlign = 'MiddleLeft'; $st.AutoEllipsis = $true
    $rowCtl[$it.Key] = @{ Check = $c; Status = $st }
}
$divider = New-Object Windows.Forms.Panel
$divider.BackColor = $cBorder
$cardOpt.Controls.Add($divider)
$boxInfo = New-NoteBox $cardOpt @('런처 실행 후 [게임 복구]까지 추가로 다운받는 항목이 없으면 정상적으로 링크가 진행된 것입니다.', '대상에서 정상적으로 클라이언트 실행 및 게임 진행이 되는 것을 확인 후 [백업 삭제]로 정리하세요.') 'ⓘ' $cAccent (New-Object Drawing.Color) $null
$boxWarn = New-NoteBox $cardOpt @('원본의 연결 폴더를 지우거나 옮기면 링크가 깨집니다.', '연결 폴더는 모든 원본, 링크에서 공유됩니다. 임의로 수정하지 마세요.') '⚠' $cDanger (New-Object Drawing.Color) $null

# ---- 새 클라이언트 설정 (대상이 '런처만 있고 구성 파일 없음'일 때만 표시)
$SeedTypes = @(
    @{ Name = '공식'; Id = '50004' },
    @{ Name = '구글';        Id = '50009' },
    @{ Name = '에픽';        Id = '50003' },
    @{ Name = '스팀';        Id = '50019' }
)
$cSeedBg = [Drawing.Color]::FromArgb(246, 243, 252)
$seedBox = New-Object Windows.Forms.Panel
$seedBox.BackColor = $cCard; $seedBox.Visible = $false
Set-DoubleBuffered $seedBox
$seedBox.Add_Paint({
    param($s, $e)
    $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'
    $gp = Get-RoundPath 0.5 0.5 ($s.Width - 2) ($s.Height - 2) (S 8)
    $br = New-Object Drawing.SolidBrush($cSeedBg)
    $pen = New-Object Drawing.Pen([Drawing.Color]::FromArgb(205, 190, 232), 1)
    $g.FillPath($br, $gp); $g.DrawPath($pen, $gp); $br.Dispose(); $pen.Dispose(); $gp.Dispose()
})
$cardOpt.Controls.Add($seedBox)
$lblSeedTitle = New-Text '클라이언트 이식 설정' $fontBold ([Drawing.Color]::FromArgb(110, 66, 176)) $seedBox
# 줄 간격을 넓히기 위해 줄마다 라벨을 따로 둔다 (Label 은 줄 간격 설정이 없음)
$seedDescL = @(); $seedNoteL = @()
foreach ($tx in @('클라이언트를 런처에 설치 상태로 인식시킵니다.', '런처의 종류를 아래에서 선택하세요.')) { $x = New-Text $tx $fontSmall $cSub $seedBox; $x.BackColor = $cSeedBg; $seedDescL += $x }
foreach ($tx in @()) { $x = New-Text $tx $fontSmall $cSub $seedBox; $x.BackColor = $cSeedBg; $seedNoteL += $x }
$lblSeedTitle.BackColor = $cSeedBg
$cmbSeed = New-Object Windows.Forms.ComboBox
$cmbSeed.DropDownStyle = 'DropDownList'; $cmbSeed.Font = $fontBase; $cmbSeed.FlatStyle = 'Flat'
[void]$cmbSeed.Items.Add('클라이언트 종류 선택')
foreach ($t in $SeedTypes) { [void]$cmbSeed.Items.Add(('{0}  ·  앱 ID {1}' -f $t.Name, $t.Id)) }
$cmbSeed.SelectedIndex = 0
$cmbSeed.Visible = $false
$seedBox.Controls.Add($cmbSeed)
# 원본의 게임 기록(LocalStorage.db) 복사: 완료 임무 목록이 없으면 첫 실행 때 지난 임무 영상을 모두 받기 때문
$chkSeedDb = New-Check '원본 DB 복사 (기본값 : 선택)' $true $null $seedBox
$chkSeedDb.BackColor = $cSeedBg
$lblSeedDb = New-Text '·  원본의 게임 사용자 설정을 복사' $fontSmall $cSub $seedBox
$lblSeedDb.BackColor = $cSeedBg
$lblSeedDb2 = New-Text '·  영상 리소스 강제 다운로드 방지' $fontSmall $cSub $seedBox
$lblSeedDb2.BackColor = $cSeedBg
# 종류 선택 타일 (선택 상태는 $cmbSeed.SelectedIndex 에 보관)
$seedTiles = @()
for ($i = 1; $i -le 4; $i++) {
    $tl = New-Object Windows.Forms.Panel
    $tl.BackColor = $cSeedBg; $tl.Cursor = 'Hand'
    Set-DoubleBuffered $tl
    $tl.Tag = @{ Idx = $i }
    $tl.Add_Paint({
        param($s, $e)
        $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'
        $idx = [int]$s.Tag.Idx
        $on = ($cmbSeed.SelectedIndex -eq $idx)
        $en = $cmbSeed.Enabled
        $gp = Get-RoundPath 0.5 0.5 ($s.Width - 2) ($s.Height - 2) (S 6)
        if ($on) { $fillC = [Drawing.Color]::FromArgb(124, 77, 190); $lineC = $fillC; $c1 = [Drawing.Color]::White; $c2 = [Drawing.Color]::FromArgb(230, 220, 247) }
        else { $fillC = [Drawing.Color]::White; $lineC = [Drawing.Color]::FromArgb(205, 190, 232); $c1 = $cText; $c2 = $cSub }
        if (-not $en -and -not $on) { $c1 = [Drawing.Color]::FromArgb(150, 150, 150) }
        $br = New-Object Drawing.SolidBrush($fillC); $pen = New-Object Drawing.Pen($lineC, 1)
        $g.FillPath($br, $gp); $g.DrawPath($pen, $gp); $br.Dispose(); $pen.Dispose(); $gp.Dispose()
        $t = $script:SeedTypes[$idx - 1]
        [Windows.Forms.TextRenderer]::DrawText($g, [string]$t.Name, $fontBold, (New-Object Drawing.Rectangle(1, 1, $s.Width, ($s.Height - 1))), $c1, [Windows.Forms.TextFormatFlags]'HorizontalCenter,VerticalCenter,SingleLine,NoPadding')
    })
    $tl.Add_Click({
        param($s, $e)
        if (-not $cmbSeed.Enabled -or $script:busy) { return }
        $ix = [int]$s.Tag.Idx
        if ($script:seedPartialGame) { Invoke-SeedAppId $ix } else { $cmbSeed.SelectedIndex = $ix }
    })
    $seedBox.Controls.Add($tl)
    $seedTiles += $tl
}
$cmbSeed.Add_SelectedIndexChanged({ foreach ($t in $seedTiles) { $t.Invalidate() } })
$cmbSeed.Add_EnabledChanged({ foreach ($t in $seedTiles) { $t.Invalidate() } })
$script:launched = $false
$script:linkPending = ''
$script:seedPartialGame = ''
$script:seedFor = ''
$script:seedPending = ''
$script:seedDbAvail = $false

# ---------------------------------------------------------------- 실행 영역

$btnPrev  = New-Button '런처 실행 › 게임 복구 › 게임 실행' $false $form
$btnRun   = New-Button '링크 실행' $true $form
$btnUndo  = New-Button '되돌리기' $false $form
$btnClean = New-Button '백업 삭제' $false $form
$btnRun.Tag.Num = '1'; $btnPrev.Tag.Num = '2'; $btnClean.Tag.Num = '3'; $btnUndo.Tag.Icon = 'undo'
$btnRun.Tag.Style = 'soft'; $btnPrev.Tag.Style = 'mid'; $btnClean.Tag.Style = 'deep'; $btnUndo.Tag.Style = 'danger'
$lblCap2 = New-Object Windows.Forms.Label
$lblCap2.Text = ''; $lblCap2.Font = $fontSmall; $lblCap2.ForeColor = $cSub; $lblCap2.BackColor = $cBg
$lblCap2.TextAlign = 'MiddleCenter'
$form.Controls.Add($lblCap2)
$flowA1 = New-FlowArrow $form
$flowA2 = New-FlowArrow $form
$btnRun.Enabled = $false; $btnPrev.Enabled = $false; $btnUndo.Enabled = $false; $btnClean.Enabled = $false
$lblStatus = New-Object Windows.Forms.Label
$lblStatus.AutoSize = $false; $lblStatus.ForeColor = $cSub; $lblStatus.BackColor = $cBg; $lblStatus.TextAlign = 'MiddleLeft'
$lblStatus.Text = ''; $lblStatus.ForeColor = [Drawing.Color]::FromArgb(0, 74, 148)
$lblStatus.Add_TextChanged({ param($s, $e) $t = [string]$s.Text; if ($t -match '오류|실패') { $s.ForeColor = $cDanger } elseif ($t -match '완료') { $s.ForeColor = $cOk } else { $s.ForeColor = [Drawing.Color]::FromArgb(0, 74, 148) } })
$form.Controls.Add($lblStatus)

$cardLog = New-Card
$lblLogTitle = New-Text '진행 로그' $fontBold $cText $cardLog
$txtLog = New-Object Windows.Forms.TextBox
$txtLog.Multiline = $true; $txtLog.ReadOnly = $true; $txtLog.ScrollBars = 'Vertical'
$txtLog.BorderStyle = 'None'; $txtLog.BackColor = $cCard; $txtLog.ForeColor = $cText; $txtLog.Font = $fontPath
$txtLog.Text = '준비 완료.' + "`r`n" + '원하는 탭에서 작업을 수행해 주세요.' + "`r`n"
$cardLog.Controls.Add($txtLog)

function Log([string]$m) {
    $txtLog.AppendText($m + "`r`n")
    if ($script:logFile) { try { Add-Content -LiteralPath $script:logFile -Value $m -Encoding UTF8 } catch { } }
}
# 로그 폴더: 이 도구가 있는 폴더의 logs (만들 수 없으면 바탕 화면)
function Get-LogDir {
    $base = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }
    $d = Join-Path $base 'logs'
    try { New-Item -ItemType Directory -Force -Path $d -ErrorAction Stop | Out-Null; return $d }
    catch { return [Environment]::GetFolderPath('Desktop') }
}
function Start-LogFile([string]$tag) {
    $script:logFile = Join-Path (Get-LogDir) ('WW-ClientLink_{0}_{1}.log' -f $tag, (Get-Date -Format 'yyyyMMdd_HHmmss'))
    $script:lastLog = $script:logFile
}

# ---------------------------------------------------------------- 레이아웃

function Do-Layout {
    $FW = $form.ClientSize.Width; $FH = $form.ClientSize.Height
    $m = S 16; $gap = S 30
    $y = $m
    $cw = $FW - 2 * $m

    $topH = S 52
    $cardTop.SetBounds($m, $y, $cw, $topH)
    $tabBar.SetBounds((S 12), (S 8), (S 384), (S 36))
    $tglTop.SetBounds((S 408), (S 11), (S 150), (S 30))
    $btnLog.SetBounds(($cw - (S 16) - (S 160)), (S 8), (S 160), (S 36))
    $btnUpd.SetBounds(($cw - (S 16) - (S 160) - (S 8) - (S 130)), (S 8), (S 130), (S 36))
    $y += $topH + (S 12)

    if ($script:tab -eq 'create') {
        $colW = [int](($cw - $gap) / 2)
        $colH = S 226
        $cardSrc.SetBounds($m, $y, $colW, $colH)
        $cardDst.SetBounds(($m + $colW + $gap), $y, $colW, $colH)
        $lblArrow.SetBounds(($m + $colW), ($y + [int]($colH / 2) - (S 20)), $gap, (S 40))
        foreach ($side in 'src', 'dst') {
            $s = $sides[$side]
            $s.Btn.SetBounds(($colW - (S 16) - (S 100)), (S 12), (S 100), (S 34))
            if ($s.Scan) { $s.Scan.SetBounds(($colW - (S 16) - (S 100) - (S 8) - (S 110)), (S 12), (S 110), (S 34)) }
            $s.Title.SetBounds((S 16), (S 17), (S 54), (S 26))
            $s.Sub.SetBounds((S 16), (S 54), ($colW - (S 32)), (S 24))
            $s.Box.SetBounds((S 16), (S 84), ($colW - (S 32)), ($colH - (S 84) - (S 14)))
        }
        $y += $colH + (S 12)

        $iw = $cw - (S 32); $rowH = S 30
        $lblOptTitle.SetBounds((S 16), (S 12), $iw, (S 26))
        $yy = S 46
        $boxW = S 360; $boxX = $cw - (S 16) - $boxW
        $stX = S 330; $stW = $cw - (S 346); $ckW = S 300; $qW = $iw
        if ($seedBox.Visible) { $stX = S 270; $stW = $boxX - (S 12) - $stX; $ckW = S 250; $qW = $boxX - (S 16) - (S 8) }
        foreach ($key in 'Paks', 'Resources') {
            $rowCtl[$key].Check.SetBounds((S 16), $yy, $ckW, $rowH)
            $rowCtl[$key].Status.SetBounds($stX, $yy, $stW, $rowH)
            $yy += $rowH
        }
        $yy += (S 8)
        $lblQ.SetBounds((S 16), $yy, $qW, (S 24)); $yy += (S 30)
        foreach ($key in 'UHD', 'HD', 'SD') {
            $rowCtl[$key].Check.SetBounds((S 16), $yy, $ckW, $rowH)
            $rowCtl[$key].Status.SetBounds($stX, $yy, $stW, $rowH)
            $yy += $rowH
        }
        $sbH = $yy - (S 12)
        $seedBox.SetBounds($boxX, (S 12), $boxW, $sbH)
        $seedBox.BringToFront()
        $inW = $boxW - (S 28); $tg = S 8; $tw = [int](($inW - 3 * $tg) / 4)
        $lblSeedTitle.SetBounds((S 14), (S 10), $inW, (S 26))
        for ($i = 0; $i -lt 2; $i++) { $seedDescL[$i].SetBounds((S 14), ((S 40) + $i * (S 23)), $inW, (S 22)) }
        for ($i = 0; $i -lt 4; $i++) { $seedTiles[$i].SetBounds(((S 14) + $i * ($tw + $tg)), (S 94), $tw, (S 36)) }
        $chkSeedDb.SetBounds((S 12), (S 140), $inW, (S 28))
        $lblSeedDb.SetBounds((S 44), (S 168), ($inW - (S 30)), (S 22))
        $lblSeedDb2.SetBounds((S 44), (S 190), ($inW - (S 30)), (S 22))
        $yy += (S 10)
        $divider.SetBounds((S 16), $yy, $iw, 1)
        $yy += (S 14)
        $nbH = S 68
        $boxInfo.SetBounds((S 16), $yy, $iw, $nbH); $yy += $nbH + (S 10)
        $boxWarn.SetBounds((S 16), $yy, $iw, $nbH); $yy += $nbH
        $yy += (S 12)
        $cardOpt.SetBounds($m, $y, $cw, $yy)
        $y += $yy + (S 12)

        $bh = S 52
        $w1 = S 170; $w2 = S 310; $w3 = S 150; $wu = S 150; $fa = S 36
        $btnRun.SetBounds($m, $y, $w1, $bh)
        $flowA1.SetBounds(($m + $w1), $y, $fa, $bh)
        $btnPrev.SetBounds(($m + $w1 + $fa), $y, $w2, (S 36))
        $lblCap2.SetBounds(($m + $w1 + $fa), ($y + (S 38)), $w2, (S 18))
        $flowA2.SetBounds(($m + $w1 + $fa + $w2), $y, $fa, $bh)
        $btnClean.SetBounds(($m + $w1 + 2 * $fa + $w2), $y, $w3, $bh)
        $btnUndo.SetBounds([Math]::Max(($m + $w1 + 2 * $fa + $w2 + $w3 + (S 16)), ($m + $cw - $wu)), $y, $wu, $bh)
        $y += $bh + (S 10)
        $lblStatus.SetBounds($m, $y, $cw, (S 28))
        $y += (S 28) + (S 8)
        $logAuto = S 300
        $script:createTotal = $y + $logAuto + (S 16)
    } elseif ($script:tab -eq 'repair') {
        $logAuto = S 218      # 링크 관리 탭의 로그와 같은 높이. 결과 목록은 스크롤할 수 있다
        $bh = S 42
        $ch = [Math]::Max((S 360), ([int]$script:createTotal - (S 16) - $logAuto - $bh - (S 24) - $y))
        $cardRep.SetBounds($m, $y, $cw, $ch)
        $lblRepTitle.SetBounds((S 16), (S 12), (S 300), (S 26))
        $lblRepSub.SetBounds((S 16), (S 38), ($cw - (S 32)), (S 24))
        $rvc = $script:rv.client
        $rvc.Legend.SetBounds((S 16), (S 70), ($cw - (S 32)), (S 94))
        # 목록 위 한 줄: 개수 / 목록 추가 버튼 3개 | 정밀 점검 스위치, 점검 시작 (오른쪽부터 채움)
        $bx = $cw - (S 16)
        foreach ($p in @($btnCliScan, 82), @($tglRepFull, 256), $null, @($btnChkImp, 172), @($btnChkAdd, 82), @($btnChkFind, 82)) {
            if (-not $p) { $bx -= (S 4); $divChk.SetBounds($bx, (S 179), 1, (S 20)); $bx -= (S 12); continue }   # 두 묶음 사이의 세로선 (양쪽 간격 12)
            $bx -= (S $p[1]); $p[0].SetBounds($bx, (S 174), (S $p[1]), (S 30)); $bx -= (S 8)
        }
        $lblChkCnt.SetBounds((S 16), (S 178), [Math]::Max((S 40), ($bx - (S 16))), (S 26))
        $rvc.Scroll.SetBounds((S 16), (S 212), ($cw - (S 32)), ($ch - (S 212) - (S 14) - (S 68) - (S 10)))
        $boxRep.SetBounds((S 16), ($ch - (S 14) - (S 68)), ($cw - (S 32)), (S 68))
        Update-RepairView 'client'
        $y += $ch + (S 12)
        $btnRepRun.SetBounds($m, $y, (S 140), $bh)
        $btnRepUndo.SetBounds(($m + (S 150)), $y, (S 90), $bh)
        $btnRepDel.SetBounds(($m + (S 250)), $y, (S 130), $bh)
        $btnRepCopy.SetBounds(($m + (S 390)), $y, (S 90), $bh)
        $lblRepSum.SetBounds(($m + (S 492)), $y, ($cw - (S 492)), $bh)
        $y += $bh + (S 12)
    } else {
        # 등록된 클라이언트
        $ch = S 52
        if (Test-SlotsExpanded) { $ch = (S 46) + (S 196) + (S 14) }
        $cardClients.SetBounds($m, $y, $cw, $ch)
        $slotPanel.SetBounds(0, 0, $cw, $ch)
        $y += $ch + (S 12)
        # 링크 현황
        $gh = (S 78) + 5 * (S 56)
        $lblGridTitle.SetBounds((S 16), (S 12), (S 300), (S 26))
        $sh = Get-TextHeight $lblGridSub ($cw - (S 32))
        $lblGridSub.SetBounds((S 16), (S 38), ($cw - (S 32)), $sh)
        $gy = (S 38) + $sh + (S 10)
        $gridPanel.SetBounds((S 16), $gy, ($cw - (S 32)), $gh)
        $cardGrid.SetBounds($m, $y, $cw, ($gy + $gh + (S 14)))
        $y += $cardGrid.Height + (S 10)
        $lblSelInfo.SetBounds($m, $y, $cw, (S 34))
        $y += (S 34) + (S 10)
        $bh = S 42
        # 여섯 버튼의 폭 합계 850 + 간격 12 × 5. 창이 좁으면 폭만 비율대로 줄인다
        $bf = [Math]::Min(1.0, ($cw - 5 * (S 12)) / (S 850)); $bx = $m
        foreach ($p in @($mBtnConn, 150), @($mBtnDisc, 150), @($mBtnRef, 110), @($mBtnBroken, 140), @($mBtnClean, 120)) {
            $pw = [int][Math]::Floor((S $p[1]) * $bf); $p[0].SetBounds($bx, $y, $pw, $bh); $bx += $pw + (S 12)
        }
        $pw = [int][Math]::Floor((S 180) * $bf); $mBtnSync.SetBounds(($m + $cw - $pw), $y, $pw, $bh)
        $y += $bh + (S 6)
        $lblSum.SetBounds($m, $y, $cw, (S 28))
        $y += (S 28) + (S 8)
        $logAuto = [Math]::Max((S 150), ([int]$script:createTotal - $y - (S 16)))
    }

    $script:logTop = $y
    if ($script:autoSize) { $logH = $logAuto } else { $logH = [Math]::Max((S 90), $FH - $y - $m) }
    $cardLog.SetBounds($m, $y, $cw, $logH)
    $lblLogTitle.SetBounds((S 16), (S 12), (S 200), (S 26))
    $txtLog.SetBounds((S 16), (S 44), ($cw - (S 32)), [Math]::Max((S 40), ($logH - (S 44) - (S 14))))
}

# ---------------------------------------------------------------- 상태 갱신

function Update-Rows {
    $ss = $null; $ds = $null
    # 원본/대상 박스의 상태 문구도 매번 다시 확인 (복구 후 구성 파일이 생기는 등 외부 변화 반영)
    foreach ($sd0 in 'src', 'dst') { if ($script:paths[$sd0]) { Update-Info $sd0; $sides[$sd0].Box.Invalidate() } }
    if ($script:paths.src) { $ss = Get-State $script:paths.src }
    if ($script:paths.dst) { $ds = Get-State $script:paths.dst }
    $anyBak = $false; $anyLink = $false
    $cp = [bool]($ds -and ($ds.Seedable -or $ds.Partial))   # 이식 박스가 보이면 폭이 좁아 문구를 줄여서 표시
    foreach ($it in $Items) {
        $r = $rowCtl[$it.Key]
        $srcInfo = $null
        if ($ss) { $srcInfo = Get-LinkInfo (Join-Path $ss.Game $it.Sub) }
        $srcOk = ($srcInfo -and $srcInfo.Kind -eq 'dir')
        if (-not $it.Fixed) {
            $r.Check.Enabled = [bool]$srcOk
            if ($script:resetChecks) { $r.Check.Tag.On = ($srcOk -and $it.Key -eq 'UHD') }
            elseif (-not $srcOk) { $r.Check.Tag.On = $false }
            $r.Check.Invalidate()
        }
        $txt = ''; $col = $cSub
        if (-not $ss) { $txt = '원본 경로를 지정하세요' }
        elseif (-not $srcOk) {
            if ($srcInfo.Kind -eq 'link') { if ($cp) { $txt = '원본이 링크 상태' } else { $txt = '원본이 이미 링크입니다 (원본으로 쓸 수 없음)' } } else { $txt = '원본에 없음' }
            if ($it.Fixed) { $col = $cDanger }
        } else {
            $txt = '원본: 있음'; $col = $cOk
            if ($cp) { $txt = '원본' }
            try { $gs = Get-DirStat (Join-Path $ss.Game $it.Sub); $txt += ' (' + (Format-Size $gs.Bytes) + ')' } catch { }
        }
        if ($ds) {
            $di = Get-LinkInfo (Join-Path $ds.Game $it.Sub)
            switch ($di.Kind) {
                'none' { if ($cp) { $txt += '  ·  링크 가능' } else { $txt += '  ·  대상: 없음 → 링크 가능' } }
                'dir'  {
                    if (Test-DirEmpty (Join-Path $ds.Game $it.Sub)) { if ($cp) { $txt += '  ·  빈 폴더 → 링크 가능' } else { $txt += '  ·  대상: 빈 폴더 → 링크 가능' } }
                    else {
                        $cm = ''
                        if ($srcOk) {
                            try {
                                $dc = Get-DirCompare (Join-Path $ss.Game $it.Sub) (Join-Path $ds.Game $it.Sub)
                                if ($dc.Status -eq 'same') { $cm = '원본과 동일' } elseif ($dc.Status -eq 'subset') { $cm = '원본의 일부' } elseif ($dc.Status -eq 'differs') { $cm = '원본과 다름' }
                            } catch { }
                        }
                        if ($cp) { if ($cm) { $txt += '  ·  링크 가능 (백업 후, ' + $cm + ')' } else { $txt += '  ·  링크 가능 (백업 후)' } }
                        else { if ($cm) { $txt += '  ·  대상: 실제 폴더 (' + $cm + ') → 링크 가능 (백업 후)' } else { $txt += '  ·  대상: 실제 폴더 → 링크 가능 (백업 후)' } }
                    }
                }
                'file' { $txt += '  ·  대상: 파일이 있음 (링크 불가)'; $col = $cDanger }
                'link' {
                    $anyLink = $true
                    if ($srcOk -and ((Get-NormPath $di.Target) -ieq (Get-NormPath (Join-Path $ss.Game $it.Sub)))) { if ($cp) { $txt += '  ·  이미 연결됨' } else { $txt += '  ·  대상: 이미 연결됨' } }
                    else { if ($cp) { $txt += '  ·  재연결 가능' } else { $txt += '  ·  대상: 다른 경로로 링크됨 (재연결 가능)' } }
                }
            }
            $nb = (Get-ItemBackups $ds.Game $it).Count
            if ($nb -gt 0) { $txt += "  ·  백업 $nb 개"; $anyBak = $true }
        }
        $r.Status.Text = $txt; $r.Status.ForeColor = $col
    }
    $script:resetChecks = $false
    if ($ds -and $ds.Partial) { $script:seedPending = $ds.Root }
    $pend = [bool]($script:seedPending -and $ds -and ((Get-NormPath $ds.Root) -ieq (Get-NormPath $script:seedPending)))
    if (-not $pend) { $script:seedPending = '' }
    $lpend = [bool]($script:linkPending -and $ds -and ((Get-NormPath $ds.Root) -ieq (Get-NormPath $script:linkPending)))
    if (-not $lpend) { $script:linkPending = '' }
    $pend = ($pend -or $lpend)
    $isPart = [bool]($ds -and $ds.Partial)
    if ($isPart) { $script:seedPartialGame = $ds.Game } else { $script:seedPartialGame = '' }
    $showSeed = [bool]($ds -and ($ds.Seedable -or $ds.Partial))
    if ($showSeed -ne $seedBox.Visible) { $seedBox.Visible = $showSeed; Do-Layout }
    if ($showSeed -and $script:seedFor -ne ($ds.Root + '|' + $isPart)) {
        $script:seedFor = $ds.Root + '|' + $isPart
        if ($isPart) {
            # 이미 이식 설정이 적용된 상태: 설정 파일의 앱 ID로 종류를 표시 (변경 불가)
            $gi = 0
            try {
                $jf = Join-Path $ds.Game 'launcherDownloadConfig.json'
                if (Test-Path -LiteralPath $jf -PathType Leaf) {
                    $aid = [string](((Read-JsonText $jf).Text | ConvertFrom-Json).appId)
                    for ($k = 0; $k -lt $SeedTypes.Count; $k++) { if ([string]$SeedTypes[$k].Id -eq $aid) { $gi = $k + 1; break } }
                }
            } catch { }
            $cmbSeed.SelectedIndex = $gi
            $seedDescL[0].Text = '설정 파일과 링크가 적용되었습니다.'
            $seedDescL[1].Text = '종류를 바꾸려면 다른 항목을 누르세요.'
        } else {
            $cmbSeed.SelectedIndex = (Get-SeedGuess $ds.Root)
            $chkSeedDb.Tag.On = $true
            $seedDescL[0].Text = '클라이언트를 런처에 설치 상태로 인식시킵니다.'
            if (Get-KRKindConf $ds.Root) { $seedDescL[1].Text = '런처 설정에서 종류를 확인해 선택했습니다.' } else { $seedDescL[1].Text = '런처의 종류를 아래에서 선택하세요.' }
        }
    }
    if (-not $anyBak -and -not $pend) { $script:ok2 = $false }
    if (-not $anyBak -and -not $pend) { $script:launched = $false }
    if ($showSeed) {
        $sdb = $false; if ($ss) { $sdb = Test-Path -LiteralPath (Get-SeedDbPath $ss.Game) -PathType Leaf }
        if ($isPart) { $lblSeedDb.Text = '·  이식 설정이 이미 적용됨'; $lblSeedDb2.Text = '' }
        elseif (-not $sdb) { $lblSeedDb.Text = '·  원본에 DB 파일이 없어 복사할 수 없음'; $lblSeedDb2.Text = ''; $chkSeedDb.Tag.On = $false }
        else { $lblSeedDb.Text = '·  원본의 게임 사용자 설정을 복사'; $lblSeedDb2.Text = '·  영상 리소스 강제 다운로드 방지' }
        $script:seedDbAvail = ($sdb -and -not $isPart)
        $chkSeedDb.Enabled = ($script:seedDbAvail -and -not $script:busy)
        $chkSeedDb.Invalidate()
    }
    if (-not $script:busy) {
        $cmbSeed.Enabled = $true
        $btnRun.Enabled = [bool]($script:paths.src -and $script:paths.dst -and -not $script:verBlock)
        $btnPrev.Enabled = (($anyBak -or $pend) -and -not $script:ok2)
        if ($script:ok2) { $btnPrev.Text = '확인 완료' } elseif ($script:launched) { $btnPrev.Text = '게임 복구 · 게임 실행 확인 완료' } else { $btnPrev.Text = '런처 실행 › 게임 복구 › 게임 실행' }
        $btnPrev.Invalidate()
        if (-not $btnPrev.Enabled) { $lblCap2.Text = '' } elseif ($script:launched) { $lblCap2.Text = '( 런처에서 진행 후 정상이면 눌러주세요 )' } else { $lblCap2.Text = '( 눌러서 대상 런처를 실행합니다 )' }
        $btnClean.Enabled = ($anyBak -and $script:ok2)
        $btnUndo.Enabled = (@($script:undoStack).Count -gt 0)
    }
}

function Reset-Preview { }   # (이전 [미리보기] 단계의 잔재: 지금은 할 일 없음)

function Set-Side([string]$side, [string]$p) {
    if ($script:busy -or [string]::IsNullOrWhiteSpace($p)) { return }
    $p = $p.Trim().Trim('"')
    if (Test-Path -LiteralPath $p -PathType Leaf) { $p = Split-Path $p -Parent }
    $script:paths[$side] = $p
    $script:cmpCache = @{}
    if ($side -eq 'src') { $script:resetChecks = $true } else { $script:launched = $false; $script:ok2 = $false }
    Update-Info $side
    $sides[$side].Box.Invalidate()
    Update-Rows
    Reset-Preview
    $lblStatus.Text = '준비되면 [링크 실행]을 눌러 주세요.'
    if ($side -eq 'dst') {
        $st = Get-State $p
        if ($st -and $st.Seedable) {
            $m = "대상 런처에는 클라이언트 파일이 없습니다.`r`n원본 클라이언트를 기반으로 이식·링크할 수 있습니다."
            if (-not $script:paths.src) { $m += "`r`n`r`n(원본 경로를 먼저 지정해 주세요.)" }
            [void][WWCLMsg]::Show($m, '클라이언트 이식 설정', 'OK', 'Information')
        }
    }
}

function Set-Busy([bool]$b) {
    $script:busy = $b
    foreach ($c in @($btnPrev, $btnRun, $btnUndo, $btnClean)) { $c.Enabled = -not $b }
    foreach ($side in 'src', 'dst') { $sides[$side].Btn.Enabled = -not $b }
    $cmbSeed.Enabled = -not $b
    if ($b) { $chkSeedDb.Enabled = $false }
    foreach ($it in $Items) { if (-not $it.Fixed) { if ($b) { $rowCtl[$it.Key].Check.Enabled = $false } } }
    if (-not $b) { $script:cmpCache = @{}; Update-Rows }
    foreach ($c in @($mBtnConn, $mBtnDisc, $mBtnRef, $mBtnBroken, $mBtnClean, $mBtnSync)) { if ($b) { $c.Enabled = $false } }
    if (-not $b) { $mBtnRef.Enabled = $true; $mBtnSync.Enabled = $true; if ($script:grid) { Update-ManageUi } }
}

function Get-SelectedKeys { @($Items | Where-Object { $rowCtl[$_.Key].Check.Tag.On } | ForEach-Object { $_.Key }) }
function Get-Sig { '{0}|{1}|{2}' -f (Get-Game $script:paths.src), (Get-Game $script:paths.dst), ((Get-SelectedKeys) -join ',') }

function Test-SymlinkAbility {
    $base = Join-Path $env:TEMP ('wuwa_symtest_' + [guid]::NewGuid().ToString('N'))
    $d = $base + '_dir'; $l = $base + '_lnk'
    $ok = $false
    try {
        New-Item -ItemType Directory -Path $d -ErrorAction Stop | Out-Null
        New-Item -ItemType SymbolicLink -Path $l -Target $d -ErrorAction Stop | Out-Null
        $ok = $true
    } catch { $ok = $false }
    finally {
        try { if (Test-Path -LiteralPath $l) { [IO.Directory]::Delete($l) } } catch { }
        try { if (Test-Path -LiteralPath $d) { [IO.Directory]::Delete($d) } } catch { }
    }
    return $ok
}

# ---------------------------------------------------------------- 드롭 / 폴더 찾기 연결 (이식 도구와 동일)

# 끌어다 놓기 연결. $work 는 (놓은 경로 목록, $arg) 를 받는다
$script:drops = @()
function Add-FileDrop($ctl, [scriptblock]$work, $arg = $null) {
    $d = New-Object WWCLFileDrop($ctl)
    $d.Tag = @{ Work = $work; Arg = $arg }
    $d.add_Dropped({ param($s, $e) if ($script:busy) { return }; $form.Activate(); & $s.Tag.Work @($s.Files) $s.Tag.Arg })
    $script:drops += $d
}
# 파일을 놓으면 그 파일이 있는 폴더로 바꾼다
function Get-DropFolders($files) { return @($files | ForEach-Object { $p = [string]$_; if (Test-Path -LiteralPath $p -PathType Leaf) { $p = Split-Path $p -Parent }; $p } | Select-Object -Unique) }

foreach ($side in 'src', 'dst') {
    $box = $sides[$side].Box
    # 박스 밖(카드 영역)에 떨어뜨려도 받기
    foreach ($c in $box, $sides[$side].Card) { Add-FileDrop $c { param($f, $a) Set-Side $a ([string]$f[0]) } $side }
    # 클릭하면 폴더 선택
    $box.Add_Click({ param($s, $e) Invoke-Browse $s.Tag.Side })
    $sides[$side].Btn.Name = $side
    $sides[$side].Btn.Add_Click({ param($s, $e) Invoke-Browse $s.Name })
}

function Invoke-Browse([string]$side) {
    if ($script:busy) { return }
    $label = if ($side -eq 'src') { '원본' } else { '대상' }
    $init = $script:paths[$side]
    if ($init -and -not (Test-Path -LiteralPath $init -PathType Container)) { $init = Split-Path $init -Parent }
    try { $r = [WWCLFolderPicker]::Pick($form.Handle, "$label 폴더 선택 (명조 설치 폴더 또는 Wuthering Waves Game)", $init) }
    catch { $r = $null; Log ('폴더 선택 창 오류: ' + $_.Exception.Message) }
    if ($r) { Set-Side $side $r }
}

$btnLog.Add_Click({
    if ($script:lastLog -and (Test-Path -LiteralPath $script:lastLog)) { Start-Process explorer.exe -ArgumentList ('/select,"' + $script:lastLog + '"') }
    else { Start-Process explorer.exe -ArgumentList ('"' + (Get-LogDir) + '"') }
})


# ---------------------------------------------------------------- 안전 검사

function Test-Safety([bool]$needSymlink) {
    $ss = Get-State $script:paths.src; $ds = Get-State $script:paths.dst
    if (-not $ss -or -not $ds) { return '원본과 대상 경로를 모두 지정해 주세요.' }
    $keys = @(Get-SelectedKeys)
    if ($keys.Count -eq 0) { return '연결할 폴더를 하나 이상 선택해 주세요.' }
    $seed = [bool]$ds.Seedable
    if ($seed) {
        if ($cmbSeed.SelectedIndex -lt 1) { return '클라이언트 종류(공식 / 구글 / 에픽 / 스팀)를 선택해 주세요.' }
        $nq = @($keys | Where-Object { -not (Get-ItemByKey $_).Fixed }).Count
        if ($nq -eq 0) { return '품질 리소스(UHD / HD / SD)를 하나 이상 선택해 주세요. 클라이언트 이식 설정에는 최소 하나가 필요합니다.' }
        if ($ss.Exe) {
            $sp = Get-SeedSpec $ss.Game $ds.Game $keys ([string]$SeedTypes[$cmbSeed.SelectedIndex - 1].Id)
            if ($sp.Error) { return $sp.Error }
        }
    }
    return (Test-LinkSafety $ss @(@{ Name = ''; Path = $ds.Root; Ds = $ds; Keys = $keys; Plan = $null; Seed = $seed }) $needSymlink)
}

# ---------------------------------------------------------------- 클라이언트 이식 설정 (런처 구성 파일 만들기)

# 경로·등록 이름으로 클라이언트 종류 추측 (콤보 인덱스: 0 = 선택 안 함, 1 쿠로 · 2 구글 · 3 에픽 · 4 스팀)
function Get-SeedGuess([string]$root) {
    $n = Get-NormPath $root
    $kc = Get-KRKindConf $root
    for ($ki = 0; $ki -lt $script:KRKinds.Count; $ki++) { if ($script:KRKinds[$ki].Name -eq $kc) { return ($ki + 1) } }
    $kd0 = Get-ClientKind $root
    for ($ki = 0; $ki -lt $script:KRKinds.Count; $ki++) { if ($script:KRKinds[$ki].Name -eq $kd0) { return ($ki + 1) } }
    foreach ($c in $script:clients) {
        if ((Get-NormPath $c.Path) -ieq $n) {
            $nm = [string]$c.Name
            if ($nm -match '구글|google') { return 2 }
            if ($nm -match '에픽|epic') { return 3 }
            if ($nm -match '스팀|steam') { return 4 }
            if ($nm -match '쿠로|공식|kuro') { return 1 }
        }
    }
    if ($n -match 'epic') { return 3 }
    if ($n -match 'steam') { return 4 }
    if ($n -match 'google|구글') { return 2 }
    return 0
}

# 원본 설정에서 대상에 만들 파일 내용을 계산. 반환: @{ Error; Version; Files = @(@{ Path; Text; Name }) }
function Get-SeedSpec([string]$srcGame, [string]$dstGame, [string[]]$keys, [string]$appId) {
    $r = @{ Error = $null; Version = $null; Files = @() }
    if ($appId -notmatch '^\d+$') { $r.Error = '앱 ID가 올바르지 않습니다.'; return $r }
    $f = Join-Path $srcGame 'launcherDownloadConfig.json'
    if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { $r.Error = "원본에 launcherDownloadConfig.json이 없습니다:`r`n" + $f; return $r }
    try { $j = (Read-JsonText $f).Text | ConvertFrom-Json } catch { $r.Error = "원본 launcherDownloadConfig.json을 읽을 수 없습니다:`r`n" + $f; return $r }
    $base = [string]$j.version
    # 최상위 version 은 빈칸인 설정이 정상으로 존재한다(에픽 등). 빈칸은 그대로 대상에 옮기고, 값이 있는데 형식이 다를 때만 막는다.
    if ($base -ne '' -and $base -notmatch '^\d+\.\d+(\.\d+)?$') { $r.Error = '원본 설정 파일의 version 값을 확인할 수 없습니다.'; return $r }
    $bj = @(); $packs = [ordered]@{}; $max = $null
    foreach ($q in 'UHD', 'HD', 'SD') {
        if ($keys -notcontains $q) { continue }
        $b = $null; if ($j.bundles) { $b = $j.bundles.PSObject.Properties[$q] }
        if (-not $b) { $r.Error = "원본 설정 파일에 $q 번들 정보가 없어 $q 를 설정할 수 없습니다. 해당 품질 체크를 해제하세요."; return $r }
        $v = [string]$b.Value.version
        if ($v -notmatch '^\d+\.\d+(\.\d+)?$') { $r.Error = "원본 설정 파일의 $q 번들 버전을 확인할 수 없습니다."; return $r }
        $rp = @(); foreach ($x in @($b.Value.resourcePacks)) { if ([string]$x -match '^[A-Za-z0-9_]+$') { $rp += [string]$x } }
        if ($rp.Count -eq 0) { $rp = @('common', $q.ToLowerInvariant()) }
        $bj += ('"{0}":{{"version":"{1}","state":"","resourcePacks":[{2}]}}' -f $q, $v, (($rp | ForEach-Object { '"' + $_ + '"' }) -join ','))
        foreach ($x in $rp) { if (-not $packs.Contains($x)) { $packs[$x] = $v } }
        if (-not $max -or ([version]$v) -gt ([version]$max)) { $max = $v }
    }
    if ($bj.Count -eq 0) { $r.Error = '품질 리소스를 하나 이상 선택해 주세요.'; return $r }
    $r.Version = $max
    $text = '{{"appId":"{0}","version":"{1}","state":"","bundles":{{{2}}}}}' -f $appId, $base, ($bj -join ',')
    $r.Files += @{ Path = (Join-Path $dstGame 'launcherDownloadConfig.json'); Text = $text; Name = 'launcherDownloadConfig.json' }
    foreach ($pk in @($packs.Keys)) {
        $pv = [string]$packs[$pk]
        $pf = Join-Path $srcGame ('launcherDownloadConfig\' + $pk + '.json')
        if (Test-Path -LiteralPath $pf -PathType Leaf) {
            try { $sv = [string]((Read-JsonText $pf).Text | ConvertFrom-Json).version; if ($sv -match '^\d+\.\d+(\.\d+)?$') { $pv = $sv } } catch { }
        }
        $r.Files += @{ Path = (Join-Path $dstGame ('launcherDownloadConfig\' + $pk + '.json')); Text = ('{{"packName":"{0}","version":"{1}"}}' -f $pk, $pv); Name = ($pk + '.json') }
    }
    foreach ($fl in $r.Files) { if (Test-Path -LiteralPath $fl.Path) { $r.Error = "대상에 이미 설정 파일이 있습니다:`r`n" + $fl.Path; return $r } }
    return $r
}

# 설정 파일 쓰기. 반환: 만든 파일 경로 배열 (실패하면 예외; 이미 만든 것은 호출한 쪽이 되돌림 대상으로 기록)
function Write-SeedFiles($spec, $created) {
    foreach ($fl in $spec.Files) {
        $dir = Split-Path $fl.Path -Parent
        if (-not (Test-Path -LiteralPath $dir -PathType Container)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
        Write-JsonText $fl.Path $fl.Text $false
        $created.Add($fl.Path) | Out-Null
    }
}

# 게임 기록 파일 경로 (클라이언트별 설정·완료 임무 목록. 없으면 첫 실행 때 지난 임무 영상을 모두 받음)
function Get-SeedDbPath([string]$game) { return (Join-Path $game 'Client\Saved\LocalStorage\LocalStorage.db') }

# 원본의 게임 기록을 대상에 복사 (.db 한 개만, journal 은 복사하지 않음). 대상에 이미 있으면 건드리지 않음
function Copy-SeedDb([string]$srcGame, [string]$dstGame, $created) {
    $sf = Get-SeedDbPath $srcGame; $df = Get-SeedDbPath $dstGame
    if (-not (Test-Path -LiteralPath $sf -PathType Leaf)) { throw ('원본에 DB 파일이 없습니다: ' + $sf) }
    if (Test-Path -LiteralPath $df) { Log ('  [건너뜀] 대상에 DB 파일이 이미 있습니다: ' + $df); return }
    $dir = Split-Path $df -Parent
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    Copy-Item -LiteralPath $sf -Destination $df -ErrorAction Stop
    $null = $created.Add($df)
    Log ('  [DB 복사] ' + $sf + ' → ' + $df)
}

# 부분 복구 필요(이식 미완료) 상태에서 클라이언트 종류(앱 ID) 변경: 설정 파일의 appId 값만 수정 (되돌리기 가능)
function Invoke-SeedAppId([int]$idx) {
    $ds = Get-State $script:paths.dst
    if (-not $ds -or -not $ds.Partial) { return }
    $jf = Join-Path $ds.Game 'launcherDownloadConfig.json'
    if (-not (Test-Path -LiteralPath $jf -PathType Leaf)) { Show-Warn ("설정 파일을 찾을 수 없습니다:`r`n" + $jf); return }
    $new = $SeedTypes[$idx - 1]
    $t = Read-JsonText $jf
    $m = [regex]::Match($t.Text, '("appId"\s*:\s*")([^"]*)(")')
    if (-not $m.Success) { Show-Warn '설정 파일에서 appId 항목을 찾지 못했습니다. 수정하지 않았습니다.'; return }
    $oldId = $m.Groups[2].Value
    if ($oldId -eq [string]$new.Id) { $cmbSeed.SelectedIndex = $idx; return }
    $oldName = $oldId
    foreach ($x in $SeedTypes) { if ([string]$x.Id -eq $oldId) { $oldName = ('{0} ({1})' -f $x.Name, $x.Id); break } }
    $run = Get-RunningConflicts @($ds.Game)
    if ($run.Count -gt 0) { Show-Warn ("런처(트레이 포함)가 실행 중입니다. 완전히 종료한 뒤 다시 시도하세요:`r`n" + ($run -join ', ')); return }
    $ans = [WWCLMsg]::Show(("클라이언트 종류를 변경할까요?`r`n`r`n{0} → {1} (앱 ID {2})`r`n`r`n대상 설정 파일(launcherDownloadConfig.json)의 앱 ID만 수정합니다." -f $oldName, $new.Name, $new.Id), '클라이언트 종류 변경', 'YesNo', 'Question', 'Button2')
    if ($ans -ne 'Yes') { return }
    try {
        $g = $m.Groups[2]
        $nt = $t.Text.Substring(0, $g.Index) + [string]$new.Id + $t.Text.Substring($g.Index + $g.Length)
        Write-JsonText $jf $nt $t.Bom
        Log ('[클라이언트 종류 변경] {0} → {1} (앱 ID {2})  {3}' -f $oldName, $new.Name, $new.Id, $jf)
        $script:undoStack = @($script:undoStack) + [pscustomobject]@{ Type = 'appid'; Time = (Get-Date); Game = $ds.Game; File = $jf; OldText = $t.Text; NewText = $nt; Bom = $t.Bom; Desc = ('{0} → {1}' -f $oldName, $new.Name) }
        $cmbSeed.SelectedIndex = $idx
        Update-Rows
        $lblStatus.Text = '클라이언트 종류를 변경했습니다.'
    } catch { Show-Warn ("변경하지 못했습니다:`r`n" + $_.Exception.Message) }
}

# ---------------------------------------------------------------- 번들 보강 (이미 있는 설정 파일에 빠진 품질 번들 추가)

# 원본 설정의 번들 한 개: @{ Version; Packs; Json } (없거나 읽을 수 없으면 $null)
function Get-SrcBundle([string]$srcGame, [string]$q) {
    $f = Join-Path $srcGame 'launcherDownloadConfig.json'
    try { $j = (Read-JsonText $f).Text | ConvertFrom-Json } catch { return $null }
    $b = $null; if ($j.bundles) { $b = $j.bundles.PSObject.Properties[$q] }
    if (-not $b) { return $null }
    $v = [string]$b.Value.version
    if ($v -notmatch '^\d+\.\d+(\.\d+)?$') { return $null }
    $rp = @(); foreach ($x in @($b.Value.resourcePacks)) { if ([string]$x -match '^[A-Za-z0-9_]+$') { $rp += [string]$x } }
    if ($rp.Count -eq 0) { $rp = @('common', $q.ToLowerInvariant()) }
    $js = '"{0}":{{"version":"{1}","state":"","resourcePacks":[{2}]}}' -f $q, $v, (($rp | ForEach-Object { '"' + $_ + '"' }) -join ',')
    return @{ Version = $v; Packs = $rp; Json = $js }
}

# JSON 텍스트의 "bundles" 객체 끝에 항목을 추가 (원래 서식은 그대로 두고 문자열만 삽입). 실패하면 $null
function Add-BundleToText([string]$text, [string]$entryJson) {
    $m = [regex]::Match($text, '"bundles"\s*:\s*\{')
    if (-not $m.Success) { return $null }
    $i = $m.Index + $m.Length; $depth = 1; $inStr = $false; $end = -1
    for ($k = $i; $k -lt $text.Length; $k++) {
        $c = $text[$k]
        if ($inStr) { if ($c -eq [char]92) { $k++ } elseif ($c -eq [char]34) { $inStr = $false }; continue }
        if ($c -eq [char]34) { $inStr = $true }
        elseif ($c -eq [char]123) { $depth++ }
        elseif ($c -eq [char]125) { $depth--; if ($depth -eq 0) { $end = $k; break } }
    }
    if ($end -lt 0) { return $null }
    $inner = $text.Substring($i, $end - $i)
    $sep = ''; if ($inner.Trim() -ne '') { $sep = ',' }
    $ins = $i + $inner.TrimEnd().Length
    return $text.Substring(0, $ins) + $sep + $entryJson + $text.Substring($ins)
}

# 대상 설정 파일에 빠진 품질 번들 계산. 반환: @{ Error; Edits = @(@{File;Old;New;Bom}); Files = @(@{Path;Text}); Lines }
function Get-BundlePlan([string]$srcGame, [string]$dstGame, [string[]]$keys) {
    $r = @{ Error = $null; Edits = @(); Files = @(); Lines = @() }
    $f = Join-Path $dstGame 'launcherDownloadConfig.json'
    if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { return $r }
    try { $t = Read-JsonText $f; $dj = $t.Text | ConvertFrom-Json } catch { $r.Error = "대상 launcherDownloadConfig.json을 읽을 수 없습니다:`r`n" + $f; return $r }
    $text = $t.Text; $changed = $false; $names = @()
    foreach ($q in 'UHD', 'HD', 'SD') {
        if ($keys -notcontains $q) { continue }
        $has = $false; if ($dj.bundles -and $dj.bundles.PSObject.Properties[$q]) { $has = $true }
        if ($has) { continue }
        $sb = Get-SrcBundle $srcGame $q
        if (-not $sb) { $r.Error = "원본 설정 파일에 $q 번들 정보가 없어 대상 설정에 추가할 수 없습니다."; return $r }
        $nt = Add-BundleToText $text $sb.Json
        if (-not $nt) { $r.Error = "대상 설정 파일에 $q 번들을 추가하지 못했습니다 (bundles 항목을 찾지 못함)."; return $r }
        $text = $nt; $changed = $true; $names += $q
        foreach ($pk in $sb.Packs) {
            $pf = Join-Path $dstGame ('launcherDownloadConfig\' + $pk + '.json')
            if ((Test-Path -LiteralPath $pf -PathType Leaf) -or ($r.Files | Where-Object { $_.Path -ieq $pf })) { continue }
            $pv = $sb.Version
            $sf = Join-Path $srcGame ('launcherDownloadConfig\' + $pk + '.json')
            if (Test-Path -LiteralPath $sf -PathType Leaf) {
                try { $x = [string]((Read-JsonText $sf).Text | ConvertFrom-Json).version; if ($x -match '^\d+\.\d+(\.\d+)?$') { $pv = $x } } catch { }
            }
            $r.Files += @{ Path = $pf; Text = ('{{"packName":"{0}","version":"{1}"}}' -f $pk, $pv); Name = ($pk + '.json') }
        }
    }
    if ($changed) {
        $r.Edits += @{ File = $f; Old = $t.Text; New = $text; Bom = $t.Bom }
        $fl = @('launcherDownloadConfig.json') + @($r.Files | ForEach-Object { $_.Name })
        $r.Lines += ('  - 대상 설정에 {0} 번들 추가 ({1})' -f ($names -join ', '), ($fl -join ', '))
    }
    return $r
}

# 번들 계획 적용. $created: 새로 만든 파일 경로 목록(ArrayList), $edited: 수정한 설정 기록(ArrayList)
function Invoke-BundlePlan($plan, $created, $edited) {
    foreach ($fl in $plan.Files) {
        $step = '폴더 확인'
        try {
            $dir = Split-Path $fl.Path -Parent
            if (-not (Test-Path -LiteralPath $dir -PathType Container)) { $null = New-Item -ItemType Directory -Force -Path $dir }
            $step = '파일 쓰기'
            Write-JsonText $fl.Path $fl.Text $false
            $step = '기록'
            if ($null -ne $created) { $null = $created.Add([string]$fl.Path) }
            Log ('  [설정 파일 생성] ' + $fl.Path)
        } catch { throw ('{0} 단계 ({1}): {2}' -f $fl.Name, $step, $_.Exception.Message) }
    }
    foreach ($ed in $plan.Edits) {
        $step = '파일 쓰기'
        try {
            Write-JsonText $ed.File $ed.New $ed.Bom
            $step = '기록'
            if ($null -ne $edited) { $null = $edited.Add([pscustomobject]@{ File = $ed.File; Old = $ed.Old; New = $ed.New; Bom = $ed.Bom }) }
            Log ('  [설정 파일 수정] ' + $ed.File + ' (번들 추가)')
        } catch { throw ('launcherDownloadConfig.json 수정 단계 ({0}): {1}' -f $step, $_.Exception.Message) }
    }
}

# JSON 텍스트의 "bundles" 안에서 항목(UHD/HD/SD)을 제거 (원래 서식은 그대로). 없으면 $null
function Remove-BundleFromText([string]$text, [string]$name) {
    $m = [regex]::Match($text, '"bundles"\s*:\s*\{')
    if (-not $m.Success) { return $null }
    # bundles 객체의 바로 아래 속성(깊이 1)에서만 이름을 찾는다 (하위 객체 안의 같은 이름은 무시)
    $bs = $m.Index + $m.Length; $bd = 1; $bin = $false; $ks = -1; $i = -1
    for ($q = $bs; $q -lt $text.Length; $q++) {
        $ch = $text[$q]
        if ($bin) { if ($ch -eq [char]92) { $q++ } elseif ($ch -eq [char]34) { $bin = $false }; continue }
        if ($ch -eq [char]34) {
            if ($bd -eq 1) {
                $qe = $text.IndexOf([char]34, $q + 1)
                while ($qe -gt 0 -and $text[$qe - 1] -eq [char]92) { $qe = $text.IndexOf([char]34, $qe + 1) }
                if ($qe -gt 0 -and $text.Substring($q + 1, $qe - $q - 1) -ceq $name) {
                    $km = [regex]::Match($text.Substring($qe + 1), '^\s*:\s*\{')
                    if ($km.Success) { $ks = $q; $i = $qe + 1 + $km.Length; break }
                }
            }
            $bin = $true
        }
        elseif ($ch -eq [char]123) { $bd++ }
        elseif ($ch -eq [char]125) { $bd--; if ($bd -eq 0) { break } }
    }
    if ($ks -lt 0) { return $null }
    $depth = 1; $inStr = $false; $end = -1
    for ($k = $i; $k -lt $text.Length; $k++) {
        $c = $text[$k]
        if ($inStr) { if ($c -eq [char]92) { $k++ } elseif ($c -eq [char]34) { $inStr = $false }; continue }
        if ($c -eq [char]34) { $inStr = $true }
        elseif ($c -eq [char]123) { $depth++ }
        elseif ($c -eq [char]125) { $depth--; if ($depth -eq 0) { $end = $k; break } }
    }
    if ($end -lt 0) { return $null }
    $before = $text.Substring(0, $ks); $after = $text.Substring($end + 1)
    $bt = $before.TrimEnd()
    if ($bt.EndsWith(',')) { $before = $bt.Substring(0, $bt.Length - 1) + $before.Substring($bt.Length) }
    else { $at = $after.TrimStart(); if ($at.StartsWith(',')) { $after = $at.Substring(1) } }
    return $before + $after
}

# 해제 후 비게 되는 품질 폴더(UHD/HD/SD)의 번들을 대상 설정에서 제거하는 계획.
#  반환: @{ Error; Edits; Renames = @(@{From;To}); Lines; Skipped }
function Get-BundleRemovePlan([string]$dstGame, [string[]]$names) {
    $r = @{ Error = $null; Edits = @(); Renames = @(); Lines = @(); Skipped = @() }
    $f = Join-Path $dstGame 'launcherDownloadConfig.json'
    if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { return $r }
    try { $t = Read-JsonText $f; $dj = $t.Text | ConvertFrom-Json } catch { $r.Error = "대상 launcherDownloadConfig.json을 읽을 수 없습니다:`r`n" + $f; return $r }
    if (-not $dj.bundles) { return $r }
    $remain = @($dj.bundles.PSObject.Properties | ForEach-Object { $_.Name })
    $text = $t.Text; $removed = @()
    foreach ($q in 'UHD', 'HD', 'SD') {
        if ($names -notcontains $q -or $remain -notcontains $q) { continue }
        $nt = Remove-BundleFromText $text $q
        if (-not $nt) { $r.Skipped += $q; continue }
        $text = $nt; $remain = @($remain | Where-Object { $_ -ne $q }); $removed += $q
    }
    if ($removed.Count -eq 0) { return $r }
    $keepPacks = @()
    foreach ($b in $dj.bundles.PSObject.Properties) { if ($remain -contains $b.Name) { $keepPacks += @($b.Value.resourcePacks) } }
    $files = @()
    foreach ($q in $removed) {
        foreach ($pk in @($dj.bundles.PSObject.Properties[$q].Value.resourcePacks)) {
            if ($keepPacks -contains $pk -or [string]$pk -ieq 'common') { continue }   # 공통 팩(common)은 번들이 모두 없어져도 남김
            $pf = Join-Path $dstGame ('launcherDownloadConfig\' + $pk + '.json')
            if ((Test-Path -LiteralPath $pf -PathType Leaf) -and -not ($files -contains $pf)) { $files += $pf }
        }
    }
    foreach ($pf in $files) { $r.Renames += @{ From = $pf } }
    $r.Edits += @{ File = $f; Old = $t.Text; New = $text; Bom = $t.Bom }
    $fl = @('launcherDownloadConfig.json') + @($files | ForEach-Object { Split-Path $_ -Leaf })
    $r.Lines += ('  - 대상 설정에서 {0} 번들 제거 ({1}, 팩 파일 삭제)' -f ($removed -join ', '), ($fl -join ', '))
    return $r
}

function Invoke-BundleRemove($plan) {
    foreach ($ed in $plan.Edits) {
        try { Write-JsonText $ed.File $ed.New $ed.Bom; Log ('  [설정 파일 수정] ' + $ed.File + ' (번들 제거)') }
        catch { throw ('launcherDownloadConfig.json 수정 단계: ' + $_.Exception.Message) }
    }
    foreach ($rn in $plan.Renames) {
        try {
            $old = ''; try { $old = (Get-Content -LiteralPath $rn.From -Raw -Encoding UTF8).Trim() } catch { }
            [IO.File]::Delete($rn.From)
            Log ('  [설정 파일 삭제] ' + $rn.From + '  (내용: ' + $old + ')')
        } catch { throw ((Split-Path $rn.From -Leaf) + ' 삭제 단계: ' + $_.Exception.Message) }
    }
}

# 링크 확인 팝업용: 대상의 실제 폴더가 원본과 다를 때의 경고 줄 (없으면 빈 배열)
function Get-DiffWarnLines($plan, $ssGame, $dsGame) {
    $out = @(); $warn = @(); $n = 0
    foreach ($a in @($plan)) {
        if ($a.Kind -ne 'backup+link') { continue }
        $dc = Get-DirCompare $a.Src $a.Dst
        if ($dc.Status -eq 'differs') { $warn += $a.Sub; $n += $dc.Diff }
    }
    if ($warn.Count -eq 0) { return $out }
    $out += ('[주의] 대상의 {0} 폴더가 원본과 다릅니다 (원본에 없거나 크기가 다른 파일 {1}개).' -f ($warn -join ', '), $n)
    $out += '원본이 최신 버전이라면 기존 폴더는 _backup 으로 보관되며, 링크 확인 후 [백업 삭제]로 지우는 것을 권장합니다.'
    $sv = Get-ClientVersion $ssGame; $dv = Get-ClientVersion $dsGame
    if ($sv -and $dv -and ([version]$dv.Content) -gt ([version]$sv.Content)) { $out += ('대상 버전({0})이 원본({1})보다 높습니다. 원본을 먼저 업데이트하는 것을 권장합니다.' -f $dv.Content, $sv.Content) }
    return $out
}

# 링크 전 공통 안전 검사 ([링크 생성] 탭과 [링크 관리] 탭이 함께 사용). 문제가 있으면 안내 문구, 없으면 $null
#  $targets = @(@{ Name; Path; Ds; Keys; Plan })  Name 이 비어 있으면 안내 문구 앞에 [이름]을 붙이지 않음, Plan 이 없으면 여기서 만듦
function Test-LinkSafety($ss, $targets, [bool]$needSymlink, [bool]$allowLower = $false) {
    if (-not $ss -or -not $ss.Exe) {
        $g = ''; if ($ss) { $g = "`r`n" + $ss.Game }
        return ("원본에 클라이언트가 없습니다 (Wuthering Waves Game\Wuthering Waves.exe 확인 불가):" + $g)
    }
    $games = @($ss.Game)
    foreach ($t in $targets) {
        $ds = $t.Ds
        $pre = ''; if ($t.Name) { $pre = '[' + $t.Name + '] ' }
        if (-not $ds) { return ($pre + "대상 폴더를 확인할 수 없습니다:`r`n" + $t.Path) }
        if (-not $ds.Launcher) { return ($pre + "대상 경로에 launcher.exe가 없습니다. 대상 런처의 설치 폴더를 지정하세요:`r`n" + $ds.Root) }
        if (-not $ds.Exe -and -not $t.Seed -and $ds.Partial) { return ($pre + "대상은 클라이언트가 일부만 있는 '부분 복구 필요' 상태입니다. 대상 런처에서 [게임 복구]를 마친 뒤 진행하세요:`r`n" + $ds.Game) }
        if (-not $ds.Exe -and -not $t.Seed) { return ($pre + "대상에 클라이언트가 없어 링크할 수 없습니다. 먼저 클라이언트를 설치(또는 이식)하세요:`r`n" + $ds.Game) }
        if ($ss.Game -ieq $ds.Game) { return ($pre + '원본과 대상이 같습니다.') }
        if (Test-Nested $ss.Game $ds.Game) { return ($pre + '원본과 대상이 서로 포함 관계입니다.') }
        foreach ($g in $games) { if ($g -ine $ss.Game -and (($g -ieq $ds.Game) -or (Test-Nested $g $ds.Game))) { return ($pre + '다른 대상과 같거나 서로 포함 관계입니다.') } }
        if (-not $t.Seed) {
            $cv = Get-LinkCompat $ss.Game $ds.Game $t.Keys
            if ($cv.Level -eq 'minor') {
                # 링크 관리: 대상이 원본보다 낮은 버전이면 허용 (링크 후 '동기화 필요' 상태가 되어 [업데이트 후 동기화]로 맞춤)
                $lowerOk = $false
                if ($allowLower) {
                    $sv0 = Get-ClientVersion $ss.Game; $dv0 = Get-ClientVersion $ds.Game
                    if ($sv0 -and $dv0 -and (([version]$dv0.Content) -lt ([version]$sv0.Content))) { $lowerOk = $true }
                }
                if (-not $lowerOk) { return ($pre + $cv.Block) }
            }
            if ($cv.Level -eq 'unknown') {
                if (-not (Get-ClientVersion $ss.Game)) { return ($pre + ("원본의 버전 정보를 확인할 수 없습니다 ({0}).`r`n`r`n확인할 파일:`r`n" -f (Get-VersionWhy $ss.Game)) + (Join-Path $ss.Game 'launcherDownloadConfig.json')) }
                return ($pre + ("대상의 버전 정보를 확인할 수 없습니다 ({0}).`r`n`r`n확인할 파일:`r`n" -f (Get-VersionWhy $ds.Game)) + (Join-Path $ds.Game 'launcherDownloadConfig.json'))
            }
        }
        foreach ($k in $t.Keys) {
            $it = Get-ItemByKey $k
            $p = Join-Path $ss.Game $it.Sub
            if ((Get-LinkInfo $p).Kind -ne 'dir') { return ("원본에 실제 폴더가 없습니다 (링크이거나 없음):`r`n" + $p) }
        }
        $plan = $t.Plan; if ($null -eq $plan) { $plan = Build-Plan $ss.Game $ds.Game $t.Keys }
        $bad = @($plan | Where-Object { $_.Kind -eq 'error' })
        if ($bad.Count -gt 0) { return ($pre + "대상에 폴더가 아닌 파일이 있어 링크할 수 없습니다:`r`n" + $bad[0].Dst) }
        $games += $ds.Game
    }
    $run = Get-RunningConflicts $games
    if ($run.Count -gt 0) { return ("관련 프로세스가 실행 중입니다. 런처(트레이 포함)와 게임을 완전히 종료한 뒤 다시 시도하세요:`r`n" + ($run -join ', ')) }
    if ($needSymlink -and -not (Test-SymlinkAbility)) { return '심볼릭 링크를 만들 권한이 없습니다. 관리자 권한으로 실행해 주세요.' }
    return $null
}

function Get-PlanText($a) {
    $leaf = Split-Path $a.Sub -Leaf
    switch ($a.Kind) {
        'skip'        { return ('{0}: 이미 연결됨 (건너뜀)' -f $a.Sub) }
        'link'        { return ('{0}: 링크 생성' -f $a.Sub) }
        'backup+link' { return ('{0}: 기존 폴더를 {1}_backup 으로 이름 변경(백업) → 링크 생성' -f $a.Sub, $leaf) }
        'replace-empty' { return ('{0}: 빈 폴더(파일 없음)를 링크로 교체 (백업 없음)' -f $a.Sub) }
        'relink'      { return ('{0}: 다른 경로 링크 해제 → 재연결' -f $a.Sub) }
        default       { return ('{0}: 처리 불가' -f $a.Sub) }
    }
}

function Show-Warn([string]$msg, [string]$title = '중단') { [void][WWCLMsg]::Show($msg, $title, 'OK', 'Warning') }

# ---------------------------------------------------------------- ② 런처 [게임 복구] · 게임 실행 확인 (도구가 대신하지 않는 사용자 확인 단계)

$btnPrev.Add_Click({
    if ($script:busy) { return }
    if (-not $script:launched) {
        # 첫 클릭: 대상 런처 실행 (탐색기를 거쳐 일반 권한으로 띄움)
        $dst = Get-State $script:paths.dst
        $exe = ''; if ($dst) { $exe = Join-Path $dst.Root 'launcher.exe' }
        if (-not $exe -or -not (Test-Path -LiteralPath $exe -PathType Leaf)) { Show-Warn ("대상 런처(launcher.exe)를 찾을 수 없습니다:`r`n" + $exe); return }
        try { Start-Process -FilePath 'explorer.exe' -ArgumentList ('"' + $exe + '"') -ErrorAction Stop }
        catch { Show-Warn ("런처를 실행하지 못했습니다:`r`n" + $_.Exception.Message); return }
        Log ('[런처 실행] ' + $exe)
        $script:launched = $true
        Update-Rows
        $lblStatus.Text = '런처를 실행했습니다 · [게임 복구]와 게임 실행을 확인한 뒤 다시 눌러 주세요'
        return
    }
    $tail = '[예]를 누르면 [백업 삭제]를 진행할 수 있습니다.'
    if ($script:linkPending -and -not $script:seedPending) { $tail = '[예]를 누르면 확인 완료로 표시합니다. (백업이 있으면 [백업 삭제]를 진행할 수 있습니다.)' }
    if ($script:seedPending) { $tail = '[예]를 누르면 클라이언트 이식 설정이 완료된 것으로 표시합니다.' }
    $ans = [WWCLMsg]::Show("대상 런처에서 [게임 복구]를 마쳤고 게임 실행이 정상적으로 되는 것을 확인했습니까?`r`n`r`n" + $tail, '확인', 'YesNo', 'Question', 'Button2')
    if ($ans -ne 'Yes') { return }
    $script:ok2 = $true
    Update-Rows
    if ($script:seedPending) { $lblStatus.Text = '확인 완료 · 클라이언트 이식 설정이 끝났습니다.' } elseif ($script:linkPending) { $lblStatus.Text = '확인 완료 · 링크 구성이 끝났습니다.' } else { $lblStatus.Text = '확인 완료 · [백업 삭제]를 진행할 수 있습니다.' }
})

# ---------------------------------------------------------------- 링크 실행: 백업(이름 변경) → 링크

function Invoke-PlanItem($a, [string]$stamp) {
    $leaf = Split-Path $a.Sub -Leaf
    $bak = $null; $old = $null
    try {
        if ($a.Kind -eq 'skip') { Log ('  [건너뜀] ' + $a.Sub); return $true }
        if ((Get-LinkInfo $a.Src).Kind -ne 'dir') { throw '원본 폴더가 실제 폴더가 아니어서 링크를 만들 수 없습니다 (그 사이 상태가 바뀜).' }
        if ($a.Kind -eq 'relink') {
            $old = (Get-LinkInfo $a.Dst).Target
            [IO.Directory]::Delete($a.Dst)
            if (Test-Path -LiteralPath $a.Dst) { throw '기존 링크를 해제하지 못했습니다.' }
            Log ('  [링크 해제] ' + $a.Dst)
        }
        if ($a.Kind -eq 'replace-empty') {
            if (-not (Test-DirEmpty $a.Dst)) { throw '대상 폴더가 비어 있지 않게 바뀌었습니다 (그 사이 상태가 바뀜).' }
            [IO.Directory]::Delete($a.Dst, $true)
            if (Test-Path -LiteralPath $a.Dst) { throw '빈 폴더를 제거하지 못했습니다.' }
            Log ('  [빈 폴더 제거] ' + $a.Dst)
        }
        if ($a.Kind -eq 'backup+link') {
            $parent = Split-Path $a.Dst -Parent
            $bn = $leaf + '_backup'
            if (Test-Path -LiteralPath (Join-Path $parent $bn)) { $bn = $bn + '_' + $stamp }
            $bak = Join-Path $parent $bn
            Move-Item -LiteralPath $a.Dst -Destination $bak -ErrorAction Stop
            Log ("  [백업] {0} → {1}" -f $a.Dst, $bn)
        }
        if ($a.Kind -eq 'link') {
            New-Item -ItemType Directory -Force -Path (Split-Path $a.Dst -Parent) | Out-Null
        }
        New-Item -ItemType SymbolicLink -Path $a.Dst -Target $a.Src -ErrorAction Stop | Out-Null
        $li = Get-LinkInfo $a.Dst
        if ($li.Kind -ne 'link' -or ((Get-NormPath $li.Target) -ine (Get-NormPath $a.Src))) { throw '링크를 만들었지만 대상 경로가 일치하지 않습니다.' }
        Log ("  [링크 생성] {0} → {1}" -f $a.Dst, $a.Src)
        $script:runRec += [pscustomobject]@{ Sub = $a.Sub; Dst = $a.Dst; Src = $a.Src; Kind = $a.Kind; OldTarget = $old; Bak = $bak }
        return $true
    } catch {
        Log ("  [실패] {0}: {1}" -f $a.Sub, $_.Exception.Message)
        if ($old -and -not (Test-Path -LiteralPath $a.Dst) -and ((Get-LinkInfo $a.Dst).Kind -eq 'none') -and (Test-Path -LiteralPath $old)) {
            try { New-Item -ItemType SymbolicLink -Path $a.Dst -Target $old -ErrorAction Stop | Out-Null; Log '  [복구] 기존 링크를 다시 만들었습니다.' }
            catch { Log ('  [경고] 기존 링크를 복구하지 못했습니다. 직접 확인하세요: ' + $a.Dst) }
        }
        if ($bak -and (Test-Path -LiteralPath $bak) -and -not (Test-Path -LiteralPath $a.Dst)) {
            try { Move-Item -LiteralPath $bak -Destination $a.Dst -ErrorAction Stop; Log '  [복구] 백업을 원래 이름으로 되돌렸습니다.' }
            catch { Log ('  [경고] 백업을 되돌리지 못했습니다. 직접 이름을 확인하세요: ' + $bak) }
        }
        return $false
    }
}

$btnRun.Add_Click({
    if ($script:busy) { return }
    $err = Test-Safety $true
    if ($err) { Show-Warn $err; return }
    $ss = Get-State $script:paths.src; $ds = Get-State $script:paths.dst
    $keys = @(Get-SelectedKeys)
    $plan = @(Build-Plan $ss.Game $ds.Game $keys)
    $todo = @($plan | Where-Object { $_.Kind -ne 'skip' })
    $bp = $null
    if (-not $ds.Seedable -and $ds.Exe) {
        $bp = Get-BundlePlan $ss.Game $ds.Game $keys
        if ($bp.Error) { Show-Warn $bp.Error; return }
    }
    $nBp = 0; if ($bp) { $nBp = @($bp.Edits).Count }
    if ($todo.Count -eq 0 -and $nBp -eq 0) { Show-Warn '할 일이 없습니다 (선택한 폴더가 모두 이미 연결되어 있음).' '알림'; $lblStatus.Text = '할 일 없음'; return }
    $oldCur = [Windows.Forms.Cursor]::Current; [Windows.Forms.Cursor]::Current = [Windows.Forms.Cursors]::WaitCursor
    $sv = [long]0
    try { foreach ($a in $todo) { try { $sv += (Get-DirStat $a.Src).Bytes } catch { } } } finally { [Windows.Forms.Cursor]::Current = $oldCur }
    $seed = [bool]$ds.Seedable
    $spec = $null; $stype = $null; $seedDb = $false
    if ($seed) {
        $stype = $SeedTypes[$cmbSeed.SelectedIndex - 1]
        $cid = Get-KRAppConfId $ds.Root
        if ($cid -and $cid -ne [string]$stype.Id) {
            $cn = $cid; foreach ($x in $SeedTypes) { if ([string]$x.Id -eq $cid) { $cn = ('{0} ({1})' -f $x.Name, $x.Id) } }
            $mw = [WWCLMsg]::Show(("선택한 종류 [{0} ({1})]가 대상 런처 설정의 종류 [{2}]와 다릅니다.`r`n다른 종류로 설정하면 런처가 클라이언트를 인식하지 못할 수 있습니다.`r`n`r`n그래도 진행할까요?" -f $stype.Name, $stype.Id, $cn), '종류 확인', 'YesNo', 'Warning', 'Button2')
            if ($mw -ne 'Yes') { return }
        }
        $spec = Get-SeedSpec $ss.Game $ds.Game $keys ([string]$stype.Id)
        if ($spec.Error) { Show-Warn $spec.Error; return }
        $lines = @(('원본: ' + $ss.Game), ('대상: ' + $ds.Game), ('원본 버전: ' + $spec.Version), '')
        $lines += '[클라이언트 이식]  (대상에 클라이언트 없음)'
        $lines += ('  - 클라이언트 종류: {0} (앱 ID {1})' -f $stype.Name, $stype.Id)
        $lines += ('  - 설정 파일 생성: ' + (($spec.Files | ForEach-Object { $_.Name }) -join ', '))
        $seedDb = [bool]($script:seedDbAvail -and $chkSeedDb.Tag.On)
        if ($seedDb) { $lines += '  - 원본 DB 복사: LocalStorage.db (게임 사용자 설정 복사, 영상 리소스 강제 다운로드 방지)' }
        $lines += ''; $lines += '[링크]'
        foreach ($a in $plan) { $lines += ('  - ' + (Get-PlanText $a)) }
        if ($sv -gt 0) { $lines += ''; $lines += ('연결되는 폴더 합계 약 ' + (Format-Size $sv) + ' (절약되는 용량)') }
        $lines += '이후 런처의 [게임 복구]로 나머지 파일을 받게 됩니다.'
    } else {
        $lines = @(('원본: ' + $ss.Game), ('대상: ' + $ds.Game), (Get-LinkCompat $ss.Game $ds.Game $keys).Line)
        foreach ($a in $plan) { $lines += ('  - ' + (Get-PlanText $a)) }
        if ($sv -gt 0) { $lines += ('연결되는 폴더 합계 약 ' + (Format-Size $sv) + ' (절약되는 용량)') }
        if ($nBp -gt 0) { $lines += ''; $lines += '[설정 파일]'; $lines += $bp.Lines }
        $warnDiff = @(); $diffN = 0
        foreach ($a in $plan) {
            if ($a.Kind -ne 'backup+link') { continue }
            $dc = Get-DirCompare $a.Src $a.Dst
            if ($dc.Status -eq 'differs') { $warnDiff += (Split-Path $a.Sub -Leaf); $diffN += $dc.Diff }
        }
        if ($warnDiff.Count -gt 0) {
            $lines += ''
            $lines += ('[주의] 대상의 {0} 폴더가 원본과 다릅니다 (원본에 없거나 크기가 다른 파일 {1}개).' -f ($warnDiff -join ', '), $diffN)
            $lines += '원본이 최신 버전이라면 기존 폴더는 _backup 으로 보관되며, 링크 확인 후 [백업 삭제]로 지우는 것을 권장합니다.'
            $sv0 = Get-ClientVersion $ss.Game; $dv0 = Get-ClientVersion $ds.Game
            if ($sv0 -and $dv0 -and ([version]$dv0.Content) -gt ([version]$sv0.Content)) {
                $lines += ('대상 버전({0})이 원본({1})보다 높습니다. 원본을 먼저 업데이트하는 것을 권장합니다.' -f $dv0.Content, $sv0.Content)
            }
        }
        $note = Get-VersionNote $ss.Game $ds.Game '' $keys
        if ($note) { $lines += ''; $lines += $note.TrimEnd() }
    }
    $askTail = '위의 설정으로 링크를 진행할까요?'
    if ($seed) { $askTail = '위의 설정으로 진행할까요?' }
    $ans = [WWCLMsg]::Show((($lines -join "`r`n") + "`r`n`r`n" + $askTail), '링크 확인', 'YesNo', 'Question', 'Button2')
    if ($ans -ne 'Yes') { return }
    $offer = $false
    $offSrc = $ss.Root; $offDst = $ds.Root
    Set-Busy $true
    try {
        $txtLog.Clear(); Start-LogFile 'run'
        Log ''; Log '[링크] 시작'
        foreach ($l in $lines) { Log $l }
        $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
        $okAll = $true
        $script:runRec = @()
        $seedMade = New-Object Collections.ArrayList
        $bundleEdits = New-Object Collections.ArrayList
        foreach ($a in $plan) {
            $lblStatus.Text = '처리 중: ' + $a.Sub
            [Windows.Forms.Application]::DoEvents()
            if (-not (Invoke-PlanItem $a $stamp)) { $okAll = $false; break }
        }
        if ($okAll -and $seed) {
            # 링크가 모두 만들어진 뒤에 런처 설정 파일을 만든다 (링크 실패 시 런처가 설치된 것으로 오인하지 않게)
            $lblStatus.Text = '처리 중: 런처 설정 파일'
            [Windows.Forms.Application]::DoEvents()
            try {
                Write-SeedFiles $spec $seedMade
                foreach ($fp in $seedMade) { Log ('  [설정 파일 생성] ' + $fp) }
                if ($seedDb) { Copy-SeedDb $ss.Game $ds.Game $seedMade }
            } catch {
                Log ('  [실패] 런처 설정 파일: ' + $_.Exception.Message)
                $okAll = $false
            }
        }
        if ($okAll -and $nBp -gt 0) {
            $lblStatus.Text = '처리 중: 런처 설정 파일'
            [Windows.Forms.Application]::DoEvents()
            try { Invoke-BundlePlan $bp $seedMade $bundleEdits }
            catch { Log ('  [실패] 런처 설정 파일: ' + $_.Exception.Message); $okAll = $false }
        }
        if (($script:runRec.Count -gt 0 -or $seedMade.Count -gt 0 -or $bundleEdits.Count -gt 0) -and $ds) { $script:undoStack = @($script:undoStack) + [pscustomobject]@{ Time = (Get-Date); Game = $ds.Game; Recs = @($script:runRec); Seeds = @($seedMade); Edits = @($bundleEdits) } }
        if ($okAll) {
            $offer = $true
            $script:ok2 = $false; $script:launched = $false
            if ($seed) {
                $script:seedPending = $ds.Root
                Log '완료: 클라이언트 이식 설정이 끝났습니다. 대상 런처를 실행해 [게임 복구]를 진행한 뒤 ②를 눌러 주세요.'
                $lblStatus.Text = '완료 · 런처 실행/[게임 복구] 후 ②를 눌러 주세요'
            } else {
                $script:linkPending = $ds.Root
                Log '완료: 링크 구성이 끝났습니다. 대상 런처에서 런처 실행과 [게임 복구]를 확인한 뒤 ②를 눌러 주세요.'
                Log $SyncGuide
                $lblStatus.Text = '완료 · 런처 실행/[게임 복구] 확인 후 ②를 눌러 주세요'
            }
        } else {
            Log '중단: 일부 항목에서 실패했습니다. 이미 연결된 항목은 [되돌리기]로 취소할 수 있습니다.'
            $lblStatus.Text = '일부 실패'
        }
    } catch { Log ('오류: ' + $_.Exception.Message); $lblStatus.Text = '오류' }
    finally { Set-Busy $false }
    if ($offer) { Offer-Register $offSrc $offDst }
})

# ---------------------------------------------------------------- 되돌리기: 마지막 [링크 실행] 취소 (Ctrl+Z 방식)

$btnUndo.Add_Click({
    if ($script:busy) { return }
    $st = @($script:undoStack)
    if ($st.Count -eq 0) { Show-Warn '되돌릴 작업 기록이 없습니다.' '알림'; return }
    $entry = $st[$st.Count - 1]
    if ($entry.PSObject.Properties['Type'] -and $entry.Type -eq 'appid') {
        $run = Get-RunningConflicts @($entry.Game)
        if ($run.Count -gt 0) { Show-Warn ("런처(트레이 포함)가 실행 중입니다. 완전히 종료한 뒤 다시 시도하세요:`r`n" + ($run -join ', ')); return }
        $cur = $null; try { if (Test-Path -LiteralPath $entry.File -PathType Leaf) { $cur = (Read-JsonText $entry.File).Text } } catch { }
        if ($cur -ne $entry.NewText) {
            Show-Warn "설정 파일이 그 사이 바뀌어 있어 되돌리지 않았습니다.`r`n이 기록은 목록에서 제거합니다."
            $script:undoStack = @($st | Select-Object -First ($st.Count - 1)); Update-Rows; return
        }
        $ans = [WWCLMsg]::Show(("마지막 작업을 취소합니다.`r`n`r`n- 클라이언트 종류 변경: {0}`r`n  (앱 ID를 원래 값으로 복원)`r`n`r`n계속할까요?" -f $entry.Desc), '되돌리기 확인', 'YesNo', 'Warning', 'Button2')
        if ($ans -ne 'Yes') { return }
        try {
            Write-JsonText $entry.File $entry.OldText $entry.Bom
            Log ('[되돌리기] 클라이언트 종류 변경 취소: ' + $entry.Desc)
            $script:undoStack = @($st | Select-Object -First ($st.Count - 1))
            $script:seedFor = ''; $script:launched = $false
            Update-Rows
            $lblStatus.Text = '되돌리기 완료'
        } catch { Show-Warn ("되돌리지 못했습니다:`r`n" + $_.Exception.Message) }
        return
    }
    $run = Get-RunningConflicts @($entry.Game)
    if ($run.Count -gt 0) { Show-Warn ("관련 프로세스가 실행 중입니다. 모두 종료한 뒤 다시 시도하세요:`r`n" + ($run -join ', ')); return }
    $recs = @($entry.Recs); [array]::Reverse($recs)
    $acts = @()
    foreach ($r in $recs) {
        $li = Get-LinkInfo $r.Dst
        $a = [pscustomobject]@{ Rec = $r; Ok = $true; Why = ''; Text = '' }
        if ($li.Kind -ne 'link' -or ((Get-NormPath $li.Target) -ine (Get-NormPath $r.Src))) { $a.Ok = $false; $a.Why = '링크가 이미 바뀌어 있어 건너뜀' }
        elseif ($r.Kind -eq 'backup+link' -and (-not $r.Bak -or -not (Test-Path -LiteralPath $r.Bak))) { $a.Ok = $false; $a.Why = '백업 폴더가 없어 건너뜀' }
        elseif ($r.Kind -eq 'relink' -and (-not $r.OldTarget -or -not (Test-Path -LiteralPath $r.OldTarget))) { $a.Ok = $false; $a.Why = '이전 링크 대상이 없어 건너뜀' }
        if ($a.Ok) {
            switch ($r.Kind) {
                'backup+link' { $a.Text = '링크 해제 → 백업 복원 (' + (Split-Path $r.Bak -Leaf) + ')' }
                'relink'      { $a.Text = '링크 해제 → 이전 링크 복원 (' + $r.OldTarget + ')' }
                default       { $a.Text = '링크 해제 (폴더는 비워짐 · 런처에서 새로 받아야 함)' }
            }
        } else { $a.Text = $a.Why }
        $acts += $a
    }
    $okActs = @($acts | Where-Object { $_.Ok })
    $seedFiles = @(); if ($entry.PSObject.Properties['Seeds']) { $seedFiles = @($entry.Seeds | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) }) }
    $edList = @(); $edSkip = @()
    if ($entry.PSObject.Properties['Edits']) {
        foreach ($ed in @($entry.Edits)) {
            $okEd = $false
            try { if ((Test-Path -LiteralPath $ed.File -PathType Leaf) -and ((Read-JsonText $ed.File).Text -eq $ed.New)) { $okEd = $true } } catch { }
            if ($okEd) { $edList += $ed } else { $edSkip += $ed }
        }
    }
    if ($okActs.Count -eq 0 -and $seedFiles.Count -eq 0 -and $edList.Count -eq 0) {
        Show-Warn ("되돌릴 수 있는 항목이 없습니다.`r`n" + (($acts | ForEach-Object { '- ' + $_.Rec.Sub + ': ' + $_.Text }) -join "`r`n")) '알림'
        $script:undoStack = @($st | Select-Object -First ($st.Count - 1)); Update-Rows; return
    }
    $txt = ($acts | ForEach-Object { '- ' + $_.Rec.Sub + ': ' + $_.Text }) -join "`r`n"
    if ($seedFiles.Count -gt 0) { $txt += "`r`n- 이 도구가 만든 파일 {0}개 삭제 (런처 설정 파일, DB)" -f $seedFiles.Count }
    if ($edList.Count -gt 0) { $txt += "`r`n- 런처 설정 파일 {0}개를 수정 전 내용으로 복원" -f $edList.Count }
    $ans = [WWCLMsg]::Show(("마지막 [링크 실행]을 취소합니다.`r`n`r`n" + $txt + "`r`n`r`n계속할까요?"), '되돌리기 확인', 'YesNo', 'Warning', 'Button2')
    if ($ans -ne 'Yes') { return }
    Set-Busy $true
    try {
        Start-LogFile 'undo'
        Log ''; Log '[되돌리기] 시작'
        foreach ($a in $acts) {
            $r = $a.Rec
            if (-not $a.Ok) { Log ('  [건너뜀] ' + $r.Sub + ' · ' + $a.Why); continue }
            try {
                [IO.Directory]::Delete($r.Dst); Log ('  [링크 해제] ' + $r.Dst)
                if ($r.Kind -eq 'backup+link') {
                    Move-Item -LiteralPath $r.Bak -Destination $r.Dst -ErrorAction Stop
                    Log ('  [백업 복원] ' + $r.Dst)
                } elseif ($r.Kind -eq 'relink') {
                    New-Item -ItemType SymbolicLink -Path $r.Dst -Target $r.OldTarget -ErrorAction Stop | Out-Null
                    Log ('  [이전 링크 복원] ' + $r.Dst + ' → ' + $r.OldTarget)
                }
            } catch { Log ('  [실패] ' + $r.Sub + ': ' + $_.Exception.Message) }
        }
        foreach ($ed in $edSkip) { Log ('  [건너뜀] 설정 파일이 그 사이 바뀌어 있어 복원하지 않았습니다: ' + $ed.File) }
        foreach ($ed in $edList) {
            try { Write-JsonText $ed.File $ed.Old $ed.Bom; Log ('  [설정 파일 복원] ' + $ed.File) }
            catch { Log ('  [실패] ' + $ed.File + ': ' + $_.Exception.Message) }
        }
        foreach ($sf in $seedFiles) {
            try { Remove-Item -LiteralPath $sf -Force -ErrorAction Stop; Log ('  [설정 파일 삭제] ' + $sf) }
            catch { Log ('  [실패] ' + $sf + ': ' + $_.Exception.Message) }
            if ((Split-Path $sf -Leaf) -ieq 'LocalStorage.db') {
                $jf = $sf + '-journal'
                if (Test-Path -LiteralPath $jf -PathType Leaf) { try { Remove-Item -LiteralPath $jf -Force -ErrorAction Stop; Log ('  [설정 파일 삭제] ' + $jf) } catch { } }
                $ld = Split-Path $sf -Parent
                if ((Test-Path -LiteralPath $ld -PathType Container) -and -not (Get-ChildItem -LiteralPath $ld -Force -ErrorAction SilentlyContinue | Select-Object -First 1)) {
                    try { Remove-Item -LiteralPath $ld -Force -ErrorAction Stop; Log ('  [빈 폴더 삭제] ' + $ld) } catch { }
                }
            }
        }
        if ($seedFiles.Count -gt 0) {
            $cd = Join-Path $entry.Game 'launcherDownloadConfig'
            if ((Test-Path -LiteralPath $cd -PathType Container) -and -not (Get-ChildItem -LiteralPath $cd -Force -ErrorAction SilentlyContinue | Select-Object -First 1)) {
                try { Remove-Item -LiteralPath $cd -Force -ErrorAction Stop; Log ('  [빈 폴더 삭제] ' + $cd) } catch { }
            }
            $script:seedPending = ''; $script:ok2 = $false
        }
        # 이식 실행으로 만들어진 빈 상위 폴더 정리 (링크를 만들 때 생긴 Client\Content, Client\Saved, Client). 비어 있는 것만 지움
        if ($entry.PSObject.Properties['Seeds'] -and @($entry.Seeds).Count -gt 0) {
            $cl = Join-Path $entry.Game 'Client'
            foreach ($dd in @((Join-Path $cl 'Content'), (Join-Path $cl 'Saved'), $cl)) {
                if ((Test-Path -LiteralPath $dd -PathType Container) -and -not (Get-ChildItem -LiteralPath $dd -Force -ErrorAction SilentlyContinue | Select-Object -First 1)) {
                    try { Remove-Item -LiteralPath $dd -Force -ErrorAction Stop; Log ('  [빈 폴더 삭제] ' + $dd) } catch { }
                }
            }
        }
        Log '[되돌리기] 끝'
        $script:launched = $false; $script:linkPending = ''; $script:ok2 = $false
        $script:undoStack = @($st | Select-Object -First ($st.Count - 1))
        $lblStatus.Text = '되돌리기 완료'
    } catch { Log ('오류: ' + $_.Exception.Message); $lblStatus.Text = '오류' }
    finally { Set-Busy $false }
})

# ---------------------------------------------------------------- 백업 삭제 (링크 상태인 항목의 백업만)

function Remove-DirAsync([string]$path) {
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = 'cmd.exe'; $psi.Arguments = '/c rd /s /q "' + $path + '"'
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $p = [Diagnostics.Process]::Start($psi)
    while (-not $p.HasExited) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 150 }
    return (-not (Test-Path -LiteralPath $path))
}

$btnClean.Add_Click({
    $ds = if ($script:paths.dst) { Get-State $script:paths.dst } else { $null }
    if (-not $ds) { Show-Warn '대상 경로를 지정해 주세요.'; return }
    $cands = @(); $skipped = @()
    foreach ($it in $Items) {
        $orig = Join-Path $ds.Game $it.Sub
        $li = Get-LinkInfo $orig
        foreach ($b in (Get-ItemBackups $ds.Game $it)) {
            if ($li.Kind -eq 'link') {
                $sz = (Get-ChildItem -LiteralPath $b.FullName -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
                $cands += [pscustomobject]@{ Path = $b.FullName; Name = $b.Name; GB = ([double]$sz / 1GB); Orig = $orig }
            } else { $skipped += $b.FullName }
        }
    }
    if ($cands.Count -eq 0) {
        $m = '삭제할 수 있는 백업이 없습니다.'
        if ($skipped.Count -gt 0) { $m += "`r`n(원래 폴더가 링크 상태가 아닌 백업은 보호를 위해 제외됨)" }
        Show-Warn $m '알림'; return
    }
    $txt = ($cands | ForEach-Object { '- {0}  ({1:N1} GB)' -f $_.Path, $_.GB }) -join "`r`n"
    $msg = "다음 백업 폴더를 영구 삭제합니다 (휴지통으로 가지 않음).`r`n런처 실행과 [게임 복구]를 확인한 뒤에만 진행하세요.`r`n`r`n$txt"
    if ($skipped.Count -gt 0) { $msg += "`r`n`r`n제외(원래 폴더가 링크 상태가 아님):`r`n" + ($skipped -join "`r`n") }
    $ans = [WWCLMsg]::Show(($msg + "`r`n`r`n계속할까요?"), '백업 삭제 확인', 'YesNo', 'Warning', 'Button2')
    if ($ans -ne 'Yes') { return }
    Set-Busy $true
    try {
        Start-LogFile 'clean'
        Log ''; Log '[백업 삭제] 시작'
        foreach ($c in $cands) {
            if (-not $c.Path.StartsWith($ds.Game + '\', [StringComparison]::OrdinalIgnoreCase)) { Log ('  [건너뜀] 대상 폴더 밖: ' + $c.Path); continue }
            if ((Get-LinkInfo $c.Orig).Kind -ne 'link') { Log ('  [건너뜀] 원래 폴더가 더 이상 링크 상태가 아님: ' + $c.Path); continue }
            $lblStatus.Text = '삭제 중: ' + $c.Name
            if (Remove-DirAsync $c.Path) { Log ('  [삭제] ' + $c.Path) } else { Log ('  [실패] ' + $c.Path) }
        }
        $gone = @($cands | Where-Object { -not (Test-Path -LiteralPath $_.Path) } | ForEach-Object { $_.Path })
        $ns = @()
        foreach ($en in @($script:undoStack)) {
            if ($en.PSObject.Properties['Type'] -and $en.Type -eq 'appid') { $ns += $en; continue }
            $keep = @($en.Recs | Where-Object { -not ($_.Bak -and ($gone -contains $_.Bak)) })
            $sds = @(); if ($en.PSObject.Properties['Seeds']) { $sds = @($en.Seeds) }
            $eds = @(); if ($en.PSObject.Properties['Edits']) { $eds = @($en.Edits) }
            if ($keep.Count -gt 0 -or $sds.Count -gt 0 -or $eds.Count -gt 0) { $ns += [pscustomobject]@{ Time = $en.Time; Game = $en.Game; Recs = $keep; Seeds = $sds; Edits = $eds } }
        }
        $script:undoStack = $ns
        Log '[백업 삭제] 끝'
        $lblStatus.Text = '백업 삭제 완료'
    } catch { Log ('오류: ' + $_.Exception.Message); $lblStatus.Text = '오류' }
    finally { Set-Busy $false }
})


# ================================================================ 링크 관리 탭

$script:tab = 'create'
$script:sel = @{}
$script:grid = $null
$script:slotHits = @()
$script:gridHits = @()
$script:cstate = @{}; $script:clinked = @{}
$script:cver = @{}; $script:csync = @{}
$script:fitting = $false
$script:manageShown = $false

$fontCell = New-Object Drawing.Font('Malgun Gothic', 9.5, [Drawing.FontStyle]::Bold)

function RGB([int]$r, [int]$g, [int]$b) { return [Drawing.Color]::FromArgb($r, $g, $b) }
function Rc($x, $y, $w, $h) { return (New-Object Drawing.Rectangle([int]$x, [int]$y, [int]$w, [int]$h)) }
function Draw-Txt($g, [string]$t, $font, $rect, $color, [string]$flags = 'Left,VerticalCenter,SingleLine,EndEllipsis') {
    [Windows.Forms.TextRenderer]::DrawText($g, $t, $font, $rect, $color, [Windows.Forms.TextFormatFlags]$flags)
}
# 글꼴별 글자 위치(px): Top·Bottom 은 한글이 그려지는 범위, Base 는 글자가 놓이는 밑선. 크기가 다른 글꼴을 한 줄에 맞춰 쓸 때 쓴다
$script:fontMet = @{}
function Get-FontMetric($font) {
    $k = '{0}|{1}|{2}' -f $font.Name, $font.SizeInPoints, $font.Style
    if (-not $script:fontMet.ContainsKey($k)) {
        $m = @{}; $sz = [Windows.Forms.TextRenderer]::MeasureText('공식', $font)
        foreach ($t in '공식', 'H') {
            $bmp = New-Object Drawing.Bitmap($sz.Width, $sz.Height); $bg = [Drawing.Graphics]::FromImage($bmp); $bg.Clear([Drawing.Color]::White)
            [Windows.Forms.TextRenderer]::DrawText($bg, $t, $font, (New-Object Drawing.Point(0, 0)), [Drawing.Color]::Black, [Drawing.Color]::White)
            $a = -1; $b = 0
            for ($y = 0; $y -lt $bmp.Height; $y++) { for ($x = 0; $x -lt $bmp.Width; $x++) { if ($bmp.GetPixel($x, $y).GetBrightness() -lt 0.5) { if ($a -lt 0) { $a = $y }; $b = $y; break } } }
            if ($t -eq 'H') { $m.Base = $b } else { $m.Top = $a; $m.Bottom = $b }
            $bg.Dispose(); $bmp.Dispose()
        }
        $script:fontMet[$k] = $m
    }
    return $script:fontMet[$k]
}
function Draw-Round($g, $r, $fill, $line, [float]$lw, [bool]$dash, [float]$rad) {
    $gp = Get-RoundPath ($r.X + 0.5) ($r.Y + 0.5) ($r.Width - 1) ($r.Height - 1) $rad
    if ($fill) { $br = New-Object Drawing.SolidBrush($fill); $g.FillPath($br, $gp); $br.Dispose() }
    if ($line) {
        $pen = New-Object Drawing.Pen($line, $lw)
        if ($dash) { $pen.DashStyle = [Drawing.Drawing2D.DashStyle]::Dash }
        $g.DrawPath($pen, $gp); $pen.Dispose()
    }
    $gp.Dispose()
}
function Draw-Radio($g, $r, [bool]$on, [bool]$off = $false) {
    $rc = New-Object Drawing.RectangleF(([float]($r.X + 1.5)), ([float]($r.Y + 1.5)), ([float]($r.Width - 3)), ([float]($r.Height - 3)))
    $fill = New-Object Drawing.SolidBrush([Drawing.Color]::White)
    $g.FillEllipse($fill, $rc); $fill.Dispose()
    $col = (RGB 80 80 80); $lw = 2.2
    if ($off) { $col = (RGB 200 200 200); $lw = 1.5 }
    elseif ($on) { $col = $cAccent; $lw = 2.6 }
    $pen = New-Object Drawing.Pen($col, $lw); $g.DrawEllipse($pen, $rc); $pen.Dispose()
    if ($on -and -not $off) {
        $d = $r.Width * 0.28
        $dot = New-Object Drawing.SolidBrush($cAccent)
        $g.FillEllipse($dot, ([float]($r.X + $d)), ([float]($r.Y + $d)), ([float]($r.Width - 2 * $d)), ([float]($r.Height - 2 * $d))); $dot.Dispose()
    }
}
function Draw-Check($g, $r, [bool]$on) {
    if ($on) {
        Draw-Round $g $r $cAccent $cAccent 1 $false (S 4)
        $pen = New-Object Drawing.Pen([Drawing.Color]::White, 2)
        $pts = [Drawing.PointF[]]@((New-Object Drawing.PointF(($r.X + $r.Width * 0.25), ($r.Y + $r.Height * 0.55))),
                                   (New-Object Drawing.PointF(($r.X + $r.Width * 0.43), ($r.Y + $r.Height * 0.74))),
                                   (New-Object Drawing.PointF(($r.X + $r.Width * 0.77), ($r.Y + $r.Height * 0.30))))
        $g.DrawLines($pen, $pts); $pen.Dispose()
    } else {
        Draw-Round $g $r (RGB 247 247 247) (RGB 105 105 105) 2 $false (S 4)
    }
}
function Draw-MiniBtn($g, $r, [string]$text, $fore, $line) {
    Draw-Round $g $r $cCard $line 1 $false (S 6)
    Draw-Txt $g $text $fontSmall $r $fore 'HorizontalCenter,VerticalCenter,SingleLine'
}

# 알약 모양 배지. 반환: 배지 너비(px)
function Draw-Badge($g, [int]$x, [int]$y, [string]$text, $color, [int]$minW = 0, [int]$pad = 22) {
    $tw = [Windows.Forms.TextRenderer]::MeasureText($text, $fontSmall).Width
    $w = [Math]::Max([int]($tw + (S $pad)), $minW)
    $r = Rc $x $y $w (S 22)
    Draw-Round $g $r $color $null 1 $false (S 11)
    # 한글 글리프는 오른쪽 여백이 있어 글자 잉크가 왼쪽으로 치우쳐 보임 -> 글자 영역만 1px 오른쪽으로 보정
    $tr = Rc ($x + (S 1)) $y $w (S 22)
    Draw-Txt $g $text $fontSmall $tr ([Drawing.Color]::White) 'HorizontalCenter,VerticalCenter,SingleLine,NoPadding'
    return $w
}
# 동기화 배지 글자: 필요하면 '동기화 필요', 그 외 '동기화'
function Get-SyncText([string]$state) {
    if ($state -eq 'need') { return '동기화 필요' }
    if ($state -eq 'update') { return '업데이트' }
    if ($state -eq 'newer') { return '링크 불가' }   # 카드 폭이 좁아 짧은 문구 (이유는 칸을 눌렀을 때 안내)
    if ($state -eq 'ok') { return '동기화' }
    if ($state -eq 'current') { return '최신' }
    return '미확인'
}
# 동기화가 필요(need)하거나 업데이트가 필요(update)한 클라이언트 카드 / 링크 현황 열의 배경색
$cNeedFill = [Drawing.Color]::FromArgb(255, 244, 243)
$cNeedLine = [Drawing.Color]::FromArgb(233, 180, 174)
$cNeedBand = [Drawing.Color]::FromArgb(240, 201, 196)
# 긴 경로를 \ 기준으로 최대 $maxLines 줄로 나눔 (공백이 없는 경로가 잘리지 않게). 넘치면 마지막 줄 끝에 …
function Get-WrappedPath([string]$text, $font, [int]$width, [int]$maxLines = 3) {
    $parts = @([regex]::Matches($text, '[^\\]+\\?|\\') | ForEach-Object { $_.Value })
    $lines = @(); $cur = ''
    foreach ($p in $parts) {
        $try = $cur + $p
        if ($cur -ne '' -and [Windows.Forms.TextRenderer]::MeasureText($try, $font).Width -gt $width) { $lines += $cur; $cur = $p } else { $cur = $try }
    }
    if ($cur -ne '') { $lines += $cur }
    if ($lines.Count -gt $maxLines) { $lines = @($lines[0..($maxLines - 2)]) + @(($lines[($maxLines - 1)..($lines.Count - 1)] -join '')) }
    return ($lines -join "`n")
}
function Get-SyncColor([string]$state) {
    if ($state -eq 'ok') { return $cOk }
    if ($state -eq 'need' -or $state -eq 'update' -or $state -eq 'newer') { return $cDanger }
    return (RGB 138 138 138)
}

# ---------------------------------------------------------------- 탭 막대 (상단 카드 안)

$tabBar = New-Object Windows.Forms.Panel
$tabBar.BackColor = $cCard; $tabBar.Cursor = 'Hand'
Set-DoubleBuffered $tabBar
$cardTop.Controls.Add($tabBar)
$tabBar.Add_Paint({
    param($s, $e)
    $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'
    $g.Clear($cCard)
    Draw-Round $g (Rc 0 0 $s.Width $s.Height) (RGB 240 240 240) $null 1 $false (S 8)
    $half = [int]($s.Width / 3)
    $names = @('링크 생성', '링크 관리', '클라이언트 점검'); $keys = @('create', 'manage', 'repair')
    for ($i = 0; $i -lt 3; $i++) {
        $r = Rc (($i * $half) + (S 3)) (S 3) ($half - (S 6)) ($s.Height - (S 6))
        $on = ($script:tab -eq $keys[$i])
        if ($on) { Draw-Round $g $r $cCard $cBorder 1 $false (S 6) }
        $fc = $cSub; $f = $fontBase
        if ($on) { $fc = $cAccent; $f = $fontBold }
        Draw-Txt $g $names[$i] $f $r $fc 'HorizontalCenter,VerticalCenter,SingleLine'
    }
})
$tabBar.Add_MouseClick({
    param($s, $e)
    if ($script:busy) { return }
    if ($e.X -lt ($s.Width / 3)) { Switch-Tab 'create' } elseif ($e.X -lt ($s.Width * 2 / 3)) { Switch-Tab 'manage' } else { Switch-Tab 'repair' }
})

# ---------------------------------------------------------------- 등록된 클라이언트 카드

$cardClients = New-Card
$slotPanel = New-Object Windows.Forms.Panel
$slotPanel.BackColor = $cBg
Set-DoubleBuffered $slotPanel
$cardClients.Controls.Add($slotPanel)

function Test-SlotsExpanded { return $true }
function Add-Hit([string]$list, $rect, [string]$act, [int]$idx = -1) {
    $h = @{ R = $rect; A = $act; I = $idx }
    if ($list -eq 'slot') { $script:slotHits += $h } else { $script:gridHits += $h }
}

$slotPanel.Add_Paint({
    param($s, $e)
    $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'
    # 카드 전체를 덮는 패널이라 다른 카드와 같은 둥근 모서리·테두리를 직접 그림 (바깥은 바탕색)
    $g.Clear($cBg)
    $cgp = Get-RoundPath 0.5 0.5 ($s.Width - 2) ($s.Height - 2) (S 8)
    $cbr = New-Object Drawing.SolidBrush($cCard); $cpn = New-Object Drawing.Pen($cBorder, 1)
    $g.FillPath($cbr, $cgp); $g.DrawPath($cpn, $cgp)
    $cbr.Dispose(); $cpn.Dispose(); $cgp.Dispose()
    $script:slotHits = @()
    $w = $s.Width; $hdrH = S 46
    $cl = @($script:clients); $cnt = $cl.Count
    Draw-Txt $g ('등록된 클라이언트 {0}/{1}' -f $cnt, $MaxClients) $fontBold (Rc (S 16) 0 (S 190) $hdrH) $cText
    # 오른쪽 버튼: 자동 탐색 / 접기·펼치기
    $expanded = Test-SlotsExpanded
    $aw = (S 90)
    $rA = Rc ($w - (S 16) - $aw) (S 10) $aw (S 26)
    if ($cnt -ge $MaxClients) { Draw-MiniBtn $g $rA '자동 탐색' $cDash $cDash }
    else {
        Draw-Round $g $rA $cAccent $null 1 $false (S 6)
        Draw-Txt $g '자동 탐색' $fontSmall (Rc ($rA.X + (S 1)) $rA.Y $rA.Width $rA.Height) ([Drawing.Color]::White) 'HorizontalCenter,VerticalCenter,SingleLine,NoPadding'
    }
    Add-Hit 'slot' $rA 'add'
    $rG = Rc ($rA.X - (S 8) - (S 140)) (S 10) (S 140) (S 26)
    $gFore = $cAccent; if (Test-SyncNeeded) { $gFore = $cDanger }
    Draw-MiniBtn $g $rG '동기화 순서 안내' $gFore $cDash
    Add-Hit 'slot' $rG 'guide'
    $rL = Rc ($rG.X - (S 8) - (S 100)) (S 10) (S 100) (S 26)
    Draw-MiniBtn $g $rL '링크 점검' $cAccent $cDash
    Add-Hit 'slot' $rL 'lcheck'
    $gap = S 10; $slotH = S 196
    $slotW = [int](($w - 2 * (S 16) - 3 * $gap) / 4)
    for ($i = 0; $i -lt 4; $i++) {
        $x = (S 16) + $i * ($slotW + $gap)
        $r = Rc $x $hdrH $slotW $slotH
        if ($i -lt $cnt) {
            $c = $cl[$i]
            $isSrc = ($c.Role -eq 'src')
            $syncSt = ''
            if (-not $isSrc) { $syncSt = [string]$script:csync[$c.Path] }
            if ($isSrc) { Draw-Round $g $r (RGB 244 249 255) $cAccent 1.5 $false (S 10) }
            elseif ($syncSt -eq 'need' -or $syncSt -eq 'update' -or $syncSt -eq 'newer') { Draw-Round $g $r $cNeedFill $cNeedLine 1.5 $false (S 10) }
            else { Draw-Round $g $r $cCard $cBorder 1 $false (S 10) }
            # 배지
            $bl = @(, @('링크', $cOk)); if ($isSrc) { $bl = @(, @('원본', $cAccent)) }
            if (-not $isSrc) { $bl += , @((Get-SyncText $syncSt), (Get-SyncColor $syncSt)) }
            elseif ($script:cver[$c.Path]) { $bl += , @($script:cver[$c.Path].Content, $cAccent) }
            if ($c.Kind) { $bl += , @([string]$c.Kind, (RGB 120 96 190)) }
            # 배지가 카드 폭을 넘으면 배지 안쪽 여백과 간격을 줄인다
            $bw = ($bl.Count - 1) * (S 6); foreach ($b in $bl) { $bw += [Math]::Max((S 46), [Windows.Forms.TextRenderer]::MeasureText($b[0], $fontSmall).Width + (S 22)) }
            $bm = 12; $bp = 22; $bg = 6; if ($bw -gt $slotW - (S 24)) { $bm = 8; $bp = 12; $bg = 3 }
            $bx = $x + (S $bm)
            foreach ($b in $bl) { $bx += (Draw-Badge $g $bx ($hdrH + (S 10)) $b[0] $b[1] (S 46) $bp) + (S $bg) }
            # 이름 + 수정
            $nmW = [Windows.Forms.TextRenderer]::MeasureText($c.Name, $fontTitle).Width
            $maxNm = $slotW - (S 24) - (S 70)
            if ($nmW -gt $maxNm) { $nmW = $maxNm }
            Draw-Txt $g $c.Name $fontTitle (Rc ($x + (S 12)) ($hdrH + (S 38)) $nmW (S 26)) $cText
            $rE = Rc ($x + (S 12) + $nmW + (S 8)) ($hdrH + (S 41)) (S 56) (S 22)
            Draw-MiniBtn $g $rE '✎ 수정' $cAccent (RGB 201 214 230)
            Add-Hit 'slot' $rE 'edit' $i
            # 경로
            $wp = Get-WrappedPath ([string]$c.Path) $fontSmall ($slotW - (S 24)) 3
            Draw-Txt $g $wp $fontSmall (Rc ($x + (S 12)) ($hdrH + (S 70)) ($slotW - (S 24)) (S 56)) $cSub 'Left,Top,WordBreak,EndEllipsis'
            # 상태
            $st = $script:cstate[$c.Path]
            if (-not $st) { $st = Get-State $c.Path; $script:cstate[$c.Path] = $st }
            if (-not $script:clinked.ContainsKey($c.Path)) { $script:clinked[$c.Path] = [bool]($st -and $st.Exe -and (@(Get-LinkedFixed $st.Game).Count -gt 0)) }
            $isLinkSt = [bool]$script:clinked[$c.Path]
            $lOk = [bool]($st -and $st.Launcher)
            $eOk = [bool]($st -and $st.Exe -and -not $isLinkSt)
            $t1 = '✖ 런처'; $k1 = $cDanger; if ($lOk) { $t1 = '✔ 런처'; $k1 = $cOk }
            $t2 = '✖ 클라이언트'; $k2 = $cDanger; if ($st -and $st.Exe) { $t2 = '✔ 클라이언트'; $k2 = $cOk }
            $w1s = [Windows.Forms.TextRenderer]::MeasureText($t1 + '      ', $fontSmall).Width
            Draw-Txt $g $t1 $fontSmall (Rc ($x + (S 12)) ($hdrH + (S 130)) $w1s (S 18)) $k1 'Left,VerticalCenter,SingleLine'
            Draw-Txt $g $t2 $fontSmall (Rc ($x + (S 12) + $w1s) ($hdrH + (S 130)) ($slotW - (S 24) - $w1s) (S 18)) $k2 'Left,VerticalCenter,SingleLine'
            # 동작 (버튼)
            $ax = $x + (S 12); $ay = $hdrH + $slotH - (S 40); $bh = S 28
            $t2 = '목록에서 제거'
            $r2 = Rc $ax $ay ($slotW - (S 24)) $bh
            Draw-MiniBtn $g $r2 $t2 $cDanger (RGB 236 196 196)
            Add-Hit 'slot' $r2 'remove' $i
        } elseif ($i -eq $cnt) {
            Draw-Round $g $r $cCard $cDash 2 $true (S 10)
            Draw-Txt $g '＋' $fontBig (Rc $x ($hdrH + (S 34)) $slotW (S 30)) $cSub 'HorizontalCenter,VerticalCenter,SingleLine'
            Draw-Txt $g '클라이언트 추가' $fontBase (Rc $x ($hdrH + (S 66)) $slotW (S 22)) $cText 'HorizontalCenter,VerticalCenter,SingleLine'
            Draw-Txt $g '폴더를 드롭하거나 클릭' $fontSmall (Rc $x ($hdrH + (S 90)) $slotW (S 20)) $cSub 'HorizontalCenter,VerticalCenter,SingleLine'
            Add-Hit 'slot' $r 'add'
        } else {
            Draw-Round $g $r $cCard (RGB 220 220 220) 1 $true (S 10)
            Draw-Txt $g '비어 있음' $fontSmall $r (RGB 190 190 190) 'HorizontalCenter,VerticalCenter,SingleLine'
        }
    }
})

# ---------------------------------------------------------------- 링크 현황 카드

$cardGrid = New-Card
$lblGridTitle = New-Text '링크 현황' $fontBold $cText $cardGrid
$lblGridSub = New-Text '링크 상태를 변경하려면 항목을 체크 후 아래에서 작업을 선택하세요.' $fontSmall $cSub $cardGrid
$gridPanel = New-Object Windows.Forms.Panel
$gridPanel.BackColor = $cCard
Set-DoubleBuffered $gridPanel
$cardGrid.Controls.Add($gridPanel)

function Get-CellStyle([string]$kind) {
    switch ($kind) {
        'src'     { return @{ Fill = (RGB 238 245 253); Line = (RGB 188 215 243); Fore = $cText; Dash = $false } }
        'ok'      { return @{ Fill = (RGB 238 248 238); Line = (RGB 185 224 185); Fore = $cOk; Dash = $false } }
        'real'    { return @{ Fill = (RGB 250 250 250); Line = (RGB 205 205 205); Fore = (RGB 68 68 68); Dash = $false } }
        'real0'   { return @{ Fill = (RGB 250 250 250); Line = (RGB 205 205 205); Fore = (RGB 120 120 120); Dash = $false } }
        'none'    { return @{ Fill = (RGB 250 250 250); Line = (RGB 205 205 205); Fore = (RGB 68 68 68); Dash = $false } }
        'other'   { return @{ Fill = (RGB 255 246 232); Line = (RGB 242 209 155); Fore = (RGB 180 95 0); Dash = $false } }
        'broken'  { return @{ Fill = (RGB 253 240 238); Line = (RGB 240 185 178); Fore = $cDanger; Dash = $false } }
        'srclink' { return @{ Fill = (RGB 253 240 238); Line = (RGB 240 185 178); Fore = $cDanger; Dash = $false } }
        'bad'     { return @{ Fill = (RGB 253 240 238); Line = (RGB 240 185 178); Fore = $cDanger; Dash = $false } }
        'noexe'   { return @{ Fill = (RGB 253 240 238); Line = (RGB 240 185 178); Fore = $cDanger; Dash = $false } }
        default   { return @{ Fill = $cCard; Line = (RGB 200 200 200); Fore = (RGB 170 170 170); Dash = $true } }
    }
}

function Test-CellSelected($ci, [string]$key) { return $script:sel.ContainsKey("$ci|$key") }

# 열/행 전체 선택 대상 칸 (연결할 칸이 있으면 그 칸들, 없으면 해제할 칸들)
function Get-GroupPick($cells) {
    $sel = @()
    foreach ($c in @($cells)) { if ($c -and $c.Act -ne '') { $sel += $c } }
    $hasConn = $false
    foreach ($c in $sel) { if ($c.Act -eq 'conn') { $hasConn = $true } }
    $pick = @()
    foreach ($c in $sel) {
        if ($hasConn) { if ($c.Act -eq 'conn' -or $c.Act -eq 'both') { $pick += $c } }
        else { if ($c.Act -eq 'disc' -or $c.Act -eq 'both') { $pick += $c } }
    }
    return $pick
}
function Get-ColCells($ci) {
    $out = @()
    foreach ($it in $Items) {
        $cell = $script:grid.Cols[$ci].Cells[$it.Key]
        if ($cell.Act -ne '') { $out += [pscustomobject]@{ Ci = $ci; Key = $it.Key; Act = $cell.Act } }
    }
    return $out
}
function Get-RowCells([string]$key) {
    $out = @()
    for ($ci = 0; $ci -lt $script:grid.Cols.Count; $ci++) {
        $cell = $script:grid.Cols[$ci].Cells[$key]
        if ($cell.Act -ne '') { $out += [pscustomobject]@{ Ci = $ci; Key = $key; Act = $cell.Act } }
    }
    return $out
}
function Test-AllSelected($pick) {
    if (@($pick).Count -eq 0) { return $false }
    foreach ($p in @($pick)) { if (-not (Test-CellSelected $p.Ci $p.Key)) { return $false } }
    return $true
}

$gridPanel.Add_Paint({
    param($s, $e)
    $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'
    $g.Clear($cCard)
    $script:gridHits = @()
    $gd = $script:grid
    $w = $s.Width
    if (-not $gd -or $gd.Cols.Count -eq 0) {
        Draw-Txt $g '등록된 클라이언트가 없습니다. 위의 [자동 탐색]으로 클라이언트를 찾아 등록하세요.' $fontBase (Rc 0 0 $w $s.Height) $cSub 'HorizontalCenter,VerticalCenter,SingleLine'
        return
    }
    $labW = S 200; $headH = S 78; $rowH = S 56
    $n = $gd.Cols.Count
    $colW = [int][Math]::Floor(($w - $labW) / $n)
    Draw-Txt $g '폴더' $fontBase (Rc (S 8) (S 4) ($labW - (S 8)) (S 30)) $cSub 'Left,VerticalCenter,SingleLine'
    # 동기화 필요·업데이트 클라이언트 열: 머리부터 마지막 칸까지 연한 빨강 배경 (칸 색은 그대로)
    for ($ci = 0; $ci -lt $n; $ci++) {
        $col = $gd.Cols[$ci]
        $ssx = [string]$script:csync[$col.Path]
        if ($col.Role -ne 'src' -and ($ssx -eq 'need' -or $ssx -eq 'update' -or $ssx -eq 'newer')) {
            Draw-Round $g (Rc ($labW + $ci * $colW + (S 1)) 0 ($colW - (S 2)) ($headH + @($Items).Count * $rowH)) $cNeedFill $cNeedBand 1 $false (S 10)
        }
    }
    for ($ci = 0; $ci -lt $n; $ci++) {
        $col = $gd.Cols[$ci]
        $x = $labW + $ci * $colW
        $nameW = $colW - (S 40) - (S 70)
        $cst = $script:cstate[$col.Path]
        $hasL = [bool]($cst -and $cst.Launcher)
        $lc = $cDash; if ($hasL) { $lc = $cAccent }
        $lrect = Rc ($x + $colW - (S 12) - (S 70)) (S 4) (S 70) (S 30)
        Draw-Txt $g '런처 실행' $fontSmall $lrect $lc 'Right,VerticalCenter,SingleLine'
        if ($hasL) { Add-Hit 'grid' (Rc ($x + $colW - (S 76)) 0 (S 76) (S 36)) 'launch' $ci }
        if ($col.Role -eq 'src') {
            Draw-Txt $g $col.Name $fontBold (Rc ($x + (S 8)) (S 4) ($colW - (S 16) - (S 70)) (S 30)) $cText
        } else {
            $pick = @(Get-GroupPick (Get-ColCells $ci))
            $all = Test-AllSelected $pick
            $rb = Rc ($x + (S 8)) (S 10) (S 18) (S 18)
            if ($pick.Count -gt 0) { Draw-Check $g $rb $all } else { Draw-Round $g $rb (RGB 242 242 242) (RGB 205 205 205) 1.5 $false (S 4) }
            Draw-Txt $g $col.Name $fontBold (Rc ($x + (S 32)) (S 4) $nameW (S 30)) $cText
            if ($pick.Count -gt 0) { Add-Hit 'grid' (Rc $x 0 ($colW - (S 76)) (S 36)) 'col' $ci }
            elseif ([string]$script:csync[$col.Path] -eq 'newer') { Add-Hit 'grid' (Rc $x 0 ($colW - (S 76)) (S 36)) 'blocked' $ci }
        }
    }
    for ($ci = 0; $ci -lt $n; $ci++) {
        $x = $labW + $ci * $colW
        $col = $gd.Cols[$ci]
        $isS = ($col.Role -eq 'src')
        $bc = $cOk; $bt = '링크'; if ($isS) { $bc = $cAccent; $bt = '원본' }
        $by = S 42
        $bw1 = Draw-Badge $g ($x + (S 8)) $by $bt $bc (S 46)
        $bx2 = $x + (S 8) + $bw1 + (S 6)
        if ($isS) {
            $sver = $script:cver[$col.Path]
            if ($sver) { [void](Draw-Badge $g $bx2 $by $sver.Content $cAccent (S 46)) }
        } else {
            [void](Draw-Badge $g $bx2 $by (Get-SyncText ([string]$script:csync[$col.Path])) (Get-SyncColor ([string]$script:csync[$col.Path])) (S 46))
        }
    }
    $ri = 0
    foreach ($it in $Items) {
        $y = $headH + $ri * $rowH
        $pick = @(Get-GroupPick (Get-RowCells $it.Key))
        $all = Test-AllSelected $pick
        $rb = Rc (S 8) ($y + (S 10)) (S 18) (S 18)
        if ($pick.Count -gt 0) { Draw-Check $g $rb $all } else { Draw-Round $g $rb (RGB 242 242 242) (RGB 205 205 205) 1.5 $false (S 4) }
        Draw-Txt $g $it.Key $fontBold (Rc (S 32) ($y + (S 6)) ($labW - (S 40)) (S 26)) $cText
        if ($it.Quality) {
            $kw = [Windows.Forms.TextRenderer]::MeasureText($it.Key, $fontBold, (New-Object Drawing.Size(1000, 30)), [Windows.Forms.TextFormatFlags]'NoPadding').Width
            Draw-Txt $g ('(' + $it.Quality + ')') $fontSmall (Rc ((S 32) + $kw + (S 6)) ($y + (S 6)) ($labW - (S 40) - $kw - (S 6)) (S 26)) $cSub
        }
        $subp = $it.Sub -replace '^Client\\', ''
        Draw-Txt $g $subp $fontSmall (Rc (S 32) ($y + (S 32)) ($labW - (S 40)) (S 20)) $cSub
        if ($pick.Count -gt 0) { Add-Hit 'grid' (Rc 0 $y $labW $rowH) 'row' -1; $script:gridHits[$script:gridHits.Count - 1].K = $it.Key }
        for ($ci = 0; $ci -lt $n; $ci++) {
            $cell = $gd.Cols[$ci].Cells[$it.Key]
            $x = $labW + $ci * $colW
            $r = Rc ($x + (S 4)) ($y + (S 3)) ($colW - (S 8)) ($rowH - (S 6))
            $sty = Get-CellStyle $cell.Kind
            $selected = Test-CellSelected $ci $it.Key
            Draw-Round $g $r $sty.Fill $sty.Line 1 $sty.Dash (S 8)
            if ($selected) { Draw-Round $g (Rc ($r.X - 1) ($r.Y - 1) ($r.Width + 2) ($r.Height + 2)) $null $cAccent 2.5 $false (S 8) }
            $tw = $r.Width - (S 20); if ($cell.Act -ne '') { $tw = $r.Width - (S 44) }
            Draw-Txt $g $cell.Title $fontCell (Rc ($r.X + (S 10)) ($r.Y + (S 6)) $tw (S 22)) $sty.Fore
            $fl = 'Left,VerticalCenter,SingleLine,EndEllipsis'
            if ($cell.Kind -eq 'other' -or $cell.Kind -eq 'srclink') { $fl = 'Left,VerticalCenter,SingleLine,PathEllipsis' }
            if ($cell.Sub) { Draw-Txt $g $cell.Sub $fontSmall (Rc ($r.X + (S 10)) ($r.Y + (S 28)) ($r.Width - (S 20)) (S 20)) $cSub $fl }
            if ($cell.Act -ne '') {
                Draw-Check $g (Rc ($r.Right - (S 28)) ($r.Y + (S 8)) (S 16) (S 16)) $selected
                Add-Hit 'grid' $r 'cell' $ci
                $script:gridHits[$script:gridHits.Count - 1].K = $it.Key
            } elseif ($cell.Block) {
                Add-Hit 'grid' $r 'blocked' $ci
            }
        }
        $ri++
    }
})

# ---------------------------------------------------------------- 선택 정보 / 버튼 / 요약

$lblSelInfo = New-Object Windows.Forms.Label
$lblSelInfo.AutoSize = $false; $lblSelInfo.BackColor = (RGB 238 245 253); $lblSelInfo.ForeColor = (RGB 18 74 133)
$lblSelInfo.TextAlign = 'MiddleLeft'; $lblSelInfo.Padding = New-Object Windows.Forms.Padding((S 12), 0, (S 8), 0)
$lblSelInfo.Text = ''
$form.Controls.Add($lblSelInfo)

$mBtnConn  = New-Button '링크 연결' $true $form
$mBtnDisc  = New-Button '링크 해제' $false $form
$mBtnRef   = New-Button '새로 고침' $false $form
$mBtnBroken = New-Button '깨진 링크 정리' $false $form
$mBtnClean = New-Button '백업 삭제' $false $form
$mBtnSync  = New-Button '업데이트 후 동기화' $false $form
$mBtnSync.Tag.Style = 'danger'     # 빨간 버튼 (활성 조건은 Test-SyncNeeded 로 준비만 해 둠, 아직 적용하지 않음)
$lblSum = New-Object Windows.Forms.Label
$lblSum.AutoSize = $false; $lblSum.ForeColor = $cSub; $lblSum.BackColor = $cBg; $lblSum.TextAlign = 'MiddleLeft'
$form.Controls.Add($lblSum)

$createCtls = @($cardSrc, $cardDst, $lblArrow, $cardOpt, $btnPrev, $lblCap2, $btnRun, $btnUndo, $btnClean, $flowA1, $flowA2, $lblStatus)
$manageCtls = @($cardClients, $cardGrid, $lblSelInfo, $mBtnConn, $mBtnDisc, $mBtnRef, $mBtnBroken, $mBtnClean, $mBtnSync, $lblSum)
foreach ($c in $manageCtls) { $c.Visible = $false }

# ---------------------------------------------------------------- 현황 계산

function Build-Grid {
    $script:cstate = @{}; $script:clinked = @{}
    $script:cver = @{}; $script:csync = @{}
    $cols = @()
    $srcCl = $null
    foreach ($c in $script:clients) { if ($c.Role -eq 'src' -and -not $srcCl) { $srcCl = $c } }
    $ss = $null; $srcOk = $false
    if ($srcCl) { $ss = Get-State $srcCl.Path; $srcOk = [bool]($ss -and $ss.Exe) }
    $srcVer = $null
    if ($srcOk) { $srcVer = Get-ClientVersion $ss.Game }
    $srcInfo = @{}; $srcStat = @{}
    if ($srcOk) {
        foreach ($it in $Items) {
            $p = Join-Path $ss.Game $it.Sub
            $li = Get-LinkInfo $p
            $srcInfo[$it.Key] = $li
            if ($li.Kind -eq 'dir') { $srcStat[$it.Key] = Get-DirStat $p }
        }
    }
    $saved = [long]0; $backups = 0; $check = 0; $broken = 0
    $idx = 0
    foreach ($c in $script:clients) {
        $st = Get-State $c.Path
        $script:cstate[$c.Path] = $st
        $exeOk = [bool]($st -and $st.Exe)
        $ver = $null
        if ($exeOk) { $ver = Get-ClientVersion $st.Game }
        $script:cver[$c.Path] = $ver
        if ($c.Role -ne 'src') {
            $lk = [bool]($srcOk -and $exeOk -and (Test-LinkedToSource $ss.Game $st.Game))
            $script:csync[$c.Path] = 'unknown'
            if ($lk) { $script:csync[$c.Path] = Get-SyncState $srcVer $ver }
            elseif ($srcOk -and $exeOk) {
                # 링크가 없는 클라이언트: 설정 파일 버전과 launcherDownload\common 의 실제 설치 버전을 교차 확인한다.
                # (동기화 후 링크를 해제하며 백업을 복원하면 설정은 최신인데 내용이 있는 폴더는 옛 버전일 수 있음 → 낮은 쪽을 기준으로 본다)
                $effVer = $ver
                try {
                    $rv = Get-PackVersion $st.Game
                    if ($rv -and $ver -and ($rv.Major -lt $ver.Major -or ($rv.Major -eq $ver.Major -and $rv.Minor -lt $ver.Minor))) { $effVer = $rv }
                } catch { }
                $ss2 = Get-SyncState $srcVer $effVer
                if ($ss2 -eq 'need') {
                    $script:csync[$c.Path] = 'update'
                    if ($effVer -and $srcVer -and (([version]$effVer.Content) -gt ([version]$srcVer.Content))) { $script:csync[$c.Path] = 'newer' }   # 원본보다 높음: 원본을 먼저 업데이트
                } elseif ($ss2 -eq 'ok') { $script:csync[$c.Path] = 'current' }
            }   # 링크 없음 + 버전 낮음(다름): 해당 런처에서 직접 업데이트
        }
        $cells = @{}
        foreach ($it in $Items) {
            $li = @{ Kind = 'none' }
            if ($exeOk) { $li = Get-LinkInfo (Join-Path $st.Game $it.Sub) }
            $kind = ''; $act = ''; $stat = $null
            if ($c.Role -eq 'src') {
                $kind = Get-SrcCellKind $li $exeOk
                if ($kind -eq 'src') { $stat = $srcStat[$it.Key] }
            } else {
                $sp = ''; $si = $null
                if ($srcOk) { $sp = Join-Path $ss.Game $it.Sub; $si = $srcInfo[$it.Key] }
                $ck = Get-CellKind $si $li $sp $exeOk
                $kind = $ck.Kind; $act = $ck.Act
                $blk = $false
                if ($act -eq 'conn' -and [string]$script:csync[$c.Path] -eq 'newer') { $act = ''; $blk = $true }   # 원본보다 높은 버전: 연결 불가
                if ($kind -eq 'real') { $stat = Get-DirStat (Join-Path $st.Game $it.Sub) }
                if ($kind -eq 'ok' -and $srcStat[$it.Key]) { $saved += $srcStat[$it.Key].Bytes }
            }
            if ($kind -in @('broken', 'other', 'srclink', 'bad')) { $check++ }
            if ($kind -eq 'broken') { $broken++ }
            $lab = Get-CellLabel $kind $li $stat $srcOk
            if ($blk) { $lab.Sub = '연결 불가 · 원본보다 높은 버전' }
            $cells[$it.Key] = @{ Kind = $kind; Act = $act; Block = $blk; Title = $lab.Title; Sub = $lab.Sub; Bytes = $(if ($stat) { $stat.Bytes } else { [long]0 }) }
            if ($exeOk) { $backups += @(Get-ItemBackups $st.Game $it).Count }
        }
        $cols += @{ Idx = $idx; Name = $c.Name; Role = $c.Role; Path = $c.Path; ExeOk = $exeOk; Cells = $cells }
        $idx++
    }
    $script:grid = @{ Cols = $cols; Saved = $saved; Backups = $backups; Check = $check; Broken = $broken; HasSrc = $srcOk }
}

function Get-SelCells {
    $out = @()
    if (-not $script:grid) { return $out }
    for ($ci = 0; $ci -lt $script:grid.Cols.Count; $ci++) {
        foreach ($it in $Items) {
            if (Test-CellSelected $ci $it.Key) { $out += [pscustomobject]@{ Ci = $ci; Key = $it.Key } }
        }
    }
    return $out
}

function Update-ManageUi {
    $gd = $script:grid
    $cells = @(Get-SelCells)
    $acts = @(); $realBytes = [long]0
    foreach ($c in $cells) {
        $cell = $gd.Cols[$c.Ci].Cells[$c.Key]
        $acts += $cell.Act
        if ($cell.Kind -eq 'real') { $realBytes += $cell.Bytes }
    }
    $mode = Get-SelMode $acts
    if (-not $script:busy) {
        $mBtnConn.Enabled = ($gd -and $gd.HasSrc -and ($mode -eq 'conn' -or $mode -eq 'either'))
        $mBtnDisc.Enabled = ($mode -eq 'disc' -or $mode -eq 'either')
        $mBtnBroken.Enabled = [bool]($gd -and $gd.Broken -gt 0)
        $mBtnClean.Enabled = ($gd -and $gd.Backups -gt 0)
    }
    if ($cells.Count -eq 0) {
        $lblSelInfo.Text = '원하는 작업을 선택하세요.'
    } else {
        $parts = @()
        for ($ci = 0; $ci -lt $gd.Cols.Count; $ci++) {
            $ks = @($cells | Where-Object { $_.Ci -eq $ci } | ForEach-Object { $_.Key })
            if ($ks.Count -gt 0) { $parts += ('{0}: {1}' -f $gd.Cols[$ci].Name, ($ks -join ', ')) }
        }
        $t = ('선택 {0}칸  ·  {1}' -f $cells.Count, ($parts -join '  /  '))
        switch ($mode) {
            'conn'   { $t += ('  →  연결 시 약 {0} 절약 예상' -f (Format-Size $realBytes)) }
            'disc'   { $t += '  →  링크 해제 (백업 복원 · 원본에서 복사 · 비워두기 중 선택)' }
            'either' { $t += '  →  링크 연결 또는 링크 해제할 수 있습니다' }
            'mixed'  { $t += '  (연결할 칸과 해제할 칸은 한 번에 함께 선택할 수 없습니다)' }
        }
        $lblSelInfo.Text = $t
    }
    if ($gd) {
        $lblSum.Text = ('절약 중인 용량 약 {0}   ·   남은 백업 {1}개   ·   점검 필요 {2}건' -f (Format-Size $gd.Saved), $gd.Backups, $gd.Check)
        if ($gd.Check -gt 0) { $lblSum.ForeColor = $cDanger } else { $lblSum.ForeColor = $cSub }
    }
    $slotPanel.Invalidate(); $gridPanel.Invalidate()
}

function Refresh-Manage([bool]$clearCache = $false) {
    if ($clearCache) { $script:sizeCache = @{} }
    $form.UseWaitCursor = $true
    [Windows.Forms.Application]::DoEvents()
    try { Build-Grid } finally { $form.UseWaitCursor = $false }
    # 더 이상 선택할 수 없는 칸은 선택 해제
    foreach ($k in @($script:sel.Keys)) {
        $p = $k -split '\|'
        $ci = [int]$p[0]
        $ok = $false
        if ($ci -lt $script:grid.Cols.Count) { $cell = $script:grid.Cols[$ci].Cells[$p[1]]; if ($cell -and $cell.Act -ne '') { $ok = $true } }
        if (-not $ok) { $script:sel.Remove($k) }
    }
    Update-ManageUi
    Update-GuideAuto
}

# ---------------------------------------------------------------- 창 크기 / 탭 전환

function Fit-Window {
    if ($form.WindowState -ne 'Normal') { Do-Layout; return }
    $script:fitting = $true
    try {
        $script:autoSize = $true
        Do-Layout
        $want = $cardLog.Bottom + (S 16)
        $wa = [Windows.Forms.Screen]::FromControl($form).WorkingArea
        $frame = $form.Height - $form.ClientSize.Height
        $max = $wa.Height - $frame
        if ($want -gt $max) { $want = $max; $script:autoSize = $false }
        $script:autoH = $want
        $form.ClientSize = New-Object Drawing.Size($form.ClientSize.Width, $want)
        Do-Layout
        if ($form.Bottom -gt $wa.Bottom) { $form.Top = [Math]::Max($wa.Top, $wa.Bottom - $form.Height) }
        $form.Invalidate($true)
    } finally { $script:fitting = $false }
}

function Switch-Tab([string]$name) {
    if ($script:tab -eq $name) { return }
    $script:tab = $name
    foreach ($c in $createCtls) { $c.Visible = ($name -eq 'create') }
    foreach ($c in $manageCtls) { $c.Visible = ($name -eq 'manage') }
    foreach ($c in $repairCtls) { $c.Visible = ($name -eq 'repair') }
    $tabBar.Invalidate()
    if ($name -eq 'manage') {
        Refresh-Manage $true
        $script:manageShown = $true
    }
    # 점검 결과는 유지하고, 다른 탭에서 바뀌었을 수 있는 배지(원본/링크/일반)만 다시 확인한다
    if ($name -eq 'repair') { Update-CheckBadges; Update-RepairView 'client' }
    Fit-Window
}

# ---------------------------------------------------------------- 공용 대화상자

function New-DialogForm([string]$title, [int]$w, [int]$h) {
    $dg = New-Object Windows.Forms.Form
    $dg.Text = $title; $dg.Font = $fontBase; $dg.BackColor = $cBg; $dg.AutoScaleMode = 'None'
    $dg.FormBorderStyle = 'FixedDialog'; $dg.MaximizeBox = $false; $dg.MinimizeBox = $false
    $dg.ShowInTaskbar = $false; $dg.StartPosition = 'CenterParent'
    $dg.ClientSize = New-Object Drawing.Size((S $w), (S $h))
    return $dg
}
function Add-DlgControl($dg, $ctl, $x, $y, $w, $h) {
    $ctl.Location = New-Object Drawing.Point((S $x), (S $y))
    $ctl.Size = New-Object Drawing.Size((S $w), (S $h))
    $dg.Controls.Add($ctl)
    return $ctl
}
function New-DlgLabel([string]$text, $color = $null) {
    $l = New-Object Windows.Forms.Label
    $l.Text = $text; $l.BackColor = [Drawing.Color]::Transparent
    if ($color) { $l.ForeColor = $color } else { $l.ForeColor = $cText }
    return $l
}

# 앱 스타일 한 줄 입력칸: 둥근 테두리(포커스 시 파란색) 안에 테두리 없는 TextBox 를 넣음. 반환: TextBox
function New-InputBox($dg, [string]$text, [int]$max, $x, $y, $w, $h) {
    $pnl = New-Object Windows.Forms.Panel
    $pnl.BackColor = $cCard; $pnl.Cursor = 'IBeam'
    Set-DoubleBuffered $pnl
    $txt = New-Object Windows.Forms.TextBox
    $txt.BorderStyle = 'None'; $txt.BackColor = $cCard; $txt.ForeColor = $cText; $txt.Font = $fontBase
    $txt.Text = $text; $txt.MaxLength = $max
    $pnl.Tag = @{ Txt = $txt }
    $pnl.Controls.Add($txt)
    [void](Add-DlgControl $dg $pnl $x $y $w $h)
    $lay = {
        param($s, $e)
        $t = $s.Tag.Txt
        $t.Width = [Math]::Max(10, $s.Width - (S 20))
        $t.Location = New-Object Drawing.Point((S 10), [Math]::Max(0, [int](($s.Height - $t.PreferredHeight) / 2)))
    }
    $pnl.Add_SizeChanged($lay)
    & $lay $pnl $null
    $pnl.Add_Paint({
        param($s, $e)
        $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'
        $g.Clear($s.Parent.BackColor)
        $line = $cBorder; $lw = 1
        if ($s.Tag.Txt.Focused) { $line = $cAccent; $lw = 1.5 }
        Draw-Round $g (Rc 0 0 $s.Width $s.Height) $cCard $line $lw $false (S 8)
    })
    $pnl.Add_Click({ param($s, $e) $s.Tag.Txt.Focus() })
    $txt.Tag = $pnl
    $txt.Add_Enter({ param($s, $e) $s.Tag.Invalidate() })
    $txt.Add_Leave({ param($s, $e) $s.Tag.Invalidate() })
    return $txt
}

# 이름 입력 (취소하면 $null). $taken = 이미 사용 중인 이름
function Show-NameDialog([string]$title, [string]$prompt, [string]$default, [string[]]$taken) {
    $dg = New-DialogForm $title 420 170
    $script:nd = @{ Result = $null; Taken = $taken; Form = $dg }
    [void](Add-DlgControl $dg (New-DlgLabel $prompt) 16 16 388 22)
    $script:nd.Txt = New-InputBox $dg $default 20 16 44 388 30
    $btnOk = New-Button '확인' $true $dg
    $btnCancel = New-Button '취소' $false $dg
    [void](Add-DlgControl $dg $btnOk 188 108 100 34)
    [void](Add-DlgControl $dg $btnCancel 304 108 100 34)
    $dg.AcceptButton = $btnOk; $dg.CancelButton = $btnCancel
    $btnOk.Add_Click({
        $n = $script:nd.Txt.Text.Trim()
        if (-not $n) { [void][WWCLMsg]::Show($script:nd.Form, '이름을 입력해 주세요.', '이름', 'OK', 'Information'); return }
        if ($script:nd.Taken | Where-Object { $_ -ieq $n }) { [void][WWCLMsg]::Show($script:nd.Form, '이미 사용 중인 이름입니다.', '이름', 'OK', 'Information'); return }
        $script:nd.Result = $n
        $script:nd.Form.DialogResult = [Windows.Forms.DialogResult]::OK
    })
    $dg.Add_Shown({ $script:nd.Txt.Focus(); $script:nd.Txt.SelectAll() })
    [void]$dg.ShowDialog($form)
    $dg.Dispose()
    return $script:nd.Result
}

# 이름·종류 수정 창. 반환: @{ Name; Kind } 또는 $null
function Show-ClientEditDialog($c, [string[]]$taken) {
    $dg = New-DialogForm '이름·종류 수정' 440 250
    $script:ed = @{ Result = $null; Taken = $taken; Form = $dg }
    [void](Add-DlgControl $dg (New-DlgLabel ('[{0}] 의 새 이름' -f $c.Name)) 16 14 400 22)
    $script:ed.Txt = New-InputBox $dg $c.Name 20 16 40 400 30
    [void](Add-DlgControl $dg (New-DlgLabel '런처 종류') 16 82 400 22)
    $script:ed.Kr = New-KindRadios $dg 16 108 ([string]$c.Kind)
    $auto = Get-KRKindAuto $c.Path
    $h = '자동 판정 불가 (런처 설정·기록 없음)'; if ($auto) { $h = '자동 판정: ' + $auto + ' (' + (Get-KRKindSrcText $c.Path) + ')' }
    $hl = New-DlgLabel $h $cSub; $hl.Font = $fontSmall
    [void](Add-DlgControl $dg $hl 16 138 400 20)
    $btnOk = New-Button '확인' $true $dg
    $btnCancel = New-Button '취소' $false $dg
    [void](Add-DlgControl $dg $btnOk 208 170 100 34)
    [void](Add-DlgControl $dg $btnCancel 324 170 100 34)
    $dg.AcceptButton = $btnOk; $dg.CancelButton = $btnCancel
    $btnOk.Add_Click({
        $n = $script:ed.Txt.Text.Trim()
        if (-not $n) { [void][WWCLMsg]::Show($script:ed.Form, '이름을 입력해 주세요.', '이름', 'OK', 'Information'); return }
        if ($script:ed.Taken | Where-Object { $_ -ieq $n }) { [void][WWCLMsg]::Show($script:ed.Form, '이미 사용 중인 이름입니다.', '이름', 'OK', 'Information'); return }
        $script:ed.Result = @{ Name = $n; Kind = (Get-KindFromRadios $script:ed.Kr) }
        $script:ed.Form.DialogResult = [Windows.Forms.DialogResult]::OK
    })
    $dg.Add_Shown({ $script:ed.Txt.Focus(); $script:ed.Txt.SelectAll() })
    [void]$dg.ShowDialog($form)
    $dg.Dispose()
    return $script:ed.Result
}

# 등록 대화상자: 이름과 역할을 정한다. $entries = @(@{ Path; Suggest = 'src'|'link' })
# 반환: @(@{ Path; Name; Role }) 또는 $null
function Show-RegisterDialog($entries) {
    $entries = @($entries)
    $hasSrc = (@($script:clients | Where-Object { $_.Role -eq 'src' }).Count -gt 0)
    $rowH = 164
    $dg = New-DialogForm '클라이언트 속성 정하기' 580 (60 + $rowH * $entries.Count + 64)
    $script:rd = @{ Result = $null; Form = $dg; Rows = @(); HasSrc = $hasSrc }
    $lbl = New-DlgLabel '이름 및 속성을 정합니다. 등록 후 [✎ 수정]으로 바꿀 수 있습니다.' $cSub
    [void](Add-DlgControl $dg $lbl 16 12 548 22)
    $taken = @($script:clients | ForEach-Object { $_.Name })
    $y = 40
    foreach ($en in $entries) {
        $box = New-Object Windows.Forms.Panel
        $box.BackColor = $cCard   # 안에 놓이는 라디오·패널이 흰 카드 색을 물려받도록 (기본은 대화상자 회색)
        Set-DoubleBuffered $box
        $box.Add_Paint({
            param($p, $e)
            $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'
            $g.Clear($p.Parent.BackColor)
            Draw-Round $g (Rc 0 0 $p.Width $p.Height) $cCard $cBorder 1 $false (S 10)
        })
        [void](Add-DlgControl $dg $box 16 $y 548 ($rowH - 8))
        $lp = New-DlgLabel $en.Path $cText; $lp.Font = $fontBold; $lp.AutoEllipsis = $true
        [void](Add-DlgControl $box $lp 12 12 524 22)
        [void](Add-DlgControl $box (New-DlgLabel '이름') 12 46 50 22)
        $kAuto = Get-KRKindAuto $en.Path
        $nm = Get-DefaultName $taken
        if ($kAuto -and -not ($taken | Where-Object { $_ -ieq $kAuto })) { $nm = $kAuto }
        $taken += $nm
        $txt = New-InputBox $box $nm 20 66 40 220 30
        $pn = New-Object Windows.Forms.Panel
        $pn.BackColor = $cCard
        [void](Add-DlgControl $box $pn 300 38 236 34)
        $rbL = New-Object Windows.Forms.RadioButton; $rbL.Text = '링크 대상'
        $rbS = New-Object Windows.Forms.RadioButton; $rbS.Text = '원본'
        [void](Add-DlgControl $pn $rbL 0 4 100 26)
        [void](Add-DlgControl $pn $rbS 108 4 120 26)
        $stx = Get-State $en.Path
        $verOk = [bool]($stx -and $stx.Exe -and (Get-ClientVersion $stx.Game))
        $canSrc = [bool]($stx -and $stx.Launcher -and $stx.Exe -and $verOk -and (@(Get-LinkedFixed $stx.Game).Count -eq 0))
        if ($hasSrc -or -not $canSrc) { $rbS.Enabled = $false; $rbL.Checked = $true }
        elseif ($en.Suggest -eq 'src') { $rbS.Checked = $true } else { $rbL.Checked = $true }
        [void](Add-DlgControl $box (New-DlgLabel '런처 종류') 12 80 70 22)
        $kr = New-KindRadios $box 86 76 $kAuto
        $kh = '자동 판정 불가 · 직접 선택하세요 (런처 설정·기록 없음)'; if ($kAuto) { $kh = '자동 판정: ' + $kAuto + ' (' + (Get-KRKindSrcText $en.Path) + ')' }
        $hint = New-DlgLabel '' $cSub; $hint.Font = $fontSmall
        if ($hasSrc) { $hint.Text = '원본은 이미 등록되어 있습니다. 바꾸려면 기존 원본을 [목록에서 제거]한 뒤 등록하세요.' }
        elseif ($stx -and $stx.Exe -and -not $verOk) { $hint.Text = '버전 정보를 확인할 수 없는 클라이언트는 원본이 될 수 없습니다.' }
        elseif (-not $canSrc) { $hint.Text = '런처와 클라이언트가 모두 있고 실제 폴더를 가진 클라이언트만 원본이 될 수 있습니다.' }
        else { $hint.Text = '원본은 1개만 지정할 수 있습니다. 링크가 가리킬 실제 파일이 있는 클라이언트입니다.' }
        [void](Add-DlgControl $box $hint 12 106 524 22)
        $kl2 = New-DlgLabel $kh $cSub; $kl2.Font = $fontSmall
        [void](Add-DlgControl $box $kl2 12 130 524 22)
        $script:rd.Rows += @{ Path = $en.Path; Txt = $txt; RbSrc = $rbS; Kr = $kr }
        $y += $rowH
    }
    $btnOk = New-Button '등록' $true $dg
    $btnCancel = New-Button '취소' $false $dg
    [void](Add-DlgControl $dg $btnOk 348 ($y + 8) 100 34)
    [void](Add-DlgControl $dg $btnCancel 464 ($y + 8) 100 34)
    $dg.AcceptButton = $btnOk; $dg.CancelButton = $btnCancel
    $btnOk.Add_Click({
        $res = @(); $names = @(); $srcCnt = 0
        foreach ($r in $script:rd.Rows) {
            $n = $r.Txt.Text.Trim()
            if (-not $n) { [void][WWCLMsg]::Show($script:rd.Form, '이름을 입력해 주세요.', '등록', 'OK', 'Information'); return }
            if ($names | Where-Object { $_ -ieq $n }) { [void][WWCLMsg]::Show($script:rd.Form, ('같은 이름이 있습니다: ' + $n), '등록', 'OK', 'Information'); return }
            if ($script:clients | Where-Object { $_.Name -ieq $n }) { [void][WWCLMsg]::Show($script:rd.Form, ('이미 사용 중인 이름입니다: ' + $n), '등록', 'OK', 'Information'); return }
            $names += $n
            $role = 'link'; if ($r.RbSrc.Checked) { $role = 'src'; $srcCnt++ }
            $res += @{ Path = $r.Path; Name = $n; Role = $role; Kind = (Get-KindFromRadios $r.Kr) }
        }
        if ($srcCnt -gt 1) { [void][WWCLMsg]::Show($script:rd.Form, '원본은 1개만 지정할 수 있습니다.', '등록', 'OK', 'Information'); return }
        $kinds = @(); foreach ($c in $script:clients) { if ($c.Kind) { $kinds += [string]$c.Kind } }
        foreach ($x in $res) {
            if ($x.Kind -and ($kinds -contains $x.Kind)) {
                $akm = (('종류 [{0}] 은(는) 이미 등록되었거나 중복 선택되었습니다.' + "`r`n" + '같은 종류의 클라이언트가 둘 이상이면 서로 섞일 수 있습니다. 그래도 등록할까요?') -f $x.Kind)
                $ak = [WWCLMsg]::Show($script:rd.Form, $akm, '종류 중복', 'YesNo', 'Warning', 'Button2')
                if ($ak -ne 'Yes') { return }
                break
            }
            if ($x.Kind) { $kinds += $x.Kind }
        }
        $script:rd.Result = $res
        $script:rd.Form.DialogResult = [Windows.Forms.DialogResult]::OK
    })
    [void]$dg.ShowDialog($form)
    $dg.Dispose()
    return $script:rd.Result
}

# 등록 처리 (슬롯 수 확인 → 이름/역할 정하기 → 저장)
function Start-Register($paths, $suggest, [bool]$fromScan = $false) {
    $left = $MaxClients - $script:clients.Count
    if ($left -le 0) { Show-Warn ('클라이언트는 최대 {0}개까지 등록할 수 있습니다. 먼저 [목록에서 제거]로 자리를 비워 주세요.' -f $MaxClients) '알림'; return $false }
    $entries = @()
    foreach ($p in $paths) {
        $st = Get-State $p
        if (-not $st -or -not ($st.Launcher -or $st.Exe)) { Show-Warn ("명조 클라이언트(launcher.exe 또는 Wuthering Waves.exe)를 찾을 수 없습니다:`r`n" + $p) '알림'; continue }
        if ($script:clients | Where-Object { (Get-NormPath $_.Path) -ieq (Get-NormPath $st.Root) }) { Show-Warn ("이미 등록된 클라이언트입니다:`r`n" + $st.Root) '알림'; continue }
        if ($st.Exe -and -not (Get-ClientVersion $st.Game)) { Show-Warn (("버전 정보를 확인할 수 없습니다 ({0}).`r`n`r`n확인할 파일:`r`n" -f (Get-VersionWhy $st.Game)) + (Join-Path $st.Game 'launcherDownloadConfig.json')) '알림'; continue }
        if ($entries | Where-Object { $_.Path -ieq $st.Root }) { continue }
        # 이미 등록된 클라이언트나 이번에 함께 고른 클라이언트와 폴더가 서로 포함 관계이면 등록하지 않는다 (링크가 자기 자신을 가리키게 됨)
        $nest = $null
        foreach ($oc in $script:clients) { if (-not $nest -and (Test-Nested $oc.Path $st.Root)) { $nest = $oc.Name } }
        foreach ($oe in $entries) { if (-not $nest -and (Test-Nested $oe.Path $st.Root)) { $nest = $oe.Path } }
        if ($nest) { Show-Warn (("등록하려는 폴더가 '{0}' 와(과) 서로 포함 관계입니다. 클라이언트 폴더끼리는 겹칠 수 없습니다:`r`n" -f $nest) + $st.Root) '알림'; continue }
        $sg = 'link'
        if ($suggest -and $suggest[$st.Root]) { $sg = $suggest[$st.Root] }
        $entries += @{ Path = $st.Root; Suggest = $sg }
    }
    if ($entries.Count -eq 0) { return $false }
    if ($entries.Count -gt $left) {
        Show-Warn ('등록 가능한 자리는 {0}개입니다. 앞에서부터 {0}개만 등록합니다.' -f $left) '알림'
        $entries = @($entries | Select-Object -First $left)
    }
    $res = Show-RegisterDialog $entries
    if (-not $res) { return $false }
    # 탐색 창과 같은 기준: 원본과 버전이 달라 링크할 수 없는 클라이언트는 한 번 더 확인
    $srcG = ''
    $sx = @($res | Where-Object { $_.Role -eq 'src' })
    if ($sx.Count -gt 0) { $s0 = Get-State $sx[0].Path; if ($s0) { $srcG = $s0.Game } }
    else { foreach ($c in $script:clients) { if ($c.Role -eq 'src') { $s0 = Get-State $c.Path; if ($s0) { $srcG = $s0.Game } } } }
    $forcedLower = $false
    if ($srcG) {
        $keep = @()
        foreach ($r in $res) {
            if ($r.Role -ne 'link') { $keep += $r; continue }
            $d0 = Get-State $r.Path
            $cau = $null
            if ($d0 -and $d0.Exe -and (@(Get-LinkedFixed $d0.Game).Count -eq 0)) { $cau = Get-RegCaution $srcG $d0.Game }
            if ($cau) {
                # 탐색 창에서 고른 항목은 체크할 때 이미 확인했으므로 다시 묻지 않는다
                if (-not $fromScan) {
                    $ca = [WWCLMsg]::Show($form, ($r.Name + "`r`n" + $cau.Msg), [string]$cau.Tag, 'YesNo', 'Warning', 'Button2')
                    if ($ca -ne 'Yes') { Log ('[등록 취소] {0}  ({1})  {2}' -f $r.Name, $cau.Tag, $r.Path); continue }
                }
                if ($cau.Tag -eq '업데이트 필요') { $forcedLower = $true }
            }
            $keep += $r
        }
        $res = @($keep)
        if ($res.Count -eq 0) { return $false }
    }
    foreach ($r in $res) { $script:clients += @{ Name = $r.Name; Path = $r.Path; Role = $r.Role; Kind = [string]$r.Kind } }
    $script:clients = @(Sort-Clients $script:clients)
    [void](Save-AppSettings)
    foreach ($r in $res) { Log ('[등록] {0}  ({1}){2}  {3}' -f $r.Name, $(if ($r.Role -eq 'src') { '원본' } else { '링크 대상' }), $(if ($r.Kind) { ' · ' + $r.Kind } else { '' }), $r.Path) }
    $script:sel = @{}
    if ($script:tab -eq 'manage') { Refresh-Manage }
    # 원본보다 낮은 버전을 새로 등록한 경우: [업데이트 후 동기화] 순서 안내창을 띄운다 (탐색 창이 열려 있으면 닫힌 뒤에 띄움)
    if ($forcedLower) { if ($fromScan) { $script:pendingGuide = $true } else { $script:gwSeenUpd = $true; Show-GuideWindow $true 'update' } }
    return $true
}

# [링크 생성] 탭에서 링크를 만든 뒤, 아직 등록되지 않은 원본/대상을 [링크 관리] 목록에 등록할지 묻습니다.
function Offer-Register([string]$srcRoot, [string]$dstRoot) {
    $list = @(); $sug = @{}; $lines = @()
    foreach ($e in @(@{ P = $srcRoot; S = 'src'; L = '원본' }, @{ P = $dstRoot; S = 'link'; L = '대상' })) {
        if (-not $e.P) { continue }
        if ($script:clients | Where-Object { (Get-NormPath $_.Path) -ieq (Get-NormPath $e.P) }) { continue }
        $list += $e.P; $sug[$e.P] = $e.S; $lines += ('- {0}: {1}' -f $e.L, $e.P)
    }
    if ($list.Count -eq 0) { return }
    $ans = [WWCLMsg]::Show(("링크 관리 목록에 등록할까요?`r`n`r`n" + ($lines -join "`r`n")), '링크 관리에 등록', 'YesNo', 'Question')
    if ($ans -ne 'Yes') { return }
    [void](Start-Register $list $sug)
}

# ---------------------------------------------------------------- 탐색 대화상자

function Show-ScanDialog([string]$Mode = 'register', [string]$BaseGame = '', [bool]$NeedReal = $false) {
    $ttl = '클라이언트 탐색'
    $dg = New-DialogForm $ttl 880 624
    $sd = @{ Mode = $Mode; BaseGame = $BaseGame; NeedReal = $NeedReal; Picked = $null; Form = $dg; Rows = @(); Seen = @{}; Scroll = 0; Scanning = $false; Cancel = $false; CloseAfter = $false; Registered = $false; SbDrag = $false; SbY = 0; SbS = 0 }
    $script:sd = $sd

    $sd.Notice = New-Object Windows.Forms.Panel
    Set-DoubleBuffered $sd.Notice
    $sd.Notice.Add_TextChanged({ param($p, $e) $p.Invalidate() })
    $sd.Notice.Add_Paint({
        param($p, $e)
        $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'
        $g.Clear($p.Parent.BackColor)
        Draw-Round $g (Rc 0 0 $p.Width $p.Height) (RGB 238 245 253) (RGB 208 224 245) 1 $false (S 8)
        Draw-Txt $g $p.Text $fontBase (Rc (S 12) 0 ($p.Width - (S 24)) $p.Height) (RGB 18 74 133) 'Left,VerticalCenter,SingleLine,EndEllipsis'
    })
    [void](Add-DlgControl $dg $sd.Notice 16 12 848 34)
    $nt = '버전 오차가 있을 수 있습니다. 런처가 최신 버전인지 먼저 확인해 주세요.'
    if ($NeedReal) { $nt += "`r`n가능하면 최신 버전을 원본으로 지정해 주세요." }
    $sd.NoticeText = $nt
    $sd.NoticeR = New-Object Windows.Forms.Panel
    $sd.NoticeR.BackColor = $dg.BackColor
    Set-DoubleBuffered $sd.NoticeR
    $sd.NoticeR.Visible = ($Mode -eq 'pick')
    [void](Add-DlgControl $dg $sd.NoticeR 360 136 400 52)
    $nw = 0
    foreach ($ln in @($nt -split "`r`n")) { $lw = [Windows.Forms.TextRenderer]::MeasureText($ln, $fontSmall).Width; if ($lw -gt $nw) { $nw = $lw } }
    $nw = $nw + (S 36)
    $sd.NoticeR.Width = $nw; $sd.NoticeR.Left = (S 864) - $nw
    $sd.NoticeR.Add_Paint({
        param($p, $e)
        $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'
        $g.Clear($p.Parent.BackColor)
        $gp = Get-RoundPath 0.5 0.5 ($p.Width - 2) ($p.Height - 2) (S 8)
        $br = New-Object Drawing.SolidBrush([Drawing.Color]::White); $pen = New-Object Drawing.Pen((RGB 190 198 210), 1)
        $g.FillPath($br, $gp); $g.DrawPath($pen, $gp)
        $br.Dispose(); $pen.Dispose(); $gp.Dispose()
        $r = New-Object Drawing.Rectangle((S 8), (S 4), ($p.Width - (S 26)), ($p.Height - (S 8)))
        [Windows.Forms.TextRenderer]::DrawText($g, $script:sd.NoticeText, $fontSmall, $r, (RGB 52 68 92), [Windows.Forms.TextFormatFlags]'Right,VerticalCenter')
    })

    $ky = 62
    $lbDp = New-DlgLabel '탐색 정확도'; $lbDp.TextAlign = 'MiddleLeft'
    [void](Add-DlgControl $dg $lbDp 16 $ky 84 26)
    $sd.CmbAcc = New-Object Windows.Forms.ComboBox
    $sd.CmbAcc.DropDownStyle = 'DropDownList'
    [void]$sd.CmbAcc.Items.AddRange(@('빠름', '보통', '정확'))
    $sd.CmbAcc.SelectedIndex = @{ 3 = 0; 5 = 1; 7 = 2 }[[int]$script:settings.Depth]
    [void](Add-DlgControl $dg $sd.CmbAcc 104 $ky 84 26)
    $sd.CmbAcc.Visible = $false   # 선택값 보관용 (화면에는 아래 칩으로 표시)
    $sd.AccChips = @()
    for ($ai = 0; $ai -lt 3; $ai++) {
        $ch = New-Object Windows.Forms.Panel
        $ch.BackColor = $dg.BackColor; $ch.Cursor = 'Hand'
        Set-DoubleBuffered $ch
        $ch.Tag = @{ Idx = $ai; Text = @('빠름', '보통', '정확')[$ai] }
        $ch.Add_Paint({
            param($c, $e)
            $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'
            $on = ($script:sd.CmbAcc.SelectedIndex -eq [int]$c.Tag.Idx)
            $g.Clear($c.Parent.BackColor)
            $gp = Get-RoundPath 0.5 0.5 ($c.Width - 2) ($c.Height - 2) (S 6)
            if ($on) { $fc = $cAccent; $lc = $cAccent; $tc = [Drawing.Color]::White } else { $fc = $cCard; $lc = $cBorder; $tc = $cText }
            $br = New-Object Drawing.SolidBrush($fc); $pen = New-Object Drawing.Pen($lc, 1)
            $g.FillPath($br, $gp); $g.DrawPath($pen, $gp); $br.Dispose(); $pen.Dispose(); $gp.Dispose()
            $rc = New-Object Drawing.Rectangle(1, 0, $c.Width, $c.Height)
            [Windows.Forms.TextRenderer]::DrawText($g, [string]$c.Tag.Text, $fontBase, $rc, $tc, [Windows.Forms.TextFormatFlags]'HorizontalCenter,VerticalCenter,SingleLine,NoPadding')
        })
        $ch.Add_Click({
            param($c, $e)
            $script:sd.CmbAcc.SelectedIndex = [int]$c.Tag.Idx
            foreach ($o in $script:sd.AccChips) { $o.Invalidate() }
        })
        [void](Add-DlgControl $dg $ch (104 + $ai * 56) $ky 52 26)
        $sd.AccChips += $ch
    }
    $lbDr = New-DlgLabel '드라이브'; $lbDr.TextAlign = 'MiddleLeft'
    [void](Add-DlgControl $dg $lbDr 288 $ky 76 26)
    $sd.Drives = @()
    $dx = 366
    foreach ($d in @([IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -eq 'Fixed' -and $_.IsReady })) {
        $cb = New-Object Windows.Forms.CheckBox; $cb.Text = $d.Name.TrimEnd('\'); $cb.AutoSize = $false; $cb.Checked = $true
        $cb.TextAlign = 'MiddleLeft'; $cb.CheckAlign = 'MiddleLeft'
        [void](Add-DlgControl $dg $cb $dx $ky 48 26); $dx += 48
        $sd.Drives += $cb
    }

    $sd.BtnStart = New-Button '탐색 시작' $true $dg; $sd.BtnStart.Font = $fontBold
    $sd.BtnStop = New-Button '중지' $false $dg; $sd.BtnStop.Enabled = $false
    # [탐색 시작] 은 파란 버튼, 오른쪽 위에 [중지] 와 나란히 배치
    [void](Add-DlgControl $dg $sd.BtnStart 666 ($ky - 4) 110 34)
    [void](Add-DlgControl $dg $sd.BtnStop 784 ($ky - 4) 80 34)
    # 상태 줄: 처음(안내)에는 [탐색 시작] 버튼 그림이 들어간 문장, 탐색 중/후에는 일반 문장
    $sd.LblStatus = New-Object Windows.Forms.Panel
    Set-DoubleBuffered $sd.LblStatus
    $sd.LblStatus.BackColor = $dg.BackColor
    $sd.Idle = $true
    $sd.LblStatus.Add_TextChanged({ param($p, $e) $script:sd.Idle = $false; $p.Invalidate() })
    $sd.LblStatus.Add_Paint({
        param($p, $e)
        $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'
        $g.Clear($p.BackColor)
        if ($script:sd.Idle) {
            # 링크 관리 탭에는 [폴더 찾기] 버튼이 없다
            $how = '[폴더 찾기] 또는 폴더 드롭으로'; if ($script:sd.Mode -eq 'register') { $how = '링크 관리 탭에 폴더를 드롭해' }
            $segs = @(@{ T = '탐색 시작'; K = 'btn'; C = $cAccent }, @{ T = ('으로 저장소 전체를 스캔합니다. 결과가 없으면 ' + $how + ' 수동 추가해주세요.'); A = $true })
            Draw-Segs $g $segs 0 ([int](($p.Height - (S 24)) / 2)) $cSub
        } else {
            $r = New-Object Drawing.Rectangle(0, 0, $p.Width, $p.Height)
            [Windows.Forms.TextRenderer]::DrawText($g, $p.Text, $fontBase, $r, $cSub, [Windows.Forms.TextFormatFlags]'Left,VerticalCenter,EndEllipsis,WordBreak')
        }
    })
    [void](Add-DlgControl $dg $sd.LblStatus 16 100 848 36)
    $sd.Prog = New-Object Windows.Forms.ProgressBar; $sd.Prog.Style = 'Marquee'; $sd.Prog.MarqueeAnimationSpeed = 30; $sd.Prog.Visible = $false
    [void](Add-DlgControl $dg $sd.Prog 16 142 848 6)

    $sd.LblList = New-DlgLabel '' $cText; $sd.LblList.Font = $fontBold
    [void](Add-DlgControl $dg $sd.LblList 16 154 848 22)

    $sd.List = New-Object Windows.Forms.Panel
    $sd.List.BackColor = $cCard; $sd.List.BorderStyle = 'None'
    $sd.List.Add_SizeChanged({ param($b, $e)
        if ($b.Width -gt 0 -and $b.Height -gt 0) { $gp = Get-RoundPath 0 0 $b.Width $b.Height (S 10); $b.Region = New-Object Drawing.Region($gp); $gp.Dispose() } })
    $sd.List.Add_Paint({ param($b, $e)
        $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'
        Draw-Round $g (Rc 0 0 $b.Width $b.Height) $null (RGB 205 210 218) 1 $false (S 10) })
    Set-DoubleBuffered $sd.List
    [void](Add-DlgControl $dg $sd.List 16 180 848 370)

    $regText = '선택 항목 등록'; if ($Mode -eq 'pick') { $regText = '이 폴더 선택' } elseif ($Mode -eq 'check') { $regText = '점검 목록에 추가' }
    $sd.BtnReg = New-Button $regText $true $dg; $sd.BtnReg.Font = $fontBold
    $btnClose = New-Button '닫기' $false $dg
    [void](Add-DlgControl $dg $sd.BtnReg 16 564 150 38)
    [void](Add-DlgControl $dg $btnClose 748 564 116 38)
    # 등록용 탐색 창에서만: 체크한 항목을 한 번에 모두 해제 (선택 창은 라디오라 해당 없음)
    $sd.BtnClr = $null
    $msgX = 182; $msgW = 556
    if ($Mode -ne 'pick') {
        $sd.BtnClr = New-Button '선택 모두 해제' $false $dg; $sd.BtnClr.Enabled = $false
        [void](Add-DlgControl $dg $sd.BtnClr 182 564 130 38)
        $msgX = 326; $msgW = 412
    }
    $sd.LblMsg = New-DlgLabel '' $cSub; $sd.LblMsg.AutoEllipsis = $false; $sd.LblMsg.TextAlign = 'MiddleLeft'
    [void](Add-DlgControl $dg $sd.LblMsg $msgX 564 $msgW 40)

    if ($Mode -eq 'pick') {
        $sd.Notice.Visible = $false
        $shift = S 46
        $limit = $sd.BtnReg.Top - 1
        foreach ($c in @($dg.Controls)) {
            if ($c -eq $sd.Notice) { continue }
            if ($c.Top -lt $limit) { $c.Top = $c.Top - $shift }
        }
        $sd.List.Height = $sd.List.Height + $shift
        $gap = S 14
        $sd.LblList.Top = $sd.LblList.Top + $gap; $sd.List.Top = $sd.List.Top + $gap; $sd.List.Height = $sd.List.Height - $gap
        $sd.LblList.Width = (S 340)
        $sd.Prog.Width = (S 396)
    }

    # ---- 보조 함수 (스크립트 범위 변수 $script:sd 사용)
    $script:sdSlotsLeft = { if ($script:sd.Mode -eq 'check') { 999 } else { $MaxClients - $script:clients.Count } }
    $script:sdUpdateTexts = {
        $left = & $script:sdSlotsLeft
        if ($script:sd.Mode -eq 'pick') {
            $script:sd.LblList.Text = ('찾은 클라이언트 {0}개' -f $script:sd.Rows.Count)
            $script:sd.List.Invalidate()
            return
        }
        if ($script:sd.Mode -eq 'check') {
            $cnt = @($script:sd.Rows | Where-Object { $_.Checked }).Count
            $script:sd.Notice.Text = 'ⓘ  체크한 클라이언트를 점검 목록에 추가합니다. 링크 관리에는 등록되지 않습니다.'
            $script:sd.LblList.Text = ('찾은 클라이언트 {0}개   (선택 {1})' -f $script:sd.Rows.Count, $cnt)
            $script:sd.BtnClr.Enabled = ($cnt -gt 0); $script:sd.List.Invalidate()
            return
        }
        $script:sd.Notice.Text = ('ⓘ  클라이언트는 최대 {0}개(원본 1개 + 링크 {1}개)까지 등록·관리할 수 있습니다.     현재 등록 {2}개 · 추가 가능 {3}개' -f $MaxClients, ($MaxClients - 1), $script:clients.Count, $left)
        $cnt = @($script:sd.Rows | Where-Object { $_.Checked }).Count
        $script:sd.LblList.Text = ('찾은 클라이언트 {0}개   (체크한 항목을 등록 · 선택 {1}/{2})' -f $script:sd.Rows.Count, $cnt, $left)
        if ($script:sd.BtnClr) { $script:sd.BtnClr.Enabled = ($cnt -gt 0) }
        $script:sd.List.Invalidate()
    }
    $script:sdRefreshRoles = {
        if ($script:sd.Mode -eq 'check') {
            foreach ($r in $script:sd.Rows) {
                $r.Role = ''; $r.Sub = ''; $r.NoPick = $false; $r.NoPickMsg = ''; $r.Tag = '추가 가능'; $r.Lvl = 'ok'
                if ($r.Flat) { $r.Tag = '구조 다름'; $r.Sub = '구버전 Steam · 점검 불가'; $r.Lvl = 'bad'; $r.NoPick = $true }
                elseif ($r.Already) { $r.Tag = '추가됨'; $r.Sub = '이미 점검 목록에 있음'; $r.Lvl = 'bad' }
                elseif (-not $r.An -or -not ($r.An.Exe -or $r.An.Part)) { $r.Tag = '클라이언트 없음'; $r.Sub = '점검할 게임 파일이 없음'; $r.Lvl = 'bad'; $r.NoPick = $true }
                if ($r.NoPick) { $r.Checked = $false }
            }
            return
        }
        if ($script:sd.Mode -eq 'pick') {
            # 원본 후보 순위: 1) 버전이 높은 쪽  2) 다른 클라이언트가 이미 연결해 쓰는 쪽(연결 수 많은 쪽)  3) 용량이 큰 쪽
            #  셋 다 같은 후보가 둘 이상이면 자동 추천 대신 '원본 후보'로 표시하고 직접 선택하게 함
            $rec = $null; $tied = @()
            $linkedBy = @{}
            if ($script:sd.NeedReal) {
                foreach ($c in $script:sd.Rows) {
                    if ($c.Flat -or -not $c.An -or -not $c.An.Exe -or $c.An.Linked -or -not $c.An.Ver) { continue }
                    $n = 0
                    foreach ($o in $script:sd.Rows) {
                        if ($o -eq $c -or $o.Flat -or -not $o.An) { continue }
                        foreach ($lg in @($o.An.LinkGames)) { if ((Get-NormPath $lg) -ieq (Get-NormPath $c.An.Game)) { $n++; break } }
                    }
                    $linkedBy[$c.Root] = $n
                    if (-not $rec) { $rec = $c; continue }
                    $va = [version]$c.An.Ver.Content; $vb = [version]$rec.An.Ver.Content
                    $nb = [int]$linkedBy[$rec.Root]
                    if ($va -gt $vb -or ($va -eq $vb -and ($n -gt $nb -or ($n -eq $nb -and $c.An.Bytes -gt $rec.An.Bytes)))) { $rec = $c }
                }
                if ($rec) {
                    foreach ($c in $script:sd.Rows) {
                        if (-not $linkedBy.ContainsKey($c.Root)) { continue }
                        if (([version]$c.An.Ver.Content) -eq ([version]$rec.An.Ver.Content) -and [int]$linkedBy[$c.Root] -eq [int]$linkedBy[$rec.Root] -and $c.An.Bytes -eq $rec.An.Bytes) { $tied += $c }
                    }
                }
            }
            # 링크 탐색에서 원본이 아직 없으면 모든 행을 선택 불가로 둔다 (원본 지정 후 다시 판정)
            $noSrc = [bool](-not $script:sd.NeedReal -and -not $script:sd.BaseGame)
            $noSrcMsg = ''   # 설명 줄('원본을 먼저 지정 후 작업 가능')로 충분해 행 클릭 안내는 없음
            $noSrcSub = '원본을 먼저 지정 후 작업 가능'
            # 원본은 지정됐지만 원본의 버전을 읽을 수 없으면 이식 대상도 선택 불가
            $srcBad = [bool]($script:sd.BaseGame -and -not (Get-ClientVersion $script:sd.BaseGame))
            $srcBadMsg = ''; if ($srcBad) { $srcBadMsg = ("원본의 버전 정보를 확인할 수 없습니다 ({0}).`r`n`r`n확인할 파일:`r`n{1}" -f (Get-VersionWhy $script:sd.BaseGame), (Join-Path $script:sd.BaseGame 'launcherDownloadConfig.json')) }
            foreach ($r in $script:sd.Rows) {
                $r.Role = ''; $r.Tag = ''; $r.Sub = ''; $r.Lvl = ''; $r.NoPick = $false
                $r.NoPickMsg = ''
                if ($script:sd.NeedReal -and $r.An -and $r.An.Linked) { $r.NoPick = $true; $r.Tag = '링크 클라이언트'; $r.Sub = '실제 파일 없음 · 원본으로 선택 불가'; $r.Lvl = 'done'; continue }
                if ($script:sd.BaseGame -and $r.An -and $r.An.Game -and ((Get-NormPath $r.An.Game) -ieq (Get-NormPath $script:sd.BaseGame))) { $r.NoPick = $true; $r.Tag = '원본과 동일'; $r.Sub = '원본으로 지정한 클라이언트'; $r.Lvl = 'bad'; continue }
                if ($r.Flat) { $r.Tag = '구조 다름'; $r.Sub = '구버전 Steam · 작업 불가'; $r.Lvl = 'bad'; continue }
                if ($r.An -and $r.An.Part) {
                    $r.Tag = '부분 복구 필요'; $r.Lvl = 'seed'; $r.Sub = '파일 일부만 있음 · 런처 [게임 복구] 진행'
                    if ($script:sd.NeedReal) { $r.NoPick = $true }
                    if ($noSrc) { $r.NoPick = $true; $r.NoPickMsg = $noSrcMsg; $r.Sub = $noSrcSub }
                    if ($srcBad) { $r.NoPick = $true; $r.NoPickMsg = $srcBadMsg; $r.Sub = '원본의 버전 정보 확인 불가' }
                    continue
                }
                if ($r.An -and $r.An.Seed) {
                    if ($script:sd.NeedReal) { $r.NoPick = $true; $r.Tag = '클라이언트 없음'; $r.Lvl = 'bad'; $r.Sub = '원본으로 선택 불가'; continue }
                    $r.Tag = '이식 가능'; $r.Lvl = 'seed'; $r.Sub = '원본 클라이언트 기반의 이식·링크 가능'
                    if ($noSrc) { $r.NoPick = $true; $r.NoPickMsg = $noSrcMsg; $r.Sub = $noSrcSub }
                    if ($srcBad) { $r.NoPick = $true; $r.NoPickMsg = $srcBadMsg; $r.Sub = '원본의 버전 정보 확인 불가' }
                    continue
                }
                # 클라이언트 파일은 있는데 버전을 읽지 못함: 미확인 (원본 지정과 관계없이 선택 불가)
                if ($r.An -and $r.An.Exe -and -not $r.An.Ver) {
                    $why = Get-VersionWhy $r.An.Game
                    $r.Tag = '미확인'; $r.Lvl = 'bad'; $r.Sub = ('버전 정보 확인 불가 · ' + $why); $r.NoPick = $true
                    $r.NoPickMsg = ("버전 정보를 확인할 수 없습니다 ({0}).`r`n`r`n확인할 파일:`r`n{1}" -f $why, (Join-Path $r.An.Game 'launcherDownloadConfig.json'))
                    continue
                }
                if ($tied.Count -gt 1 -and ($tied -contains $r)) { $r.Tag = '원본 후보'; $r.Lvl = 'src'; $r.Sub = '최신 버전·용량 동일 (직접 선택)'; if ([int]$linkedBy[$r.Root] -gt 0) { $r.Sub = ('최신 버전·연결 {0}개 동일 (직접 선택)' -f [int]$linkedBy[$r.Root]) }; continue }
                if ($rec -and $r -eq $rec) { $r.Role = 'src'; $r.Tag = '원본 추천'; $r.Lvl = 'src'; $r.Sub = '최신 버전'; if ([int]$linkedBy[$r.Root] -gt 0) { $r.Sub = ('최신 버전 · {0}개 클라이언트가 연결 중' -f [int]$linkedBy[$r.Root]) }; continue }
                if ($script:sd.BaseGame -and $r.An -and $r.An.Game) {
                    $lp = Get-LinkProgress $script:sd.BaseGame $r.An.Game
                    if ($lp.Any) {
                        $r.Lvl = 'done'
                        if ($lp.Done) {
                            $r.Tag = '링크 구성됨'; $r.Sub = '링크됨'
                            if ($lp.Quality.Count -gt 0) { $r.Sub = ('링크됨 (' + ($lp.Quality -join ', ') + ')') }
                        } else {
                            $r.Tag = '일부 링크됨'
                            $pt = @()
                            if ($lp.Missing.Count -gt 0) { $pt += ('남은 폴더: ' + ($lp.Missing -join ', ')) }
                            if ($lp.NeedQuality) { $pt += '품질 리소스 링크 필요' }
                            $r.Sub = ($pt -join ' · ')
                        }
                        continue
                    }
                }
                if ($script:sd.BaseGame) {
                    $cv = Get-LinkCompat $script:sd.BaseGame $r.An.Game @('Paks', 'UHD')
                    $r.Lvl = $cv.Level
                    if ($cv.Level -eq 'ok' -or $cv.Level -eq 'patch') { $r.Tag = '링크 가능'; $r.Sub = ''; if ($cv.Level -eq 'patch') { $r.Sub = '패치 버전이 다르므로 업데이트 권장' } }
                    elseif ($cv.Level -eq 'minor') {
                        $sv2 = Get-ClientVersion $script:sd.BaseGame
                        if ($sv2 -and $r.An.Ver -and (([version]$r.An.Ver.Content) -lt ([version]$sv2.Content))) {
                            $r.Tag = '업데이트 필요'; $r.Sub = '런처 실행하여 업데이트'
                            $r.NoPickMsg = ("대상 클라이언트의 버전이 원본보다 낮습니다 (원본 {0} · 대상 {1}).`r`n해당 런처를 실행하여 최신 버전으로 업데이트한 뒤 다시 선택하세요." -f $sv2.Content, $r.An.Ver.Content)
                        } else {
                            $r.Tag = '링크 불가'; $r.Sub = '원본보다 최신 버전'
                            $r.NoPickMsg = "대상이 원본보다 최신 버전입니다.`r`n원본 런처를 실행하여 먼저 업데이트하거나, 최신 쪽을 원본으로 선택하세요."
                        }
                        $r.NoPick = $true
                    }
                    else {
                        # 대상은 버전을 읽었으므로 원본 쪽을 읽지 못한 경우
                        $why = Get-VersionWhy $script:sd.BaseGame
                        $r.Tag = '미확인'; $r.Lvl = 'bad'; $r.Sub = '원본의 버전 정보 확인 불가'; $r.NoPick = $true
                        $r.NoPickMsg = ("원본의 버전 정보를 확인할 수 없습니다 ({0}).`r`n`r`n확인할 파일:`r`n{1}" -f $why, (Join-Path $script:sd.BaseGame 'launcherDownloadConfig.json'))
                    }
                } elseif ($r.An -and $r.An.Ver) {
                    $r.Tag = '버전 ' + $r.An.Ver.Content; $r.Lvl = 'ok'
                    if ($noSrc) { $r.Lvl = 'bad'; $r.Sub = $noSrcSub; $r.NoPick = $true; $r.NoPickMsg = $noSrcMsg }
                }
            }
            return
        }
        $src = $null
        foreach ($c in $script:clients) { if ($c.Role -eq 'src') { $src = $c } }
        $sg = ''; if ($src) { $st = Get-State $src.Path; if ($st) { $sg = $st.Game } }
        Set-RoleSuggestions $script:sd.Rows ([bool]$src) $sg
    }
    $script:sdAddRow = {
        param([string]$root, [bool]$flat = $false)
        if ($flat) {
            $fk = $root.ToLowerInvariant()
            if ($script:sd.Seen.ContainsKey($fk)) { return $false }
            $script:sd.Seen[$fk] = $true
            $script:sd.Rows += @{ Root = $root; An = $null; Already = $false; Flat = $true; NoPick = $false; Checked = $false; Role = ''; Tag = ''; Sub = ''; Lvl = '' }
            & $script:sdRefreshRoles
            & $script:sdUpdateTexts
            return $true
        }
        $st = Get-State $root
        if (-not $st) { return $false }
        $key = $st.Root.ToLowerInvariant()
        if ($script:sd.Seen.ContainsKey($key)) { return $false }
        $script:sd.Seen[$key] = $true
        $regd = $script:clients; if ($script:sd.Mode -eq 'check') { $regd = $script:checks }
        $already = [bool]($regd | Where-Object { (Get-NormPath $_.Path) -ieq (Get-NormPath $st.Root) })
        $an = Get-ClientAnalysis $st.Root $script:sd.BaseGame
        $row = @{ Root = $st.Root; An = $an; Already = $already; Flat = $false; NoPick = $false; Checked = $false; Role = ''; Tag = ''; Sub = ''; Lvl = '' }
        $left = & $script:sdSlotsLeft
        $cnt = @($script:sd.Rows | Where-Object { $_.Checked }).Count
        if ($script:sd.Mode -ne 'pick' -and -not $already -and $cnt -lt $left) { $row.Checked = $true }
        $script:sd.Rows += $row
        & $script:sdRefreshRoles
        & $script:sdUpdateTexts
        return $true
    }

    # ---- 목록 그리기
    $script:sdRowH = (S 78); $script:sdHeadH = (S 28)
    # 스크롤바 위치 계산: 오른쪽에 스크롤바 자리를 항상 비워 두고(경로 칸을 줄여 확보), 넘칠 때만 그림
    $script:sdScroll = {
        param($s)
        $view = $s.ClientSize.Height - $script:sdHeadH
        $total = @($script:sd.Rows).Count * $script:sdRowH
        $max = [Math]::Max(0, $total - $view)
        $trackY = $script:sdHeadH + (S 6); $trackH = [Math]::Max(1, $view - (S 12))
        $thumbH = $trackH; $thumbY = $trackY
        if ($max -gt 0) {
            $thumbH = [Math]::Min($trackH, [Math]::Max((S 34), [int]($trackH * $view / $total)))
            $sc = [Math]::Min($max, [Math]::Max(0, [int]$script:sd.Scroll))
            $thumbY = $trackY + [int](($trackH - $thumbH) * $sc / $max)
        }
        return @{ Max = $max; View = $view; TrackX = ($s.ClientSize.Width - (S 14)); TrackY = $trackY; TrackH = $trackH; ThumbY = $thumbY; ThumbH = $thumbH }
    }
    $sd.List.Add_Paint({
        param($s, $e)
        $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'
        $fw = $s.ClientSize.Width
        $w = $fw - (S 18)
        $x0 = @((S 8), (S 40), (S 372), (S 502), (S 678))
        $heads = @('', '경로', '확인', '링크 대상 폴더 상태', '제안')
        for ($i = 1; $i -lt 5; $i++) { Draw-Txt $g $heads[$i] $fontSmall (Rc $x0[$i] 0 ($w - $x0[$i]) $script:sdHeadH) $cSub }
        $pen = New-Object Drawing.Pen($cBorder, 1); $g.DrawLine($pen, 0, $script:sdHeadH, $fw, $script:sdHeadH); $pen.Dispose()
        $rows = @($script:sd.Rows)
        if ($rows.Count -eq 0) {
            Draw-Txt $g '[탐색 시작]을 누르면 찾은 클라이언트가 여기에 표시됩니다.' $fontBase (Rc 0 $script:sdHeadH $fw ($s.ClientSize.Height - $script:sdHeadH)) $cSub 'HorizontalCenter,VerticalCenter,SingleLine'
            return
        }
        $g.SetClip((Rc 0 $script:sdHeadH $fw ($s.ClientSize.Height - $script:sdHeadH)))
        for ($i = 0; $i -lt $rows.Count; $i++) {
            $r = $rows[$i]
            $y = $script:sdHeadH + $i * $script:sdRowH - $script:sd.Scroll
            if ($y + $script:sdRowH -lt $script:sdHeadH -or $y -gt $s.ClientSize.Height) { continue }
            $dim = ($r.Already -and $script:sd.Mode -ne 'pick')
            $isFlat = [bool]$r.Flat
            $tc = $cText; if ($dim) { $tc = (RGB 170 170 170) }
            if ($script:sd.Mode -eq 'pick') { Draw-Radio $g (Rc $x0[0] ($y + (S 29)) (S 20) (S 20)) ([bool]$r.Checked) ([bool]($isFlat -or $r.NoPick)) }
            elseif ($dim -or $isFlat -or $r.NoPick) { Draw-Round $g (Rc $x0[0] ($y + (S 29)) (S 18) (S 18)) (RGB 242 242 242) (RGB 205 205 205) 1.5 $false (S 4) }
            else { Draw-Check $g (Rc $x0[0] ($y + (S 29)) (S 18) (S 18)) ([bool]$r.Checked) }
            Draw-Txt $g (Get-WrappedPath ([string]$r.Root) $fontPath ($x0[2] - $x0[1] - (S 10)) 3) $fontPath (Rc $x0[1] ($y + (S 6)) ($x0[2] - $x0[1] - (S 10)) ($script:sdRowH - (S 12))) $tc 'Left,Top,WordBreak,EndEllipsis'
            $an = $r.An
            if ($isFlat) {
                Draw-Txt $g '구버전 Steam 구조 (launcher.exe 없음)' $fontBase (Rc $x0[2] ($y + (S 6)) ($x0[4] - $x0[2] - (S 10)) ($script:sdRowH - (S 12))) $cSub 'Left,Top,WordBreak,EndEllipsis'
            } elseif ($an) {
                $l1 = '✖ 런처'; $c1 = $cDanger; if ($an.Launcher) { $l1 = '✔ 런처'; $c1 = $cOk }
                $l2 = '✖ 클라이언트'; $c2 = $cDanger; if ($an.Exe) { $l2 = '✔ 클라이언트'; $c2 = $cOk }
                Draw-Txt $g $l1 $fontBase (Rc $x0[2] ($y + (S 6)) ($x0[3] - $x0[2] - (S 10)) (S 22)) $c1
                Draw-Txt $g $l2 $fontBase (Rc $x0[2] ($y + (S 28)) ($x0[3] - $x0[2] - (S 10)) (S 22)) $c2
                $vt = '버전  –'; if ($an.Ver) { $vt = '버전  ' + $an.Ver.Content }
                Draw-Txt $g $vt $fontBase (Rc $x0[2] ($y + (S 50)) ($x0[3] - $x0[2] - (S 10)) (S 22)) $cText
                $sc = $cText
                if ($an.Color -eq 'ok') { $sc = $cOk } elseif ($an.Color -eq 'warn') { $sc = (RGB 180 95 0) } elseif ($an.Color -eq 'dim') { $sc = $cSub }
                Draw-Txt $g $an.Text $fontBase (Rc $x0[3] ($y + (S 6)) ($x0[4] - $x0[3] - (S 10)) ($script:sdRowH - (S 12))) $sc 'Left,Top,WordBreak,EndEllipsis'
            }
            # 제안
            $rt = Rc $x0[4] ($y + (S 10)) (S 100) (S 22)
            if ($r.Lvl) {
                $pc = (RGB 150 150 150)
                if ($r.Lvl -eq 'src') { $pc = $cAccent } elseif ($r.Lvl -eq 'ok') { $pc = $cOk } elseif ($r.Lvl -eq 'patch') { $pc = (RGB 200 120 0) } elseif ($r.Lvl -eq 'minor') { $pc = $cDanger } elseif ($r.Lvl -eq 'done') { $pc = (RGB 0 122 140) } elseif ($r.Lvl -eq 'seed') { $pc = (RGB 124 77 190) }
                Draw-Round $g $rt $pc $null 1 $false (S 11)
            }
            elseif ($r.Already) { Draw-Round $g $rt (RGB 150 150 150) $null 1 $false (S 11) }
            elseif ($r.Role -eq 'src') { Draw-Round $g $rt $cAccent $null 1 $false (S 11) }
            else { Draw-Round $g $rt $cOk $null 1 $false (S 11) }
            Draw-Txt $g $r.Tag $fontSmall (Rc ($rt.X + 1) $rt.Y $rt.Width $rt.Height) ([Drawing.Color]::White) 'HorizontalCenter,VerticalCenter,SingleLine,NoPadding'
            if ($r.Sub) { Draw-Txt $g $r.Sub $fontSmall (Rc $x0[4] ($y + (S 36)) ($w - $x0[4] - (S 4)) (S 40)) $cSub 'Left,Top,WordBreak,EndEllipsis' }
            $pen = New-Object Drawing.Pen((RGB 240 240 240), 1); $g.DrawLine($pen, 0, ($y + $script:sdRowH - 1), $fw, ($y + $script:sdRowH - 1)); $pen.Dispose()
        }
        $g.ResetClip()
        # 글자(GDI)는 클립 영역을 무시하고 머리글 위로 넘어올 수 있으므로, 머리글을 마지막에 다시 그림
        $hb = New-Object Drawing.SolidBrush($s.BackColor); $g.FillRectangle($hb, 0, 0, $fw, $script:sdHeadH); $hb.Dispose()
        for ($i = 1; $i -lt 5; $i++) { Draw-Txt $g $heads[$i] $fontSmall (Rc $x0[$i] 0 ($w - $x0[$i]) $script:sdHeadH) $cSub }
        $pen = New-Object Drawing.Pen($cBorder, 1); $g.DrawLine($pen, 0, $script:sdHeadH, $fw, $script:sdHeadH); $pen.Dispose()
        # 스크롤바 (목록이 보이는 영역을 넘칠 때만)
        $sg = & $script:sdScroll $s
        if ($sg.Max -gt 0) {
            $tw = S 8
            $tb = New-Object Drawing.SolidBrush((RGB 238 240 244)); $tp = Get-RoundPath $sg.TrackX $sg.TrackY $tw $sg.TrackH ($tw / 2); $g.FillPath($tb, $tp); $tb.Dispose(); $tp.Dispose()
            $thc = RGB 175 182 195; if ($script:sd.SbDrag) { $thc = RGB 130 140 158 }
            $hb2 = New-Object Drawing.SolidBrush($thc); $hp = Get-RoundPath $sg.TrackX $sg.ThumbY $tw $sg.ThumbH ($tw / 2); $g.FillPath($hb2, $hp); $hb2.Dispose(); $hp.Dispose()
        }
    })
    $sd.List.Add_MouseEnter({ param($s, $e) $s.Focus() })
    $sd.List.Add_MouseWheel({
        param($s, $e)
        $total = $script:sd.Rows.Count * $script:sdRowH
        $view = $s.ClientSize.Height - $script:sdHeadH
        $max = [Math]::Max(0, $total - $view)
        $v = $script:sd.Scroll - [int]([Math]::Sign($e.Delta) * $script:sdRowH)
        $script:sd.Scroll = [Math]::Min($max, [Math]::Max(0, $v))
        $s.Invalidate()
    })
    # 스크롤바 조작: 막대를 끌거나, 빈 트랙을 눌러 한 화면씩 이동
    $sd.List.Add_MouseDown({
        param($s, $e)
        $sg = & $script:sdScroll $s
        if ($sg.Max -le 0 -or $e.X -lt ($sg.TrackX - (S 6))) { return }
        if ($e.Y -ge $sg.ThumbY -and $e.Y -le ($sg.ThumbY + $sg.ThumbH)) {
            $script:sd.SbDrag = $true; $script:sd.SbY = $e.Y; $script:sd.SbS = [int]$script:sd.Scroll
        } elseif ($e.Y -ge $sg.TrackY -and $e.Y -le ($sg.TrackY + $sg.TrackH)) {
            $step = [Math]::Max($script:sdRowH, $sg.View - $script:sdRowH)
            if ($e.Y -lt $sg.ThumbY) { $v = [int]$script:sd.Scroll - $step } else { $v = [int]$script:sd.Scroll + $step }
            $script:sd.Scroll = [Math]::Min($sg.Max, [Math]::Max(0, $v))
        }
        $s.Invalidate()
    })
    $sd.List.Add_MouseMove({
        param($s, $e)
        if (-not $script:sd.SbDrag) { return }
        $sg = & $script:sdScroll $s
        $span = $sg.TrackH - $sg.ThumbH
        if ($sg.Max -le 0 -or $span -le 0) { return }
        $v = [int]($script:sd.SbS + ($e.Y - $script:sd.SbY) * $sg.Max / $span)
        $script:sd.Scroll = [Math]::Min($sg.Max, [Math]::Max(0, $v))
        $s.Invalidate()
    })
    $sd.List.Add_MouseUp({ param($s, $e) if ($script:sd.SbDrag) { $script:sd.SbDrag = $false; $s.Invalidate() } })
    $sd.List.Add_MouseClick({
        param($s, $e)
        if ($e.Y -lt $script:sdHeadH) { return }
        if ($e.X -ge ($s.ClientSize.Width - (S 20))) { return }
        $i = [int][Math]::Floor(($e.Y - $script:sdHeadH + $script:sd.Scroll) / $script:sdRowH)
        if ($i -lt 0 -or $i -ge $script:sd.Rows.Count) { return }
        $r = $script:sd.Rows[$i]
        if ($r.Flat) { $script:sd.LblMsg.Text = '구버전 Steam 구조입니다. Steam에서 업데이트한 뒤 사용하세요.'; return }
        if ($r.NoPick) { $script:sd.LblMsg.Text = [string]$r.NoPickMsg; return }
        if ($script:sd.Mode -eq 'pick') {
            foreach ($o in $script:sd.Rows) { $o.Checked = $false }
            $r.Checked = $true; $script:sd.LblMsg.Text = ''; $script:sd.List.Invalidate(); return
        }
        if ($r.Already) { $script:sd.LblMsg.Text = ''; return }
        if (-not $r.Checked) {
            $left = & $script:sdSlotsLeft
            $cnt = @($script:sd.Rows | Where-Object { $_.Checked }).Count
            if ($cnt -ge $left) { $script:sd.LblMsg.Text = ('최대 {0}개까지만 등록할 수 있어 더 선택할 수 없습니다.' -f $MaxClients); return }
        }
        if (-not $r.Checked -and $r.Caution -and ($r.CautionOk -ne $r.Caution)) {
            $ca = [WWCLMsg]::Show($script:sd.Form, [string]$r.Caution, [string]$r.Tag, 'YesNo', 'Warning', 'Button2')
            if ($ca -ne 'Yes') { return }
            $r.CautionOk = $r.Caution
        }
        $r.Checked = -not $r.Checked
        $script:sd.LblMsg.Text = ''
        & $script:sdUpdateTexts
    })

    # ---- 버튼 동작
    $sd.BtnStop.Add_Click({ $script:sd.Cancel = $true })
    $btnClose.Add_Click({ $script:sd.Form.Close() })
    $dg.Add_FormClosing({
        if ($script:sd.Scanning) { $_.Cancel = $true; $script:sd.Cancel = $true; $script:sd.CloseAfter = $true }
    })

    if ($sd.BtnClr) {
        $sd.BtnClr.Add_Click({
            foreach ($r in $script:sd.Rows) { $r.Checked = $false }
            $script:sd.LblMsg.Text = ''
            & $script:sdUpdateTexts
        })
    }

    $sd.BtnReg.Add_Click({
        if ($script:sd.Mode -eq 'pick') {
            $pk = @($script:sd.Rows | Where-Object { $_.Checked -and -not $_.Flat -and -not $_.NoPick })
            if ($pk.Count -eq 0) { $script:sd.LblMsg.Text = '목록에서 하나를 선택해 주세요.'; return }
            $script:sd.Picked = $pk[0].Root; $script:sd.Form.Close(); return
        }
        $sel = @($script:sd.Rows | Where-Object { $_.Checked -and -not $_.Already })
        if ($script:sd.Mode -eq 'check') {
            if ($sel.Count -eq 0) { $script:sd.LblMsg.Text = '추가할 항목을 체크해 주세요.'; return }
            [void](Add-CheckClients @($sel | ForEach-Object { @{ Path = $_.Root; Name = ''; Kind = '' } }))
            $script:sd.Form.Close(); return
        }
        if ($sel.Count -eq 0) { $script:sd.LblMsg.Text = '등록할 항목을 체크해 주세요.'; return }
        $sug = @{}
        foreach ($r in $sel) { $sug[$r.Root] = $r.Role }
        $ok = Start-Register @($sel | ForEach-Object { $_.Root }) $sug $true
        if ($ok) { $script:sd.Registered = $true; $script:sd.Form.Close() }
    })

    $sd.BtnStart.Add_Click({
        $kws = @($script:settings.Keywords | Where-Object { $_ })
        $depthSel = @(3, 5, 7)[[Math]::Max(0, $script:sd.CmbAcc.SelectedIndex)]
        $roots = @($script:sd.Drives | Where-Object { $_.Checked } | ForEach-Object { $_.Text + '\' })
        $doD = ($kws.Count -gt 0 -and $roots.Count -gt 0)
        $script:settings.Depth = $depthSel
        [void](Save-AppSettings)
        $script:sd.Rows = @(); $script:sd.Seen = @{}; $script:sd.Scroll = 0
        & $script:sdUpdateTexts
        $script:sd.Cancel = $false; $script:sd.Scanning = $true
        $script:sd.BtnStart.Enabled = $false; $script:sd.BtnReg.Enabled = $false;
        $script:sd.BtnStop.Enabled = $true; $script:sd.Prog.Visible = $true; $script:sd.LblMsg.Text = ''
        $err = $null
        try {
            if (-not $script:sd.Cancel) {
                $script:sd.LblStatus.Text = '흔한 위치 확인 중...'; [Windows.Forms.Application]::DoEvents()
                foreach ($p in @(Find-ClientsQuick $roots)) { [void](& $script:sdAddRow $p) }
            }
            if (-not $script:sd.Cancel) {
                $script:sd.LblStatus.Text = 'Steam 라이브러리 확인 중...'; [Windows.Forms.Application]::DoEvents()
                # 선택한 드라이브 안에 있는 Steam 설치만 결과에 넣음
                foreach ($p in @(Find-ClientsSteam)) { if ($roots | Where-Object { $_ -ieq [IO.Path]::GetPathRoot($p) }) { [void](& $script:sdAddRow $p) } }
                foreach ($p in @(Find-ClientsSteamFlat)) { if ($roots | Where-Object { $_ -ieq [IO.Path]::GetPathRoot($p) }) { [void](& $script:sdAddRow $p $true) } }
            }
            if ($doD -and -not $script:sd.Cancel) {
                [void](Find-ClientsDeep -Roots $roots -Keywords $kws -MaxDepth $depthSel `
                    -OnFound { param($p) [void](& $script:sdAddRow $p); [Windows.Forms.Application]::DoEvents() } `
                    -OnTick { param($dir, $n) $script:sd.LblStatus.Text = "정밀 탐색 중... $n 폴더 확인 · $dir"; [Windows.Forms.Application]::DoEvents() } `
                    -IsCancelled { [Windows.Forms.Application]::DoEvents(); $script:sd.Cancel })
            }
        } catch { $err = $_.Exception.Message }
        $cancelled = $script:sd.Cancel
        $script:sd.Scanning = $false
        if ($script:sd.CloseAfter) { $script:sd.Form.Close(); return }
        $script:sd.Prog.Visible = $false
        $script:sd.BtnStart.Enabled = $true; $script:sd.BtnReg.Enabled = $true;; $script:sd.BtnStop.Enabled = $false
        $head = '완료'; if ($err) { $head = '오류: ' + $err } elseif ($cancelled) { $head = '중지됨' }
        $nt = ''; if ($roots.Count -eq 0) { $nt = ' (드라이브가 선택되지 않아 탐색 생략)' } elseif (-not $doD) { $nt = ' (탐색 키워드가 없어 정밀 탐색은 생략)' }
        $script:sd.LblStatus.Text = ('{0} · {1}개 발견{2}' -f $head, $script:sd.Rows.Count, $nt)
        & $script:sdUpdateTexts
    })

    & $script:sdUpdateTexts
    [void]$dg.ShowDialog($form)
    $dg.Dispose()
    if ($script:sd.Mode -eq 'pick') { return $script:sd.Picked }
    return $script:sd.Registered
}

# ---------------------------------------------------------------- 링크 생성 탭: 탐색 (1개 선택)

foreach ($side in 'src', 'dst') {
    $sb = New-Button '자동 탐색' $true $sides[$side].Card
    $sb.Name = $side
    $sides[$side].Scan = $sb
    $sb.Add_Click({ param($s, $e) Invoke-ScanPick $s.Name })
}

function Invoke-ScanPick([string]$side) {
    if ($script:busy) { return }
    $bv = ''
    if ($side -eq 'dst') { $ss = Get-State $script:paths.src; if ($ss) { $bv = $ss.Game } }
    $r = Show-ScanDialog 'pick' $bv ($side -eq 'src')
    if ($r) { Set-Side $side ([string]$r) }
}

# ---------------------------------------------------------------- 클라이언트 카드 동작

function Handle-SlotHit($h) {
    switch ($h.A) {
        'guide' { Show-GuideWindow $false }
        'lcheck' { Show-LinkCheckDialog }
        'add' {
            if ($script:clients.Count -ge $MaxClients) { Show-Warn ('클라이언트는 최대 {0}개까지 등록할 수 있습니다. 먼저 [목록에서 제거]로 자리를 비워 주세요.' -f $MaxClients) '알림'; return }
            $script:pendingGuide = $false
            [void](Show-ScanDialog)
            if ($script:pendingGuide) { $script:pendingGuide = $false; $script:gwSeenUpd = $true; Show-GuideWindow $true 'update' }
        }
        'edit' {
            $c = $script:clients[$h.I]
            $taken = @($script:clients | Where-Object { $_.Path -ne $c.Path } | ForEach-Object { $_.Name })
            $er = Show-ClientEditDialog $c $taken
            if ($er) {
                $dupK = $false
                if ($er.Kind) { foreach ($o in $script:clients) { if ($o.Path -ne $c.Path -and $o.Kind -eq $er.Kind) { $dupK = $true } } }
                if ($dupK) {
                    $dkm = (('종류 [{0}] 은(는) 이미 다른 클라이언트에 지정되어 있습니다.' + "`r`n" + '같은 종류가 둘 이상이면 서로 섞일 수 있습니다. 그래도 적용할까요?') -f $er.Kind)
                    if ([WWCLMsg]::Show($dkm, '종류 중복', 'YesNo', 'Warning', 'Button2') -ne 'Yes') { return }
                }
                $old = $c.Name; $oldK = [string]$c.Kind
                $c.Name = $er.Name; $c.Kind = $er.Kind
                [void](Save-AppSettings)
                if ($old -ne $er.Name) { Log ('[이름 변경] {0} → {1}' -f $old, $er.Name) }
                if ($oldK -ne $er.Kind) { Log ('[종류 변경] {0}: {1} → {2}' -f $er.Name, $(if ($oldK) { $oldK } else { '미지정' }), $(if ($er.Kind) { $er.Kind } else { '미지정' })) }
                Refresh-Manage
            }
        }
        'remove' {
            $c = $script:clients[$h.I]
            $ans = [WWCLMsg]::Show(("[{0}] 을(를) 목록에서 제거합니다.`r`n폴더나 링크는 변경되지 않고, 이 도구의 관리 목록에서만 빠집니다.`r`n`r`n계속할까요?" -f $c.Name), '제거 확인', 'YesNo', 'Question', 'Button2')
            if ($ans -ne 'Yes') { return }
            $script:clients = @(Sort-Clients @($script:clients | Where-Object { $_.Path -ne $c.Path }))
            $script:sel = @{}
            [void](Save-AppSettings); Log ('[제거] ' + $c.Name); Refresh-Manage
        }
    }
}
$slotPanel.Add_MouseClick({
    param($s, $e)
    if ($script:busy) { return }
    foreach ($h in @($script:slotHits)) { if ($h.R.Contains($e.Location)) { Handle-SlotHit $h; break } }
})
foreach ($c in $slotPanel, $cardClients) { Add-FileDrop $c { param($f) [void](Start-Register (Get-DropFolders $f) @{}) } }

# ---------------------------------------------------------------- 링크 현황 칸 선택

function Handle-GridHit($h) {
    $keep = $null
    if ($h.A -eq 'launch') {
        $lcol = $script:grid.Cols[$h.I]
        $lst = Get-State $lcol.Path
        $le = ''; if ($lst) { $le = Join-Path $lst.Root 'launcher.exe' }
        if (-not $le -or -not (Test-Path -LiteralPath $le -PathType Leaf)) { Show-Warn ("런처(launcher.exe)를 찾을 수 없습니다:`r`n" + $le); return }
        try { Start-Process -FilePath 'explorer.exe' -ArgumentList ('"' + $le + '"') -ErrorAction Stop }
        catch { Show-Warn ("런처를 실행하지 못했습니다:`r`n" + $_.Exception.Message); return }
        Log ('[런처 실행] ' + $le)
        return
    }
    if ($h.A -eq 'blocked') { $lblSelInfo.Text = '등록된 원본보다 더 높은 버전입니다. 원본을 업데이트해야 합니다.'; return }
    switch ($h.A) {
        'cell' {
            $k = "$($h.I)|$($h.K)"
            if ($script:sel.ContainsKey($k)) { $script:sel.Remove($k) } else { $script:sel[$k] = $true; $keep = @($k) }
        }
        'col' {
            $pick = @(Get-GroupPick (Get-ColCells $h.I))
            if (Test-AllSelected $pick) { foreach ($p in $pick) { $script:sel.Remove("$($p.Ci)|$($p.Key)") } }
            else { foreach ($p in $pick) { $script:sel["$($p.Ci)|$($p.Key)"] = $true }; $keep = @($pick | ForEach-Object { "$($_.Ci)|$($_.Key)" }) }
        }
        'row' {
            $pick = @(Get-GroupPick (Get-RowCells $h.K))
            if (Test-AllSelected $pick) { foreach ($p in $pick) { $script:sel.Remove("$($p.Ci)|$($p.Key)") } }
            else { foreach ($p in $pick) { $script:sel["$($p.Ci)|$($p.Key)"] = $true }; $keep = @($pick | ForEach-Object { "$($_.Ci)|$($_.Key)" }) }
        }
    }
    # 연결할 칸과 해제할 칸이 섞이면 방금 고른 칸만 남긴다
    $acts = @()
    foreach ($c in @(Get-SelCells)) { $acts += $script:grid.Cols[$c.Ci].Cells[$c.Key].Act }
    if ((Get-SelMode $acts) -eq 'mixed' -and $keep) {
        $script:sel = @{}
        foreach ($k in $keep) { $script:sel[$k] = $true }
    }
    Update-ManageUi
}
$gridPanel.Add_MouseClick({
    param($s, $e)
    if ($script:busy) { return }
    foreach ($h in @($script:gridHits)) { if ($h.R.Contains($e.Location)) { Handle-GridHit $h; break } }
})

# ---------------------------------------------------------------- 연결 / 해제 / 정리

function Get-ItemByKey([string]$key) {
    foreach ($it in $Items) { if ($it.Key -eq $key) { return $it } }
    return $null
}

function Test-ManageSafety($ss, $targets, [bool]$needSymlink) {
    if (-not $ss) { return '원본 클라이언트를 찾을 수 없습니다.' }
    return (Test-LinkSafety $ss $targets $needSymlink $true)
}

function Invoke-ManageConnect {
    $cells = @(Get-SelCells)
    if ($cells.Count -eq 0) { return }
    $srcCl = $null
    foreach ($c in $script:clients) { if ($c.Role -eq 'src') { $srcCl = $c } }
    if (-not $srcCl) { Show-Warn '원본 클라이언트가 지정되어 있지 않습니다.'; return }
    $ss = Get-State $srcCl.Path
    $targets = @()
    foreach ($ci in ($cells | ForEach-Object { $_.Ci } | Sort-Object -Unique)) {
        $cl = $script:clients[$ci]
        $keys = @($cells | Where-Object { $_.Ci -eq $ci } | ForEach-Object { $_.Key })
        $ds = Get-State $cl.Path
        $plan = @()
        if ($ds -and $ss) { $plan = @(Build-Plan $ss.Game $ds.Game $keys) }
        $bp = $null
        if ($ds -and $ss -and $ds.Exe -and $ss.Exe) {
            $bp = Get-BundlePlan $ss.Game $ds.Game $keys
            if ($bp.Error) { Show-Warn ('[' + $cl.Name + '] ' + $bp.Error); return }
        }
        $targets += @{ Name = $cl.Name; Path = $cl.Path; Ds = $ds; Keys = $keys; Plan = $plan; BP = $bp }
    }
    $err = Test-ManageSafety $ss $targets $true
    if ($err) { Show-Warn $err; return }
    $lines = @(); $todo = 0
    foreach ($t in $targets) {
        $lines += ('[{0}]' -f $t.Name)
        foreach ($a in $t.Plan) { $lines += ('- ' + (Get-PlanText $a)); if ($a.Kind -ne 'skip') { $todo++ } }
        if ($t.BP -and @($t.BP.Edits).Count -gt 0) { $lines += '[설정 파일]'; $lines += $t.BP.Lines; $todo++ }
        $lines += @(Get-DiffWarnLines $t.Plan $ss.Game $t.Ds.Game)
        $lines += ''
    }
    $vnotes = ''
    foreach ($t in $targets) { $vnotes += (Get-VersionNote $ss.Game $t.Ds.Game $t.Name $t.Keys $true) }
    if ($vnotes) { $lines += $vnotes }
    if ($todo -eq 0) { Show-Warn '할 일이 없습니다 (선택한 칸이 모두 이미 연결되어 있음).' '알림'; return }
    $msg = ("원본 [{0}] 기준으로 다음 링크를 구성합니다.`r`n`r`n{1}`r`n기존 폴더는 삭제하지 않고 _backup 으로 보관합니다.`r`n계속할까요?" -f $srcCl.Name, ($lines -join "`r`n"))
    $ans = [WWCLMsg]::Show($msg, '링크 확인', 'YesNo', 'Warning', 'Button2')
    if ($ans -ne 'Yes') { return }
    Set-Busy $true
    try {
        Start-LogFile 'connect'
        Log ''; Log ('[링크] 시작 (원본: {0})' -f $srcCl.Name)
        $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
        $okAll = $true
        $script:runRec = @()
        $sumLines = @()
        foreach ($t in $targets) {
            Log ('[{0}]' -f $t.Name)
            $nOk = 0; $nBad = 0; $nTotal = @($t.Plan | Where-Object { $_.Kind -ne 'skip' }).Count
            foreach ($a in $t.Plan) {
                $lblSum.Text = ('처리 중: {0} · {1}' -f $t.Name, $a.Sub)
                [Windows.Forms.Application]::DoEvents()
                if (Invoke-PlanItem $a $stamp) { if ($a.Kind -ne 'skip') { $nOk++ } } else { $okAll = $false; $nBad++; break }
            }
            if ($nBad -eq 0 -and $t.BP -and @($t.BP.Edits).Count -gt 0) {
                try { Invoke-BundlePlan $t.BP $null $null } catch { Log ('  [실패] 런처 설정 파일: ' + $_.Exception.Message); $okAll = $false; $nBad++ }
            }
            $mark = '✔'; if ($nBad -gt 0) { $mark = '✖' }
            $sumLines += ('  {0} {1}: 성공 {2} / 전체 {3}{4}' -f $mark, $t.Name, $nOk, $nTotal, $(if ($nBad -gt 0) { ' (실패로 중단)' } else { '' }))
        }
        $script:runRec = @()
        Log '[결과 요약]'
        foreach ($sl in $sumLines) { Log $sl }
        if ($okAll) {
            Log '완료: 링크 구성이 끝났습니다. 각 런처에서 런처 실행과 [게임 복구]를 확인한 뒤 [백업 삭제]를 눌러 주세요.'
            Log $SyncGuide
            foreach ($t in $targets) {
                $le = Join-Path $t.Ds.Root 'launcher.exe'
                if (-not (Test-Path -LiteralPath $le -PathType Leaf)) { continue }
                # 원본보다 낮은 버전을 연결한 경우: 런처를 먼저 실행하면 원본이 손상될 수 있으므로 [업데이트 후 동기화]를 먼저 안내하고 런처 실행은 묻지 않는다
                $syncSt = 'ok'
                try { $syncSt = Get-SyncState (Get-ClientVersion $ss.Game) (Get-ClientVersion $t.Ds.Game) } catch { }
                if ($syncSt -eq 'need') {
                    [void][WWCLMsg]::Show(("[{0}] 원본과 버전이 달라 '동기화 필요' 상태입니다.`r`n`r`n런처를 실행하지 말고, 먼저 [업데이트 후 동기화]를 진행해 주세요.`r`n런처를 먼저 실행하면 원본이 손상될 수 있습니다." -f $t.Name), '업데이트 후 동기화', 'OK', 'Warning')
                    continue
                }
                $qa = [WWCLMsg]::Show(("[{0}] 런처를 지금 실행할까요?`r`n실행 후 [게임 복구]까지 진행해 무결성 검사를 마치세요." -f $t.Name), '런처 실행', 'YesNo', 'Question', 'Button2')
                if ($qa -eq 'Yes') { Start-Process explorer.exe -ArgumentList ('"' + $le + '"'); Log ('[런처 실행] ' + $le) }
            }
        }
        else { Log '일부 항목에서 실패했습니다. 로그를 확인하세요.' }
    } catch { Log ('오류: ' + $_.Exception.Message) }
    finally { $script:sel = @{}; Set-Busy $false; Refresh-Manage $true }
}

# 링크 해제 방법 선택 창. 반환: 'restore' / 'copy' / 'empty' / $null(닫기)
function Show-UnlinkDialog($plan, [string]$title, [string]$summary) {
    $dg = New-DialogForm $title 600 430
    $ud = @{ Form = $dg; Plan = $plan; Sel = ''; Result = $null; Hits = @() }
    $script:ud = $ud
    $lb = New-DlgLabel $summary $cText; $lb.AutoEllipsis = $false
    [void](Add-DlgControl $dg $lb 16 12 568 44)
    $ud.Opts = @(
        @{ Key = 'restore'; Title = '백업 복원'; Desc = '백업으로부터 복원합니다. 백업이 구버전이면 버전 표기 문제가 생길 수 있습니다.'; Ok = [bool]$plan.RestoreOk; Info = [string]$plan.RestoreInfo },
        @{ Key = 'copy';    Title = '원본에서 복사 (권장)'; Desc = '링크 해제 후 빈 파일·폴더를 원본 클라이언트로부터 복사하여 채웁니다.'; Ok = [bool]$plan.CopyOk; Info = [string]$plan.CopyInfo },
        @{ Key = 'empty';   Title = '비워두기'; Desc = '복원하지 않고 삭제 상태를 유지합니다.'; Ok = $true; Info = $(if (@($plan.Acts | Where-Object { @('Paks','Resources') -contains $_.Act.It.Key }).Count -gt 0) { '링크·폴더를 삭제합니다 (Paks·Resources는 빈 폴더로 둡니다)' } else { '순정으로 직접 받을 경우, 또는 삭제할 경우 선택' }) }
    )
    if ($plan.CopyOk) { $ud.Sel = 'copy' } elseif ($plan.RestoreOk) { $ud.Sel = 'restore' }
    $pn = New-Object Windows.Forms.Panel
    $pn.BackColor = $cBg; Set-DoubleBuffered $pn
    [void](Add-DlgControl $dg $pn 16 64 568 300)
    $ud.Panel = $pn
    $pn.Add_Paint({
        param($s, $e)
        $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'
        $g.Clear($cBg)
        $script:ud.Hits = @()
        $bh = S 90; $gap = S 10
        for ($i = 0; $i -lt $script:ud.Opts.Count; $i++) {
            $o = $script:ud.Opts[$i]
            $r = Rc 0 ($i * ($bh + $gap)) ($s.Width - 1) $bh
            $sel = ($o.Ok -and $script:ud.Sel -eq $o.Key)
            if ($sel) { Draw-Round $g $r (RGB 244 249 255) $cAccent 2 $false (S 10) } else { Draw-Round $g $r $cCard $cBorder 1 $false (S 10) }
            Draw-Radio $g (Rc ($r.X + (S 16)) ($r.Y + (S 14)) (S 20) (S 20)) $sel (-not $o.Ok)
            $tc = $cText; $dc = $cText; $ic = $cSub
            if (-not $o.Ok) { $tc = (RGB 160 160 160); $dc = (RGB 170 170 170); $ic = $cDanger }
            Draw-Txt $g $o.Title $fontBold (Rc ($r.X + (S 48)) ($r.Y + (S 10)) ($r.Width - (S 64)) (S 26)) $tc
            Draw-Txt $g $o.Desc $fontBase (Rc ($r.X + (S 48)) ($r.Y + (S 38)) ($r.Width - (S 64)) (S 22)) $dc
            Draw-Txt $g $o.Info $fontSmall (Rc ($r.X + (S 48)) ($r.Y + (S 62)) ($r.Width - (S 64)) (S 20)) $ic
            $script:ud.Hits += @{ R = $r; Key = $o.Key; Ok = $o.Ok }
        }
    })
    $pn.Add_MouseClick({
        param($s, $e)
        foreach ($h in $script:ud.Hits) {
            if ($h.R.Contains($e.X, $e.Y) -and $h.Ok) { $script:ud.Sel = $h.Key; $script:ud.BtnRun.Enabled = $true; $s.Invalidate(); return }
        }
    })
    $ud.BtnRun = New-Button '진행' $true $dg
    $ud.BtnRun.Enabled = [bool]$ud.Sel
    $btnX = New-Button '닫기' $false $dg
    [void](Add-DlgControl $dg $ud.BtnRun 364 376 108 38)
    [void](Add-DlgControl $dg $btnX 484 376 100 38)
    $dg.CancelButton = $btnX
    $ud.BtnRun.Add_Click({ $script:ud.Result = $script:ud.Sel; $script:ud.Form.DialogResult = [Windows.Forms.DialogResult]::OK })
    [void]$dg.ShowDialog($form)
    $dg.Dispose()
    return $script:ud.Result
}

# 복사 진행 창 (모달 아님). 반환: @{ Form; Label; Bar; Cancel(스크립트 변수 $script:cpCancel) }
function New-CopyProgress {
    $pf = New-DialogForm '복사 중' 540 170
    $pf.ControlBox = $false
    $script:cpCancel = $false
    $ps = @{ Form = $pf }
    $ps.L1 = New-DlgLabel '준비 중...' $cText; $ps.L1.AutoEllipsis = $true
    [void](Add-DlgControl $pf $ps.L1 16 14 508 24)
    $ps.Bar = New-Object Windows.Forms.ProgressBar; $ps.Bar.Minimum = 0; $ps.Bar.Maximum = 1000
    [void](Add-DlgControl $pf $ps.Bar 16 44 508 20)
    $ps.L2 = New-DlgLabel '' $cSub; $ps.L2.AutoEllipsis = $true; $ps.L2.Font = $fontSmall
    [void](Add-DlgControl $pf $ps.L2 16 72 508 22)
    $bc = New-Button '취소' $false $pf
    [void](Add-DlgControl $pf $bc 424 108 100 36)
    $bc.Add_Click({ $script:cpCancel = $true; $this.Enabled = $false; $this.Text = '취소 중...' })
    $pf.Show($form)
    [Windows.Forms.Application]::DoEvents()
    return $ps
}

function Remove-TempDir([string]$p) {
    try { if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Recurse -Force -ErrorAction Stop } } catch { Log ('  [정리 실패] 임시 폴더를 직접 삭제해 주세요: ' + $p) }
}

# 링크 해제. $cells = @(@{ Ci; Key })
function Invoke-UnlinkCells($cells, [string]$tag, [string]$title) {
    $acts = @()
    foreach ($c in $cells) {
        $cl = $script:clients[$c.Ci]
        $st = Get-State $cl.Path
        if (-not $st) { continue }
        $it = Get-ItemByKey $c.Key
        $p = Join-Path $st.Game $it.Sub
        if ((Get-LinkInfo $p).Kind -ne 'link') { continue }
        $bk = @(Get-ItemBackups $st.Game $it | Sort-Object LastWriteTime -Descending)
        $bak = $null; if ($bk.Count -gt 0) { $bak = $bk[0].FullName }
        $acts += [pscustomobject]@{ Name = $cl.Name; Game = $st.Game; It = $it; Path = $p; Bak = $bak }
    }
    if ($acts.Count -eq 0) { Show-Warn '해제할 링크가 없습니다.' '알림'; return }
    $run = Get-RunningConflicts @($acts | ForEach-Object { $_.Game } | Select-Object -Unique)
    if ($run.Count -gt 0) { Show-Warn ("관련 프로세스가 실행 중입니다. 모두 종료한 뒤 다시 시도하세요:`r`n" + ($run -join ', ')); return }

    $plan = Get-UnlinkPlan $acts
    $sum = @()
    foreach ($nm in ($acts | ForEach-Object { $_.Name } | Select-Object -Unique)) {
        $ks = @($acts | Where-Object { $_.Name -eq $nm } | ForEach-Object { $_.It.Key })
        $sum += ('{0} · {1}' -f $nm, ($ks -join ', '))
    }
    $summary = ('해제할 링크 {0}칸   ' -f $acts.Count) + ($sum -join '   /   ')
    $mode = Show-UnlinkDialog $plan $title $summary
    if (-not $mode) { return }

    $lines = @()
    foreach ($pa in $plan.Acts) {
        $a = $pa.Act
        $s = ('- [{0}] {1}: ' -f $a.Name, $a.It.Sub)
        switch ($mode) {
            'restore' { $s += ('링크 해제 → 백업 복원 (' + (Split-Path $a.Bak -Leaf) + ')') }
            'copy'    { $s += ('링크 해제 → 원본에서 복사 ({0})' -f (Format-Size $pa.Bytes)) }
            'empty'   { if (@('UHD','HD','SD') -contains $a.It.Key) { $s += '링크 해제 (폴더 없음)' } else { $s += '링크 해제 → 빈 폴더' } }
        }
        $lines += $s
    }
    $willEmpty = @()
    foreach ($pa in $plan.Acts) {
        $a = $pa.Act
        if (@('UHD','HD','SD') -notcontains $a.It.Key) { continue }
        if ($mode -eq 'empty' -or ($mode -eq 'restore' -and $a.Bak -and (Test-DirEmpty $a.Bak))) { $willEmpty += $a }
    }
    $brPlans = @()
    foreach ($gm in ($willEmpty | ForEach-Object { $_.Game } | Select-Object -Unique)) {
        $nm = @($willEmpty | Where-Object { $_.Game -eq $gm } | ForEach-Object { $_.It.Key })
        $bpl = Get-BundleRemovePlan $gm $nm
        if ($bpl.Error) { Show-Warn $bpl.Error; return }
        if (@($bpl.Edits).Count -gt 0) {
            $brPlans += $bpl
            $cn = @($willEmpty | Where-Object { $_.Game -eq $gm })[0].Name
            $lines += ('[{0}] 설정 파일' -f $cn); $lines += $bpl.Lines
        }
    }
    $note = ''
    if ($mode -eq 'copy') { $note = "`r`n`r`n복사는 시간이 걸릴 수 있습니다 (총 {0}). 복사가 끝나고 확인한 뒤에 링크를 바꾸며, 도중에 취소하면 링크는 그대로 유지됩니다.`r`n링크 해제가 완료되면 런처의 [게임 복구]로 무결성 검사를 해주세요." -f (Format-Size $plan.Bytes) }
    if ($mode -eq 'empty') {
        $bigNames = @($plan.Acts | ForEach-Object { $_.Act.It.Key } | Where-Object { @('Paks','UHD','HD','SD') -contains $_ } | Select-Object -Unique)
        $bigTxt = ''; if ($bigNames.Count -gt 0) { $bigTxt = (' ({0}는 용량이 커서 오래 걸립니다)' -f ($bigNames -join '·')) }
        $note = "`r`n`r`n해당 리소스는 없어지므로 필요하면 런처에서 [게임 복구] 등으로 새로 받아야 합니다" + $bigTxt + '.'
    }
    if ($mode -eq 'restore') { $note = "`r`n`r`n백업 리소스가 구버전일 경우 버전 표기와 리소스 버전이 일치하지 않는 문제가 생길 수 있습니다.`r`n링크 해제가 완료되면 런처의 [게임 복구]를 통해 해결할 수 있습니다." }
    $ans = [WWCLMsg]::Show(("다음 항목을 처리합니다.`r`n`r`n" + ($lines -join "`r`n") + $note + "`r`n`r`n계속할까요?"), $title, 'YesNo', 'Warning', 'Button2')
    if ($ans -ne 'Yes') { return }

    Set-Busy $true
    $ps = $null
    try {
        Start-LogFile $tag
        Log ''; Log ('[{0}] 시작 (방법: {1})' -f $title, $mode)
        $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
        if ($mode -eq 'copy') { $ps = New-CopyProgress }
        $idx = 0; $stop = $false
        foreach ($pa in $plan.Acts) {
            if ($stop) { break }
            $a = $pa.Act; $idx++
            try {
                switch ($mode) {
                    'restore' {
                        [IO.Directory]::Delete($a.Path); Log ('  [링크 해제] [{0}] {1}' -f $a.Name, $a.Path)
                        Move-Item -LiteralPath $a.Bak -Destination $a.Path -ErrorAction Stop
                        Log ('  [백업 복원] ' + $a.Path)
                    }
                    'empty' {
                        [IO.Directory]::Delete($a.Path); Log ('  [링크 해제] [{0}] {1}' -f $a.Name, $a.Path)
                        if (@('UHD','HD','SD') -notcontains $a.It.Key) { [void][IO.Directory]::CreateDirectory($a.Path); Log ('  [빈 폴더 생성] ' + $a.Path) }
                    }
                    'copy' {
                        $tmp = $a.Path + '_copying_' + $stamp
                        $script:cpLabel = ('[{0}/{1}] {2} · {3}' -f $idx, $plan.Acts.Count, $a.Name, $a.It.Sub)
                        $ps.L1.Text = $script:cpLabel
                        Log ('  [복사 시작] {0} → {1}' -f $pa.Src, $tmp)
                        $script:cpPs = $ps
                        $res = Copy-FolderTree $pa.Src $tmp {
                            param($done, $total, $rel)
                            $pct = 0; if ($total -gt 0) { $pct = [int](1000 * $done / $total) }
                            $script:cpPs.Bar.Value = [Math]::Min(1000, [Math]::Max(0, $pct))
                            $script:cpPs.L2.Text = ('{0} / {1}   {2}' -f (Format-Size $done), (Format-Size $total), $rel)
                            [Windows.Forms.Application]::DoEvents()
                        } { [Windows.Forms.Application]::DoEvents(); $script:cpCancel }
                        if ($res.Cancelled) { Remove-TempDir $tmp; Log '  [취소] 복사를 취소했습니다. 링크는 그대로 유지됩니다.'; $stop = $true }
                        elseif (-not $res.Ok) { Remove-TempDir $tmp; Log ('  [실패] 복사 오류: ' + $res.Err + ' (링크는 그대로 유지됨)'); $stop = $true }
                        else {
                            Log ('  [복사 완료] 파일 {0}개 · {1}' -f $res.Files, (Format-Size $res.Bytes))
                            [IO.Directory]::Delete($a.Path); Log ('  [링크 해제] [{0}] {1}' -f $a.Name, $a.Path)
                            try { [IO.Directory]::Move($tmp, $a.Path); Log ('  [적용] ' + $a.Path) }
                            catch { Log ('  [실패] 이름 변경 오류: ' + $_.Exception.Message + ' / 복사본은 ' + $tmp + ' 에 남아 있습니다. 직접 이름을 바꿔 주세요.'); $stop = $true }
                        }
                    }
                }
            } catch { Log ('  [실패] {0}: {1}' -f $a.It.Sub, $_.Exception.Message); $stop = $true }
        }
        $jsonFail = @()
        if (-not $stop) {
            foreach ($gm in ($willEmpty | ForEach-Object { $_.Game } | Select-Object -Unique)) {
                $nm = @($willEmpty | Where-Object { $_.Game -eq $gm -and (-not (Test-Path -LiteralPath $_.Path) -or (Test-DirEmpty $_.Path)) } | ForEach-Object { $_.It.Key })
                if ($nm.Count -eq 0) { continue }
                $bpl = Get-BundleRemovePlan $gm $nm
                if ($bpl.Error) { Log ('  [실패] ' + ($bpl.Error -replace "`r`n", ' ')); $jsonFail += ($gm + '  (설정 파일을 읽지 못함)') }
                elseif (@($bpl.Edits).Count -gt 0) { try { Invoke-BundleRemove $bpl } catch { Log ('  [실패] 런처 설정 파일: ' + $_.Exception.Message); $jsonFail += $gm } }
                foreach ($sq in @($bpl.Skipped)) { Log ('  [실패] {0} 번들을 설정에서 제거하지 못했습니다.' -f $sq); $jsonFail += ($gm + '  (' + $sq + ' 번들 제거 못함)') }
            }
        }
        Log ('[{0}] 끝' -f $title)
        if ($jsonFail.Count -gt 0) { Show-Warn ("링크 해제는 끝났지만 런처 설정 정리에 실패했습니다.`r`n폴더 상태와 런처 설정(launcherDownloadConfig.json)이 맞지 않을 수 있습니다. 진행 로그를 확인해 주세요.`r`n`r`n" + ($jsonFail -join "`r`n")) }
    } catch { Log ('오류: ' + $_.Exception.Message) }
    finally {
        if ($ps) { try { $ps.Form.Close(); $ps.Form.Dispose() } catch { } }
        $script:sel = @{}; Set-Busy $false; Refresh-Manage $true
    }
}

function Invoke-ManageClean {
    $cands = @(); $skipped = @()
    foreach ($cl in $script:clients) {
        $st = Get-State $cl.Path
        if (-not $st) { continue }
        foreach ($it in $Items) {
            $li = Get-LinkInfo (Join-Path $st.Game $it.Sub)
            foreach ($b in (Get-ItemBackups $st.Game $it)) {
                if ($li.Kind -eq 'link') {
                    $sz = 0; try { $sz = (Get-DirStat $b.FullName).Bytes } catch { }
                    $cands += [pscustomobject]@{ Path = $b.FullName; Game = $st.Game; Name = $cl.Name; Bytes = $sz; Orig = (Join-Path $st.Game $it.Sub) }
                } else { $skipped += $b.FullName }
            }
        }
    }
    if ($cands.Count -eq 0) {
        $m = '삭제할 수 있는 백업이 없습니다.'
        if ($skipped.Count -gt 0) { $m += "`r`n(원래 폴더가 링크 상태가 아닌 백업은 보호를 위해 제외됨)" }
        Show-Warn $m '알림'; return
    }
    $txt = ($cands | ForEach-Object { '- [{0}] {1}  ({2})' -f $_.Name, $_.Path, (Format-Size $_.Bytes) }) -join "`r`n"
    $msg = "다음 백업 폴더를 영구 삭제합니다 (휴지통으로 가지 않음).`r`n런처 실행과 [게임 복구]를 확인한 뒤에만 진행하세요.`r`n`r`n$txt"
    if ($skipped.Count -gt 0) { $msg += "`r`n`r`n제외(원래 폴더가 링크 상태가 아님):`r`n" + ($skipped -join "`r`n") }
    $ans = [WWCLMsg]::Show(($msg + "`r`n`r`n계속할까요?"), '백업 삭제 확인', 'YesNo', 'Warning', 'Button2')
    if ($ans -ne 'Yes') { return }
    Set-Busy $true
    try {
        Start-LogFile 'clean'
        Log ''; Log '[백업 삭제] 시작'
        foreach ($c in $cands) {
            if (-not $c.Path.StartsWith($c.Game + '\', [StringComparison]::OrdinalIgnoreCase)) { Log ('  [건너뜀] 클라이언트 폴더 밖: ' + $c.Path); continue }
            if ((Get-LinkInfo $c.Orig).Kind -ne 'link') { Log ('  [건너뜀] 원래 폴더가 더 이상 링크 상태가 아님: ' + $c.Path); continue }
            $lblSum.Text = '삭제 중: ' + (Split-Path $c.Path -Leaf)
            if (Remove-DirAsync $c.Path) { Log ('  [삭제] ' + $c.Path) } else { Log ('  [실패] ' + $c.Path) }
        }
        Log '[백업 삭제] 끝'
    } catch { Log ('오류: ' + $_.Exception.Message) }
    finally { Set-Busy $false; Refresh-Manage $true }
}

# ---------------------------------------------------------------- 업데이트 후 동기화 (화면)

$SyncMsgRunning = '실행 중인 런처/클라이언트를 모두 종료 후 진행해주세요.'

# 사전 다운로드 백업 정보: <Game>\backup_sync_*\predownload 폴더들
function Get-HoldInfo([string]$game) {
    $r = @{ Exists = $false; Bytes = [long]0; Paths = @(); Dirs = @() }
    if (-not (Test-Path -LiteralPath $game -PathType Container)) { return $r }
    foreach ($d in @(Get-ChildItem -LiteralPath $game -Directory -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'backup_sync_*' })) {
        if ((Get-LinkInfo $d.FullName).Kind -eq 'dir') { $r.Dirs += $d.FullName }
        $pd = Join-Path $d.FullName 'predownload'
        if ((Test-Path -LiteralPath $pd -PathType Container) -and ((Get-LinkInfo $pd).Kind -eq 'dir')) {
            $r.Paths += $pd
            $r.Bytes += (Get-FreshBytes $pd)
        }
    }
    $r.Exists = ($r.Paths.Count -gt 0)
    return $r
}

# 대상이 원본에 링크한 품질 중, 원본의 번들 버전이 원본 최신(앞 두 자리)보다 낮은 것. 반환: @( @{ Key; Version } )
function Get-SourceLag([string]$srcGame, [string]$dstGame, $sv, $srcVer) {
    $lag = @()
    foreach ($q in 'UHD', 'HD', 'SD') {
        if (-not $sv.Bundles.ContainsKey($q)) { continue }
        $it = Get-ItemByKey $q
        $li = Get-LinkInfo (Join-Path $dstGame $it.Sub)
        if ($li.Kind -ne 'link') { continue }
        if ((Get-NormPath $li.Target) -ine (Get-NormPath (Join-Path $srcGame $it.Sub))) { continue }
        $v = [version]$sv.Bundles[$q]
        if ($v.Major -lt $srcVer.Major -or ($v.Major -eq $srcVer.Major -and $v.Minor -lt $srcVer.Minor)) {
            $lag += @{ Key = $q; Version = $sv.Bundles[$q] }
        }
    }
    return $lag
}

# 동기화 대상 수집. 반환: @{ Ok; Msg; Ss; Sv; SrcVer; Work; Notes; Dirs }
function Get-SyncWork($srcCl) {
    $o = @{ Ok = $false; Msg = ''; Ss = $null; Sv = $null; SrcVer = $null; Work = @(); Notes = @(); Dirs = @() }
    if (-not $srcCl) { $o.Msg = '원본 클라이언트가 지정되어 있지 않습니다.'; return $o }
    $ss = Get-State $srcCl.Path
    if (-not $ss -or -not $ss.Exe) { $o.Msg = ("원본에 클라이언트가 없습니다:`r`n" + $srcCl.Path); return $o }
    $sv = Get-SyncSource $ss.Game
    $srcVer = Get-ClientVersion $ss.Game
    if ($sv.Bundles.Count -eq 0 -or -not $srcVer) { $o.Msg = '원본의 버전을 읽을 수 없습니다 (Wuthering Waves Game\launcherDownloadConfig.json).'; return $o }
    $o.Ss = $ss; $o.Sv = $sv; $o.SrcVer = $srcVer; $o.Dirs = @($ss.Game)
    foreach ($cl in $script:clients) {
        if ($cl.Role -eq 'src') { continue }
        $ds = Get-State $cl.Path
        if (-not $ds -or -not $ds.Exe) { $o.Notes += ('[{0}] 클라이언트가 없어 건너뜀' -f $cl.Name); continue }
        if (-not (Test-LinkedToSource $ss.Game $ds.Game)) {
            $o.Notes += ('[{0}] Paks / Resources가 원본에 링크되어 있지 않아 건너뜀 (링크가 아니면 런처에서 직접 업데이트)' -f $cl.Name)
            continue
        }
        $dv = Get-ClientVersion $ds.Game
        if ($dv -and ([version]$dv.Content) -gt ([version]$srcVer.Content)) {
            $o.Notes += ('[{0}] 대상 버전({1})이 원본({2})보다 높아 건너뜀. 원본을 먼저 업데이트하세요.' -f $cl.Name, $dv.Content, $srcVer.Content)
            continue
        }
        # 원본의 해당 품질이 아직 업데이트되지 않았으면 이 클라이언트는 아무것도 바꾸지 않고 제외한다
        $lag = @(Get-SourceLag $ss.Game $ds.Game $sv $srcVer)
        if ($lag.Count -gt 0) {
            $o.Work += @{ Cl = $cl; Ds = $ds; Dv = $dv; Edits = @(); Problems = @(); Lag = $lag; Pre = (Get-PreDownloadInfo $ds.Game); Hold = (Get-HoldInfo $ds.Game) }
            continue
        }
        $o.Dirs += $ds.Game
        $ed = @(Get-SyncEdits $ds.Game $sv)
        $pb = @(Test-SyncEdits $ds.Game $sv $ed)
        if (-not $dv) { $pb += 'launcherDownloadConfig.json 에서 버전을 읽을 수 없습니다.' }
        elseif ($ed.Count -eq 0 -and (Get-SyncState $srcVer $dv) -eq 'need') { $pb += ('버전({0})이 원본({1})과 다른데 수정할 항목을 찾지 못했습니다. JSON 구조가 달라졌을 수 있습니다.' -f $dv.Content, $srcVer.Content) }
        $o.Work += @{ Cl = $cl; Ds = $ds; Dv = $dv; Edits = $ed; Problems = $pb; Lag = @(); Pre = (Get-PreDownloadInfo $ds.Game); Hold = (Get-HoldInfo $ds.Game) }
    }
    $o.Ok = $true
    return $o
}

function Draw-Chip($g, [int]$x, [int]$y, [string]$text, [string]$kind) {
    $fill = RGB 250 250 250; $line = RGB 220 220 220; $fore = $cSub
    if ($kind -eq 'r') { $fill = RGB 253 241 240; $line = RGB 239 194 189; $fore = $cDanger }
    elseif ($kind -eq 'g') { $fill = RGB 238 248 238; $line = RGB 185 224 185; $fore = $cOk }
    elseif ($kind -eq 'y') { $fill = RGB 255 247 230; $line = RGB 240 214 160; $fore = (RGB 150 100 0) }
    $w = [Windows.Forms.TextRenderer]::MeasureText($text, $fontSmall).Width + (S 18)
    $r = Rc $x $y $w (S 24)
    Draw-Round $g $r $fill $line 1 $false (S 6)
    Draw-Txt $g $text $fontSmall $r $fore 'HorizontalCenter,VerticalCenter,SingleLine,NoPadding'
    return $w
}

# 동기화 창 안의 상태 갱신 (대상 다시 읽기, 버튼 활성 조건)
function Update-SyncDialog {
    $sd = $script:sd
    $sd.Data = Get-SyncWork $sd.Src
    $todo = 0; $holds = 0; $probs = 0
    $active = @($sd.Data.Work | Where-Object { $_.Lag.Count -eq 0 })
    foreach ($w in $active) {
        if ($w.Problems.Count -gt 0 -or $w.Pre.Unresolved) { $probs++ }
        elseif ($w.Edits.Count -gt 0 -or $w.Pre.Dirs.Count -gt 0) { $todo++ }
        if ($w.Hold.Dirs.Count -gt 0) { $holds++ }
    }
    if ($holds -eq 0 -or $todo -gt 0 -or $probs -gt 0) { $sd.Ok2 = $false; $sd.Launched = $false }
    $sd.B1.Enabled = ($todo -gt 0)
    $sd.B2.Enabled = ($holds -gt 0 -and $todo -eq 0 -and $probs -eq 0 -and -not $sd.Ok2)
    $sd.B3.Enabled = ($holds -gt 0 -and $sd.Ok2)
    if ($sd.Ok2) { $sd.B2.Text = '확인 완료' } elseif ($sd.Launched) { $sd.B2.Text = '게임 복구 · 게임 실행 확인 완료' } else { $sd.B2.Text = '런처 실행 › 게임 복구 › 게임 실행' }
    $sd.B2.Invalidate()
    if ($sd.Cap) { $sd.Cap.Visible = $sd.B2.Enabled; if ($sd.Launched) { $sd.Cap.Text = '( 런처에서 진행 후 정상이면 눌러주세요 )' } else { $sd.Cap.Text = '( 눌러서 링크 런처를 실행합니다 )' } }
    # '다음 할 일' 안내 줄
    $names = @(); $unres = @(); $firstProb = ''
    foreach ($w in $active) {
        if ($w.Problems.Count -gt 0) { $names += $w.Cl.Name; if (-not $firstProb) { $firstProb = $w.Problems[0] } }
        if ($w.Pre.Unresolved) { $unres += $w.Cl.Name }
    }
    $gd = @{ Kind = 'b'; Lines = @() }
    if ($names.Count -gt 0) {
        $gd.Kind = 'r'; $gd.Lines = @(('{0}: 자동으로 동기화할 수 없습니다.' -f ($names -join ', ')), $firstProb)
    } elseif ($unres.Count -gt 0) {
        $gd.Kind = 'r'; $gd.Lines = @(('{0}의 사전 다운로드로 보이는 데이터를 옮길 폴더를 찾지 못했습니다.' -f ($unres -join ', ')), '게임 폴더의 launcherDownload 폴더를 직접 확인하세요.')
    } elseif ($todo -gt 0) {
        $gd.Lines = @('다음 할 일  ·  모든 런처/게임을 종료한 뒤 ① 동기화 진행을 누르세요.')
    } elseif ($holds -gt 0 -and -not $sd.Ok2) {
        $gd.Lines = @('다음 할 일  ·  링크 런처에서 [게임 복구]를 실행하고 게임 실행을 확인하세요 (클라이언트별로 하나씩).', '② 를 누르면 링크 런처를 실행합니다. 모두 정상이면 다시 ② 를 누르세요.')
    } elseif ($holds -gt 0) {
        $gd.Lines = @('다음 할 일  ·  확인이 끝났습니다. ③ 삭제로 백업을 지우면 마무리됩니다.')
    } elseif ($sd.Data.Work.Count -eq 0) {
        $gd.Lines = @('동기화할 링크 클라이언트가 없습니다. 링크를 연결한 뒤 사용하세요.')
    } elseif ($active.Count -eq 0) {
        $gd.Kind = 'r'; $gd.Lines = @('지금 동기화할 수 있는 클라이언트가 없습니다. 원본을 먼저 업데이트하세요.')
    } else {
        $head = '모든 클라이언트가 동기화되어 있습니다.'
        if ($active.Count -lt $sd.Data.Work.Count) { $head = '제외된 클라이언트를 뺀 나머지는 동기화되어 있습니다.' }
        $gd.Kind = 'g'; $gd.Lines = @($head, '마이너 업데이트로 인한 버전 차이는 게임 실행 시 자동 업데이트로 해결됩니다.')
    }
    $sd.Guide = $gd
    if ($sd.Bar) { $sd.Bar.Invalidate() }
    $sd.Panel.Invalidate()
}

# ① 이 끝난 뒤 이번에 처리한 클라이언트만 링크 점검. 결과는 로그에 남기고, 해결 필수나 권장이 있을 때만 알린다
function Invoke-SyncCheck($paths) {
    if (@($paths).Count -eq 0) { return }
    try {
        $r = Get-RepairScan
        $r.Rows = @($r.Rows | Where-Object { $paths -contains $_.Cl.Path })
        Write-CheckLog 'link' $r
        if ($r.Msg) { Show-Warn ("동기화 후 링크 점검을 하지 못했습니다.`r`n`r`n" + $r.Msg) '알림'; return }
        $gr = @{ must = '해결 필수'; rec = '권장' }; $ls = @()
        foreach ($row in $r.Rows) { foreach ($it in @($row.Check.Items | Where-Object { $gr[$_.Grade] })) { $ls += '- [{0}] ({1}) {2}' -f $row.Cl.Name, $gr[$it.Grade], $it.Title } }
        $tip = ''; if (@($r.Rows | ForEach-Object { $_.Check.Items } | Where-Object { $_.Grade -eq 'must' }).Count -eq 0) { $tip = "`r`n`r`n권장 항목은 게임이 정상 실행되면 그대로 두어도 됩니다." }
        if ($ls.Count -gt 0) { Show-Warn ("동기화한 클라이언트를 링크 점검한 결과, 확인할 항목이 있습니다.`r`n`r`n" + ($ls -join "`r`n") + $tip + "`r`n`r`n동기화 창을 닫고 [링크 관리]의 [링크 점검]에서 확인하세요. 수정한 뒤에는 동기화 창을 다시 열어 이어서 진행할 수 있습니다.") '동기화 후 링크 점검' }
    } catch { Log ('[동기화 후 링크 점검] 오류: ' + $_.Exception.Message) }
}

# ① 동기화 진행: JSON 버전 값 수정 + 사전 다운로드 비활성화(보관 폴더로 이동)
function Invoke-SyncStep1 {
    $sd = $script:sd; $d = $sd.Data
    $run = Get-RunningConflicts $d.Dirs
    if ($run.Count -gt 0) { Show-Warn ($SyncMsgRunning + "`r`n`r`n" + ($run -join ', ')); return }
    $msg = "링크 클라이언트의 설정을 수정하여 강제 업데이트를 막습니다.`r`n사전 다운로드가 있을 경우 임시 폴더로 옮겨 비활성화합니다.`r`n수정 전의 설정값 파일과 사전 다운로드 파일은 각 게임 폴더의 \backup_sync_* 에 백업합니다.`r`n`r`n계속할까요?"
    $ans = [WWCLMsg]::Show($msg, '동기화 진행', 'YesNo', 'Warning', 'Button2')
    if ($ans -ne 'Yes') { return }
    $form.UseWaitCursor = $true
    try {
        Start-LogFile 'sync'
        Log ''; Log ('[업데이트 후 동기화] 시작 (원본 버전 {0})' -f $d.SrcVer.Content)
        $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
        $okAll = $true; $synced = @()
        foreach ($w in $d.Work) {
            Log ('[{0}]' -f $w.Cl.Name)
            if ($w.Lag.Count -gt 0) {
                Log ('  [제외] 원본의 {0} 미업데이트. 아무것도 바꾸지 않았습니다.' -f (($w.Lag | ForEach-Object { '{0}({1})' -f $_.Key, $_.Version }) -join ', '))
                continue
            }
            if ($w.Problems.Count -gt 0) {
                $okAll = $false
                Log '  [건너뜀] 자동으로 수정할 수 없는 상태입니다. 아무것도 바꾸지 않았습니다.'
                foreach ($pm in $w.Problems) { Log ('      ' + $pm) }
                continue
            }
            $bkRoot = Join-Path $w.Ds.Game ('backup_sync_' + $stamp)
            $applied = New-Object Collections.ArrayList
            try {
                foreach ($e in $w.Edits) {
                    $f = Join-Path $w.Ds.Game $e.Rel
                    $bk = Join-Path (Join-Path $bkRoot 'settings') $e.Rel
                    New-Item -ItemType Directory -Force -Path (Split-Path $bk -Parent) | Out-Null
                    Copy-Item -LiteralPath $f -Destination $bk -Force
                    [void]$applied.Add(@{ File = $f; Bak = $bk })
                    Write-JsonText $f $e.NewText $e.Bom
                    Log ('  [수정] {0}' -f $e.Rel)
                    foreach ($c in $e.Changes) { Log ('      ' + $c) }
                }
                if ($w.Pre.Dirs.Count -gt 0) {
                    foreach ($m in @(Move-PreDownload $bkRoot $w.Pre.Dirs)) { Log ('  [백업] 사전 다운로드 패치 → ' + $m) }
                }
                if ($w.Pre.Unresolved) {
                    Log '  [참고] 사전 다운로드로 보이는 데이터가 있으나 옮길 폴더를 찾지 못했습니다. launcherDownload 폴더를 직접 확인하세요.'
                }
                $chk = @(Test-SyncEdits $w.Ds.Game $d.Sv)
                if ($chk.Count -gt 0) { $okAll = $false; foreach ($pm in $chk) { Log ('  [검증 실패] ' + $pm) } }
                $synced += $w.Cl.Path
            } catch {
                $okAll = $false; Log ('  [오류] ' + $_.Exception.Message)
                # 이 클라이언트에서 이미 수정한 설정 파일을 백업에서 되돌려, 일부만 바뀐 상태가 남지 않게 함
                if ($applied.Count -gt 0) {
                    $rb = 0; $rbFail = 0
                    for ($ri = $applied.Count - 1; $ri -ge 0; $ri--) {
                        try { Copy-Item -LiteralPath $applied[$ri].Bak -Destination $applied[$ri].File -Force -ErrorAction Stop; $rb++; Log ('  [복원] ' + $applied[$ri].File) }
                        catch { $rbFail++; Log ('  [복원 실패] ' + $applied[$ri].File + ': ' + $_.Exception.Message) }
                    }
                    if ($rbFail -eq 0) { Log ('  [복원] 수정했던 설정 파일 {0}개를 수정 전 상태로 되돌렸습니다. 원인을 해결한 뒤 다시 진행하세요.' -f $rb) }
                    else { Log ('  [주의] 일부 설정 파일을 되돌리지 못했습니다. 각 게임 폴더의 backup_sync_{0}\settings 의 파일로 직접 복원하세요.' -f $stamp) }
                }
            }
        }
        Log ('백업 위치: 각 게임 폴더의 backup_sync_{0}  (settings = 수정 전 설정값, predownload = 사전 다운로드)' -f $stamp)
        Log '[업데이트 후 동기화] 끝'
        Invoke-SyncCheck $synced
        if ($okAll) { Log '다음: 각 링크 런처에서 [게임 복구] → 게임 실행을 한 클라이언트씩 확인한 뒤, 동기화 창의 [사전 다운로드 삭제]를 누르세요.' }
        else { Show-Warn '일부 항목은 처리하지 못했습니다. 로그를 확인하세요. (수정한 파일의 원본은 각 게임 폴더의 backup_sync_* 에 있습니다)' '알림' }
    } catch { Log ('오류: ' + $_.Exception.Message) }
    finally { $form.UseWaitCursor = $false; Update-SyncDialog }
}

# ② 직접 진행 확인 (더미): 런처 게임 복구 + 게임 실행이 정상임을 사용자가 확인했다는 표시. ③을 연다.
function Invoke-SyncStep2 {
    # 첫 클릭: 링크 런처를 모두 실행한다 (탐색기를 거쳐 일반 권한으로 띄움). [예]를 눌러야만 다음 단계(확인)로 넘어간다.
    if (-not $script:sd.Launched) {
        $exes = @(); $miss = @(); $names = @()
        # 이번 동기화로 backup_sync_* 보관분이 생긴 클라이언트만 대상 (이미 동기화돼 있던 클라이언트는 제외)
        foreach ($w in @($script:sd.Data.Work | Where-Object { $_.Lag.Count -eq 0 -and $_.Hold.Dirs.Count -gt 0 })) {
            $le = Join-Path $w.Ds.Root 'launcher.exe'
            if (Test-Path -LiteralPath $le -PathType Leaf) { $exes += $le; $names += ('- ' + $w.Cl.Name) } else { $miss += ('- ' + $w.Cl.Name + ': ' + $le) }
        }
        if ($miss.Count -gt 0) { Show-Warn ("런처(launcher.exe)를 찾을 수 없는 링크 클라이언트가 있습니다:`r`n" + ($miss -join "`r`n")); return }
        if ($exes.Count -eq 0) { Show-Warn '실행할 링크 런처가 없습니다.'; return }
        $qa = [WWCLMsg]::Show(("방금 동기화한 링크 런처를 모두 실행합니다.`r`n{0}`r`n`r`n실행 후 클라이언트마다 [게임 복구]까지 진행해 무결성 검사를 마치고, 게임 실행을 확인하세요.`r`n`r`n실행할까요?" -f ($names -join "`r`n")), '런처 실행', 'YesNo', 'Question', 'Button2')
        if ($qa -ne 'Yes') { return }
        foreach ($le in $exes) {
            try { Start-Process -FilePath 'explorer.exe' -ArgumentList ('"' + $le + '"') -ErrorAction Stop; Log ('[런처 실행] ' + $le) }
            catch { Show-Warn ("런처를 실행하지 못했습니다:`r`n" + $le + "`r`n" + $_.Exception.Message); return }
        }
        $script:sd.Launched = $true
        Update-SyncDialog
        return
    }
    $msg = "각 링크 런처에서 [게임 복구]를 마치고`r`n게임 실행이 정상인 것을 확인하셨나요?`r`n`r`n확인하면 [사전 다운로드 삭제]가 활성화됩니다."
    $ans = [WWCLMsg]::Show($msg, '직접 진행 확인', 'YesNo', 'Question', 'Button2')
    if ($ans -ne 'Yes') { return }
    $script:sd.Ok2 = $true
    Update-SyncDialog
}

# ③ 사전 다운로드 삭제: 보관해 둔 폴더를 영구 삭제
function Invoke-SyncStep3 {
    $sd = $script:sd; $d = $sd.Data
    $run = Get-RunningConflicts $d.Dirs
    if ($run.Count -gt 0) { Show-Warn ($SyncMsgRunning + "`r`n`r`n" + ($run -join ', ')); return }
    $cands = @()
    foreach ($w in @($d.Work | Where-Object { $_.Lag.Count -eq 0 })) {
        foreach ($hp in $w.Hold.Dirs) {
            if ($hp.StartsWith($w.Ds.Game + '\', [StringComparison]::OrdinalIgnoreCase)) {
                $cands += [pscustomobject]@{ Name = $w.Cl.Name; Path = $hp; Bytes = (Get-FreshBytes $hp) }
            }
        }
    }
    if ($cands.Count -eq 0) { Show-Warn '삭제할 백업이 없습니다.' '알림'; return }
    $txt = ($cands | ForEach-Object { '{0}  ({1})' -f $_.Path, (Format-Size $_.Bytes) }) -join "`r`n"
    $msg = "동기화 진행 처음 단계에서 백업한 설정값과 사전 다운로드 파일을 영구 삭제합니다.`r`n모든 링크 클라이언트에서 [게임 복구]를 마쳤고 게임 실행이 정상적으로 되는 것을 확인 후 진행하세요.`r`n`r`n$txt"
    $ans = [WWCLMsg]::Show($msg, '사전 다운로드 삭제', 'YesNo', 'Warning', 'Button2')
    if ($ans -ne 'Yes') { return }
    $form.UseWaitCursor = $true
    try {
        Start-LogFile 'syncdel'
        Log ''; Log '[사전 다운로드 삭제] 시작'
        foreach ($c in $cands) {
            if (Remove-DirAsync $c.Path) { Log ('  [삭제] ' + $c.Path) } else { Log ('  [실패] ' + $c.Path) }
        }
        Log '[사전 다운로드 삭제] 끝'
        Log $SyncGuide
    } catch { Log ('오류: ' + $_.Exception.Message) }
    finally { $form.UseWaitCursor = $false; Update-SyncDialog }
    [void][WWCLMsg]::Show(("정리를 마쳤습니다.`r`n`r`n" + $SyncGuide), '업데이트 후 동기화', 'OK', 'Information')
}

function Show-SyncDialog($srcCl) {
    $data = Get-SyncWork $srcCl
    if (-not $data.Ok) { Show-Warn $data.Msg; return }
    $rows = $data.Work.Count + $data.Notes.Count
    $dw = 900
    $cardH = 46 + 46 * [Math]::Max(1, $rows) + 8
    $y0 = 14; $nbH = 68
    $yCard = $y0 + 2 * ($nbH + 10)
    $lagged = @($data.Work | Where-Object { $_.Lag.Count -gt 0 })
    $yLag = $yCard + $cardH + 10
    $lagH = 0; if ($lagged.Count -gt 0) { $lagH = $nbH + 10 }
    $yBar = $yCard + $cardH + 12 + $lagH; $barH = 60
    $yStep = $yBar + $barH + 12
    $dh = $yStep + 52 + 32
    $dg = New-DialogForm '업데이트 후 동기화' $dw $dh
    $script:sd = @{ Form = $dg; Src = $srcCl; Data = $data; Ok2 = $false; Launched = $false }
    $sd = $script:sd

    $n1 = New-NoteBox $dg @('원본 런처/클라이언트 업데이트가 모두 완료된 후 사용하세요.', '올바른 작동을 위해 사전 업데이트는 원본 런처에서만 해주세요.') 'ⓘ' $cAccent (New-Object Drawing.Color) $null
    $n1.SetBounds((S 16), (S $y0), (S ($dw - 32)), (S $nbH))
    $n2 = New-NoteBox $dg @('링크 런처/클라이언트를 먼저 업데이트 시 원본이 손상될 수 있습니다.', '올바른 작동을 위해 링크의 사전 다운로드는 우선 비활성화 후 게임 실행 확인 후 삭제합니다.') '⚠' $cDanger (New-Object Drawing.Color) $null
    $n2.SetBounds((S 16), (S ($y0 + $nbH + 10)), (S ($dw - 32)), (S $nbH))

    if ($lagged.Count -gt 0) {
        $lagVer = [ordered]@{}
        foreach ($w in $lagged) { foreach ($l in $w.Lag) { $lagVer[$l.Key] = $l.Version } }
        $what = (@($lagVer.Keys) | ForEach-Object { '{0}({1})' -f $_, $lagVer[$_] }) -join ', '
        $who = (@($lagged | ForEach-Object { $_.Cl.Name })) -join ', '
        $n3 = New-NoteBox $dg @(("원본의 {0} 미업데이트  ·  동기화 제외: {1}" -f $what, $who), ("원본 런처에서 {0} 업데이트 후 다시 진행하세요. 안 쓰는 품질이면 링크 해제 후 다른 품질을 연결해도 됩니다." -f (@($lagVer.Keys) -join ', '))) '⚠' $cDanger (New-Object Drawing.Color) $null
        $n3.SetBounds((S 16), (S $yLag), (S ($dw - 32)), (S $nbH))
    }

    $pn = New-Object Windows.Forms.Panel
    $pn.BackColor = $cBg; Set-DoubleBuffered $pn
    $pn.SetBounds((S 16), (S $yCard), (S ($dw - 32)), (S $cardH))
    $dg.Controls.Add($pn)
    $sd.Panel = $pn
    $pn.Add_Paint({
        param($s, $e)
        $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'
        $g.Clear($cBg)
        $d = $script:sd.Data
        Draw-Round $g (Rc 0 0 ($s.Width - 1) ($s.Height - 1)) $cCard $cBorder 1 $false (S 8)
        Draw-Txt $g '동기화 대상' $fontBold (Rc (S 16) (S 8) (S 110) (S 30)) $cText
        Draw-Txt $g ('원본 버전 {0}' -f $d.SrcVer.Content) $fontSmall (Rc (S 126) (S 8) (S 300) (S 30)) $cSub
        $y = S 46
        foreach ($w in $d.Work) {
            $g.DrawLine((New-Object Drawing.Pen((RGB 238 238 238), 1)), (S 16), $y, ($s.Width - (S 16)), $y)
            $cy = $y + (S 11)
            [void](Draw-Badge $g (S 16) ($cy + (S 2)) '링크' $cOk (S 46))
            Draw-Txt $g $w.Cl.Name $fontBold (Rc (S 74) $y (S 120) (S 46)) $cText
            $vt = '버전 확인 불가'; if ($w.Dv) { $vt = $w.Dv.Content }
            $need = ($w.Edits.Count -gt 0)
            if ($need) { $vt = $vt + '  →  ' + $d.SrcVer.Content }
            Draw-Txt $g $vt $fontBold (Rc (S 196) $y (S 170) (S 46)) $cText
            $x = S 372
            if ($w.Lag.Count -gt 0) { $cw = Draw-Chip $g $x $cy ('원본 ' + ((@($w.Lag | ForEach-Object { $_.Key })) -join '·') + ' 미업데이트') 'y'; [void](Draw-Chip $g ($x + $cw + (S 8)) $cy '동기화 제외' 'y'); $y += S 46; continue }
            if ($w.Problems.Count -gt 0) { $cw = Draw-Chip $g $x $cy '확인 필요' 'r' }
            elseif ($need) { $cw = Draw-Chip $g $x $cy '동기화 필요' 'r' } else { $cw = Draw-Chip $g $x $cy '동기화 완료' 'g' }
            $x += $cw + (S 8)
            if ($w.Pre.Dirs.Count -gt 0) { [void](Draw-Chip $g $x $cy ('사전 다운로드 ' + (Format-Size $w.Pre.Bytes)) 'r') }
            elseif ($w.Pre.Unresolved) { [void](Draw-Chip $g $x $cy ('사전 다운로드 ' + (Format-Size $w.Pre.Bytes) + ' · 직접 확인') 'r') }
            elseif ($w.Hold.Exists) { [void](Draw-Chip $g $x $cy ('사전 다운로드 백업 중 ' + (Format-Size $w.Hold.Bytes)) 'y') }
            else { [void](Draw-Chip $g $x $cy '사전 다운로드 없음' 'g') }
            $y += S 46
        }
        foreach ($t in $d.Notes) {
            $g.DrawLine((New-Object Drawing.Pen((RGB 238 238 238), 1)), (S 16), $y, ($s.Width - (S 16)), $y)
            Draw-Txt $g $t $fontSmall (Rc (S 16) $y ($s.Width - (S 32)) (S 46)) $cSub 'Left,VerticalCenter,SingleLine,EndEllipsis'
            $y += S 46
        }
        if ($d.Work.Count -eq 0 -and $d.Notes.Count -eq 0) {
            Draw-Txt $g '동기화할 링크 클라이언트가 없습니다.' $fontBase (Rc (S 16) $y ($s.Width - (S 32)) (S 46)) $cSub
        }
    })

    # 단계 버튼 줄: ① 동기화 진행 > ② 런처 실행 > 게임 복구 > 게임 실행 (직접) > ③ 사전 다운로드 삭제        [닫기]
    $bar = New-Object Windows.Forms.Panel
    $bar.BackColor = $cBg; Set-DoubleBuffered $bar
    $bar.SetBounds((S 16), (S $yBar), (S ($dw - 32)), (S $barH))
    $dg.Controls.Add($bar)
    $sd.Bar = $bar
    $bar.Add_Paint({
        param($s, $e)
        $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'
        $g.Clear($cBg)
        $gd = $script:sd.Guide
        if (-not $gd) { return }
        $fill = RGB 234 243 253; $line = RGB 185 214 245; $fore = (RGB 11 74 148); $mark = '▶'
        if ($gd.Kind -eq 'g') { $fill = RGB 238 248 238; $line = RGB 185 224 185; $fore = $cOk; $mark = '✓' }
        elseif ($gd.Kind -eq 'r') { $fill = RGB 253 241 240; $line = RGB 239 194 189; $fore = $cDanger; $mark = '⚠' }
        Draw-Round $g (Rc 0 0 ($s.Width - 1) ($s.Height - 1)) $fill $line 1 $false (S 8)
        Draw-Txt $g $mark $fontBase (Rc (S 14) 0 (S 24) $s.Height) $fore 'HorizontalCenter,VerticalCenter,SingleLine'
        Draw-Txt $g ($gd.Lines -join "`n") $fontBase (Rc (S 48) 0 ($s.Width - (S 62)) $s.Height) $fore 'Left,VerticalCenter,WordBreak'
    })

    $sd.B1 = New-Button '동기화 진행' $false $dg
    $sd.B1.Tag.Num = '1'; $sd.B1.Tag.Style = 'soft'
    $sd.B1.SetBounds((S 16), (S $yStep), (S 170), (S 52))
    $a1 = New-FlowArrow $dg; $a1.SetBounds((S 186), (S $yStep), (S 36), (S 52))
    $sd.B2 = New-Button '런처 실행 › 게임 복구 › 게임 실행' $false $dg
    $sd.B2.Tag.Num = '2'; $sd.B2.Tag.Style = 'mid'
    $sd.B2.SetBounds((S 222), (S $yStep), (S 310), (S 36))
    $cap = New-Object Windows.Forms.Label
    $cap.Text = '( 직접 진행 후 정상이면 눌러주세요 )'; $cap.Font = $fontSmall; $cap.ForeColor = $cSub; $cap.BackColor = $cBg
    $cap.TextAlign = 'MiddleCenter'
    $cap.SetBounds((S 222), (S ($yStep + 38)), (S 310), (S 22))
    $dg.Controls.Add($cap)
    $sd.Cap = $cap
    $a2 = New-FlowArrow $dg; $a2.SetBounds((S 532), (S $yStep), (S 36), (S 52))
    $sd.B3 = New-Button '사전 다운로드 삭제' $false $dg
    $sd.B3.Tag.Num = '3'; $sd.B3.Tag.Style = 'deep'
    $sd.B3.SetBounds((S 568), (S $yStep), (S 190), (S 52))
    $sdClose = New-Button '닫기' $false $dg
    $sdClose.SetBounds((S ($dw - 16 - 110)), (S $yStep), (S 110), (S 52))
    $dg.CancelButton = $sdClose
    $sd.B1.Add_Click({ Invoke-SyncStep1 })
    $sd.B2.Add_Click({ Invoke-SyncStep2 })
    $sd.B3.Add_Click({ Invoke-SyncStep3 })
    $sdClose.Add_Click({ $script:sd.Form.DialogResult = [Windows.Forms.DialogResult]::Cancel })

    Update-SyncDialog
    [void]$dg.ShowDialog($form)
    $dg.Dispose()
}

function Invoke-ManageSync {
    $srcCl = $null
    foreach ($c in $script:clients) { if ($c.Role -eq 'src') { $srcCl = $c } }
    if (-not $srcCl) { Show-Warn '원본 클라이언트가 지정되어 있지 않습니다.'; return }
    Show-SyncDialog $srcCl
    Refresh-Manage $true
}

$mBtnConn.Add_Click({ Invoke-ManageConnect })
$mBtnDisc.Add_Click({ Invoke-UnlinkCells @(Get-SelCells) 'disconnect' '링크 해제' })
$mBtnRef.Add_Click({ $script:sel = @{}; Refresh-Manage $true; Log '[새로 고침] 링크 현황을 다시 확인했습니다.' })
$mBtnBroken.Add_Click({
    $cells = @()
    for ($ci = 0; $ci -lt $script:grid.Cols.Count; $ci++) {
        foreach ($it in $Items) {
            $cell = $script:grid.Cols[$ci].Cells[$it.Key]
            if ($cell.Kind -eq 'broken') { $cells += [pscustomobject]@{ Ci = $ci; Key = $it.Key } }
        }
    }
    if ($cells.Count -eq 0) { Show-Warn '깨진 링크가 없습니다.' '알림'; return }
    Invoke-UnlinkCells $cells 'broken' '깨진 링크 정리'
})
$mBtnClean.Add_Click({ Invoke-ManageClean })
$mBtnSync.Add_Click({ Invoke-ManageSync })


# ---------------------------------------------------------------- 동기화 순서 안내 (닫지 않아도 되는 별도 창)
#  동기화가 필요한 클라이언트가 있으면 링크 관리 탭을 열 때 한 번 자동으로 뜹니다. 닫으면 [동기화 순서 안내] 버튼으로 다시 엽니다.

$script:gw = $null
$script:gwSeen = $false
$script:gwSeenUpd = $false
$script:gwMode = 'sync'

# 한 줄 그리기: 글자 / 굵은 글자 / 배지를 이어 붙임. 조각 = @{T; F(굵게); K(배지 색 'r'|'g')}
function Draw-Segs($g, $segs, [int]$x, [int]$y, $color) {
    $cx = $x
    foreach ($sg in $segs) {
        if ($sg.A) { $cx -= (S 4) }
        if ($sg.K -eq 'btn') {
            # 실제 [업데이트 후 동기화] 버튼과 같은 모양(빨간 버튼, 흰 글자)
            $tw = [Windows.Forms.TextRenderer]::MeasureText($g, $sg.T, $fontBase, (New-Object Drawing.Size(2000, 100)), [Windows.Forms.TextFormatFlags]'NoPadding,SingleLine').Width
            $bw = $tw + (S 24)
            $br = Rc $cx $y $bw (S 24)
            $bfill = [Drawing.Color]::FromArgb(198, 40, 40); if ($sg.C) { $bfill = $sg.C }
            Draw-Round $g $br $bfill $null 1 $false (S 8)
            Draw-Txt $g $sg.T $fontBase (Rc $cx ($y + (S 1)) $bw (S 24)) ([Drawing.Color]::White) 'HorizontalCenter,VerticalCenter,SingleLine,NoPadding'
            $cx += $bw + (S 5)
        } elseif ($sg.K) {
            $bc = $cOk; if ($sg.K -eq 'r') { $bc = $cDanger }
            $bw = Draw-Badge $g $cx ($y + (S 1)) $sg.T $bc
            $cx += $bw + (S 5)
        } else {
            $f = $fontBase; if ($sg.F) { $f = $fontBold }
            $sz = [Windows.Forms.TextRenderer]::MeasureText($g, $sg.T, $f, (New-Object Drawing.Size(2000, 100)), [Windows.Forms.TextFormatFlags]'NoPadding,SingleLine')
            Draw-Txt $g $sg.T $f (Rc $cx $y ($sz.Width + (S 2)) (S 24)) $color 'Left,VerticalCenter,SingleLine,NoPadding'
            $cx += $sz.Width + (S 5)
        }
    }
}

# mode: 'sync' = 동기화 필요가 생겼을 때의 순서 / 'update' = 원본보다 낮은 클라이언트를 새로 등록했을 때(아직 링크 전)의 순서
function Show-GuideWindow([bool]$auto = $false, [string]$mode = 'sync') {
    if ($script:gw -and -not $script:gw.IsDisposed) {
        if ($script:gwMode -eq $mode) { $script:gw.Activate(); return }
        $script:gw.Close()
    }
    $script:gwMode = $mode
    $gw = New-Object Windows.Forms.Form
    $gw.Text = $(if ($mode -eq 'update') { '링크 연결 후 업데이트 순서 안내' } else { '업데이트 후 동기화 순서 안내' }); $gw.Font = $fontBase; $gw.BackColor = $cBg; $gw.AutoScaleMode = 'None'
    $gw.FormBorderStyle = 'FixedSingle'; $gw.MaximizeBox = $false; $gw.MinimizeBox = $false
    $gw.ShowInTaskbar = $false; $gw.StartPosition = 'Manual'
    $cardY = 70; $cardH = 340
    if ($mode -eq 'update') { $cardH = 386 }
    $gw.ClientSize = New-Object Drawing.Size((S 620), (S ($cardY + $cardH + 12 + 40 + 16)))

    $noteTxt = '모든 업데이트는 원본을 우선 진행, 완료합니다.'; if ($mode -eq 'update') { $noteTxt = '버전이 낮은 경우, 순서에 맞게 진행하여 원본의 버전에 맞추어야 합니다.' }
    $nb = New-NoteBox $gw @($noteTxt) '⚠' $cDanger (New-Object Drawing.Color) $null
    $nb.SetBounds((S 16), (S 14), (S 588), (S 44))

    $pn = New-Object Windows.Forms.Panel
    $pn.BackColor = $cBg; Set-DoubleBuffered $pn
    $pn.SetBounds((S 16), (S $cardY), (S 588), (S $cardH))
    $gw.Controls.Add($pn)
    $pn.Add_Paint({
        param($s, $e)
        $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'
        $g.Clear($cBg)
        Draw-Round $g (Rc 0 0 ($s.Width - 1) ($s.Height - 1)) $cCard $cBorder 1 $false (S 8)
        $line = New-Object Drawing.Pen((RGB 238 238 238), 1)
        $rowH = S 46
        $y = S 6
        $btnIdx = 3
        $steps = @(
            @(@{ T = '원본의 사전 다운로드, 클라이언트 업데이트를 완료합니다.' }),
            @(@{ T = '동기화 필요'; K = 'r' }, @{ T = '가 떠 있는 경우 동기화가 필요합니다.'; A = $true }),
            @(@{ T = '모든 런처와 게임을 종료합니다.' }),
            @(@{ T = '업데이트 후 동기화'; K = 'btn' }, @{ T = '를 열고 안내에 따라 진행합니다.'; A = $true }),
            @(@{ T = '동기화 필요'; K = 'r' }, @{ T = '가 모두'; A = $true }, @{ T = '동기화'; K = 'g' }, @{ T = '가 된 것을 확인합니다.'; A = $true })
        )
        if ($script:gwMode -eq 'update') {
            $btnIdx = 4
            $steps = @(
                @(@{ T = '업데이트'; K = 'r' }, @{ T = '배지는 원본보다 버전이 낮은 상태를 의미합니다.'; A = $true }),
                @(@{ T = '[링크 연결]'; F = $true }, @{ T = '을 통해 먼저 원본과의 링크를 구성하세요.'; A = $true }),
                @(@{ T = '[링크 연결]'; F = $true }, @{ T = '이 완료되면'; A = $true }, @{ T = '업데이트'; K = 'r' }, @{ T = '배지는'; A = $true }, @{ T = '동기화 필요'; K = 'r' }, @{ T = '배지로 바뀝니다.'; A = $true }),
                @(@{ T = '모든 런처와 게임을 종료합니다.' }),
                @(@{ T = '업데이트 후 동기화'; K = 'btn' }, @{ T = '를 열고 안내에 따라 진행합니다.'; A = $true }),
                @(@{ T = '동기화 필요'; K = 'r' }, @{ T = '가 모두'; A = $true }, @{ T = '동기화'; K = 'g' }, @{ T = '가 된 것을 확인합니다.'; A = $true })
            )
        }
        $subs = @(
            @(@{ T = '각 링크(서브) 런처에서는 일반 업데이트가 아닌' }, @{ T = '[게임 복구]'; F = $true }, @{ T = '를 진행합니다.' }),
            @(@{ T = '[게임 복구]'; F = $true }, @{ T = '후 클라이언트를 실행하여 잔여 파일을 자동 업데이트합니다.' }),
            @(@{ T = '게임 실행이 모두 확인된 후 기존의 설정 및 백업 데이터를 정리합니다.' })
        )
        for ($i = 0; $i -lt $steps.Count; $i++) {
            $h = $rowH
            if ($i -eq $btnIdx) { $h = S 40 }
            if ($i -gt 0) { $g.DrawLine($line, (S 16), $y, ($s.Width - (S 16)), $y) }
            Draw-Round $g (Rc (S 16) ($y + (S 10)) (S 26) (S 26)) $cAccent $null 1 $false (S 13)
            Draw-Txt $g ([string]($i + 1)) $fontSmall (Rc (S 16) ($y + (S 10)) (S 26) (S 26)) ([Drawing.Color]::White) 'HorizontalCenter,VerticalCenter,SingleLine'
            Draw-Segs $g $steps[$i] (S 54) ($y + (S 11)) $cText
            $y += $h
            if ($i -eq $btnIdx) {
                $bh = S 94
                Draw-Round $g (Rc (S 16) ($y + (S 2)) ($s.Width - (S 32)) $bh) (RGB 246 248 251) (RGB 227 233 241) 1 $false (S 8)
                for ($k = 0; $k -lt 3; $k++) {
                    $by = $y + (S 2) + (S 9) + $k * (S 26)
                    Draw-Txt $g '•' $fontBase (Rc (S 30) $by (S 14) (S 24)) $cAccent 'Left,VerticalCenter,SingleLine,NoPadding'
                    Draw-Segs $g $subs[$k] (S 46) $by $cText
                }
                $y += (S 2) + $bh + (S 8)
            }
        }
        $line.Dispose()
    })

    $bc = New-Button '닫기' $false $gw
    $bc.SetBounds((S (620 - 16 - 110)), (S ($cardY + $cardH + 12)), (S 110), (S 40))
    $bc.Add_Click({ $script:gw.Close() })
    $gw.CancelButton = $bc

    # 메인 창 왼쪽에 붙이고, 자리가 없으면 오른쪽에 붙임
    $wa = [Windows.Forms.Screen]::FromControl($form).WorkingArea
    $gap = S 8
    $x = $form.Left - $gw.Width - $gap
    if ($x -lt $wa.Left) { $x = $form.Right + $gap }
    if (($x + $gw.Width) -gt $wa.Right) { $x = [Math]::Max($wa.Left, $wa.Right - $gw.Width) }
    $y = [Math]::Max($wa.Top, [Math]::Min($form.Top, $wa.Bottom - $gw.Height))
    $gw.Location = New-Object Drawing.Point($x, $y)

    $gw.Add_FormClosed({ param($fs, $fe) if ([object]::ReferenceEquals($script:gw, $fs)) { $script:gw = $null } })
    $script:gw = $gw
    $gw.Show($form)
}

# 링크 관리 탭을 열 때(또는 새로 고칠 때) 동기화가 필요한 클라이언트가 있으면 안내 창을 한 번 띄움. 닫은 뒤에는 필요 항목이 사라졌다가 다시 생길 때까지 자동으로 띄우지 않음.
function Update-GuideAuto {
    # 한 번 실행하는 동안 종류별로 한 번만 띄운다 (프로그램을 다시 실행하면 조건이 남아 있는 한 다시 뜸)
    if ((Test-SyncNeeded) -and -not $script:gwSeen) { $script:gwSeen = $true; Show-GuideWindow $true 'sync'; return }
    if ((Test-UpdateNeeded) -and -not $script:gwSeenUpd) { $script:gwSeenUpd = $true; Show-GuideWindow $true 'update' }
}

# ================================================================ 점검: 링크 점검 ([링크 관리]의 창) / 클라이언트 점검 (탭)
#  링크 점검: 링크 상태와 링크 클라이언트의 런처 설정 파일을 원본 기준으로 점검하고, 고른 항목만 고친다. 기준값은 저장하지 않고 점검할 때마다 원본에서 읽는다.
#  등급: must(해결 필수, 고칠 수 있으면 기본 선택) / rec(권장, 기본 해제) / info(확인, 기본 해제. 조치할 필요는 없지만 원하면 수정 가능). Fix = 이 화면에서 고칠 수 있는가
#  최상위 version 은 런처가 옛 설정 형식을 변환할 때만 읽고 새 설정에서는 비어 있는 것이 기본이므로 점검하지 않는다.
#  앱 ID 는 대상 런처의 KRApp.conf → 기존 설정 값 → 등록된 종류 순으로 정한다. LocalGameResources.json 은 고치지 않는다.

$RepVerRx = '^\d+\.\d+(\.\d+)?$'
$RepTopRx = '^(\s*\{[^{}]*?"version"\s*:\s*")([^"]*)(")'      # bundles 앞에 있는 최상위 version

# 결과에 함께 보여 줄 파일 위치 (Wuthering Waves Game 폴더 기준)
$RepFiles = @{
    broken = 'Client\Content, Client\Saved'; lag = '원본의 launcherDownloadConfig.json'; nosrc = '원본의 launcherDownloadConfig.json'
    cfg = 'launcherDownloadConfig.json'; appid = 'launcherDownloadConfig.json의 appId'
    miss = 'launcherDownloadConfig.json, launcherDownloadConfig 폴더'; ver = 'launcherDownloadConfig.json, launcherDownloadConfig 폴더'; higher = 'launcherDownloadConfig.json, launcherDownloadConfig 폴더'
    patch = 'launcherDownloadConfig.json의 bundles'; pre = 'launcherDownload\launcherDownloadConfig.json'; old = 'launcherDownload\launcherDownloadConfig.json'
}

# 설정 파일 읽기. State: none(없음) / bad(손상) / ok
function Read-RepairJson([string]$f) {
    $r = @{ State = 'none'; Text = ''; Bom = $false; J = $null }
    if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { return $r }
    $r.State = 'bad'
    try {
        $t = Read-JsonText $f; $r.Text = $t.Text; $r.Bom = $t.Bom
        $j = $t.Text | ConvertFrom-Json
        if ($j -is [Management.Automation.PSCustomObject]) { $r.J = $j; $r.State = 'ok' }
    } catch { }
    return $r
}
# 앞 두 자리 비교: -1(a 가 낮음) / 0 / 1. 읽을 수 없으면 $null
function Compare-RepairMinor([string]$a, [string]$b) {
    if ($a -notmatch $RepVerRx -or $b -notmatch $RepVerRx) { return $null }
    $x = [version]$a; $y = [version]$b
    return (New-Object Version($x.Major, $x.Minor)).CompareTo((New-Object Version($y.Major, $y.Minor)))
}
function Get-RepairKindText([string]$id) {
    foreach ($k in $script:KRKinds) { if ($k.Id -eq $id) { return ('{0}({1})' -f $k.Name, $id) } }
    if ($id) { return $id }
    return '없음'
}
# 원본 기준 링크 현황: Any(원본에 연결된 것이 있음) / Quality(원본에 연결된 품질) / Broken(대상이 없는 링크)
function Get-RepairLinks([string]$srcGame, [string]$dstGame) {
    $r = @{ Any = $false; Quality = @(); Broken = @() }
    foreach ($it in $Items) {
        $li = Get-LinkInfo (Join-Path $dstGame $it.Sub)
        if ($li.Kind -ne 'link') { continue }
        if (-not $li.TargetExists) { $r.Broken += $it.Key; continue }
        if ((Get-NormPath $li.Target) -ine (Get-NormPath (Join-Path $srcGame $it.Sub))) { continue }
        $r.Any = $true
        if (-not $it.Fixed) { $r.Quality += $it.Key }
    }
    return $r
}

# 링크 클라이언트 한 곳 점검 (읽기만 함). 반환: @{ Linked; Items = @(@{Code;Grade;Title;Detail;Fix;Sel}); 이하 수정에 쓰는 값 }
function Get-RepairCheck([string]$srcGame, [string]$root, [string]$dstGame, [string]$kind, $sv, $srcVer) {
    $lk = Get-RepairLinks $srcGame $dstGame
    $c = @{ Linked = [bool]($lk.Any -or $lk.Broken.Count -gt 0); Items = @(); Quality = @($lk.Quality); Bundles = @{}; Packs = [ordered]@{}; Root = $null; AppId = ''; Top = ''; Fill = '' }
    if (-not $c.Linked) { return $c }
    $add = { param($code, $grade, $title, $detail, $fix, $sel) $c.Items += @{ Code = $code; Grade = $grade; Title = $title; Detail = $detail; File = $RepFiles[$code]; Fix = [bool]$fix; Sel = [bool]($fix -and $sel) } }

    if ($lk.Broken.Count -gt 0) { & $add 'broken' 'must' ('링크 깨짐: ' + ($lk.Broken -join ', ')) '연결된 폴더를 찾을 수 없습니다. [링크 관리]에서 다시 연결하거나 [깨진 링크 정리]를 진행하세요.' $false $false }

    # 원본 쪽 준비 상태: 연결한 품질이 원본에서 업데이트되지 않았으면 원본 값을 기준으로 쓸 수 없다
    $ready = $true
    $lag = @(Get-SourceLag $srcGame $dstGame $sv $srcVer)
    if ($lag.Count -gt 0) {
        $ready = $false
        & $add 'lag' 'must' ('원본 미업데이트: ' + (($lag | ForEach-Object { '{0} {1}' -f $_.Key, $_.Version }) -join ', ')) ('원본 최신 버전은 {0}입니다. 원본 런처에서 이 품질을 먼저 업데이트한 뒤 다시 점검하세요.' -f $srcVer.Content) $false $false
    }
    $noSrc = @()
    foreach ($q in $c.Quality) {
        $sb = Get-SrcBundle $srcGame $q
        if (-not $sb) { $noSrc += $q; continue }
        $c.Bundles[$q] = $sb
        foreach ($pk in $sb.Packs) { if (-not $c.Packs.Contains($pk)) { $pv = $sb.Version; if ($sv.Packs.ContainsKey($pk)) { $pv = $sv.Packs[$pk] }; $c.Packs[$pk] = $pv } }
    }
    if ($noSrc.Count -gt 0) {
        $ready = $false
        & $add 'nosrc' 'must' ('원본 설정에 정보 없음: ' + ($noSrc -join ', ')) '원본 런처에서 이 품질의 설치 상태를 확인하고 [게임 복구]를 진행한 뒤 다시 점검하세요.' $false $false
    }

    $rt = Read-RepairJson (Join-Path $dstGame 'launcherDownloadConfig.json')
    $c.Root = $rt
    $oldId = ''; $m = [regex]::Match($rt.Text, '"appId"\s*:\s*"(\d+)"'); if ($m.Success) { $oldId = $m.Groups[1].Value }
    $conf = [string](Get-KRAppConfId $root)
    $regId = ''; foreach ($k in $script:KRKinds) { if ($k.Name -eq $kind) { $regId = $k.Id } }
    foreach ($x in $conf, $oldId, $regId) { if ($x) { $c.AppId = $x; break } }
    $srcTop = ''; $st = Read-RepairJson (Join-Path $srcGame 'launcherDownloadConfig.json'); if ($st.J) { $srcTop = [string]$st.J.version }
    if ($srcTop -notmatch $RepVerRx) { $srcTop = '' }
    $tm = [regex]::Match($rt.Text, $RepTopRx)
    $c.Top = $srcTop; if ($tm.Success -and $tm.Groups[2].Value -match $RepVerRx) { $c.Top = $tm.Groups[2].Value }

    # 설정 파일 자체
    $rootOk = [bool]($rt.State -eq 'ok' -and $rt.J.bundles -is [Management.Automation.PSCustomObject])
    $miss = @(); $ver = @(); $higher = @(); $patch = @()
    if (-not $rootOk) {
        $t = '설정 파일 손상'; if ($rt.State -eq 'none') { $t = '설정 파일 없음' } elseif ($rt.State -eq 'ok') { $t = '설정 파일에 품질 정보 없음' }
        $fix = [bool]($ready -and $c.Bundles.Count -gt 0 -and $c.AppId)
        $d = 'launcherDownloadConfig.json을 원본 기준으로 다시 만듭니다. 앱 ID {0}, 품질 {1}' -f (Get-RepairKindText $c.AppId), ($c.Quality -join ', ')
        if ($c.Quality.Count -eq 0) { $d = 'launcherDownloadConfig.json을 만들려면 연결된 품질(UHD/HD/SD)이 필요합니다. [링크 관리]에서 먼저 연결하세요.' }
        elseif (-not $c.AppId) { $d = '클라이언트 종류를 알 수 없습니다. [링크 관리]의 [✎ 수정]에서 종류를 정한 뒤 다시 점검하세요.' }
        elseif (-not $ready) { $d = '원본을 먼저 정리한 뒤 다시 만들 수 있습니다.' }
        & $add 'cfg' 'must' $t $d $fix $true
    } else {
        foreach ($q in @($c.Quality | Where-Object { $c.Bundles.ContainsKey($_) })) {
            $b = $rt.J.bundles.PSObject.Properties[$q]
            if (-not $b) { $miss += $q; continue }
            $v = [string]$b.Value.version; $sb = $c.Bundles[$q]; $cmp = Compare-RepairMinor $v $sb.Version
            if ($cmp -eq 1) { $higher += ('{0} {1}' -f $q, $v) }
            elseif ($null -eq $cmp -or $cmp -ne 0) { if (-not $v) { $v = '없음' }; $ver += ('{0} {1} → {2}' -f $q, $v, $sb.Version) }
            elseif ($v -ne $sb.Version) { $patch += ('{0} {1} (원본 {2})' -f $q, $v, $sb.Version) }
        }
    }
    foreach ($pk in @($c.Packs.Keys)) {
        $p = Read-RepairJson (Join-Path $dstGame ('launcherDownloadConfig\' + $pk + '.json'))
        if ($p.State -ne 'ok') { $miss += ($pk + '.json'); continue }
        $v = [string]$p.J.version; $cmp = Compare-RepairMinor $v $c.Packs[$pk]
        if ($cmp -eq 1) { $higher += ('{0}.json {1}' -f $pk, $v) }
        elseif ($null -eq $cmp -or $cmp -ne 0) { if (-not $v) { $v = '없음' }; $ver += ('{0}.json {1} → {2}' -f $pk, $v, $c.Packs[$pk]) }
        elseif ($v -ne $c.Packs[$pk]) { $patch += ('{0}.json {1} (원본 {2})' -f $pk, $v, $c.Packs[$pk]) }
    }
    if ($miss.Count -gt 0) {
        $d = '연결된 품질의 정보가 설정에 없거나 손상되었습니다. 원본 기준으로 추가합니다.'; if (-not $ready) { $d = '원본을 먼저 정리한 뒤 추가할 수 있습니다.' }
        & $add 'miss' 'must' ('품질 정보 없음: ' + ($miss -join ', ')) $d $ready $true
    }
    if ($higher.Count -gt 0 -and $lag.Count -eq 0) { & $add 'higher' 'must' ('원본보다 높은 버전: ' + ($higher -join ', ')) '원본 런처를 먼저 업데이트한 뒤 다시 점검하세요.' $false $false }
    $pre = Get-PreDownloadInfo $dstGame
    if ($ver.Count -gt 0) {
        $fix = [bool]($ready -and $higher.Count -eq 0 -and $pre.Dirs.Count -eq 0)
        $d = $ver -join ', '
        if ($pre.Dirs.Count -gt 0) { $d += '. 사전 다운로드 파일이 있어 [링크 관리]의 [업데이트 후 동기화]로 진행해야 합니다.' }
        elseif (-not $fix) { $d += '. 원본을 먼저 정리한 뒤 맞출 수 있습니다.' }
        & $add 'ver' 'must' '원본과 버전 다름' $d $fix $true
    }

    if ($rootOk) {
        if (-not $oldId) {
            $d = '수정 시 {0} 값으로 채웁니다.' -f (Get-RepairKindText $c.AppId); if (-not $c.AppId) { $d = '클라이언트 종류를 알 수 없습니다. [링크 관리]의 [✎ 수정]에서 종류를 정한 뒤 다시 점검하세요.' }
            & $add 'appid' 'rec' '클라이언트의 앱 ID 없음' $d ([bool]$c.AppId) $false
        } elseif ($conf -and $conf -ne $oldId) {
            & $add 'appid' 'rec' '클라이언트의 앱 ID가 런처 설정과 다름' ('클라이언트 {0}, 런처 설정 {1}. 수정 시 런처 값에 맞춥니다.' -f (Get-RepairKindText $oldId), (Get-RepairKindText $conf)) $true $false
        }
    }
    $dl = Read-RepairJson (Join-Path $dstGame 'launcherDownload\launcherDownloadConfig.json')
    if ([regex]::IsMatch($dl.Text, '"(?:isPreDownload|isPreDownloadComplete)"\s*:\s*true')) {
        if ($pre.Dirs.Count -gt 0) { & $add 'pre' 'rec' '사전 다운로드 있음' '링크 런처의 사전 다운로드는 원본을 손상시킬 수 있습니다. [링크 관리]의 [업데이트 후 동기화]로 정리하세요.' $false $false }
        else { & $add 'pre' 'rec' '사전 다운로드 표시가 남아 있음' '사전 다운로드 파일은 없는데 표시만 켜져 있습니다. 표시를 끕니다.' ($dl.State -eq 'ok') $false }
    }

    if ($patch.Count -gt 0) { & $add 'patch' 'info' '끝자리 버전만 다름' (($patch -join ', ') + '. 게임을 실행하면 스스로 맞추므로 수정할 필요는 없습니다. 수정 시 원본 값에 맞춥니다.') ($ready -and $higher.Count -eq 0 -and $pre.Dirs.Count -eq 0) $false }
    # 사전 다운로드 파일이 있으면 동기화로 정리해야 하므로 기록은 다루지 않는다
    if ($dl.J -and $pre.Dirs.Count -eq 0 -and (Compare-RepairMinor ([string]$dl.J.version) $srcVer.Content) -eq -1) { & $add 'old' 'info' '이전 버전의 다운로드 기록이 남아 있음' '런처가 남긴 이전 버전의 다운로드 기록입니다. 삭제할 필요는 없습니다.' $true $false }
    return $c
}

# 고른 항목($codes)의 수정 내용 계산 (쓰지 않음). 반환: @{ Rel; Text; Bom; Changes } 배열
function Get-RepairEdits($c, [string]$dstGame, [string[]]$codes) {
    $out = @()
    $rel = 'launcherDownloadConfig.json'; $txt = $c.Root.Text; $bom = $c.Root.Bom; $ch = @()
    $qs = @('UHD', 'HD', 'SD' | Where-Object { $c.Bundles.ContainsKey($_) })
    $setAt = { param($t, $g, $v) $t.Substring(0, $g.Index) + $v + $t.Substring($g.Index + $g.Length) }
    if ($codes -contains 'cfg') {
        $txt = '{{"appId":"{0}","version":"{1}","state":"","bundles":{{{2}}}}}' -f $c.AppId, $c.Top, (($qs | ForEach-Object { $c.Bundles[$_].Json }) -join ',')
        $bom = $false; $ch += ('새로 만듦 (앱 ID {0}, 품질 {1})' -f (Get-RepairKindText $c.AppId), ($qs -join ', '))
    } elseif ($c.Root.State -eq 'ok') {
        foreach ($q in $qs) {
            $b = $null; if ($c.Root.J.bundles) { $b = $c.Root.J.bundles.PSObject.Properties[$q] }
            $sb = $c.Bundles[$q]
            if (-not $b) {
                if ($codes -notcontains 'miss') { continue }
                $n = Add-BundleToText $txt $sb.Json; if (-not $n) { throw ($q + ' 정보를 추가할 위치를 찾지 못했습니다.') }
                $txt = $n; $ch += ('bundles.{0} 추가 ({1})' -f $q, $sb.Version)
            } else {
                $old = [string]$b.Value.version
                if ($old -eq $sb.Version) { continue }
                $need = 'ver'; if ((Compare-RepairMinor $old $sb.Version) -eq 0) { $need = 'patch' }
                if ($codes -notcontains $need) { continue }
                $m = [regex]::Match($txt, ('("' + $q + '"\s*:\s*\{[^{}]*?"version"\s*:\s*")([^"]*)(")'))
                if ($m.Success) { $txt = & $setAt $txt $m.Groups[2] $sb.Version }
                else {
                    $n = Remove-BundleFromText $txt $q; if ($n) { $n = Add-BundleToText $n $sb.Json }
                    if (-not $n) { throw ($q + ' 버전을 고칠 위치를 찾지 못했습니다.') }
                    $txt = $n
                }
                $ch += ('bundles.{0}.version  {1} → {2}' -f $q, $old, $sb.Version)
            }
        }
        if ($codes -contains 'appid') {
            $m = [regex]::Match($txt, '("appId"\s*:\s*")([^"]*)(")')
            if ($m.Success) { $old = $m.Groups[2].Value; $txt = & $setAt $txt $m.Groups[2] $c.AppId }
            else {
                if ($c.Root.J.PSObject.Properties['appId']) { throw 'appId 값의 형식을 알 수 없습니다.' }
                $old = ''; $i = $txt.IndexOf('{') + 1; $sep = ','; if (@($c.Root.J.PSObject.Properties).Count -eq 0) { $sep = '' }
                $txt = $txt.Substring(0, $i) + '"appId":"' + $c.AppId + '"' + $sep + $txt.Substring($i)
            }
            $ch += ('appId  {0} → {1}' -f (Get-RepairKindText $old), (Get-RepairKindText $c.AppId))
        }
    }
    # 팩 파일을 먼저, 기본 설정 파일을 나중에 쓴다
    foreach ($pk in @($c.Packs.Keys)) {
        $pr = 'launcherDownloadConfig\' + $pk + '.json'; $p = Read-RepairJson (Join-Path $dstGame $pr); $v = $c.Packs[$pk]
        if ($p.State -ne 'ok') {
            if ($codes -contains 'miss') { $out += @{ Rel = $pr; Text = ('{{"packName":"{0}","version":"{1}"}}' -f $pk, $v); Bom = $false; Changes = @('새로 만듦 (' + $v + ')') } }
        } elseif ([string]$p.J.version -ne $v) {
            $need = 'ver'; if ((Compare-RepairMinor ([string]$p.J.version) $v) -eq 0) { $need = 'patch' }
            if ($codes -notcontains $need) { continue }
            $m = [regex]::Match($p.Text, '("version"\s*:\s*")([^"]*)(")')
            $n = '{{"packName":"{0}","version":"{1}"}}' -f $pk, $v; if ($m.Success) { $n = & $setAt $p.Text $m.Groups[2] $v }
            $out += @{ Rel = $pr; Text = $n; Bom = $p.Bom; Changes = @('version  {0} → {1}' -f $p.J.version, $v) }
        }
    }
    if ($ch.Count -gt 0) { $out += @{ Rel = $rel; Text = $txt; Bom = $bom; Changes = $ch } }
    if ($codes -contains 'extra') { foreach ($x in $c.Extra) { $out += @{ Rel = $x; Delete = $true; Text = $null; Bom = $false; Changes = @('다른 런처의 전용 파일 삭제 (백업 보관)') } } }
    if ($codes -contains 'old') { $out += @{ Rel = 'launcherDownload\launcherDownloadConfig.json'; Delete = $true; Text = $null; Bom = $false; Changes = @('이전 다운로드 기록 삭제 (백업 보관)') } }
    elseif ($codes -contains 'pre') {
        $pr = 'launcherDownload\launcherDownloadConfig.json'; $p = Read-RepairJson (Join-Path $dstGame $pr)
        if ($p.State -eq 'ok') { $out += @{ Rel = $pr; Text = [regex]::Replace($p.Text, '("(?:isPreDownload|isPreDownloadComplete)"\s*:\s*)true', '${1}false'); Bom = $p.Bom; Changes = @('사전 다운로드 표시  true → false') } }
    }
    return $out
}

# 수정 적용: 수정 전 파일을 backup_repair_<link 또는 client>_<시각>\settings 에 백업하고 쓴다. 중간에 실패하면 모두 되돌리고 예외. 반환: 되돌리기용 기록
function Invoke-RepairEdits([string]$dstGame, $edits, [string]$stamp) {
    $bkRoot = Join-Path $dstGame ('backup_repair_' + $stamp + '\settings')
    $done = @()
    try {
        foreach ($e in $edits) {
            $f = Join-Path $dstGame $e.Rel; $bk = ''
            if (Test-Path -LiteralPath $f -PathType Leaf) {
                $bk = Join-Path $bkRoot $e.Rel
                New-Item -ItemType Directory -Force -Path (Split-Path $bk -Parent) -ErrorAction Stop | Out-Null
                Copy-Item -LiteralPath $f -Destination $bk -Force -ErrorAction Stop
            } else { New-Item -ItemType Directory -Force -Path (Split-Path $f -Parent) -ErrorAction Stop | Out-Null }
            $done += @{ File = $f; Bak = $bk; New = $e.Text; Deleted = [bool]$e.Delete }
            $w = '수정'; if (-not $bk) { $w = '생성' }
            if ($e.Delete) { [IO.File]::Delete($f); $w = '삭제' } else { Write-JsonText $f $e.Text $e.Bom }
            Log ('  [{0}] {1}' -f $w, $e.Rel)
            foreach ($x in $e.Changes) { Log ('      ' + $x) }
        }
    } catch {
        $msg = $_.Exception.Message
        [void](Undo-RepairFiles $done $true)
        throw $msg
    }
    return $done
}
# 기록을 되돌림. 그 사이 내용이 바뀐 파일은 건너뜀($force 면 확인하지 않음). 반환: 되돌리지 못한 파일 수
function Undo-RepairFiles($recs, [bool]$force = $false) {
    $bad = 0
    $list = @($recs); [array]::Reverse($list)
    foreach ($r in $list) {
        try {
            $exists = Test-Path -LiteralPath $r.File -PathType Leaf
            $same = $false
            if ($r.Deleted) { $same = -not $exists } elseif ($exists) { $same = ((Read-JsonText $r.File).Text -ceq $r.New) }
            if (-not $force -and -not $same) { $bad++; Log ('  [건너뜀] 그 사이 바뀐 파일: ' + $r.File); continue }
            if ($r.Bak) { Copy-Item -LiteralPath $r.Bak -Destination $r.File -Force -ErrorAction Stop; Log ('  [복원] ' + $r.File) }
            elseif ($exists) { [IO.File]::Delete($r.File); Log ('  [삭제] 수정할 때 만든 파일: ' + $r.File) }
        } catch { $bad++; Log ('  [복원 실패] ' + $r.File + ': ' + $_.Exception.Message) }
    }
    return $bad
}

# ---------------------------------------------------------------- 클라이언트 점검 (링크 여부와 관계없이 앱 ID 와 게임 파일 확인. 파일은 읽기만 함)
#  1) 런처의 앱 ID(KRApp.conf)와 게임 파일의 종류가 맞는지 먼저 본다. 게임 폴더를 덮어쓰면 설정과 목록도 함께 바뀌므로 게임 폴더 밖의 값을 기준으로 한다.
#  2) 맞을 때만 런처가 서버에서 받은 목록(launcherDownload\<팩>\<버전>\OriginResource.json)과 크기·MD5 를 비교한다.
#     이 목록은 [게임 복구]를 시작하면 생기고, 끝나면 지워지며, [게임 시작]을 누르면 다시 생긴다. 현재 버전의 목록이 없으면 정상으로 보지 않고 확인 불가로 표시한다.
#     목록이 없으면 물어본 뒤 런처와 같은 주소에서 목록만 받는다. 버전과 MD5 가 맞을 때만 쓰며, 메모리에만 두고 다음 점검을 시작할 때 비운다.
#  LocalGameResources.json 은 런처가 직접 받은 파일만 적으므로 기준으로 쓰지 않는다. Client\Saved 는 게임이 스스로 바꾸므로 제외한다.
#  Paks/UHD/HD/SD 항목은 런처끼리 같아 다른 클라이언트의 같은 버전 목록으로 대신할 수 있다. 나머지 항목은 런처마다 달라 대신할 수 없다.

$CliShared = @('Paks', 'UHD', 'HD', 'SD')
# 런처 전용 파일 (Client\Binaries\Win64 기준). 스팀에는 EOSSDK 도 있으므로 순서대로 판정한다. 공식은 전용 파일이 없다
$CliMarks = @(
    @{ Id = '50019'; Files = @('steam_api64.dll', 'steam_appid.txt') },
    @{ Id = '50009'; Files = @('play_pc_sdk.dll') },
    @{ Id = '50003'; Files = @('EOSSDK-Win64-Shipping.dll') }
)
$CliSdk = 'client/binaries/win64/thirdparty/krpcsdk_global/'

# 파일 비교기. 화면이 멈추지 않도록 별도 스레드에서 읽는다 (처음 쓸 때 한 번만 준비)
function Initialize-ClientVerify {
    if ('WWCLVerify' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Security.Cryptography;
using System.Threading;

public class WWCLVerify
{
    // Result: 0 확인 안 함 / 1 일치 / 2 없음 / 3 크기 다름 / 4 내용 다름 / 5 읽지 못함
    public string[] Paths; public long[] Sizes; public string[] Md5; public bool[] Hash; public int[] Result;
    public volatile bool Cancel;
    long done; int next = -1; int alive;
    public long Done { get { return Interlocked.Read(ref done); } }
    public bool Finished { get { return Thread.VolatileRead(ref alive) == 0; } }

    public WWCLVerify(string[] p, long[] s, string[] m, bool[] h) { Paths = p; Sizes = s; Md5 = m; Hash = h; Result = new int[p.Length]; }

    public void Start(int threads)
    {
        alive = threads;
        for (int i = 0; i < threads; i++) { Thread t = new Thread(Run); t.IsBackground = true; t.Priority = ThreadPriority.BelowNormal; t.Start(); }
    }
    void Run()
    {
        try
        {
            byte[] buf = new byte[1 << 20];
            while (!Cancel)
            {
                int i = Interlocked.Increment(ref next);
                if (i >= Paths.Length) break;
                Result[i] = One(i, buf);
            }
        }
        finally { Interlocked.Decrement(ref alive); }
    }
    int One(int i, byte[] buf)
    {
        try
        {
            FileInfo fi = new FileInfo(Paths[i]);
            if (!fi.Exists) return 2;
            if (fi.Length != Sizes[i]) return 3;
            if (!Hash[i]) return 1;
            using (MD5 md = MD5.Create())
            using (FileStream fs = new FileStream(Paths[i], FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete, 4096, FileOptions.SequentialScan))
            {
                int n;
                while ((n = fs.Read(buf, 0, buf.Length)) > 0)
                {
                    if (Cancel) return 0;
                    md.TransformBlock(buf, 0, n, null, 0);
                    Interlocked.Add(ref done, n);
                }
                md.TransformFinalBlock(buf, 0, 0);
                string h = BitConverter.ToString(md.Hash).Replace("-", "");
                return string.Equals(h, Md5[i], StringComparison.OrdinalIgnoreCase) ? 1 : 4;
            }
        }
        catch { return 5; }
    }
}
'@
}

# 드라이브가 SSD 면 4, 아니거나 알 수 없으면 1 (HDD 는 동시에 읽으면 오히려 느려짐)
$script:cliThreads = @{}
function Get-DriveThreads([string]$letter) {
    if (-not $script:cliThreads.ContainsKey($letter)) {
        $n = 1
        try {
            $num = (Get-Partition -DriveLetter $letter -ErrorAction Stop).DiskNumber
            $d = Get-PhysicalDisk -ErrorAction Stop | Where-Object { [string]$_.DeviceId -eq [string]$num } | Select-Object -First 1
            if ($d -and [string]$d.MediaType -eq 'SSD') { $n = 4 }
        } catch { }
        $script:cliThreads[$letter] = $n
    }
    return $script:cliThreads[$letter]
}

# 서버 목록 읽기. 반환: 소문자 경로 → @{ Rel; Size; Md5 }. 없거나 손상되면 $null
function Read-ServerList([string]$game, [string]$pack, [string]$ver) {
    return (ConvertTo-ServerList (Read-RepairJson (Join-Path $game ('launcherDownload\{0}\{1}\OriginResource.json' -f $pack, $ver))).J)
}
function ConvertTo-ServerList($j) {
    if (-not $j -or -not $j.resource) { return $null }
    $r = @{}
    foreach ($x in $j.resource) {
        $k = ([string]$x.dest).Replace('\', '/').TrimStart('/')
        if (-not $k -or $k -match '(^|/)\.\.(/|$)|:' -or [string]$x.md5 -notmatch '^[0-9a-fA-F]{32}$') { return $null }   # 게임 폴더 밖을 가리키거나 형식이 다르면 쓰지 않는다
        $r[$k.ToLowerInvariant()] = @{ Rel = $k; Size = [long]$x.size; Md5 = [string]$x.md5 }
    }
    if ($r.Count -eq 0) { return $null }
    return $r
}

# ---- 서버에서 목록 받기 (PC 에 목록이 없고 사용자가 동의했을 때만)
$script:cliLists = @{}       # 이번 점검에서 받은 목록. 키: 앱 ID|팩|버전 (점검할 때마다 비움)
$script:cliListNote = @{}    # 받지 못한 이유 (점검할 때마다 비움)
$CliGuide = '런처에서 [게임 시작]을 누른 뒤 다시 점검하세요. 그래도 없으면 [게임 복구]를 마치고 [게임 시작]을 누르세요.'
# 주소를 차례로 시도해 받은 내용을 돌려준다. 실패하거나 취소하면 $null. $tick: 기다리는 동안 실행할 블록
function Get-WebBytes([string[]]$urls, [int]$max, [scriptblock]$tick) {
    Add-Type -AssemblyName System.Net.Http
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    foreach ($u in $urls) {
        if ($script:cliCancel) { return $null }
        if ($u -notmatch '^https://') { continue }
        $hc = $null
        try {
            $h = New-Object Net.Http.HttpClientHandler; $h.AutomaticDecompression = 'GZip, Deflate'
            $hc = New-Object Net.Http.HttpClient($h); $hc.Timeout = [TimeSpan]::FromSeconds(10); $hc.MaxResponseContentBufferSize = $max
            $t = $hc.GetByteArrayAsync($u)
            while (-not $t.IsCompleted) { & $tick; if ($script:cliCancel) { $hc.CancelPendingRequests() }; Start-Sleep -Milliseconds 40 }
            if ([string]$t.Status -eq 'RanToCompletion') { return , $t.Result }
        } catch { } finally { if ($hc) { $hc.Dispose() } }
    }
    return $null
}
# 런처 설정에 적힌 주소에서 명조(G153)의 게임 정보(index.json)를 받는다. 실패하면 $null
function Get-ServerIndex([string]$root, [scriptblock]$tick) {
    try {
        $j = (Read-KRAppConfText $root) | ConvertFrom-Json
        $g = @($j.games | Where-Object { $_.gameId -eq 'G153' })[0]; if (-not $g) { return $null }
        $b = Get-WebBytes @([string]$g.configUrl, [string]$g.backUpConfigUrl) 5MB $tick; if (-not $b) { return $null }
        return ([Text.Encoding]::UTF8.GetString($b).TrimStart([char]0xFEFF) | ConvertFrom-Json)
    } catch { return $null }
}
# 점검에 필요한 목록을 받아 $script:cliLists 에 넣는다
function Receive-ServerLists($rows, [scriptblock]$tick) {
    $idx = @{}
    foreach ($row in $rows) {
        $id = $row.Check.ConfId
        foreach ($n in $row.Check.Need) {
            if ($script:cliCancel) { return }
            $key = '{0}|{1}|{2}' -f $id, $n.Pack, $n.Ver
            if ($script:cliLists[$key]) { continue }
            if (-not $idx.ContainsKey($id)) { $idx[$id] = Get-ServerIndex $row.Ds.Root $tick }
            $why = '서버에서 목록을 받지 못했습니다. 인터넷 연결을 확인한 뒤 다시 점검하거나, ' + $CliGuide; $list = $null
            $p = $null; if ($idx[$id]) { $p = $idx[$id].resourcePacks.($n.Pack) }
            if ($p -and [string]$p.version -ne $n.Ver) {
                $why = '설치된 버전({0})이 서버의 현재 버전({1})과 달라 서버 목록을 쓸 수 없습니다. 런처에서 업데이트를 확인한 뒤 다시 점검하세요.' -f $n.Ver, $p.version
            } elseif ($p -and [string]$p.indexFile -match '^[A-Za-z0-9._/-]+$') {
                $urls = @($idx[$id].cdnList | ForEach-Object { ([string]$_.url).TrimEnd('/') + '/' + ([string]$p.indexFile).TrimStart('/') })
                $b = Get-WebBytes $urls 30MB $tick
                if ($b) {
                    $md = [Security.Cryptography.MD5]::Create(); $h = [BitConverter]::ToString($md.ComputeHash([byte[]]$b)).Replace('-', ''); $md.Dispose()
                    if ($h -ieq [string]$p.indexFileMd5) { try { $list = ConvertTo-ServerList ([Text.Encoding]::UTF8.GetString($b).TrimStart([char]0xFEFF) | ConvertFrom-Json) } catch { } }
                }
            }
            if ($script:cliCancel) { return }
            $w = '받지 못함'
            if ($list) { $script:cliLists[$key] = $list; $w = '받음' } else { $script:cliListNote[$key] = $why }
            Log ('[서버 목록] {0}  {1} {2}: {3}' -f $row.Cl.Name, $n.Pack, $n.Ver, $w)
        }
    }
}
# 목록을 서버에서 받을지 확인. PC 에 있는 목록(파란색)과 없는 목록(빨간색)을 나눠 보여 준다. 반환: 받으면 $true
function Get-ServerListLines($rows, [string]$prop) {
    return @($rows | Where-Object { $_.Check.$prop } | ForEach-Object { '•  {0}: {1}' -f $_.Cl.Name, (@($_.Check.$prop | ForEach-Object { '{0} {1}' -f $_.Pack, $_.Ver }) -join ', ') })
}
function Confirm-ServerLists($rows) {
    $have = @(Get-ServerListLines $rows 'Have'); $need = @(Get-ServerListLines $rows 'Need')
    $dg = New-DialogForm '서버 파일 목록 확인' 520 300
    $y = 16
    # 제목과 목록이 든 색 상자. 목록이 길면 상자 안에서 스크롤한다. 반환: 상자 높이
    $section = {
        param([string]$title, $lines, $fill, $line, $accent, $top)
        $box = New-Object Windows.Forms.Panel; $box.BackColor = $fill; $box.Tag = @{ Fill = $fill; Line = $line }
        Set-DoubleBuffered $box
        $box.Add_Paint({ param($p, $e) $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'; $g.Clear($p.Parent.BackColor); Draw-Round $g (Rc 0 0 $p.Width $p.Height) $p.Tag.Fill $p.Tag.Line 1 $false (S 8) })
        $tl = New-DlgLabel $title $accent; $tl.Font = $fontBold; $tl.UseMnemonic = $false
        [void](Add-DlgControl $box $tl 16 12 456 24)
        $sc = New-Object Windows.Forms.Panel; $sc.BackColor = $fill
        $tx = New-DlgLabel ($lines -join "`r`n"); $tx.Font = $fontBase; $tx.UseMnemonic = $false; $tx.AutoSize = $true
        $tx.MaximumSize = New-Object Drawing.Size((S 436), 0); $tx.Location = New-Object Drawing.Point(0, 0)
        $sc.Controls.Add($tx)
        $h = [int][Math]::Ceiling($tx.GetPreferredSize((New-Object Drawing.Size((S 436), 0))).Height / (S 100) * 100) + 2
        if ($h -gt 150) { $h = 150; $sc.AutoScroll = $true }
        [void](Add-DlgControl $box $sc 16 42 460 $h)
        [void](Add-DlgControl $dg $box 16 $top 488 ($h + 54))
        return ($h + 54)
    }
    if ($have.Count -gt 0) { $y += (& $section '다음 점검에 필요한 파일 목록을 확인하였습니다.' $have (RGB 240 246 253) (RGB 178 208 240) $cAccent $y) + 12 }
    $y += (& $section '다음 점검에 필요한 파일 목록을 찾을 수 없습니다.' $need $cNeedFill $cNeedLine $cDanger $y) + 16
    $no = '[아니요]를 누르면 목록이 확인되어 가능한 점검만 진행합니다.'
    if ($have.Count -eq 0) { $no = '[아니요]를 누르면 파일 비교를 건너뛰고 나머지 점검만 진행합니다.' }
    $msg = New-DlgLabel ("쿠로게임즈 서버에서 해당 목록을 받을 수 있습니다.`r`n목록은 이번 점검에만 사용하며 저장하지 않습니다. 진행할까요?`r`n`r`n" + $no)
    [void](Add-DlgControl $dg $msg 20 $y 484 92); $y += 104
    $btnY = New-Button '예' $true $dg; $btnY.DialogResult = 'Yes'
    $btnN = New-Button '아니요' $false $dg; $btnN.DialogResult = 'No'
    [void](Add-DlgControl $dg $btnY 292 $y 100 34)
    [void](Add-DlgControl $dg $btnN 404 $y 100 34)
    $dg.ClientSize = New-Object Drawing.Size((S 520), (S ($y + 50)))
    $dg.AcceptButton = $btnY; $dg.CancelButton = $btnN
    try { return ([string]$dg.ShowDialog($form) -eq 'Yes') } finally { $dg.Dispose() }
}

# 목록 항목의 구분: Paks/UHD/HD/SD / saved / other
function Get-ServerGroup([string]$key) {
    foreach ($s in $CliShared) { if ($key.StartsWith('client/content/' + $s.ToLowerInvariant() + '/')) { return $s } }
    if ($key.StartsWith('client/saved/')) { return 'saved' }
    return 'other'
}
# 전용 파일로 종류 판정. $has: 파일 이름을 받아 있는지 돌려주는 블록. SDK 가 없으면 '' (판단할 수 없음)
function Get-FileKind([scriptblock]$has) {
    if (-not (& $has 'krsdk.dll')) { return '' }
    foreach ($m in $CliMarks) { foreach ($f in $m.Files) { if (& $has $f) { return $m.Id } } }
    return '50004'
}
function Get-KindNameById([string]$id) { foreach ($k in $script:KRKinds) { if ($k.Id -eq $id) { return $k.Name } }; if ($id) { return $id }; return '미확인' }

# 클라이언트 한 곳의 앱 ID·종류 확인과 비교 준비 (파일 내용은 읽지 않음). $others: 목록을 대신 읽을 다른 게임 폴더
# 반환: @{ Items; Root; AppId; Match; Outer; Shared = @{ 폴더 = @{ Dir; Own; List } }; Packs }
function Get-ClientBase([string]$root, [string]$game, [string]$kind, $others) {
    $c = @{ Items = @(); Quality = @(); Bundles = @{}; Packs = [ordered]@{}; Root = $null; AppId = ''; Top = ''; Match = $true; Outer = $null; Shared = [ordered]@{}; NoList = $false; Extra = @(); Need = @(); Have = @(); ConfId = '' }
    $add = { param($code, $grade, $title, $detail, $file, $fix, $sel) $c.Items += @{ Code = $code; Grade = $grade; Title = $title; Detail = $detail; File = $file; Fix = [bool]$fix; Sel = [bool]($fix -and $sel) } }
    $cfg = 'launcherDownloadConfig.json'
    $rt = Read-RepairJson (Join-Path $game $cfg); $c.Root = $rt
    $oldId = ''; $m = [regex]::Match($rt.Text, '"appId"\s*:\s*"(\d+)"'); if ($m.Success) { $oldId = $m.Groups[1].Value }
    $conf = [string](Get-KRAppConfId $root)
    $regId = ''; foreach ($k in $script:KRKinds) { if ($k.Name -eq $kind) { $regId = $k.Id } }
    $want = $conf; if (-not $want) { $want = $regId }
    $c.AppId = $want

    # 설치된 팩과 버전
    $vers = @{}; $busy = $false
    if ($rt.State -eq 'ok' -and $rt.J.bundles -is [Management.Automation.PSCustomObject]) {
        foreach ($b in $rt.J.bundles.PSObject.Properties) {
            if ([string]$b.Value.state) { $busy = $true }
            foreach ($pk in @($b.Value.resourcePacks)) {
                if (-not $pk -or [string]$pk -notmatch '^[A-Za-z0-9_-]+$') { continue }
                $v = [string]$b.Value.version
                $pj = Read-RepairJson (Join-Path $game ('launcherDownloadConfig\' + $pk + '.json')); if ($pj.J -and [string]$pj.J.version -match $RepVerRx) { $v = [string]$pj.J.version }
                if ($v -match $RepVerRx) { $vers[[string]$pk] = $v }
            }
        }
    }
    $lists = @{}; foreach ($pk in @($vers.Keys)) { $lists[$pk] = Read-ServerList $game $pk $vers[$pk] }
    # PC 에 없으면 서버에서 받아 둔 목록을 쓴다
    $c.ConfId = $conf; $srv = @{}
    if ($conf) { foreach ($pk in @($vers.Keys)) { if (-not $lists[$pk]) { $x = $script:cliLists[('{0}|{1}|{2}' -f $conf, $pk, $vers[$pk])]; if ($x) { $lists[$pk] = $x; $srv[$pk] = $true } } } }

    # 1) 런처와 게임 파일의 종류
    $own = $lists['common']
    $onDisk = { param($f) (Test-Path -LiteralPath (Join-Path $game ('Client\Binaries\Win64\' + $f)) -PathType Leaf) -or (Test-Path -LiteralPath (Join-Path $game ('Client\Binaries\Win64\ThirdParty\KrPcSdk_Global\' + $f)) -PathType Leaf) }
    $inList = { param($f) $own.ContainsKey('client/binaries/win64/' + $f.ToLowerInvariant()) -or $own.ContainsKey($CliSdk + $f.ToLowerInvariant()) }
    $diskId = Get-FileKind $onDisk; $listId = ''; if ($own -and -not $srv['common']) { $listId = Get-FileKind $inList }   # 서버에서 받은 목록은 늘 런처와 같은 종류이므로 판정에 쓰지 않는다
    $fileId = $diskId; if ($listId) { $fileId = $listId }
    if ($conf -and $regId -and $conf -ne $regId) { & $add 'reg' 'rec' '목록에 추가할 때와 런처의 종류가 다름' ('추가할 때 {0}, 현재 런처 설정 {1}. 폴더를 교체했다면 맞는 런처인지 확인하고, 맞으면 목록에서 제거한 뒤 다시 추가하세요.' -f (Get-RepairKindText $regId), (Get-RepairKindText $conf)) '런처의 Assets\KRApp.conf' $false $false }
    if (-not $want) { & $add 'kind' 'info' '런처의 종류를 확인할 수 없음' '런처 설정에서 앱 ID를 읽을 수 없습니다. 런처를 한 번 실행한 뒤 도구를 다시 열어 점검하세요.' '런처의 Assets\KRApp.conf' $false $false; $c.Match = $false; $c.NoList = $true }
    else {
        $bad = @($fileId | Where-Object { $_ -and $_ -ne $want })   # 목록이 있으면 목록이 우선 (폴더에 남은 다른 런처 파일은 아래에서 따로 알린다)
        if ($bad.Count -gt 0) {
            $c.Match = $false
            & $add 'mismatch' 'must' ('{0} 런처에 {1}용 게임 파일이 있음' -f (Get-KindNameById $want), (($bad | ForEach-Object { Get-KindNameById $_ }) -join ', ')) ('다른 런처의 게임 폴더를 덮어쓴 것으로 보입니다. {0} 런처에서 [게임 복구]를 진행한 뒤 다시 점검하세요. 종류가 맞을 때까지 파일은 비교하지 않습니다.' -f (Get-KindNameById $want)) 'Client\Binaries\Win64' $false $false
        } elseif ($own) {
            # 목록에 없는 다른 런처의 전용 파일. 고르면 백업한 뒤 삭제한다
            foreach ($mk in $CliMarks) { foreach ($f in $mk.Files) { foreach ($dir in 'Client\Binaries\Win64\', 'Client\Binaries\Win64\ThirdParty\KrPcSdk_Global\') {
                $rel = $dir + $f
                if ((Test-Path -LiteralPath (Join-Path $game $rel) -PathType Leaf) -and -not $own.ContainsKey($rel.Replace('\', '/').ToLowerInvariant())) { $c.Extra += $rel }
            } } }
            if ($c.Extra.Count -gt 0) { & $add 'extra' 'info' ('다른 런처의 전용 파일이 남아 있음: ' + (@($c.Extra | ForEach-Object { Split-Path $_ -Leaf } | Select-Object -Unique) -join ', ')) '이 런처의 파일 목록에 없는 파일입니다. 게임이 정상이면 그대로 두어도 됩니다. 수정 시 백업한 뒤 삭제합니다.' ($c.Extra -join ', ') $true $false }
        }
    }

    # 2) 앱 ID
    if ($rt.State -ne 'ok') {
        $t = '설정 파일 손상'; if ($rt.State -eq 'none') { $t = '설정 파일 없음' }
        & $add 'cfg' 'must' $t '설치된 버전을 알 수 없어 파일을 비교할 수 없습니다. 링크 클라이언트는 [링크 관리]의 [링크 점검]에서 수정하고, 그 밖에는 런처에서 [게임 복구]를 진행하세요.' $cfg $false $false
    } elseif ($want -and $oldId -ne $want -and ($conf -or -not $oldId)) {
        $d = '클라이언트 {0}, 런처 {1}. ' -f (Get-RepairKindText $oldId), (Get-RepairKindText $want)
        if ($c.Match) { $d += '수정 시 런처 값에 맞춥니다.' } else { $d += '게임 파일이 런처와 맞지 않아 앱 ID만 수정할 수 없습니다.' }
        if ($oldId) { & $add 'appid' 'rec' '클라이언트의 앱 ID가 런처 설정과 다름' $d ($cfg + '의 appId') $c.Match $false }
        else { & $add 'appid' 'rec' '클라이언트의 앱 ID 없음' $d ($cfg + '의 appId') $c.Match $false }
    }
    if (-not $c.Match) { return $c }

    # 3) 비교할 목록
    if ($busy) { & $add 'busy' 'info' '런처가 작업 중이거나 작업이 끝나지 않음' '업데이트나 [게임 복구]가 끝난 뒤 다시 점검하세요. 지금은 파일을 비교하지 않습니다.' $cfg $false $false; $c.NoList = $true; return $c }
    if ($vers.Count -eq 0) { $c.NoList = $true; if ($rt.State -eq 'ok') { & $add 'nover' 'info' '파일 확인 불가: 설치된 버전을 알 수 없음' '런처에서 [게임 복구]를 진행한 뒤 다시 점검하세요.' $cfg $false $false }; return $c }
    if ($own -and ($listId -or $srv['common'])) {
        $c.Outer = @{}; foreach ($k in $own.Keys) { if ((Get-ServerGroup $k) -eq 'other') { $c.Outer[$k] = $own[$k] } }
    } else {
        $c.NoList = $true
        $v = $vers['common']; if (-not $v) { $v = '현재' }
        $d = $CliGuide
        if ($conf -and -not $own -and $vers['common']) { $c.Need += @{ Pack = 'common'; Ver = $v }; $x = $script:cliListNote[('{0}|common|{1}' -f $conf, $v)]; if ($x) { $d = $x } }
        & $add 'nolist' 'info' ('파일 확인 불가: {0} 버전의 서버 목록 없음' -f $v) $d ('launcherDownload\common\{0}\OriginResource.json' -f $v) $false $false
    }
    $miss = @(); $note = ''
    foreach ($s in $CliShared) {
        $pk = $s.ToLowerInvariant(); if ($s -eq 'Paks') { $pk = 'common' }
        if (-not $vers.ContainsKey($pk)) { continue }
        $dir = Join-Path $game ('Client\Content\' + $s); $li = Get-LinkInfo $dir; $isOwn = $true
        if ($li.Kind -eq 'link') {
            if (-not $li.TargetExists) { & $add ('broken' + $s) 'must' ('링크 깨짐: ' + $s) '연결된 폴더를 찾을 수 없습니다. [링크 관리]에서 다시 연결하거나 [깨진 링크 정리]를 진행하세요.' ('Client\Content\' + $s) $false $false; continue }
            if ($li.Target) { $dir = Get-NormPath $li.Target }; $isOwn = $false
        }
        $src = $lists[$pk]
        if (-not $src) { foreach ($o in @($others)) { if ($o -and $o -ne $game) { $src = Read-ServerList $o $pk $vers[$pk]; if ($src) { break } } } }
        $l = @{}; if ($src) { foreach ($k in $src.Keys) { if ((Get-ServerGroup $k) -eq $s) { $l[$k] = $src[$k] } } }
        if ($l.Count -eq 0) {
            $miss += ('{0} {1}' -f $s, $vers[$pk])
            if ($conf -and -not $src) {
                if (@($c.Need | Where-Object { $_.Pack -eq $pk }).Count -eq 0) { $c.Need += @{ Pack = $pk; Ver = $vers[$pk] } }
                $x = $script:cliListNote[('{0}|{1}|{2}' -f $conf, $pk, $vers[$pk])]; if ($x) { $note = $x }
            }
            continue
        }
        $c.Shared[$s] = @{ Dir = $dir; Own = $isOwn; List = $l; Pack = $pk }
    }
    if ($miss.Count -gt 0) {
        $c.NoList = $true
        if (-not $note) { $note = '이 품질을 설치한 런처에서 [게임 시작]을 누른 뒤 다시 점검하세요. 그래도 없으면 [게임 복구]를 마치고 [게임 시작]을 누르세요.' }
        & $add 'nolist2' 'info' ('파일 확인 불가: 서버 목록 없음 ({0})' -f ($miss -join ', ')) $note 'launcherDownload' $false $false
    }
    # 비교할 수 있는 목록 (서버에서 받을지 물을 때 함께 보여 준다)
    $hv = @(); if ($c.Outer) { $hv += 'common' }; foreach ($s in $c.Shared.Keys) { $hv += $c.Shared[$s].Pack }
    foreach ($pk in @($hv | Select-Object -Unique)) { if (@($c.Need | Where-Object { $_.Pack -eq $pk }).Count -eq 0) { $c.Have += @{ Pack = $pk; Ver = $vers[$pk] } } }
    return $c
}

# 비교할 파일 목록. 링크로 같은 파일을 쓰는 곳은 한 번만 읽도록 실제 경로로 합친다. $full: 공유 폴더도 내용까지 비교
function Get-ClientJobs($rows, [bool]$full) {
    $jobs = @{}
    foreach ($row in $rows) {
        $c = $row.Check; $row.Refs = @(); if (-not $c.Match) { continue }
        if ($c.Outer) {
            foreach ($x in $c.Outer.Values) {
                $p = $row.Ds.Game + '\' + $x.Rel.Replace('/', '\'); $k = $p.ToLowerInvariant() + '|' + $x.Md5
                if (-not $jobs.ContainsKey($k)) { $jobs[$k] = @{ Path = $p; Size = $x.Size; Md5 = $x.Md5; Hash = $true; Res = 0 } }
                $row.Refs += @{ G = 'other'; Rel = $x.Rel; K = $k }
            }
        }
        foreach ($s in $c.Shared.Keys) {
            $sh = $c.Shared[$s]; $cut = ('client/content/' + $s + '/').Length
            foreach ($x in $sh.List.Values) {
                $p = $sh.Dir + '\' + $x.Rel.Substring($cut).Replace('/', '\'); $k = $p.ToLowerInvariant() + '|' + $x.Md5
                if (-not $jobs.ContainsKey($k)) { $jobs[$k] = @{ Path = $p; Size = $x.Size; Md5 = $x.Md5; Hash = $full; Res = 0 } }
                $row.Refs += @{ G = $s; Rel = $x.Rel; K = $k }
            }
        }
    }
    return $jobs
}

# 비교 실행. $tick: 진행률(0~1)을 받는 블록. 취소하면 $false
function Invoke-ClientJobs($jobs, [scriptblock]$tick) {
    Initialize-ClientVerify
    $total = [long]1; foreach ($j in $jobs.Values) { if ($j.Hash) { $total += $j.Size } }
    $base = [long]0
    $groups = @($jobs.Values | Group-Object { [IO.Path]::GetPathRoot($_.Path) })
    foreach ($g in $groups) {
        $a = @($g.Group | Sort-Object { $_.Size } -Descending)
        $v = New-Object WWCLVerify(([string[]]@($a | ForEach-Object { $_.Path })), ([long[]]@($a | ForEach-Object { $_.Size })), ([string[]]@($a | ForEach-Object { $_.Md5 })), ([bool[]]@($a | ForEach-Object { $_.Hash })))
        $script:cliRun = $v
        $n = 1; if ($g.Name -match '^([A-Za-z]):') { $n = Get-DriveThreads $Matches[1].ToUpperInvariant() }
        if ($script:cliCancel) { return $false }
        $v.Start($n)
        while (-not $v.Finished) { & $tick ([Math]::Min(1.0, ($base + $v.Done) / $total)); if ($script:cliCancel) { $v.Cancel = $true }; Start-Sleep -Milliseconds 40 }
        if ($script:cliCancel) { return $false }
        for ($i = 0; $i -lt $a.Count; $i++) { $a[$i].Res = $v.Result[$i] }
        foreach ($j in $a) { if ($j.Hash) { $base += $j.Size } }
    }
    return $true
}

# 비교 결과를 항목으로 정리
function Add-ClientResult($rows, $jobs, [bool]$full) {
    $why = @{ 2 = '없음'; 3 = '크기 다름'; 4 = '내용 다름'; 5 = '읽지 못함' }
    foreach ($row in $rows) {
        $c = $row.Check; $row.Bad = @(); $row.Sum = ''
        if (-not $c.Match) { continue }
        $cnt = [ordered]@{}
        foreach ($r in $row.Refs) {
            if (-not $cnt.Contains($r.G)) { $cnt[$r.G] = @{ N = 0; Bad = @(); Read = @() } }
            $o = $cnt[$r.G]; $o.N++; $res = $jobs[$r.K].Res
            if ($res -eq 1) { continue }
            $w = $why[[int]$res]; if (-not $w) { $w = $why[5] }
            $row.Bad += ('{0} ({1})' -f $r.Rel, $w)
            if ($w -eq $why[5]) { $o.Read += $r.Rel } else { $o.Bad += ('{0} {1}' -f $r.Rel.Split('/')[-1], $w) }
        }
        $total = 0
        foreach ($g in $cnt.Keys) {
            $o = $cnt[$g]; $total += $o.N
            $file = 'Client, Engine'; $who = '이 클라이언트의 런처에서'
            if ($g -ne 'other') { $file = 'Client\Content\' + $g; if (-not $c.Shared[$g].Own) { $who = '링크된 폴더이므로 원본 런처에서' } }
            if ($o.Bad.Count -gt 0) {
                $ls = (@($o.Bad | Select-Object -First 3) -join ', '); if ($o.Bad.Count -gt 3) { $ls += (' 외 {0}개' -f ($o.Bad.Count - 3)) }
                $nm = '게임 파일'; if ($g -ne 'other') { $nm = $g + ' 파일' }
                $c.Items += @{ Code = 'file_' + $g; Grade = 'must'; Title = ('{0} {1}개가 서버 목록과 다름' -f $nm, $o.Bad.Count); Detail = ('{0}. {1} [게임 복구]를 진행하세요. 전체 목록은 진행 로그에 있습니다.' -f $ls, $who); File = $file; Fix = $false; Sel = $false }
            }
            if ($o.Read.Count -gt 0) { $c.NoList = $true; $c.Items += @{ Code = 'read_' + $g; Grade = 'info'; Title = ('읽지 못한 파일 {0}개' -f $o.Read.Count); Detail = '다른 프로그램이 사용 중일 수 있습니다. 게임과 런처를 종료한 뒤 다시 점검하세요.'; File = $file; Fix = $false; Sel = $false } }
        }
        if ($total -gt 0) { $row.Sum = '파일 {0:N0}개 비교' -f $total }
    }
}

# 점검 목록에 있는 모든 클라이언트의 확인 준비 (파일 비교 전까지). 반환 형식은 Get-RepairScan 과 같다
function Get-ClientScan {
    $o = @{ Msg = ''; Time = (Get-Date -Format 'HH:mm'); Stamp = (Get-Date -Format 'yyyy-MM-dd HH:mm'); Src = $null; SrcVer = ''; SrcGame = ''; Rows = @(); Full = $false }
    $st = @(); foreach ($cl in $script:checks) { if (-not $cl.Kind) { $cl.Kind = [string](Get-KRKindAuto $cl.Path) }; $st += @{ Cl = $cl; Ds = (Get-State $cl.Path) } }
    if ($st.Count -eq 0) { $o.Msg = '점검할 클라이언트를 먼저 추가하세요.'; return $o }
    # 공유 폴더의 목록은 링크 관리에 등록된 클라이언트에서도 빌려 볼 수 있다
    $games = @(@($st | ForEach-Object { $_.Ds }) + @($script:clients | ForEach-Object { Get-State $_.Path }) | Where-Object { $_ -and $_.GameExists } | ForEach-Object { $_.Game } | Select-Object -Unique)
    foreach ($s in $st) {
        $row = @{ Cl = $s.Cl; Ds = $s.Ds; Check = @{ Items = @(); Match = $false }; Note = ''; Sum = ''; Bad = @(); Refs = @() }
        if (-not $s.Ds -or -not $s.Ds.GameExists) { $row.Note = '게임 폴더 없음' }
        else { $row.Check = Get-ClientBase $s.Ds.Root $s.Ds.Game ([string]$s.Cl.Kind) $games }
        $o.Rows += $row
    }
    return $o
}

# ---------------------------------------------------------------- 점검 결과 화면 (링크 점검 창과 클라이언트 점검 탭이 함께 씀)

$cRec = RGB 176 100 0
$script:rep = $null          # 링크 점검 결과: @{ Msg; Time; Src; SrcVer; SrcGame; Rows = @(@{ Cl; Ds; Check; Note }) }. 창이 열려 있는 동안만
$script:cli = $null          # 클라이언트 점검 결과 (형식은 rep 와 같고 Rows 에 Sum·Bad 추가)
$script:cliBusy = $false; $script:cliCancel = $false; $script:cliRun = $null
$script:rv = @{}             # 화면: link / client = @{ Mode; Win; Legend; Scroll; Panel; Run; Undo; Sum; Draw }
$script:repUndo = @{ link = @(); client = @() }   # 되돌리기 기록 (실행하는 동안만)

function Draw-RepairGrade($g, [int]$x, [int]$y, [string]$grade) {
    $bt = '확인'; $bc = RGB 138 138 138
    if ($grade -eq 'must') { $bt = '해결 필수'; $bc = $cDanger } elseif ($grade -eq 'rec') { $bt = '권장'; $bc = $cRec }
    [void](Draw-Badge $g $x $y $bt $bc (S 84))
}
# 머리줄의 결과 문구. 반환: @{ T; C }
function Get-RepairState($row) {
    if ($row.Note) { return @{ T = $row.Note; C = $cSub } }
    $n = @{ must = 0; rec = 0; info = 0 }; foreach ($it in @($row.Check.Items)) { $n[$it.Grade]++ }
    $p = @()
    if ($n.must) { $p += '해결 필수 {0}건' -f $n.must }
    if ($n.rec) { $p += '권장 {0}건' -f $n.rec }
    if ($n.info) { $p += '확인 {0}건' -f $n.info }
    if ($p.Count -eq 0 -and -not $row.Check.NoList) { $p += '정상' }
    if ($row.Check.NoList) { $p += '일부 확인 불가' }
    if ($row.Sum) { $p += $row.Sum }
    $col = $cOk; if ($n.must) { $col = $cDanger } elseif ($n.rec) { $col = $cRec } elseif ($n.info) { $col = $cSub }
    return @{ T = ($p -join ' · '); C = $col }
}
function Test-CheckEmpty([string]$mode) { return ($mode -eq 'client' -and @($script:checks).Count -eq 0) }
function Get-CurRep([string]$mode) { if ($mode -eq 'client') { return $script:cli }; return $script:rep }

# 배지 설명, 결과 목록, 버튼을 만든다. $win: 대기 커서를 표시할 창
function New-RepairView([string]$mode, $win, $parent, $btnParent) {
    $lg = New-Object Windows.Forms.Panel
    $lg.BackColor = $cCard; Set-DoubleBuffered $lg; $parent.Controls.Add($lg)
    $lg.Add_Paint({
        param($s, $e)
        $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'; $g.Clear($cCard)
        Draw-Round $g (Rc 0 0 $s.Width $s.Height) (RGB 250 250 250) $cBorder 1 $false (S 8)
        $y = S 9
        foreach ($k in @(@('must', '실행이나 업데이트에 문제가 될 수 있어 해결해야 합니다.'), @('rec', '정상 실행되면 그대로 두고, 런처나 게임에 문제가 있을 때 수정합니다.'), @('info', '바로 조치할 필요는 없습니다. 체크할 수 있는 항목은 원하면 수정할 수 있습니다.'))) {
            Draw-RepairGrade $g (S 12) $y $k[0]
            Draw-Txt $g $k[1] $fontBase (Rc (S 110) $y ($s.Width - (S 122)) (S 22)) $cText
            $y += S 27
        }
    })
    $sc = New-Object Windows.Forms.Panel
    $sc.BackColor = $cCard; $sc.AutoScroll = $true; $parent.Controls.Add($sc)
    $pn = New-Object Windows.Forms.Panel
    $pn.BackColor = $cCard; $pn.Name = $mode; Set-DoubleBuffered $pn; $sc.Controls.Add($pn)
    $b1 = New-Button '선택 문제 수정' $true $btnParent; $b1.Name = $mode
    $b2 = New-Button '되돌리기' $false $btnParent; $b2.Name = $mode
    $b3 = New-Button '수정 백업 삭제' $false $btnParent; $b3.Name = $mode
    $b4 = New-Button '결과 복사' $false $btnParent; $b4.Name = $mode
    $lb = New-Object Windows.Forms.Label
    $lb.AutoSize = $false; $lb.ForeColor = $cSub; $lb.BackColor = $b1.BackColor; $lb.TextAlign = 'MiddleLeft'
    $btnParent.Controls.Add($lb)
    $script:rv[$mode] = @{ Mode = $mode; Win = $win; Legend = $lg; Scroll = $sc; Panel = $pn; Run = $b1; Undo = $b2; Del = $b3; Copy = $b4; Sum = $lb; Draw = @() }
    $b1.Add_Click({ param($s, $e) Invoke-Repair $s.Name })
    $b2.Add_Click({ param($s, $e) Invoke-RepairUndo $s.Name })
    $b3.Add_Click({ param($s, $e) Invoke-RepairClean $s.Name })
    $b4.Add_Click({ param($s, $e) Copy-CheckReport $s.Name })
    $pn.Add_Paint({ param($s, $e) Show-RepairList $s $e.Graphics })
    $pn.Add_MouseClick({
        param($s, $e)
        if (Test-CheckEmpty $s.Name) { Select-CheckFolder; return }
        foreach ($d in $script:rv[$s.Name].Draw) {
            if (-not $d.R.Contains($e.Location)) { continue }
            if ($d.T -eq 'item') { if ($d.It.Fix) { $d.It.Sel = -not $d.It.Sel; Update-RepairView $s.Name } }
            elseif ($d.X -and $d.X.Contains($e.Location)) { Remove-CheckClient $d.Cl }
            return
        }
    })
    $pn.Add_MouseMove({
        param($s, $e)
        $c = [Windows.Forms.Cursors]::Default; if (Test-CheckEmpty $s.Name) { $c = [Windows.Forms.Cursors]::Hand }
        foreach ($d in $script:rv[$s.Name].Draw) { if (($d.T -eq 'item' -and $d.It.Fix -and $d.R.Contains($e.Location)) -or ($d.X -and $d.X.Contains($e.Location))) { $c = [Windows.Forms.Cursors]::Hand } }
        if ($s.Cursor -ne $c) { $s.Cursor = $c }
    })
}

# 점검 결과의 위치를 계산하고 버튼·요약을 갱신
function Update-RepairView([string]$mode) {
    $v = $script:rv[$mode]; if (-not $v) { return }
    $w = [Math]::Max((S 300), $v.Scroll.ClientSize.Width)
    if ($v.Scroll.Width -gt 0) { $w = [Math]::Max((S 300), $v.Scroll.Width - [Windows.Forms.SystemInformation]::VerticalScrollBarWidth - 1) }
    if (Test-CheckEmpty $mode) { $w = [Math]::Max((S 300), $v.Scroll.Width - 1) }
    $dr = @(); $y = 0; $tx = S 140; $tw = $w - $tx - (S 12)
    $n = @{ must = 0; rec = 0; info = 0 }; $sel = 0
    $cur = Get-CurRep $mode; $rows = @()
    if ($cur) {
        if (-not $cur.Msg) {
            $rows = @($cur.Rows)
            if ($mode -eq 'link') {
                $t = '비교 기준 (점검 대상 아님)'; if ($cur.SrcVer) { $t = '버전 ' + $cur.SrcVer + ' · ' + $t }
                $dr += @{ T = 'head'; R = (Rc 0 $y $w (S 36)); Cl = $cur.Src; St = @{ T = $t; C = $cAccent }; X = $null }; $y += S 46
            }
        }
    } elseif ($mode -eq 'client') { foreach ($cl in $script:checks) { $rows += @{ Cl = $cl; Check = @{ Items = @() }; Note = '점검 전' } } }
    foreach ($row in $rows) {
        $x = $null; if ($mode -eq 'client') { $x = Rc ($w - (S 34)) ($y + (S 4)) (S 28) (S 28) }
        $dr += @{ T = 'head'; R = (Rc 0 $y $w (S 36)); Cl = $row.Cl; St = (Get-RepairState $row); X = $x }; $y += S 42
        foreach ($it in @($row.Check.Items)) {
            $n[$it.Grade]++; if ($it.Sel) { $sel++ }
            $th = [Windows.Forms.TextRenderer]::MeasureText($it.Detail, $fontBase, (New-Object Drawing.Size($tw, 0)), [Windows.Forms.TextFormatFlags]'WordBreak').Height
            $h = (S 32) + $th + (S 22) + (S 8)
            $dr += @{ T = 'item'; R = (Rc 0 $y $w $h); It = $it; Dh = $th; X = $null }; $y += $h
        }
        $y += S 6
    }
    $v.Draw = $dr
    $v.Panel.SetBounds($v.Scroll.AutoScrollPosition.X, $v.Scroll.AutoScrollPosition.Y, $w, [Math]::Max($y, $v.Scroll.Height - 2))
    $v.Panel.Invalidate()
    $v.Run.Enabled = ($sel -gt 0)
    $v.Undo.Enabled = (@($script:repUndo[$mode]).Count -gt 0)
    $v.Copy.Enabled = [bool]$cur
    $v.Sum.ForeColor = $cSub; $v.Sum.Text = ''
    if ($cur -and -not $cur.Msg) {
        $v.Sum.Text = ('{0} {1}  ·  해결 필수 {2}건  ·  권장 {3}건  ·  확인 {4}건  ·  선택 {5}건' -f $cur.Time, $(if ($cur.Full) { '정밀 점검' } else { '점검' }), $n.must, $n.rec, $n.info, $sel)
        if ($n.must -gt 0) { $v.Sum.ForeColor = $cDanger }
    }
    if ($mode -eq 'client') { $lblChkCnt.Text = '점검 목록 {0}개' -f @($script:checks).Count }
}

function Show-RepairList($s, $g) {
    $g.SmoothingMode = 'AntiAlias'; $g.Clear($cCard)
    $v = $script:rv[$s.Name]; $cur = Get-CurRep $s.Name; $msg = ''
    if ($cur -and $cur.Msg) { $msg = $cur.Msg }
    elseif (Test-CheckEmpty $s.Name) {
        Draw-Round $g (Rc 2 2 ($s.Width - 5) ($s.Height - 5)) $cCard $cDash 2 $true (S 12)
        $y = [int](($s.Height - (S 132)) / 2)
        foreach ($t in '현재 목록에 등록된 클라이언트가 없습니다.', '[자동 탐색] [폴더 찾기] [링크 관리 목록 불러오기]', '를 누르거나 직접 폴더를 여기에 드롭하세요.') {
            Draw-Txt $g $t $fontBig (Rc (S 12) $y ($s.Width - (S 24)) (S 40)) $cText 'HorizontalCenter,VerticalCenter,SingleLine'
            $y += S 46
        }
        return
    }
    if ($msg) { Draw-Txt $g $msg $fontBase (Rc 0 0 $s.Width ([Math]::Min($s.Height, $v.Scroll.Height))) $cSub 'HorizontalCenter,VerticalCenter,WordBreak'; return }
    foreach ($d in $v.Draw) {
        $r = $d.R
        if ($d.T -eq 'head') {
            $bg = RGB 243 246 250; $pt = '링크'; $pc = $cOk; $right = $r.Width - (S 12)
            $bd = $d.Cl.Role
            if ($s.Name -eq 'client') { $bd = $d.Cl.Badge; $right = $r.Width - (S 42) }
            if ($bd -eq 'none') { $pt = '일반'; $pc = RGB 110 122 138 }
            elseif ($bd -eq 'src') { $bg = RGB 232 241 252; $pt = '원본'; $pc = $cAccent }
            Draw-Round $g $r $bg $null 1 $false (S 6)
            $px = (S 10) + (Draw-Badge $g (S 10) ($r.Y + (S 7)) $pt $pc (S 48)) + (S 10)
            $nm = $d.Cl.Name; $nw = [Windows.Forms.TextRenderer]::MeasureText($nm, $fontBold).Width
            # 이름을 줄 가운데에 두고, 크기가 다른 나머지 글자는 이름의 밑선에 맞춘다
            $fm = Get-FontMetric $fontBold; $ny = $r.Y + [int][Math]::Round(($r.Height - $fm.Top - $fm.Bottom) / 2); $by = $ny + $fm.Base
            Draw-Txt $g $nm $fontBold (Rc $px $ny ($nw + (S 4)) $r.Height) $cText 'Left,Top,SingleLine,EndEllipsis'
            $px += $nw + (S 12); $sw = [Windows.Forms.TextRenderer]::MeasureText($d.St.T, $fontBase).Width + (S 4)
            Draw-Txt $g $d.St.T $fontBase (Rc $px ($by - (Get-FontMetric $fontBase).Base) $sw $r.Height) $d.St.C 'Left,Top,SingleLine,EndEllipsis'
            $px += $sw + (S 12)
            Draw-Txt $g $d.Cl.Path $fontSmall (Rc $px ($by - (Get-FontMetric $fontSmall).Base) ([Math]::Max(1, $right - $px)) $r.Height) $cSub 'Right,Top,SingleLine,PathEllipsis'
            if ($d.X) { Draw-Txt $g '✕' $fontBase $d.X (RGB 130 130 130) 'HorizontalCenter,VerticalCenter,SingleLine,NoPadding' }
        } else {
            $it = $d.It
            if ($it.Fix) { Draw-Check $g (Rc (S 12) ($r.Y + (S 8)) (S 18) (S 18)) $it.Sel }
            Draw-RepairGrade $g (S 42) ($r.Y + (S 6)) $it.Grade
            Draw-Txt $g $it.Title $fontBold (Rc (S 140) ($r.Y + (S 4)) ($r.Width - (S 152)) (S 26)) $cText
            $loc = $it.File; if ($loc -notlike '원본의*' -and $loc -notlike '런처의*') { $loc = 'Wuthering Waves Game\' + $loc }
            Draw-Txt $g ('위치: ' + $loc) $fontSmall (Rc (S 140) ($r.Y + (S 32) + $d.Dh) ($r.Width - (S 152)) (S 22)) (RGB 130 130 130)
            Draw-Txt $g $it.Detail $fontBase (Rc (S 140) ($r.Y + (S 32)) ($r.Width - (S 152)) $d.Dh) $cSub 'WordBreak'
        }
    }
}
$RepNotes = @('점검 결과에서 원하는 항목을 체크 후 [선택 문제 수정]을 누르세요.', '수정 후 런처에서 [게임 복구] 및 클라이언트가 정상적으로 실행되는 것을 확인하세요.')

# ---------------------------------------------------------------- 클라이언트 점검 탭 (점검 목록은 링크 관리와 따로 저장)

$cardRep = New-Card
$lblRepTitle = New-Text '클라이언트 점검' $fontBold $cText $cardRep
$lblRepSub = New-Text '게임 런처의 무결성 검사와는 별도로, 런처에서 인지하지 못하는 설정 영역을 점검합니다.' $fontBase $cSub $cardRep
$btnCliScan = New-Button '점검 시작' $true $cardRep
# 켜면 용량이 큰 공유 폴더도 내용까지 비교한다 (끄면 크기만)
$tglRepFull = New-Toggle '공유 폴더 정밀 점검 (몇 분 걸림)' $false $null $cardRep
$lblChkCnt = New-Text '' $fontBold $cText $cardRep
$divChk = New-Object Windows.Forms.Panel; $divChk.BackColor = RGB 200 200 200; $cardRep.Controls.Add($divChk)
$btnChkImp = New-Button '링크 관리 목록 불러오기' $false $cardRep
$btnChkFind = New-Button '자동 탐색' $true $cardRep
$btnChkAdd = New-Button '폴더 찾기' $false $cardRep
New-RepairView 'client' $form $cardRep $form
$boxRep = New-NoteBox $cardRep $RepNotes 'ⓘ' $cAccent $null $null
$btnRepRun = $script:rv.client.Run; $btnRepUndo = $script:rv.client.Undo; $lblRepSum = $script:rv.client.Sum
$btnRepDel = $script:rv.client.Del; $btnRepCopy = $script:rv.client.Copy
$repairCtls = @($cardRep, $btnRepRun, $btnRepUndo, $btnRepDel, $btnRepCopy, $lblRepSum)
foreach ($ctl in $repairCtls) { $ctl.Visible = $false }

# 점검 목록의 배지: 링크를 쓰면 link, 링크 관리의 원본이거나 다른 클라이언트가 연결해 쓰는 곳이면 src, 그 밖에는 none
function Update-CheckBadges {
    $targets = @(); $srcs = @(); $own = @{}
    foreach ($cl in @(@($script:checks) + @($script:clients))) {
        $n = Get-NormPath $cl.Path
        if ($cl.Role -eq 'src') { $srcs += $n }
        if (-not $n -or $own.ContainsKey($n)) { continue }
        $own[$n] = $false; $st = Get-State $cl.Path
        if (-not $st -or -not $st.GameExists) { continue }
        foreach ($it in $Items) {
            $li = Get-LinkInfo (Join-Path $st.Game $it.Sub)
            if ($li.Kind -eq 'link') { $own[$n] = $true; if ($li.Target) { $targets += [string](Get-NormPath $li.Target) } }
        }
    }
    foreach ($cl in $script:checks) {
        $n = Get-NormPath $cl.Path; $cl.Badge = 'none'
        if ($own[$n]) { $cl.Badge = 'link' }
        elseif ($srcs -contains $n -or @($targets | Where-Object { $_.StartsWith($n.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase) }).Count -gt 0) { $cl.Badge = 'src' }
    }
}

# 점검 목록에 추가. $list: @( @{ Path; Name; Kind } ), Name·Kind 는 비워도 됨. 반환: @{ Add; Dup; Bad }
function Add-CheckClients($list) {
    $o = @{ Add = @(); Dup = @(); Bad = @() }
    foreach ($i in @($list)) {
        $st = Get-State ([string]$i.Path)
        if (-not $st -or -not ($st.Launcher -or $st.Exe)) { $o.Bad += [string]$i.Path; continue }
        $dup = @($script:checks | Where-Object { (Get-NormPath $_.Path) -ieq (Get-NormPath $st.Root) })
        if ($dup.Count -gt 0) { if (-not $dup[0].Kind) { $dup[0].Kind = [string]$i.Kind }; $o.Dup += $st.Root; continue }
        $kind = Get-KRKindConf $st.Root; if (-not $kind) { $kind = [string]$i.Kind }; if (-not $kind) { $kind = [string](Get-KRKindAuto $st.Root) }
        $base = [string]$i.Name; if (-not $base) { $base = $kind }; if (-not $base) { $base = Split-Path $st.Root -Leaf }
        $nm = $base; $k = 2; while (@($script:checks | Where-Object { $_.Name -ieq $nm }).Count -gt 0) { $nm = '{0} ({1})' -f $base, $k; $k++ }
        $script:checks = @($script:checks) + @{ Name = $nm; Path = $st.Root; Kind = $kind; Role = 'check'; Badge = 'none' }
        $o.Add += $nm
        Log ('[점검 목록 추가] {0}  {1}' -f $nm, $st.Root)
    }
    if ($o.Add.Count -gt 0 -or $o.Dup.Count -gt 0) { [void](Save-AppSettings) }
    Sync-ClientResult
    Update-CheckBadges
    Update-RepairView 'client'
    return $o
}
function Remove-CheckClient($cl) {
    if ($script:busy) { return }
    $script:checks = @($script:checks | Where-Object { (Get-NormPath $_.Path) -ine (Get-NormPath $cl.Path) })
    [void](Save-AppSettings)
    Log ('[점검 목록 제거] {0}  {1}' -f $cl.Name, $cl.Path)
    Sync-ClientResult
    Update-CheckBadges
    Update-RepairView 'client'
}
# 폴더 찾기·끌어다 놓기: 넣지 못한 것만 알린다
function Add-CheckPaths($paths) {
    if ($script:busy) { return }
    $o = Add-CheckClients @(@($paths) | ForEach-Object { @{ Path = [string]$_; Name = ''; Kind = '' } })
    $t = @()
    if ($o.Bad.Count -gt 0) { $t += "명조 클라이언트(launcher.exe 또는 Wuthering Waves.exe)를 찾을 수 없습니다:`r`n" + ($o.Bad -join "`r`n") }
    if ($o.Dup.Count -gt 0) { $t += "이미 점검 목록에 있습니다:`r`n" + ($o.Dup -join "`r`n") }
    if ($t.Count -gt 0) { Show-Warn ($t -join "`r`n`r`n") '알림' }
}
function Select-CheckFolder {
    if ($script:busy) { return }
    try { $p = [WWCLFolderPicker]::Pick($form.Handle, '점검할 클라이언트 폴더 선택 (명조 설치 폴더 또는 Wuthering Waves Game)', '') }
    catch { Show-Warn ("폴더 선택 창을 열지 못했습니다.`r`n폴더를 목록에 끌어다 놓아 주세요.`r`n`r`n" + $_.Exception.Message); return }
    if ($p) { Add-CheckPaths @($p) }
}
function Import-ManageClients {
    if ($script:busy) { return }
    if (@($script:clients).Count -eq 0) { Show-Warn '링크 관리에 등록된 클라이언트가 없습니다.' '알림'; return }
    $o = Add-CheckClients @($script:clients | ForEach-Object { @{ Path = $_.Path; Name = $_.Name; Kind = [string]$_.Kind } })
    if ($o.Bad.Count -gt 0) { Show-Warn ("다음 폴더는 클라이언트를 찾을 수 없어 불러오지 않았습니다:`r`n" + ($o.Bad -join "`r`n")) '알림' }
    elseif ($o.Add.Count -eq 0) { Show-Warn '링크 관리의 클라이언트가 이미 모두 점검 목록에 있습니다.' '알림' }
}

# 클라이언트 점검 실행. 점검 중에 다시 누르면 취소
function Invoke-ClientScan {
    if ($script:cliBusy) { $script:cliCancel = $true; return }
    if ($script:busy) { return }
    if (@($script:checks).Count -eq 0) { Show-Warn '점검할 클라이언트를 먼저 추가하세요.' '알림'; return }
    $full = [bool]$tglRepFull.Tag.On
    $lock = @($btnChkImp, $btnChkFind, $btnChkAdd, $tglRepFull, $btnRepDel, $script:rv.client.Panel)
    $script:cliBusy = $true; $script:cliCancel = $false; $res = $null; $err = ''
    Set-Busy $true
    foreach ($c in $lock) { $c.Enabled = $false }
    $btnRepRun.Enabled = $false; $btnRepUndo.Enabled = $false; $btnRepCopy.Enabled = $false
    $btnCliScan.Text = '취소'; $lblRepSum.ForeColor = $cSub; $lblRepSum.Text = '점검 준비 중...'
    [Windows.Forms.Application]::DoEvents()
    $sw = [Diagnostics.Stopwatch]::StartNew()
    try {
        $script:cliLists = @{}; $script:cliListNote = @{}
        $now = Get-ClientScan
        $need = @($now.Rows | Where-Object { $_.Check.Need })
        if (-not $now.Msg -and $need.Count -gt 0) {
            $yes = Confirm-ServerLists $now.Rows
            $sw.Restart()
            if ($yes) {
                $lblRepSum.Text = '서버 파일 목록 받는 중...'
                Receive-ServerLists $need { [Windows.Forms.Application]::DoEvents() }
                if (-not $script:cliCancel) { $lblRepSum.Text = '점검 준비 중...'; $now = Get-ClientScan }
            }
        }
        if (-not $now.Msg) {
            $now.Full = $full
            $jobs = Get-ClientJobs $now.Rows $full
            $ok = -not $script:cliCancel
            if ($ok -and $jobs.Count -gt 0) {
                $ok = Invoke-ClientJobs $jobs {
                    param($p)
                    $t = '게임 파일 비교 중... {0}%' -f [int][Math]::Floor($p * 100)
                    if ($lblRepSum.Text -ne $t) { $lblRepSum.Text = $t }
                    [Windows.Forms.Application]::DoEvents()
                }
            }
            if ($ok) { Add-ClientResult $now.Rows $jobs $full; $res = $now }
        } else { $res = $now }
    } catch { $err = $_.Exception.Message }
    finally {
        $script:cliRun = $null; $script:cliBusy = $false
        if (-not $form.IsDisposed) {
            Set-Busy $false
            $btnCliScan.Text = '점검 시작'
            foreach ($c in $lock) { $c.Enabled = $true }
        }
    }
    if ($form.IsDisposed) { return }
    if ($err) { $res = @{ Msg = '점검하지 못했습니다: ' + $err; Rows = @() } }
    if (-not $res) { Log ''; Log '[클라이언트 점검] 취소했습니다.'; Update-RepairView 'client'; return }
    $res.Sec = $sw.Elapsed.TotalSeconds
    $script:cli = $res; if (-not $err) { Update-CheckBadges }
    $script:rv.client.Scroll.AutoScrollPosition = New-Object Drawing.Point(0, 0)
    Update-RepairView 'client'
    Start-LogFile 'check'
    Write-CheckLog 'client' $res
}
# 점검 결과를 현재 점검 목록에 맞춘다: 뺀 곳은 지우고, 새로 넣은 곳은 점검 전으로 표시
function Sync-ClientResult {
    if (-not $script:cli) { return }
    if ($script:cli.Msg) { $script:cli = $null; return }
    $rows = @(); $left = 0
    foreach ($cl in $script:checks) {
        $hit = $null
        foreach ($row in @($script:cli.Rows)) { if ((Get-NormPath $row.Cl.Path) -ieq (Get-NormPath $cl.Path)) { $hit = $row } }
        if ($hit) { $hit.Cl = $cl; $rows += $hit; $left++ }
        else { $rows += @{ Cl = $cl; Ds = $null; Check = @{ Items = @(); Match = $false }; Note = '점검 전'; Sum = ''; Bad = @(); Refs = @() } }
    }
    if ($left -eq 0) { $script:cli = $null } else { $script:cli.Rows = $rows }
}
# 설정을 고치거나 되돌린 뒤 결과 갱신. 파일 비교 결과는 그대로 두고 여기서 고칠 수 있는 항목만 다시 확인한다
function Update-RepairResult {
    if ($script:cli -and -not $script:cli.Msg) {
        $now = Get-ClientScan
        foreach ($row in @($script:cli.Rows)) {
            if ($row.Note) { continue }
            foreach ($n in @($now.Rows)) {
                if ($n.Cl.Path -ne $row.Cl.Path) { continue }
                $row.Check.Items = @(@($n.Check.Items | Where-Object { $_.Code -in 'appid', 'extra' }) + @($row.Check.Items | Where-Object { $_.Code -notin 'appid', 'extra' }))
            }
        }
        Update-RepairView 'client'
    }
    if ($script:rv.link) { Invoke-RepairScan $false }
}

# ---------------------------------------------------------------- 점검 결과 기록과 복사, 수정 백업 삭제 (두 점검이 함께 씀)

# 경로에 든 Windows 사용자 이름을 가린다 (결과를 다른 사람에게 보낼 수 있으므로)
function Hide-UserName([string]$t) {
    $t = [regex]::Replace($t, '(?i)(\\Users\\)[^\\/:*?"<>|\r\n]+', '${1}<사용자>')
    if ($env:USERNAME) { $t = [regex]::Replace($t, '(?i)(?<=\\)' + [regex]::Escape($env:USERNAME) + '(?=\\|\s|$)', '<사용자>') }
    return $t
}
# 도구와 Windows 환경 한 줄. 읽지 못한 값은 ? 로 둔다
function Get-EnvLine {
    $os = '?'; $uac = '?'
    try {
        $k = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop
        $nm = 'Windows 10'; if ([int]$k.CurrentBuildNumber -ge 22000) { $nm = 'Windows 11' }   # ProductName 은 11 에서도 10 으로 나온다
        $os = '{0} {1} (빌드 {2}.{3})' -f $nm, $k.DisplayVersion, $k.CurrentBuildNumber, $k.UBR
    } catch { }
    try {
        $p = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -ErrorAction Stop
        if ($p.EnableLUA -eq 0) { $uac = '꺼짐' } elseif ($p.ConsentPromptBehaviorAdmin -eq 0) { $uac = '켜짐(알리지 않음)' } else { $uac = '켜짐' }
    } catch { }
    return ('도구 v{0} · {1} · PowerShell {2} · UAC {3}' -f $ToolVersion, $os, $PSVersionTable.PSVersion, $uac)
}
# 점검 결과를 글로 만든다. 로그와 [결과 복사]가 같은 내용을 쓴다
function Get-CheckReport([string]$mode, $cur) {
    $gr = @{ must = '해결 필수'; rec = '권장'; info = '확인' }
    $t = '링크 점검'; if ($mode -eq 'client') { $t = '클라이언트 점검' }
    $o = @(('[{0}] {1}' -f $t, $cur.Stamp).TrimEnd(), ('  ' + (Get-EnvLine)))
    if ($cur.Msg) { $o += '  ' + $cur.Msg }
    else {
        if ($mode -eq 'client') {
            $m = '공유 폴더(Paks, UHD, HD, SD)는 크기만, 나머지는 내용까지 비교'; if ($cur.Full) { $m = '공유 폴더(Paks, UHD, HD, SD)를 포함해 모두 내용까지 비교' }
            $o += '  {0} ({1:N0}초)' -f $m, $cur.Sec
        } else { $o += '  원본(비교 기준): {0} {1} · {2}' -f $cur.Src.Name, $cur.SrcVer, $cur.Src.Path }
        foreach ($row in @($cur.Rows)) {
            $kd = [string]$row.Cl.Kind; if (-not $kd) { $kd = '종류 미지정' }
            $bd = '링크'; if ($mode -eq 'client') { $bd = switch ($row.Cl.Badge) { 'src' { '원본' } 'link' { '링크' } default { '일반' } } }
            $o += '  [{0}] {1} · {2} · {3}' -f $row.Cl.Name, $kd, $bd, $row.Cl.Path
            $o += '      ' + (Get-RepairState $row).T
            foreach ($it in @($row.Check.Items)) { $o += '      - ({0}) {1}: {2}' -f $gr[$it.Grade], $it.Title, $it.Detail; $o += '          위치: ' + $it.File }
            $bad = @($row.Bad | Where-Object { $_ })
            foreach ($b in @($bad | Select-Object -First 200)) { $o += '          ' + $b }
            if ($bad.Count -gt 200) { $o += '          외 {0}개' -f ($bad.Count - 200) }
        }
    }
    return (Hide-UserName ($o -join "`r`n"))
}
function Write-CheckLog([string]$mode, $cur) { Log ''; Log (Get-CheckReport $mode $cur) }
function Copy-CheckReport([string]$mode) {
    $cur = Get-CurRep $mode; if (-not $cur -or $script:busy) { return }
    try { [Windows.Forms.Clipboard]::SetDataObject((Get-CheckReport $mode $cur), $true, 10, 100) }
    catch { Show-Warn ("클립보드에 복사하지 못했습니다. 잠시 후 다시 시도하거나 [최근 로그 열기]를 이용하세요.`r`n`r`n" + $_.Exception.Message) '알림'; return }
    [void][WWCLMsg]::Show("점검 결과를 클립보드에 복사했습니다.`r`n경로에 든 Windows 사용자 이름은 <사용자>로 바꿨습니다.", '결과 복사', 'OK', 'Information')
}

# 게임 폴더 바로 아래의 backup_repair_<link 또는 client>_<시각> 중 이 점검에서 만든 것. 점검 표시가 없는 이름(정식 배포 전 형식)은 두 점검 모두에서 보여 준다.
# 이름이 정확히 맞고, 링크가 아니며, 도구가 만든 settings 폴더만 든 것만 고른다
function Get-RepairBackups([string]$game, [string]$mode) {
    if (-not (Test-Path -LiteralPath $game -PathType Container)) { return @() }
    $out = @()
    foreach ($d in @(Get-ChildItem -LiteralPath $game -Directory -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -match ('^backup_repair_(' + $mode + '_)?\d{8}_\d{6}$') })) {
        if ((Get-LinkInfo $d.FullName).Kind -ne 'dir') { continue }
        $in = @(Get-ChildItem -LiteralPath $d.FullName -Force -ErrorAction SilentlyContinue)
        if ($in.Count -ne 1 -or $in[0].Name -ne 'settings' -or (Get-LinkInfo $in[0].FullName).Kind -ne 'dir') { continue }
        $out += $d.FullName
    }
    return $out
}
function Invoke-RepairClean([string]$mode) {
    if ($script:busy) { return }
    $list = $script:clients; $t = '링크 점검'; if ($mode -eq 'client') { $list = $script:checks; $t = '클라이언트 점검' }
    $cands = @(); $seen = @{}
    foreach ($cl in @($list)) {
        $st = Get-State $cl.Path
        if (-not $st -or -not $st.GameExists) { continue }
        foreach ($p in @(Get-RepairBackups $st.Game $mode)) {
            if ($seen[$p.ToLower()]) { continue }; $seen[$p.ToLower()] = $true
            $n = @(Get-ChildItem -LiteralPath $p -Recurse -File -Force -ErrorAction SilentlyContinue)
            $cands += @{ Name = $cl.Name; Path = $p; Game = $st.Game; Files = $n.Count; Bytes = [double]($n | Measure-Object Length -Sum).Sum }
        }
    }
    if ($cands.Count -eq 0) { Show-Warn ($t + '에서 만든 수정 백업이 없습니다.') '알림'; return }
    $sum = 0; foreach ($c in $cands) { $sum += $c.Bytes }
    $txt = @($cands | Select-Object -First 15 | ForEach-Object { '- [{0}] {1}  (파일 {2}개, {3})' -f $_.Name, $_.Path, $_.Files, (Format-Size $_.Bytes) })
    if ($cands.Count -gt 15) { $txt += '- 외 {0}개' -f ($cands.Count - 15) }
    $msg = $t + "에서 문제를 수정하기 전의 파일을 백업한 폴더를 영구 삭제합니다 (휴지통으로 가지 않음).`r`n런처의 [게임 복구]와 게임 실행이 정상인 것을 확인한 뒤에만 진행하세요. 삭제하면 해당 수정은 [되돌리기]할 수 없습니다.`r`n`r`n" + ($txt -join "`r`n") + ("`r`n`r`n모두 {0}개, {1}`r`n`r`n계속할까요?" -f $cands.Count, (Format-Size $sum))
    if ([WWCLMsg]::Show($msg, ($t + ' · 수정 백업 삭제 확인'), 'YesNo', 'Warning', 'Button2') -ne 'Yes') { return }
    $win = $script:rv[$mode].Win; $fail = 0
    Set-Busy $true; $win.UseWaitCursor = $true
    try {
        Start-LogFile 'repair_clean'
        Log ''; Log ('[수정 백업 삭제] {0} 시작' -f $t)
        foreach ($c in $cands) {
            if (@(Get-RepairBackups $c.Game $mode) -notcontains $c.Path) { $fail++; Log ('  [건너뜀] 확인하는 동안 바뀜: ' + $c.Path); continue }
            if (Remove-DirAsync $c.Path) { Log ('  [삭제] ' + $c.Path) } else { $fail++; Log ('  [실패] ' + $c.Path) }
        }
        Log '[수정 백업 삭제] 끝'
    } catch { $fail++; Log ('오류: ' + $_.Exception.Message) }
    finally {
        # 백업이 없어진 수정은 되돌릴 수 없으므로 기록에서 뺀다
        foreach ($k in 'link', 'client') { $script:repUndo[$k] = @(@($script:repUndo[$k]) | Where-Object { $_ -and @($_.Recs | Where-Object { $_.Bak -and -not (Test-Path -LiteralPath $_.Bak) }).Count -eq 0 }) }
        Set-Busy $false; $win.UseWaitCursor = $false
        foreach ($k in 'link', 'client') { Update-RepairView $k }
    }
    if ($fail -gt 0) { Show-Warn ('폴더 {0}개는 삭제하지 못했습니다. 로그를 확인하세요.' -f $fail) '알림' }
}

# ---------------------------------------------------------------- 링크 점검 창 ([링크 관리] 상단에서 엶)

function Show-LinkCheckDialog {
    if ($script:busy) { return }
    $dg = New-DialogForm '링크 점검' 880 672
    $pg = New-Object Windows.Forms.Panel
    $pg.BackColor = $cCard; $pg.SetBounds(0, 0, (S 880), (S 672)); $dg.Controls.Add($pg)
    $t = New-Text '링크 상태와 링크 클라이언트의 설정이 원본과 맞는지 확인합니다. [링크 관리]에 등록된 클라이언트를 점검합니다.' $fontBase $cSub $pg
    $t.SetBounds((S 16), (S 18), (S 700), (S 24))
    $b = New-Button '다시 점검' $false $pg; $b.SetBounds((S 754), (S 12), (S 110), (S 34))
    New-RepairView 'link' $dg $pg $pg
    $v = $script:rv.link
    $v.Legend.SetBounds((S 16), (S 56), (S 848), (S 94))
    $v.Scroll.SetBounds((S 16), (S 160), (S 848), (S 330))
    $nb = New-NoteBox $pg $RepNotes 'ⓘ' $cAccent $null $null
    $nb.SetBounds((S 16), (S 500), (S 848), (S 68))
    $v.Sum.SetBounds((S 16), (S 576), (S 848), (S 26))
    $v.Run.SetBounds((S 16), (S 612), (S 150), (S 40))
    $v.Undo.SetBounds((S 176), (S 612), (S 100), (S 40))
    $v.Del.SetBounds((S 286), (S 612), (S 130), (S 40))
    $v.Copy.SetBounds((S 426), (S 612), (S 100), (S 40))
    $c = New-Button '닫기' $false $pg; $c.SetBounds((S 774), (S 612), (S 90), (S 40))
    $dg.CancelButton = $c
    $b.Add_Click({ Invoke-RepairScan })
    $dg.Add_Shown({ Invoke-RepairScan })
    try { [void]$dg.ShowDialog($form) }
    finally { $script:rv.Remove('link'); $script:rep = $null; $dg.Dispose() }
    Refresh-Manage $true
}

# 등록된 링크 클라이언트 전체 점검. 반환: @{ Msg; SrcGame; Rows }
function Get-RepairScan {
    $o = @{ Msg = ''; Time = (Get-Date -Format 'HH:mm'); Stamp = (Get-Date -Format 'yyyy-MM-dd HH:mm'); Src = $null; SrcVer = ''; SrcGame = ''; Rows = @() }
    $src = $null; foreach ($cl in $script:clients) { if ($cl.Role -eq 'src') { $src = $cl } }
    if (-not $src) { $o.Msg = '원본 클라이언트가 등록되어 있지 않습니다. [링크 관리]에서 먼저 등록하세요.'; return $o }
    $ss = Get-State $src.Path
    if (-not $ss -or -not $ss.Exe) { $o.Msg = "원본에 클라이언트가 없습니다.`r`n" + $src.Path; return $o }
    $sv = Get-SyncSource $ss.Game; $srcVer = Get-ClientVersion $ss.Game
    if ($sv.Bundles.Count -eq 0 -or -not $srcVer) { $o.Msg = "원본의 설정 파일을 읽을 수 없어 비교할 수 없습니다.`r`n원본 런처에서 [게임 복구]를 먼저 진행하세요."; return $o }
    $o.SrcGame = $ss.Game; $o.Src = $src; $o.SrcVer = $srcVer.Content
    foreach ($cl in $script:clients) {
        if ($cl.Role -eq 'src') { continue }
        $ds = Get-State $cl.Path
        $row = @{ Cl = $cl; Ds = $ds; Check = @{ Items = @() }; Note = '' }
        if (-not $ds -or -not $ds.GameExists) { $row.Note = '게임 폴더 없음' }
        else {
            $row.Check = Get-RepairCheck $ss.Game $ds.Root $ds.Game ([string]$cl.Kind) $sv $srcVer
            if (-not $row.Check.Linked) { $row.Note = '링크 없음 · 제외' }
        }
        $o.Rows += $row
    }
    if ($o.Rows.Count -eq 0) { $o.Msg = '등록된 링크 클라이언트가 없습니다. [링크 관리]에서 먼저 등록하세요.' }
    return $o
}

function Invoke-RepairScan([bool]$log = $true) {
    $win = $form; if ($script:rv.link) { $win = $script:rv.link.Win }
    $win.UseWaitCursor = $true
    try {
        $script:rep = Get-RepairScan
    }
    catch { $script:rep = @{ Msg = '점검하지 못했습니다: ' + $_.Exception.Message; Rows = @() } }
    finally { $win.UseWaitCursor = $false }
    if ($script:rv.link) { $script:rv.link.Scroll.AutoScrollPosition = New-Object Drawing.Point(0, 0) }
    Update-RepairView 'link'
    if (-not $log) { return }
    Start-LogFile 'linkcheck'
    Write-CheckLog 'link' $script:rep
}

function Invoke-Repair([string]$mode) {
    $cur = Get-CurRep $mode; $win = $script:rv[$mode].Win
    if (-not $cur -or $script:busy) { return }
    # 화면에 표시한 뒤 상태가 바뀌었을 수 있어 다시 점검하고, 고른 항목 중 아직 남아 있는 것만 진행한다
    $want = @{}
    foreach ($row in @($cur.Rows)) { foreach ($it in @($row.Check.Items)) { if ($it.Sel) { $want[$row.Cl.Path + '|' + $it.Code] = $it.Detail } } }
    if ($want.Count -eq 0) { return }
    if ($mode -eq 'client') { $now = Get-ClientScan } else { $now = Get-RepairScan }
    if ($now.Msg) { Show-Warn $now.Msg; Update-RepairResult; return }
    $jobs = @(); $lines = @(); $dirs = @(); if ($now.SrcGame) { $dirs += $now.SrcGame }; $hit = 0
    try {
        foreach ($row in $now.Rows) {
            $its = @(@($row.Check.Items) | Where-Object { $_.Fix -and $want[$row.Cl.Path + '|' + $_.Code] -ceq $_.Detail })
            if ($its.Count -eq 0) { continue }
            $hit += $its.Count
            $codes = @($its | ForEach-Object { $_.Code })
            $ed = @(Get-RepairEdits $row.Check $row.Ds.Game $codes)
            $jobs += @{ Row = $row; Codes = $codes; Edits = $ed }; $dirs += $row.Ds.Game
            $lines += ('[{0}]' -f $row.Cl.Name)
            foreach ($e in $ed) { $lines += ('- ' + $e.Rel); foreach ($x in $e.Changes) { $lines += ('    ' + $x) } }
        }
    } catch { Show-Warn ("수정할 내용을 정하지 못했습니다. 아무것도 바꾸지 않았습니다.`r`n`r`n" + $_.Exception.Message); return }
    if ($hit -ne $want.Count) { Show-Warn "점검한 뒤 상태가 바뀌었습니다. 아무것도 바꾸지 않았습니다.`r`n새 결과를 확인하고 다시 선택하세요." '알림'; Update-RepairResult; return }
    $run = Get-RunningConflicts $dirs
    if ($run.Count -gt 0) { Show-Warn ("런처(트레이 포함)나 게임이 실행 중입니다. 완전히 종료한 뒤 다시 시도하세요:`r`n" + ($run -join ', ')); return }
    $ans = [WWCLMsg]::Show(("선택한 문제를 다음과 같이 수정합니다. 수정 전 파일은 각 게임 폴더의 backup_repair_* 에 백업합니다.`r`n`r`n" + ($lines -join "`r`n") + "`r`n`r`n계속할까요?"), '선택 문제 수정 확인', 'YesNo', 'Question', 'Button2')
    if ($ans -ne 'Yes') { return }
    $okN = @(); $fail = @(); $recs = @(); $games = @()
    $win.UseWaitCursor = $true
    try {
        Start-LogFile 'repair'
        Log ''; Log '[문제 수정] 시작'
        $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
        foreach ($j in $jobs) {
            Log ('[{0}]' -f $j.Row.Cl.Name)
            try {
                $recs += @(Invoke-RepairEdits $j.Row.Ds.Game $j.Edits ($mode + '_' + $stamp))
                $games += $j.Row.Ds.Game; $okN += $j.Row.Cl.Name
            } catch { $fail += $j.Row.Cl.Name; Log ('  [실패] ' + $_.Exception.Message + ' (수정 전 상태로 되돌렸습니다)') }
        }
        if ($recs.Count -gt 0) { $script:repUndo[$mode] = @($script:repUndo[$mode]) + @{ Recs = $recs; Games = $games; Names = $okN } }
        Update-RepairResult
        # 고친 항목이 다시 점검했을 때 남아 있으면 알린다
        foreach ($j in $jobs) {
            if ($okN -notcontains $j.Row.Cl.Name) { continue }
            foreach ($row in @((Get-CurRep $mode).Rows)) {
                if ($row.Cl.Path -ne $j.Row.Cl.Path) { continue }
                $left = @(@($row.Check.Items) | Where-Object { $j.Codes -contains $_.Code } | ForEach-Object { $_.Title })
                if ($left.Count -gt 0) { $fail += $row.Cl.Name; Log ('  [검증 실패] {0}: {1}' -f $row.Cl.Name, ($left -join ', ')) }
            }
        }
        Log '[문제 수정] 끝'
    } catch { $fail += '오류'; Log ('오류: ' + $_.Exception.Message) }
    finally { $win.UseWaitCursor = $false; Update-RepairView $mode }
    if ($fail.Count -gt 0) { Show-Warn ("일부 항목을 수정하지 못했습니다. 로그를 확인하세요.`r`n" + (@($fail | Select-Object -Unique) -join ', ')) '알림' }
    else { [void][WWCLMsg]::Show(("선택한 문제를 수정했습니다: {0}`r`n`r`n이제 해당 런처를 열어 [게임 복구]를 진행하고 게임이 실행되는지 확인하세요.`r`n문제가 있으면 [되돌리기]로 수정 전 설정을 복원할 수 있습니다." -f ($okN -join ', ')), '문제 수정', 'OK', 'Information') }
}

function Invoke-RepairUndo([string]$mode) {
    $st = @($script:repUndo[$mode]); if ($st.Count -eq 0 -or $script:busy) { return }
    $en = $st[$st.Count - 1]
    $run = Get-RunningConflicts @($en.Games)
    if ($run.Count -gt 0) { Show-Warn ("런처(트레이 포함)나 게임이 실행 중입니다. 완전히 종료한 뒤 다시 시도하세요:`r`n" + ($run -join ', ')); return }
    $ans = [WWCLMsg]::Show(("마지막 문제 수정을 취소하고 수정 전 설정으로 되돌립니다.`r`n대상: {0}`r`n`r`n계속할까요?" -f ($en.Names -join ', ')), '되돌리기 확인', 'YesNo', 'Warning', 'Button2')
    if ($ans -ne 'Yes') { return }
    Start-LogFile 'repair_undo'
    Log ''; Log '[문제 수정 되돌리기] 시작'
    $bad = Undo-RepairFiles $en.Recs
    $script:repUndo[$mode] = @($st | Select-Object -First ($st.Count - 1))
    Log '[문제 수정 되돌리기] 끝'
    Update-RepairResult
    if ($bad -gt 0) { Show-Warn ("파일 {0}개는 되돌리지 못했습니다. 로그를 확인하세요.`r`n수정 전 파일은 각 게임 폴더의 backup_repair_* 에 있습니다." -f $bad) '알림' }
}

$btnCliScan.Add_Click({ Invoke-ClientScan })
$form.Add_FormClosing({ $script:cliCancel = $true; if ($script:cliRun) { $script:cliRun.Cancel = $true } })
$btnChkImp.Add_Click({ Import-ManageClients })
$btnChkFind.Add_Click({ if (-not $script:busy) { [void](Show-ScanDialog 'check') } })
$btnChkAdd.Add_Click({ Select-CheckFolder })
foreach ($c in @($cardRep, $script:rv.client.Scroll, $script:rv.client.Panel)) { Add-FileDrop $c { param($f) Add-CheckPaths (Get-DropFolders $f) } }

# ---------------------------------------------------------------- 업데이트 확인 (비교와 안내만. 내려받거나 바꾸지 않음)

$ReleaseBase = 'https://github.com/Lilly-Lily/lilly-scripts/releases/'
$script:upd = @{ State = ''; Latest = ''; Url = '' }   # State: ''(확인 전) / busy / new / latest / fail
$script:ud = $null                                     # 열려 있는 업데이트 확인 창

# Release 목록에서 이 도구의 태그(WW-ClientLink-vX.Y) 중 가장 높은 것. 없으면 $null. (한 저장소에 여러 도구가 있어 releases/latest 는 쓰지 않음)
function Select-LatestRelease($releases) {
    $best = $null
    foreach ($rel in @($releases)) {
        if ($rel.draft -or $rel.prerelease) { continue }
        $m = [regex]::Match([string]$rel.tag_name, '^WW-ClientLink-v(\d+(\.\d+){1,3})$')
        if (-not $m.Success) { continue }
        if ($best -and ([version]$m.Groups[1].Value) -le ([version]$best.Version)) { continue }
        $url = [string]$rel.html_url
        if (-not $url.StartsWith($ReleaseBase, [StringComparison]::OrdinalIgnoreCase)) { continue }
        $best = @{ Version = $m.Groups[1].Value; Url = $url }
    }
    return $best
}

# 별도 실행 공간에서 조회하고 타이머로 결과를 받는다 (창이 멈추지 않게)
function Start-UpdateCheck {
    if ($script:upd.State -eq 'busy') { return }
    $script:upd = @{ State = 'busy'; Latest = ''; Url = ''; Ps = $null; Async = $null; Timer = $null }
    try {
        $ps = [PowerShell]::Create()
        [void]$ps.AddScript({
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
            $ProgressPreference = 'SilentlyContinue'
            $list = Invoke-RestMethod -Uri 'https://api.github.com/repos/Lilly-Lily/lilly-scripts/releases?per_page=100' -UseBasicParsing -TimeoutSec 8 -UserAgent 'WW-ClientLink' -ErrorAction Stop
            foreach ($x in $list) { $x | Select-Object tag_name, html_url, draft, prerelease }
        })
        $script:upd.Ps = $ps
        $script:upd.Async = $ps.BeginInvoke()
        $script:upd.Timer = New-Object Windows.Forms.Timer
        $script:upd.Timer.Interval = 300
        $script:upd.Timer.Add_Tick({
            if (-not $script:upd.Async.IsCompleted) { return }
            $script:upd.Timer.Stop()
            $state = 'fail'
            try {
                $rel = Select-LatestRelease @($script:upd.Ps.EndInvoke($script:upd.Async))
                if ($rel) {
                    $script:upd.Latest = $rel.Version; $script:upd.Url = $rel.Url
                    $state = 'latest'; if (([version]$rel.Version) -gt ([version]$ToolVersion)) { $state = 'new' }
                }
            } catch { }
            finally { $script:upd.Ps.Dispose(); $script:upd.Timer.Dispose() }
            $script:upd.State = $state
            Update-UpdateView
        })
        $script:upd.Timer.Start()
    } catch { $script:upd.State = 'fail' }
    Update-UpdateView
}

# 확인 결과를 상단 버튼(새 버전이 있으면 파란색)과 열려 있는 창에 반영
function Update-UpdateView {
    $u = $script:upd
    if ($u.State -ne 'busy') { $btnUpd.Tag.Primary = ($u.State -eq 'new'); $btnUpd.Invalidate() }
    $d = $script:ud
    if (-not $d) { return }
    $d.Open.Visible = ($u.State -eq 'new')
    $d.Retry.Visible = ($u.State -eq 'fail')
    $d.Latest.Text = '-'; if ($u.Latest) { $d.Latest.Text = 'v' + $u.Latest }
    switch ($u.State) {
        'busy'   { $d.Msg.Text = '최신 버전을 확인하는 중입니다...'; $d.Msg.ForeColor = $cSub }
        'new'    { $d.Msg.Text = '업데이트가 가능합니다.'; $d.Msg.ForeColor = $cAccent }
        'latest' { $d.Msg.Text = '현재 최신 버전입니다.'; $d.Msg.ForeColor = $cText }
        default  { $d.Msg.Text = '최신 버전을 확인할 수 없습니다. 인터넷 연결을 확인해 주세요.'; $d.Msg.ForeColor = [Drawing.Color]::FromArgb(198, 40, 40) }
    }
}

function Show-UpdateDialog {
    $dg = New-DialogForm '업데이트 확인' 440 190
    $box = New-Object Windows.Forms.Panel
    $box.BackColor = $cCard
    Set-DoubleBuffered $box
    $box.Add_Paint({
        param($p, $e)
        $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'
        $g.Clear($p.Parent.BackColor)
        Draw-Round $g (Rc 0 0 $p.Width $p.Height) $cCard $cBorder 1 $false (S 10)
    })
    [void](Add-DlgControl $dg $box 16 16 408 76)
    [void](Add-DlgControl $box (New-DlgLabel '현재 버전' $cSub) 20 12 110 24)
    [void](Add-DlgControl $box (New-DlgLabel ('v' + $ToolVersion)) 134 12 250 24)
    [void](Add-DlgControl $box (New-DlgLabel '최신 버전' $cSub) 20 40 110 24)
    $latest = New-DlgLabel '-'
    [void](Add-DlgControl $box $latest 134 40 250 24)
    $msg = New-DlgLabel ''
    [void](Add-DlgControl $dg $msg 18 102 406 24)
    $btnOpen = New-Button '다운로드 페이지 열기' $true $dg
    $btnRetry = New-Button '다시 확인' $false $dg
    $btnClose = New-Button '닫기' $false $dg
    [void](Add-DlgControl $dg $btnOpen 132 140 180 34)
    [void](Add-DlgControl $dg $btnRetry 212 140 100 34)
    [void](Add-DlgControl $dg $btnClose 324 140 100 34)
    $dg.CancelButton = $btnClose
    $script:ud = @{ Form = $dg; Latest = $latest; Msg = $msg; Open = $btnOpen; Retry = $btnRetry }
    $btnRetry.Add_Click({ Start-UpdateCheck })
    $btnOpen.Add_Click({
        try { Start-Process -FilePath 'explorer.exe' -ArgumentList ('"' + $script:upd.Url + '"') -ErrorAction Stop; $script:ud.Form.Close() }
        catch { Show-Warn ("페이지를 열지 못했습니다:`r`n" + $script:upd.Url) }
    })
    $dg.Add_Shown({ Start-UpdateCheck; Update-UpdateView })
    try { [void]$dg.ShowDialog($form) }
    finally { $script:ud = $null; $dg.Dispose() }
}

$btnUpd.Add_Click({ Show-UpdateDialog })

# ---------------------------------------------------------------- 시작

$script:settings = Read-Settings
$script:clients = @(Sort-Clients $script:settings.Clients)
$script:checks = @($script:settings.Checks)

$form.Add_SizeChanged({
    if ($script:shownDone -and -not $script:fitting -and ($form.WindowState -ne 'Normal' -or $form.ClientSize.Height -ne $script:autoH)) { $script:autoSize = $false }
    Do-Layout
})
$form.Add_ResizeEnd({ $form.Invalidate($true) })
$form.Add_Shown({
    Fit-Window
    $script:shownDone = $true
    try { $script:topClick.AssignHandle($form.Handle) } catch { }
    Start-UpdateCheck
    # 종류가 비어 있는 등록 클라이언트는 KRLauncher 기록으로 자동 판정 (화면이 뜬 뒤 한 번만)
    try {
        $kindFilled = $false
        foreach ($kc in $script:clients) {
            if (-not $kc.Kind) { $kk = Get-KRKindAuto $kc.Path; if ($kk) { $kc.Kind = $kk; $kindFilled = $true } }
        }
        if ($kindFilled) { [void](Save-AppSettings); if ($script:tab -eq 'manage') { Refresh-Manage } }
    } catch { }
    if (-not (Test-SymlinkAbility)) { Log '※ 심볼릭 링크를 만들 권한이 없습니다. 관리자 권한으로 실행해 주세요.' }
})
Do-Layout
Update-Rows
[void]$form.ShowDialog()
