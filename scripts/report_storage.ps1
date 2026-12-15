# Published reports and recoverable unpublished drafts are kept separately.
function Export-GitReportBlob {
    param([string]$RepoRoot,[string]$Revision,[string]$RelativePath,[string]$Destination,[string]$GitBin='git')
    if($RelativePath -notmatch '^new_features/(?:latest|\d{4}-\d{2}-\d{2}(?:_[^/\\]+)?)\.md$') { throw "Unsafe report path: $RelativePath" }
    if($Revision -notmatch '^[0-9a-f]{40,64}$') { throw 'Resolve published revision to a commit first.' }
    $psi=[Diagnostics.ProcessStartInfo]::new()
    $psi.FileName=$GitBin
    $psi.Arguments='-C "'+$RepoRoot+'" show "'+$Revision+':'+$RelativePath+'"'
    $psi.UseShellExecute=$false; $psi.RedirectStandardOutput=$true; $psi.RedirectStandardError=$true
    $process=[Diagnostics.Process]::Start($psi)
    $errorTask=$process.StandardError.ReadToEndAsync()
    $stream=[IO.File]::Create($Destination)
    try { $process.StandardOutput.BaseStream.CopyTo($stream) } finally { $stream.Dispose() }
    $process.WaitForExit()
    if($process.ExitCode -ne 0) { throw "Cannot export report: $RelativePath. $($errorTask.Result)" }
    $process.Dispose()
}
function Restore-PublishedReports {
    param([string]$RepoRoot,[string]$Revision,[string]$ArchiveRoot,[string]$GitBin='git')
    $repo=[IO.Path]::GetFullPath($RepoRoot).TrimEnd('\','/')
    $reportDir=Join-Path $repo 'new_features'
    $archive=[IO.Path]::GetFullPath($ArchiveRoot)
    if(-not $archive.StartsWith($repo+[IO.Path]::DirectorySeparatorChar,[StringComparison]::OrdinalIgnoreCase) -or $archive.StartsWith($reportDir,[StringComparison]::OrdinalIgnoreCase)) { throw 'Archive must be inside workspace and outside new_features.' }
    if(Test-Path -LiteralPath $archive) { throw 'Use a fresh archive directory.' }
    $snapshot=Join-Path $archive 'published_snapshot'; $drafts=Join-Path $archive 'unpublished'
    New-Item -ItemType Directory -Path $snapshot,$drafts -Force | Out-Null
    $commit=(& $GitBin -C $repo rev-parse --verify "$Revision^{commit}" | Out-String).Trim()
    if($LASTEXITCODE -ne 0) { throw 'Cannot resolve published revision.' }
    $oldEncoding=[Console]::OutputEncoding
    try {
        [Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)
        $paths=@(& $GitBin -C $repo -c core.quotepath=false ls-tree -r --name-only $commit -- new_features)
        if($LASTEXITCODE -ne 0) { throw 'Cannot list published reports.' }
    } finally { [Console]::OutputEncoding=$oldEncoding }
    $expected=@{}
    foreach($path in $paths) {
        if($path -notmatch '^new_features/(?:latest|\d{4}-\d{2}-\d{2}(?:_[^/\\]+)?)\.md$') { continue }
        $name=Split-Path $path -Leaf; $destination=Join-Path $snapshot $name
        Export-GitReportBlob $repo $commit $path $destination $GitBin
        $expected[$name]=(Get-FileHash -LiteralPath $destination -Algorithm SHA256).Hash
    }
    if(-not $expected.ContainsKey('latest.md')) { throw 'Published snapshot has no latest.md; local files untouched.' }
    $manifest=@()
    foreach($file in @(Get-ChildItem -LiteralPath $reportDir -Filter '*.md' -File)) {
        if($file.Name -notmatch '^(latest|\d{4}-\d{2}-\d{2}(?:_.+)?)\.md$') { continue }
        if($file.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Report symlinks are not supported.' }
        $hash=(Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash
        if(-not $expected.ContainsKey($file.Name) -or $expected[$file.Name] -ne $hash) {
            $source=[IO.Path]::GetFullPath($file.FullName); $target=[IO.Path]::GetFullPath((Join-Path $drafts $file.Name))
            if((Split-Path $source -Parent) -ne $reportDir -or (Split-Path $target -Parent) -ne $drafts) { throw 'Archive path escaped its intended directory.' }
            Move-Item -LiteralPath $source -Destination $target
            $manifest+=@{name=$file.Name;sha256=$hash;archive=$target}
        }
    }
    foreach($name in $expected.Keys) { Copy-Item -LiteralPath (Join-Path $snapshot $name) -Destination (Join-Path $reportDir $name) -Force }
    [ordered]@{published_commit=$commit;archived=$manifest;restored_count=$expected.Count} | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $archive 'manifest.json') -Encoding UTF8
    Write-Host "Published reports restored: $($expected.Count); unpublished files preserved: $($manifest.Count); archive: $archive"
}
