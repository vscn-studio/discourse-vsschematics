param(
  [Parameter(Mandatory)][string]$GameDir,
  [string]$OutputDirectory = (Join-Path $PSScriptRoot '../../data/catalog'),
  [int]$Port = 0
)
$ErrorActionPreference = 'Stop'
$game = (Resolve-Path -LiteralPath $GameDir).Path
$destination = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDirectory)
$marker = @(Get-ChildItem -LiteralPath (Join-Path $game 'assets') -Filter 'version-*.txt')
if ($marker.Count -ne 1) { throw 'Expected one assets/version-*.txt file.' }
$version = $marker[0].BaseName.Substring(8)
$work = New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ("vss-catalog-" + [guid]::NewGuid()))
$exported = $false
$mods = New-Item -ItemType Directory -Path (Join-Path $work.FullName 'data/Mods') -Force
$previousOutput = $env:VSS_CATALOG_OUTPUT
Push-Location -LiteralPath $game
try {
  dotnet build (Join-Path $PSScriptRoot 'Catalog.csproj') "-p:GameDir=$game" --artifacts-path (Join-Path $work.FullName 'build') --verbosity quiet
  if ($LASTEXITCODE) { throw 'Catalog exporter compilation failed.' }
  Copy-Item -LiteralPath (Join-Path $work.FullName 'build/bin/Catalog/debug/Catalog.dll') -Destination $mods.FullName
  $env:VSS_CATALOG_OUTPUT = Join-Path $work.FullName "$version.jsonl.gz"
  $log = Join-Path $work.FullName 'server.log'
  dotnet ./VintagestoryServer.dll --dataPath $mods.Parent.FullName --ip 127.0.0.1 --port $Port --withconfig '{AdvertiseServer:false,Upnp:false}' *> $log
  if ($LASTEXITCODE -or !(Test-Path -LiteralPath $env:VSS_CATALOG_OUTPUT)) { throw "Catalog export failed. See $log" }
  New-Item -ItemType Directory -Force -Path $destination | Out-Null
  Copy-Item -LiteralPath $env:VSS_CATALOG_OUTPUT -Destination $destination
  $exported = $true
  Write-Output "Exported $version to $destination"
} finally {
  Pop-Location
  $env:VSS_CATALOG_OUTPUT = $previousOutput
  if ($exported) {
    $resolved = (Resolve-Path -LiteralPath $work.FullName).Path
    $tempRoot = (Get-Item -LiteralPath ([IO.Path]::GetTempPath())).FullName.TrimEnd([IO.Path]::DirectorySeparatorChar)
    if ([IO.Path]::GetDirectoryName($resolved) -eq $tempRoot -and [IO.Path]::GetFileName($resolved) -eq $work.Name) {
      Remove-Item -LiteralPath $resolved -Recurse -Force
    }
  }
}
