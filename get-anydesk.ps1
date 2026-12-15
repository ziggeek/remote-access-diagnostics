<#
Download the official portable AnyDesk client and run it without installation.
No admin rights needed. The file is fetched from download.anydesk.com,
its Authenticode signature is checked (signer: AnyDesk Software GmbH),
then AnyDesk.exe is started in portable mode.
-NoRun: only download and verify.
#>
[CmdletBinding()]
param(
    [string]$Dir=(Join-Path $env:LOCALAPPDATA 'AnyDeskPortable'),
    [switch]$NoRun
)
$ErrorActionPreference='Stop'
[Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
$url='https://download.anydesk.com/AnyDesk.exe'
$exe=Join-Path $Dir 'AnyDesk.exe'
New-Item -ItemType Directory -Force -Path $Dir | Out-Null

Write-Host "Downloading $url"
$tmp="$exe.download"
Invoke-WebRequest -Uri $url -OutFile $tmp -UseBasicParsing

$sig=Get-AuthenticodeSignature -LiteralPath $tmp
if($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'AnyDesk Software GmbH'){
    Remove-Item -LiteralPath $tmp -Force
    throw "Signature check failed: $($sig.Status) / $($sig.SignerCertificate.Subject)"
}
Move-Item -LiteralPath $tmp -Destination $exe -Force
$ver=(Get-Item -LiteralPath $exe).VersionInfo.ProductVersion
Write-Host "OK: $exe (version $ver, signed by AnyDesk Software GmbH)"

if(!$NoRun){ Start-Process -FilePath $exe }
