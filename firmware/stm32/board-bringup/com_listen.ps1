param([string]$Port = "COM3", [int]$Seconds = 45, [string]$Out = "com_capture.txt")
$sp = New-Object System.IO.Ports.SerialPort $Port, 115200, 'None', 8, 'One'
$sp.ReadTimeout = 200
$sp.DtrEnable = $true
$sp.Open()
Start-Sleep -Milliseconds 400
$sp.DiscardInBuffer()
[IO.File]::WriteAllText($Out, "")
$sw = [Diagnostics.Stopwatch]::StartNew()
while ($sw.Elapsed.TotalSeconds -lt $Seconds) {
  try {
    $s = $sp.ReadExisting()
    if ($s) { [IO.File]::AppendAllText($Out, $s) }
  } catch {}
  Start-Sleep -Milliseconds 50
}
$sp.Close()
"listener done after $Seconds s"
