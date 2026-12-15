# Process/control-loop helpers. No side effects when imported.
function Test-MonitorCheckpoint {
    param($Checkpoint,[string]$HistoryPath,[string]$InputPath,[string]$PublishedBasis,[string]$ExpectedRunEnd)
    if($Checkpoint.run_end_kst -cne $ExpectedRunEnd -or $Checkpoint.published_basis -cne $PublishedBasis){throw 'Checkpoint run/window no longer matches the published baseline.'}
    if((Get-FileHash -LiteralPath $HistoryPath).Hash -cne $Checkpoint.history_hash -or (Get-FileHash -LiteralPath $InputPath).Hash -cne $Checkpoint.discovery_hash){throw 'Checkpoint immutable inputs changed; refusing resume.'}
}
function Invoke-MonitorProcess {
    param([string]$FileName,[string[]]$Arguments,[string]$WorkingDirectory,[string]$LogPrefix,[int]$TimeoutSeconds=900)
    $psi=[Diagnostics.ProcessStartInfo]::new()
    $psi.FileName=$FileName
    $psi.Arguments=($Arguments | ForEach-Object { ConvertTo-CommandLineArg $_ }) -join ' '
    $psi.WorkingDirectory=$WorkingDirectory
    $psi.UseShellExecute=$false;$psi.RedirectStandardOutput=$true;$psi.RedirectStandardError=$true
    $psi.StandardOutputEncoding=[Text.Encoding]::UTF8;$psi.StandardErrorEncoding=[Text.Encoding]::UTF8
    $process=[Diagnostics.Process]::new();$process.StartInfo=$psi
    try {
        [void]$process.Start()
        $out=$process.StandardOutput.ReadToEndAsync();$err=$process.StandardError.ReadToEndAsync()
        $timedOut=-not $process.WaitForExit($TimeoutSeconds*1000)
        if($timedOut) {
            try { if(-not $process.HasExited){ & taskkill.exe /PID $process.Id /T /F *> $null } }
            catch { if(-not $process.HasExited){throw} }
            $process.WaitForExit()
        }
        $stdout=$out.Result;$stderr=$err.Result
        [IO.File]::WriteAllText($LogPrefix+'.stdout.txt',$stdout,[Text.UTF8Encoding]::new($true))
        [IO.File]::WriteAllText($LogPrefix+'.stderr.txt',$stderr,[Text.UTF8Encoding]::new($true))
        $code=if($timedOut){124}else{$process.ExitCode}
        $detail=($stderr+"`n"+$stdout).Trim()
        if($detail.Length -gt 2400){$detail=$detail.Substring($detail.Length-2400)}
        return [pscustomobject]@{exit_code=$code;timed_out=$timedOut;detail=$detail;stdout_path=$LogPrefix+'.stdout.txt';stderr_path=$LogPrefix+'.stderr.txt'}
    } finally { $process.Dispose() }
}

function Invoke-MonitorWorkLoop {
    param([scriptblock]$GetProgress,[scriptblock]$RunPass,[scriptblock]$Validate,[scriptblock]$Log,
        [int]$MaxPasses=120,[int]$MaxNoProgress=3,[int]$MaxMinutes=240,[int]$StartPass=1)
    $deadline=[DateTime]::UtcNow.AddMinutes($MaxMinutes)
    $stalls=0;$validationError='';$lastPending=[int]::MaxValue
    for($pass=$StartPass;$pass -lt ($StartPass+$MaxPasses);$pass++) {
        if([DateTime]::UtcNow -ge $deadline){ & $Log 'Workflow time budget exhausted; checkpoint preserved.';return 124 }
        $progress=& $GetProgress
        $phase=if($progress.pending_count -gt 0){'research'}elseif($validationError){'repair'}else{'compose'}
        & $Log "work_pass=$pass phase=$phase pending=$($progress.pending_count)"
        $remainingSeconds=[Math]::Max(1,[int]($deadline-[DateTime]::UtcNow).TotalSeconds)
        $result=& $RunPass $pass $phase $progress $validationError $remainingSeconds
        if($result -eq 75){return 75}
        $after=& $GetProgress
        if($phase -ne 'research' -and $result -eq 0) {
            try { & $Validate | Out-Null; & $Log 'All publication validators passed.';return 0 }
            catch { $validationError=$_.Exception.Message; & $Log "Validation requires repair: $validationError" }
        }
        # Research completion is progress, never publication. Final validation gates exit 0.
        if($after.pending_count -lt $progress.pending_count){$stalls=0}
        else{$stalls++}
        if($result -ne 0){ & $Log "Work pass failed with exit $result; preserving evidence for retry." }
        if($result -eq 124 -and [DateTime]::UtcNow -ge $deadline){ & $Log 'failure_reason=workflow_timeout';return 124 }
        if($stalls -ge $MaxNoProgress){ & $Log "No validated progress after $stalls passes; stopping without publication."; & $Log 'failure_reason=no_progress';return 2 }
        $lastPending=$after.pending_count
    }
    & $Log 'failure_reason=pass_limit'
    & $Log 'Work pass limit reached; checkpoint preserved.'
    return 1
}
