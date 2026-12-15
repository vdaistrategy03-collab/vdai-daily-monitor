Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'report_storage.ps1')
$root=Join-Path ([IO.Path]::GetTempPath()) ('vdai-storage-test-'+[guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path (Join-Path $root 'new_features') -Force | Out-Null
function Check { param([bool]$ok,[string]$name) if(-not $ok){throw "FAIL: $name"}; Write-Host "PASS: $name" }
try {
    & git -C $root init -q
    & git -C $root config user.name fixture
    & git -C $root config user.email fixture@example.test
    $daily=Join-Path $root 'new_features/2026-11-21_게시본.md'
    $latest=Join-Path $root 'new_features/latest.md'
    [IO.File]::WriteAllText($daily,"게시된 한국어 리포트`n",[Text.UTF8Encoding]::new($false))
    Copy-Item -LiteralPath $daily -Destination $latest
    & git -C $root add new_features
    & git -C $root commit -m fixture -q
    $hash=(Get-FileHash $latest).Hash
    [IO.File]::WriteAllText($latest,'failed draft',[Text.UTF8Encoding]::new($false))
    [IO.File]::WriteAllText((Join-Path $root 'new_features/2026-11-30.md'),'draft A')
    [IO.File]::WriteAllText((Join-Path $root 'new_features/2026-11-30_중복.md'),'draft B')
    $archive=Join-Path $root 'logs/archive'
    Restore-PublishedReports $root HEAD $archive
    Check ((Get-FileHash $latest).Hash -eq $hash) 'published latest restored byte-for-byte including UTF-8'
    Check (@(Get-ChildItem (Join-Path $root 'new_features') -File).Count -eq 2) 'unpublished duplicate dates removed from published directory'
    Check (@(Get-ChildItem (Join-Path $archive 'unpublished') -File).Count -eq 3) 'all drafts preserved, none deleted'
    $manifest=Get-Content (Join-Path $archive 'manifest.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    Check ($manifest.archived.Count -eq 3) 'archive manifest records each preserved draft'
    $failure=''; try { Restore-PublishedReports $root HEAD (Join-Path $root '../unsafe') } catch { $failure=$_.Exception.Message }
    Check ($failure -match 'inside workspace') 'archive cannot escape workspace'
    $second=Join-Path $root 'logs/second'
    Restore-PublishedReports $root HEAD $second
    $manifest=Get-Content (Join-Path $second 'manifest.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    Check ($manifest.archived.Count -eq 0) 'unchanged published files are not misidentified as drafts'
} finally {
    $resolved=[IO.Path]::GetFullPath($root)
    $prefix=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\','/')+[IO.Path]::DirectorySeparatorChar
    if($resolved.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase) -and (Split-Path $resolved -Leaf) -like 'vdai-storage-test-*') { Remove-Item -LiteralPath $resolved -Recurse -Force }
}
