# Preserve the existing scheduled account, power/network settings and registration paths.
[CmdletBinding(SupportsShouldProcess=$true)]
param([switch]$RetryOnly)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$repo=Split-Path $PSScriptRoot -Parent
$runner=Join-Path $PSScriptRoot 'run_monitor_day.ps1'
$names=if($RetryOnly){@('DailyTvMonitorRetry')}else{@('DailyTvMonitor','DailyTvMonitorRetry')}
$backup=Join-Path $repo ('logs/maintenance/schedules/'+(Get-Date -Format 'yyyyMMdd_HHmmss'))
$definitions=@{}
foreach($name in $names){
    $old=Get-ScheduledTask -TaskName $name -TaskPath '\'
    if($old.State -eq 'Running'){throw "Wait for $name to exit before switching."}
    $definitions[$name]=Export-ScheduledTask -TaskName $name -TaskPath '\'
}
if(-not $PSCmdlet.ShouldProcess(($names -join ', '),'Install split day coordinator')){return}
New-Item -ItemType Directory -Path $backup -Force|Out-Null
$changed=@()
try {
    foreach($name in $names){
        $definitions[$name] | Set-Content -LiteralPath (Join-Path $backup "$name.xml") -Encoding Unicode
        [xml]$xml=$definitions[$name]
        $action=$xml.Task.Actions.Exec
        $action.Command='powershell.exe'
        $action.Arguments='-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File "'+$runner+'"'
        if($name -eq 'DailyTvMonitorRetry'){
            $trigger=@($xml.Task.Triggers.CalendarTrigger | Where-Object {$_.SelectSingleNode("*[local-name()='Repetition']")})[0]
            $trigger.StartBoundary='2026-12-14T07:10:00+09:00'
            $trigger.Repetition.Interval='PT10M'
            $trigger.Repetition.Duration='PT8H40M'
            $trigger.Repetition.StopAtDurationEnd='false'
            $final=@($xml.Task.Triggers.CalendarTrigger | Where-Object {$_.StartBoundary -match 'T08:53:'})
            if(-not $final.Count){
                $closing=$trigger.CloneNode($true)
                [void]$closing.RemoveChild($closing.Repetition)
                $closing.StartBoundary='2026-12-14T08:53:00+09:00'
                [void]$xml.Task.Triggers.AppendChild($closing)
            }
        }
        $xml.Task.Settings.ExecutionTimeLimit='PT4H'
        Register-ScheduledTask -TaskName $name -TaskPath '\' -Xml $xml.OuterXml -Force | Out-Null
        $changed+=$name
        $task=Get-ScheduledTask -TaskName $name -TaskPath '\'
        if(-not $task.Settings.Enabled -or $task.Actions.Arguments -ne $action.Arguments){throw "Activation check failed: $name"}
        Write-Host "$name -> $runner"
    }
    Write-Host "Prior definitions: $backup"
} catch {
    foreach($name in $changed){Register-ScheduledTask -TaskName $name -TaskPath '\' -Xml $definitions[$name] -Force|Out-Null}
    throw
}
