# Funzioni comuni alle prove della finestra: cercano e premono i controlli dell'app avviata in $app.
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Drawing, System.Windows.Forms, Microsoft.VisualBasic
$shots = New-Item 'dist\schermate' -ItemType Directory -Force
$uia = [System.Windows.Automation.AutomationElement]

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
function Select-Tab($name) { (Find $name ListItem).GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Select() }
# La barra delle viste ha una voce "Chat" come le Impostazioni: qui si cerca solo nella finestra di queste
function Select-SettingsPage($name) {
  $dialog = [System.Windows.Automation.TreeWalker]::ControlViewWalker.GetParent((Find 'Fine' Button))
  $wanted = [System.Windows.Automation.AndCondition]::new(
    [System.Windows.Automation.PropertyCondition]::new($uia::NameProperty, $name),
    [System.Windows.Automation.PropertyCondition]::new($uia::IsSelectionItemPatternAvailableProperty, $true))
  $item = $dialog.FindFirst('Descendants', $wanted)
  if (-not $item) { throw "Pagina delle impostazioni non trovata: $name" }
  $item.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Select()
}
