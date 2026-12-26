# Esegue le suite una alla volta con un limite di tempo: se una si blocca, le altre continuano.
$limit = 60
swift build --build-tests
if ($LASTEXITCODE) { exit 1 }
$suites = @(Select-String -Path Tests\*.swift -Pattern '@Suite struct (\w+)' | ForEach-Object { "ClaudeCollectionTests\.$($_.Matches[0].Groups[1].Value)" }) + 'SpikeTests\.'
$bad = 0
foreach ($suite in $suites) {
  $base = Join-Path $env:RUNNER_TEMP ($suite -replace '\W', '')
  $p = Start-Process swift -ArgumentList 'test', '--skip-build', '--filter', $suite `
    -NoNewWindow -PassThru -RedirectStandardOutput "$base.out" -RedirectStandardError "$base.err"
  $null = $p.Handle  # senza, ExitCode resta vuoto
  $ended = $p.WaitForExit($limit * 1000)
  if (-not $ended) { taskkill /T /F /PID $p.Id | Out-Null; Start-Sleep 1 }
  $text = @(Get-Content "$base.out", "$base.err" -ErrorAction SilentlyContinue)
  $summary = $text | Select-String 'Test run with [1-9]' | Select-Object -Last 1
  if ($ended -and $p.ExitCode -eq 0 -and $summary) { "[ok] $suite $summary"; continue }
  $bad++
  "[NO] $suite " + $(if ($ended) { "uscita $($p.ExitCode)" } else { "bloccata dopo $limit secondi" })
  $text | Select-Object -Last 60 | ForEach-Object { "     | $_" }
}
if ($bad) { "$bad suite su $($suites.Count) non riuscite"; exit 1 }
