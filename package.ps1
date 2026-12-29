# Run after build.ps1 in Windows PowerShell. Include only files meant for another PC.
[CmdletBinding()]
param([string]$OutputDirectory = $PSScriptRoot)
$ErrorActionPreference = 'Stop'
& "$PSScriptRoot\tests\Offline.ps1" | Out-Host
$version = (Get-Item "$PSScriptRoot\EthernetModeSwitcher.exe").VersionInfo.FileVersion -replace '\.0$',''
$bundle = "EthernetModeSwitcher-$version-Windows11"
$dest = (Resolve-Path -LiteralPath $OutputDirectory).Path
$zip = Join-Path $dest "$bundle.zip"
$files = @(
    'EthernetModeSwitcher.exe','SHA256SUMS.txt','LICENSE','README.md','tests/Offline.ps1',
    'docs/TECHNICAL.md','docs/RECUPERACION.md','docs/WINDOWS11.md',
    'skill/switch-ethernet-mode/SKILL.md','skill/switch-ethernet-mode/agents/openai.yaml',
    'skill/switch-ethernet-mode/scripts/ethernet-mode.ps1',
    'skill/maintain-ethernet-sharing/SKILL.md','skill/maintain-ethernet-sharing/agents/openai.yaml',
    'skill/maintain-ethernet-sharing/scripts/Recovery.ps1',
    'skill/maintain-ethernet-sharing/scripts/Report.ps1',
    'skill/maintain-ethernet-sharing/scripts/Monitor.ps1'
)
Add-Type -AssemblyName System.IO.Compression.FileSystem
$stage = Join-Path $dest ([guid]::NewGuid().ToString() + '.tmp')
try {
    $archive = [IO.Compression.ZipFile]::Open($stage,'Create')
    try {
        foreach ($file in $files) {
            $item = Get-Item -LiteralPath (Join-Path $PSScriptRoot $file)
            [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive,$item.FullName,"$bundle/$file")
        }
    } finally { $archive.Dispose() }
    Move-Item -LiteralPath $stage -Destination $zip -Force
} finally {
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage }
}
$hash = (Get-FileHash -LiteralPath $zip).Hash
[IO.File]::WriteAllText("$zip.sha256","$hash  $bundle.zip`n",[Text.UTF8Encoding]::new($false))
Get-Item -LiteralPath $zip,"$zip.sha256" | Select-Object Name,Length
