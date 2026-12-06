# Arranque para una sesión de demostración: mantiene WSL disponible hasta pulsar Enter.
param([switch]$SoloPreparar)
$ErrorActionPreference='Stop'
$exe=Join-Path $env:ProgramFiles 'Microsoft Power BI Desktop\bin\PBIDesktop.exe'
if(!(Test-Path -LiteralPath $exe)){throw 'Instalar Power BI Desktop antes de abrir los reportes.'}
$i=New-Object Diagnostics.ProcessStartInfo
$i.FileName="$env:windir\System32\wsl.exe";$i.Arguments='-u root --exec bash --noprofile --norc -s'
$i.UseShellExecute=$false;$i.CreateNoWindow=$true
$i.RedirectStandardInput=$true;$i.RedirectStandardOutput=$true;$i.RedirectStandardError=$true
$p=New-Object Diagnostics.Process;$p.StartInfo=$i
try{
 [void]$p.Start();$errores=$p.StandardError.ReadToEndAsync()
 $ruta="'"+$PSScriptRoot.Replace("'","'\''")+"'"
 $marca='REPORTES_LISTOS_'+[Guid]::NewGuid().ToString('N')
 $bash='cd -- "$(wslpath -a -u '+$ruta+')" || exit'+"`n"+'bash proyecto.sh iniciar || exit'+"`n"+'bash proyecto.sh preparar-reportes || exit'+"`n"+"printf '%s\n' '$marca'"+"`n"+'read -r fin; exit 0'+"`n"
 $p.StandardInput.Write($bash);$p.StandardInput.Flush()
 $reloj=[Diagnostics.Stopwatch]::StartNew()
 while($true){
  $leer=$p.StandardOutput.ReadLineAsync()
  while(!$leer.Wait(200)){if($reloj.Elapsed.TotalSeconds -gt 360){throw 'SQL no quedó disponible en 360 segundos.'}}
  $linea=$leer.GetAwaiter().GetResult()
  if($null -eq $linea){throw 'WSL terminó antes de dejar SQL disponible.'}
  if($linea -eq $marca){break}
  Write-Output $linea
 }
 $resto=$p.StandardOutput.ReadToEndAsync()
 if($SoloPreparar){Write-Output 'SQL y vistas preparados correctamente.';return}
 Start-Process -FilePath $exe -ArgumentList ('"'+(Join-Path $PSScriptRoot 'powerbi\BikeStores.pbip')+'"')
 Write-Output 'SQL disponible. Mantener esta ventana abierta durante la demostración.'
 [void](Read-Host 'Cuando termines de usar los reportes, pulsa Enter para liberar esta sesión WSL')
}finally{
 if($p -and !$p.HasExited){$p.StandardInput.Close();if(!$p.WaitForExit(10000)){Write-Warning 'WSL sigue activo; no se detuvieron sus servicios.'}}
 if($p){$p.Dispose()}
}
