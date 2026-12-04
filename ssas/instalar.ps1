# Ejecutar con Windows PowerShell 5.1 como administrador. No instala el motor relacional.
#Requires -RunAsAdministrator
param([string]$Medio='C:\SQL2022\Developer_ENU\setup.exe',
      [string]$Administrador="$env:COMPUTERNAME\$env:USERNAME")
$ErrorActionPreference='Stop'
$raiz=Split-Path $PSScriptRoot -Parent
$carpeta=Join-Path $raiz 'tmp\ssas';New-Item -ItemType Directory -Force -Path $carpeta|Out-Null
$resultado=Join-Path $carpeta 'instalacion.json'
try{
 if(!(Test-Path -LiteralPath $Medio)){throw 'No se encontró el medio SQL Server 2022 Developer. Indicar -Medio con la ruta de setup.exe.'}
 $firma=Get-AuthenticodeSignature -LiteralPath $Medio
 if($firma.Status -ne 'Valid' -or $firma.SignerCertificate.Subject -notmatch 'Microsoft Corporation'){throw 'El instalador no tiene una firma Microsoft válida.'}
 $servicio='MSOLAP$BIKESTORES'
 if(!(Get-Service -Name $servicio -ErrorAction SilentlyContinue)){
  $argsSetup=@('/Q','/ACTION=Install','/FEATURES=AS','/INSTANCENAME=BIKESTORES','/INSTANCEID=BIKESTORES','/ASSERVERMODE=MULTIDIMENSIONAL','/ASSVCACCOUNT="NT Service\MSOLAP$BIKESTORES"','/ASSVCSTARTUPTYPE=Automatic',('/ASSYSADMINACCOUNTS="'+$Administrador+'"'),'/IACCEPTSQLSERVERLICENSETERMS','/SUPPRESSPRIVACYSTATEMENTNOTICE','/UpdateEnabled=False')
  $p=Start-Process -FilePath $Medio -ArgumentList $argsSetup -WindowStyle Hidden -PassThru -Wait
  if($p.ExitCode -notin @(0,3010)){throw ('Setup terminó con código '+$p.ExitCode+'. Revisar Summary.txt de SQL Server 2022.')}
 }
 $config='C:\Program Files\Microsoft SQL Server\MSAS16.BIKESTORES\OLAP\Config\msmdsrv.ini'
 if(!(Test-Path -LiteralPath $config)){throw 'No se encontró la configuración de la instancia SSAS 2022 BIKESTORES.'}
 [xml]$xml=Get-Content -LiteralPath $config -Raw
 if([string]$xml.ConfigurationSettings.DeploymentMode -ne '0'){throw 'La instancia existente no es multidimensional; no se modificará.'}
 $puerto=Get-NetTCPConnection -LocalPort 2384 -State Listen -ErrorAction SilentlyContinue
 $s=Get-CimInstance Win32_Service -Filter "Name='MSOLAP`$BIKESTORES'"
 if($puerto -and @($puerto|Where-Object {$_.OwningProcess -ne $s.ProcessId}).Count){throw 'El puerto 2384 pertenece a otro proceso.'}
 if([string]$xml.ConfigurationSettings.Port -ne '2384'){
  Stop-Service -Name $servicio -ErrorAction SilentlyContinue
  Copy-Item -LiteralPath $config -Destination (Join-Path $carpeta 'msmdsrv-original.ini') -Force
  $xml.ConfigurationSettings.Port='2384';$xml.Save($config)
 }
 Start-Service -Name $servicio
 (Get-Service -Name $servicio).WaitForStatus('Running',[TimeSpan]::FromSeconds(45))
 [pscustomobject]@{Estado='Correcta';Instancia='BIKESTORES';Servidor='localhost:2384';Modo='Multidimensional';FechaUtc=[DateTime]::UtcNow.ToString('o')}|ConvertTo-Json|Set-Content -LiteralPath $resultado -Encoding UTF8
}catch{[pscustomobject]@{Estado='Fallida';Mensaje=$_.Exception.Message;FechaUtc=[DateTime]::UtcNow.ToString('o')}|ConvertTo-Json|Set-Content -LiteralPath $resultado -Encoding UTF8;throw}
