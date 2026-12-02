# Ejecutar con Windows PowerShell 5.1 x64, desde la raíz:
# powershell.exe -NoProfile -File .\ssis\ejecutar.ps1
param([switch]$Validar, [switch]$Actualizar)
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -ne 'Desktop' -or ![Environment]::Is64BitProcess) {
    throw 'Usar Windows PowerShell 5.1 x64 (powershell.exe), no PowerShell 7 ni WSL.'
}
$raiz = Split-Path $PSScriptRoot -Parent
$dll = "$env:windir\Microsoft.NET\assembly\GAC_MSIL\Microsoft.SqlServer.ManagedDTS\v4.0_16.0.0.0__89845dcd8080cc91\Microsoft.SqlServer.ManagedDTS.dll"
if (!(Test-Path -LiteralPath $dll)) { throw 'Falta el runtime SSIS 2022 de Windows.' }
[void][Reflection.Assembly]::LoadFrom($dll)
$datos = @{}
Get-Content -LiteralPath (Join-Path $raiz '.env') | ForEach-Object {
    if ($_ -match '^([A-Z_]+)=(.*)$') { $datos[$matches[1]] = $matches[2] }
}
if (!$datos.MSSQL_SA_PASSWORD) { throw 'Falta la contraseña local en .env.' }
$puerto = $(if ($datos.SQL_PORT) { $datos.SQL_PORT } else { '1436' })
$archivo = Join-Path $PSScriptRoot $(if ($Actualizar) { 'Actualizacion.dtsx' } else { 'CargaInicial.dtsx' })
if (!(Test-Path -LiteralPath $archivo)) { throw $(if ($Actualizar) { 'Primero ejecutar ssis\generar.ps1 -Actualizar.' } else { 'Primero ejecutar ssis\generar.ps1.' }) }
$app = New-Object Microsoft.SqlServer.Dts.Runtime.Application
$paquete = $app.LoadPackage($archivo, $null)
foreach ($conexion in $paquete.Connections) {
    $cadena = New-Object System.Data.OleDb.OleDbConnectionStringBuilder($conexion.ConnectionString)
    $cadena['Data Source'] = '127.0.0.1,' + $puerto
    $cadena['User ID'] = 'sa'
    $cadena['Password'] = $datos.MSSQL_SA_PASSWORD
    $conexion.ConnectionString = $cadena.ConnectionString
}
try {
    Write-Output $(if ($Validar) { 'Validando paquete SSIS...' } elseif ($Actualizar) { 'Ejecutando actualización SSIS SCD1/SCD2...' } else { 'Ejecutando paquete SSIS de carga inicial...' })
    $resultado = $(if ($Validar) { $paquete.Validate($null,$null,$null,$null) } else { $paquete.Execute() })
    foreach ($errorSsis in $paquete.Errors) {
        Write-Output ($errorSsis.Description.Replace($datos.MSSQL_SA_PASSWORD,'[oculto]'))
    }
    if ($resultado -ne [Microsoft.SqlServer.Dts.Runtime.DTSExecResult]::Success) {
        throw ('SSIS terminó con estado ' + $resultado + '. Revisar los mensajes anteriores.')
    }
    Write-Output ('SSIS: ' + $resultado)
} finally {
    # No guardar el paquete después de inyectar la contraseña.
    $paquete.Dispose()
}
