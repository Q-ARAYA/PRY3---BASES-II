# Funciones compartidas. Importar no ejecuta cargas ni consulta SQL.
function DepurarMensaje([string]$Texto,[string]$Clave='') {
    if($null -eq $Texto){return ''}
    $seguro=$Texto
    if($Clave){$seguro=$seguro.Replace($Clave,'[oculto]')}
    $seguro=[regex]::Replace($seguro,'(?im)^.*(?:Data Source|Initial Catalog|ConnectionString|Connection String)\s*=.*$','[cadena de conexión omitida]')
    return [regex]::Replace($seguro,'(?i)(Password|Pwd)\s*=\s*[^;\r\n]*','$1=[oculto]')
}
function ContextoRegistro([string]$Raiz) {
    $datos=@{}
    Get-Content -LiteralPath (Join-Path $Raiz '.env') | ForEach-Object {if($_ -match '^([A-Z_]+)=(.*)$'){$datos[$matches[1]]=$matches[2]}}
    if(!$datos.MSSQL_SA_PASSWORD){throw 'Falta la contraseña local en .env.'}
    return [pscustomobject]@{Raiz=$Raiz;Clave=$datos.MSSQL_SA_PASSWORD;Puerto=$(if($datos.SQL_PORT){$datos.SQL_PORT}else{'1436'});Carpeta=(Join-Path $Raiz 'tmp\ejecuciones')}
}
function FechaUtc($Valor){
    if($Valor -is [DateTime]){if($Valor.Kind -eq [DateTimeKind]::Unspecified){return [DateTime]::SpecifyKind($Valor,[DateTimeKind]::Utc)};return $Valor.ToUniversalTime()}
    return FechaUtc ([DateTime]::Parse([string]$Valor,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind))
}
function GuardarIntento($Contexto,$Intento) {
    [void][Guid]::Parse([string]$Intento.EjecucionID)
    New-Item -ItemType Directory -Force -Path $Contexto.Carpeta | Out-Null
    $archivo=Join-Path $Contexto.Carpeta ($Intento.EjecucionID+'.json')
    $temporal=$archivo+'.'+[Guid]::NewGuid().ToString('N')+'.tmp'
    try{
        [IO.File]::WriteAllText($temporal,($Intento|ConvertTo-Json -Depth 5),[Text.UTF8Encoding]::new($false))
        if([IO.File]::Exists($archivo)){[IO.File]::Replace($temporal,$archivo,($temporal+'.bak'));[IO.File]::Delete(($temporal+'.bak'))}else{[IO.File]::Move($temporal,$archivo)}
    }finally{if([IO.File]::Exists($temporal)){[IO.File]::Delete($temporal)}}
}
function AbrirRegistro($Contexto){
    $b=New-Object System.Data.SqlClient.SqlConnectionStringBuilder
    $b['Data Source']='tcp:127.0.0.1,'+$Contexto.Puerto;$b['Initial Catalog']='BikeStoresDW';$b['User ID']='sa';$b['Password']=$Contexto.Clave
    $b['Encrypt']=$true;$b['TrustServerCertificate']=$true;$b['Connect Timeout']=5
    $c=New-Object System.Data.SqlClient.SqlConnection($b.ConnectionString)
    try{$c.Open();return $c}catch{$c.Dispose();throw}
}
function ConsultaRegistro($Conexion,[string]$Texto,[hashtable]$Parametros=@{}){
    $cmd=$Conexion.CreateCommand();$cmd.CommandText=$Texto;$cmd.CommandTimeout=15
    foreach($nombre in $Parametros.Keys){
        $valor=$Parametros[$nombre]
        if($null -eq $valor){$valor=[DBNull]::Value}
        if($valor -is [DateTime]){
            $p=$cmd.Parameters.Add($nombre,[Data.SqlDbType]::DateTime2);$p.Scale=7;$p.Value=$valor
        }else{[void]$cmd.Parameters.AddWithValue($nombre,$valor)}
    }
    $ad=New-Object Data.SqlClient.SqlDataAdapter($cmd);$tabla=New-Object Data.DataTable
    try{[void]$ad.Fill($tabla);return ,$tabla}finally{$ad.Dispose();$cmd.Dispose()}
}
function RegistrarInicioIntento($Conexion,$j){
    [void](ConsultaRegistro $Conexion 'EXEC etl.usp_RegistrarInicio @TipoCarga=@t,@Origen=@o,@EjecucionID=@id,@ProcesoID=@g,@Intento=@n,@InicioUtc=@fecha;' @{
        '@t'=$j.TipoCarga;'@o'=$j.Origen;'@id'=[Guid]$j.EjecucionID;'@g'=[Guid]$j.ProcesoID;'@n'=[int]$j.Intento;'@fecha'=(FechaUtc $j.CreadoUtc)})
}
function RegistrarFinIntento($Conexion,$j){
    [void](ConsultaRegistro $Conexion 'EXEC etl.usp_RegistrarFin @EjecucionID=@id,@Estado=@e,@CodigoSalida=@c,@Mensaje=@m,@FinUtc=@f;' @{
        '@id'=[Guid]$j.EjecucionID;'@e'=$j.Resultado;'@c'=$j.Codigo;'@m'=$(if($j.Mensaje){$j.Mensaje}else{$null});'@f'=(FechaUtc $j.ResultadoUtc)})
}
function PublicacionIntento($Conexion,$j){
    $t=ConsultaRegistro $Conexion 'SELECT TipoCarga,PublicadoUtc FROM etl.Publicaciones WHERE EjecucionID=@id;' @{'@id'=[Guid]$j.EjecucionID}
    if($t.Rows.Count){return $t.Rows[0]};return $null
}
function ErrorTransitorio($ErrorOriginal,[string]$Texto){
    if($Texto -match '(?i)login failed|error de inicio de sesi.n|contrase.a.*incorrect'){return $false}
    $e=$ErrorOriginal
    while($e){
        if($e -is [Data.SqlClient.SqlException]){
            foreach($x in $e.Errors){if($x.Number -in @(-2,20,64,233,1205,10053,10054,10060,10061)){return $true}}
        }
        if($e -is [ComponentModel.Win32Exception] -and $e.NativeErrorCode -in @(64,121,10053,10054,10060,10061)){return $true}
        $e=$e.InnerException
    }
    return $Texto -match '(?i)deadlock|interbloqueo|timeout expired|login timeout|tiempo de espera.*(agot|expir)|communication link failure|transport-level error|connection.*(reset|refused)|network-related'
}
function ProcesoIntentoActivo($j){
    if($j.Equipo -ne $env:COMPUTERNAME){return $null}
    try{$p=[Diagnostics.Process]::GetProcessById([int]$j.PID)}catch [ArgumentException]{return $false}
    try{return $p.StartTime.ToUniversalTime().Ticks -eq (FechaUtc $j.InicioProcesoUtc).Ticks}
    catch{return $null}finally{$p.Dispose()}
}
function RecuperarIntento($Contexto,$j){
    if($j.Fase -eq 'Cerrado'){return 'Cerrado'}
    [void][Guid]::Parse([string]$j.EjecucionID);[void][Guid]::Parse([string]$j.ProcesoID)
    if($j.TipoCarga -notin @('Inicial','Actualizacion') -or $j.Origen -notin @('Manual','Programador','Prueba') -or $j.Intento -lt 1 -or $j.Intento -gt 3){throw 'Archivo de intento inválido.'}
    $activo=ProcesoIntentoActivo $j
    if($null -eq $activo){return 'SinPropiedad'}
    if($activo){return 'Activo'}
    $c=$null;$bloqueo=$false
    try{
        $c=AbrirRegistro $Contexto
        $t=ConsultaRegistro $c 'SELECT Estado,CodigoSalida,Mensaje,FinUtc FROM etl.Ejecuciones WHERE EjecucionID=@id;' @{'@id'=[Guid]$j.EjecucionID}
        if($t.Rows.Count -and $t.Rows[0].Estado -ne 'EnCurso'){
            $j.Resultado=[string]$t.Rows[0].Estado;$j.Codigo=$(if($t.Rows[0].IsNull('CodigoSalida')){$null}else{[int]$t.Rows[0].CodigoSalida})
            $j.Mensaje=$(if($t.Rows[0].IsNull('Mensaje')){''}else{[string]$t.Rows[0].Mensaje})
            $j.ResultadoUtc=(FechaUtc $t.Rows[0].FinUtc).ToString('o')
        }else{
            # Un proceso muerto puede haber dejado una sesión SQL terminando de trabajar.
            $r=ConsultaRegistro $c "DECLARE @r int; EXEC @r=sys.sp_getapplock @Resource=N'BikeStoresDW.CargaInicial',@LockMode=N'Exclusive',@LockOwner=N'Session',@LockTimeout=0; SELECT @r AS Resultado;"
            if($r.Rows[0].Resultado -lt 0){return 'SQLActivo'}
            $bloqueo=$true
            $pub=PublicacionIntento $c $j
            if($pub){
                if($pub.TipoCarga -ne $j.TipoCarga){throw 'La confirmación no corresponde al tipo de carga.'}
                $j.Resultado='Correcta';$j.Codigo=0;$j.Mensaje='Cierre recuperado desde la confirmación transaccional del DW.'
                $j.ResultadoUtc=(FechaUtc $pub.PublicadoUtc).ToString('o')
            }elseif($j.Resultado -eq 'Fallida'){
                if(!$j.ResultadoUtc){$j.ResultadoUtc=[DateTime]::UtcNow.ToString('o')}
            }else{
                $j.Resultado='Interrumpida';$j.Codigo=$null;$j.Mensaje='El proceso terminó sin confirmación de publicación. No se ejecutó SSIS durante la recuperación.'
                $j.ResultadoUtc=[DateTime]::UtcNow.ToString('o');$j.Transitorio=$false
            }
            RegistrarInicioIntento $c $j
            RegistrarFinIntento $c $j
        }
        $j.Fase='Cerrado';GuardarIntento $Contexto $j
        return 'Recuperado'
    }finally{
        if($c){if($bloqueo){[void](ConsultaRegistro $c "EXEC sys.sp_releaseapplock @Resource=N'BikeStoresDW.CargaInicial',@LockOwner=N'Session';")};$c.Dispose()}
    }
}
function RecuperarPendientes($Contexto){
    $pendientes=0
    if(!(Test-Path -LiteralPath $Contexto.Carpeta)){return 0}
    foreach($archivo in Get-ChildItem -LiteralPath $Contexto.Carpeta -Filter '*.json' -File){
        try{
            $j=Get-Content -LiteralPath $archivo.FullName -Raw | ConvertFrom-Json
            $r=RecuperarIntento $Contexto $j
            if($r -notin @('Cerrado','Recuperado')){$pendientes++;Write-Output ('Pendiente '+$archivo.Name+': '+$r) | Out-Host}
        }catch{$pendientes++;Write-Output ('Pendiente '+$archivo.Name+': '+(DepurarMensaje $_.Exception.Message $Contexto.Clave)) | Out-Host}
    }
    return $pendientes
}
