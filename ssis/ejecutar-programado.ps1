# Entrada del Programador: mantiene WSL vivo solo durante esta carga.
$ErrorActionPreference='Stop';[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)
if($PSVersionTable.PSEdition -ne 'Desktop' -or ![Environment]::Is64BitProcess){throw 'Usar Windows PowerShell 5.1 x64.'}
. (Join-Path $PSScriptRoot 'registro.ps1')
$ctx=ContextoRegistro (Split-Path $PSScriptRoot -Parent)
$carpeta=Join-Path $ctx.Raiz 'tmp\programador';New-Item -ItemType Directory -Force -Path $carpeta|Out-Null
$log=Join-Path $carpeta ([DateTime]::UtcNow.ToString('yyyyMMddTHHmmss')+'_'+[Guid]::NewGuid().ToString('N')+'.log')
function Anotar([string]$Texto){
    $limpio=DepurarMensaje $Texto $ctx.Clave
    [IO.File]::AppendAllText($log,([DateTime]::UtcNow.ToString('o')+' '+$limpio+[Environment]::NewLine),[Text.UTF8Encoding]::new($false))
}
function ProcesoOculto([string]$Exe,[string]$Argumentos,[bool]$Entrada=$false){
    $i=New-Object Diagnostics.ProcessStartInfo;$i.FileName=$Exe;$i.Arguments=$Argumentos;$i.WorkingDirectory=$ctx.Raiz
    $i.UseShellExecute=$false;$i.CreateNoWindow=$true;$i.RedirectStandardOutput=$true;$i.RedirectStandardError=$true;$i.RedirectStandardInput=$Entrada
    $i.StandardOutputEncoding=[Text.UTF8Encoding]::new($false);$i.StandardErrorEncoding=[Text.UTF8Encoding]::new($false)
    $p=New-Object Diagnostics.Process;$p.StartInfo=$i;[void]$p.Start();return $p
}
$wsl=$null;$p=$null;$salida=2;$resto=$null;$errorWsl=$null
try{
    Anotar 'Inicio programado. Preparando SQL Server en WSL.'
    $wsl=ProcesoOculto "$env:windir\System32\wsl.exe" '-u root --exec bash --noprofile --norc -s' $true
    $errorWsl=$wsl.StandardError.ReadToEndAsync()
    # wslpath respeta el montaje de la distribución predeterminada; protege espacios y comillas.
    $rutaBash="'"+$ctx.Raiz.Replace("'","'\''")+"'"
    $marca='PRY3_LISTO_'+[Guid]::NewGuid().ToString('N')
    $bash='cd -- "$(wslpath -a -u '+$rutaBash+')" || exit'+"`n"+'bash proyecto.sh iniciar || exit'+"`n"+"printf '%s\n' '$marca'"+"`n"+'read -r -t 1200 fin; exit 0'+"`n"
    $wsl.StandardInput.Write($bash);$wsl.StandardInput.Flush()
    $reloj=[Diagnostics.Stopwatch]::StartNew();$listo=$false
    while(!$listo){
        $linea=$wsl.StandardOutput.ReadLineAsync()
        while(!$linea.Wait(200)){if($reloj.Elapsed.TotalSeconds -gt 360){throw 'Preparar WSL/SQL excedió 360 segundos.'}}
        $texto=$linea.GetAwaiter().GetResult()
        if($null -eq $texto){throw 'La preparación de WSL/SQL terminó antes de quedar disponible.'}
        if($texto -eq $marca){$listo=$true}else{Anotar $texto}
    }
    $resto=$wsl.StandardOutput.ReadToEndAsync()
    Anotar 'SQL disponible. Iniciando el supervisor con Origen=Programador.'
    $argsSupervisor='-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "'+(Join-Path $PSScriptRoot 'orquestar.ps1')+'" -Origen Programador'
    $p=ProcesoOculto "$env:windir\System32\WindowsPowerShell\v1.0\powershell.exe" $argsSupervisor
    $o=$p.StandardOutput.ReadToEndAsync();$e=$p.StandardError.ReadToEndAsync();$reloj.Restart()
    while(!$p.WaitForExit(200)){if($reloj.Elapsed.TotalSeconds -gt 480){throw 'El supervisor excedió 480 segundos; revisar los intentos pendientes.'}}
    Anotar ($o.GetAwaiter().GetResult()+$e.GetAwaiter().GetResult());$salida=$p.ExitCode
}catch{Anotar ('ERROR: '+$_.Exception.Message);$salida=2}
finally{
    if($p){if(!$p.HasExited){$p.Kill();$p.WaitForExit()};$p.Dispose()}
    if($wsl){
        try{if(!$wsl.HasExited){$wsl.StandardInput.WriteLine('fin');$wsl.StandardInput.Close();if(!$wsl.WaitForExit(5000)){$wsl.Kill();$wsl.WaitForExit()}}}catch{Anotar ('Cierre WSL: '+$_.Exception.Message)}
        if($errorWsl){Anotar ($errorWsl.GetAwaiter().GetResult())}
        $wsl.Dispose()
    }
    Anotar ('Fin. Codigo='+$salida)
}
exit $salida
