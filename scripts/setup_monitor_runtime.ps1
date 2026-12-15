# Reproduce the portable Windows x64 runtime without a system Python or pip.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$tools = Join-Path (Split-Path -Parent $PSScriptRoot) 'tools'
$target = Join-Path $tools 'pdf-runtime'

function Test-MonitorRuntime([string]$Directory) {
    $python = Join-Path $Directory 'python.exe'
    if (-not (Test-Path -LiteralPath $python -PathType Leaf)) {
        throw "Missing $python. Check the existing folder before retrying."
    }
    $probe = @'
import sys, sqlite3, pypdf
from pypdf import PdfReader
if sys.version_info[:3] != (3, 12, 10) or pypdf.__version__ != '7.3.1':
    raise SystemExit('Expected Python 3.12.10 and pypdf 7.3.1')
sqlite3.connect(':memory:').execute('CREATE VIRTUAL TABLE t USING fts5(v, tokenize=trigram)')
print('Python 3.12.10, SQLite FTS5 and pypdf 7.3.1 OK')
'@
    & $python -B -X utf8 -c $probe
    if ($LASTEXITCODE -ne 0) { throw 'Runtime check failed.' }
}

function Get-MonitorArchive([string]$Url, [string]$Digest, [string]$Path) {
    Invoke-WebRequest -UseBasicParsing -Uri $Url -OutFile $Path -TimeoutSec 120
    if ((Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -ne $Digest) {
        throw "Unexpected SHA-256 for $Url"
    }
}

if (Test-Path -LiteralPath $target) {
    Test-MonitorRuntime $target
    return
}
if (-not [Environment]::Is64BitOperatingSystem) { throw 'Windows x64 is required.' }
Add-Type -AssemblyName System.IO.Compression.FileSystem
$null = [IO.Directory]::CreateDirectory($tools)
$work = Join-Path $tools ('.runtime-install-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $work
try {
    $runtime = Join-Path $work 'python.zip'
    $wheel = Join-Path $work 'pypdf.whl'
    Get-MonitorArchive 'https://www.python.org/ftp/python/3.12.10/python-3.12.10-embed-amd64.zip' '4ACBED6DD1C744B0376E3B1CF57CE906F9DC9E95E68824584C8099A63025A3C3' $runtime
    Get-MonitorArchive 'https://files.pythonhosted.org/packages/0c/27/855f823c6d03844599493065fe6128070150f623bd009eb1cb6c5aa9f7b3/pypdf-7.3.1-py3-none-any.whl' '2068A8B29C28E498EB1C1FE531C53EF8F9BE323252CB42FB9B3D1D3190EA91C3' $wheel
    $staged = Join-Path $work 'pdf-runtime'
    [IO.Compression.ZipFile]::ExtractToDirectory($runtime, $staged)
    [IO.Compression.ZipFile]::ExtractToDirectory($wheel, $staged)
    Test-MonitorRuntime $staged
    if ((Get-Item -LiteralPath $staged).Parent.FullName -ne $work -or
        [IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($target)) -ne $tools) {
        throw 'Unexpected runtime path.'
    }
    [IO.Directory]::Move($staged, $target)
} finally {
    $dir = Get-Item -LiteralPath $work
    if ($dir.Parent.FullName -eq $tools -and $dir.Name -match '^\.runtime-install-[a-f0-9]{32}$' -and
        -not ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        Remove-Item -LiteralPath $dir.FullName -Recurse -Force
    }
}
