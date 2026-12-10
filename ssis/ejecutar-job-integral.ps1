$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
$ispac = Join-Path $repo 'ssis\bin\Development\BikeStoresSSIS.ispac'
$dtexec = Join-Path $env:ProgramFiles 'Microsoft SQL Server\160\DTS\Binn\DTExec.exe'
$log = Join-Path $PSScriptRoot 'BikeStores-job.log'
$wsl = Join-Path $env:windir 'System32\wsl.exe'
$anchor = $null
$snapshot = $null
$result = 1

Add-Content -LiteralPath $log -Encoding UTF8 -Value ("Inicio: " + (Get-Date -Format o))
try {
    if (!(Test-Path -LiteralPath $ispac)) { throw 'No se encontro el proyecto compilado.' }
    if (!(Test-Path -LiteralPath $dtexec)) { throw 'No se encontro DTExec.' }
    $anchor = Start-Process -FilePath $wsl -ArgumentList ('--cd "' + $repo + '" bash -c "bash proyecto.sh iniciar && sleep 1800"') -WindowStyle Hidden -PassThru

    $deadline = (Get-Date).AddMinutes(5)
    do {
        if ($anchor.HasExited) { throw "El inicio de WSL termino con codigo $($anchor.ExitCode)." }
        $client = New-Object System.Net.Sockets.TcpClient
        try {
            $client.Connect('127.0.0.1', 1436)
            $ready = $client.Connected
        } catch {
            $ready = $false
        } finally {
            $client.Dispose()
        }
        if (!$ready) { Start-Sleep -Seconds 2 }
    } until ($ready -or (Get-Date) -ge $deadline)
    if (!$ready) { throw 'SQL Server no respondio en el puerto 1436.' }

    $snapshot = Join-Path ([IO.Path]::GetTempPath()) ("BikeStores-" + [guid]::NewGuid() + ".ispac")
    Copy-Item -LiteralPath $ispac -Destination $snapshot
    & $dtexec /Project $snapshot /Package Orquestador.dtsx /Reporting EWI 2>&1 | Out-File -LiteralPath $log -Append -Encoding UTF8
    $result = $LASTEXITCODE
} catch {
    Add-Content -LiteralPath $log -Encoding UTF8 -Value $_.Exception.Message
} finally {
    if ($snapshot -and (Test-Path -LiteralPath $snapshot)) { Remove-Item -LiteralPath $snapshot }
    if ($anchor) { $anchor.Dispose() }
    Add-Content -LiteralPath $log -Encoding UTF8 -Value ("Fin: " + (Get-Date -Format o) + " Codigo: " + $result)
}
exit $result
