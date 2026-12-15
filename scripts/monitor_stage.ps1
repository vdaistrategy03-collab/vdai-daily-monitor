# Called only by the deadline-aware day coordinator. Each child has isolated paths.
param([Parameter(Mandatory=$true)][string]$RequestPath)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)
$req=Get-Content -LiteralPath $RequestPath -Raw -Encoding UTF8 | ConvertFrom-Json
. (Join-Path $PSScriptRoot 'run_daily_report.ps1') -LibraryOnly
$logDir=$req.directory
$runLog=Join-Path $logDir 'control.log'
$timestamp=$req.stamp
$reportDate=$timestamp.Substring(0,10)
$draftDir=$logDir
$reportOutputDir=Join-Path $logDir 'new_features'
$initialReportOutputDir=$reportOutputDir
$python=Join-Path $repoRoot 'tools/pdf-runtime/python.exe'
try {
    switch($req.action){
        'basis' {
            $basis=Get-PublishedReportBasis
            $tip=(& $gitBin -C $repoRoot rev-parse "origin/$branch" | Out-String).Trim()
            if($LASTEXITCODE -ne 0){throw 'Cannot resolve published branch.'}
            @{basis=$basis;tip=$tip} | ConvertTo-Json | Set-Content -LiteralPath $req.output -Encoding UTF8
        }
        'model' {
            $selected=$env:CODEX_MODEL
            if(-not $selected){
                try {$selected=Select-LatestTerra -Models @(Get-TerraCatalog $codexBin) -Effort $reasoningEffort}
                catch {$selected=Get-LastSuccessfulTerra (Join-Path $req.root 'last_successful_terra.json') $reasoningEffort;if(-not $selected){throw}}
            }
            @{model=$selected;effort=$reasoningEffort;binary=$codexBin} | ConvertTo-Json | Set-Content $req.output -Encoding UTF8
        }
        'pass' {
            $model=$req.model
            $autoTerra=$false
            $lastSuccessfulTerra=$null
            $script:passRemainingSeconds=$req.seconds
            $prompt=(Get-Content $promptFile -Raw -Encoding UTF8) + [Environment]::NewLine + $req.prompt
            if($req.PSObject.Properties['compact'] -and $req.compact){
                $prompt=$req.prompt
                $reasoningEffort='low'
            }
            $code=Invoke-CodexExec -Prompt $prompt -Attempt $req.attempt
            exit $code
        }
        'progress' {
            $null=Repair-MonitorSearchRows $req.evidence $req.trace $req.input
            $progress=Get-MonitorProgress -InputPath $req.input -EvidencePath $req.evidence -TracePath $req.trace -QueriesPath (Join-Path $logDir 'executed_queries.json')
            $progress | ConvertTo-Json -Depth 25 -Compress | Set-Content -LiteralPath $req.output -Encoding UTF8
        }
        'validate' {
            $argsForHandoff=@('-File',$validateCoverageHandoffScript,'-Path',$req.handoff,'-ExpectedRunEndKst',$req.run_end,'-Scope',$req.lane,'-HistoryPath',$req.history,'-InputPath',$req.input)
            # Run independent checks on the same frozen draft and fail the whole pass on any error.
            $problems=[Collections.Generic.List[string]]::new()
            try { Invoke-ReportStep -Name handoff -Arguments $argsForHandoff }
            catch { $problems.Add($_.Exception.Message) }
            try { $daily=Test-ReportFormat }
            catch {
                $problems.Add($_.Exception.Message)
                $files=@(Get-ChildItem -LiteralPath $reportOutputDir -Filter "$reportDate*.md" -File)
                $daily=if($files.Count -eq 1){$files[0].FullName}
            }
            if($daily){
                try { Invoke-ReportStep -Name evidence -Arguments @('-File',$validateEvidenceScript,'-Path',$req.evidence,'-HistoryPath',$req.history,'-ReportPath',$daily,'-HandoffPath',$req.handoff,'-ExpectedRunEndKst',$req.run_end,'-Scope',$req.lane,'-InputPath',$req.input) }
                catch { $problems.Add($_.Exception.Message) }
            }
            try { Invoke-ReportStep -Name discovery_validation -Arguments @('-File',$discoveryValidator,'-InputPath',$req.input,'-EvidencePath',$req.evidence,'-HistoryPath',$req.history,'-TracePath',$req.trace,'-Scope',$req.lane) }
            catch { $problems.Add($_.Exception.Message) }
            if($problems.Count){
                $messages=foreach($problem in $problems){
                    $brief=(($problem -split '(?m)\s+At [A-Za-z]:\\|\s+\[stderr:')[0] -replace '\s+',' ').Trim()
                    $brief.Substring(0,[Math]::Min(380,$brief.Length))
                }
                [Console]::Error.WriteLine(($messages -join [Environment]::NewLine))
                exit 1
            }
        }
        'publish' {
            $expectedRemoteTip=$req.tip
            $publishDeadline=[DateTimeOffset]::Parse($req.deadline)
            $daily=Test-ReportFormat
            if((Get-FileHash $daily).Hash -cne $req.hash){throw 'Publication draft changed since assembly.'}
            if($req.dry_run){Write-Host 'Integrated report checked without publishing.';return}
            if([DateTimeOffset]::UtcNow -ge $publishDeadline){throw 'Publication deadline reached.'}
            Publish-Reports -DailyReport $daily
            $published=(& $gitBin "--git-dir=$gitDir" rev-parse HEAD | Out-String).Trim()
            if($LASTEXITCODE -ne 0){throw 'Cannot resolve published commit.'}
            @{tip=$published;sha256=$req.hash} | ConvertTo-Json | Set-Content -LiteralPath $req.output -Encoding UTF8
            Install-PublishedReport -DailyReport $daily
        }
        default {throw "Unknown coordinator action: $($req.action)"}
    }
} finally {
    foreach($dir in $script:ownedTemporaryDirectories){
        $resolved=[IO.Path]::GetFullPath($dir)
        $prefix=[IO.Path]::GetFullPath($tempRoot).TrimEnd('\','/')+'\'
        if($resolved.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase) -and (Split-Path $resolved -Leaf) -in @("tv-ai-daily-git-$instance","tv-ai-daily-worktree-$instance") -and (Test-Path $resolved) -and -not ((Get-Item $resolved).Attributes -band [IO.FileAttributes]::ReparsePoint)){
            Remove-Item -LiteralPath $resolved -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
    if($askpassScript){Remove-Item -LiteralPath $askpassScript -Force -ErrorAction SilentlyContinue}
}
