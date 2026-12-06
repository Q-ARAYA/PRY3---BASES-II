# Ejecutar con Windows PowerShell 5.1 x64 desde Windows, con SQL en WSL iniciado.
$ErrorActionPreference='Stop'
if($PSVersionTable.PSEdition -ne 'Desktop' -or ![Environment]::Is64BitProcess){throw 'Usar Windows PowerShell 5.1 x64.'}
$destino=Join-Path $PSScriptRoot 'tmp\entrega'
New-Item -ItemType Directory -Force -Path $destino|Out-Null
$pruebas=@(
 @{Nombre='programador';Archivo='ssis\probar-programacion.ps1';Argumentos=@()},
 @{Nombre='modelo-ssas';Archivo='ssas\probar-modelo.ps1';Argumentos=@('-ProbarLectura')},
 @{Nombre='cubo';Archivo='ssas\cubo.ps1';Argumentos=@('-Accion','Verificar')},
 @{Nombre='reportes';Archivo='powerbi\probar.ps1';Argumentos=@()}
)
$resultados=@();$fallos=0
foreach($prueba in $pruebas){
 $archivo=Join-Path $PSScriptRoot $prueba.Archivo
 $log=Join-Path $destino ($prueba.Nombre+'.log')
 $argumentos=$prueba.Argumentos
 $salida=& "$env:windir\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -File $archivo @argumentos 2>&1
 $codigo=$LASTEXITCODE
 $salida|Set-Content -LiteralPath $log -Encoding UTF8
 $ok=$codigo -eq 0
 if(!$ok){$fallos++}
 $resultados+=[pscustomobject]@{Componente=$prueba.Nombre;Correcto=$ok;Codigo=$codigo;Log=$log}
 Write-Output ($prueba.Nombre+': '+$(if($ok){'Correcto'}else{'Fallo; revisar '+$log}))
}
$visual=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'tmp\powerbi\verificacion.json') -Raw|ConvertFrom-Json
[pscustomobject]@{FechaUtc=[DateTime]::UtcNow.ToString('o');Correcto=($fallos -eq 0);ValidacionVisual=$(if($visual.ValidacionVisualPendiente){'Pendiente de revisión manual en Power BI'}else{'Comprobada para la definición actual'});Resultados=$resultados}|ConvertTo-Json -Depth 5|Set-Content -LiteralPath (Join-Path $destino 'resultado.json') -Encoding UTF8
if($fallos){throw ('Fallaron '+$fallos+' componentes. Ver tmp/entrega.')}
Write-Output 'Comprobaciones automáticas aprobadas. Consultar también el estado de revisión visual en resultado.json.'
