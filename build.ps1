$ErrorActionPreference = 'Stop'
$projectDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$engine = Join-Path $projectDir 'skill\switch-ethernet-mode\scripts\ethernet-mode.ps1'

if (-not (Test-Path -LiteralPath $compiler)) {
    $compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe'
}

if (-not (Test-Path -LiteralPath $compiler)) {
    throw 'No se encontró el compilador de .NET Framework incluido con Windows.'
}

if (-not (Test-Path -LiteralPath $engine)) {
    throw "No se encontró el motor compartido: $engine"
}

$arguments = @(
    '/nologo',
    '/target:winexe',
    '/optimize+',
    '/platform:anycpu',
    ('/win32manifest:' + (Join-Path $projectDir 'app.manifest')),
    '/reference:System.dll',
    '/reference:System.Core.dll',
    '/reference:System.Drawing.dll',
    '/reference:System.Web.Extensions.dll',
    '/reference:System.Windows.Forms.dll',
    ('/resource:' + $engine + ',EthernetModeSwitcher.ethernet-mode.ps1'),
    ('/out:' + (Join-Path $projectDir 'EthernetModeSwitcher.exe')),
    (Join-Path $projectDir 'Program.cs')
)

& $compiler $arguments
if ($LASTEXITCODE -ne 0) {
    throw "La compilación falló con código $LASTEXITCODE."
}

$output = Get-Item -LiteralPath (Join-Path $projectDir 'EthernetModeSwitcher.exe')
$hash = (Get-FileHash -Algorithm SHA256 -LiteralPath $output.FullName).Hash
$checksumPath = Join-Path $projectDir 'SHA256SUMS.txt'
[IO.File]::WriteAllText($checksumPath, "$hash  EthernetModeSwitcher.exe`n", (New-Object Text.UTF8Encoding($false)))

Write-Host "Compilado: $($output.FullName) ($([math]::Round($output.Length / 1KB, 1)) KB)"
Write-Host "SHA-256: $hash"
