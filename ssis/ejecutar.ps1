# Ejecutor de un solo intento. El supervisor es orquestar.ps1.
param([switch]$Validar,[switch]$Actualizar,
    [ValidateSet('Manual','Programador','Prueba')][string]$Origen='Manual',
    [Guid]$ProcesoID=[Guid]::Empty,[ValidateRange(1,3)][int]$Intento=1)
$ErrorActionPreference='Stop';[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)
if($PSVersionTable.PSEdition -ne 'Desktop' -or ![Environment]::Is64BitProcess){throw 'Usar Windows PowerShell 5.1 x64.'}
. (Join-Path $PSScriptRoot 'registro.ps1')
$ctx=ContextoRegistro (Split-Path $PSScriptRoot -Parent)
$id=[Guid]::NewGuid();if($ProcesoID -eq [Guid]::Empty){$ProcesoID=$id}
$tipo=$(if($Actualizar){'Actualizacion'}else{'Inicial'})
$archivo=Join-Path $PSScriptRoot $(if($Actualizar){'Actualizacion.dtsx'}else{'CargaInicial.dtsx'})
$j=[pscustomobject]@{EjecucionID=$id.ToString();ProcesoID=$ProcesoID.ToString();Intento=$Intento;TipoCarga=$tipo;Origen=$Origen;
    Equipo=$env:COMPUTERNAME;PID=$PID;InicioProcesoUtc=[Diagnostics.Process]::GetCurrentProcess().StartTime.ToUniversalTime().ToString('o');
    CreadoUtc=[DateTime]::UtcNow.ToString('o');Fase='Preparado';Ejecutado=$false;Resultado=$null;Codigo=$null;ResultadoUtc=$null;Mensaje='';Transitorio=$false;UltimoError=''}
$c=$null;$paquete=$null;$codigo=0;$inicio=$false;$resultadoSDK=$null
try{
    if(!$Validar){
        GuardarIntento $ctx $j;$j.Fase='Registrando';GuardarIntento $ctx $j
        $c=AbrirRegistro $ctx;RegistrarInicioIntento $c $j;$inicio=$true
        [void](ConsultaRegistro $c 'SELECT TOP(0) * FROM etl.Publicaciones;')
        Write-Output ('Ejecución: '+$id)
    }
    $dll="$env:windir\Microsoft.NET\assembly\GAC_MSIL\Microsoft.SqlServer.ManagedDTS\v4.0_16.0.0.0__89845dcd8080cc91\Microsoft.SqlServer.ManagedDTS.dll"
    if(!(Test-Path -LiteralPath $dll)){throw 'Falta el runtime SSIS 2022.'}
    if(!(Test-Path -LiteralPath $archivo)){throw 'Falta generar el paquete correspondiente.'}
    [void][Reflection.Assembly]::LoadFrom($dll)
    $app=New-Object Microsoft.SqlServer.Dts.Runtime.Application;$paquete=$app.LoadPackage($archivo,$null)
    foreach($conexion in $paquete.Connections){
        $b=New-Object Data.OleDb.OleDbConnectionStringBuilder($conexion.ConnectionString)
        $b['OLE DB Services']=-2;$b['Data Source']='127.0.0.1,'+$ctx.Puerto;$b['User ID']='sa';$b['Password']=$ctx.Clave;$conexion.ConnectionString=$b.ConnectionString
    }
    if(!$Validar){
        $tareas=@($paquete.Executables | Where-Object {$_.Name -eq '01 Preparar carga'})
        if($tareas.Count -ne 1){throw 'No se encontró la tarea inicial para identificar la publicación.'}
        $sqlOriginal=$tareas[0].Properties['SqlStatementSource'].GetValue($tareas[0])
        $tareas[0].Properties['SqlStatementSource'].SetValue($tareas[0],"EXEC sys.sp_set_session_context @key=N'EjecucionID',@value=N'$id'; "+$sqlOriginal)
        $j.Fase='Ejecutando';$j.Ejecutado=$true;GuardarIntento $ctx $j
    }
    Write-Output $(if($Validar){'Validando paquete SSIS...'}elseif($Actualizar){'Ejecutando actualización SSIS SCD1/SCD2...'}else{'Ejecutando paquete SSIS de carga inicial...'})
    $resultadoSDK=$(if($Validar){$paquete.Validate($null,$null,$null,$null)}else{$paquete.Execute()})
    $errores=@($paquete.Errors | ForEach-Object {$_.Description}) -join [Environment]::NewLine
    $paquete.Dispose();$paquete=$null
    if($Validar){if($resultadoSDK -ne [Microsoft.SqlServer.Dts.Runtime.DTSExecResult]::Success){throw $errores}}
    else{
        $pub=PublicacionIntento $c $j
        if($pub){
            $j.Resultado='Correcta';$j.Codigo=0
            if($resultadoSDK -ne [Microsoft.SqlServer.Dts.Runtime.DTSExecResult]::Success){$j.Mensaje='Publicación confirmada pese a un error posterior de SSIS.'}
        }elseif($resultadoSDK -ne [Microsoft.SqlServer.Dts.Runtime.DTSExecResult]::Success){throw ('SSIS terminó con estado Failure.'+[Environment]::NewLine+$errores)}
        else{throw 'SSIS terminó, pero falta la confirmación transaccional. Resultado pendiente de recuperación.'}
        $j.ResultadoUtc=[DateTime]::UtcNow.ToString('o');$j.Fase='Resultado';GuardarIntento $ctx $j
        RegistrarFinIntento $c $j;$j.Fase='Cerrado';GuardarIntento $ctx $j
    }
    Write-Output 'SSIS: Success'
}catch{
    $errorOriginal=$_.Exception;$seguro=DepurarMensaje $errorOriginal.Message $ctx.Clave
    $codigo=1
    if($Validar){[Console]::Error.WriteLine($seguro)}else{
        if($paquete){$paquete.Dispose();$paquete=$null}
        $j.UltimoError=$seguro.Substring(0,[Math]::Min(2000,$seguro.Length))
        $j.Transitorio=ErrorTransitorio $errorOriginal $seguro
        if($j.Resultado -ne 'Correcta'){
            $j.Resultado='Fallida';$j.Codigo=1;$j.Mensaje=$j.UltimoError;$j.ResultadoUtc=[DateTime]::UtcNow.ToString('o')
        }
        try{
            GuardarIntento $ctx $j
            if(!$inicio){
                $codigo=2
                [Console]::Error.WriteLine(('No se pudo confirmar el inicio del registro. No se ejecutó SSIS. ID: '+$id+'. '+$seguro))
            }elseif($j.Resultado -eq 'Correcta'){
                $codigo=2
                [Console]::Error.WriteLine(('La carga se publicó; el cierre del registro está pendiente. No repetir el ETL. ID: '+$id))
            }else{
                # Solo cerrar como fallo si ya no queda una transacción SQL publicando.
                if($c){$c.Dispose()};$c=AbrirRegistro $ctx
                $r=ConsultaRegistro $c "DECLARE @r int; EXEC @r=sys.sp_getapplock @Resource=N'BikeStoresDW.CargaInicial',@LockMode=N'Exclusive',@LockOwner=N'Session',@LockTimeout=0; SELECT @r AS R;"
                if($r.Rows[0].R -lt 0){throw 'La sesión SQL todavía está trabajando; resultado pendiente.'}
                try{
                    $pub=PublicacionIntento $c $j
                    if($pub){$j.Resultado='Correcta';$j.Codigo=0;$j.Transitorio=$false;$j.Mensaje='Publicación confirmada después del error de transporte.';$codigo=0}
                    elseif($resultadoSDK -eq [Microsoft.SqlServer.Dts.Runtime.DTSExecResult]::Success){throw 'No se confirmó la publicación; requiere recuperación.'}
                    $j.Fase='Resultado';GuardarIntento $ctx $j;RegistrarFinIntento $c $j
                    $j.Fase='Cerrado';GuardarIntento $ctx $j
                }finally{[void](ConsultaRegistro $c "EXEC sys.sp_releaseapplock @Resource=N'BikeStoresDW.CargaInicial',@LockOwner=N'Session';")}
                [Console]::Error.WriteLine($seguro)
            }
        }catch{$codigo=2;[Console]::Error.WriteLine($seguro);[Console]::Error.WriteLine(('Cierre pendiente. ID: '+$id+'. '+(DepurarMensaje $_.Exception.Message $ctx.Clave)))}
    }
}finally{if($paquete){$paquete.Dispose()};if($c){$c.Dispose()}}
exit $codigo
