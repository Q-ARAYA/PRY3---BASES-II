# 6.5: cambia temporalmente solo el disparador de NUESTRA tarea y lo restaura en finally.
$ErrorActionPreference='Stop';[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)
if($PSVersionTable.PSEdition -ne 'Desktop' -or ![Environment]::Is64BitProcess){throw 'Usar Windows PowerShell 5.1 x64.'}
. (Join-Path $PSScriptRoot 'registro.ps1')
$ctx=ContextoRegistro (Split-Path $PSScriptRoot -Parent);$nombre='PRY3-BikeStoresDW-Actualizar'
$t=Get-ScheduledTask -TaskPath '\' -TaskName $nombre
$esperado='-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File "'+(Join-Path $PSScriptRoot 'ejecutar-programado.ps1')+'"'
if($t.State -eq 'Running' -or $t.Actions.Count -ne 1 -or $t.Actions[0].Arguments -ne $esperado -or !$t.Settings.Enabled){throw 'La tarea debe estar habilitada, inactiva y pertenecer a esta carpeta.'}
$respaldo=Export-ScheduledTask -TaskPath '\' -TaskName $nombre
$carpeta=Join-Path $ctx.Raiz ('tmp\automatizacion_'+[Guid]::NewGuid().ToString('N'));New-Item -ItemType Directory -Path $carpeta|Out-Null
[IO.File]::WriteAllText((Join-Path $carpeta 'tarea-original.xml'),$respaldo,[Text.UTF8Encoding]::new($false))
$script:evidencia=[ordered]@{InicioUtc=[DateTime]::UtcNow.ToString('o');Resultado='EnCurso';Pruebas=0;Disparos=@();Restaurada=$false;Error=''}
$c=$null;$keeper=$null;$candado=$null;$script:obs=@{}
function Evidencia{[IO.File]::WriteAllText((Join-Path $carpeta 'resultado.json'),($script:evidencia|ConvertTo-Json -Depth 7),[Text.UTF8Encoding]::new($false))}
function OK([bool]$v,[string]$m){if(!$v){throw $m};$script:evidencia.Pruebas++;Write-Output ('OK: '+$m)|Out-Host;Evidencia}
function Tabla([string]$s,[hashtable]$p=@{}){return ,(ConsultaRegistro $c $s $p)}
function Huella([bool]$Origen=$false){
 if($Origen){$tablas=@{'sales.customers'='customer_id';'sales.stores'='store_id';'sales.staffs'='staff_id';'sales.orders'='order_id';'sales.order_items'='order_id,item_id';'production.brands'='brand_id';'production.categories'='category_id';'production.products'='product_id';'production.stocks'='store_id,product_id'}}
 else{$tablas=@{'dw.DimFecha'='FechaKey';'dw.DimCliente'='ClienteKey';'dw.DimProducto'='ProductoKey';'dw.DimTienda'='TiendaKey';'dw.DimEmpleado'='EmpleadoKey';'dw.DimOrden'='OrdenKey';'dw.FactVenta'='VentaKey';'dw.FactInventario'='FechaKey,TiendaKey,ProductoID'}}
 $partes=@();foreach($tabla in @($tablas.Keys|Sort-Object)){
  $columnas=$(if($tabla -eq 'dw.FactInventario'){'FechaKey,TiendaKey,ProductoID,ProductoKey,Cantidad'}else{'*'})
  $prefijo=$(if($Origen){'BikeStores.'}else{''})
  $partes+="(SELECT $columnas FROM $prefijo$tabla ORDER BY $($tablas[$tabla]) FOR JSON PATH,INCLUDE_NULL_VALUES)"
 }
 return [string](Tabla ("SELECT CONVERT(varchar(64),HASHBYTES('SHA2_256',"+($partes -join '+')+'),2) AS H;')).Rows[0].H
}
function Programar([string]$fase){
 if((Get-ScheduledTask -TaskPath '\' -TaskName $nombre).State -eq 'Running'){throw 'Todavía hay una ejecución en curso.'}
 $turno=[pscustomobject]@{Fase=$fase;Hora=(Get-Date).AddSeconds(20);Logs=@(Get-ChildItem (Join-Path $ctx.Raiz 'tmp\programador') -Filter '*.log'|ForEach-Object Name);Archivos=@(Get-ChildItem $ctx.Carpeta -Filter '*.json'|ForEach-Object Name)}
 Set-ScheduledTask -TaskPath '\' -TaskName $nombre -Trigger (New-ScheduledTaskTrigger -Once -At $turno.Hora)|Out-Null
 Write-Output ('Esperando disparo por horario: '+$fase+'; '+$turno.Hora.ToString('HH:mm:ss'))|Out-Host
 return $turno
}
function Esperar($turno,[scriptblock]$Observar={}){
 $reloj=[Diagnostics.Stopwatch]::StartNew();$archivo=$null;$texto='';$terminacion=$null
 do{
  & $Observar $turno
  $nuevos=@(Get-ChildItem (Join-Path $ctx.Raiz 'tmp\programador') -Filter '*.log'|Where-Object {$_.Name -notin $turno.Logs})
  if($nuevos.Count -gt 1){throw 'Apareció más de una ejecución durante un disparo de prueba.'}
  if($nuevos.Count){$archivo=$nuevos[0];$texto=Get-Content -LiteralPath $archivo.FullName -Raw}
  if($archivo -and $texto -match 'Fin\. Codigo=(\d+)' -and (Get-ScheduledTask -TaskPath '\' -TaskName $nombre).State -ne 'Running'){break}
  $estado=Get-ScheduledTask -TaskPath '\' -TaskName $nombre;$infoActual=Get-ScheduledTaskInfo -TaskPath '\' -TaskName $nombre
  if($archivo -and $estado.State -ne 'Running' -and $infoActual.LastRunTime -ge $turno.Hora.AddSeconds(-1) -and $infoActual.LastTaskResult -ne 0){
   if(!$terminacion){$terminacion=[DateTime]::UtcNow}
   if(([DateTime]::UtcNow-$terminacion).TotalSeconds -gt 3){throw ('Windows terminó la tarea sin cierre completo. Código: '+$infoActual.LastTaskResult+'; log: '+$archivo.FullName)}
  }
  if($reloj.Elapsed.TotalSeconds -gt 900){throw ('La fase '+$turno.Fase+' excedió quince minutos.')};Start-Sleep -Milliseconds 100
 }while($true)
 $info=Get-ScheduledTaskInfo -TaskPath '\' -TaskName $nombre
 $m=[regex]::Match($texto,'Proceso:\s*([0-9a-fA-F-]{36})');if(!$m.Success){throw 'No apareció el ID de proceso en el log programado.'}
 $r=[pscustomobject]@{Fase=$turno.Fase;HoraPrevista=$turno.Hora.ToString('o');HoraReal=$info.LastRunTime.ToString('o');Codigo=[int]$info.LastTaskResult;ProcesoID=$m.Groups[1].Value;Log=$archivo.FullName}
 $script:evidencia.Disparos+=,$r;Evidencia
 OK ($info.LastRunTime -ge $turno.Hora.AddSeconds(-1) -and $info.LastRunTime -le $turno.Hora.AddMinutes(2)) ('El horario inició la fase '+$turno.Fase+' sin Start-ScheduledTask.')
 OK (!$texto.Contains($ctx.Clave)) ('El log de '+$turno.Fase+' no contiene la contraseña.')
 return $r
}
function Filas($r){return ,(Tabla 'SELECT e.*,p.EjecucionID AS Publicacion FROM etl.Ejecuciones e LEFT JOIN etl.Publicaciones p ON p.EjecucionID=e.EjecucionID WHERE e.ProcesoID=@g ORDER BY e.Intento;' @{'@g'=[Guid]$r.ProcesoID})}
function Correcta($r){
 $filas=Filas $r
 OK ($r.Codigo -eq 0 -and $filas.Rows.Count -eq 1 -and $filas.Rows[0].Origen -eq 'Programador' -and $filas.Rows[0].Estado -eq 'Correcta' -and !$filas.Rows[0].IsNull('Publicacion')) ('La fase '+$r.Fase+' publica exactamente una vez y queda Correcta/Programador.')
}
try{
 # Impedir dos arneses simultáneos. No bloquea el supervisor que esta prueba necesita.
 $candado=[IO.File]::Open((Join-Path $ctx.Raiz 'tmp\prueba-automatizacion.lock'),[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
 $i=New-Object Diagnostics.ProcessStartInfo;$i.FileName="$env:windir\System32\wsl.exe";$i.Arguments='-u root --exec bash -c "read -r -t 1800 fin"';$i.WorkingDirectory=$ctx.Raiz;$i.UseShellExecute=$false;$i.CreateNoWindow=$true;$i.RedirectStandardInput=$true;$i.RedirectStandardOutput=$true;$i.RedirectStandardError=$true
 $keeper=New-Object Diagnostics.Process;$keeper.StartInfo=$i;[void]$keeper.Start()
 # Preparación aislada de la consola del arnés, igual que la entrada del Programador.
 $i2=New-Object Diagnostics.ProcessStartInfo;$i2.FileName="$env:windir\System32\wsl.exe";$i2.Arguments='-u root --exec bash proyecto.sh iniciar';$i2.WorkingDirectory=$ctx.Raiz;$i2.UseShellExecute=$false;$i2.CreateNoWindow=$true;$i2.RedirectStandardOutput=$true;$i2.RedirectStandardError=$true
 $prep=New-Object Diagnostics.Process;$prep.StartInfo=$i2
 try{[void]$prep.Start();$o=$prep.StandardOutput.ReadToEndAsync();$e=$prep.StandardError.ReadToEndAsync();$reloj=[Diagnostics.Stopwatch]::StartNew()
  while(!$prep.WaitForExit(200)){if($reloj.Elapsed.TotalSeconds -gt 360){throw 'Preparar SQL excedió 360 segundos.'}}
  if($prep.ExitCode -ne 0){throw (DepurarMensaje ($o.GetAwaiter().GetResult()+$e.GetAwaiter().GetResult()) $ctx.Clave)}
 }finally{if(!$prep.HasExited){$prep.Kill()};$prep.Dispose()}
 $c=AbrirRegistro $ctx
 if((RecuperarPendientes $ctx) -ne 0){throw 'Resolver los intentos pendientes antes de la prueba integral.'}
 $origen=Huella $true
 $paquetes=@{};foreach($n in @('Actualizacion','CargaInicial')){$paquetes[$n]=(Get-FileHash (Join-Path $PSScriptRoot ($n+'.dtsx')) -Algorithm SHA256).Hash}

 $r=Esperar (Programar 'Normal');Correcta $r;$negocio=Huella
 OK ((Huella $true) -eq $origen) 'La carga por horario conserva las nueve tablas de BikeStores.'

 # Rechazo de una carga concurrente: no toca staging ni publica datos.
 [void](Tabla "DECLARE @r int; EXEC @r=sys.sp_getapplock @Resource=N'BikeStoresDW.CargaInicial',@LockMode=N'Exclusive',@LockOwner=N'Session',@LockTimeout=0; IF @r<0 THROW 52100,N'No se obtuvo el bloqueo de prueba.',1;")
 try{
  $rFallo=Esperar (Programar 'Bloqueo');$f=Filas $rFallo
  OK ($rFallo.Codigo -eq 2 -and $f.Rows.Count -eq 1 -and $f.Rows[0].Estado -eq 'EnCurso' -and $f.Rows[0].IsNull('Publicacion')) 'El fallo por bloqueo queda pendiente sin inventar una publicación ni reintentar.'
  OK ((Huella) -eq $negocio) 'El intento rechazado conserva exactamente los datos de negocio.'
 }finally{[void](Tabla "EXEC sys.sp_releaseapplock @Resource=N'BikeStoresDW.CargaInicial',@LockOwner=N'Session';")}
 $r=Esperar (Programar 'RecuperarFallo');Correcta $r;$f=Filas $rFallo
 OK ($f.Rows[0].Estado -eq 'Fallida' -and $f.Rows[0].CodigoSalida -eq 1 -and $f.Rows[0].Mensaje -match 'Otra carga' -and $f.Rows[0].IsNull('Publicacion')) 'El siguiente horario conserva el fallo original y cierra su auditoría.'
 OK ((Huella) -eq $negocio) 'Recuperar el fallo y actualizar no duplica ventas, versiones ni inventario.'

 # Interrumpir exclusivamente el trabajador de ESTE disparo, después de su COMMIT.
 $turno=Programar 'Interrupcion';$script:obs=@{J=$null;Muerto=$false;Conexion=$null;Tx=$null}
 try{
  $rCorte=Esperar $turno {
   param($turnoActual)
   if($script:obs.Muerto){return}
   $nuevos=@(Get-ChildItem $ctx.Carpeta -Filter '*.json'|Where-Object {$_.Name -notin $turnoActual.Archivos})
   if($nuevos.Count -gt 1){throw 'Más de un trabajador apareció durante la prueba de interrupción.'}
   if(!$nuevos.Count){return}
   $j=Get-Content -LiteralPath $nuevos[0].FullName -Raw|ConvertFrom-Json
   $script:obs.J=$j
   if(!$script:obs.Conexion){
    $t=Tabla 'SELECT EjecucionID FROM etl.Ejecuciones WHERE EjecucionID=@id;' @{'@id'=[Guid]$j.EjecucionID}
    if(!$t.Rows.Count){return}
    $script:obs.Conexion=AbrirRegistro $ctx;$script:obs.Tx=$script:obs.Conexion.BeginTransaction()
    $cmd=$script:obs.Conexion.CreateCommand();$cmd.Transaction=$script:obs.Tx;$cmd.CommandText='SELECT Estado FROM etl.Ejecuciones WITH(UPDLOCK,HOLDLOCK) WHERE EjecucionID=@id;';[void]$cmd.Parameters.AddWithValue('@id',[Guid]$j.EjecucionID);[void]$cmd.ExecuteScalar();$cmd.Dispose()
   }
   if($j.Fase -eq 'Resultado' -and $j.Resultado -eq 'Correcta'){
    if($j.Origen -ne 'Programador' -or $j.Equipo -ne $env:COMPUTERNAME){throw 'El trabajador no pertenece a esta prueba.'}
    $p=[Diagnostics.Process]::GetProcessById([int]$j.PID)
    try{if($p.StartTime.ToUniversalTime().Ticks -ne (FechaUtc $j.InicioProcesoUtc).Ticks){throw 'El PID pertenece a otro proceso.'};$p.Kill();$p.WaitForExit()}finally{$p.Dispose()}
    $script:obs.Muerto=$true;Write-Output 'Interrumpido el trabajador propio después de confirmar la publicación.'|Out-Host
   }
  }
  OK $script:obs.Muerto 'La prueba interrumpe el trabajador identificado por PID y hora de inicio.'
  $f=Filas $rCorte
  OK ($rCorte.Codigo -eq 2 -and $f.Rows.Count -eq 1 -and $f.Rows[0].Estado -eq 'EnCurso' -and !$f.Rows[0].IsNull('Publicacion')) 'La interrupción deja el COMMIT confirmado y el cierre de auditoría pendiente.'
 }finally{
  if($script:obs.Tx){$script:obs.Tx.Rollback();$script:obs.Tx.Dispose();$script:obs.Tx=$null}
  if($script:obs.Conexion){$script:obs.Conexion.Dispose();$script:obs.Conexion=$null}
 }
 $idCorte=[Guid](Filas $rCorte).Rows[0].EjecucionID
 $confirmacion=(Tabla 'SELECT PublicadoUtc FROM etl.Publicaciones WHERE EjecucionID=@id;' @{'@id'=$idCorte}).Rows[0].PublicadoUtc
 $r=Esperar (Programar 'RecuperarCierre');Correcta $r;$f=Filas $rCorte
 OK ($f.Rows.Count -eq 1 -and $f.Rows[0].Estado -eq 'Correcta' -and $f.Rows[0].CodigoSalida -eq 0 -and $f.Rows[0].Mensaje -match 'recuperado' -and $f.Rows[0].FinUtc -eq $confirmacion) 'El siguiente horario recupera el éxito desde su confirmación transaccional original.'
 OK ((Tabla 'SELECT COUNT(*) AS N FROM etl.Publicaciones WHERE EjecucionID=@id;' @{'@id'=$idCorte}).Rows[0].N -eq 1) 'Recuperar el cierre no vuelve a publicar el intento interrumpido.'
 OK ((Huella) -eq $negocio -and (Huella $true) -eq $origen) 'Las cinco fases conservan origen y negocio; solo cambian metadatos de captura y auditoría.'
 OK ((RecuperarPendientes $ctx) -eq 0 -and (Tabla "SELECT COUNT(*) AS N FROM etl.Ejecuciones WHERE Estado=N'EnCurso';").Rows[0].N -eq 0) 'No quedan archivos pendientes ni ejecuciones SQL EnCurso.'
 foreach($n in @('Actualizacion','CargaInicial')){OK ($paquetes[$n] -eq (Get-FileHash (Join-Path $PSScriptRoot ($n+'.dtsx')) -Algorithm SHA256).Hash) ('El paquete '+$n+' conserva su SHA-256.')}
 $script:evidencia.Resultado='Correcta'
}catch{$script:evidencia.Resultado='Fallida';$script:evidencia.Error=DepurarMensaje $_.Exception.Message $ctx.Clave;throw}
finally{
 if($script:obs.Tx){$script:obs.Tx.Rollback();$script:obs.Tx.Dispose()};if($script:obs.Conexion){$script:obs.Conexion.Dispose()}
 # Restaurar la definición original incluso si una comprobación falló. No borrar evidencias.
 try{
  Register-ScheduledTask -TaskPath '\' -TaskName $nombre -Xml $respaldo -Force|Out-Null
  [xml]$despues=Export-ScheduledTask -TaskPath '\' -TaskName $nombre;[xml]$antes=$respaldo
  if($despues.Task.Triggers.OuterXml -ne $antes.Task.Triggers.OuterXml -or $despues.Task.Actions.OuterXml -ne $antes.Task.Actions.OuterXml){throw 'La tarea no recuperó la definición original.'}
  $script:evidencia.Restaurada=$true;Write-Output 'Restaurado el horario y la acción originales.'
 }finally{
  if($c){$c.Dispose()};if($keeper){try{if(!$keeper.HasExited){$keeper.StandardInput.WriteLine('fin');$keeper.StandardInput.Close();if(!$keeper.WaitForExit(5000)){$keeper.Kill()}}}finally{$keeper.Dispose()}}
  if($candado){$candado.Dispose()};$script:evidencia.FinUtc=[DateTime]::UtcNow.ToString('o');Evidencia
 }
 Write-Output ('Evidencia: '+(Join-Path $carpeta 'resultado.json'))
}
Write-Output ('Comprobaciones de automatización aprobadas: '+$script:evidencia.Pruebas)
