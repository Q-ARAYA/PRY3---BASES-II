# Verificación de configuración. -Ejecutar añade una ejecución real desde el Programador.
param([switch]$Ejecutar)
$ErrorActionPreference='Stop';[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)
. (Join-Path $PSScriptRoot 'registro.ps1')
$ctx=ContextoRegistro (Split-Path $PSScriptRoot -Parent);$nombre='PRY3-BikeStoresDW-Actualizar';$n=0
function OK([bool]$v,[string]$m){if(!$v){throw $m};$script:n++;Write-Output ('OK: '+$m)}
$t=Get-ScheduledTask -TaskPath '\' -TaskName $nombre
[xml]$xml=Export-ScheduledTask -TaskPath '\' -TaskName $nombre
$argsEsperados='-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File "'+(Join-Path $PSScriptRoot 'ejecutar-programado.ps1')+'"'
OK ($t.Actions.Count -eq 1 -and $t.Actions[0].Arguments -eq $argsEsperados -and $t.Actions[0].Execute -eq "$env:windir\System32\WindowsPowerShell\v1.0\powershell.exe" -and $t.Actions[0].WorkingDirectory -eq $ctx.Raiz) 'La acción usa PowerShell 5.1 x64, el script y el directorio correctos.'
OK ($t.Principal.LogonType -eq 'Interactive' -and $t.Principal.RunLevel -eq 'Limited') 'Se usa una sesión Windows abierta sin contraseña ni elevación.'
OK ($t.Triggers.Count -eq 1 -and [Xml.XmlConvert]::ToTimeSpan($t.Triggers[0].Repetition.Interval).TotalMinutes -ge 15 -and !$t.Triggers[0].Repetition.Duration) 'Hay un disparador periódico sin fecha de caducidad.'
OK ($t.Settings.MultipleInstances -eq 'IgnoreNew' -and $t.Settings.RestartCount -eq 0) 'No se solapan instancias ni se añaden reintentos externos al supervisor.'
OK ($t.Settings.ExecutionTimeLimit -eq 'PT20M' -and $t.Settings.StartWhenAvailable) 'La tarea tiene límite de veinte minutos y recupera inicios omitidos.'
OK (!$xml.OuterXml.Contains($ctx.Clave) -and $t.Actions[0].Arguments -notmatch '(?i)password|pwd=') 'La definición de la tarea no contiene la contraseña SQL.'
if($Ejecutar){
 if($t.State -eq 'Running'){throw 'Esperar a que termine la ejecución en curso antes de probar otra.'}
 $carpeta=Join-Path $ctx.Raiz 'tmp\programador'
 $antes=@(Get-ChildItem -LiteralPath $carpeta -Filter '*.log' -ErrorAction SilentlyContinue|ForEach-Object Name)
 Start-ScheduledTask -TaskPath '\' -TaskName $nombre
 $reloj=[Diagnostics.Stopwatch]::StartNew();$nuevo=$null
 do{
  $nuevos=@(Get-ChildItem -LiteralPath $carpeta -Filter '*.log' -ErrorAction SilentlyContinue|Where-Object {$_.Name -notin $antes})
  if($nuevos.Count -eq 1){$nuevo=$nuevos[0];$contenido=Get-Content -LiteralPath $nuevo.FullName -Raw}
  if($nuevo -and $contenido -match 'Fin\. Codigo=' -and (Get-ScheduledTask -TaskPath '\' -TaskName $nombre).State -ne 'Running'){break}
  if($reloj.Elapsed.TotalSeconds -gt 900){throw 'La tarea no terminó dentro de quince minutos; revisar su estado y log.'}
  Start-Sleep -Seconds 1
 }while($true)
 $info=Get-ScheduledTaskInfo -TaskPath '\' -TaskName $nombre
 OK ($info.LastTaskResult -eq 0 -and $contenido -match 'Fin\. Codigo=0') 'La ejecución iniciada por el Programador termina con resultado 0.'
 OK (!$contenido.Contains($ctx.Clave)) 'El log de preparación y supervisor no muestra la contraseña.'
 $m=[regex]::Match($contenido,'Proceso:\s*([0-9a-fA-F-]{36})')
 OK $m.Success 'El log permite encontrar el proceso SQL de esta ejecución.'
 # Consultar de inmediato; si SQL no está disponible, no se inventa evidencia de ejecución.
 $c=AbrirRegistro $ctx
 try{
  $tabla=ConsultaRegistro $c 'SELECT e.*,p.EjecucionID AS Publicacion FROM etl.Ejecuciones e LEFT JOIN etl.Publicaciones p ON p.EjecucionID=e.EjecucionID WHERE e.ProcesoID=@g ORDER BY e.Intento;' @{'@g'=[Guid]$m.Groups[1].Value}
  OK ($tabla.Rows.Count -ge 1 -and @($tabla.Rows|Where-Object {$_.Origen -ne 'Programador' -or $_.Estado -eq 'EnCurso'}).Count -eq 0) 'Los intentos quedan cerrados y tienen Origen=Programador.'
  $ultima=$tabla.Rows[$tabla.Rows.Count-1]
  OK ($ultima.Estado -eq 'Correcta' -and !$ultima.IsNull('Publicacion')) 'La última ejecución tiene confirmación de publicación transaccional.'
 }finally{$c.Dispose()}
 Write-Output ('Log: '+$nuevo.FullName)
}
Write-Output ('Comprobaciones de programación aprobadas: '+$n)
