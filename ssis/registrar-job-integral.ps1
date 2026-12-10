param([datetime]$Hora = [datetime]::Today.AddHours(2))
$ErrorActionPreference = 'Stop'
$name = 'PRY3-BikeStores-SSIS'
$runner = Join-Path $PSScriptRoot 'ejecutar-job-integral.ps1'
$exe = Join-Path $env:windir 'System32\WindowsPowerShell\v1.0\powershell.exe'
$action = New-ScheduledTaskAction -Execute $exe -Argument ('-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File "' + $runner + '"')
$trigger = New-ScheduledTaskTrigger -Daily -At $Hora
$user = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
$principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
$settings = New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 25)
Register-ScheduledTask -TaskName $name -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Description 'Ejecuta Orquestador.dtsx desde el proyecto SSIS compilado. Requiere sesion Windows abierta.'
