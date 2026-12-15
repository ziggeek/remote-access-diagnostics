<#
.SYNOPSIS
    Print a redacted JSON report without requiring administrator access.
.DESCRIPTION
    With no approved hosts, check only standard local Windows locations for
    Git, VS Code, and the classic Remote Desktop client. No application is
    started and neither PATH nor network locations are searched.
.PARAMETER Mode
    Report label only: Cisco, CheckPoint, Off, or Unspecified (the default).
    Does not start, stop, detect, or select a VPN. Off does not override an
    explicit ApprovedHost list.
.PARAMETER ApprovedHost
    Optional array of explicitly approved dotted ASCII DNS hostnames. All
    entries must be valid before any network checks run. A check sends HTTPS
    HEAD to the root on port 443, uses the platform proxy and TLS settings,
    and has a nominal eight-second request timeout. Results use one-based
    slots in the supplied order, not hostnames.
.EXAMPLE
    .\work-pc-check.ps1 -Mode Cisco
.EXAMPLE
    .\work-pc-check.ps1 -ApprovedHost 'first.example.test','second.example.test'
#>
param(
    [string] $Mode = 'Unspecified',
    [string[]] $ApprovedHost
)

function Test-LocalExecutable {
    param([string] $Base, [string] $Suffix)

    # Never enumerate PATH or follow UNC paths, mapped drives or reparse points.
    if ($Base -notmatch '\A[A-Za-z]:\\') { return $false }
    try {
        $candidate = [IO.Path]::GetFullPath([IO.Path]::Combine($Base, $Suffix))
        $root = [IO.Path]::GetPathRoot($candidate)
        if ($root -notmatch '\A[A-Za-z]:\\\z') { return $false }
        $drive = [IO.DriveInfo]::new($root)
        if ($drive.DriveType -ne [IO.DriveType]::Fixed) { return $false }

        $blocked = [IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::Offline
        $part = $root
        $attributes = [IO.File]::GetAttributes($part)
        $segments = $candidate.Substring($root.Length).Split('\')
        foreach ($segment in $segments) {
            if (($attributes -band $blocked) -or -not ($attributes -band [IO.FileAttributes]::Directory)) {
                return $false
            }
            $part = [IO.Path]::Combine($part, $segment)
            $attributes = [IO.File]::GetAttributes($part)
        }
        return (-not ($attributes -band ($blocked -bor [IO.FileAttributes]::Directory)))
    } catch {
        return $false
    }
}

function Get-LocalAvailability {
    $local = [ordered]@{
        git       = 'not-checked-non-windows'
        vsCode    = 'not-checked-non-windows'
        rdpClient = 'not-checked-non-windows'
    }
    if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) { return $local }

    $local.git = $local.vsCode = $local.rdpClient = 'not-found-in-checked-locations'
    foreach ($base in @($env:ProgramW6432, $env:ProgramFiles, ${env:ProgramFiles(x86)})) {
        if ((Test-LocalExecutable $base 'Git\cmd\git.exe') -or
            (Test-LocalExecutable $base 'Git\bin\git.exe')) {
            $local.git = 'found'
        }
        if (Test-LocalExecutable $base 'Microsoft VS Code\Code.exe') { $local.vsCode = 'found' }
    }
    if (Test-LocalExecutable $env:LOCALAPPDATA 'Programs\Git\cmd\git.exe') { $local.git = 'found' }
    if (Test-LocalExecutable $env:LOCALAPPDATA 'Programs\Microsoft VS Code\Code.exe') { $local.vsCode = 'found' }
    if (Test-LocalExecutable $env:SystemRoot 'System32\mstsc.exe') { $local.rdpClient = 'found' }
    return $local
}

function Test-ApprovedDnsName {
    param([string] $Name)

    # Require a dotted ASCII DNS name. No search-list-only labels, URI syntax,
    # trailing root dot, literals, or special/non-ASCII characters are accepted.
    if ([string]::IsNullOrEmpty($Name) -or $Name.Length -gt 253) { return $false }
    $label = '[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?'
    if ($Name -cnotmatch ('\A(?:' + $label + '\.)+' + $label + '\z')) { return $false }
    if ($Name.Substring($Name.LastIndexOf('.') + 1) -cnotmatch '[A-Za-z]') { return $false }
    $address = $null
    if ([Net.IPAddress]::TryParse($Name, [ref] $address)) { return $false }
    return ([Uri]::CheckHostName($Name) -eq [UriHostNameType]::Dns)
}

function Invoke-ApprovedHttpsChecks {
    param([string[]] $Names)

    $handler = $null
    $client = $null
    try {
        Add-Type -AssemblyName System.Net.Http -ErrorAction Stop
        $handler = [Net.Http.HttpClientHandler]::new()
        $handler.AllowAutoRedirect = $false
        $handler.UseCookies = $false
        $handler.UseDefaultCredentials = $false
        $handler.Credentials = $null
        $handler.PreAuthenticate = $false
        $handler.ClientCertificateOptions = [Net.Http.ClientCertificateOption]::Manual
        # Leave proxy and TLS policy to the platform. This may use its configured
        # proxy or proxy discovery, but only inside this opt-in branch.
        $client = [Net.Http.HttpClient]::new($handler)
        $client.Timeout = [TimeSpan]::FromSeconds(8)
        $targets = @(for ($i = 0; $i -lt $Names.Count; $i++) {
            $target = [ordered]@{ slot = $i + 1; outcome = 'no-response'; statusCode = $null }
            $request = $null
            $response = $null
            try {
                $uri = [Uri] ('https://{0}/' -f $Names[$i])
                $request = [Net.Http.HttpRequestMessage]::new([Net.Http.HttpMethod]::Head, $uri)
                $pending = $client.SendAsync($request, [Net.Http.HttpCompletionOption]::ResponseHeadersRead)
                $response = $pending.GetAwaiter().GetResult()
                $target.statusCode = [int] $response.StatusCode
                $target.outcome = 'http-response'
            } catch {
                # Exceptions can contain host, proxy or OS details: do not report them.
            } finally {
                if ($null -ne $response) { $response.Dispose() }
                if ($null -ne $request) { $request.Dispose() }
            }
            $target
        })
        return [ordered]@{ status = 'completed'; targets = $targets }
    } catch {
        return [ordered]@{ status = 'checker-unavailable'; targets = @() }
    } finally {
        if ($null -ne $client) { $client.Dispose() }
        elseif ($null -ne $handler) { $handler.Dispose() }
    }
}

$labels = @{ cisco = 'Cisco'; checkpoint = 'CheckPoint'; off = 'Off'; unspecified = 'Unspecified' }
$inputState = 'accepted'
$modeLabel = $null
if (-not [string]::IsNullOrEmpty($Mode) -and $labels.ContainsKey($Mode)) {
    $modeLabel = $labels[$Mode]
} else {
    $inputState = 'invalid-mode'
}

$report = [ordered]@{
    mode  = $modeLabel
    input = $inputState
    local = Get-LocalAvailability
    https = [ordered]@{ status = 'not-requested'; targets = @() }
    note  = 'File presence does not establish permission or VDI availability. An HTTPS response does not establish VPN tunnel use.'
}
if ($PSBoundParameters.ContainsKey('ApprovedHost')) {
    if ($inputState -ne 'accepted') {
        $report.https.status = 'not-attempted'
    } elseif ($null -eq $ApprovedHost) {
        $report.input = 'invalid-approved-host'
        $report.https.status = 'not-attempted'
        $report.https.invalidSlot = 1
    } else {
        for ($i = 0; $i -lt $ApprovedHost.Count; $i++) {
            if (-not (Test-ApprovedDnsName $ApprovedHost[$i])) {
                $report.input = 'invalid-approved-host'
                $report.https.status = 'not-attempted'
                $report.https.invalidSlot = $i + 1
                break
            }
        }
        if (($report.input -eq 'accepted') -and ($ApprovedHost.Count -gt 0)) {
            $report.https = Invoke-ApprovedHttpsChecks -Names $ApprovedHost
        }
    }
}
$report | ConvertTo-Json -Depth 5
