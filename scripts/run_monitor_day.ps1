param([switch]$PrepareOnly,[switch]$NoPublish,[string]$LogDir='',[switch]$MeasureResearch,[switch]$ResumeTv,[switch]$IncludeRegulation,[string]$IndexFrom='')
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$repo=Split-Path -Parent $PSScriptRoot
$python=Join-Path $repo 'tools/pdf-runtime/python.exe'
if(-not (Test-Path -LiteralPath $python)){throw 'Missing embedded Python runtime: tools/pdf-runtime/python.exe'}
if(($ResumeTv -or $IncludeRegulation) -and -not $MeasureResearch){throw 'Measurement flags require -MeasureResearch'}
$testing=$PrepareOnly -or $NoPublish -or ($MeasureResearch -and -not $ResumeTv)
if(-not $LogDir){
    $LogDir=if($testing){Join-Path $repo 'logs/qa/split'}elseif($env:CODEX_LOG_DIR){$env:CODEX_LOG_DIR}else{Join-Path $repo 'logs/cron'}
}
$LogDir=[IO.Path]::GetFullPath($LogDir)
if($testing -and $LogDir.TrimEnd('\') -eq (Join-Path $repo 'logs/cron')){throw 'Use a separate log directory for dry runs.'}
New-Item -ItemType Directory -Path $LogDir -Force|Out-Null
$lockPath=if($testing){Join-Path $LogDir 'qa.lock'}else{Join-Path ([IO.Path]::GetTempPath()) 'vdai-daily-monitor-cron.lock'}
try {$guard=[IO.File]::Open($lockPath,[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)}
catch [IO.IOException] {Write-Host 'Another run holds the report lock. No duplicate work.';exit 0}
try {
    if($MeasureResearch){
        $options=@('-B','-X','utf8',(Join-Path $PSScriptRoot 'measure_monitor_research.py'),'--root',$LogDir)
        if($ResumeTv){$options+='--resume-tv'}
        if($IncludeRegulation){$options+='--include-regulation'}
        if($IndexFrom){$options+=@('--index-from',$IndexFrom)}
        & $python @options
        exit $LASTEXITCODE
    }
    $options=@('-B','-X','utf8',(Join-Path $PSScriptRoot 'monitor_day.py'),'--root',$LogDir)
    if($PrepareOnly){$options+=@('--prepare-only')}
    if($NoPublish){$options+=@('--dry-run')}
    & $python @options
    exit $LASTEXITCODE
} finally {$guard.Dispose()}
