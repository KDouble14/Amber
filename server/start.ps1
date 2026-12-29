<#
.SYNOPSIS
  Amber PC 端服务一键启动：建 venv（Python 3.12 优先）→ 装依赖 → 下载模型（可选）→ 启动。
.EXAMPLE
  powershell -ExecutionPolicy Bypass -File start.ps1
  powershell -ExecutionPolicy Bypass -File start.ps1 -DownloadModel -ModelSource modelscope
#>
[CmdletBinding()]
param(
  [switch] $DownloadModel,
  [ValidateSet('huggingface', 'modelscope', 'auto')] [string] $ModelSource = 'auto',
  [string] $PythonVersion = '3.12',
  # 国内可加 -PipIndex https://mirrors.aliyun.com/pypi/simple/
  [string] $PipIndex = ''
)

$ErrorActionPreference = 'Stop'
$Here = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $Here
$Venv = Join-Path $Here '.venv'
$Py = Join-Path $Venv 'Scripts\python.exe'

function Find-Python {
  # 1) Python Install Manager 指定版本  2) PATH 上的 python  3) py launcher
  $pyMgr = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\py.exe'
  if (Test-Path $pyMgr) {
    $rt = Get-ChildItem (Join-Path $env:LOCALAPPDATA 'Python') -Directory -Filter "pythoncore-$PythonVersion*" -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($rt) { return (Join-Path $rt.FullName 'python.exe') }
    Write-Host "未找到 Python $PythonVersion，尝试用 Python Install Manager 安装..." -ForegroundColor Yellow
    & $pyMgr install $PythonVersion
    $rt = Get-ChildItem (Join-Path $env:LOCALAPPDATA 'Python') -Directory -Filter "pythoncore-$PythonVersion*" -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($rt) { return (Join-Path $rt.FullName 'python.exe') }
  }
  $rtBin = Join-Path $env:LOCALAPPDATA 'Python\bin\python.exe'
  if (Test-Path $rtBin) { return $rtBin }
  foreach ($cand in @('python.exe', 'python3.exe')) {
    $cmd = Get-Command $cand -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
  }
  throw '未找到 Python。请安装 Python 3.10–3.13（推荐 Python Install Manager: winget install Python.InstManager）'
}

if (-not (Test-Path $Py)) {
  Write-Host "`n==> 创建 venv: $Venv" -ForegroundColor Cyan
  $python = Find-Python
  Write-Host "    使用 $python"
  & $python -m venv $Venv
}

Write-Host "`n==> 安装依赖 (requirements.txt)" -ForegroundColor Cyan
$extra = @()
if ($PipIndex) { $extra = @('-i', $PipIndex) }
& $Py -m pip install --upgrade pip @extra | Out-Null
& $Py -m pip install -r (Join-Path $Here 'requirements.txt') @extra
if ($LASTEXITCODE -ne 0) { throw 'pip install 失败' }
if ($DownloadModel -and $ModelSource -ne 'huggingface') {
  # ModelScope 镜像需要 modelscope 包（不在 requirements.txt 里，按需装）
  & $Py -m pip install modelscope @extra | Out-Null
}

if ($DownloadModel) {
  Write-Host "`n==> 下载 Chinese-CLIP 模型 ($ModelSource)" -ForegroundColor Cyan
  & $Py (Join-Path $Here 'download_model.py') --source $ModelSource
  $envFile = Join-Path $Here '.env'
  $local = Join-Path $Here 'models\chinese-clip-vit-base-patch16'
  if ((Test-Path $envFile) -and (Test-Path $local) -and -not (Select-String -Path $envFile -Pattern '^AMBER_MODEL_ID=' | Where-Object { $_.Line -match 'models' })) {
    (Get-Content $envFile) -replace '^AMBER_MODEL_ID=.*', "AMBER_MODEL_ID=$local" | Set-Content -Encoding UTF8 $envFile
    Write-Host "    已把 .env 的 AMBER_MODEL_ID 指向本地模型目录"
  }
}

if (-not (Test-Path (Join-Path $Here '.env'))) {
  Copy-Item (Join-Path $Here '.env.example') (Join-Path $Here '.env')
  Write-Host "`n已从 .env.example 生成 .env，请先修改 AMBER_TOKEN 再启动。" -ForegroundColor Yellow
  exit 1
}

Write-Host "`n==> 本机 IP（手机端「设置 → PC 地址」填 http://<IP>:8000）" -ForegroundColor Cyan
Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
  Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' } |
  Select-Object InterfaceAlias, IPAddress | Format-Table -AutoSize | Out-String | Write-Host

Write-Host "==> 启动 Amber 编码服务（Ctrl+C 停止）" -ForegroundColor Cyan
& $Py (Join-Path $Here 'app.py')
