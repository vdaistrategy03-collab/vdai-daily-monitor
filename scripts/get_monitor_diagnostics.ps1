param([int]$Days=14,[string]$OutputPath='')
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$repo=Split-Path $PSScriptRoot -Parent
$start=(Get-Date).Date.AddDays(-$Days)
$tasks=@(Get-ScheduledTask | Where-Object { @($_.Actions | Where-Object { $_.PSObject.Properties['Arguments'] -and $_.Arguments -like ('*'+$repo+'*') }).Count -gt 0 } | ForEach-Object {
    $info=$_ | Get-ScheduledTaskInfo
    [ordered]@{name=$_.TaskName;state=[string]$_.State;last_run=$info.LastRunTime.ToString('o');last_result=$info.LastTaskResult;next_run=$info.NextRunTime.ToString('o');start_when_available=$_.Settings.StartWhenAvailable;wake_to_run=$_.Settings.WakeToRun;logon_type=[string]$_.Principal.LogonType}
})
$eventError=''
try {
    $power=@(Get-WinEvent -FilterHashtable @{LogName='System';ProviderName='Microsoft-Windows-Kernel-General';Id=12,13;StartTime=$start} -ErrorAction Stop | Select-Object TimeCreated,Id,Message)
} catch { $power=@(); $eventError=$_.Exception.Message }
$logs=@(Get-ChildItem (Join-Path $repo 'logs/cron') -Filter 'run_*.log' -File | Select-Object -ExpandProperty Name)
$daysWithoutRun=@(for($day=$start;$day -lt (Get-Date).Date;$day=$day.AddDays(1)) {
    $date=$day.ToString('yyyy-MM-dd')
    $dayDir=Join-Path $repo "logs/cron/days/$date"
    if(-not @($logs | Where-Object { $_ -like "run_${date}_*.log" }).Count -and -not (Test-Path -LiteralPath $dayDir)) { $date }
})
$result=[ordered]@{checked_at=(Get-Date).ToString('o');tasks=$tasks;power_events=$power;event_access_error=$eventError;days_without_run=$daysWithoutRun;note='실행 공백 원인은 전원 이벤트와 함께 판단. 전원이 꺼진 PC는 WakeToRun으로 시작할 수 없음. 과거 실패 로그·게시 이력은 변경하지 않음.'}
$json=$result | ConvertTo-Json -Depth 6
if($OutputPath) { $json | Set-Content -LiteralPath $OutputPath -Encoding UTF8 } else { $json }
