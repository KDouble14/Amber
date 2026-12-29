<#
.SYNOPSIS
  Amber（琥珀）M0：Windows 一键安装 Flutter / Android SDK 命令行工具 / Python 3.12。

.DESCRIPTION
  只做后台下载 + 解压 + 配置，不安装 Android Studio GUI。
  已存在的组件自动跳过，可反复执行（幂等）。兼容 Windows PowerShell 5.1 与 PowerShell 7。

  安装内容：
    1. Flutter SDK（stable，自动取最新稳定版）        -> -FlutterRoot
    2. Android cmdline-tools + platform-tools
       + platforms;android-<CompileSdk> + build-tools   -> -AndroidSdkRoot
       并接受 SDK 许可证
    3. Python 3.12（通过 Python Install Manager：py install 3.12）
    4. flutter config（android-sdk / jdk-dir / 关闭 analytics）+ flutter precache --android
    5. flutter doctor -v

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File scripts\setup-windows-toolchain.ps1
  powershell -ExecutionPolicy Bypass -File scripts\setup-windows-toolchain.ps1 -FlutterRoot E:\flutter -AndroidSdkRoot E:\android-sdk -JdkHome E:\java\java17 -AddToPath
#>
[CmdletBinding()]
param(
  [string] $FlutterRoot    = 'E:\flutter',
  [string] $AndroidSdkRoot = 'E:\android-sdk',
  [string] $JdkHome        = 'E:\java\java17',
  [string] $CompileSdk     = '36',
  [string] $BuildTools     = '36.0.0',
  [string] $PythonVersion  = '3.12',
  [string] $DownloadDir    = (Join-Path $env:TEMP 'amber-toolchain'),
  [switch] $SkipFlutter,
  [switch] $SkipAndroid,
  [switch] $SkipPython,
  [switch] $AddToPath
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

# ---------------------------------------------------------------- logging ----
$LogFile = Join-Path $DownloadDir 'setup-toolchain.log'
New-Item -ItemType Directory -Force -Path $DownloadDir | Out-Null
Start-Transcript -Path $LogFile -Append | Out-Null

function Step($msg) { Write-Host "`n==> $msg" -ForegroundColor Cyan }
function Info($msg) { Write-Host "    $msg" }
function Ok($msg)   { Write-Host "    [ok] $msg" -ForegroundColor Green }
function Warn($msg) { Write-Host "    [warn] $msg" -ForegroundColor Yellow }
function Fail($msg) { Write-Host "    [fail] $msg" -ForegroundColor Red }

function Invoke-Native {
  # 运行原生命令：stderr 不当作异常（sdkmanager/flutter 会往 stderr 写普通信息），返回退出码
  param([scriptblock] $Command)
  $prev = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    & $Command 2>&1 | ForEach-Object { Write-Host "    $_" }
    return $LASTEXITCODE
  } finally {
    $ErrorActionPreference = $prev
  }
}

function Get-Curl { return (Join-Path $env:SystemRoot 'System32\curl.exe') }

function Fetch-Text {
  param([string] $Url)
  $curl = Get-Curl
  if (Test-Path $curl) {
    $out = & $curl -L --fail --silent --show-error --max-time 60 $Url
    if ($LASTEXITCODE -ne 0) { throw "curl exit $LASTEXITCODE for $Url" }
    return ($out -join "`n")
  }
  return (Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec 60).Content
}

function Download-File {
  param([string] $Url, [string] $OutFile, [int] $MaxRetry = 5)
  if (Test-Path $OutFile) {
    Ok "已存在，跳过下载: $OutFile"
    return
  }
  $part = "$OutFile.part"
  $curl = Get-Curl
  for ($i = 1; $i -le $MaxRetry; $i++) {
    try {
      Info "下载($i/$MaxRetry): $Url"
      if (Test-Path $curl) {
        $code = Invoke-Native { & $curl -L --fail --silent --show-error --retry 3 --retry-delay 5 -C - -o $part $Url }
        if ($code -ne 0) { throw "curl exit $code" }
      } else {
        Invoke-WebRequest -Uri $Url -OutFile $part -UseBasicParsing
      }
      if (-not (Test-Path $part)) { throw '下载后文件不存在' }
      Move-Item -Force $part $OutFile
      Ok "下载完成: $OutFile ($([math]::Round((Get-Item $OutFile).Length / 1MB)) MB)"
      return
    } catch {
      Warn "第 $i 次失败: $($_.Exception.Message)"
      Start-Sleep -Seconds (10 * $i)
    }
  }
  throw "下载失败: $Url"
}

function Expand-Zip {
  param([string] $Zip, [string] $Destination)
  # 盘根（如 E:\）不能 New-Item；其他目录确保存在
  if ($Destination -notmatch '^[A-Za-z]:\\?$') {
    New-Item -ItemType Directory -Force -Path $Destination | Out-Null
    $Destination = $Destination.TrimEnd('\')
  }
  $tar = Join-Path $env:SystemRoot 'System32\tar.exe'
  if (Test-Path $tar) {
    Info "tar -xf $(Split-Path $Zip -Leaf) -> $Destination"
    $code = Invoke-Native { & $tar -xf $Zip -C $Destination }
    if ($code -ne 0) { throw "tar exit $code" }
  } else {
    Info "Expand-Archive -> $Destination（较慢）"
    Expand-Archive -Path $Zip -DestinationPath $Destination -Force
  }
}

function Add-UserPath {
  param([string] $Dir)
  $cur = [Environment]::GetEnvironmentVariable('Path', 'User')
  if (-not $cur) { $cur = '' }
  $parts = $cur -split ';' | Where-Object { $_ }
  if ($parts -contains $Dir) { Info "用户 PATH 已包含 $Dir"; return }
  $new = if ($cur.TrimEnd(';')) { "$($cur.TrimEnd(';'));$Dir" } else { $Dir }
  [Environment]::SetEnvironmentVariable('Path', $new, 'User')
  Ok "已加入用户 PATH: $Dir（新开终端生效）"
}

try {
Write-Host "Amber toolchain setup" -ForegroundColor White
Info "FlutterRoot    = $FlutterRoot"
Info "AndroidSdkRoot = $AndroidSdkRoot"
Info "JdkHome        = $JdkHome"
Info "DownloadDir    = $DownloadDir"
Info "Log            = $LogFile"

# ------------------------------------------------------------ 0. JDK check ----
Step "0/5 检查 JDK"
if (-not (Test-Path (Join-Path $JdkHome 'bin\java.exe'))) {
  throw "JDK 不存在: $JdkHome（Android 构建需要 JDK 17 或 21，请用 -JdkHome 指定）"
}
$jdkRelease = Get-Content (Join-Path $JdkHome 'release') -ErrorAction SilentlyContinue
$jdkVer = ($jdkRelease | Select-String '^JAVA_VERSION="?([0-9.]+)' | Select-Object -First 1).Matches.Groups[1].Value
Ok "JDK $jdkVer @ $JdkHome"
$env:JAVA_HOME = $JdkHome
$env:PATH = "$JdkHome\bin;$env:PATH"

# ------------------------------------------------------------ 1. Flutter -------
$FlutterBin = Join-Path $FlutterRoot 'bin'
if (-not $SkipFlutter) {
  Step "1/5 安装 Flutter SDK (stable)"
  if (Test-Path (Join-Path $FlutterBin 'flutter.bat')) {
    Ok "已存在: $FlutterRoot（跳过）"
  } else {
    Step "  查询最新 stable 版本"
    $relUrl = 'https://storage.googleapis.com/flutter_infra_release/releases/releases_windows.json'
    $rel = (Fetch-Text $relUrl) | ConvertFrom-Json
    $stableHash = $rel.current_release.stable
    $stable = $rel.releases | Where-Object { $_.hash -eq $stableHash -and $_.dart_sdk_arch -eq 'x64' } | Select-Object -First 1
    if (-not $stable) { throw '无法从 releases_windows.json 解析 stable 版本' }
    $ver = ($stable.version -replace '^v', '')
    $archiveUrl = "$($rel.base_url)/$($stable.archive)"
    Info "最新 stable = $($stable.version)  (Dart $($stable.dart_sdk_version))"
    Info "$archiveUrl"

    $zip = Join-Path $DownloadDir "flutter_windows_$ver-stable.zip"
    Download-File -Url $archiveUrl -OutFile $zip

    # 先解压到同盘临时目录，再把 flutter/ 整体移动到目标位置（避免直接往盘根解压）
    $parent = Split-Path $FlutterRoot -Parent
    $staging = Join-Path $parent ('amber-extract-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    Expand-Zip -Zip $zip -Destination $staging
    $extracted = Join-Path $staging 'flutter'
    if (-not (Test-Path (Join-Path $extracted 'bin\flutter.bat'))) { throw "解压后未找到 $extracted\bin\flutter.bat" }
    if (Test-Path $FlutterRoot) {
      Info "清理残留目录: $FlutterRoot"
      Remove-Item -Recurse -Force $FlutterRoot
    }
    Move-Item -Force $extracted $FlutterRoot
    Remove-Item -Recurse -Force $staging
    Ok "Flutter $ver 已安装到 $FlutterRoot"
  }
  $env:PATH = "$FlutterBin;$env:PATH"
}

# ------------------------------------------------------- 2. Android SDK -------
if (-not $SkipAndroid) {
  Step "2/5 安装 Android cmdline-tools / platform-tools / platform / build-tools"
  $sdkManager = Join-Path $AndroidSdkRoot 'cmdline-tools\latest\bin\sdkmanager.bat'
  if (-not (Test-Path $sdkManager)) {
    Step "  查询最新 cmdline-tools"
    $build = $null
    try {
      $page = Fetch-Text 'https://developer.android.com/studio'
      $m = [regex]::Match($page, 'commandlinetools-win-(\d+)_latest\.zip')
      if ($m.Success) { $build = $m.Groups[1].Value }
    } catch { Warn "无法访问 developer.android.com/studio: $($_.Exception.Message)" }
    if (-not $build) {
      # 兜底：解析 repository2-3.xml
      try {
        [xml] $xml = Fetch-Text 'https://dl.google.com/android/repository/repository2-3.xml'
        $pkg = $xml.SelectNodes("//*[local-name()='remotePackage']") | Where-Object { $_.path -eq 'commandlinetools;win' } | Select-Object -First 1
        $arch = $pkg.archives.archive | Where-Object { $_.hostOs -eq 'windows' } | Select-Object -First 1
        $build = [regex]::Match($arch.complete.url, 'commandlinetools-win-(\d+)_latest\.zip').Groups[1].Value
      } catch { Warn "解析 repository2-3.xml 失败: $($_.Exception.Message)" }
    }
    if (-not $build) { $build = '13114758'; Warn "未能在线查询，使用内置 build 号 $build" }
    $ctUrl = "https://dl.google.com/android/repository/commandlinetools-win-${build}_latest.zip"
    Info "cmdline-tools build = $build"
    $ctZip = Join-Path $DownloadDir "commandlinetools-win-$build.zip"
    Download-File -Url $ctUrl -OutFile $ctZip
    $tmpDir = Join-Path $DownloadDir 'cmdline-tools-extract'
    if (Test-Path $tmpDir) { Remove-Item -Recurse -Force $tmpDir }
    Expand-Zip -Zip $ctZip -Destination $tmpDir
    New-Item -ItemType Directory -Force -Path (Join-Path $AndroidSdkRoot 'cmdline-tools') | Out-Null
    Move-Item -Force (Join-Path $tmpDir 'cmdline-tools') (Join-Path $AndroidSdkRoot 'cmdline-tools\latest')
    Ok "cmdline-tools 已安装到 $AndroidSdkRoot\cmdline-tools\latest"
  } else {
    Ok "已存在: $sdkManager（跳过）"
  }

  Step "  接受 SDK 许可证"
  $prev = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  (1..60 | ForEach-Object { 'y' }) | & $sdkManager --sdk_root="$AndroidSdkRoot" --licenses 2>&1 | ForEach-Object { Write-Host "    $_" }
  $ErrorActionPreference = $prev
  Ok "许可证处理完成"

  Step "  安装 platform-tools / platforms;android-$CompileSdk / build-tools;$BuildTools"
  $code = Invoke-Native { & $sdkManager --sdk_root="$AndroidSdkRoot" "platform-tools" "platforms;android-$CompileSdk" "build-tools;$BuildTools" "cmdline-tools;latest" }
  if ($code -ne 0) { Warn "sdkmanager 退出码 $code（若组件已存在可忽略）" }
  Ok "Android SDK 组件就绪"
}

# ---------------------------------------------------------- 3. Python 3.12 ----
$PythonExe = $null
if (-not $SkipPython) {
  Step "3/5 Python $PythonVersion（Python Install Manager）"
  $pyLauncher = $null
  foreach ($cand in @((Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\py.exe'), (Join-Path $env:LOCALAPPDATA 'Python\bin\py.exe'))) {
    if (Test-Path $cand) { $pyLauncher = $cand; break }
  }
  if ($pyLauncher) {
    Info "py launcher: $pyLauncher"
    Invoke-Native { & $pyLauncher install $PythonVersion } | Out-Null
    Invoke-Native { & $pyLauncher list } | Out-Null
    $rtDir = Get-ChildItem (Join-Path $env:LOCALAPPDATA 'Python') -Directory -Filter "pythoncore-$PythonVersion*" -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($rtDir) { $PythonExe = Join-Path $rtDir.FullName 'python.exe' }
    elseif (Test-Path (Join-Path $env:LOCALAPPDATA 'Python\bin\python.exe')) { $PythonExe = Join-Path $env:LOCALAPPDATA 'Python\bin\python.exe' }
  } else {
    Warn "未找到 Python Install Manager（py.exe）。跳过 Python 安装，请手动安装 Python 3.12+"
  }
  if ($PythonExe -and (Test-Path $PythonExe)) {
    $v = (Invoke-Native { & $PythonExe --version }) | Select-Object -Last 1
    Ok "Python: $v @ $PythonExe"
  } else {
    Warn "Python 不可用；server/ 的 venv 需手动创建"
  }
}

# ------------------------------------------------------ 4. flutter config -----
if (-not $SkipFlutter -and (Test-Path (Join-Path $FlutterBin 'flutter.bat'))) {
  Step "4/5 flutter config + precache"
  Invoke-Native { & flutter config --android-sdk "$AndroidSdkRoot" --jdk-dir "$JdkHome" --no-analytics } | Out-Null
  if ($AddToPath) { Add-UserPath $FlutterBin }
  Info "flutter precache --android（下载 Android 引擎产物，几百 MB）"
  Invoke-Native { & flutter precache --android } | Out-Null
}

# ---------------------------------------------------------- 5. doctor ---------
if (-not $SkipFlutter -and (Test-Path (Join-Path $FlutterBin 'flutter.bat'))) {
  Step "5/5 flutter doctor -v"
  Invoke-Native { & flutter doctor -v } | Out-Null
}

Step "完成。日志: $LogFile"
if ($PythonExe) { Info "创建 server venv:  & `"$PythonExe`" -m venv server\.venv" }
} catch {
  Fail $_.Exception.Message
  Write-Host ($_.ScriptStackTrace) -ForegroundColor DarkGray
  Stop-Transcript | Out-Null
  exit 1
}
Stop-Transcript | Out-Null
