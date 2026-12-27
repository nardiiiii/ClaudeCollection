# Installa una versione di prova, la aggiorna alla successiva e la disinstalla, controllando che dati e chat restino.
# -Prepare crea solo i due pacchetti, da provare anche su un PC. Senza, li usa: solo sui computer di GitHub.
param([switch]$Prepare)
$ErrorActionPreference = 'Stop'
Set-Location (Split-Path (Split-Path $PSScriptRoot))
$trial = 'dist\prova-aggiornamenti'

if ($Prepare) {
  # Le due versioni cercano gli aggiornamenti in questa cartella invece che su GitHub.
  Set-Content 'dist\windows\prova-aggiornamenti.txt' '%USERPROFILE%\prova-aggiornamenti' -NoNewline
  try {
    foreach ($version in '0.0.1', '0.0.2') { & scripts\pack-windows.ps1 -Version $version -Out "dist\prova-$version" }
  } finally { Remove-Item 'dist\windows\prova-aggiornamenti.txt' }
  New-Item $trial -ItemType Directory -Force | Out-Null
  Copy-Item 'dist\prova-0.0.1\*Setup.exe', 'dist\prova-0.0.2\*.nupkg', 'dist\prova-0.0.2\releases.win.json' $trial
  return
}

if (-not $env:CI) { throw 'Questa prova installa e disinstalla l''app: si esegue solo su GitHub.' }
. "$PSScriptRoot\finestra.ps1"
$root = "$env:LOCALAPPDATA\ClaudeCollectionApp"
$exe = "$root\current\ClaudeCollection.exe"
$feed = "$HOME\prova-aggiornamenti"
$package = "$feed\ClaudeCollectionApp-0.0.2-full.nupkg"

function Get-Installed { ([xml](Get-Content "$root\current\sq.version" -Raw)).package.metadata.version }
function Wait-For($what, $condition, $seconds = 60) {
  $until = (Get-Date).AddSeconds($seconds)
  while (-not (& $condition)) {
    if ((Get-Date) -gt $until) { throw "Attesa scaduta: $what" }
    Start-Sleep -Milliseconds 300
  }
}
# L'app installata che si è riaperta da sola. Durante la sostituzione lo stesso programma viene eseguito anche senza finestra, per un istante.
function Wait-Reopened($old) {
  $reopened = { Get-Process ClaudeCollection -ErrorAction SilentlyContinue | Where-Object { $_.Id -ne $old -and $_.Path -eq $exe -and $_.MainWindowHandle -ne 0 } | Select-Object -First 1 }
  Wait-For "l'app si riapre" $reopened 120
  $script:app = & $reopened
  $null = $app.Handle
  Start-Sleep 1
  [Microsoft.VisualBasic.Interaction]::AppActivate($app.Id)
}
# Ciò che l'utente ritroverebbe dopo: preferenze, dati dell'app, chat di Claude Code.
$kept = @{
  "$env:APPDATA\ClaudeCollection\preferenze.json" = $null
  "$env:LOCALAPPDATA\ClaudeCollection\prova.txt" = 'dati'
  "$HOME\.claude\projects\prova-installazione\chat.jsonl" = '{}'
}
foreach ($file in @($kept.Keys)) {
  New-Item (Split-Path $file) -ItemType Directory -Force | Out-Null
  if ($null -ne $kept[$file]) { Set-Content $file $kept[$file] }
}
Set-Content "$env:APPDATA\ClaudeCollection\preferenze.json" (@{ version = 1; terminal = 'terminal'; roots = @(@{ environment = 'windows'; path = "$HOME\.claude\projects" }) } | ConvertTo-Json -Depth 4)
function Assert-Kept($when) {
  foreach ($file in $kept.Keys) { if (-not (Test-Path $file)) { throw "$when è sparito: $file" } }
  if ((Get-Content "$env:APPDATA\ClaudeCollection\preferenze.json" -Raw | ConvertFrom-Json).terminal -ne 'terminal') { throw "$when le preferenze sono cambiate" }
}

try {
  if (Test-Path $feed) { Remove-Item $feed -Recurse }
  Copy-Item $trial $feed -Recurse
  # Uno scaricamento rovinato: il pacchetto ha la lunghezza giusta ma un byte diverso.
  Copy-Item $package "$package.buono"
  $stream = [IO.File]::Open($package, 'Open', 'ReadWrite')
  $stream.Position = [long]($stream.Length / 2); $byte = $stream.ReadByte(); $stream.Position--; $stream.WriteByte($byte -bxor 255); $stream.Dispose()

  $setup = Start-Process (Get-Item "$feed\*Setup.exe").FullName '--silent' -Wait -PassThru
  if ($setup.ExitCode) { throw "Installazione non riuscita: $($setup.ExitCode)" }
  if ((Get-Installed) -ne '0.0.1') { throw "Installata la versione $(Get-Installed)" }
  if (-not (Test-Path "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\ClaudeCollection.lnk")) { throw 'Manca la voce nel menu Start' }
  $app = Start-Process $exe -PassThru
  $null = $app.Handle

  # 1. Pacchetto rovinato: rifiutato, e l'app resta aperta
  Find 'Aggiorna e riavvia' Button | Out-Null
  Screenshot '20-aggiornamento'
  Press 'Aggiorna e riavvia'
  Find 'Aggiornamento non riuscito' | Out-Null
  Screenshot '21-aggiornamento-non-riuscito'
  if ((Get-Installed) -ne '0.0.1') { throw 'Il pacchetto rovinato è stato installato' }
  Move-Item "$package.buono" $package -Force

  # 2. File bloccati da un altro programma: si riapre la versione di prima
  $locked = [IO.File]::Open("$root\current\ClaudeCollection.ico", 'Open', 'Read', 'Read')
  $old = $app.Id
  Press 'Aggiorna e riavvia'
  Wait-Reopened $old
  $locked.Dispose()
  Screenshot '22-file-bloccati'
  if ((Get-Installed) -ne '0.0.1') { throw 'Versione inattesa dopo il blocco' }
  # Resta il messaggio di errore del programma che sostituisce i file
  Get-Process Update -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$root\*" } | Stop-Process
  Assert-Kept 'Dopo un aggiornamento non riuscito'

  # 3. L'aggiornamento riesce, chiesto dalle impostazioni
  Find 'Aggiorna e riavvia' Button | Out-Null
  Press 'Impostazioni (Ctrl+,)'
  Select-SettingsPage 'Aggiornamenti'
  Press 'Cerca aggiornamenti…'
  Find 'Hai la 0.0.1. L''app si chiuderà e si riaprirà aggiornata.' | Out-Null
  Screenshot '23-impostazioni-aggiornamento'
  Press 'Fine'
  $old = $app.Id
  Press 'Aggiorna e riavvia'
  Wait-Reopened $old
  if ((Get-Installed) -ne '0.0.2') { throw "Dopo l'aggiornamento la versione è $(Get-Installed)" }
  Press 'Impostazioni (Ctrl+,)'
  Select-SettingsPage 'Aggiornamenti'
  Press 'Cerca aggiornamenti…'
  Find 'La versione 0.0.2 è la più recente.' | Out-Null
  Screenshot '24-aggiornata'
  Assert-Kept 'Dopo l''aggiornamento'

  # 4. La disinstallazione toglie l'app, anche aperta, e lascia il resto
  $removal = Start-Process "$root\Update.exe" '--uninstall', '--silent' -Wait -PassThru
  if ($removal.ExitCode) { throw "Disinstallazione non riuscita: $($removal.ExitCode)" }
  Wait-For "l'app sparisce" { -not (Test-Path $exe) }
  Assert-Kept 'Dopo la disinstallazione'
  Start-Sleep 2
  $left = Get-Process ClaudeCollection, collection-engine -ErrorAction SilentlyContinue
  if ($left) { throw "Processi rimasti: $($left.Name -join ', ')" }
  Write-Output 'Prova dell''installazione riuscita'
} catch {
  Screenshot 'errore-installazione'
  throw
} finally {
  foreach ($log in "$root\Velopack.log", "$root\velopack.log", "$env:LOCALAPPDATA\velopack\velopack.log", "$env:LOCALAPPDATA\velopack\velopack_ClaudeCollectionApp.log" | Select-Object -Unique) {
    if (Test-Path $log) { "--- $log"; Get-Content $log -Tail 80 }
  }
  Get-Content "$env:APPDATA\ClaudeCollection\errori.log" -Tail 40 -ErrorAction SilentlyContinue
}
