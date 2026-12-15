# Shared by the Windows scheduler and the optional pwsh-based shell runner.
function Get-TerraCatalog {
    param([string]$CodexBin)
    $psi = [Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $CodexBin
    $psi.Arguments = 'app-server'
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $p = [Diagnostics.Process]::new()
    $p.StartInfo = $psi
    try {
        [void]$p.Start()
        $stderr = $p.StandardError.ReadToEndAsync()
        $deadline = [DateTime]::UtcNow.AddSeconds(45)
        function Send-CatalogRpc($request) {
            $p.StandardInput.WriteLine(($request | ConvertTo-Json -Compress -Depth 8))
            $p.StandardInput.Flush()
        }
        function Read-CatalogRpc($id) {
            while ([DateTime]::UtcNow -lt $deadline) {
                $line = $p.StandardOutput.ReadLineAsync()
                $remaining = [Math]::Max(1, [int]($deadline - [DateTime]::UtcNow).TotalMilliseconds)
                if (-not $line.Wait($remaining)) { throw 'Model catalog timed out.' }
                if ($null -eq $line.Result) { throw 'Model catalog process closed.' }
                $msg = $line.Result | ConvertFrom-Json
                if ($msg.PSObject.Properties['id'] -and $msg.id -eq $id) {
                    if ($msg.PSObject.Properties['error']) { throw ($msg.error | ConvertTo-Json -Compress) }
                    return $msg.result
                }
            }
            throw 'Model catalog timed out.'
        }
        Send-CatalogRpc @{id=1; method='initialize'; params=@{clientInfo=@{name='tv_monitor';version='1.0'}}}
        $null = Read-CatalogRpc 1
        Send-CatalogRpc @{method='initialized'}
        $cursor = $null
        $id = 2
        do {
            Send-CatalogRpc @{id=$id;method='model/list';params=@{limit=100;includeHidden=$false;cursor=$cursor}}
            $page = Read-CatalogRpc $id
            $page.data
            $cursor = $page.nextCursor
            $id++
        } while ($cursor)
    } finally {
        if ($p.Id -and -not $p.HasExited) { $p.Kill(); $p.WaitForExit() }
        $p.Dispose()
    }
}

function Select-LatestTerra {
    param([object[]]$Models, [string]$Effort='high')
    $eligible = @($Models | Where-Object {
        $_.model -match '^gpt-\d+(?:\.\d+)*-terra$' -and
        @($_.supportedReasoningEfforts.reasoningEffort) -contains $Effort
    } | Sort-Object { [version](($_.model -replace '^gpt-|\-terra$','') + '.0') } -Descending)
    if (-not $eligible.Count) { throw "No Terra model supports $Effort in the current catalog." }
    return $eligible[0].model
}

function Get-LastSuccessfulTerra {
    param([string]$StatePath, [string]$Effort)
    if (Test-Path -LiteralPath $StatePath) {
        try {
            $state = Get-Content -LiteralPath $StatePath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($state.model -match '^gpt-\d+(?:\.\d+)*-terra$' -and $state.effort -eq $Effort) { return $state.model }
        } catch { Write-Warning 'Last successful Terra state is unreadable.' }
    }
    return $null
}
