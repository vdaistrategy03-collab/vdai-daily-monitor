function Get-OfficialSourceSnapshots {
    param([string[]]$Urls,[string]$Directory,[int]$TimeoutSeconds=20,[switch]$Offline,[string]$PdfCache='',[switch]$RetryPass)
    $again=[Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
    New-Item -ItemType Directory -Path $Directory -Force | Out-Null
    Add-Type -AssemblyName System.Net.Http
    $oldLimit=[Net.ServicePointManager]::DefaultConnectionLimit
    [Net.ServicePointManager]::DefaultConnectionLimit=[Math]::Max(16,$oldLimit)
    $client=[Net.Http.HttpClient]::new()
    $client.Timeout=[TimeSpan]::FromSeconds($TimeoutSeconds)
    $client.DefaultRequestHeaders.UserAgent.ParseAdd('TVMonitor/1.0 source review')
    try {
        # Refill only the completed slots. One slow host must not hold back the next group.
        $offset=0
        $requests=[Collections.Generic.List[object]]::new()
        while($offset -lt $Urls.Count -or $requests.Count){
                while($offset -lt $Urls.Count -and $requests.Count -lt 16){
                    $nextUrl=$Urls[$offset]
                    $offset++
                    $requests.Add(@{url=$nextUrl;task=$(if(-not $Offline){$client.GetAsync($nextUrl)}else{$null})})
                }
                $ready=0
                if(-not $Offline){
                    $ready=[Threading.Tasks.Task]::WaitAny([Threading.Tasks.Task[]]@($requests | ForEach-Object {$_.task}))
                }
                $request=$requests[$ready]
                $requests.RemoveAt($ready)
                $url=$request.url; $id=(Get-DiscoveryId $url).Substring(0,16)
                $row=[ordered]@{url=$url;status='not_run';checked_at_utc=[DateTimeOffset]::UtcNow.ToString('o');http_status=0;final_url='';raw_path='';sha256='';text_path='';text_sha256='';title='';last_modified='';error='';attempts=1;first_error=''}
                $response=$null
                if(-not $Offline) {
                    try {
                        $response=$request.task.GetAwaiter().GetResult()
                        if([int]$response.StatusCode -eq 308 -and $response.Headers.Location){
                            $target=[uri]::new($response.RequestMessage.RequestUri,$response.Headers.Location)
                            if($target.Scheme -eq 'https' -and $target.Authority -eq $response.RequestMessage.RequestUri.Authority){
                                $response.Dispose()
                                $response=$null
                                $response=$client.GetAsync($target).GetAwaiter().GetResult()
                            }
                        }
                        $row.http_status=[int]$response.StatusCode; $row.final_url=$response.RequestMessage.RequestUri.AbsoluteUri
                        if(-not $response.IsSuccessStatusCode) { throw "HTTP_$($row.http_status)" }
                        $type=[string]$response.Content.Headers.ContentType.MediaType
                        $bytes=$response.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult()
                        $raw=Join-Path $Directory ($id+'.raw'); [IO.File]::WriteAllBytes($raw,$bytes)
                        $row.raw_path=$raw; $row.sha256=(Get-FileHash -LiteralPath $raw).Hash
                        if($type -match 'pdf|octet-stream') {
                            $python=Join-Path $PSScriptRoot '../tools/pdf-runtime/python.exe'
                            $extractor=Join-Path $PSScriptRoot 'extract_source_pdf.py'
                            $textPath=Join-Path $Directory ($id+'.txt')
                            if(-not (Test-Path $python)){throw 'PDF extractor unavailable; official text fallback required.'}
                            $psi=[Diagnostics.ProcessStartInfo]::new()
                            $psi.FileName=$python;$psi.Arguments='"'+$extractor+'" "'+$raw+'" "'+$textPath+'"'
                            if($PdfCache){$psi.Arguments+=' "'+$PdfCache+'"'}
                            $psi.UseShellExecute=$false;$psi.CreateNoWindow=$true
                            $psi.RedirectStandardError=$true;$psi.RedirectStandardOutput=$true
                            $proc=[Diagnostics.Process]::Start($psi)
                            try {
                                $err=$proc.StandardError.ReadToEndAsync();$out=$proc.StandardOutput.ReadToEndAsync()
                                if(-not $proc.WaitForExit(60000)){$proc.Kill();throw 'PDF extraction timeout; fallback required.'}
                                if($proc.ExitCode -ne 0){throw ('PDF extraction failed; fallback required: '+$err.Result)}
                                $row.text_path=$textPath;$row.text_sha256=(Get-FileHash $textPath).Hash
                                if($response.Content.Headers.LastModified) { $row.last_modified=[string]$response.Content.Headers.LastModified }
                                $row.title='PDF original document';$row.status='success'
                                [pscustomobject]$row
                            } finally {$proc.Dispose()}
                            continue
                        }
                        $html=$response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
                        $row.title=[Net.WebUtility]::HtmlDecode([regex]::Match($html,'(?is)<title[^>]*>(.*?)</title>').Groups[1].Value)
                        # A replaced document URL can matter even if the visible link label is identical.
                        $links=@([regex]::Matches($html,'(?is)\bhref\s*=\s*["'']([^"'']+)["'']') | ForEach-Object {$_.Groups[1].Value})
                        $row.link_hash=Get-DiscoveryId ($links -join '|')
                        $plain=[regex]::Replace($html,'(?is)<(script|style|noscript)\b[^>]*>.*?</\1>',' ')
                        $plain=[regex]::Replace($plain,'(?s)<[^>]+>',' ')
                        $plain=[regex]::Replace([Net.WebUtility]::HtmlDecode($plain),'\s+',' ').Trim()
                        if($plain.Length -lt 80 -or $row.title -match '(?i)just a moment|access denied|captcha|robot check|403 forbidden') { throw 'Empty or challenge page; official-site fallback required.' }
                        $textPath=Join-Path $Directory ($id+'.txt'); [IO.File]::WriteAllText($textPath,$plain,[Text.UTF8Encoding]::new($false))
                        $row.text_path=$textPath; $row.text_sha256=(Get-FileHash -LiteralPath $textPath).Hash
                        if($response.Content.Headers.LastModified) { $row.last_modified=[string]$response.Content.Headers.LastModified }
                        $row.status='success'
                    } catch {
                        $row.status='failed'; $row.error=$_.Exception.Message
                        if(-not $RetryPass -and $row.http_status -in @(0,408,500,502,503,504) -and
                            ($null -eq $response -or -not $response.Headers.RetryAfter)){
                            $again[$url]=$row.error
                            continue
                        }
                    }
                    finally { if($response){$response.Dispose()} }
                }
                [pscustomobject]$row
        }
    } finally { $client.Dispose(); [Net.ServicePointManager]::DefaultConnectionLimit=$oldLimit }
    if($again.Count){
        # One bounded second pass for transient failures only. Access restrictions require a real alternative.
        Start-Sleep -Seconds 2
        foreach($next in @(Get-OfficialSourceSnapshots -Urls @($again.Keys) -Directory $Directory -TimeoutSeconds $TimeoutSeconds -PdfCache $PdfCache -RetryPass)){
            $next.attempts=2
            $next.first_error=$again[$next.url]
            $next
        }
    }
}
