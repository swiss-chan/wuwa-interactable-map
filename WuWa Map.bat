@echo off
title WuWa Map
set "WUWA_SELF=%~f0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$t = [IO.File]::ReadAllText($env:WUWA_SELF); $i = $t.IndexOf('#===' + 'APP'); $j = $t.IndexOf('#===' + 'PAGE'); & ([scriptblock]::Create($t.Substring($i, $j - $i)))"
if errorlevel 1 pause
exit /b
#===APP 8
# WuWa Map. Double-click the file to run it. It opens the map, then downloads and refreshes the maps from wuthering.gg.
# It keeps everything in one folder: %LOCALAPPDATA%\WuWa Map. It never touches the game.
$ErrorActionPreference = 'Stop'
# The GitHub repository that new versions come from, as owner/name.
$Repo = 'swiss-chan/wuwa-interactable-map'
$self = $env:WUWA_SELF
$newer = $false
$home2 = Join-Path $env:LOCALAPPDATA 'WuWa Map'
$data = Join-Path $home2 'data'
$Base = 'https://wuthering.gg'; if ($env:WUWA_TEST_SITE) { $Base = $env:WUWA_TEST_SITE }
New-Item -ItemType Directory -Force -Path $home2 | Out-Null

# Keep the newest copy. An older icon then runs the newest version too.
$whole = [IO.File]::ReadAllText($self)
$ver = [int][regex]::Match($whole, '(?m)^#===APP (\d+)').Groups[1].Value
$kept = Join-Path $home2 'WuWa Map.bat'
if ((Test-Path -LiteralPath $kept) -and $kept -ne $self) {
  $old = [IO.File]::ReadAllText($kept); $m = [regex]::Match($old, '(?m)^#===APP (\d+)')
  if ($m.Success -and [int]$m.Groups[1].Value -gt $ver) { $whole = $old; $ver = [int]$m.Groups[1].Value; $newer = $true }
}
if (-not $env:WUWA_FROM) { $env:WUWA_FROM = Split-Path -Parent $self }

# Get a newer version of this program from GitHub, if there is one. No answer within 8 seconds means carry on as is.
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
[Net.ServicePointManager]::DefaultConnectionLimit = 8
Add-Type -AssemblyName System.Net.Http
$from = ''; if ($Repo) { $from = "https://raw.githubusercontent.com/$Repo/HEAD/WuWa%20Map.bat" }; if ($env:WUWA_TEST_UPDATE) { $from = $env:WUWA_TEST_UPDATE }
if ($from) {
  try {
    $web = New-Object System.Net.Http.HttpClient; $web.Timeout = [TimeSpan]::FromSeconds(8)
    $got = $web.GetStringAsync($from).GetAwaiter().GetResult() -replace "`r?`n", "`r`n"; $m = [regex]::Match($got, '(?m)^#===APP (\d+)')
    if ($m.Success -and [int]$m.Groups[1].Value -gt $ver -and $got.StartsWith('@echo off') -and $got.Contains('#===' + 'PAGE') -and $got.TrimEnd().EndsWith('</html>')) {
      [void][scriptblock]::Create($got.Substring($got.IndexOf('#===' + 'APP'), $got.IndexOf('#===' + 'PAGE') - $got.IndexOf('#===' + 'APP')))
      [IO.File]::WriteAllText($kept, $got); $whole = $got; $ver = [int]$m.Groups[1].Value; $newer = $true; Write-Host "  Updated to version $ver."
    }
  } catch { Write-Host '  Could not check GitHub for a new version. Carrying on with this one.' }
}
if ($newer) {
  $env:WUWA_SELF = $kept; $i = $whole.IndexOf('#===' + 'APP'); $j = $whole.IndexOf('#===' + 'PAGE')
  & ([scriptblock]::Create($whole.Substring($i, $j - $i))); return
}
if ($kept -ne $self) { [IO.File]::WriteAllText($kept, $whole) }

function Put([string]$path, [string]$text) {
  $tmp = $path + '.new'; [IO.File]::WriteAllText($tmp, $text)
  for ($n = 0; $n -lt 20; $n++) { try { if ([IO.File]::Exists($path)) { [IO.File]::Delete($path) }; [IO.File]::Move($tmp, $path); return } catch { Start-Sleep -Milliseconds 100 } }
  throw "Could not save $path"
}
function Quote([string]$s) { return '"' + ($s -replace '[\\"\r\n<]', '') + '"' }

# Reuse maps from the earlier versions when this file sits next to them.
$near = Join-Path $env:WUWA_FROM 'data'
if ($near -ne $data -and -not (Test-Path -LiteralPath $data) -and (Test-Path -LiteralPath (Join-Path $near 'huanglong'))) { try { Move-Item -LiteralPath $near $data; Write-Host 'Moved your downloaded maps to the new place.' } catch { } }
New-Item -ItemType Directory -Force -Path $data | Out-Null
# If some maps are here already, take over only the pictures that are still missing.
if ($near -ne $data -and ((Test-Path -LiteralPath (Join-Path $near 'regions.js')) -or (Test-Path -LiteralPath (Join-Path $env:WUWA_FROM 'wuwa-map.html')))) {
  $from = @(); if ([IO.Directory]::Exists((Join-Path $near 'tiles'))) { $from += , @('huanglong', $near) }
  foreach ($d in [IO.Directory]::GetDirectories($near)) { if ([IO.Directory]::Exists((Join-Path $d 'tiles'))) { $from += , @([IO.Path]::GetFileName($d), $d) } }
  $took = 0
  foreach ($f in $from) {
    $src = Join-Path $f[1] 'tiles'; $dst = Join-Path (Join-Path $data $f[0]) 'tiles'
    foreach ($pic in [IO.Directory]::GetFiles($src, '*.png', 'AllDirectories')) {
      $to = $dst + $pic.Substring($src.Length); if ([IO.File]::Exists($to)) { continue }
      try { [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($to)); [IO.File]::Move($pic, $to); $took++ } catch { }
    }
  }
  if ($took) { Write-Host "Reused $took pictures from your older map folder." }
}

$at = $whole.IndexOf('#===' + 'PAGE'); $page = $whole.Substring($whole.IndexOf("`n", $at) + 1)
$html = Join-Path $home2 'wuwa-map.html'
if (-not (Test-Path -LiteralPath $html) -or [IO.File]::ReadAllText($html) -ne $page) { Put $html $page }

$script:stamp = ''; $script:last = [DateTime]::MinValue
function Tell([string]$text, [int]$pct, [bool]$busy, [string]$bad, [bool]$now) {
  if (-not $now -and ([DateTime]::UtcNow - $script:last).TotalSeconds -lt 1.5) { return }
  $script:last = [DateTime]::UtcNow; $t = [long]([DateTime]::UtcNow - [DateTime]'1970-01-01').TotalSeconds
  $b = 'false'; if ($busy) { $b = 'true' }
  try { Put (Join-Path $data 'status.js') "WUWA_STATUS({`"app`":$ver,`"busy`":$b,`"pct`":$pct,`"at`":$t,`"stamp`":$(Quote $script:stamp),`"text`":$(Quote $text),`"error`":$(Quote $bad)});" } catch { }
}

function Open-Map {
  if ($env:WUWA_TEST_SITE) { Write-Host "OPEN $html"; return }
  $uri = ([Uri]$html).AbsoluteUri; $brave = $null
  foreach ($k in 'HKCU:\Software\Microsoft\Windows\CurrentVersion\App Paths\brave.exe', 'HKLM:\Software\Microsoft\Windows\CurrentVersion\App Paths\brave.exe') { if (-not $brave -and (Test-Path $k)) { $brave = (Get-Item $k).GetValue('') } }
  if ($brave) { $brave = $brave.Trim('"') }
  if (-not $brave -or -not (Test-Path -LiteralPath $brave)) { $brave = $null; foreach ($d in $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:LOCALAPPDATA) { if ($d -and -not $brave) { $p = Join-Path $d 'BraveSoftware\Brave-Browser\Application\brave.exe'; if (Test-Path -LiteralPath $p) { $brave = $p } } } }
  if ($brave) { Start-Process -FilePath $brave -ArgumentList "--app=$uri" } else { Start-Process -FilePath $html }
}

# Only one copy downloads at a time. A second one just opens the map.
$lock = New-Object Threading.Mutex($false, 'WuWaMapDownload'); $mine = $false
try { $mine = $lock.WaitOne(0) } catch [Threading.AbandonedMutexException] { $mine = $true }
if (-not $mine) { Open-Map; return }

$client = New-Object System.Net.Http.HttpClient
$client.Timeout = [TimeSpan]::FromSeconds(30)
$client.DefaultRequestHeaders.UserAgent.ParseAdd('wuwa-private-map/8.0')

function Get-Text([string]$url) {
  for ($n = 1; ; $n++) {
    try { $r = $client.GetAsync($url).GetAwaiter().GetResult() } catch { if ($n -ge 3) { throw 'No connection to wuthering.gg.' }; Start-Sleep -Seconds 2; continue }
    if ($r.IsSuccessStatusCode) { return [Text.Encoding]::UTF8.GetString($r.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult()) }
    if ($n -ge 3 -or [int]$r.StatusCode -lt 500) { throw "wuthering.gg answered $([int]$r.StatusCode) for $url" }
    Start-Sleep -Seconds 2
  }
}
function Get-Scripts([string]$page) { return @([regex]::Matches($page, '/_nuxt/[A-Za-z0-9_.-]+\.js') | ForEach-Object { $_.Value } | Select-Object -Unique) }

# id | name | page | marker list | picture folder | size | startX | startY | offsetX | offsetY | most zoom
$known = @'
huanglong|Huanglong|/map|map-marks|tiles|5950|1700|1700|0|0|6
rinascita|Rinascita|/map/rinascita|map-rinscita|rinascita-tiles|5100|695|460|66431263|38600000|6
riccioli-island|Riccioli Islands|/map/riccioli-island|map-riccioli|riccioli-tiles|2550|695|460|66551263|26850000|6
beohr-waters|Beohr Waters|/map/beohr-waters|map-beohr|beohr-tiles|3750|695|460|86031263|72900000|4
septimont|Septimont|/map/septimont|map-septimont|septimont-tiles|4250|695|460|108990000|98129000|5
sanguis|Sanguis Plateaus|/map/sanguis|map-sanguis|sanguis-tiles|3400|695|460|108880000|129000000|5
lahai-roi|Lahai-Roi|/map/lahai-roi|map-lahai-roi|lahai-roi-tiles|9350|5950|11050|0|0|6
dimmr-plains|Dimmr Plains|/map/dimmr-plains|map-dimmr-plains|dimmr-plains-tiles|6800|1700|1700|0|0|6
roya-frostlands|Roya Frostlands|/map/roya-frostlands|map-roya-frostlands|roya-frostlands-tiles|13600|5100|11900|0|0|5
mengzhou|Mengzhou: Land of Xuanfang|/map/mengzhou|map-mengzhou|mengzhou-tiles|13700|11080|3420|0|0|6
simulacrum-nexus|Simulacrum Nexus of Mengzhou|/map/simulacrum-nexus|map-simulacrum-nexus|simulacrum-nexus-tiles|3400|1700|1700|0|0|4
tethys-deep|Tethys' Deep|/map/tethys-deep|map-tethys|tethys-tiles|2550|1700|850|0|0|4
vault-underground|Vault Underground|/map/vault-underground|map-vault|vault-tiles|2550|-850|850|0|0|4
avinoleum|Avinoleum|/map/avinoleum|map-avinoleum|avinoleum-tiles|3400|1700|1700|0|0|4
fabricatorium|Fabricatorium of the Deep|/map/fabricatorium|map-fabricatorium|fabricatorium-tiles|13600|5940|1700|0|0|6
chronorift-metropolis|Chronorift Metropolis|/map/chronorift-metropolis|map-chronorift-metropolis|chronorift-metropolis-tiles|1700|850|850|0|0|4
'@

function Read-Row([string]$line) {
  $f = $line.Trim().Split('|')
  if ($f.Count -ne 11 -or $f[0] -notmatch '^[a-z0-9-]+$' -or $f[4] -notmatch '^[a-z0-9-]+$') { return $null }
  return [pscustomobject]@{ id = $f[0]; name = $f[1]; page = $f[2]; list = $f[3]; pics = $f[4]; size = [long]$f[5]; startX = [long]$f[6]; startY = [long]$f[7]; xOff = [long]$f[8]; yOff = [long]$f[9]; max = [int]$f[10] }
}

# Works out the settings of a region that is new on the site.
function Find-New([string]$page, [string]$name, $chunks) {
  $id = $page.Substring($page.LastIndexOf('/') + 1); $js = ''
  foreach ($s in (Get-Scripts (Get-Text "$Base$page"))) { $t = Get-Text "$Base$s"; if ($t -match 'tileUrl\s*:') { $js = $t; break } }
  if (-not $js) { return $null }
  $folder = [regex]::Match($js, 'tileUrl\s*:\s*[''"`](?:https://wuthering\.gg)?/?([a-z0-9-]+)/\{z\}')
  if (-not $folder.Success) { return $null }
  $v = @{}
  foreach ($k in 'mapSize', 'mapStartX', 'mapStartY', 'xOffset', 'yOffset', 'maxZoom') {
    $m = [regex]::Match($js, '\b' + $k + '["'']?\s*[:=]\s*(-?[0-9.]+(?:e[0-9]+)?)')
    if ($m.Success) { $v[$k] = [long][double]::Parse($m.Groups[1].Value, [Globalization.CultureInfo]::InvariantCulture) }
  }
  foreach ($k in 'mapSize', 'mapStartX', 'mapStartY') { if (-not $v.ContainsKey($k)) { return $null } }
  foreach ($k in 'xOffset', 'yOffset') { if (-not $v.ContainsKey($k)) { $v[$k] = 0 } }
  if (-not $v.ContainsKey('maxZoom')) { $v['maxZoom'] = 4 }
  $list = "map-$id"
  if (-not $chunks.ContainsKey($list)) { $m = [regex]::Match($js, 'data/en/(map-[a-z0-9-]+)\.json'); if ($m.Success) { $list = $m.Groups[1].Value } }
  return Read-Row ("$id|$name|$page|$list|$($folder.Groups[1].Value)|$($v.mapSize)|$($v.mapStartX)|$($v.mapStartY)|$($v.xOffset)|$($v.yOffset)|$($v.maxZoom)")
}

# Downloads the pictures of some zoom levels, four at a time. Returns how many were new or changed.
# A picture that is already here is never downloaded again. With $check, only the 16 widest pictures are asked about,
# and closer ones only below a picture that really changed.
function Save-Pictures($r, [string]$dir, [int]$from, [int]$to, [bool]$check) {
  $tiles = Join-Path $dir 'tiles'; $skipFile = Join-Path $dir 'no-picture.txt'
  $skip = New-Object 'System.Collections.Generic.HashSet[string]'
  $moved = New-Object 'System.Collections.Generic.HashSet[string]'; $movedFile = Join-Path $dir 'changed.txt'
  if ($check -and [IO.File]::Exists($movedFile)) { foreach ($l in [IO.File]::ReadAllLines($movedFile)) { [void]$moved.Add($l) } }
  $script:kept = 0
  if (Test-Path -LiteralPath $skipFile) { foreach ($l in [IO.File]::ReadAllLines($skipFile)) { [void]$skip.Add($l) } }
  $gone = New-Object 'System.Collections.Generic.HashSet[string]'
  $new = 0; $bad = 0; $total = 0; $seen = 0; for ($z = 2; $z -le $to; $z++) { $total += [math]::Pow(4, $z) }
  for ($z = 2; $z -le $to; $z++) {
    $n = [int][math]::Pow(2, $z); $jobs = New-Object 'System.Collections.Generic.Queue[object]'
    for ($x = 0; $x -lt $n; $x++) {
      $col = Join-Path (Join-Path $tiles "$z") "$x"; [void][IO.Directory]::CreateDirectory($col)
      for ($y = 0; $y -lt $n; $y++) {
        $key = "$z/$x/$y"; $up = "$($z - 1)/$($x -shr 1)/$($y -shr 1)"
        $file = Join-Path $col "$y.png"; $have = [IO.File]::Exists($file) -and (New-Object IO.FileInfo($file)).Length -gt 0
        $ask = $check -and ($z -eq 2 -or $moved.Contains($up))
        if ($have -and -not $ask) { $script:kept++; $seen++; continue }
        # Nothing on the wider picture means nothing on its close-ups.
        if (-not $have -and ($gone.Contains($up) -or ($skip.Contains($key) -and -not $ask))) { [void]$gone.Add($key); $seen++; continue }
        if ($z -lt $from) { $seen++; continue }
        $jobs.Enqueue(@($key, $file, $have))
      }
    }
    while ($jobs.Count) {
      $batch = @(); while ($jobs.Count -and $batch.Count -lt 4) {
        $j = $jobs.Dequeue(); $q = New-Object System.Net.Http.HttpRequestMessage([System.Net.Http.HttpMethod]::Get, "$Base/$($r.pics)/$($j[0]).png")
        if ($j[2]) { $q.Headers.IfModifiedSince = [DateTimeOffset][IO.File]::GetLastWriteTimeUtc($j[1]) }
        $batch += , @($j, $client.SendAsync($q))
      }
      foreach ($b in $batch) {
        $j = $b[0]; $code = 0; $type = ''; $bytes = $null; $when = $null
        try {
          $a = $b[1].GetAwaiter().GetResult(); $code = [int]$a.StatusCode
          if ($a.Content.Headers.ContentType) { $type = $a.Content.Headers.ContentType.MediaType }
          if ($code -eq 200) { $bytes = $a.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult(); $when = $a.Content.Headers.LastModified }
          $a.Dispose()
        } catch { $code = 0 }
        if ($code -eq 200 -and $type -like 'image/*' -and $bytes.Length -gt 0) {
          $same = $j[2] -and (New-Object IO.FileInfo($j[1])).Length -eq $bytes.Length -and [Convert]::ToBase64String([IO.File]::ReadAllBytes($j[1])) -eq [Convert]::ToBase64String($bytes)
          if ($same) { if ($when) { [IO.File]::SetLastWriteTimeUtc($j[1], $when.UtcDateTime) }; $script:kept++; $bad = 0; $seen++; continue }
          if ($check) { [void]$moved.Add($j[0]); [IO.File]::AppendAllText($movedFile, "$($j[0])`n") }
          [IO.File]::WriteAllBytes($j[1] + '.new', $bytes); if ([IO.File]::Exists($j[1])) { [IO.File]::Delete($j[1]) }; [IO.File]::Move($j[1] + '.new', $j[1])
          if ($when) { [IO.File]::SetLastWriteTimeUtc($j[1], $when.UtcDateTime) }
          $new++; $bad = 0; $seen++
        }
        elseif ($code -eq 304) { $script:kept++; $bad = 0; $seen++ }
        elseif ($code -eq 404 -or $code -eq 200) { if (-not $j[2]) { [void]$gone.Add($j[0]); if ($skip.Add($j[0])) { [IO.File]::AppendAllText($skipFile, "$($j[0])`n") } }; $bad = 0; $seen++ }
        elseif ($code -eq 403 -or $code -eq 429) { throw "wuthering.gg asked us to slow down. The rest will continue next time you open WuWa Map." }
        else { $bad++; if ($bad -ge 12) { throw 'The connection keeps failing. The rest will continue next time you open WuWa Map.' }; Start-Sleep -Milliseconds 500; $jobs.Enqueue($j) }
      }
      $pct = [int][math]::Min(100, 100 * $seen / $total)
      Tell "Downloading $($r.name)$($r.step)" $pct $true '' $false
      if ($jobs.Count % 40 -lt 4) { Write-Progress -Activity "$($r.name)$($r.step)" -Status "$new new pictures" -PercentComplete $pct }
    }
  }
  Write-Progress -Activity "$($r.name)$($r.step)" -Completed
  Write-Host "    $new downloaded, $($script:kept) already here"
  return $new
}

function Write-Pack([string]$path, [string]$id, [string]$part, [string[]]$files, [string]$tiles) {
  $w = New-Object IO.StreamWriter(($path + '.new'), $false)
  try {
    $w.Write('WUWA_LOOK("' + $id + '","' + $part + '",{'); $first = $true
    foreach ($k in $files) { if (-not $first) { $w.Write(',') }; $first = $false; $w.Write('"' + $k + '":"' + [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $tiles ($k + '.png')))) + '"') }
    $w.Write('});')
  } finally { $w.Close() }
  if ([IO.File]::Exists($path)) { [IO.File]::Delete($path) }; [IO.File]::Move($path + '.new', $path)
}
# The pictures the tracker compares your minimap to: the wide ones in one file, close-ups in small groups. Returns the groups.
function Save-Look($r, [string]$dir) {
  $look = Join-Path $dir 'look'; $tiles = Join-Path $dir 'tiles'; [void][IO.Directory]::CreateDirectory($look)
  foreach ($old in [IO.Directory]::GetFiles($dir, 'look.js')) { [IO.File]::Delete($old) }
  $n = [int][math]::Pow(2, $r.coarse); $list = @()
  for ($x = 0; $x -lt $n; $x++) { for ($y = 0; $y -lt $n; $y++) { $k = "$($r.coarse)/$x/$y"; if ([IO.File]::Exists((Join-Path $tiles "$k.png"))) { $list += $k } } }
  if (-not $list.Count) { throw "No pictures were found for $($r.name)." }
  Write-Pack (Join-Path $look 'c.js') $r.id 'c' $list $tiles
  $groups = @(); if ($r.fine -eq $r.coarse) { return $groups }
  $n = [int][math]::Pow(2, $r.fine)
  for ($gx = 0; $gx * 4 -lt $n; $gx++) { for ($gy = 0; $gy * 4 -lt $n; $gy++) {
    $list = @(); for ($x = $gx * 4; $x -lt $gx * 4 + 4; $x++) { for ($y = $gy * 4; $y -lt $gy * 4 + 4; $y++) { $k = "$($r.fine)/$x/$y"; if ([IO.File]::Exists((Join-Path $tiles "$k.png"))) { $list += $k } } }
    if ($list.Count) { Write-Pack (Join-Path $look "f-$gx-$gy.js") $r.id "f-$gx-$gy" $list $tiles; $groups += "$gx-$gy" }
  } }
  return $groups
}
function Read-Info([string]$id) { $f = Join-Path (Join-Path $data $id) 'info.txt'; if (Test-Path -LiteralPath $f) { try { return [IO.File]::ReadAllText($f) | ConvertFrom-Json } catch { } }; return $null }
function Save-Info($r, [string]$dir, [int]$zoom, $groups, [string]$chunk) {
  $g = (@($groups) | ForEach-Object { '"' + $_ + '"' }) -join ','; $now = [DateTime]::UtcNow
  Put (Join-Path $dir 'info.txt') "{`"id`":$(Quote $r.id),`"name`":$(Quote $r.name),`"size`":$($r.size),`"startX`":$($r.startX),`"startY`":$($r.startY),`"xOff`":$($r.xOff),`"yOff`":$($r.yOff),`"minZoom`":2,`"maxZoom`":$zoom,`"fine`":$($r.fine),`"coarse`":$($r.coarse),`"blocks`":[$g],`"look`":4,`"chunk`":$(Quote $chunk),`"date`":`"$($now.ToString('yyyy-MM-dd'))`"$($r.extra),`"stamp`":`"$($now.Ticks)`"}"
  Save-List
}
function Save-List {
  $all = @(); foreach ($q in $script:rows) { $i = Read-Info $q.id; if ($i -and $i.look -eq 4) { $all += [IO.File]::ReadAllText((Join-Path (Join-Path $data $q.id) 'info.txt')) } }
  $script:stamp = "$([DateTime]::UtcNow.Ticks)"; Put (Join-Path $data 'regions.js') ('WUWA_REGIONS([' + ($all -join ',') + ']);'); Tell '' 0 $true '' $true
}

# Downloads a list of files, four at a time: url, path. Files that exist are skipped, or with $check only fetched if they changed.
# Returns the paths that are not on the site.
function Save-Files($list, [string]$label, [bool]$check) {
  $jobs = New-Object 'System.Collections.Generic.Queue[object]'; $none = @(); $bad = 0; $done = 0; $new = 0
  foreach ($f in $list) { if ($check -or -not [IO.File]::Exists($f[1])) { $jobs.Enqueue($f) } }
  $total = [math]::Max(1, $jobs.Count)
  while ($jobs.Count) {
    $batch = @(); while ($jobs.Count -and $batch.Count -lt 4) {
      $j = $jobs.Dequeue(); $q = New-Object System.Net.Http.HttpRequestMessage([System.Net.Http.HttpMethod]::Get, $j[0])
      if ([IO.File]::Exists($j[1])) { $md5 = [Security.Cryptography.MD5]::Create(); [void]$q.Headers.TryAddWithoutValidation('If-None-Match', '"' + [BitConverter]::ToString($md5.ComputeHash([IO.File]::ReadAllBytes($j[1]))).Replace('-', '') + '"') }
      $batch += , @($j, $client.SendAsync($q))
    }
    foreach ($b in $batch) {
      $j = $b[0]; $code = 0; $bytes = $null
      try { $a = $b[1].GetAwaiter().GetResult(); $code = [int]$a.StatusCode; if ($code -eq 200) { $bytes = $a.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult() }; $a.Dispose() } catch { $code = 0 }
      if ($code -eq 200 -and $bytes.Length -gt 0) { [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($j[1])); [IO.File]::WriteAllBytes($j[1] + '.new', $bytes); if ([IO.File]::Exists($j[1])) { [IO.File]::Delete($j[1]) }; [IO.File]::Move($j[1] + '.new', $j[1]); $new++; $done++; $bad = 0 }
      elseif ($code -eq 304) { $done++; $bad = 0 }
      elseif ($code -eq 404) { $none += $j[1]; $done++; $bad = 0 }
      elseif ($code -eq 403 -or $code -eq 429) { throw 'The site asked us to slow down. The rest will continue next time you open WuWa Map.' }
      else { $bad++; if ($bad -ge 12) { throw 'The connection keeps failing. The rest will continue next time you open WuWa Map.' }; Start-Sleep -Milliseconds 500; $jobs.Enqueue($j) }
    }
    Tell $label ([int][math]::Min(100, 100 * $done / $total)) $true '' $false
  }
  $script:fresh = $new; return $none
}

# The marker icons from wuthering.gg.
function Save-Icons {
  $dir = Join-Path $data 'icons'; [void][IO.Directory]::CreateDirectory($dir); $noFile = Join-Path $dir 'none.txt'; $seen = @{}; $no = @{}; $list = @()
  if ([IO.File]::Exists($noFile)) { foreach ($l in [IO.File]::ReadAllLines($noFile)) { $no[$l] = 1 } }
  foreach ($q in $script:rows) {
    $f = Join-Path (Join-Path $data $q.id) 'markers.js'; if (-not [IO.File]::Exists($f)) { continue }
    $m = [regex]::Match([IO.File]::ReadAllText($f), '","([A-Za-z0-9+/=]*)"\)'); if (-not $m.Success) { continue }
    $t = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($m.Groups[1].Value))
    foreach ($i in [regex]::Matches($t, 'UnlockMarkPic["'']?\s*:\s*["'']([A-Za-z0-9_.-]+\.png)["'']')) { $seen[$i.Groups[1].Value] = 1 }
  }
  foreach ($n in $seen.Keys) { if (-not $no[$n]) { $where = 'items'; if ($n -match '^SP_Icon(Monster|RedMonster|Map)') { $where = 'mapicons' }; $list += , @("$Base/images/$where/$n", (Join-Path $dir $n)) } }
  $miss = @(Save-Files $list 'Downloading icons' $false)
  if ($miss.Count) {
    $again = @(); foreach ($m in $miss) { $n = [IO.Path]::GetFileName($m); $where = 'mapicons'; if ($n -match '^SP_Icon(Monster|RedMonster|Map)') { $where = 'items' }; $again += , @("$Base/images/$where/$n", $m) }
    foreach ($m in @(Save-Files $again 'Downloading icons' $false)) { [IO.File]::AppendAllText($noFile, [IO.Path]::GetFileName($m) + "`n") }
  }
}

# Regions that wuthering.gg does not have yet come from the official map (kurobbs.com). One picture there covers 850 m.
$KuroStatic = 'https://web-static.kurobbs.com'; $KuroApi = 'https://api.kurobbs.com'; if ($env:WUWA_TEST_SITE) { $KuroStatic = "$Base/kuro"; $KuroApi = "$Base/kuro" }
$KuroSeen = '1', '3', '4', '900'; $KuroNames = @{ '5' = 'Sierra Buffalo' }
function Add-Official {
  $body = New-Object System.Net.Http.StringContent('{}', [Text.Encoding]::UTF8, 'application/json')
  $a = $client.PostAsync("$KuroApi/map/core/config/getMapResource", $body).GetAwaiter().GetResult().Content.ReadAsStringAsync().GetAwaiter().GetResult()
  $v = [regex]::Match($a, '"data"\s*:\s*"([A-Fa-f0-9]{32})"').Groups[1].Value; if (-not $v) { throw 'the official map did not give its version' }
  $countries = (Get-Text "$KuroStatic/mcmap/country/$v/country.json") | ConvertFrom-Json
  $groups = @{}
  foreach ($c in $countries) { if ($KuroSeen -contains "$($c.countryId)") { continue }
    foreach ($area in $c.countrys) { foreach ($spot in @($area) + @($area.children)) { if (-not $spot -or $null -eq $spot.xPosition) { continue }
      $state = "$($spot.stateId)"; if (-not $state) { $state = "$($area.stateId)" }; $k = "$($c.countryId)|$state"; if (-not $groups[$k]) { $groups[$k] = @() }
      $groups[$k] += , @(([double]$spot.xPosition / 100), ([double]$spot.yPosition / 100)) } } }
  foreach ($k in @($groups.Keys | Sort-Object)) {
    $country, $state = $k.Split('|'); $id = "official-$country-$state"
    $name = $KuroNames[$country]; if (-not $name) { $name = "New region $country" }; if (@($groups.Keys | Where-Object { $_.StartsWith("$country|") }).Count -gt 1 -and $state -ne '8') { $name += " (map $state)" }
    $tx = @($groups[$k] | ForEach-Object { [int][math]::Floor($_[0] / 850) + 1 } | Sort-Object); $ty = @($groups[$k] | ForEach-Object { [int][math]::Ceiling(-$_[1] / 850) } | Sort-Object)
    $x0 = $tx[0] - 2; $x1 = $tx[-1] + 2; $y0 = $ty[0] - 2; $y1 = $ty[-1] + 2; $wide = [math]::Max($x1 - $x0, $y1 - $y0) + 1; $z = 2; while ([math]::Pow(2, $z) -lt $wide) { $z++ }
    if ($z -gt 6) { throw "$name is larger than expected" }
    # Keep an earlier starting corner, so saved positions and pins stay right when the region grows.
    $info = Read-Info $id; if ($info -and $info.x0 -le $x0 -and $info.y1 -ge $y1 -and [math]::Pow(2, $info.coarse) -ge [math]::Max($x1 - $info.x0, $info.y1 - $y0) + 1) { $x0 = $info.x0; $y1 = $info.y1; $z = $info.coarse }
    $row = [pscustomobject]@{ id = $id; name = $name; page = ''; list = ''; pics = ''; size = [long](850 * [math]::Pow(2, $z)); startX = [long](-($x0 - 1) * 850); startY = [long]($y1 * 850); xOff = 0; yOff = 0; max = $z + 2; coarse = $z; fine = $z + 1; step = '' }
    $script:rows += $row; $dir = Join-Path $data $id; [void][IO.Directory]::CreateDirectory($dir)
    if ($info -and $info.look -eq 4 -and $info.chunk -eq "$v|$x1|$y0") { Save-List; continue }
    Write-Host "  $name (official map)"
    foreach ($f in @('position', "$KuroStatic/mcmap/position/$state/position.json"), @('catalog', "$KuroStatic/mcmap/catalog/$v/$state/catalog.json")) { [void](Save-Files (, @($f[1], (Join-Path $dir "$($f[0]).json"))) "Downloading $name" $true) }
    $list = @(); for ($x = $x0; $x -le $x1; $x++) { for ($y = $y0; $y -le $y1; $y++) { $list += , @("$KuroStatic/mcmap/tiles/$v/$state/${state}_${x}_$y.png", (Join-Path $dir "tiles/$z/$($x - $x0)/$($y1 - $y).png")) } }
    $miss = @(Save-Files $list "Downloading $name" $true); Write-Host "    $($script:fresh) downloaded, $($list.Count - $miss.Count - $script:fresh) already here"
    $look = Join-Path $dir 'look'; [void][IO.Directory]::CreateDirectory($look); $groups2 = @()
    foreach ($f in $list) { if ([IO.File]::Exists($f[1])) { $gy = [IO.Path]::GetFileNameWithoutExtension($f[1]); $gx = [IO.Path]::GetFileName([IO.Path]::GetDirectoryName($f[1])); Write-Pack (Join-Path $look "f-$gx-$gy.js") $id "f-$gx-$gy" @("$z/$gx/$gy") (Join-Path $dir 'tiles'); $groups2 += "$gx-$gy" } }
    if (-not $groups2.Count) { throw "$name has no pictures yet" }
    $b64 = @('position', 'catalog') | ForEach-Object { $f = Join-Path $dir "$_.json"; $t = ''; if ([IO.File]::Exists($f)) { $t = [Convert]::ToBase64String([IO.File]::ReadAllBytes($f)) }; $t }
    Put (Join-Path $dir 'markers.js') ('WUWA_MARKERS("' + $id + '",{"country":' + $country + ',"position":"' + $b64[0] + '","catalog":"' + $b64[1] + '"});')
    $row | Add-Member -NotePropertyName extra -NotePropertyValue ",`"flat`":true,`"x0`":$x0,`"y1`":$y1,`"icons`":$(Quote $KuroStatic)"
    Save-Info $row $dir ($z + 2) $groups2 "$v|$x1|$y0"
  }
}

$failed = ''
try {
  $script:rows = @($known -split "`n" | Where-Object { $_.Trim() } | ForEach-Object { Read-Row $_ })
  # Regions from the official map that are already here.
  foreach ($d in [IO.Directory]::GetDirectories($data, 'official-*')) { $i = Read-Info ([IO.Path]::GetFileName($d)); if ($i) { $script:rows += [pscustomobject]@{ id = $i.id } } }
  Save-List; Tell 'Checking for new maps' 0 $true '' $true
  $script:rows = @($script:rows | Where-Object { $_.id -notlike 'official-*' })
  Open-Map
  Write-Host ''; Write-Host '  WuWa Map is open in your browser.' -ForegroundColor Green
  Write-Host '  This window downloads and updates the maps. You can minimise it.'; Write-Host '  It closes by itself when everything is up to date.'; Write-Host ''

  $front = Get-Text "$Base/map"; $chunks = @{}
  foreach ($s in (Get-Scripts $front)) {
    $js = Get-Text "$Base$s"
    foreach ($m in [regex]::Matches($js, 'data/en/(map-[a-z0-9-]+)\.json"\s*:\s*\(\)\s*=>[^"]{0,80}"\./([A-Za-z0-9_.-]+\.js)"')) { $chunks[$m.Groups[1].Value] = $m.Groups[2].Value }
    if ($chunks.Count) { break }
  }
  $extra = Join-Path $home2 'extra-regions.txt'
  if (Test-Path -LiteralPath $extra) { foreach ($l in [IO.File]::ReadAllLines($extra)) { $e = Read-Row $l; if ($e) { $script:rows = @($script:rows | Where-Object { $_.id -ne $e.id }) + $e } } }
  foreach ($m in [regex]::Matches($front, '<a\b[^>]*href="(/map/[a-z0-9-]+)"[^>]*>(.*?)</a>', 'Singleline')) {
    $p = $m.Groups[1].Value; if (@($script:rows | Where-Object { $_.page -eq $p }).Count) { continue }
    $name = [Net.WebUtility]::HtmlDecode(($m.Groups[2].Value -replace '<[^>]+>', '')).Trim() -replace '\|', ' '; if (-not $name) { $name = $p.Substring(5) }
    $r = $null; try { $r = Find-New $p $name $chunks } catch { }
    if ($r) { $script:rows += $r; Write-Host "  New region on the site: $name" } else { $failed += " $name is new, but could not be read yet." }
  }
  if (-not $chunks.Count) { $failed += ' The marker lists could not be found. The site may have changed.' }

  # The newest region first, so it is there quickly. Trouble with it must not stop the rest.
  $before = $script:rows
  try { Add-Official } catch { $e = $_.Exception; while ($e.InnerException) { $e = $e.InnerException }; $failed += " New regions from the official map: $($e.Message)."; Write-Host "  Official map: $($e.Message) (line $($_.InvocationInfo.ScriptLineNumber))" -ForegroundColor Yellow }
  $official = @($script:rows | Where-Object { $_.id -like 'official-*' })
  foreach ($d in [IO.Directory]::GetDirectories($data, 'official-*')) { $n = [IO.Path]::GetFileName($d); if (-not @($official | Where-Object { $_.id -eq $n }).Count -and (Read-Info $n)) { $script:rows += [pscustomobject]@{ id = $n } } }
  try { Save-Icons } catch { $failed += ' Some icons could not be downloaded.' }

  # First every region well enough to track you, then the closest view of each.
  foreach ($pass in 1, 2) { foreach ($r in $script:rows) {
    if ($r.id -like 'official-*') { continue }
    $dir = Join-Path $data $r.id; [void][IO.Directory]::CreateDirectory($dir)
    $fine = 2; while ($fine -lt $r.max -and $r.size / (256 * [math]::Pow(2, $fine)) -gt 1.7) { $fine++ }
    $coarse = 2; while ($coarse -lt $fine -and $r.size / (256 * [math]::Pow(2, $coarse)) -gt 3.4) { $coarse++ }
    $top = [math]::Min($r.max, [math]::Min(5, $fine + 1))
    $step = ''; if ($pass -eq 2) { $step = ' (close-up view)' }
    foreach ($kv in @(@('fine', $fine), @('coarse', $coarse), @('step', $step))) { $r | Add-Member -Force -NotePropertyName $kv[0] -NotePropertyValue $kv[1] }
    $info = Read-Info $r.id; $markFile = Join-Path $dir 'markers.js'
    if ($pass -eq 1) {
      $chunk = ''; if ($chunks.ContainsKey($r.list)) { $chunk = $chunks[$r.list] }
      $good = $info -and $info.look -eq 4; if ($good -and (-not $chunk -or $info.chunk -eq $chunk)) { continue }
      try {
      Write-Host "  $($r.name)"; $changed = $false
      if ($chunk) {
        $raw = Get-Text "$Base/_nuxt/$chunk"
        $mark = 'WUWA_MARKERS("' + $r.id + '","' + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($raw)) + '");'
        if (-not [IO.File]::Exists($markFile) -or [IO.File]::ReadAllText($markFile) -ne $mark) { $changed = $true; if (-not $good) { Put $markFile $mark } }
      } elseif (-not [IO.File]::Exists($markFile)) { Put $markFile ('WUWA_MARKERS("' + $r.id + '","");') }
      # New markers usually mean new places, so look for changed pictures too.
      $check = $good -and $changed; $zoom = $fine; if ($good) { $zoom = [int]$info.maxZoom }
      $n = Save-Pictures $r $dir 2 $zoom $check
      if ($good -and -not $n) { $groups = @($info.blocks) } else { $groups = @(Save-Look $r $dir) }
      if ($changed) { Put $markFile $mark }; Save-Info $r $dir $zoom $groups $chunk
      if ($check) { [IO.File]::Delete((Join-Path $dir 'changed.txt')) }
      } catch { if ($_.Exception.Message -match '^No pictures|answered 404') { $failed += " $($r.name) could not be downloaded." } else { throw } }
    } elseif ($info -and [int]$info.maxZoom -lt $top) {
      Write-Host "  $($r.name), close-up view"; [void](Save-Pictures $r $dir ($fine + 1) $top $false); Save-Info $r $dir $top @($info.blocks) $info.chunk
    }
  } }
  try { Save-Icons } catch { $failed += ' Some icons could not be downloaded.' }
  Tell '' 100 $false $failed.Trim() $true
  Write-Host ''; Write-Host '  Everything is up to date.' -ForegroundColor Green; if ($failed) { Write-Host "  Note:$failed" -ForegroundColor Yellow }
  if (-not $env:WUWA_TEST_SITE) { Start-Sleep -Seconds 4 }
} catch {
  $e = $_.Exception; while ($e.InnerException) { $e = $e.InnerException }
  Tell '' 0 $false $e.Message $true
  Write-Host ''; Write-Host ('  Stopped: ' + $e.Message) -ForegroundColor Red
  Write-Host ('  Line ' + $_.InvocationInfo.ScriptLineNumber + '. The maps you already have still work.')
  $global:WuwaBad = $true
} finally { $lock.ReleaseMutex() }
if ($global:WuwaBad) { exit 1 }
#===PAGE
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>WuWa map</title>
<style>
:root{--bg:#070a10;--panel:#111824;--raise:#1b2534;--line:#2a3546;--text:#e8ecf2;--dim:#9aa7b8;--gold:#e3bd6c;--ok:#6fd3a0;--bad:#f08a7c}
*{box-sizing:border-box}
html,body{margin:0;height:100%;overflow:hidden;background:var(--bg);color:var(--text);font:14px/1.45 "Segoe UI",system-ui,sans-serif}
button,select,input{font:inherit;color:inherit}
button{background:var(--raise);border:1px solid var(--line);border-radius:4px;padding:7px 12px;cursor:pointer}
button:hover:not(:disabled){border-color:var(--gold)}button:disabled{opacity:.45;cursor:default}
button[aria-pressed=true]{border-color:var(--gold);color:var(--gold)}
button.main{background:var(--gold);border-color:var(--gold);color:#1a1408;font-weight:600}
:focus-visible{outline:2px solid var(--gold);outline-offset:1px}
#map{position:absolute;inset:0;width:100%;height:100%;cursor:grab;touch-action:none}#map.drag{cursor:grabbing}
.box{position:absolute;background:var(--panel);border:1px solid var(--line);border-radius:6px}
#rail{left:12px;top:12px;width:104px;padding:6px;display:flex;flex-direction:column;gap:2px}
#rail button{background:none;border-color:transparent;padding:8px 4px;color:var(--dim)}
#rail button[aria-pressed=true]{background:var(--raise);color:var(--gold)}
#rail hr{border:0;border-top:1px solid var(--line);width:100%;margin:4px 0}
#panel{left:126px;top:64px;width:296px;max-height:calc(100vh - 190px);display:flex;flex-direction:column}
#panel header{display:flex;align-items:center;gap:8px;padding:12px;border-bottom:1px solid var(--line)}
#panel h2{font-size:15px;margin:0;flex:1}#panel header button{padding:3px 9px}
#list{overflow:auto;padding:8px}
.type{display:flex;gap:4px;margin-bottom:4px}
.type .t{flex:1;min-width:0;display:flex;align-items:center;gap:9px;text-align:left;padding:5px 8px;color:var(--dim)}
.type .t[aria-pressed=true]{color:var(--text)}
.type .t span{flex:1;min-width:0;overflow-wrap:anywhere}.type .t em{font-style:normal;font-variant-numeric:tabular-nums;color:var(--dim)}
.type canvas{width:26px;height:26px;flex:none}.type .only{padding:4px 8px;color:var(--dim)}
#top{left:126px;top:12px;right:12px;display:flex;gap:10px;background:none;border:0;pointer-events:none}
#top>*{pointer-events:auto}
#search{width:min(360px,50vw);background:var(--panel);border:1px solid var(--line);border-radius:6px;padding:9px 12px}
#where{padding:9px 10px;max-width:240px;background:var(--panel);border:1px solid var(--line);border-radius:6px;font-weight:600}
#found{left:auto;top:58px;max-height:320px;overflow:auto;width:360px;padding:6px;z-index:5}
#found button{display:block;width:100%;text-align:left;background:none;border-color:transparent}
#bar{left:126px;bottom:12px;right:70px;max-width:max-content;padding:10px}
#bar .row{display:flex;flex-wrap:wrap;gap:6px}
#status{margin:0 0 8px;color:var(--dim)}#status.ok{color:var(--ok)}#status.bad{color:var(--bad)}
#zoom{right:12px;bottom:12px;display:flex;flex-direction:column;padding:4px;gap:4px}#zoom button{width:36px;font-size:17px;padding:4px}
#news{right:12px;top:12px;padding:9px 12px;max-width:300px;color:var(--dim)}#news.bad{color:var(--bad)}#news progress{display:block;width:100%;height:6px;margin-top:7px;accent-color:var(--gold)}
#pop{width:250px;padding:12px;z-index:6}#pop h3{margin:0 24px 2px 0;font-size:15px;overflow-wrap:anywhere}#pop p{margin:0 0 10px;color:var(--dim)}
#pop .x{position:absolute;right:6px;top:6px;padding:1px 8px}#pop .col{display:flex;flex-direction:column;gap:6px}
dialog{background:var(--panel);color:var(--text);border:1px solid var(--line);border-radius:8px;padding:20px;width:min(760px,94vw);max-height:92vh}
dialog::backdrop{background:#000a}dialog h2{margin:0 0 6px;font-size:18px}dialog p{margin:0 0 12px;color:var(--dim)}
#shot{display:block;width:100%;background:#05070b;border:1px solid var(--line);border-radius:4px;cursor:crosshair;touch-action:none}
.prog{padding:6px 6px 10px}.prog div{height:6px;background:var(--raise);border-radius:3px;margin-top:5px;overflow:hidden}.prog i{display:block;height:100%;background:var(--gold)}
.prog b{font-weight:400;float:right;color:var(--dim)}.pad{padding:6px}.pad p{margin:0 0 10px;color:var(--dim)}
.dots{display:flex;flex-wrap:wrap;gap:8px}.dots button{width:34px;height:34px;padding:0;border-radius:50%;border:2px solid var(--line)}.dots button[aria-pressed=true]{outline:2px solid var(--text);outline-offset:2px}.show{width:80px;height:80px;align-self:center;background:var(--raise);border-radius:6px}.own{display:flex;align-items:center;gap:10px;margin-top:6px}.own input{width:54px;height:32px;padding:2px;background:var(--raise);border:1px solid var(--line);border-radius:4px;cursor:pointer}
.stack{display:flex;flex-direction:column;gap:6px}
[hidden]{display:none!important}
</style>
</head>
<body>
<canvas id="map" aria-label="Map" tabindex="0"></canvas>
<nav class="box" id="rail" aria-label="Marker groups"></nav>
<div class="box" id="top"><select id="where" aria-label="Region"></select><input id="search" type="search" placeholder="Find a marker type&hellip;" aria-label="Find a marker type" autocomplete="off"></div>
<div class="box" id="found" hidden></div>
<section class="box" id="panel"><header><h2 id="ptitle"></h2><button id="pall">All</button><button id="pnone">None</button><button id="pclose" aria-label="Close panel">&times;</button></header><div id="list"></div></section>
<div class="box" id="bar">
  <p id="status" role="status">Loading&hellip;</p>
  <div class="row">
    <button class="main" id="track">Start tracking</button>
    <button id="mini">Miniplayer</button>
    <button data-opt="follow">Follow me</button>
    <button data-opt="guide">Guide to nearest</button>
    <button data-opt="hide">Hide collected</button>
    <button data-opt="auto" title="Marks a chest or collectible after you stand on it for 3 seconds">Auto-collect</button>
  </div>
</div>
<div class="box" id="news" hidden><span id="newstext"></span><progress id="newsbar" max="100" value="0"></progress></div>
<div class="box" id="zoom"><button id="zin" aria-label="Zoom in">+</button><button id="zout" aria-label="Zoom out">&minus;</button></div>
<div class="box" id="pop" hidden></div>
<dialog id="boxdlg">
  <h2>Where is your minimap?</h2>
  <p>Drag from one side of the minimap to the other so the circle sits on its edge, with the gold arrow in the middle. You only do this once.</p>
  <canvas id="shot" width="960" height="540"></canvas>
  <div style="display:flex;gap:8px;margin-top:12px"><button class="main" id="boxok">Looks right</button><button id="boxwhole">Show whole screen</button></div>
</dialog>

<script id="finder" type="text/plain">
/* Finds where the minimap picture sits on the big map. Runs beside the page so nothing stutters. */
let maps = {}, seen = new Map();
const OUT = 128;
let latest = -1; const asked = new Map();
onmessage = async e => {
  const q = e.data; if (q.n !== undefined) latest = q.n;
  try {
    if (q.do === 'map') { for (const k of seen.keys()) if (k.startsWith(q.id + '/')) seen.delete(k); for (const k of asked.keys()) if (k.startsWith(q.id + '/')) asked.delete(k); const pics = {}; for (const k in q.pics) pics[k] = pack(q.pics[k]); maps[q.id] = {...q, pics, blocks: new Set(q.blocks)}; return; }
    if (q.do === 'block') { const a = asked.get(q.id + '/' + q.b); if (a) a.ok(q.pics); return; }
    if (q.do === 'prep') { await overview(maps[q.id]); postMessage({done: 'prep', id: q.id}); return; }
    const t0 = performance.now(); let r;
    if (q.do === 'find') r = await find(q); else if (q.do === 'near') r = await around(q); else r = await track(q);
    postMessage({done: q.do, id: q.id, n: q.n, ms: performance.now() - t0, ...r});
  } catch (x) { postMessage({done: q.do, id: q.id, n: q.n, error: String(x && x.message || x)}); }
};
const pack = s => new Blob([Uint8Array.from(atob(s), c => c.charCodeAt(0))]);
const rest = q => new Promise(k => setTimeout(k)).then(() => { if (q.n !== latest) throw Error('stopped'); });
/* Close-up pictures come from the page in small groups, only where they are needed. */
function block(m, b) {
  const k = m.id + '/' + b; let a = asked.get(k); if (a) { asked.delete(k); asked.set(k, a); return a.got; }
  a = {}; a.got = new Promise(ok => { a.ok = p => { const o = {}; for (const i in p) o[i] = pack(p[i]); ok(o); }; }); asked.set(k, a); postMessage({need: b, id: m.id});
  if (asked.size > 48) asked.delete(asked.keys().next().value); return a.got;
}
const mpp = (m, z) => m.size / (256 << z);

async function tile(m, z, x, y) {
  const k = m.id + '/' + z + '/' + x + '/' + y; if (seen.has(k)) { const v = seen.get(k); seen.delete(k); seen.set(k, v); return v; }
  let s = m.pics[z + '/' + x + '/' + y], v = null;
  if (m.flat) {
    const e = z - m.coarse, n = 1 << e, b = (x >> e) + '-' + (y >> e); if (m.blocks.has(b)) {
      const big = Object.values(await block(m, b))[0]; if (big) { const w = 1024 / n, i = await createImageBitmap(big, (x & n - 1) * w, (y & n - 1) * w, w, w, {resizeWidth: 256, resizeHeight: 256, resizeQuality: 'medium'}), c = new OffscreenCanvas(256, 256).getContext('2d', {willReadFrequently: true}); c.drawImage(i, 0, 0); i.close(); const d = c.getImageData(0, 0, 256, 256).data; v = new Uint8Array(256 * 256 * 3); for (let i = 0, j = 0; i < d.length; i += 4) { v[j++] = d[i]; v[j++] = d[i + 1]; v[j++] = d[i + 2]; } }
    }
    seen.set(k, v); if (seen.size > 260) seen.delete(seen.keys().next().value); return v;
  }
  if (!s && z === m.fine && m.blocks.has((x >> 2) + '-' + (y >> 2))) s = (await block(m, (x >> 2) + '-' + (y >> 2)))[z + '/' + x + '/' + y];
  if (s) {
    const b = await createImageBitmap(s), c = new OffscreenCanvas(256, 256).getContext('2d', {willReadFrequently: true});
    c.drawImage(b, 0, 0, 256, 256); const d = c.getImageData(0, 0, 256, 256).data; v = new Uint8Array(256 * 256 * 3);
    for (let i = 0, j = 0; i < d.length; i += 4) { v[j++] = d[i]; v[j++] = d[i + 1]; v[j++] = d[i + 2]; }
  }
  seen.set(k, v); if (seen.size > 260) seen.delete(seen.keys().next().value); return v;
}
/* The minimap is see-through, so the scene behind tints it. Taking away the average of the surroundings leaves only the detail drawn on the map. */
const AREA = 12, FLOOR = .6, WIDTHS = [12], TRY = 60;
function detail(d, w, h, ch, b, ok) {
  const o = new Float32Array(w * h * ch), W = w + 1, sum = new Float64Array(W * (h + 1)), cnt = ok && new Int32Array(W * (h + 1));
  if (ok) for (let y = 0; y < h; y++) for (let x = 0, a = 0; x < w; x++) { a += ok[y * w + x]; cnt[(y + 1) * W + x + 1] = cnt[y * W + x + 1] + a; }
  for (let c = 0; c < ch; c++) {
    for (let y = 0; y < h; y++) for (let x = 0, a = 0; x < w; x++) { const i = y * w + x; if (!ok || ok[i]) a += d[i * ch + c]; sum[(y + 1) * W + x + 1] = sum[y * W + x + 1] + a; }
    for (let y = 0; y < h; y++) { const y0 = Math.max(0, y - b), y1 = Math.min(h, y + b + 1); for (let x = 0; x < w; x++) {
      const x0 = Math.max(0, x - b), x1 = Math.min(w, x + b + 1), A = y0 * W, B = y1 * W, n = ok ? cnt[B + x1] - cnt[B + x0] - cnt[A + x1] + cnt[A + x0] : (x1 - x0) * (y1 - y0);
      if (n) o[(y * w + x) * ch + c] = d[(y * w + x) * ch + c] - (sum[B + x1] - sum[B + x0] - sum[A + x1] + sum[A + x0]) / n;
    } }
  }
  return o;
}
/* A rectangle of map detail, three colours per pixel. */
async function cut(m, z, x0, y0, w, h) {
  const b = Math.max(2, Math.round(AREA / mpp(m, z))), a = await raw(m, z, x0 - b, y0 - b, w + 2 * b, h + 2 * b), f = detail(a.d, a.w, a.h, 3, b), o = new Float32Array(w * h * 3);
  for (let y = 0; y < h; y++) o.set(f.subarray(((y + b) * a.w + b) * 3, ((y + b) * a.w + b + w) * 3), y * w * 3);
  return {d: o, w, h, x0, y0};
}
async function raw(m, z, x0, y0, w, h) {
  const o = new Uint8Array(w * h * 3), n = 1 << z;
  for (let ty = Math.max(0, y0 >> 8); ty <= Math.min(n - 1, (y0 + h - 1) >> 8); ty++) for (let tx = Math.max(0, x0 >> 8); tx <= Math.min(n - 1, (x0 + w - 1) >> 8); tx++) {
    const t = await tile(m, z, tx, ty); if (!t) continue;
    const a = Math.max(x0, tx * 256), b = Math.min(x0 + w, tx * 256 + 256);
    for (let y = Math.max(y0, ty * 256); y < Math.min(y0 + h, ty * 256 + 256); y++) o.set(t.subarray(((y - ty * 256) * 256 + a - tx * 256) * 3, ((y - ty * 256) * 256 + b - tx * 256) * 3), ((y - y0) * w + a - x0) * 3);
  }
  return {d: o, w, h, x0, y0};
}
/* Icons, the arrow and the view cone are not part of the map art. Marks which picture dots stand out from their surroundings. */
let maskFor = null, mask = null;
function plain(pic) {
  if (maskFor === pic) return mask; maskFor = pic; const N = OUT * OUT, odd = new Uint8Array(N), lum = new Float32Array(N); mask = new Uint8Array(N).fill(1);
  for (let i = 0; i < N; i++) lum[i] = pic[i * 4] * .3 + pic[i * 4 + 1] * .6 + pic[i * 4 + 2] * .1;
  const med = l => { l.sort((a, b) => a - b); return l[l.length >> 1] || 0; }, G = 16, C = OUT / G;
  for (let gy = 0; gy < C; gy++) for (let gx = 0; gx < C; gx++) {
    const l = [[], [], []]; for (let y = Math.max(0, gy * G - 16); y < Math.min(OUT, gy * G + 32); y += 2) for (let x = Math.max(0, gx * G - 16); x < Math.min(OUT, gx * G + 32); x += 2) if (Math.hypot(x - 63.5, y - 63.5) < 58) for (let c = 0; c < 3; c++) l[c].push(pic[(y * OUT + x) * 4 + c]);
    const m = l.map(med), dv = l.map((a, c) => Math.max(5, med(a.map(v => Math.abs(v - m[c]))) * 1.48) * 3.2);
    for (let y = gy * G; y < gy * G + G; y++) for (let x = gx * G; x < gx * G + G; x++) { const i = (y * OUT + x) * 4; if (Math.abs(pic[i] - m[0]) > dv[0] || Math.abs(pic[i + 1] - m[1]) > dv[1] || Math.abs(pic[i + 2] - m[2]) > dv[2]) odd[y * OUT + x] = 1; }
  }
  /* Thin dark lines belong to the map, so only solid blobs are dropped. */
  for (let y = 2; y < OUT - 2; y++) for (let x = 2; x < OUT - 2; x++) { let s = 0; for (let v = -1; v <= 1; v++) for (let u = -1; u <= 1; u++) s += odd[(y + v) * OUT + x + u]; if (s >= 8) for (let v = -3; v <= 3; v++) for (let u = -3; u <= 3; u++) { const j = (y + v) * OUT + x + u; if (j >= 0 && j < N) mask[j] = 0; } }
  let left = 0; for (const v of mask) left += v; if (left < N * .45) mask.fill(1); return mask;
}
let flatFor = null, flat = {};
function flatten(pic, area) {
  if (flatFor !== pic) flat = {}; if (flat[area]) return flat[area]; const ok = Uint8Array.from(plain(pic)), rgb = new Uint8Array(OUT * OUT * 3); flatFor = pic;
  for (let y = 0; y < OUT; y++) for (let x = 0; x < OUT; x++) { const i = y * OUT + x, q = Math.hypot(x - 63.5, y - 63.5); if (q > 61 || q < 10) ok[i] = 0; for (let c = 0; c < 3; c++) rgb[i * 3 + c] = pic[i * 4 + c]; }
  return flat[area] = detail(rgb, OUT, OUT, 3, Math.round(area / 1.25), ok);
}
/* Picks points inside the minimap ring, skipping the arrow in the middle and the rim. */
function points(pic, dia, scale, count, area = AREA) {
  const ok = plain(pic), art = flatten(pic, area), R = dia / 2 / scale, all = [], step = Math.max(1, Math.sqrt(Math.PI * R * R * .8 / count));
  for (let y = -R; y <= R; y += step) for (let x = -R; x <= R; x += step) { const a = Math.round(x), b = Math.round(y), r = Math.hypot(a, b) / R; if (r > .16 && r < .88 && ok[Math.round((b / R + 1) * OUT / 2 - .5) * OUT + Math.round((a / R + 1) * OUT / 2 - .5)]) all.push([a, b]); }
  const n = all.length, dx = new Int32Array(n), dy = new Int32Array(n), v = new Float32Array(n * 3), box = Math.max(0, Math.round(OUT / (2 * R) / 2 - .5));
  all.forEach(([a, b], i) => {
    dx[i] = a; dy[i] = b; const cx = Math.round((a / R + 1) * OUT / 2 - .5), cy = Math.round((b / R + 1) * OUT / 2 - .5); let s0 = 0, s1 = 0, s2 = 0, c = 0;
    for (let y = cy - box; y <= cy + box; y++) for (let x = cx - box; x <= cx + box; x++) { const j = (Math.min(OUT - 1, Math.max(0, y)) * OUT + Math.min(OUT - 1, Math.max(0, x))) * 3; s0 += art[j]; s1 += art[j + 1]; s2 += art[j + 2]; c++; }
    v[i * 3] = s0 / c; v[i * 3 + 1] = s1 / c; v[i * 3 + 2] = s2 / c;
  });
  let en = 0; for (let c = 0; c < 3; c++) { let s = 0; for (let i = 0; i < n; i++) s += v[i * 3 + c]; s /= n; for (let i = 0; i < n; i++) { v[i * 3 + c] -= s; en += v[i * 3 + c] ** 2; } }
  return {n, dx, dy, v, en, R};
}
/* How alike the minimap and one spot are: 1 is perfect, 0 is unrelated. */
function like(p, im, cx, cy) {
  const {d, w, h} = im; let a0 = 0, a1 = 0, a2 = 0, sq = 0, dot = 0;
  for (let i = 0; i < p.n; i++) {
    const x = cx + p.dx[i], y = cy + p.dy[i]; let r = 0, g = 0, b = 0;
    if (x >= 0 && y >= 0 && x < w && y < h) { const j = (y * w + x) * 3; r = d[j]; g = d[j + 1]; b = d[j + 2]; }
    a0 += r; a1 += g; a2 += b; sq += r * r + g * g + b * b; dot += r * p.v[i * 3] + g * p.v[i * 3 + 1] + b * p.v[i * 3 + 2];
  }
  const e = sq - (a0 * a0 + a1 * a1 + a2 * a2) / p.n; return e < p.n * FLOOR || p.en < 1 ? 0 : dot / Math.sqrt(e * p.en);
}
/* The same score after setting aside the fifth of points that fit worst, such as leftover icons. */
function likeMost(p, im, cx, cy) {
  const n = p.n, {d, w, h} = im, a = new Float32Array(n * 3), res = new Float32Array(n); let mb = [0, 0, 0], sq = 0, dot = 0;
  for (let i = 0; i < n; i++) { const x = cx + p.dx[i], y = cy + p.dy[i]; if (x >= 0 && y >= 0 && x < w && y < h) for (let c = 0; c < 3; c++) { a[i * 3 + c] = d[(y * w + x) * 3 + c]; mb[c] += a[i * 3 + c]; } }
  mb = mb.map(v => v / n); for (let i = 0; i < n * 3; i++) { const v = a[i] - mb[i % 3]; sq += v * v; dot += v * p.v[i]; }
  if (sq < n * FLOOR || dot <= 0) return 0; const g = dot / sq;
  for (let i = 0; i < n; i++) { let r = 0; for (let c = 0; c < 3; c++) r += (p.v[i * 3 + c] - g * (a[i * 3 + c] - mb[c])) ** 2; res[i] = r; }
  const lim = Float32Array.from(res).sort()[Math.floor(n * .8)]; let k = 0, ma = [0, 0, 0], mc = [0, 0, 0];
  for (let i = 0; i < n; i++) if (res[i] <= lim) { k++; for (let c = 0; c < 3; c++) { ma[c] += a[i * 3 + c]; mc[c] += p.v[i * 3 + c]; } }
  let ea = 0, ev = 0, av = 0; for (let i = 0; i < n; i++) if (res[i] <= lim) for (let c = 0; c < 3; c++) { const u = a[i * 3 + c] - ma[c] / k, v = p.v[i * 3 + c] - mc[c] / k; ea += u * u; ev += v * v; av += u * v; }
  return ea < k * FLOOR || ev < 1 ? 0 : av / Math.sqrt(ea * ev);
}
/* The game's minimap covers about 160 m from side to side. The circle is drawn by hand, so sizes close to that are tried first and the full range only if they fail. */
const USUAL = [136, 144, 152, 160, 168, 178, 188], DIAS = []; for (let d = 90; d < 460; d *= 1.11) DIAS.push(d);

async function best(m, pic, x, y, reach, dias, z) {
  const k = mpp(m, z), cx = Math.round(x / k), cy = Math.round(y / k), r = Math.ceil(reach / k), pad = Math.ceil(Math.max(...dias) / 2 / k) + 2, x0 = cx - r - pad, y0 = cy - r - pad;
  const im = await cut(m, z, x0, y0, (r + pad) * 2 + 1, (r + pad) * 2 + 1); let top = {s: -1};
  for (const dia of dias) {
    const p = points(pic, dia, k, 500), step = r > 6 ? 2 : 1; let b = {s: -1};
    for (let v = -r; v <= r; v += step) for (let u = -r; u <= r; u += step) { const s = like(p, im, u + r + pad, v + r + pad); if (s > b.s) b = {s, u, v}; }
    if (step > 1) { const c = b; for (let v = c.v - 1; v <= c.v + 1; v++) for (let u = c.u - 1; u <= c.u + 1; u++) { const s = like(p, im, u + r + pad, v + r + pad); if (s > b.s) b = {s, u, v}; } }
    const sc = likeMost(p, im, b.u + r + pad, b.v + r + pad);
    if (sc > top.s) {
      const f = (a, c, d) => { const q = a - 2 * c + d; return q < 0 ? Math.max(-.5, Math.min(.5, (a - d) / (2 * q))) : 0; }, A = (u, v) => like(p, im, u + r + pad, v + r + pad);
      top = {s: sc, dia, x: (cx + b.u + f(A(b.u - 1, b.v), b.s, A(b.u + 1, b.v)) + .5) * k, y: (cy + b.v + f(A(b.u, b.v - 1), b.s, A(b.u, b.v + 1)) + .5) * k};
    }
  }
  return top;
}
const sizes = q => q.all ? DIAS : q.std ? [160] : q.hand ? USUAL : [150, 160, 170];
const track = q => { const d = q.dia; return best(maps[q.id], q.pic, q.x, q.y, q.reach, q.wide ? [d * .94, d, d * 1.06] : [d], maps[q.id].fine); };
async function around(q) { if (q.dia) return best(maps[q.id], q.pic, q.x, q.y, 8, [q.dia * .97, q.dia, q.dia * 1.03], maps[q.id].fine); const m = maps[q.id], c = await best(m, q.pic, q.x, q.y, 130, sizes(q), m.fine); return best(m, q.pic, c.x, c.y, 6, [c.dia * .97, c.dia, c.dia * 1.03], m.fine); }

/* A small grey copy of a whole region, made once and kept. */
function overview(m) { return m.small = m.small || shrink(m); }
async function shrink(m) {
  const z = m.coarse, k = mpp(m, z), n = 256 << z, H = n >> 1, grey = new Uint8Array(H * H), full = new Uint8Array((1 << z) * (1 << z));
  for (let ty = 0; ty < 1 << z; ty++) for (let tx = 0; tx < 1 << z; tx++) {
    const t = await tile(m, z, tx, ty); if (!t) continue; full[(ty << z) + tx] = 1;
    for (let y = 0; y < 128; y++) for (let x = 0; x < 128; x++) { let s = 0; for (const o of [0, 3, 768, 771]) { const j = (y * 2 * 256 + x * 2) * 3 + o; s += t[j] * 3 + t[j + 1] * 6 + t[j + 2]; } grey[(ty * 128 + y) * H + tx * 128 + x] = s / 40; }
  }
  const views = WIDTHS.map(area => { const f = detail(grey, H, H, 1, Math.max(2, Math.round(area / k / 2))), g = new Int16Array(H * H); for (let i = 0; i < g.length; i++) g[i] = Math.round(f[i] * 32); return {g, area}; }); return {views, full};
}
/* Looks over a whole region: a quick pass in grey, then a careful look at the best spots. */
async function find(q) {
  const m = maps[q.id], z = m.coarse, k = mpp(m, z), H = 128 << z, {views, full} = await overview(m); await rest(q);
  const hk = k * 2, sample = (dia, count) => views.map(({g, area}) => {
    const p = points(q.pic, dia, hk, count, area), N = p.n, t = new Float32Array(N), off = new Int32Array(N); let mean = 0, en = 0;
    for (let i = 0; i < N; i++) { t[i] = p.v[i * 3] * .3 + p.v[i * 3 + 1] * .6 + p.v[i * 3 + 2] * .1; mean += t[i]; off[i] = p.dy[i] * H + p.dx[i]; }
    for (let i = 0; i < N; i++) { t[i] -= mean / N; en += t[i] * t[i]; } return {g, t, off, N, en, e: Math.ceil(p.R) + 2};
  });
  /* How well one spot fits. */
  const fit = (list, o) => { let sum = 0; for (const {g, t, off, N, en} of list) { let a = 0, sq = 0, dot = 0; for (let i = 0; i < N; i++) { const v = g[o + off[i]]; a += v; sq += v * v; dot += v * t[i]; } const va = sq - a * a / N; if (va > N * 307 && en > N * .05) sum += dot / Math.sqrt(va * en); } return sum / list.length; };
  let first = [];
  for (const dia of q.dia ? [q.dia] : sizes(q)) {
    /* Quick look everywhere with few points, then every promising cell again with all of them. */
    await rest(q); const few = sample(dia, 110), all = sample(dia, 1e4), cell = 8, cw = Math.ceil(H / cell); let spots = new Set();
    for (const {g, t, off, N, en, e} of few) {
      if (en < N * .05) continue; const bs = new Float32Array(cw * cw), bp = new Int32Array(cw * cw);
      for (let y = e; y < H - e; y++) for (let x = e; x < H - e; x++) {
        if (!full[((y >> 7) << z) + (x >> 7)]) { x |= 127; continue; }
        const o = y * H + x; let a = 0, sq = 0, dot = 0; for (let i = 0; i < N; i++) { const v = g[o + off[i]]; a += v; sq += v * v; dot += v * t[i]; }
        const va = sq - a * a / N; if (va < N * 307 || dot <= 0) continue; const s = dot / Math.sqrt(va * en), c = (y / cell | 0) * cw + (x / cell | 0); if (s > bs[c]) { bs[c] = s; bp[c] = o; }
      }
      for (let c = 0; c < bs.length; c++) if (bs[c] > .12) spots.add(bp[c]); await rest(q);
    }
    let l = [...spots].map(o => [fit(all, o), o]).sort((a, b) => b[0] - a[0]).slice(0, 2500);
    l = l.map(([s, o]) => { for (let v = -1; v <= 1; v++) for (let u = -1; u <= 1; u++) { const n = fit(all, o + v * H + u); if (n > s) { s = n; l.b = o + v * H + u; } } const at = l.b || o; l.b = 0; return [s, at]; }).sort((a, b) => b[0] - a[0]);
    const kept = []; for (const [s, o] of l) { const x = (o % H + .5) * hk, y = ((o / H | 0) + .5) * hk; if (!kept.some(h => Math.abs(h.x - x) + Math.abs(h.y - y) < hk * 2.5)) kept.push({s, dia, x, y}); if (kept.length >= TRY) break; }
    first.push(...kept);
  }
  first = first.sort((a, b) => b.s - a.s).slice(0, TRY);
  let good = [];
  let turn = 0; for (const h of first) { if (++turn % 15 === 0) await rest(q); const r = await best(m, q.pic, h.x, h.y, hk * 2, [h.dia * .95, h.dia, h.dia * 1.05], z); if (r.s > .3) good.push(r); }
  good.sort((a, b) => b.s - a.s); const apart = []; for (const r of good) { if (!apart.some(a => Math.hypot(a.x - r.x, a.y - r.y) < 40)) apart.push(r); if (apart.length > 5) break; }
  const fin = []; for (const r of apart) fin.push(await best(m, q.pic, r.x, r.y, k * 3, [r.dia * .96, r.dia, r.dia * 1.04], m.fine));
  fin.sort((a, b) => b.s - a.s); const w = fin[0] || {s: 0}; return {...w, next: fin[1] ? fin[1].s : 0};
}
</script>
<script>
"use strict";
const APP = 8;
const $ = id => document.getElementById(id);
const load = (k, d) => { try { const v = JSON.parse(localStorage.getItem(k)); return v === null ? d : v; } catch (e) { return d; } };
const save = (k, v) => { try { localStorage.setItem(k, JSON.stringify(v)); } catch (e) { say('Your browser could not save that change. Use Back up in Progress.', 'bad'); } };
function say(t, c) { $('status').textContent = t; $('status').className = c || ''; }

const GROUPS = [['travel', 'Travel'], ['chests', 'Chests'], ['collect', 'Collectibles'], ['materials', 'Materials'], ['enemies', 'Enemies'], ['bosses', 'Challenges'], ['quests', 'Quests & other']];
const TICK = {chests: 1, collect: 1};
let MAP = null, REG = [], types = [], markers = [];
let got = new Set(load('wuwa-got', [])), pins = load('wuwa-pins', []), on = load('wuwa-on', null);
let looksLike = Object.assign({arrow: '#6fd3a0'}, load('wuwa-look', {}));
let opt = Object.assign({follow: true, guide: true, hide: false, auto: false}, load('wuwa-opt', {}));
let group = 'chests', view = {x: 0, y: 0, s: 1}, dirty = true, popped = null;
let me = null, heading = 0, seenAt = 0, near = null;

/* ---------- Marker data. Read as text, never run as code. ---------- */
function readData(src) {
  let p = 0; const env = {};
  const ws = () => { while (/\s/.test(src[p] || '')) p++; };
  const need = c => { ws(); if (src[p] !== c) throw Error('Expected ' + c + ' at ' + p); p++; };
  const word = () => { const m = /^[\w$]+/.exec(src.slice(p, p + 80)); if (!m) return ''; p += m[0].length; return m[0]; };
  function str() {
    const q = src[p++]; let o = '';
    for (;;) {
      if (p >= src.length) throw Error('Unclosed text');
      const c = src[p++];
      if (c === q) return o;
      if (c !== '\\') { o += c; continue; }
      const e = src[p++];
      if (e === 'u') { if (src[p] === '{') { const z = src.indexOf('}', p); o += String.fromCodePoint(parseInt(src.slice(p + 1, z), 16)); p = z + 1; } else { o += String.fromCharCode(parseInt(src.substr(p, 4), 16)); p += 4; } }
      else if (e === 'x') { o += String.fromCharCode(parseInt(src.substr(p, 2), 16)); p += 2; }
      else if (e !== '\n') o += ({n: '\n', r: '\r', t: '\t', b: '\b', f: '\f', v: '\v', 0: '\0'})[e] ?? e;
    }
  }
  function val() {
    ws(); const c = src[p];
    if (c === '{') {
      p++; const o = Object.create(null); ws();
      while (src[p] !== '}') { const k = /["'`]/.test(src[p]) ? str() : word(); need(':'); o[k] = val(); ws(); if (src[p] === ',') { p++; ws(); } else if (src[p] !== '}') throw Error('Bad object at ' + p); }
      p++; return o;
    }
    if (c === '[') {
      p++; const a = []; ws();
      while (src[p] !== ']') { a.push(val()); ws(); if (src[p] === ',') { p++; ws(); } else if (src[p] !== ']') throw Error('Bad list at ' + p); }
      p++; return a;
    }
    if (c === '"' || c === "'" || c === '`') return str();
    if (c === '!') { p++; return !val(); }
    const n = /^[-+]?(?:\d+\.?\d*|\.\d+)(?:e[-+]?\d+)?/i.exec(src.slice(p, p + 40));
    if (n) { p += n[0].length; return +n[0]; }
    const w = word();
    if (w === 'true') return true; if (w === 'false') return false; if (w === 'null') return null;
    if (w === 'undefined') return undefined; if (w === 'void') { val(); return undefined; }
    if (w === 'JSON') { need('.'); word(); need('('); const t = val(); need(')'); return JSON.parse(t); }
    if (w && w in env) return env[w];
    throw Error('Unexpected data at ' + p);
  }
  for (;;) {
    ws(); if (p >= src.length) break;
    if (src[p] === ';') { p++; continue; }
    const w = word();
    if (w === 'export') {
      const rest = src.slice(p), m = /([\w$]+)\s+as\s+default/.exec(rest);
      if (m) return env[m[1]];
      if (/^\s*default/.test(rest)) { ws(); word(); return val(); }
      throw Error('No marker list found');
    }
    if (!/^(const|let|var)$/.test(w)) throw Error('Unexpected data at ' + p);
    do { ws(); const k = word(); ws(); if (src[p] === '=') { p++; env[k] = val(); } ws(); } while (src[p] === ',' && ++p);
  }
  throw Error('No marker list found');
}

function groupOf(e, main) {
  const t = String(e.MarkTitle).toLowerCase(), ty = String(e.Type || ''), pic = String(e.UnlockMarkPic || '');
  if (/resonance (beacon|nexus)|flight point|gondola/.test(t)) return 'travel';
  if (/supply chest|tidal heritage/.test(t)) return 'chests';
  if (/casket|windchim|mutterfly|musicfly|blobfly|frostbug|viewpoint|treasure/.test(t)) return 'collect';
  if (/forgery|tacet field|hologram|simulation|overdash|anomaly|tower of/.test(t) || ty === '99' || ty === '9' || e.Cost === 4 || /IconRedMonster/i.test(pic)) return 'bosses';
  if (e.Group) return e.Group;
  if (e.Monster || /IconMonsterHead/i.test(pic) || /^6[24]00/.test(ty) || /^(exile|fractsidus)/.test(t)) return 'enemies';
  return main ? 'quests' : 'materials';
}
/* Marker pictures, made small once so the map stays quick. */
const pics = new Map();
function picOf(e, d) { const n = String(e.UnlockMarkPic || ''); return /^[\w.-]+\.png$/.test(n) ? 'data/icons/' + n : e.Icon && d.icons ? d.icons + '/' + e.Icon : ''; }
function picture(src) {
  if (!src) return null; let p = pics.get(src); if (p) return p.c || null; pics.set(src, p = {});
  const i = new Image(); i.onload = () => { const c = document.createElement('canvas'), k = 96 / Math.max(i.naturalWidth, i.naturalHeight); c.width = c.height = 96; const x = c.getContext('2d'); x.imageSmoothingQuality = 'high'; x.arc(48, 48, 54, 0, 7); x.clip(); x.drawImage(i, 48 - i.naturalWidth * k / 2, 48 - i.naturalHeight * k / 2, i.naturalWidth * k, i.naturalHeight * k); p.c = c; dirty = miniDirty = true; clearTimeout(picture.t); picture.t = setTimeout(refresh, 150); };
  i.src = src; return null;
}
function colorOf(name) {
  const n = name.toLowerCase();
  if (/premium|gold/.test(n)) return '#f2c14e'; if (/advanced|purple/.test(n)) return '#c98bf0';
  if (/standard|blue|green/.test(n)) return '#5fcfd6'; if (/basic|scattered/.test(n)) return '#d5dbe3';
  if (/nexus/.test(n)) return '#7fc8ff'; if (/beacon/.test(n)) return '#a9dcff';
  let h = 0; for (const c of n) h = (h * 31 + c.charCodeAt(0)) >>> 0;
  return 'hsl(' + h % 360 + ' 62% 70%)';
}

window.WUWA_REGIONS = l => { REG = l; };
const waiting = {}, sets = {};
/* Pulls in one of the files WuWa Map downloaded. */
function pull(src, key) {
  return new Promise((ok, no) => { waiting[key] = ok; const e = document.createElement('script'); e.src = src; e.onload = () => { e.remove(); setTimeout(() => no(Error('A map file could not be read. Open WuWa Map again to repair it.')), 50); }; e.onerror = () => { e.remove(); no(Error('A map file is missing. Open WuWa Map again to repair it.')); }; document.head.append(e); });
}
window.WUWA_MARKERS = (id, b64) => waiting['m' + id](b64);
window.WUWA_LOOK = (id, part, pics) => waiting['l' + id + part](pics);
const utf = b => new TextDecoder().decode(Uint8Array.from(atob(b), c => c.charCodeAt(0)));
/* The official map is in Chinese. Names come from wuthering.gg by icon, or from this list. */
const EN = {CS_01: 'Resonance Nexus', CS_02: 'Resonance Beacon', qzx_01: 'Supply Chest (Basic)', qzx_02: 'Supply Chest (Standard)', qzx_03: 'Supply Chest (Advanced)', qzx_04: 'Supply Chest (Premium)', sx: 'Sonance Casket', sx_lgn: 'Sonance Casket: Ragunna', sx_qq: 'Sonance Casket: Septimont', cx_01: 'Tidal Heritage (Green)', cx_02: 'Tidal Heritage (Purple)', cx_03: 'Tidal Heritage (Golden)', gjd: 'Viewpoint', xsd: 'Mutterfly', fsc: 'Frostbug', Play_12: 'Windchimer', FCRK: 'Cave Entrance', YMRK: 'Hidden Entrance', MT: 'Dock', cbd: 'Treasure Spot', GDLZT: 'Gondola Platform', hcjs: 'Boat Race', fyjs: 'Wing Race', 49: 'Race Challenge', 46: 'Hot Spring', Play_10: 'Tactical Hologram', Play_06: 'Tower of Adversity', Play_01: 'Simulation Training', IconMap_WYQ: 'Tacet Field', myjl: 'Nightmare Nest'};
let picNames = {};
function official(o) {
  const all = JSON.parse(utf(o.position)), info = {}, more = []; const walk = l => (l || []).forEach(c => { if (c.tableName) info[c.id] = c; walk(c.children); }); try { walk(JSON.parse(utf(o.catalog))); } catch (e) {}
  for (const t of all) {
    const spots = (t.location || []).filter(l => l.countryId === o.country).map(l => [l.x * 100, l.y * 100]); if (!spots.length) continue;
    const id = String(t.id).replace(/\u00b7/g, '_'), c = info[t.id] || {}, table = c.tableName || '',
      group = /\u6536\u96c6/.test(table) ? 'collect' : /\u91c7\u96c6/.test(table) ? 'materials' : /\u654c\u4eba/.test(table) ? 'enemies' : /BOSS|\u5f3a\u654c|\u6311\u6218/.test(table) ? 'bosses' : 'quests', name = EN[id] || picNames[id] || 'New ' + {collect: 'collectible', materials: 'material', enemies: 'enemy', bosses: 'challenge', quests: 'place'}[group] + ' (' + id.replace(/[^\w-]/g, '') + ')';
    more.push({MarkTitle: name, Key: id, Group: group, Icon: t.icon ? String(t.icon).replace(/^\/+/, '') : '', UnlockMarkPic: picNames[id] ? id + '.png' : '', Locations: spots});
  }
  return {main: [], more};
}
function build(d, b64) {
  const src = typeof b64 === 'string' ? utf(b64) : '', by = new Map(), ids = new Set(); let o = null; try { o = src ? readData(src) : typeof b64 === 'object' ? official(b64) : null; } catch (e) { console.warn(d.id, e); }
  const add = (e, main) => {
    const name = String(e.MarkTitle || '').trim(); if (!name) return;
    const pts = [], one = l => { if (l && isFinite(l[0]) && isFinite(l[1])) pts.push([+l[0], +l[1]]); };
    if (Array.isArray(e.Location)) one(e.Location);
    if (Array.isArray(e.Locations)) e.Locations.forEach(one);
    if (!pts.length) return;
    let t = by.get(name);
    if (!t) by.set(name, t = {name, group: groupOf(e, main), color: colorOf(name), list: [], pic: picOf(e, d)});
    for (const [rx, ry] of pts) {
      const id = d.id + ':' + (e.Key || name) + ':' + Math.round(rx / 100) + ':' + Math.round(ry / 100);
      if (ids.has(id)) continue; ids.add(id);
      t.list.push({id, type: t, x: d.startX + (rx - d.xOff) / 1e4, y: d.startY + (ry - d.yOff) / 1e4});
    }
  };
  if (!o) return []; (o.main || []).forEach(e => add(e, true)); (o.more || []).forEach(e => add(e, false));
  const ts = [...by.values()].sort((a, b) => a.name.localeCompare(b.name));
  return ts;
}
async function learnNames() {
  const r = REG.find(r => !r.flat); if (!r) return;
  try { const o = readData(utf(await pull('data/' + r.id + '/markers.js?' + r.stamp, 'm' + r.id))); [...(o.main || []), ...(o.more || [])].forEach(e => { const n = String(e.UnlockMarkPic || '').replace(/\.png$/, ''); if (n && !picNames[n]) picNames[n] = String(e.MarkTitle); }); if (Object.keys(picNames).length) for (const q of REG) if (q.flat) delete sets[q.id]; } catch (e) {}
}
/* Shows a region. Pins and progress belong to the region they were made in. */
async function go(id, at) {
  const d = REG.find(r => r.id === id); if (!d) return;
  if (d.flat && !Object.keys(picNames).length) await learnNames();
  if (!sets[id]) sets[id] = build(d, await pull('data/' + id + '/markers.js?' + d.stamp, 'm' + id));
  if (popped) close();
  MAP = d; types = sets[id]; markers = types.flatMap(t => t.list); tiles.clear();
  if (!on) on = new Set(types.filter(starter).map(t => t.name));
  else for (const t of types) if (!known.has(t.name) && starter(t)) on.add(t.name);
  types.forEach(t => known.add(t.name)); save('wuwa-known', [...known]); save('wuwa-on', [...on]);
  $('where').value = id; save('wuwa-region', id); me = near = null; panned = false;
  if (at) arrive(at); else home();
  refresh();
}
const starter = t => t.group === 'travel' || t.group === 'chests' || /casket/i.test(t.name);
let known = new Set(load('wuwa-known', []));

/* ---------- Drawing ---------- */
function glyph(c, g, x, y, r, color, done, pic) {
  const p = picture(pic); if (p) {
    c.globalAlpha = done ? .35 : 1; c.beginPath(); c.arc(x, y, r, 0, 7); c.fillStyle = '#1b2230'; c.fill(); c.lineWidth = Math.max(1.2, r * .13); c.strokeStyle = color; c.stroke();
    const k = r * .86; c.drawImage(p, x - k, y - k, k * 2, k * 2); c.globalAlpha = 1; return;
  }
  c.globalAlpha = done ? .35 : 1;
  c.beginPath(); c.arc(x, y, r, 0, 7); c.fillStyle = '#0c121c'; c.fill(); c.lineWidth = Math.max(1.2, r * .13); c.strokeStyle = color; c.stroke();
  c.fillStyle = color; c.beginPath(); const k = r * .52, P = (...a) => { a.forEach((q, i) => c[i ? 'lineTo' : 'moveTo'](x + q[0] * k, y + q[1] * k)); c.closePath(); };
  if (g === 'travel') P([0, -1.25], [.7, 0], [0, 1.25], [-.7, 0]);
  else if (g === 'chests') { c.rect(x - k, y - k * .75, k * 2, k * .6); c.rect(x - k, y, k * 2, k * .8); }
  else if (g === 'collect') P([0, -1.2], [.3, -.3], [1.2, 0], [.3, .3], [0, 1.2], [-.3, .3], [-1.2, 0], [-.3, -.3]);
  else if (g === 'materials') { c.moveTo(x - k, y + k); c.quadraticCurveTo(x - k, y - k, x + k, y - k); c.quadraticCurveTo(x + k, y + k, x - k, y + k); }
  else if (g === 'enemies') P([-1, -.8], [1, -.8], [0, 1.1]);
  else if (g === 'bosses') { P([-1, -.9], [-.3, -.4], [0, -1.1], [.3, -.4], [1, -.9], [.8, .9], [-.8, .9]); }
  else if (g === 'pin') { c.arc(x, y - k * .25, k * .75, 0, 7); }
  else { c.rect(x - k * .22, y - k, k * .44, k * 1.2); c.rect(x - k * .22, y + k * .5, k * .44, k * .44); }
  c.fill(); c.globalAlpha = 1;
}
const tiles = new Map();
function tile(z, x, y) {
  const n = 1 << z; if (x < 0 || y < 0 || x >= n || y >= n) return null;
  const k = z + '/' + x + '/' + y; let t = tiles.get(k);
  if (!t) { t = new Image(); t.onload = () => { t.good = true; dirty = miniDirty = true; }; t.src = 'data/' + MAP.id + '/tiles/' + k + '.png'; tiles.set(k, t); }
  return t.good ? t : null;
}
/* Large pictures: a small copy of each is kept, the full ones only near you. */
const small = new Map(), big = new Map();
function sheet(x, y, close) {
  if (!MAP.blocks.includes(x + '-' + y)) return null; const k = MAP.id + '/' + x + '/' + y, b = big.get(k); let t = small.get(k);
  if (b) { big.delete(k); big.set(k, b); if (close) return b; }
  if (!t || close && !b && !t.busy) { if (!t) small.set(k, t = {}); if (!t.busy) { t.busy = true; const i = new Image(); i.onload = () => { t.busy = false; if (!t.c) { t.c = document.createElement('canvas'); t.c.width = t.c.height = 256; const g = t.c.getContext('2d'); g.imageSmoothingQuality = 'high'; g.drawImage(i, 0, 0, 256, 256); } if (close) { big.set(k, i); if (big.size > 16) big.delete(big.keys().next().value); } dirty = miniDirty = true; }; i.src = 'data/' + MAP.id + '/tiles/' + MAP.coarse + '/' + x + '/' + y + '.png'; } }
  return t.c || null;
}
function shown() {
  return types.filter(t => on.has(t.name));
}
/* Draws the map into any canvas; the main map and miniplayer share it. */
function paint(c, w, h, v, small) {
  c.fillStyle = '#070a10'; c.fillRect(0, 0, w, h);
  const X = u => (u - v.x) * v.s + w / 2, Y = u => (u - v.y) * v.s + h / 2;
  const u0 = v.x - w / 2 / v.s, u1 = v.x + w / 2 / v.s, w0 = v.y - h / 2 / v.s, w1 = v.y + h / 2 / v.s;
  const want = Math.max(MAP.minZoom, Math.min(MAP.maxZoom, Math.ceil(Math.log2(v.s * MAP.size / 256) - .3)));
  c.imageSmoothingEnabled = true;
  if (MAP.flat) { const sp = 850; for (let tx = Math.max(0, Math.floor(u0 / sp)); tx <= Math.min((1 << MAP.coarse) - 1, u1 / sp); tx++) for (let ty = Math.max(0, Math.floor(w0 / sp)); ty <= Math.min((1 << MAP.coarse) - 1, w1 / sp); ty++) { const t = sheet(tx, ty, v.s * sp > 330); if (t) { const a = Math.floor(X(tx * sp)), b = Math.floor(Y(ty * sp)); c.drawImage(t, a, b, Math.ceil(X((tx + 1) * sp)) - a, Math.ceil(Y((ty + 1) * sp)) - b); } } }
  else for (let z = MAP.minZoom; z <= want; z++) {
    if (z < want && z !== MAP.minZoom && z < want - 1) continue;
    const sp = MAP.size / (1 << z);
    for (let tx = Math.max(0, Math.floor(u0 / sp)); tx <= u1 / sp; tx++) for (let ty = Math.max(0, Math.floor(w0 / sp)); ty <= w1 / sp; ty++) {
      const t = tile(z, tx, ty); if (t) { const a = Math.floor(X(tx * sp)), b = Math.floor(Y(ty * sp)); c.drawImage(t, a, b, Math.ceil(X((tx + 1) * sp)) - a, Math.ceil(Y((ty + 1) * sp)) - b); }
    }
  }
  const r = small ? 13 : Math.max(7, Math.min(17, 9 + v.s * 6)), hits = [], pad = r * 2 / v.s;
  for (const t of shown()) for (const m of t.list) {
    if (m.x < u0 - pad || m.x > u1 + pad || m.y < w0 - pad || m.y > w1 + pad) continue;
    const done = got.has(m.id); if (done && opt.hide) continue;
    hits.push({m, done});
  }
  hits.sort((a, b) => b.done - a.done || (a.m.type.group === 'travel') - (b.m.type.group === 'travel'));
  for (const q of hits) {
    q.px = X(q.m.x); q.py = Y(q.m.y); glyph(c, q.m.type.group, q.px, q.py, r, q.m.type.color, q.done, q.m.type.pic);
  }
  for (const p of pins) { if ((p.r || 'huanglong') !== MAP.id) continue; const px = X(p.x), py = Y(p.y); if (px < -40 || py < -20 || px > w + 40 || py > h + 20) continue; glyph(c, 'pin', px, py, r, '#ff9f7a'); label(c, p.name, px, py + r + 13); hits.push({pin: p, px, py}); }
  if (me) {
    const a = X(me.x), b = Y(me.y), old = performance.now() - seenAt > 3000;
    if (opt.guide && near) { c.strokeStyle = '#ff2d2d'; c.lineWidth = 3; c.setLineDash([7, 6]); c.beginPath(); c.moveTo(a, b); c.lineTo(X(near.x), Y(near.y)); c.stroke(); c.setLineDash([]); }
    c.save(); c.translate(a, b); c.rotate(heading); c.beginPath(); c.moveTo(15, 0); c.lineTo(-10, 10); c.lineTo(-5, 0); c.lineTo(-10, -10); c.closePath();
    c.fillStyle = old ? '#8b96a5' : looksLike.arrow; c.strokeStyle = '#06120c'; c.lineWidth = 3; c.stroke(); c.fill(); c.restore();
  }
  return hits;
}
function label(c, s, x, y) { c.font = '600 12px "Segoe UI",sans-serif'; c.textAlign = 'center'; c.lineWidth = 3; c.strokeStyle = '#000'; c.strokeText(s, x, y); c.fillStyle = '#fff'; c.fillText(s, x, y); c.textAlign = 'left'; }

const map = $('map'), mctx = map.getContext('2d'); let hits = [];
function fit(c, win) { const d = win.devicePixelRatio || 1, w = c.clientWidth, h = c.clientHeight; if (c.width !== Math.round(w * d) || c.height !== Math.round(h * d)) { c.width = Math.round(w * d); c.height = Math.round(h * d); } c.getContext('2d').setTransform(d, 0, 0, d, 0, 0); return [w, h]; }
function frame() { if (dirty && MAP) { dirty = false; const [w, h] = fit(map, window); hits = paint(mctx, w, h, view, false); if (popped) place(); } requestAnimationFrame(frame); }
addEventListener('resize', () => dirty = true);

/* ---------- Moving around ---------- */
const minS = () => Math.min(innerWidth, innerHeight) / MAP.size * .8;
function zoomAt(f, px, py) {
  const s = Math.max(minS(), Math.min(8, view.s * f)), w = innerWidth / 2, h = innerHeight / 2;
  view.x += (px - w) / view.s - (px - w) / s; view.y += (py - h) / view.s - (py - h) / s; view.s = s; dirty = true;
}
function home() {
  const ms = markers.filter(m => m.type.group === 'travel' || m.type.group === 'chests'), a = MAP.flat ? MAP.blocks.map(b => b.split('-').map(n => (+n + .5) * 850)).map(([x, y]) => ({x, y})) : ms.length ? ms : markers;
  if (!a.length) { view = {x: MAP.size / 2, y: MAP.size / 2, s: minS()}; dirty = true; return; }
  let x0 = 1e9, x1 = -1e9, y0 = 1e9, y1 = -1e9; for (const m of a) { x0 = Math.min(x0, m.x); x1 = Math.max(x1, m.x); y0 = Math.min(y0, m.y); y1 = Math.max(y1, m.y); }
  const left = 430; view.s = Math.max(minS(), Math.min((innerWidth - left - 60) / (x1 - x0 + 1), (innerHeight - 140) / (y1 - y0 + 1), 4));
  view.x = (x0 + x1) / 2 - left / 2 / view.s; view.y = (y0 + y1) / 2 + 30 / view.s; dirty = true;
}
let pd = null; const fingers = new Map();
map.onpointerdown = e => { map.setPointerCapture(e.pointerId); fingers.set(e.pointerId, e); pd = {x: e.clientX, y: e.clientY, vx: view.x, vy: view.y, moved: fingers.size > 1}; };
map.onpointermove = e => {
  if (!fingers.has(e.pointerId)) return;
  if (fingers.size === 2) { const [a, b] = [...fingers.values()], d0 = Math.hypot(a.clientX - b.clientX, a.clientY - b.clientY); fingers.set(e.pointerId, e); const [p, q] = [...fingers.values()]; zoomAt(Math.hypot(p.clientX - q.clientX, p.clientY - q.clientY) / d0, (p.clientX + q.clientX) / 2, (p.clientY + q.clientY) / 2); pd = null; return; }
  if (!pd) return; const dx = e.clientX - pd.x, dy = e.clientY - pd.y;
  if (!pd.moved && Math.hypot(dx, dy) < 5) return;
  if (!pd.moved) { pd.moved = panned = true; map.classList.add('drag'); if (opt.follow && me) setOpt('follow', false); }
  view.x = pd.vx - dx / view.s; view.y = pd.vy - dy / view.s; dirty = true;
};
map.onpointerup = map.onpointercancel = e => {
  fingers.delete(e.pointerId); map.classList.remove('drag');
  if (pd && !pd.moved && e.type === 'pointerup' && e.button === 0) {
    const q = pick(hits, e.clientX, e.clientY, 16);
    if (!q) close(); else open(q.pin ? {pin: q.pin} : {m: q.m});
  }
  pd = null;
};
function pick(list, x, y, r) { let best = null, d = r; for (const q of list) { const k = Math.hypot(q.px - x, q.py - y); if (k <= d) { d = k; best = q; } } return best; }
map.onwheel = e => { e.preventDefault(); const c = opt.follow && me; zoomAt(Math.exp(-e.deltaY * .0015), c ? innerWidth / 2 : e.clientX, c ? innerHeight / 2 : e.clientY); };
map.onkeydown = e => { const d = 80 / view.s, k = {ArrowLeft: [-d, 0], ArrowRight: [d, 0], ArrowUp: [0, -d], ArrowDown: [0, d]}[e.key]; if (k) { view.x += k[0]; view.y += k[1]; dirty = true; } else if (e.key === '+' || e.key === '=') $('zin').click(); else if (e.key === '-') $('zout').click(); };
map.oncontextmenu = e => {
  e.preventDefault(); const x = view.x + (e.clientX - innerWidth / 2) / view.s, y = view.y + (e.clientY - innerHeight / 2) / view.s;
  const name = prompt('Name this pin:', 'My pin'); if (name) { pins.push({id: Date.now(), name: name.slice(0, 60), r: MAP.id, x, y}); save('wuwa-pins', pins); refresh(); }
};
$('zin').onclick = () => zoomAt(1.5, innerWidth / 2, innerHeight / 2); $('zout').onclick = () => zoomAt(1 / 1.5, innerWidth / 2, innerHeight / 2);

/* ---------- Popup ---------- */
const el = (tag, txt, fn, cls) => { const b = document.createElement(tag); if (txt !== undefined) b.textContent = txt; if (fn) b.onclick = fn; if (cls) b.className = cls; return b; };
function open(o) { popped = o; drawPop(); dirty = true; }
function close() { popped = null; $('pop').hidden = true; }
function drawPop() {
  const p = $('pop'), m = popped.m, col = el('div', undefined, null, 'col'); p.replaceChildren(); p.hidden = false;
  const x = el('button', '\u00d7', close, 'x'); x.setAttribute('aria-label', 'Close'); p.append(x);
  if (m) {
    p.append(el('h3', m.type.name), el('p', GROUPS.find(g => g[0] === m.type.group)[1]));
    if (TICK[m.type.group] || m.type.group === 'quests') col.append(el('button', got.has(m.id) ? 'Mark as not collected' : 'Mark as collected', () => { tick(m); drawPop(); }, got.has(m.id) ? '' : 'main'));
  } else {
    p.append(el('h3', popped.pin.name), el('p', 'Your pin'));
    col.append(el('button', 'Delete pin', () => { pins = pins.filter(q => q !== popped.pin); save('wuwa-pins', pins); close(); refresh(); }));
  }
  p.append(col); place();
}
function place() {
  const o = popped.m || popped.pin, p = $('pop'), x = (o.x - view.x) * view.s + innerWidth / 2, y = (o.y - view.y) * view.s + innerHeight / 2;
  p.style.left = Math.max(8, Math.min(innerWidth - 262, x + 20)) + 'px'; p.style.top = Math.max(8, Math.min(innerHeight - p.offsetHeight - 8, y - 20)) + 'px';
}
function tick(m, only) { if (got.has(m.id)) { if (only) return; got.delete(m.id); } else got.add(m.id); save('wuwa-got', [...got]); nearest(); refresh(); }

/* ---------- Panels ---------- */
function icon(t) { const c = document.createElement('canvas'); c.width = c.height = 52; glyph(c.getContext('2d'), t.group, 26, 26, 24, t.color, false, t.pic); return c; }
const doneIn = t => t.list.reduce((n, m) => n + got.has(m.id), 0);
function saveOn() { save('wuwa-on', [...on]); nearest(); refresh(); }
function row(t) {
  const d = el('div', undefined, null, 'type'), b = el('button', undefined, () => { on.has(t.name) ? on.delete(t.name) : on.add(t.name); saveOn(); }, 't');
  b.setAttribute('aria-pressed', on.has(t.name)); b.append(icon(t), el('span', t.name), el('em', TICK[t.group] ? doneIn(t) + '/' + t.list.length : t.list.length));
  const o = el('button', 'Only', () => { on = new Set([t.name]); saveOn(); }, 'only'); o.title = 'Show only ' + t.name; d.append(b, o); return d;
}
function refresh() {
  dirty = miniDirty = true;
  const rail = $('rail'); rail.replaceChildren();
  for (const [id, name] of [...GROUPS, null, ['pins', 'Pins'], ['progress', 'Progress'], ['look', 'Customize']].map(g => g || ['', ''])) {
    if (!id) { rail.append(document.createElement('hr')); continue; }
    if (GROUPS.some(g => g[0] === id) && !types.some(t => t.group === id)) continue;
    const b = el('button', name, () => { group = group === id ? '' : id; refresh(); }); b.setAttribute('aria-pressed', group === id); rail.append(b);
  }
  $('panel').hidden = !group; if (!group) return;
  const list = $('list'), top = list.scrollTop, ts = types.filter(t => t.group === group); list.replaceChildren();
  $('ptitle').textContent = [...GROUPS, ['pins', 'Pins'], ['progress', 'Progress'], ['look', 'Customize']].find(g => g[0] === group)[1];
  $('pall').hidden = $('pnone').hidden = !ts.length;
  if (ts.length) ts.forEach(t => list.append(row(t)));
  else if (group === 'pins') {
    const d = el('div', undefined, null, 'pad stack'), mine = pins.filter(p => (p.r || 'huanglong') === MAP.id); d.append(el('p', mine.length ? 'Click a pin to go to it.' : 'Right-click the map to drop a pin.'));
    mine.forEach(p => d.append(el('button', p.name, () => { if (me) setOpt('follow', false); view.x = p.x; view.y = p.y; view.s = Math.max(view.s, 2); open({pin: p}); }))); list.append(d);
  } else if (group === 'look') {
    const d = el('div', undefined, null, 'pad stack'), pick = el('input'), dots = el('div', undefined, null, 'dots'), set = v => { looksLike.arrow = v; save('wuwa-look', looksLike); refresh(); };
    const show = document.createElement('canvas'); show.width = 120; show.height = 120; show.className = 'show'; const g = show.getContext('2d'); g.translate(60, 60); g.rotate(-Math.PI / 2); g.scale(2.4, 2.4); g.beginPath(); g.moveTo(15, 0); g.lineTo(-10, 10); g.lineTo(-5, 0); g.lineTo(-10, -10); g.closePath(); g.fillStyle = looksLike.arrow; g.strokeStyle = '#06120c'; g.lineWidth = 3; g.stroke(); g.fill();
    for (const [n, v] of [['Green', '#6fd3a0'], ['Red', '#ff4d4d'], ['Orange', '#ff9a3c'], ['Yellow', '#ffe14d'], ['Cyan', '#4de1ff'], ['Blue', '#5a8dff'], ['Purple', '#b884ff'], ['Pink', '#ff7ac8'], ['White', '#ffffff']]) { const b = el('button', undefined, () => set(v)); b.style.background = v; b.title = n; b.setAttribute('aria-label', n); b.setAttribute('aria-pressed', looksLike.arrow === v); dots.append(b); }
    pick.type = 'color'; pick.value = looksLike.arrow; pick.setAttribute('aria-label', 'Any color'); pick.oninput = () => { looksLike.arrow = pick.value; save('wuwa-look', looksLike); dirty = miniDirty = true; }; pick.onchange = () => set(pick.value);
    const own = el('label', 'Any color ', null, 'own'); own.append(pick); d.append(el('p', 'Color of your arrow on the map and in the miniplayer.'), show, dots, own); list.append(d);
  } else {
    for (const t of types.filter(t => TICK[t.group])) { const n = doneIn(t), d = el('div', undefined, null, 'prog'); const bar = el('div'), i = el('i'); i.style.width = 100 * n / t.list.length + '%'; bar.append(i); d.append(el('b', n + '/' + t.list.length), el('span', t.name), bar); list.append(d); }
    const d = el('div', undefined, null, 'pad stack');
    d.append(el('p', 'Progress is saved in this browser. Back it up now and then.'), el('button', 'Back up to a file', backup), el('button', 'Restore from a file', restore));
    d.append(el('p', 'Map data for ' + MAP.name + ' is from ' + MAP.date + '. It is checked every time you open WuWa Map.'));
    d.append(el('button', 'Change minimap circle', () => { if (stream) askBox(); else say('Start tracking first, then change the circle.', 'bad'); }), el('button', 'Save tracking report', report)); list.append(d);
  }
  list.scrollTop = top;
}
$('pall').onclick = () => { types.forEach(t => t.group === group && on.add(t.name)); saveOn(); }; $('pnone').onclick = () => { types.forEach(t => t.group === group && on.delete(t.name)); saveOn(); }; $('pclose').onclick = () => { group = ''; refresh(); };
$('search').oninput = () => {
  const q = $('search').value.trim().toLowerCase(), f = $('found'); f.hidden = !q; if (!q) return; f.style.left = $('search').getBoundingClientRect().left + 'px';
  const r = types.filter(t => t.name.toLowerCase().includes(q)).slice(0, 12); f.replaceChildren();
  if (!r.length) f.append(el('div', 'No marker type matches that.', null, 'pad'));
  r.forEach(t => f.append(el('button', t.name + ' (' + t.list.length + ')', () => { on.add(t.name); group = t.group; $('search').value = ''; f.hidden = true; saveOn(); })));
};
function setOpt(k, v) { opt[k] = v; save('wuwa-opt', opt); document.querySelectorAll('[data-opt]').forEach(b => b.setAttribute('aria-pressed', !!opt[b.dataset.opt])); if (k === 'follow' && v && me) { view.x = me.x; view.y = me.y; view.s = Math.max(view.s, 1.5); } dirty = miniDirty = true; }
$('where').onchange = () => { if (stream) mode = 'find'; go($('where').value).then(() => { if (stream) look(); }).catch(e => say(e.message, 'bad')); };
document.querySelectorAll('[data-opt]').forEach(b => b.onclick = () => setOpt(b.dataset.opt, !opt[b.dataset.opt]));

function backup() {
  const a = document.createElement('a'); a.href = URL.createObjectURL(new Blob([JSON.stringify({wuwa: 1, got: [...got], pins})], {type: 'application/json'}));
  a.download = 'wuwa-progress-' + new Date().toISOString().slice(0, 10) + '.json'; a.click(); setTimeout(() => URL.revokeObjectURL(a.href), 5000);
}
function restore() {
  const i = document.createElement('input'); i.type = 'file'; i.accept = '.json';
  i.onchange = async () => {
    try {
      const o = JSON.parse(await i.files[0].text()); if (!o.wuwa || !Array.isArray(o.got) || !Array.isArray(o.pins)) throw 0;
      if (!confirm('Replace your current progress with this backup (' + o.got.length + ' collected, ' + o.pins.length + ' pins)?')) return;
      got = new Set(o.got); pins = o.pins; save('wuwa-got', [...got]); save('wuwa-pins', pins); nearest(); refresh(); say('Backup restored.', 'ok');
    } catch (e) { say('That file is not a backup from this map.', 'bad'); }
  }; i.click();
}

/* ---------- Tracking: find the minimap's picture on the big map ---------- */
const video = document.createElement('video'); video.muted = true; video.playsInline = true;
const crop = document.createElement('canvas'), cctx = crop.getContext('2d', {willReadFrequently: true}); crop.width = crop.height = 128;
let stream = null, ring = load('wuwa-ring', null), dia = 0, mode = 'off', busy = false, turn = 0, ticks = 0, lostAt = 0, tries = 0, speed = {x: 0, y: 0}, lastScore = 0, log = [], maybe = null, foundAt = 0, nearId = null, nearSince = 0, order = [], pool = [], usual = 0, arrowSeen = false, waitFrom = 0, hidden = false, seekAt = 0, goneAt = 0, steady = 0, peekAt = 0, lastSpot = null, soon = [], panned = false, skip = [], lastSave = 0;
if (on) on = new Set(on);
if (ring && !ring.hand) ring = null;
const looks = {};
const finder = new Worker(URL.createObjectURL(new Blob([$('finder').textContent], {type: 'text/javascript'})));
/* Gives the finder the pictures of a region the first time it is needed. */
function feed(id) {
  const d = REG.find(r => r.id === id), give = pics => { finder.postMessage({do: 'map', id, size: d.size, coarse: d.coarse, fine: d.fine, flat: !!d.flat, blocks: d.blocks, pics}); };
  return looks[id] = looks[id] || (d.flat ? Promise.resolve(give({})) : pull('data/' + id + '/look/c.js?' + d.stamp, 'l' + id + 'c').then(give)).catch(e => { delete looks[id]; throw e; });
}
/* Gets every region ready in the background, so the first search is quick. */
let ready = new Set(), prepping = false;
function prepare() {
  if (prepping || !MAP) return; const d = [MAP, ...REG].find(r => !ready.has(r.id)); if (!d) return;
  prepping = true; ready.add(d.id); feed(d.id).then(() => finder.postMessage({do: 'prep', id: d.id})).catch(() => { prepping = false; });
}
$('track').onclick = async () => {
  if (stream) return stopTrack();
  let s; try { s = await navigator.mediaDevices.getDisplayMedia({video: {displaySurface: 'window', frameRate: 15}, audio: false}); }
  catch (e) { return say(e.name === 'NotAllowedError' ? 'Sharing was cancelled.' : 'Sharing failed: ' + e.message, 'bad'); }
  stream = s; video.srcObject = s; $('track').textContent = 'Stop tracking'; s.getVideoTracks()[0].onended = () => { if (stream === s) stopTrack(); };
  try { await video.play(); } catch (e) { stopTrack(); return say('The shared picture did not start.', 'bad'); }
  if (stream === s) begin();
};
/* Nothing else to press: this waits for the minimap to show up, then finds you. Your last spot is tried first. */
function begin() {
  arrowSeen = hidden = false; waitFrom = performance.now(); seekAt = foundAt = goneAt = 0; dia = 0; if (ring && !ring.hand) ring = null; skip = [];
  const l = load('wuwa-last', null); look(); lastSpot = l && REG.some(r => r.id === l.id) ? {x: l.x, y: l.y, id: l.id, last: true} : null; 
  /* The region that is open comes first: your last spot in it, the place you moved the map to, then all of it. */
  if (lastSpot && lastSpot.id === MAP.id) soon.push(lastSpot); if (panned) soon.push({x: view.x, y: view.y, id: MAP.id, last: true});
  say('Looking for your minimap\u2026');
}
function stopTrack() { if (stream) stream.getTracks().forEach(t => t.stop()); stream = null; video.srcObject = null; mode = 'off'; turn++; busy = false; $('track').textContent = 'Start tracking'; if ($('boxdlg').open) $('boxdlg').close(); say('Tracking stopped.'); }
function look() { soon = []; mode = 'find'; tries = 0; maybe = null; round(); turn++; busy = false; say('Looking for you on the ' + MAP.name + ' map\u2026'); }
/* The regions you were in lately are searched first. */
function round() { const ids = REG.map(r => r.id), late = load('wuwa-recent', []); order = [...new Set([MAP.id, ...late, ...ids])].filter(i => ids.includes(i)); pool = []; }
/* Where the game draws its minimap. Sizes follow a 1920 by 1080 screen. */
function standard() { const w = video.videoWidth, h = video.videoHeight, k = Math.min(w / 1920, h / 1080); return {x: 122 * k / w, y: 115 * k / h, r: 92 * k / h, std: true}; }
/* A window with a title bar has everything a little lower. */
function spotMinimap() { const s = standard(); for (const bar of [0, 31, 39, 47, 62]) { const c = {...s, y: s.y + bar / video.videoHeight}; if (arrow(snap(c), 7)) return c; } return null; }
/* Sharing a whole screen, or a small game window, puts the minimap anywhere at any size. Its gold arrow gives both away. */
const wide = document.createElement('canvas'), wctx = wide.getContext('2d', {willReadFrequently: true});
function locate() {
  const k = Math.min(1, 1920 / video.videoWidth), w = wide.width = Math.round(video.videoWidth * k), h = wide.height = Math.round(video.videoHeight * k); wctx.drawImage(video, 0, 0, w, h);
  const d = wctx.getImageData(0, 0, w, h).data, on = new Uint8Array(w * h), out = []; for (let i = 0, j = 0; j < on.length; i += 4, j++) if (d[i] > 180 && d[i + 1] > 140 && d[i] - d[i + 2] > 80) on[j] = 1;
  const pile = []; for (let j = 0; j < on.length; j++) if (on[j]) {
    let n = 0, sx = 0, sy = 0, xx = 0, yy = 0, xy = 0, bl = 0, bb = 0, x0 = w, x1 = 0, y0 = h, y1 = 0; pile.push(j); on[j] = 0;
    while (pile.length) { const p = pile.pop(), x = p % w, y = (p - x) / w; n++; sx += x; sy += y; xx += x * x; yy += y * y; xy += x * y; const q = d[p * 4 + 2]; bl += q; bb += q * q; if (x < x0) x0 = x; if (x > x1) x1 = x; if (y < y0) y0 = y; if (y > y1) y1 = y;
      for (let v = -1; v <= 1; v++) for (let u = -1; u <= 1; u++) { const a = x + u, b = y + v; if (a >= 0 && b >= 0 && a < w && b < h && on[b * w + a]) { on[b * w + a] = 0; pile.push(b * w + a); } } }
    if (n < 24 || x1 - x0 > 130 || y1 - y0 > 130) continue;
    /* The arrow has one shape and a shaded surface. Gold letters and icons are flat. */
    const vx = xx / n - (sx / n) ** 2, vy = yy / n - (sy / n) ** 2, cv = xy / n - sx * sy / n / n, a = (vx + vy) / 2, e = Math.sqrt(((vx - vy) / 2) ** 2 + cv * cv), spread = Math.sqrt((vx + vy) / n), round = Math.sqrt(Math.max(0, a - e) / (a + e)), shade = Math.sqrt(Math.max(0, bb / n - (bl / n) ** 2));
    if (spread < .515 || spread > .62 || round < .76 || shade < 15) continue;
    const s = Math.sqrt(n / 372), rr = 92 * s, c = {x: (sx / n - 1.7 * s) / w, y: (sy / n - 2.7 * s) / h, r: rr / h}; if (sx / n < rr * .9 || sy / n < rr * .9 || sx / n > w - rr || sy / n > h - rr) continue;
    if (!skip.some(q => q.until > performance.now() && Math.hypot((q.x - c.x) * w, (q.y - c.y) * h) < rr / 3) && arrow(snap(c), 9)) out.push({c, off: Math.abs(spread - .57) + Math.abs(round - .89)});
  }
  out.sort((a, b) => a.off - b.off); return out.length ? out[0].c : null;
}
/* The gold player arrow is always in the middle of the minimap, and never there on menus. */
function arrow(d, off) {
  let n = 0, sx = 0, sy = 0; for (let y = 42; y < 86; y++) for (let x = 42; x < 86; x++) { const i = (y * 128 + x) * 4; if (d[i] > 180 && d[i + 1] > 140 && d[i] - d[i + 2] > 80 && Math.hypot(x - 63.5, y - 63.5) < 21) { n++; sx += x - 63.5; sy += y - 63.5; } }
  return n > 60 && n < 500 && (!off || Math.hypot(sx / n, sy / n) < off);
}
function black(d) { let m = 0; for (let i = 0; i < d.length; i += 64) m = Math.max(m, d[i], d[i + 1], d[i + 2]); return m < 12; }
function snap(at) {
  const c = at || ring; const w = video.videoWidth, h = video.videoHeight, r = c.r * h; cctx.imageSmoothingQuality = 'high';
  cctx.drawImage(video, c.x * w - r, c.y * h - r, r * 2, r * 2, 0, 0, 128, 128); return cctx.getImageData(0, 0, 128, 128).data;
}
async function send() {
  if (busy || !stream || !video.videoWidth || $('boxdlg').open || !MAP || mode === 'off') return;
  const now = performance.now();
  /* Between full searches it keeps an eye on where you were last seen, for when you leave a cave, a building or open water. */
  if (mode === 'find' && soon.length) { spot = soon.shift(); mode = 'near'; }
  else if (mode === 'find' && now < foundAt) { if (!lastSpot || now < peekAt) return; peekAt = now + 1000; spot = lastSpot; mode = 'near'; }
  const hand = ring && ring.hand; let pic = ring && snap(), ok = pic && arrow(pic, hand ? 0 : 9);
  if (!ok && !hand && now >= seekAt) {
    seekAt = now + 400; let c = spotMinimap();
    /* Once the minimap was seen, only a moved window of the same size counts. */
    if (!c && (!arrowSeen || !ring || !ring.std || now - goneAt > 20000)) { c = locate(); if (c && arrowSeen && ring && !ring.std && now - goneAt < 20000) { if (Math.abs(c.r / ring.r - 1) > .15) c = null; else if (ring.exact) c = {...c, r: ring.r, exact: true}; } }
    if (c) { if (ring && Math.abs(c.r - ring.r) > ring.r * .04) dia = 0; ring = c; pic = snap(); ok = true; }
  }
  /* No arrow means a menu, a loading screen or a cutscene, so wait. A circle drawn by hand is tried anyway after a while. */
  if (ok) goneAt = now;
  if (ok) { arrowSeen = true; if (hidden) { hidden = false; lostAt = 0; foundAt = 0; say(mode === 'track' ? 'Tracking you on ' + MAP.name + '.' : 'Looking for you\u2026', mode === 'track' ? 'ok' : ''); } }
  else if (!hand || arrowSeen || now - waitFrom < 6000) {
    if (!hidden) waitFrom = now; hidden = true; lostAt = 0; speed = {x: 0, y: 0}; const dark = black(ring ? pic : snap({x: .5, y: .5, r: .4}));
    return say(dark && now - waitFrom > 3000 ? 'The shared picture is black. Set the game to windowed mode, then share it again.' : arrowSeen ? 'Paused: the minimap is hidden.' : now - waitFrom > 15000 ? 'I cannot see your minimap yet. Close game menus, and check that you shared the game.' : 'Looking for your minimap\u2026', dark && now - waitFrom > 3000 ? 'bad' : '');
  }
  busy = true; const t = turn; let id = MAP.id;
  if (mode === 'find') id = order[0]; else if (mode === 'near') id = spot.id || id;
  try { await feed(id); } catch (e) { if (t === turn) { busy = false; if (mode === 'find' && order.length > 1) order.shift(); else { mode = 'off'; say(e.message, 'bad'); } } return; }
  if (t !== turn) return; if (!stream) { busy = false; return; } if (performance.now() - now > 150) pic = snap();
  const q = {do: mode === 'find' ? 'find' : mode === 'near' ? 'near' : 'track', id, n: t, pic};
  if (mode === 'find') { if (dia) q.dia = dia; q.std = ring.std || ring.exact; q.hand = ring.hand || tries > 1; if (q.std && tries > 1) q.std = false; q.all = tries > 2 && ring.hand; if (id !== MAP.id) say('Checking the ' + REG.find(r => r.id === id).name + ' map\u2026'); }
  else if (mode === 'near') { q.x = spot.x; q.y = spot.y; q.dia = spot.dia; q.std = ring.std || ring.exact; q.hand = ring.hand; }
  else { const gap = lostAt ? Math.min(90, 22 + (performance.now() - lostAt) / 25) : 22; q.x = me.x + speed.x; q.y = me.y + speed.y; q.reach = gap; q.dia = dia; q.wide = lostAt || ++ticks % (ring.exact || ring.std ? 12 : 2) === 0; }
  finder.postMessage(q, [pic.buffer]);
}
finder.onmessage = e => {
  const r = e.data;
  if (r.need) { const d = REG.find(x => x.id === r.id), give = pics => finder.postMessage({do: 'block', id: r.id, b: r.need, pics}); pull('data/' + r.id + '/look/f-' + r.need + '.js?' + d.stamp, 'l' + r.id + 'f-' + r.need).then(give, () => give({})); return; }
  if (r.done === 'prep') { prepping = false; prepare(); return; }
  if (r.n !== turn) return; busy = false;
  log.push([r.done, r.id, r.error || +(r.s || 0).toFixed(3), +(r.next || 0).toFixed(3), Math.round(r.dia || 0), Math.round(r.x || 0), Math.round(r.y || 0), Math.round(r.ms || 0)].join(' ')); if (log.length > 80) log.shift();
  if (r.error) { say('Tracking hit a problem: ' + r.error, 'bad'); foundAt = performance.now() + 2000; return; }
  lastScore = r.s;
  if (r.done === 'track') {
    /* Judge each reading against how well this place normally matches. */
    if (r.s >= Math.max(.42, usual * .65)) { usual += (r.s - usual) * .05; if (lostAt) { lostAt = 0; say('Tracking you on ' + MAP.name + '.', 'ok'); } dia += (r.dia - dia) * .3; move(r);
      /* The real minimap is always 160 m wide. That corrects a size that was only estimated from the arrow. */
      if (!ring.std && !ring.hand && !ring.exact && r.s > .6 && ++steady > 7) { ring = {...ring, r: ring.r * 160 / dia, exact: true}; dia = 160; steady = 0; } }
    else { speed = {x: 0, y: 0}; if (!lostAt) lostAt = performance.now(); if (performance.now() - lostAt > 1200) { lostAt = 0; look(); say('Lost you. Looking again\u2026'); } }
    return;
  }
  const near = r.done === 'near';
  if (near && spot.last && r.s < .6) { mode = 'find'; return; }
  const sure = ring && (ring.std || ring.hand); /* a minimap found by its arrow alone has to match well */
  if (near ? r.s >= (sure ? .48 : .6) : r.s >= .65 && r.s - r.next > .15) return lock(r);
  if (!near) {
    pool.push(r); order.shift(); if (!tries && r.id === MAP.id && lastSpot && lastSpot.id !== MAP.id) soon.push(lastSpot); if (order.length) return;
    /* No region matched strongly, so try the best of them all. */
    const rank = r => r.s + Math.min(.15, r.s - r.next); pool.sort((a, b) => rank(b) - rank(a)); const w = pool[0], same = maybe && maybe.id === w.id && Math.hypot(maybe.x - w.x, maybe.y - w.y) < 50; maybe = w;
    if (w.s >= .55 && w.s - Math.max(w.next, pool[1] ? pool[1].s : 0) > .1 || w.s >= .5 && w.s - Math.max(w.next, pool[1] ? pool[1].s : 0) > .12 && same) { spot = {x: w.x, y: w.y, id: w.id, dia: w.dia}; mode = 'near'; return; }
  }
  if (!near && !ring.std && !ring.hand && tries) { skip.push({...ring, until: performance.now() + 20000}); ring = null; tries = -1; }
  mode = 'find'; round(); dia = 0; tries++; foundAt = performance.now() + (tries > 3 ? 10000 : 500);
  say(tries > 1 ? (news.busy ? 'Not in the maps downloaded so far. More are on the way.' : 'Not found yet, still trying. Caves, buildings and open water may not match until you leave them.') : 'Still looking\u2026');
};
function lock(r) {
  lastSpot = {x: r.x, y: r.y, id: r.id, last: true}; panned = false;
  maybe = null; dia = r.dia; usual = r.s; save('wuwa-recent', [r.id, ...load('wuwa-recent', []).filter(i => i !== r.id)].slice(0, 6)); lostAt = 0; const said = () => say('Tracking you on ' + MAP.name + '.', 'ok');
  if (r.id === MAP.id) { mode = 'track'; arrive(r); return said(); }
  mode = 'off'; const t = turn; go(r.id, r).then(() => { if (t === turn) { mode = 'track'; said(); } }).catch(x => say(x.message, 'bad'));
}
let spot = null;

function arrive(r) { me = {x: r.x, y: r.y, hx: r.x, hy: r.y}; speed = {x: 0, y: 0}; seenAt = performance.now(); if (opt.follow) { view.x = r.x; view.y = r.y; view.s = Math.max(view.s, 1.5); } nearest(); dirty = miniDirty = true; }
function move(r) {
  const x = me.x + (r.x - me.x) * .7, y = me.y + (r.y - me.y) * .7; speed = {x: r.x - me.x, y: r.y - me.y};
  if (Math.hypot(x - me.hx, y - me.hy) > 2) { heading = Math.atan2(y - me.hy, x - me.hx); me.hx = x; me.hy = y; }
  me.x = x; me.y = y; lastSpot = {x, y, id: MAP.id, last: true}; seenAt = performance.now(); if (opt.follow && !pd) { view.x = x; view.y = y; } nearest(); auto(); dirty = miniDirty = true; if (seenAt - lastSave > 4000) { lastSave = seenAt; save('wuwa-last', {id: MAP.id, x: Math.round(x), y: Math.round(y)}); }
}
/* Minimap circle. x and y are shares of the picture; r is a share of its height. */
let whole2 = false, bd = null; const shot = $('shot');
function rect() { const w = video.videoWidth, h = video.videoHeight; return whole2 ? {x: 0, y: 0, w, h} : {x: 0, y: 0, w: h * .6, h: h * .36}; }
function askBox() { mode = 'off'; turn++; busy = false; if (!ring) ring = standard(); ring = {x: ring.x, y: ring.y, r: ring.r, hand: true}; if (!$('boxdlg').open) $('boxdlg').showModal(); }
$('boxok').onclick = () => $('boxdlg').close();
$('boxdlg').onclose = () => { if (stream) { save('wuwa-ring', ring); dia = 0; arrowSeen = false; waitFrom = performance.now(); look(); } };
$('boxwhole').onclick = () => { whole2 = !whole2; $('boxwhole').textContent = whole2 ? 'Zoom to top-left' : 'Show whole screen'; };
const bpos = e => { const q = shot.getBoundingClientRect(), v = rect(); return {x: v.x + (e.clientX - q.left) / q.width * v.w, y: v.y + (e.clientY - q.top) / q.height * v.h}; };
shot.onpointerdown = e => { if (video.videoWidth) { shot.setPointerCapture(e.pointerId); bd = bpos(e); } }; shot.onpointerup = shot.onpointercancel = () => { bd = null; };
shot.onpointermove = e => { if (!bd) return; const b = bpos(e), d = Math.hypot(b.x - bd.x, b.y - bd.y); if (d > 40) ring = {x: (b.x + bd.x) / 2 / video.videoWidth, y: (b.y + bd.y) / 2 / video.videoHeight, r: d / 2 / video.videoHeight, hand: true}; };
function drawShot() {
  if (!$('boxdlg').open || !video.videoWidth) return; const v = rect(), h = Math.round(960 * v.h / v.w), x = shot.getContext('2d'), s = 960 / v.w; if (shot.height !== h) shot.height = h;
  x.drawImage(video, v.x, v.y, v.w, v.h, 0, 0, 960, h); const a = (ring.x * video.videoWidth - v.x) * s, b = (ring.y * video.videoHeight - v.y) * s;
  x.strokeStyle = '#e3bd6c'; x.lineWidth = 3; x.beginPath(); x.arc(a, b, ring.r * video.videoHeight * s, 0, 7); x.stroke(); x.beginPath(); x.moveTo(a - 9, b); x.lineTo(a + 9, b); x.moveTo(a, b - 9); x.lineTo(a, b + 9); x.stroke();
}
/* One picture with the minimap and recent scores, to send when something is off. */
function report() {
  if (!stream || !ring || !video.videoWidth) return say('Start tracking first, then save the report.', 'bad');
  const c = document.createElement('canvas'), x = c.getContext('2d'), r = ring.r * video.videoHeight; c.width = 1000; c.height = 620; x.fillStyle = '#111'; x.fillRect(0, 0, 1000, 620);
  x.drawImage(video, ring.x * video.videoWidth - r, ring.y * video.videoHeight - r, r * 2, r * 2, 10, 10, 400, 400); x.fillStyle = '#fff'; x.font = '13px Consolas,monospace';
  ['v' + APP + ', region ' + MAP.id + ', mode ' + mode + ', arrow ' + (arrow(snap()) ? 'seen' : 'not seen'), 'Picture ' + video.videoWidth + 'x' + video.videoHeight, 'Circle ' + [ring.x, ring.y, ring.r].map(v => v.toFixed(4)).join(' '), 'Width ' + Math.round(dia) + ' m, score ' + lastScore.toFixed(3)].forEach((t, i) => x.fillText(t, 10, 440 + i * 20));
  log.slice(-36).forEach((t, i) => x.fillText(t, 430, 24 + i * 16)); const a = document.createElement('a'); a.download = 'wuwa-tracking-report.png'; a.href = c.toDataURL('image/png'); a.click();
}
function nearest() { near = null; if (!me || !on) return; let d = Infinity; for (const t of shown()) if (TICK[t.group]) for (const m of t.list) { const k = (m.x - me.x) ** 2 + (m.y - me.y) ** 2; if (k < d && !got.has(m.id)) { d = k; near = m; } } }
function auto() {
  if (!opt.auto || !near || Math.hypot(near.x - me.x, near.y - me.y) > 5) { nearId = null; return; }
  if (nearId !== near.id) { nearId = near.id; nearSince = performance.now(); } else if (performance.now() - nearSince > 3000) { say('Collected: ' + near.type.name, 'ok'); nearId = null; tick(near, true); }
}

/* ---------- Miniplayer ---------- */
let pip = null, miniDirty = false, miniS = 1.6;
if (!('documentPictureInPicture' in window)) { $('mini').disabled = true; $('mini').title = 'This browser has no floating window'; }
$('mini').onclick = async () => {
  if (pip) return pip.close();
  let w; try { w = await documentPictureInPicture.requestWindow({width: 360, height: 360}); } catch (e) { return say('The miniplayer did not open: ' + e.message, 'bad'); }
  const d = w.document, st = d.createElement('style');
  st.textContent = 'body{margin:0;height:100vh;display:flex;flex-direction:column;background:#070a10;color:#e8ecf2;font:13px "Segoe UI",sans-serif;overflow:hidden}canvas{flex:1;min-height:0;width:100%;touch-action:none}div{display:flex;gap:6px;align-items:center;padding:6px;background:#111824}span{flex:1;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}button{font:inherit;color:inherit;background:#1b2534;border:1px solid #2a3546;border-radius:4px;padding:4px 9px;cursor:pointer}button:hover{border-color:#e3bd6c}button:disabled{opacity:.45}';
  d.head.append(st); const c = d.createElement('canvas'), b = d.createElement('div'), s = d.createElement('span'), k = d.createElement('button'), o = d.createElement('button'), i = d.createElement('button');
  k.textContent = 'Collected'; o.textContent = '\u2212'; i.textContent = '+'; o.setAttribute('aria-label', 'Zoom out'); i.setAttribute('aria-label', 'Zoom in'); b.append(s, k, o, i); d.body.append(c, b);
  const z = f => { miniS = Math.max(.2, Math.min(8, miniS * f)); drawMini(); };
  o.onclick = () => z(1 / 1.4); i.onclick = () => z(1.4); k.onclick = () => { if (near) tick(near, true); }; c.onwheel = e => z(e.deltaY < 0 ? 1.15 : 1 / 1.15);
  c.onclick = e => { const q = pick(w.hits || [], e.offsetX, e.offsetY, 15); if (q && q.m && TICK[q.m.type.group]) tick(q.m); };
  w.c = c; w.s = s; w.k = k; pip = w; $('mini').textContent = 'Close miniplayer'; w.addEventListener('resize', drawMini); w.addEventListener('pagehide', () => { pip = null; $('mini').textContent = 'Miniplayer'; }); drawMini();
};
function drawMini() {
  if (!pip || !MAP) return; miniDirty = false; const [w, h] = fit(pip.c, pip); pip.hits = paint(pip.c.getContext('2d'), w, h, me ? {x: me.x, y: me.y, s: miniS} : {...view}, true);
  const dirs = ['E', 'SE', 'S', 'SW', 'W', 'NW', 'N', 'NE']; pip.k.disabled = !near;
  pip.s.textContent = near ? near.type.name + ', ' + Math.round(Math.hypot(near.x - me.x, near.y - me.y)) + ' m ' + dirs[(Math.round(Math.atan2(near.y - me.y, near.x - me.x) / (Math.PI / 4)) + 8) % 8] : me ? 'Nothing left nearby' : 'Waiting for your position';
}

/* A worker clock keeps going while the game is in front. */
const beat = () => { drawShot(); send(); if (miniDirty) drawMini(); };
try { const k = new Worker(URL.createObjectURL(new Blob(['setInterval(()=>postMessage(0),100)'], {type: 'text/javascript'}))); k.onmessage = beat; } catch (e) { setInterval(beat, 100); }

/* WuWa Map (the program) downloads maps while this page is open and leaves notes here about how far it is. */
let news = {}, newsAt = 0;
window.WUWA_STATUS = o => { news = o; newsAt = Date.now(); };
const fetchNote = src => new Promise(ok => { const e = document.createElement('script'); e.src = src + '?' + Date.now(); e.onload = e.onerror = () => { e.remove(); ok(); }; document.head.append(e); });
function showNews() {
  const stale = news.busy && Date.now() / 1000 - news.at > 45, t = news.error || (stale ? 'Downloading stopped. Open WuWa Map again to continue.' : news.busy ? news.text : '');
  $('news').hidden = !t; $('news').className = 'box' + (news.error || stale ? ' bad' : ''); $('newstext').textContent = t; $('newsbar').hidden = !news.busy || stale || !!news.error; $('newsbar').value = news.pct || 0;
}
async function regions() {
  const before = REG; await fetchNote('data/regions.js'); if (!Array.isArray(REG)) REG = before;
  const changed = REG.filter(d => { const o = before.find(b => b.id === d.id); return !o || o.stamp !== d.stamp; }), w = $('where'); if (!changed.length && MAP) return;
  for (const d of changed) { if (before.some(b => b.id === d.id)) { delete sets[d.id]; delete looks[d.id]; } ready.delete(d.id); }
  w.replaceChildren(); REG.forEach(r => { const o = el('option', r.name); o.value = r.id; w.append(o); }); w.hidden = !REG.length;
  if (!MAP) { if (REG.length) { const want = load('wuwa-region', ''); await go(REG.some(r => r.id === want) ? want : REG[0].id); if (!stream) say('Ready. Start tracking to see yourself on the map.'); } }
  else { const d = REG.find(r => r.id === MAP.id); if (d && d !== MAP && changed.includes(d)) { if (d.flat) await learnNames(); sets[d.id] = build(d, await pull('data/' + d.id + '/markers.js?' + d.stamp, 'm' + d.id)); MAP = d; types = sets[d.id]; markers = types.flatMap(t => t.list); tiles.clear(); nearest(); refresh(); } w.value = MAP.id; }
  prepare();
}
let stampSeen = '';
async function listen() {
  try { await fetchNote('data/status.js'); if (news.app > APP && !stream && !popped) return location.reload(); showNews(); if (news.stamp !== stampSeen || !MAP) { stampSeen = news.stamp; await regions(); } } catch (e) { say(e.message, 'bad'); }
  setTimeout(listen, news.busy ? 2000 : 8000);
}
async function start() {
  say('Getting the first map. This page fills in by itself.'); $('where').hidden = true; setOpt('follow', opt.follow); requestAnimationFrame(frame); await regions().catch(e => say(e.message, 'bad')); listen();
}
addEventListener('load', start);
</script>
</body>
</html>
