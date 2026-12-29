param(
    [Parameter(Mandatory)][ValidateSet('Check','Install','Remove')][string]$Action,
    [string]$Arke = (Get-Process arke -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty Path)
)
$ErrorActionPreference = 'Stop'
$installer = Join-Path $PSScriptRoot 'plugin-launcher.exe'
$picker = Join-Path $PSScriptRoot 'winrust-picker.exe'
$marker = Join-Path $env:APPDATA 'rust-explorer\folder-program.txt'
$runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$startup = 'WinRust-Arke-Picker'
$state = Join-Path $PSScriptRoot 'before.json'
$folderKey = 'HKCU:\Software\Classes\Folder\shell\open\command'
function Invoke-WinRustInstaller([string[]]$Options) {
    $process = Start-Process -FilePath $installer -ArgumentList $Options -Verb RunAs -WindowStyle Hidden -PassThru
    $process.WaitForExit()
    if ($process.ExitCode -ne 0) { throw "WinRust exit $($process.ExitCode). See $env:ProgramData\plugin-launcher\install.log" }
}
function Get-FolderCommand {
    $key = Get-Item -LiteralPath $folderKey
    [ordered]@{ Command = $key.GetValue(''); Delegate = $key.GetValue('DelegateExecute') }
}
if ([Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole('Administrators')) {
    throw 'Run from the desktop user session. Only the installer needs elevation.'
}
if ($Action -eq 'Remove') {
    $before = Get-Content -Raw -LiteralPath $state | ConvertFrom-Json
    if ((Get-FileHash $installer).Hash -ne $before.Installer) { throw 'Installer changed' }
    Invoke-WinRustInstaller @('rollback','--yes')
    if ((Get-Item $runKey).GetValue($startup) -eq ('"{0}"' -f $picker)) {
        Remove-ItemProperty $runKey -Name $startup
    }
    if ((Get-FileHash $picker).Hash -eq $before.Picker) { & $picker --stop }
    if ((Test-Path $marker) -and ((Get-Content -Raw $marker) -eq $before.Arke)) {
        Remove-Item -LiteralPath $marker
    }
    $current = Get-FolderCommand
    if ($current.Command -ne $before.Folder.Command -or $current.Delegate -ne $before.Folder.Delegate) { throw 'Check folder association' }
    return
}
if (!$Arke -or !(Test-Path -LiteralPath $Arke -PathType Leaf) -or (Split-Path $Arke -Leaf) -ne 'arke.exe') {
    throw 'Supply the installed arke.exe path'
}
$folder = Get-FolderCommand
if ($folder.Command -ne ('"{0}" "%1"' -f $Arke)) { throw 'Arke is not the registered folder handler' }
if ((Test-Path $marker) -or (Get-Item $runKey).GetValue($startup) -or (Get-Process winrust-picker -ErrorAction SilentlyContinue)) {
    throw 'Existing desktop customization'
}
foreach ($dir in 'WinRust','topbar','rust-explorer','rs-search') {
    if (Test-Path (Join-Path $env:ProgramFiles $dir)) { throw "Existing installation: $dir" }
}
$baseline = [ordered]@{
    Arke = $Arke
    Folder = $folder
    Search = Get-Service WSearch | Select-Object Status,StartType
    Shell = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon' | Select-Object Shell,AutoRestartShell
    Processes = Get-Process explorer,arke,argus,SearchHost,SearchIndexer,StartMenuExperienceHost -ErrorAction SilentlyContinue |
        Select-Object Name,Id,WorkingSet64,PrivateMemorySize64
}
if ($Action -eq 'Check') { $baseline | ConvertTo-Json -Depth 4; return }
if (Test-Path $state) { throw 'Keep the existing backup with its installer' }
$baseline.Installer = (Get-FileHash $installer).Hash
$baseline.Picker = (Get-FileHash $picker).Hash
reg.exe export 'HKCU\Software\Classes\Folder\shell' (Join-Path $PSScriptRoot 'folder-before.reg')
if ($LASTEXITCODE) { throw 'Folder backup failed' }
$baseline | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $state -Encoding UTF8
New-Item -ItemType Directory -Force (Split-Path $marker) | Out-Null
[IO.File]::WriteAllText($marker, $Arke)
Invoke-WinRustInstaller @('install','rust-search','topbar','rust-explorer','--lang=zh','--yes')
$current = Get-FolderCommand
if ($current.Command -ne $folder.Command -or $current.Delegate -ne $folder.Delegate) { throw 'Folder handler changed' }
Start-Process -FilePath $picker -WindowStyle Hidden
Start-Sleep -Seconds 2
if (@(Get-Process winrust-picker | Where-Object Path -eq $picker).Count -ne 2) { throw 'Picker listener or recovery process missing' }
New-ItemProperty $runKey -Name $startup -PropertyType String -Value ('"{0}"' -f $picker) | Out-Null
