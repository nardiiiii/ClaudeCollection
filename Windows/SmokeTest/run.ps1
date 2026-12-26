# Apre l'app compilata in dist\windows, la usa come farebbe una persona e salva le schermate in dist\schermate.
# Usa un finto Claude Code. Scrive nella cartella dell'utente, quindi gira solo sui computer di GitHub.
$ErrorActionPreference = 'Stop'
if (-not $env:CI) { throw 'Questa prova scrive in ~\.claude e nelle preferenze: si esegue solo su GitHub.' }
Set-Location (Split-Path (Split-Path $PSScriptRoot))
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Drawing, System.Windows.Forms, Microsoft.VisualBasic
$shots = New-Item 'dist\schermate' -ItemType Directory -Force

dotnet publish Windows\SmokeTest\FakeClaude\FakeClaude.csproj -c Release -r win-x64 --self-contained -o "$HOME\.local\bin"
if ($LASTEXITCODE) { exit 1 }

# Due progetti, uno con una chat salvata
$root = "$env:RUNNER_TEMP\progetti"
foreach ($name in 'demo', 'cartella\altro') {
  New-Item "$root\$name" -ItemType Directory -Force | Out-Null
  Set-Content "$root\$name\CLAUDE.md" "# $name"
}
$root = (Get-Item $root).FullName; $demo = "$root\demo"
function Invoke-Git { git.exe -C $demo -c user.name=Prova -c user.email=prova@example.com @args; if ($LASTEXITCODE) { throw "git $args" } }
Invoke-Git init -q -b main
Invoke-Git add -A
Invoke-Git commit -q -m 'Primo passo'
Invoke-Git switch -q -c ramo
Set-Content "$demo\ramo.txt" 'ramo'
Invoke-Git add -A
Invoke-Git commit -q -m 'Lavoro sul ramo'
Invoke-Git switch -q main
New-Item "$demo\sorgenti" -ItemType Directory | Out-Null
Set-Content "$demo\sorgenti\codice.swift" "let uno = 1`nprint(uno)"
Invoke-Git add -A
Invoke-Git commit -q -m 'Aggiunge il codice'
Invoke-Git merge -q --no-ff -m 'Unisce il ramo' ramo
$saved = New-Item "$HOME\.claude\projects\$($demo -replace '[^A-Za-z0-9]', '-')" -ItemType Directory -Force
$line = @{ type = 'user'; uuid = 'a'; sessionId = '11111111-1111-4111-8111-111111111111'; timestamp = '2026-12-26T10:00:00.000Z'; message = @{ role = 'user'; content = 'Una chat salvata' } }
Set-Content "$saved\11111111-1111-4111-8111-111111111111.jsonl" ($line | ConvertTo-Json -Compress)
New-Item "$env:APPDATA\ClaudeCollection" -ItemType Directory -Force | Out-Null
@{ version = 1; terminal = 'app'; roots = @(@{ environment = 'windows'; path = $root }) } | ConvertTo-Json -Depth 4 | Set-Content "$env:APPDATA\ClaudeCollection\preferenze.json"

$uia = [System.Windows.Automation.AutomationElement]
$app = Start-Process 'dist\windows\ClaudeCollection.exe' -PassThru
$null = $app.Handle # altrimenti il codice di uscita va perso

function Screenshot($name) {
  Start-Sleep -Milliseconds 1200
  $area = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  $picture = [System.Drawing.Bitmap]::new($area.Width, $area.Height)
  [System.Drawing.Graphics]::FromImage($picture).CopyFromScreen(0, 0, 0, 0, $picture.Size)
  $picture.Save("$shots\$name.png")
}
function Find($name, $type, $seconds = 20) {
  $until = (Get-Date).AddSeconds($seconds)
  $mine = [System.Windows.Automation.PropertyCondition]::new($uia::ProcessIdProperty, $app.Id)
  $wanted = [System.Windows.Automation.PropertyCondition]::new($uia::NameProperty, $name)
  if ($type) {
    $wanted = [System.Windows.Automation.AndCondition]::new($wanted,
      [System.Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, [System.Windows.Automation.ControlType]::$type))
  }
  while ((Get-Date) -lt $until) {
    if ($app.HasExited) { throw "L'app si è chiusa da sola, codice $($app.ExitCode)" }
    foreach ($window in $uia::RootElement.FindAll('Children', $mine)) {
      $found = $window.FindFirst('Descendants', $wanted)
      if ($found -and $found.Current.IsEnabled) { return $found }
    }
    Start-Sleep -Milliseconds 300
  }
  throw "Non trovato: $name ($type)"
}
function Press($name) { (Find $name Button).GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke() }
function Wait-Content($path, $text) {
  for ($i = 0; $i -lt 75; $i++) {
    if ((Get-Content $path -Raw -ErrorAction SilentlyContinue) -like "*$text*") { return }
    Start-Sleep -Milliseconds 200
  }
  throw "$path non contiene: $text"
}
function Select-Tab($name) { (Find $name ListItem).GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Select() }
# Un pulsante il cui nome non è noto in anticipo, per esempio una percentuale
function Find-Text($pattern, $seconds = 20) {
  $until = (Get-Date).AddSeconds($seconds)
  $mine = [System.Windows.Automation.PropertyCondition]::new($uia::ProcessIdProperty, $app.Id)
  while ((Get-Date) -lt $until) {
    if ($app.HasExited) { throw "L'app si è chiusa da sola, codice $($app.ExitCode)" }
    foreach ($window in $uia::RootElement.FindAll('Children', $mine)) {
      foreach ($element in $window.FindAll('Descendants', [System.Windows.Automation.Condition]::TrueCondition)) {
        if ($element.Current.Name -match $pattern) { return $element }
      }
    }
    Start-Sleep -Milliseconds 300
  }
  throw "Non trovato un testo: $pattern"
}
# Preme il pulsante se compare entro pochi secondi, altrimenti va avanti
function Press-IfShown($name, $seconds = 3) {
  try { Find $name Button $seconds | Out-Null } catch { return }
  Press $name
}
# I limiti si chiedono solo con la finestra in primo piano
function Test-Window { ($uia::RootElement.FindAll('Children', [System.Windows.Automation.PropertyCondition]::new($uia::ProcessIdProperty, $app.Id)) | Where-Object { $_.Current.Name -eq 'ClaudeCollection' }) -ne $null }
Add-Type -Namespace Prova -Name Win32 -MemberDefinition @'
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern System.IntPtr FindWindowW(string name, System.IntPtr title);
[DllImport("user32.dll")] public static extern bool PostMessageW(System.IntPtr window, uint message, System.IntPtr w, System.IntPtr l);
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern System.IntPtr SendMessageTimeoutW(System.IntPtr window, uint message, System.IntPtr w, string l, uint flags, uint timeout, out System.IntPtr result);
'@
function Focus-App { [Microsoft.VisualBasic.Interaction]::AppActivate($app.Id) | Out-Null }

try {
  Find 'demo' Text | Out-Null
  Find 'Una chat salvata' Text | Out-Null
  Screenshot '1-progetti'
  Press 'Nuova chat'
  Find 'Mi fido' Button | Out-Null
  Screenshot '2-fiducia'
  Press 'Mi fido'
  $box = Find 'Messaggio'
  $box.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue('Crea un file di prova')
  Press 'Invia (Invio)'
  Find 'Approva' Button | Out-Null
  Screenshot '3-consenso'
  if (Test-Path "$demo\prova.txt") { throw 'Il file esiste prima del consenso' }
  Press 'Approva'
  # Il testo della pagina non è sempre leggibile da qui: si controlla il file, e la pagina nella schermata.
  for ($i = 0; $i -lt 50 -and -not (Test-Path "$demo\prova.txt"); $i++) { Start-Sleep -Milliseconds 200 }
  if (-not (Test-Path "$demo\prova.txt")) { throw 'Il file approvato non esiste' }
  Start-Sleep 4 # il primo diagramma avvia una pagina a parte
  Screenshot '4-risposta'

  # Un agente e un comando in background, ancora in corso
  (Find 'Messaggio').SetFocus()
  Press 'Controlla i test'
  Find 'general-purpose · al lavoro, 2 azioni' Text | Out-Null
  Start-Sleep 2
  Screenshot '4c-agente'
  # I controlli dopo la pagina web non si trovano da qui: si chiude con Esc
  [System.Windows.Forms.SendKeys]::SendWait('{ESC}')
  Start-Sleep 1
  Press 'npm run dev'
  Find 'Interrompi' Button | Out-Null
  Screenshot '4d-comando'
  Press 'Interrompi'
  Press 'Chiudi'

  # I tasti vanno alla finestra in primo piano: premere i pulsanti da qui non ce la porta
  (Find 'Messaggio').SetFocus()
  Press 'Passa al terminale incorporato'
  # C'è ancora un agente in corso: la chat è occupata e l'app chiede conferma
  Press 'Interrompi e passa'
  Wait-Content "$demo\terminale.txt" 'avviato'
  Find 'Torna alla chat' Button | Out-Null
  Start-Sleep 1
  $focus = $uia::FocusedElement.Current
  "In primo piano: $($focus.ControlType.ProgrammaticName) | $($focus.Name) | $($focus.ClassName) | processo $($focus.ProcessId), app $($app.Id)"
  [System.Windows.Forms.SendKeys]::SendWait('ciao dal terminale{ENTER}')
  Wait-Content "$demo\terminale.txt" 'ricevuto: ciao dal terminale'
  Screenshot '4b-terminale'
  Press 'Torna alla chat'
  Find 'Passa al terminale incorporato' Button | Out-Null
  if (Get-CimInstance Win32_Process -Filter "Name = 'claude.exe'" | Where-Object CommandLine -NotMatch ' -p( |$)') { throw 'Il terminale chiuso ha lasciato il suo processo' }

  Select-Tab 'File'
  Find 'prova.txt' Text | Out-Null
  Screenshot '5-file'
  Set-Content "$demo\sorgenti\codice.swift" "let uno = 1`nlet due = 2`nprint(uno + due)"
  Select-Tab 'Git'
  Find 'Unisce il ramo' Text | Out-Null
  Find 'codice.swift' Text | Out-Null
  Screenshot '6-git'
  (Find 'Aggiunge il codice' ListItem).GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Select()
  Find 'File cambiati (1)' Text | Out-Null
  Screenshot '7-commit'

  # Limiti: la percentuale più urgente sta nel pannello della barra laterale
  Focus-App
  try { $limit = Find-Text '71%|42%' 15 } catch { [System.Windows.Forms.SendKeys]::SendWait('{F5}'); $limit = Find-Text '71%|42%' 30 }
  Write-Output "Limite mostrato: $($limit.Current.Name)"
  Press 'Dettaglio dei limiti'
  Find 'Chiudi' Button | Out-Null
  Screenshot '8-limiti'
  Press 'Chiudi'

  # Elenco delle chat aperte
  Press 'Mostra l''elenco delle chat aperte'
  Screenshot '9-chat-aperte'

  # A finestra chiusa l'app resta attiva: la richiesta di Claude arriva con una notifica
  Select-Tab 'Chat'
  $box = Find 'Messaggio'
  $box.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue('Crea il file con calma')
  Press 'Invia (Invio)'
  Start-Sleep 1
  $app.CloseMainWindow() | Out-Null
  Start-Sleep 7
  if ($app.HasExited) { throw 'Chiudendo la finestra si chiude anche l''app' }
  if (Test-Window) { throw 'La finestra chiusa è ancora visibile' }
  Screenshot '10-notifica'
  # Il menu dell'icona, come se l'avesse aperto un clic destro (TrayIcon.cs)
  $tray = [Prova.Win32]::FindWindowW('ClaudeCollection.TrayIcon', [IntPtr]::Zero)
  if ($tray -eq [IntPtr]::Zero) { throw 'Manca la finestra dell''icona' }
  [Prova.Win32]::PostMessageW($tray, 0x8001, [IntPtr](600 * 65536 + 500), [IntPtr](65536 + 0x7B)) | Out-Null
  Start-Sleep 2
  Screenshot '11-menu'
  [System.Windows.Forms.SendKeys]::SendWait('{ESC}')
  Start-Sleep 1
  # Avviarla di nuovo riporta la finestra, con la chat che aspetta
  Start-Process 'dist\windows\ClaudeCollection.exe' -Wait
  Press 'Rifiuta'

  # Il tema cambia mentre l'app è aperta
  $theme = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
  Set-ItemProperty $theme AppsUseLightTheme 0 -Type DWord
  Set-ItemProperty $theme SystemUsesLightTheme 0 -Type DWord
  $done = [IntPtr]::Zero
  [Prova.Win32]::SendMessageTimeoutW([IntPtr]0xffff, 0x1A, [IntPtr]::Zero, 'ImmersiveColorSet', 2, 3000, [ref]$done) | Out-Null
  Start-Sleep 2
  Screenshot '12-scuro'
  (Find 'Messaggio').SetFocus()
  [System.Windows.Forms.SendKeys]::SendWait('^3')
  Find 'Unisce il ramo' Text | Out-Null
  Screenshot '13-scuro-git'
  [System.Windows.Forms.SendKeys]::SendWait('^,')
  Find 'Fine' Button | Out-Null
  Screenshot '14-impostazioni'
  Press 'Fine'
  Press 'Dettaglio dei limiti'
  Find 'Chiudi' Button | Out-Null
  Screenshot '15-scuro-limiti'
  Press 'Chiudi'

  # Si esce con il terminale ancora aperto
  Set-Content "$demo\terminale.txt" ''
  Select-Tab 'Chat'
  Press 'Passa al terminale incorporato'
  Press-IfShown 'Interrompi e passa'
  Wait-Content "$demo\terminale.txt" 'avviato'
  Start-Process 'dist\windows\ClaudeCollection.exe' '--quit' -Wait
  # Con un lavoro in corso l'app chiede conferma prima di uscire
  Press-IfShown 'Interrompi ed esci' 10
  if (-not $app.WaitForExit(15000)) { throw "L'app non si chiude" }
  if ($app.ExitCode -ne 0) { throw "L'app si chiude con un errore: $($app.ExitCode)" }
  Start-Sleep 2
  $left = Get-Process claude, collection-engine -ErrorAction SilentlyContinue
  if ($left) { throw "Processi rimasti: $($left.Name -join ', ')" }
  if (Select-String 'Diagramma non disegnato|^.*Pagina .*\.html: ' "$env:APPDATA\ClaudeCollection\errori.log" -ErrorAction SilentlyContinue) { throw 'Una pagina ha avuto un errore: vedi il registro' }
  Write-Output 'Prova riuscita'
} catch {
  Screenshot 'errore'
  $mine = [System.Windows.Automation.PropertyCondition]::new($uia::ProcessIdProperty, $app.Id)
  foreach ($window in $uia::RootElement.FindAll('Children', $mine)) {
    $window.FindAll('Descendants', [System.Windows.Automation.Condition]::TrueCondition) | Select-Object -First 150 |
      ForEach-Object { "controllo: $($_.Current.ControlType.ProgrammaticName) | $($_.Current.Name) | attivo $($_.Current.IsEnabled)" }
  }
  throw
} finally {
  if (-not $app.HasExited) { $app.Kill() }
  Get-Content "$env:APPDATA\ClaudeCollection\errori.log" -ErrorAction SilentlyContinue | Select-Object -First 80
  Get-WinEvent -FilterHashtable @{ LogName = 'Application'; Level = 2; StartTime = (Get-Date).AddMinutes(-5) } -MaxEvents 5 -ErrorAction SilentlyContinue | Format-List TimeCreated, ProviderName, Message
}
