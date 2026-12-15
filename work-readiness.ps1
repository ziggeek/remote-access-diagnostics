<#
.SYNOPSIS
  Offline development readiness report. Run from a local diagnostic folder.
.DESCRIPTION
  No elevation, network tests, content search or configuration changes.
  Output: JSON on stdout. The script does not store or send the report.
  Presence checks only look in selected standard installation locations.
  A miss may also mean an inaccessible file or a different install layout.
  A successful file test is NOT evidence of access to other folders or files.
.PARAMETER TestGit
  Start Git only for a synthetic patch check and apply beside this script.
  Uses isolated Git config, no index, no commits, no remote.
.PARAMETER TestWorkspace
  Create an exclusive random test file next to this script, write and read a
  marker, close and rename the file, then remove it, including on failure.
  If cleanup fails, check this directory for readiness-<random>.tmp.
.PARAMETER IdeaVersion
  Optional IntelliJ IDEA release from Help > About, e.g. 2025.2.1.
  This is a version comparison only, not a test of MCP activation.
.PARAMETER Mode
  Optional manual label. VPN state is never detected or changed.
.EXAMPLE
  .\work-readiness.ps1 -TestWorkspace -IdeaVersion 2025.2.1
#>
[CmdletBinding()]
param(
 [switch]$TestWorkspace,
 [switch]$TestGit,
 [ValidateSet('Unspecified','Cisco','CheckPoint','Off')][string]$Mode='Unspecified',
 [ValidatePattern('^[0-9]{4}\.[0-9]{1,2}(\.[0-9]{1,4}){0,2}$')][string]$IdeaVersion
)
$ErrorActionPreference='Stop'
$win=($env:OS -eq 'Windows_NT')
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


function Test-ExtraTool([string]$Suffix) {
    if (!$win) {return 'not-checked-non-windows'}
    foreach($root in @($env:ProgramW6432,$env:ProgramFiles,${env:ProgramFiles(x86)},$env:LOCALAPPDATA)) {
        if(Test-LocalExecutable $root $Suffix){return 'found'}
    }
    return 'not-found-in-checked-locations'
}
function Test-WorkspaceFile {
    $r=[ordered]@{state='not-requested';create=$false;write=$false;readBack=$false;rename=$false;cleanup='not-needed'}
    if(!$TestWorkspace){return $r}
    $r.state='skipped-location'
    $owned=$null
    $stream=$null
    try {
        if($win -and !(Test-LocalExecutable $PSScriptRoot 'work-readiness.ps1')) {return $r}
        if(!$win -and [Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT){return $r}
        $r.state='incomplete'
        $id=[guid]::NewGuid().ToString('N')
        $first=[IO.Path]::Combine($PSScriptRoot,"readiness-$id.tmp")
        $second=[IO.Path]::Combine($PSScriptRoot,"readiness-$id-moved.tmp")
        $stream=[IO.File]::Open($first,[IO.FileMode]::CreateNew,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
        $owned=$first
        $r.create=$true
        $stream.WriteByte(73)
        $stream.Flush()
        $r.write=$true
        $stream.Position=0
        $r.readBack=($stream.ReadByte() -eq 73)
        $stream.Dispose()
        $stream=$null
        [IO.File]::Move($first,$second)
        $owned=$second
        $r.rename=$true
        if($r.readBack){$r.state='passed'}
    } catch { $r.state='incomplete' } finally {
        if($null -ne $stream){try{$stream.Dispose()}catch{$r.state='incomplete'}}
        if($null -ne $owned){
            try{[IO.File]::Delete($owned);$r.cleanup='done'}catch{$r.cleanup='check-folder';$r.state='incomplete'}
        }
    }
    return $r
}
function Test-GitExample {
    $r=[ordered]@{state='not-requested';check=$false;apply=$false;verified=$false;cleanup='not-needed'}
    if(!$TestGit){return $r}
    $r.state='unavailable'
    $bin='/usr/bin/git'
    $created=@()
    try {
        if($win){
            if(!(Test-LocalExecutable $PSScriptRoot 'work-readiness.ps1')){return $r}
            $bin=$null
            foreach($root in @($env:ProgramW6432,$env:ProgramFiles,${env:ProgramFiles(x86)})){
                if(Test-LocalExecutable $root 'Git\cmd\git.exe'){$bin=[IO.Path]::Combine($root,'Git\cmd\git.exe');break}
            }
            if(!$bin -and (Test-LocalExecutable $env:LOCALAPPDATA 'Programs\Git\cmd\git.exe')){
                $bin=[IO.Path]::Combine($env:LOCALAPPDATA,'Programs\Git\cmd\git.exe')
            }
        }
        if(!$bin -or ![IO.File]::Exists($bin)){return $r}
        $r.state='incomplete'
        $id=[guid]::NewGuid().ToString('N')
        $name="readiness-$id.tmp"
        $sample=[IO.Path]::Combine($PSScriptRoot,$name)
        $patchFile=$sample+'.patch'
        $patchText="--- a/$name`n+++ b/$name`n@@ -1 +1 @@`n-before`n+after`n"
        foreach($item in @($sample,$patchFile)){
            $data=if($item -eq $sample){"before`n"}else{$patchText}
            $bytes=[Text.Encoding]::ASCII.GetBytes($data)
            $f=[IO.File]::Open($item,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
            $created+=$item
            try{$f.Write($bytes,0,$bytes.Length)}finally{$f.Dispose()}
        }
        foreach($phase in @('check','apply')){
            $si=[Diagnostics.ProcessStartInfo]::new()
            $si.FileName=$bin
            $si.WorkingDirectory=$PSScriptRoot
            $si.UseShellExecute=$false
            $si.CreateNoWindow=$true
            $si.RedirectStandardError=$true
            $si.RedirectStandardOutput=$true
            foreach($key in @($si.EnvironmentVariables.Keys)){if($key -like 'GIT_*'){$si.EnvironmentVariables.Remove($key)}}
            $si.EnvironmentVariables['GIT_DIR']=$sample+'.nonexistent'
            $si.EnvironmentVariables['GIT_CONFIG_NOSYSTEM']='1'
            $si.EnvironmentVariables['GIT_CONFIG_GLOBAL']=if($win){'NUL'}else{'/dev/null'}
            $flag=if($phase -eq 'check'){'--check'}else{''}
            $si.Arguments="apply --no-index $flag -- $name.patch"
            $proc=[Diagnostics.Process]::Start($si)
            try{
                if(!$proc.WaitForExit(10000)){$proc.Kill();$r.state='timeout';break}
                if($proc.ExitCode -ne 0){break}
                $r[$phase]=$true
            }finally{$proc.Dispose()}
        }
        if($r.apply){$r.verified=([IO.File]::ReadAllText($sample) -ceq "after`n")}
        if($r.verified){$r.state='passed'}
    } catch {$r.state='incomplete'} finally {
        if($created.Count){$r.cleanup='done'}
        foreach($item in $created){try{[IO.File]::Delete($item)}catch{$r.cleanup='check-folder';$r.state='incomplete'}}
    }
    return $r
}
$ver='not-supplied'
if($IdeaVersion){
    $ver='below-version'
    if([version]$IdeaVersion -ge [version]'2025.2'){$ver='meets-version'}
}
$apps=[ordered]@{state='unavailable'}
try{
    $apps=Get-LocalAvailability
    $apps['edge']=Test-ExtraTool 'Microsoft\Edge\Application\msedge.exe'
    $apps['chrome']=Test-ExtraTool 'Google\Chrome\Application\chrome.exe'
    $apps['firefox']=Test-ExtraTool 'Mozilla Firefox\firefox.exe'
    $apps['powerShell7']=Test-ExtraTool 'PowerShell\7\pwsh.exe'
    $apps['gitBash']=Test-ExtraTool 'Git\bin\bash.exe'
    $apps['pythonLauncher']=Test-ExtraTool 'Programs\Python\Launcher\py.exe'
    $apps['javaLauncher']=Test-ExtraTool 'Common Files\Oracle\Java\javapath\java.exe'
    $apps['node']=Test-ExtraTool 'nodejs\node.exe'
}catch{$apps['state']='limited'}
$edition='unknown'
if($win){
    try{
        $e=Get-ItemPropertyValue -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Name EditionID
        switch -Regex ($e){
            '^Core' {$edition='Home';break}
            '^Professional' {$edition='Pro';break}
            '^Enterprise' {$edition='Enterprise';break}
            '^Education' {$edition='Education';break}
        }
    }catch{}
}
$hostEdition='unknown'
if($edition -eq 'Home'){$hostEdition='unsupported'}
if($edition -in @('Pro','Enterprise','Education')){$hostEdition='candidate-only'}
[ordered]@{
    mode=$Mode
    network='not-tested'
    windowsEditionFamily=$edition
    powershell="$($PSVersionTable.PSVersion.Major).$($PSVersionTable.PSVersion.Minor)"
    standardLocations=$apps
    workspace=Test-WorkspaceFile
    gitTrial=Test-GitExample
    ide=[ordered]@{bundledMcpVersion=$ver; enabled='not-tested'}
    options=[ordered]@{
        gitPatch=if($apps.git -eq 'found'){'git-file-found'}else{'unknown'}
        rdpEdition=$hostEdition
        rdp='not-tested'
        managedVDI='ask-IT'
        sharedFolder='ask-IT'
        localAgent='confirm-approved-software-and-model'
        remoteTunnel='ask-IT'
        browserOrIssueTracker='ask-IT-for-approved-integration'
        customHttpService='requires-IT-review'
    }
    scope='No access grants inferred. Workspace results apply only to the new diagnostic file. False may mean not attempted.'
} | ConvertTo-Json -Depth 5
