param(
    [string]$LogDir = (Join-Path $PSScriptRoot '..\logs\cron'),
    [string]$ReportDate = ([DateTimeOffset]::UtcNow.ToOffset([TimeSpan]::FromHours(9)).ToString('yyyy-MM-dd')),
    [switch]$Json
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'report_audit_common.ps1')
function Get-MonitorResearchTiming {
    param([string]$Folder,[DateTimeOffset]$Start,[int]$TargetMinutes)
    $events=Join-Path $Folder 'activity.jsonl'
    if(-not (Test-Path -LiteralPath $events)){return}
    # A drafting retry must not move the end of research forward.
    foreach($line in [IO.File]::ReadLines($events,[Text.Encoding]::UTF8)){
        if($line -notmatch '"state"\s*:\s*"(editing|composing|research_checked)"'){continue}
        try {
            $event=$line | ConvertFrom-Json -ErrorAction Stop
            if($event.state -notin @('editing','composing','research_checked')){continue}
            if(-not $event.PSObject.Properties['deferred'] -or $event.deferred -ne 0){return}
            $end=[DateTimeOffset]::Parse($event.at)
        } catch {continue}
        $elapsed=($end-$Start).TotalSeconds
        if($elapsed -lt 0){return}
        return [ordered]@{
            started=$Start.ToString('o'); ended=$end.ToString('o')
            elapsed_seconds=[Math]::Round($elapsed,3)
            within_target=($elapsed -le 60*$TargetMinutes)
        }
    }
}
$successes = @(); $attempts = @()
if (Test-Path -LiteralPath $LogDir) {
    $logs=@(Get-ChildItem -LiteralPath $LogDir -Filter 'run_*.log' -File | Sort-Object Name -Descending)
    $attempts=@($logs | Where-Object Name -Like "run_${ReportDate}_*.log" | Select-Object -ExpandProperty Name)
    foreach ($log in $logs) {
        $text = Get-RunControlText -Path $log.FullName
        $date = [regex]::Match($log.Name, '^run_(\d{4}-\d{2}-\d{2})_').Groups[1].Value
        if (Test-PublishedRunLog $text) {
            $successes += [pscustomobject]@{ date=$date; log=$log.FullName }
            if($date -le $ReportDate){break}
        }
    }
}
$published = @($successes | Where-Object { $_.date -eq $ReportDate }).Count -gt 0
$statePath = Join-Path $LogDir 'monitor_status.json'
$state = if (Test-Path -LiteralPath $statePath) { Get-Content -LiteralPath $statePath -Raw -Encoding UTF8 | ConvertFrom-Json } else { $null }
$result = [ordered]@{
    report_date=$ReportDate
    published=$published
    status=$(if ($published) { '게시 완료' } elseif ($state -and $state.report_date -eq $ReportDate) { $state.status } elseif ($attempts.Count) { '실행 기록 있음·게시 성공 없음' } else { '실행 기록 없음·게시 확인 필요' })
    last_published_date=$(if ($successes.Count) { $successes[0].date } else { $null })
    attempts=$attempts
    detail=$(if ($state -and $state.report_date -eq $ReportDate) { $state.detail } else { '' })
    alert_file=(Join-Path $LogDir 'alerts.jsonl')
}
$day=Join-Path $LogDir ('days/'+$ReportDate)
if(Test-Path -LiteralPath $day){
    $result.deadlines_kst=[ordered]@{regulation_research='08:40';regulation_validation='08:52';release='09:00'}
    $limits=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'monitor_limits.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $result.research_target_minutes=[int]$limits.research_target_minutes
    $dayFile=Join-Path $day 'day.json'
    $started=$null
    if(Test-Path -LiteralPath $dayFile){
        $job=Get-Content -LiteralPath $dayFile -Raw -Encoding UTF8 | ConvertFrom-Json
        if($job.PSObject.Properties['stamp'] -and $job.stamp -match '^\d{4}-\d\d-\d\d_\d\d-\d\d-\d\d$'){
            $started=[DateTimeOffset]::ParseExact($job.stamp+' +09:00','yyyy-MM-dd_HH-mm-ss zzz',[Globalization.CultureInfo]::InvariantCulture)
        }
    }
    foreach($name in @('tv','regulation')){
        $folder=Join-Path $day $name
        $statusFile=Join-Path $folder 'status.json'
        if(-not (Test-Path -LiteralPath $statusFile)){continue}
        $lane=Get-Content -LiteralPath $statusFile -Raw -Encoding UTF8 | ConvertFrom-Json
        $packets=@(Get-ChildItem -LiteralPath (Join-Path $folder 'work') -Directory -ErrorAction SilentlyContinue | Where-Object Name -Match '^\d+$')
        $imported=@($packets | Where-Object {Test-Path -LiteralPath (Join-Path $_.FullName 'imported')}).Count
        $progressFile=Join-Path $folder 'progress.json'
        $originalFile=Join-Path $folder 'original_progress.json'
        $progress=if(Test-Path -LiteralPath $progressFile){Get-Content -LiteralPath $progressFile -Raw -Encoding UTF8 | ConvertFrom-Json}else{$null}
        $resolutionFile=Join-Path $folder 'resolution.json'
        $resolution=if((Test-Path -LiteralPath $resolutionFile) -and (Test-Path -LiteralPath $progressFile) -and
            (Get-Item $resolutionFile).LastWriteTimeUtc -ge (Get-Item $progressFile).LastWriteTimeUtc){
            Get-Content -LiteralPath $resolutionFile -Raw -Encoding UTF8 | ConvertFrom-Json
        }else{$null}
        $queueFile=Join-Path $folder 'draft/repair_queue.json'
        $queue=if(Test-Path -LiteralPath $queueFile){Get-Content -LiteralPath $queueFile -Raw -Encoding UTF8 | ConvertFrom-Json}
        $result[$name]=[ordered]@{
            state=$lane.state; updated=$lane.at
            report_generation=[ordered]@{
                verified=(Test-Path -LiteralPath (Join-Path $folder 'verified.json'))
                blocked=($lane.state -eq 'repair_blocked')
                attempt=$(if($lane.PSObject.Properties['attempt']){$lane.attempt}elseif($queue){$queue.attempt})
                items=$(if($lane.PSObject.Properties['items']){$lane.items}elseif($queue -and $queue.PSObject.Properties['items']){$queue.items})
                remaining_candidates=$(if($lane.state -eq 'editing' -and $lane.PSObject.Properties['remaining']){$lane.remaining}elseif($queue -and $queue.PSObject.Properties['remaining_candidates']){$queue.remaining_candidates})
                issues=$(if($queue){$queue.counts})
            }
            research_timing=$(if($started){Get-MonitorResearchTiming $folder $started $result.research_target_minutes})
            packets_imported=$imported; packets_pending_import=($packets.Count-$imported)
            original_pages=$(if(Test-Path -LiteralPath $originalFile){Get-Content -LiteralPath $originalFile -Raw -Encoding UTF8 | ConvertFrom-Json})
            last_checked_pending=$(if($resolution){$resolution.active}else{if($progress){$progress.pending_count}else{$null}})
            outstanding_gaps=$(if($resolution){@($resolution.gaps).Count}else{$null})
            missing_proof=$(if($resolution){@($resolution.blocked).Count}else{$null})
            executed_queries=$(if($progress){$progress.executed_query_count}else{$null})
            detail=[string]$(foreach($key in @('detail','reason','error')){if($lane.PSObject.Properties[$key]){$lane.$key;break}})
        }
    }
    # The previous coordinator status can outlive a successful draft repair.
    if(-not $published -and $result.Contains('tv') -and $result.status -in @('incomplete','running')){
        switch($result.tv.state){
            'verified' {
                if($result.tv.report_generation.verified){
                    $result.status='TV 보고서 검증 완료·게시 대기'
                    $result.detail='TV 보고서 검증은 완료됐으며 게시 성공 기록을 기다리고 있습니다.'
                }
            }
            'editing' {$result.status='TV 기사 검토 중';$result.detail='후보별 근거와 본문을 저장하고 있습니다.'}
            'composing' {$result.status='TV 보고서 작성·검증 중';$result.detail='저장한 초안에서 이어서 작업하고 있습니다.'}
            'repair_blocked' {$result.status='TV 보고서 자동 수정 중단';$result.detail=$result.tv.detail}
        }
    }
    $receipt=Join-Path $day 'publication.json'
    if(Test-Path -LiteralPath $receipt){
        $result.release=Get-Content -LiteralPath $receipt -Raw -Encoding UTF8 | ConvertFrom-Json | Select-Object kind,issued_at,report,regulation_deferred,mode
    }
}
if ($Json) { $result | ConvertTo-Json -Depth 7 } else { [pscustomobject]$result | Format-List }
if (-not $published) { exit 1 }
