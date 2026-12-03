# Subtarea 6.2: conserva las filas de auditoría porque representan intentos reales (Origen=Prueba).
param([string]$Raiz=(Split-Path $PSScriptRoot -Parent))
$ErrorActionPreference='Stop'
if($PSVersionTable.PSEdition -ne 'Desktop'){throw 'Usar Windows PowerShell 5.1 x64.'}
$datos=@{}
Get-Content -LiteralPath (Join-Path $Raiz '.env') | ForEach-Object { if($_ -match '^([A-Z_]+)=(.*)$'){$datos[$matches[1]]=$matches[2]} }
$b=New-Object System.Data.SqlClient.SqlConnectionStringBuilder
$b['Data Source']='tcp:127.0.0.1,'+$(if($datos.SQL_PORT){$datos.SQL_PORT}else{'1436'})
$b['Initial Catalog']='BikeStoresDW';$b['User ID']='sa';$b['Password']=$datos.MSSQL_SA_PASSWORD
$b['Encrypt']=$true;$b['TrustServerCertificate']=$true
$sql=New-Object System.Data.SqlClient.SqlConnection($b.ConnectionString);$sql.Open()
function Tabla([string]$texto){
    $cmd=$sql.CreateCommand();$cmd.CommandText=$texto;$cmd.CommandTimeout=30
    $ad=New-Object System.Data.SqlClient.SqlDataAdapter($cmd);$dt=New-Object System.Data.DataTable
    try{[void]$ad.Fill($dt);return ,$dt}finally{$ad.Dispose();$cmd.Dispose()}
}
$script:aprobadas=0
function Comprobar([bool]$valor,[string]$detalle){if(!$valor){throw $detalle};$script:aprobadas++;Write-Output ('OK: '+$detalle)}
function Total{ return [int](Tabla 'SELECT COUNT(*) AS Total FROM etl.Ejecuciones;').Rows[0].Total }
function Huella{
    $partes=@()
    foreach($t in @('DimFecha','DimCliente','DimProducto','DimTienda','DimEmpleado','DimOrden','FactVenta','FactInventario')){
        $orden=@{DimFecha='FechaKey';DimCliente='ClienteKey';DimProducto='ProductoKey';DimTienda='TiendaKey';DimEmpleado='EmpleadoKey';DimOrden='OrdenKey';FactVenta='VentaKey';FactInventario='FechaKey,TiendaKey,ProductoID'}[$t]
        $partes+="(SELECT * FROM dw.$t ORDER BY $orden FOR JSON PATH,INCLUDE_NULL_VALUES)"
    }
    $partes+='(SELECT * FROM etl.ControlActualizacion FOR JSON PATH,INCLUDE_NULL_VALUES)'
    return [string](Tabla ("SELECT CONVERT(varchar(64),HASHBYTES('SHA2_256',"+($partes -join '+')+'),2) AS Hash;')).Rows[0].Hash
}
function Proceso([string]$Directorio,[string]$Argumentos,[bool]$Observar=$false){
    $antes=@((Tabla 'SELECT EjecucionID FROM etl.Ejecuciones;').Rows | ForEach-Object { [string]$_.EjecucionID })
    $info=New-Object Diagnostics.ProcessStartInfo
    $info.FileName="$env:windir\System32\WindowsPowerShell\v1.0\powershell.exe"
    $info.Arguments='-NoProfile -ExecutionPolicy Bypass -File "'+(Join-Path $Directorio 'ssis\ejecutar.ps1')+'" '+$Argumentos
    $info.UseShellExecute=$false;$info.CreateNoWindow=$true
    $info.RedirectStandardOutput=$true;$info.RedirectStandardError=$true
    $p=New-Object Diagnostics.Process;$p.StartInfo=$info
    $enCurso=$false;$reloj=[Diagnostics.Stopwatch]::StartNew()
    try{
        [void]$p.Start();$out=$p.StandardOutput.ReadToEndAsync();$err=$p.StandardError.ReadToEndAsync()
        while(!$p.HasExited){
            if($Observar -and !$enCurso){
                foreach($r in (Tabla "SELECT EjecucionID,Estado FROM etl.Ejecuciones WHERE Origen=N'Prueba' AND Estado=N'EnCurso';").Rows){
                    if([string]$r.EjecucionID -notin $antes){$enCurso=$true}
                }
            }
            if($reloj.Elapsed.TotalSeconds -gt 90){throw 'La ejecución de prueba excedió 90 segundos.'}
            Start-Sleep -Milliseconds 100
        }
        $texto=$out.GetAwaiter().GetResult()+$err.GetAwaiter().GetResult()
        return [pscustomobject]@{Codigo=$p.ExitCode;Texto=$texto;EnCurso=$enCurso}
    }finally{if(!$p.HasExited){$p.Kill()};$p.Dispose()}
}
function Fila([string]$texto){
    $m=[regex]::Match($texto,'Ejecuci.n:\s*([0-9a-fA-F-]{36})')
    if(!$m.Success){throw 'El lanzador no devolvió un identificador válido.'}
    $id=[Guid]::Parse($m.Groups[1].Value)
    return (Tabla "SELECT * FROM etl.Ejecuciones WHERE EjecucionID='$id';").Rows[0]
}
$temporal=$null;$reserva=$null
try{
    $hashes=@{}
    foreach($n in @('CargaInicial','Actualizacion')){$hashes[$n]=(Get-FileHash -LiteralPath (Join-Path $Raiz "ssis\$n.dtsx") -Algorithm SHA256).Hash}
    Write-Output 'Prueba: actualización real registrada.'
    $n=Total;$r=Proceso $Raiz '-Actualizar -Origen Prueba' $true
    Comprobar ($r.Codigo -eq 0) 'La actualización real termina con código 0.'
    Comprobar $r.EnCurso 'El inicio EnCurso es visible antes de terminar SSIS.'
    Comprobar ((Total) -eq $n+1) 'La ejecución crea exactamente una fila.'
    $fila=Fila $r.Texto
    Comprobar ($fila.Estado -eq 'Correcta' -and $fila.CodigoSalida -eq 0 -and $fila.FinUtc -ge $fila.InicioUtc -and $fila.DuracionMs -ge 0) 'El fin correcto guarda código, fecha y duración.'
    Comprobar ($fila.TipoCarga -eq 'Actualizacion' -and $fila.Paquete -eq 'Actualizacion.dtsx' -and $fila.Origen -eq 'Prueba') 'Tipo, paquete y origen quedan asociados al mismo ID.'

    Write-Output 'Prueba: validar no ejecuta ni registra.'
    $n=Total;$huella=Huella;$r=Proceso $Raiz '-Actualizar -Validar -Origen Prueba'
    Comprobar ($r.Codigo -eq 0 -and (Total) -eq $n) 'La validación no crea ejecuciones.'
    Comprobar ((Huella) -eq $huella) 'Validar no cambia negocio ni el lote publicado.'

    Write-Output 'Prueba: rechazo real de repetir la carga inicial.'
    $n=Total;$r=Proceso $Raiz '-Origen Prueba';$fila=Fila $r.Texto
    Comprobar ($r.Codigo -eq 1 -and (Total) -eq $n+1) 'Un fallo real sale con código 1 y conserva su fila.'
    Comprobar ($fila.TipoCarga -eq 'Inicial' -and $fila.Estado -eq 'Fallida' -and $fila.CodigoSalida -eq 1 -and $fila.Mensaje -match 'El DW ya tiene datos') 'El error concreto del paquete queda en el registro.'
    Comprobar ((Huella) -eq $huella) 'El intento rechazado no cambia los datos del DW.'
    Comprobar (!$r.Texto.Contains($datos.MSSQL_SA_PASSWORD) -and !$fila.Mensaje.Contains($datos.MSSQL_SA_PASSWORD)) 'Los mensajes no muestran la contraseña local.'

    # Probar la depuración aislando únicamente esa función del código local del lanzador.
    $tokens=$null;$errores=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $Raiz 'ssis\registro.ps1'),[ref]$tokens,[ref]$errores)
    $funcion=$ast.Find({param($x) $x -is [Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq 'DepurarMensaje'},$true)
    . ([ScriptBlock]::Create($funcion.Extent.Text))
    $limpio=DepurarMensaje ('Clave literal '+$datos.MSSQL_SA_PASSWORD+"`nPassword=ClaveDePrueba;Pwd=OtraClave`nData Source=servidor;Initial Catalog=base;Password=Ejemplo;") $datos.MSSQL_SA_PASSWORD
    Comprobar (!$limpio.Contains($datos.MSSQL_SA_PASSWORD) -and !$limpio.Contains('ClaveDePrueba') -and !$limpio.Contains('OtraClave') -and !$limpio.Contains('Initial Catalog=')) 'La depuración elimina secretos y cadenas de conexión.'

    Write-Output 'Prueba: sin registro disponible no iniciar SSIS.'
    $tmpRaiz=[IO.Path]::GetFullPath((Join-Path $Raiz 'tmp'))
    $temporal=[IO.Path]::GetFullPath((Join-Path $tmpRaiz ('registro_'+[Guid]::NewGuid().ToString('N'))))
    New-Item -ItemType Directory -Force -Path (Join-Path $temporal 'ssis') | Out-Null
    Copy-Item -LiteralPath (Join-Path $Raiz 'ssis\ejecutar.ps1') -Destination (Join-Path $temporal 'ssis\ejecutar.ps1')
    Copy-Item -LiteralPath (Join-Path $Raiz 'ssis\registro.ps1') -Destination (Join-Path $temporal 'ssis\registro.ps1')
    $reserva=New-Object Net.Sockets.Socket([Net.Sockets.AddressFamily]::InterNetwork,[Net.Sockets.SocketType]::Stream,[Net.Sockets.ProtocolType]::Tcp)
    $reserva.ExclusiveAddressUse=$true;$reserva.Bind([Net.IPEndPoint]::new([Net.IPAddress]::Loopback,0))
    # Puerto reservado pero sin escucha. El .env temporal contiene solo una contraseña falsa.
    "MSSQL_SA_PASSWORD=SoloPruebaSinCredenciales!1`nSQL_PORT=$($reserva.LocalEndPoint.Port)" | Set-Content -LiteralPath (Join-Path $temporal '.env') -Encoding ASCII
    $n=Total;$r=Proceso $temporal '-Actualizar -Origen Prueba'
    Comprobar ($r.Codigo -eq 2 -and $r.Texto -match 'No se ejecutó SSIS' -and $r.Texto -notmatch 'Ejecutando actualización') 'Si no se confirma el inicio, SSIS no arranca.'
    Comprobar ((Total) -eq $n -and (Huella) -eq $huella) 'El fallo de registro no cambia auditoría ni negocio.'
    foreach($nombre in @('CargaInicial','Actualizacion')){
        Comprobar ($hashes[$nombre] -eq (Get-FileHash -LiteralPath (Join-Path $Raiz "ssis\$nombre.dtsx") -Algorithm SHA256).Hash) ('El paquete '+$nombre+' no se guarda con credenciales.')
    }
    Write-Output ('Comprobaciones del lanzador aprobadas: '+$script:aprobadas)
}finally{
    if($reserva){$reserva.Dispose()}
    if($temporal -and (Test-Path -LiteralPath $temporal)){
        $destino=[IO.Path]::GetFullPath($temporal);$limite=[IO.Path]::GetFullPath((Join-Path $Raiz 'tmp'))+[IO.Path]::DirectorySeparatorChar
        if(!$destino.StartsWith($limite,[StringComparison]::OrdinalIgnoreCase)){throw 'La ruta temporal no pertenece a tmp; no eliminar.'}
        Remove-Item -LiteralPath $destino -Recurse -Force
    }
    $sql.Dispose()
}
