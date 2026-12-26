# Crea in dist\pacchetto il programma di installazione e i file degli aggiornamenti, a partire da dist\windows.
# Prima va eseguito build-windows.ps1. Senza -Version usa la versione scritta in Info.plist.
param([string]$Version, [string]$Source = 'dist\windows', [string]$Out = 'dist\pacchetto')
$ErrorActionPreference = 'Stop'
Set-Location (Split-Path $PSScriptRoot)
if (-not $Version) { $Version = ([regex]'<key>CFBundleShortVersionString</key>\s*<string>([^<]+)').Match((Get-Content Info.plist -Raw)).Groups[1].Value }
if ($Version -notmatch '^\d+\.\d+\.\d+$') { throw "Versione non valida: $Version" }

# La stessa versione del pacchetto Velopack in ClaudeCollection.csproj.
$tools = 'dist\strumenti'
if (-not (Test-Path "$tools\vpk.exe")) {
  dotnet tool install vpk --version 1.2.161 --tool-path $tools
  if ($LASTEXITCODE) { exit 1 }
}
if (Test-Path $Out) { Remove-Item $Out -Recurse }

# Il nome decide la cartella di installazione, che la disinstallazione svuota: non può essere "ClaudeCollection",
# la cartella in %LocalAppData% dove l'app tiene allegati e altri dati. Una volta pubblicato non va più cambiato.
& "$tools\vpk.exe" pack --skip-updates --yes --packId ClaudeCollectionApp --packTitle ClaudeCollection --packAuthors ClaudeCollection `
  --packVersion $Version --packDir $Source --mainExe ClaudeCollection.exe --icon Windows\App\ClaudeCollection.ico `
  --runtime win10.0.22000-x64 --shortcuts StartMenuRoot --delta None --noPortable --outputDir $Out
if ($LASTEXITCODE) { exit 1 }
Move-Item "$Out\ClaudeCollectionApp-win-Setup.exe" "$Out\ClaudeCollection-$Version-win-Setup.exe"
foreach ($name in "ClaudeCollectionApp-$Version-full.nupkg", 'releases.win.json') {
  if (-not (Test-Path "$Out\$name")) { throw "Manca $name" }
}
Get-ChildItem $Out | Format-Table Name, Length
