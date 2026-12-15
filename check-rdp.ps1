<#
Read the local Windows Remote Desktop switch and the policy override if present.
No change to policy, no login attempts, no port probes or share enumeration.
Also checks RdpCheck/check-v1.txt beside the script by default.
Redirection check: only in an already authorized RDP session with a
redirected test folder named RdpCheck. Verify its fixed marker, read-only.
#>
[CmdletBinding()]
param([switch]$CheckFolder=$true,[string]$MountedFolder=(Join-Path $PSScriptRoot 'RdpCheck'))
$ErrorActionPreference='Stop'
function Read-Switch([string]$Path,[string]$Name) {
    try {
        if (!(Test-Path -LiteralPath $Path)) {return 'not-set'}
        $key=Get-Item -LiteralPath $Path
        $value=$key.GetValue($Name,$null)
        if($null -eq $value){return 'not-set'}
        if($value -eq 1){return 'disabled'}
        if($value -eq 0){return 'enabled'}
    }catch{}
    return 'unknown'
}
function Read-Marker([string]$File) {
    $stream=$null
    try {
        $stream=[IO.File]::OpenRead($File)
        $tag='RDP-CHECK-1'
        if($stream.Length -ne $tag.Length){return 'wrong-marker'}
        foreach($c in $tag.ToCharArray()){
            if($stream.ReadByte() -ne [int]$c){return 'wrong-marker'}
        }
        return 'read-ok'
    }catch{return 'unavailable'}finally{if($null -ne $stream){$stream.Dispose()}}
}
$r=[ordered]@{localSwitch='unknown';policySwitch='unknown';drivePolicy='unknown';rdpSessionDetected=$false;folder='not-requested';incomingLogin='not-tested';smb='not-tested'}
if($env:OS -eq 'Windows_NT'){
    $policy='HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services'
    $r.localSwitch=Read-Switch 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' 'fDenyTSConnections'
    $r.policySwitch=Read-Switch $policy 'fDenyTSConnections'
    $r.drivePolicy=Read-Switch $policy 'fDisableCdm'
    $r.rdpSessionDetected=($env:SESSIONNAME -like 'RDP-*')
}
if($CheckFolder){
    if(!$r.rdpSessionDetected){$r.folder='not-in-rdp'}
    elseif($r.drivePolicy -eq 'disabled'){$r.folder='disabled-by-policy'}
    else{$r.folder=Read-Marker '\\tsclient\RdpCheck\check-v1.txt'}
}
$r['mountedFolder']='not-requested'
if($MountedFolder){
    if($MountedFolder -match '^[\\/]{2}|:.*:'){$r.mountedFolder='use-mounted-drive'}
    else{
        try{
            $file=Join-Path -Path $MountedFolder -ChildPath 'check-v1.txt'
            $r.mountedFolder=Read-Marker ($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($file))
        }catch{$r.mountedFolder='unavailable'}
    }
}
$r|ConvertTo-Json