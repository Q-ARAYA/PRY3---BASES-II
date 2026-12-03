param([string]$Raiz=(Split-Path $PSScriptRoot -Parent))
$ErrorActionPreference='Stop';[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)
. (Join-Path $PSScriptRoot 'registro.ps1')
$ctx=ContextoRegistro $Raiz;$c=AbrirRegistro $ctx;$script:n=0;$propios=@();$tmp=$null;$socket=$null
function OK([bool]$v,[string]$m){if(!$v){throw $m};$script:n++;Write-Output "OK: $m"}
function Tabla([string]$s){return ,(ConsultaRegistro $c $s)}
function Huella{
 $partes=@();foreach($t in @('DimFecha','DimCliente','DimProducto','DimTienda','DimEmpleado','DimOrden','FactVenta','FactInventario')){
 $orden=@{DimFecha='FechaKey';DimCliente='ClienteKey';DimProducto='ProductoKey';DimTienda='TiendaKey';DimEmpleado='EmpleadoKey';DimOrden='OrdenKey';FactVenta='VentaKey';FactInventario='FechaKey,TiendaKey,ProductoID'}[$t]
 $partes+="(SELECT * FROM dw.$t ORDER BY $orden FOR JSON PATH,INCLUDE_NULL_VALUES)"}
 $partes+='(SELECT * FROM etl.ControlActualizacion FOR JSON PATH,INCLUDE_NULL_VALUES)'
 return [string](Tabla ("SELECT CONVERT(varchar(64),HASHBYTES('SHA2_256',"+($partes -join '+')+'),2) AS H;')).Rows[0].H
}
function Nuevo{
 $id=[Guid]::NewGuid().ToString();return [pscustomobject]@{EjecucionID=$id;ProcesoID=$id;Intento=1;TipoCarga='Actualizacion';Origen='Prueba';Equipo=$env:COMPUTERNAME;PID=2147480000;InicioProcesoUtc=[DateTime]::UtcNow.ToString('o');CreadoUtc=[DateTime]::UtcNow.ToString('o');Fase='Ejecutando';Ejecutado=$true;Resultado=$null;Codigo=$null;ResultadoUtc=$null;Mensaje='';Transitorio=$false;UltimoError=''}
}
function Lanzar([string]$root,[string]$argsTexto,[scriptblock]$Observar={}){
 $i=New-Object Diagnostics.ProcessStartInfo;$i.FileName="$env:windir\System32\WindowsPowerShell\v1.0\powershell.exe"
 $i.Arguments='-NoProfile -ExecutionPolicy Bypass -File "'+(Join-Path $root 'ssis\orquestar.ps1')+'" '+$argsTexto
 $i.UseShellExecute=$false;$i.CreateNoWindow=$true;$i.RedirectStandardOutput=$true;$i.RedirectStandardError=$true
 $i.StandardOutputEncoding=[Text.UTF8Encoding]::new($false);$i.StandardErrorEncoding=[Text.UTF8Encoding]::new($false)
 $p=New-Object Diagnostics.Process;$p.StartInfo=$i
 try{[void]$p.Start();$o=$p.StandardOutput.ReadToEndAsync();$e=$p.StandardError.ReadToEndAsync();$reloj=[Diagnostics.Stopwatch]::StartNew()
 while(!$p.WaitForExit(100)){& $Observar;if($reloj.Elapsed.TotalSeconds -gt 100){throw 'La prueba excedió 100 segundos.'}}
 return [pscustomobject]@{Codigo=$p.ExitCode;Texto=($o.GetAwaiter().GetResult()+$e.GetAwaiter().GetResult())}
 }finally{if(!$p.HasExited){$p.Kill();$p.WaitForExit()};$p.Dispose()}
}
try{
 $h=Huella
 $j=Nuevo;$propios+=,$j;RegistrarInicioIntento $c $j;GuardarIntento $ctx $j
 OK ((RecuperarIntento $ctx $j) -eq 'Recuperado' -and $j.Resultado -eq 'Interrumpida') 'Un proceso muerto sin publicación queda Interrumpida.'
 $fin=$j.ResultadoUtc
 OK ((RecuperarIntento $ctx $j) -eq 'Cerrado' -and $j.ResultadoUtc -eq $fin) 'La recuperación repetida conserva el cierre.'
 $v=Nuevo;$propios+=,$v;$v.PID=$PID;$v.InicioProcesoUtc=[Diagnostics.Process]::GetCurrentProcess().StartTime.ToUniversalTime().ToString('o');$v.CreadoUtc=[DateTime]::UtcNow.AddHours(-2).ToString('o')
 RegistrarInicioIntento $c $v;GuardarIntento $ctx $v
 OK ((RecuperarIntento $ctx $v) -eq 'Activo' -and $v.Fase -ne 'Cerrado') 'Un proceso vivo se respeta aunque el registro sea antiguo.'
 $v.InicioProcesoUtc=[DateTime]::UtcNow.AddDays(-1).ToString('o');GuardarIntento $ctx $v
 OK ((RecuperarIntento $ctx $v) -eq 'Recuperado') 'Un PID reutilizado no se confunde con el proceso original.'
 OK ((Huella) -eq $h) 'La recuperación de metadatos no cambia datos ni lote del DW.'
 OK (!(ErrorTransitorio $null 'Login failed for user') -and !(ErrorTransitorio $null 'El DW ya tiene datos') -and (ErrorTransitorio $null 'connection refused')) 'Solo los errores transitorios permiten reintentos.'
 $r=Lanzar $Raiz '-Inicial -Origen Prueba -MaxIntentos 3 -EsperaSegundos 1'
 OK ($r.Codigo -eq 1 -and ([regex]::Matches($r.Texto,'Intento \d/')).Count -eq 1 -and (Huella) -eq $h) 'La carga inicial rechazada nunca se reintenta ni modifica negocio.'

 # Puerto propio reservado sin escucha: ninguna carga puede ejecutarse allí.
 $tmp=Join-Path (Join-Path $Raiz 'tmp') ('recuperacion_'+[Guid]::NewGuid().ToString('N'));New-Item -ItemType Directory -Path (Join-Path $tmp 'ssis') -Force|Out-Null
 foreach($f in @('orquestar.ps1','ejecutar.ps1','registro.ps1','Actualizacion.dtsx')){Copy-Item -LiteralPath (Join-Path $Raiz ('ssis\'+$f)) -Destination (Join-Path $tmp ('ssis\'+$f))}
 $socket=New-Object Net.Sockets.Socket([Net.Sockets.AddressFamily]::InterNetwork,[Net.Sockets.SocketType]::Stream,[Net.Sockets.ProtocolType]::Tcp);$socket.ExclusiveAddressUse=$true;$socket.Bind([Net.IPEndPoint]::new([Net.IPAddress]::Loopback,0))
 "MSSQL_SA_PASSWORD=SoloPruebaFalsa!123`nSQL_PORT=$($socket.LocalEndPoint.Port)"|Set-Content -LiteralPath (Join-Path $tmp '.env') -Encoding ASCII
 $r=Lanzar $tmp '-Origen Prueba -MaxIntentos 2 -EsperaSegundos 1'
 $js=@(Get-ChildItem (Join-Path $tmp 'tmp\ejecuciones') -Filter '*.json'|ForEach-Object{Get-Content $_.FullName -Raw|ConvertFrom-Json})
 OK ($r.Codigo -eq 2 -and $js.Count -eq 2 -and @($js|Where-Object {$_.Ejecutado}).Count -eq 0) 'Una caída de conexión agota exactamente dos intentos sin ejecutar SSIS.'
 Copy-Item -LiteralPath (Join-Path $Raiz '.env') -Destination (Join-Path $tmp '.env')
 $r=Lanzar $tmp '-Recuperar'
 $g=[Guid]$js[0].ProcesoID;$filas=Tabla "SELECT * FROM etl.Ejecuciones WHERE ProcesoID='$g';"
 OK ($r.Codigo -eq 0 -and $filas.Rows.Count -eq 2 -and @($filas.Rows|Where-Object {$_.Estado -ne 'Fallida'}).Count -eq 0 -and (Huella) -eq $h) 'Al regresar SQL, se recuperan ambos fallos sin repetir ETL.'

 # Otra secuencia: SQL vuelve después del primer intento, antes del segundo.
 $borrar=[IO.Path]::GetFullPath((Join-Path $tmp 'tmp\ejecuciones'));$base=[IO.Path]::GetFullPath((Join-Path $Raiz 'tmp'))+[IO.Path]::DirectorySeparatorChar
 if(!$borrar.StartsWith($base,[StringComparison]::OrdinalIgnoreCase)){throw 'Ruta temporal fuera de tmp.'}
 Remove-Item -LiteralPath $borrar -Recurse -Force
 "MSSQL_SA_PASSWORD=SoloPruebaFalsa!123`nSQL_PORT=$($socket.LocalEndPoint.Port)"|Set-Content -LiteralPath (Join-Path $tmp '.env') -Encoding ASCII
 $script:restaurado=$false
 $r=Lanzar $tmp '-Origen Prueba -MaxIntentos 3 -EsperaSegundos 3' {
  if(!$script:restaurado){foreach($a in @(Get-ChildItem (Join-Path $tmp 'tmp\ejecuciones') -Filter '*.json' -ErrorAction SilentlyContinue)){
   $v=Get-Content $a.FullName -Raw|ConvertFrom-Json
   if($v.Resultado -eq 'Fallida' -and !$v.Ejecutado){Copy-Item -LiteralPath (Join-Path $Raiz '.env') -Destination (Join-Path $tmp '.env');$script:restaurado=$true}
  }}
 }
 OK ($r.Codigo -eq 0 -and $script:restaurado) 'El segundo intento publica correctamente cuando regresa la conexión.'
 $r=Lanzar $tmp '-Recuperar'
 $js=@(Get-ChildItem (Join-Path $tmp 'tmp\ejecuciones') -Filter '*.json'|ForEach-Object{Get-Content $_.FullName -Raw|ConvertFrom-Json});$g=[Guid]$js[0].ProcesoID
 $filas=Tabla "SELECT e.Intento,e.Estado,p.EjecucionID AS Publicacion FROM etl.Ejecuciones e LEFT JOIN etl.Publicaciones p ON p.EjecucionID=e.EjecucionID WHERE e.ProcesoID='$g' ORDER BY e.Intento;"
 OK ($r.Codigo -eq 0 -and $filas.Rows.Count -eq 2 -and $filas.Rows[0].Estado -eq 'Fallida' -and $filas.Rows[1].Estado -eq 'Correcta' -and !$filas.Rows[1].IsNull('Publicacion') -and $filas.Rows[0].IsNull('Publicacion')) 'Los reintentos comparten proceso y solo el segundo tiene publicación.'

 # Simular pérdida del cierre local después de una publicación real confirmada.
 $ultimo=$js|Where-Object {$_.Resultado -eq 'Correcta'}|Select-Object -First 1
 $ultimo.PID=2147480000;$ultimo.Fase='Ejecutando';$ultimo.Resultado=$null;$ultimo.ResultadoUtc=$null;$ultimo.Codigo=$null
 $local=ContextoRegistro $tmp;GuardarIntento $local $ultimo;$h=Huella
 OK ((RecuperarIntento $local $ultimo) -eq 'Recuperado' -and $ultimo.Resultado -eq 'Correcta' -and (Huella) -eq $h) 'Un cierre local perdido se recupera sin volver a ejecutar SSIS.'
 # Interrumpir solamente nuestro trabajador después del COMMIT y antes del cierre SQL.
 $grupo=[Guid]::NewGuid();$bloqueador=$null;$tx=$null;$p=$null;$jCrash=$null
 try{
  $i=New-Object Diagnostics.ProcessStartInfo;$i.FileName="$env:windir\System32\WindowsPowerShell\v1.0\powershell.exe"
  $i.Arguments='-NoProfile -ExecutionPolicy Bypass -File "'+(Join-Path $Raiz 'ssis\ejecutar.ps1')+'" -Actualizar -Origen Prueba -ProcesoID '+$grupo
  $i.UseShellExecute=$false;$i.CreateNoWindow=$true;$i.RedirectStandardOutput=$true;$i.RedirectStandardError=$true
  $p=New-Object Diagnostics.Process;$p.StartInfo=$i;[void]$p.Start();$o=$p.StandardOutput.ReadToEndAsync();$e=$p.StandardError.ReadToEndAsync()
  $reloj=[Diagnostics.Stopwatch]::StartNew()
  do{
   $t=Tabla "SELECT EjecucionID FROM etl.Ejecuciones WHERE ProcesoID='$grupo';"
   if($t.Rows.Count){break};if($p.HasExited -or $reloj.Elapsed.TotalSeconds -gt 20){throw 'No apareció el inicio de la prueba de interrupción.'};Start-Sleep -Milliseconds 25
  }while($true)
  $id=[Guid]$t.Rows[0].EjecucionID;$bloqueador=AbrirRegistro $ctx;$tx=$bloqueador.BeginTransaction()
  $cmd=$bloqueador.CreateCommand();$cmd.Transaction=$tx;$cmd.CommandText="SELECT Estado FROM etl.Ejecuciones WITH(UPDLOCK,HOLDLOCK) WHERE EjecucionID='$id';";[void]$cmd.ExecuteScalar();$cmd.Dispose()
  # UPDLOCK permite las lecturas del publicador, pero retiene el cierre de auditoría.
  do{
   $archivo=Join-Path $ctx.Carpeta ($id.ToString()+'.json')
   if(Test-Path -LiteralPath $archivo){$jCrash=Get-Content -LiteralPath $archivo -Raw|ConvertFrom-Json}
   if($jCrash -and $jCrash.Fase -eq 'Resultado' -and $jCrash.Resultado -eq 'Correcta'){break}
   if($p.HasExited -or $reloj.Elapsed.TotalSeconds -gt 30){throw 'No se alcanzó el punto posterior a la publicación.'};Start-Sleep -Milliseconds 25
  }while($true)
  $p.Kill();$p.WaitForExit();$tx.Rollback();$tx.Dispose();$tx=$null
  $t=Tabla "SELECT e.Estado,p.EjecucionID AS Publicacion FROM etl.Ejecuciones e LEFT JOIN etl.Publicaciones p ON p.EjecucionID=e.EjecucionID WHERE e.EjecucionID='$id';"
  OK ($t.Rows[0].Estado -eq 'EnCurso' -and !$t.Rows[0].IsNull('Publicacion')) 'La interrupción real deja una publicación confirmada con auditoría pendiente.'
  $jCrash.Fase='Ejecutando';$jCrash.Resultado=$null;$jCrash.ResultadoUtc=$null;$jCrash.Codigo=$null;GuardarIntento $ctx $jCrash
  $h=Huella
  OK ((RecuperarIntento $ctx $jCrash) -eq 'Recuperado' -and $jCrash.Resultado -eq 'Correcta' -and (Huella) -eq $h) 'La confirmación transaccional recupera el éxito sin repetir la publicación.'
 }finally{
  if($p){if(!$p.HasExited){$p.Kill();$p.WaitForExit()};$p.Dispose()}
  if($tx){$tx.Rollback();$tx.Dispose()};if($bloqueador){$bloqueador.Dispose()}
  if($jCrash -and $jCrash.Fase -ne 'Cerrado'){[void](RecuperarIntento $ctx $jCrash)}
 }

 Write-Output ('Comprobaciones de recuperación aprobadas: '+$script:n)
}finally{
 foreach($j in $propios){if($j.Fase -ne 'Cerrado'){$j.PID=2147480000;try{[void](RecuperarIntento $ctx $j)}catch{Write-Warning 'Fixture de auditoría pendiente; usar -Recuperar.'}}}
 if($socket){$socket.Dispose()};$c.Dispose()
 if($tmp -and (Test-Path -LiteralPath $tmp)){
  $destino=[IO.Path]::GetFullPath($tmp);$limite=[IO.Path]::GetFullPath((Join-Path $Raiz 'tmp'))+[IO.Path]::DirectorySeparatorChar
  if(!$destino.StartsWith($limite,[StringComparison]::OrdinalIgnoreCase)){throw 'No eliminar fuera de tmp.'}
  # Conservar metadatos recuperables incluso si el arnés falla a mitad de una prueba.
  foreach($a in @(Get-ChildItem -LiteralPath (Join-Path $tmp 'tmp\ejecuciones') -Filter '*.json' -ErrorAction SilentlyContinue)){
   $pendiente=Get-Content -LiteralPath $a.FullName -Raw|ConvertFrom-Json
   if($pendiente.Fase -ne 'Cerrado'){GuardarIntento $ctx $pendiente}
  }
  Remove-Item -LiteralPath $destino -Recurse -Force
 }
}
