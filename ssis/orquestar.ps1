# Supervisor local: recuperación de metadatos y hasta tres intentos de actualización.
param([switch]$Recuperar,[switch]$Inicial,[ValidateRange(1,3)][int]$MaxIntentos=3,
    [ValidateRange(1,30)][int]$EsperaSegundos=5,[ValidateRange(30,300)][int]$TiempoMaximoSegundos=120,[ValidateSet('Manual','Programador','Prueba')][string]$Origen='Manual')
$ErrorActionPreference='Stop';[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)
if($PSVersionTable.PSEdition -ne 'Desktop' -or ![Environment]::Is64BitProcess){throw 'Usar Windows PowerShell 5.1 x64.'}
. (Join-Path $PSScriptRoot 'registro.ps1')
$ctx=ContextoRegistro (Split-Path $PSScriptRoot -Parent)
$candado=$null;$salida=2
try{
    New-Item -ItemType Directory -Force -Path $ctx.Carpeta | Out-Null
    # El sistema libera el archivo incluso si muere el supervisor; no hay TTL arbitrario.
    $candado=[IO.File]::Open((Join-Path $ctx.Carpeta 'supervisor.lock'),[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
    $pendientes=RecuperarPendientes $ctx
    if($pendientes){throw "Hay $pendientes intentos pendientes/activos; no iniciar otra carga."}
    if($Recuperar){Write-Output 'Recuperación completada sin ejecutar SSIS.';$salida=0}
    else{
        $grupo=[Guid]::NewGuid();$limite=$(if($Inicial){1}else{$MaxIntentos})
        Write-Output ('Proceso: '+$grupo)
        for($n=1;$n -le $limite;$n++){
            Write-Output ('Intento '+$n+'/'+$limite)
            $info=New-Object Diagnostics.ProcessStartInfo
            $info.FileName="$env:windir\System32\WindowsPowerShell\v1.0\powershell.exe"
            $info.Arguments='-NoProfile -ExecutionPolicy Bypass -File "'+(Join-Path $PSScriptRoot 'ejecutar.ps1')+'" -Origen '+$Origen+' -ProcesoID '+$grupo+' -Intento '+$n+$(if(!$Inicial){' -Actualizar'}else{''})
            $info.UseShellExecute=$false;$info.CreateNoWindow=$true;$info.RedirectStandardOutput=$true;$info.RedirectStandardError=$true
            $info.StandardOutputEncoding=[Text.UTF8Encoding]::new($false);$info.StandardErrorEncoding=[Text.UTF8Encoding]::new($false)
            $p=New-Object Diagnostics.Process;$p.StartInfo=$info
            try{
                [void]$p.Start();$out=$p.StandardOutput.ReadToEndAsync();$err=$p.StandardError.ReadToEndAsync()
                $reloj=[Diagnostics.Stopwatch]::StartNew()
                while(!$p.WaitForExit(200)){if($reloj.Elapsed.TotalSeconds -gt $TiempoMaximoSegundos){$p.Kill();$p.WaitForExit();break}}
                Write-Output ($out.GetAwaiter().GetResult()+$err.GetAwaiter().GetResult())
            }finally{if(!$p.HasExited){$p.Kill()};$p.Dispose()}
            $archivos=@(Get-ChildItem -LiteralPath $ctx.Carpeta -Filter '*.json' -File | ForEach-Object {
                $v=Get-Content -LiteralPath $_.FullName -Raw | ConvertFrom-Json
                if($v.ProcesoID -eq $grupo.ToString() -and $v.Intento -eq $n){$v}
            })
            if($archivos.Count -ne 1){throw 'No se encontró un único archivo para el intento.'}
            $j=$archivos[0]
            if($j.Fase -ne 'Cerrado'){
                try{[void](RecuperarIntento $ctx $j)}catch{Write-Output (DepurarMensaje $_.Exception.Message $ctx.Clave)}
            }
            if($j.Fase -eq 'Cerrado' -and $j.Resultado -eq 'Correcta'){$salida=0;break}
            # Una carga posiblemente ejecutada debe aclararse antes de reintentar.
            $seguro=($j.Fase -eq 'Cerrado' -and $j.Resultado -eq 'Fallida') -or !$j.Ejecutado
            if(!$Inicial -and $j.Transitorio -and $seguro -and $n -lt $limite){
                Write-Output ('Error transitorio; esperar '+$EsperaSegundos+' segundos antes de un nuevo intento.')
                Start-Sleep -Seconds $EsperaSegundos
            }else{$salida=$(if($j.Fase -eq 'Cerrado'){1}else{2});break}
        }
    }
}catch{[Console]::Error.WriteLine((DepurarMensaje $_.Exception.Message $ctx.Clave));$salida=2}
finally{if($candado){$candado.Dispose()}}
exit $salida
