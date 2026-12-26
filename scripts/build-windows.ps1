# Compila l'edizione Windows in dist\windows: motore, librerie di Swift e, se c'è, l'interfaccia.
# Si esegue su Windows, con Swift e .NET installati. Senza -Version usa la versione scritta in Info.plist.
param([string]$Version)
$ErrorActionPreference = 'Stop'
Set-Location (Split-Path $PSScriptRoot)
$out = 'dist\windows'
if (Test-Path $out) { Remove-Item $out -Recurse }
New-Item "$out\engine" -ItemType Directory | Out-Null

swift build -c release --product collection-engine
if ($LASTEXITCODE) { exit 1 }
Copy-Item (Join-Path (swift build -c release --show-bin-path) 'collection-engine.exe') "$out\engine"
# Il PC può non avere né Swift né le librerie di Visual C++.
$runtime = $env:Path -split ';' | Where-Object { $_ -and (Test-Path (Join-Path $_ 'swiftCore.dll')) } | Select-Object -First 1
if (-not $runtime) { throw 'Librerie di Swift non trovate' }
Copy-Item "$runtime\*.dll" "$out\engine"
foreach ($name in 'vcruntime140', 'vcruntime140_1', 'msvcp140', 'msvcp140_1', 'msvcp140_2', 'msvcp140_atomic_wait', 'msvcp140_codecvt_ids', 'concrt140') {
  if (Test-Path "$env:SystemRoot\System32\$name.dll") { Copy-Item "$env:SystemRoot\System32\$name.dll" "$out\engine" -Force }
}
$answer = '{"id":1,"method":"hello"}' | & "$out\engine\collection-engine.exe"
if ($answer -notmatch '"windows"') { throw "Il motore non risponde: $answer" }

if (Test-Path Windows\App\ClaudeCollection.csproj) {
  if (-not $Version) { $Version = ([regex]'<key>CFBundleShortVersionString</key>\s*<string>([^<]+)').Match((Get-Content Info.plist -Raw)).Groups[1].Value }
  dotnet publish Windows\App\ClaudeCollection.csproj -c Release -r win-x64 --self-contained -p:Version=$Version -o $out
  if ($LASTEXITCODE) { exit 1 }
  if (-not (Get-ChildItem $out -Filter '*.pri' | Where-Object Name -in 'ClaudeCollection.pri', 'resources.pri')) { throw "Manca l'indice delle risorse: l'app non partirebbe" }
}
