# Administrar la única tarea de esta instalación. Ejecutar con Windows PowerShell 5.1.
param([ValidateSet('Instalar','Estado','Ejecutar','Desactivar','Eliminar')][string]$Accion='Instalar',
      [ValidateRange(15,1440)][int]$CadaMinutos=60)
$ErrorActionPreference='Stop'
if($PSVersionTable.PSEdition -ne 'Desktop' -or ![Environment]::Is64BitProcess){throw 'Usar Windows PowerShell 5.1 x64.'}
$raiz=Split-Path $PSScriptRoot -Parent
$nombre='PRY3-BikeStoresDW-Actualizar'
$archivo=Join-Path $PSScriptRoot 'ejecutar-programado.ps1'
$argumentos='-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File "'+$archivo+'"'
$existente=Get-ScheduledTask -TaskPath '\' -TaskName $nombre -ErrorAction SilentlyContinue
if($existente -and ($existente.Actions.Count -ne 1 -or $existente.Actions[0].Arguments -ne $argumentos)){
    throw 'Ya existe una tarea de otra instalación con este nombre; no se modifica.'
}
switch($Accion){
 'Instalar' {
    foreach($f in @('.env','ssis\ejecutar-programado.ps1','ssis\orquestar.ps1','ssis\registro.ps1','ssis\ejecutar.ps1','ssis\Actualizacion.dtsx')){
        if(!(Test-Path -LiteralPath (Join-Path $raiz $f))){throw ('Falta '+$f)}
    }
    if($existente -and $existente.State -eq 'Running'){throw 'La tarea está ejecutándose; esperar antes de cambiarla.'}
    $usuario=[Security.Principal.WindowsIdentity]::GetCurrent().Name
    $accionTarea=New-ScheduledTaskAction -Execute "$env:windir\System32\WindowsPowerShell\v1.0\powershell.exe" -Argument $argumentos -WorkingDirectory $raiz
    $disparador=New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes($CadaMinutos) -RepetitionInterval (New-TimeSpan -Minutes $CadaMinutos)
    $principal=New-ScheduledTaskPrincipal -UserId $usuario -LogonType Interactive -RunLevel Limited
    # Los reintentos pertenecen al supervisor, no al Programador de tareas.
    $ajustes=New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 20)
    Register-ScheduledTask -TaskPath '\' -TaskName $nombre -Action $accionTarea -Trigger $disparador -Principal $principal -Settings $ajustes -Description 'Proyecto 3: actualizar BikeStoresDW con SSIS, preparar WSL y registrar como Programador. Requiere sesión Windows abierta.' -Force | Out-Null
    Write-Output ('Tarea instalada: '+$nombre+'; cada '+$CadaMinutos+' minutos; usuario '+$usuario)
 }
 'Ejecutar' {if(!$existente){throw 'Primero instalar la tarea.'};Start-ScheduledTask -TaskPath '\' -TaskName $nombre;Write-Output 'Inicio solicitado al Programador de tareas.'}
 'Desactivar' {if(!$existente){throw 'La tarea no existe.'};Disable-ScheduledTask -TaskPath '\' -TaskName $nombre|Out-Null;Write-Output 'Tarea desactivada; una ejecución en curso no se cancela.'}
 'Eliminar' {if(!$existente){throw 'La tarea no existe.'};if($existente.State -eq 'Running'){throw 'Esperar a que termine antes de eliminarla.'};Unregister-ScheduledTask -TaskPath '\' -TaskName $nombre -Confirm:$false;Write-Output 'Tarea eliminada; los datos y el historial se conservan.'}
}
if($Accion -ne 'Eliminar'){
    $tarea=Get-ScheduledTask -TaskPath '\' -TaskName $nombre -ErrorAction SilentlyContinue
    if(!$tarea){Write-Output 'Tarea todavía no instalada.';exit 0}
    $info=Get-ScheduledTaskInfo -TaskPath '\' -TaskName $nombre
    [pscustomobject]@{Tarea=$nombre;Estado=$tarea.State;Usuario=$tarea.Principal.UserId;UltimaEjecucion=$info.LastRunTime;Resultado=$info.LastTaskResult;ProximaEjecucion=$info.NextRunTime;Intervalo=$tarea.Triggers[0].Repetition.Interval}
}
