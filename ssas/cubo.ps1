# Cubo SSAS multidimensional. Windows PowerShell 5.1 x64 + AMO/ADOMD.NET.
param([ValidateSet('Generar','PrepararOrigen','Publicar','Procesar','Verificar')][string]$Accion='Generar',
      [string]$Servidor='localhost:2384')
$ErrorActionPreference='Stop';[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)
if($PSVersionTable.PSEdition -ne 'Desktop' -or ![Environment]::Is64BitProcess){throw 'Usar Windows PowerShell 5.1 x64.'}
$raiz=Split-Path $PSScriptRoot -Parent
. (Join-Path $raiz 'ssis\registro.ps1')
$ctx=ContextoRegistro $raiz;$sql=$null;$as=$null;$gate=$false;$tx=$false;$claveLectura=''
$local=Join-Path $raiz '.env.ssas';$modelo=Join-Path $PSScriptRoot 'BikeStoresOLAP.xmla'
function DatosLocales{
 $d=@{};if(Test-Path -LiteralPath $local){Get-Content -LiteralPath $local|ForEach-Object{if($_ -match '^([A-Z_]+)=(.*)$'){$d[$matches[1]]=$matches[2]}}};return $d
}
function PrepararLectura{
 $d=DatosLocales
 if(!$d.SSAS_SQL_PASSWORD){
  $t=ConsultaRegistro $sql "SELECT SUSER_ID(N'bikestores_ssas') AS ID;"
  if(!$t.Rows[0].IsNull('ID')){throw 'El login bikestores_ssas ya existe pero falta .env.ssas; no se cambiará su contraseña.'}
  $bytes=New-Object byte[] 32;$rng=[Security.Cryptography.RandomNumberGenerator]::Create();try{$rng.GetBytes($bytes)}finally{$rng.Dispose()}
  $d.SSAS_SQL_PASSWORD=[Convert]::ToBase64String($bytes)+'Aa1!'
  [IO.File]::WriteAllText($local,('SSAS_SQL_PASSWORD='+$d.SSAS_SQL_PASSWORD+"`nSSAS_HABILITADO=0`n"),[Text.UTF8Encoding]::new($false))
 }
 $script:claveLectura=$d.SSAS_SQL_PASSWORD
 [void](ConsultaRegistro $sql @'
IF SUSER_ID(N'bikestores_ssas') IS NULL
BEGIN
 DECLARE @crear nvarchar(max)=N'CREATE LOGIN [bikestores_ssas] WITH PASSWORD=N'''+REPLACE(@pwd,N'''',N'''''')+N''',DEFAULT_DATABASE=[BikeStoresDW_IntegralSSIS],CHECK_POLICY=ON;';
 EXEC(@crear);
END;
IF USER_ID(N'bikestores_ssas') IS NULL CREATE USER [bikestores_ssas] FOR LOGIN [bikestores_ssas];
IF NOT EXISTS(SELECT 1 FROM sys.database_principals WHERE name=N'bikestores_ssas' AND sid=SUSER_SID(N'bikestores_ssas'))
 THROW 52200,N'El usuario y el login de lectura no corresponden.',1;
GRANT SELECT ON SCHEMA::dw TO [bikestores_ssas];
'@ @{'@pwd'=$script:claveLectura})
 # Confirmar la contraseña local antes de almacenarla en SSAS.
 $b=New-Object Data.SqlClient.SqlConnectionStringBuilder($sql.ConnectionString);$b['User ID']='bikestores_ssas';$b['Password']=$script:claveLectura
 $lector=New-Object Data.SqlClient.SqlConnection($b.ConnectionString)
 try{$lector.Open();[void](ConsultaRegistro $lector 'SELECT TOP(1) VentaKey FROM dw.FactVenta;')}finally{$lector.Dispose()}
}
function CargarBibliotecas{
 $gac="$env:windir\Microsoft.NET\assembly\GAC_MSIL"
 foreach($n in @('Microsoft.AnalysisServices.Core','Microsoft.AnalysisServices','Microsoft.AnalysisServices.AdomdClient')){
  $ruta=Join-Path $gac ($n+'\v4.0_15.0.0.0__89845dcd8080cc91\'+$n+'.dll')
  if(!(Test-Path -LiteralPath $ruta)){throw ('Falta la biblioteca Microsoft '+$n)}
  [void][Reflection.Assembly]::LoadFrom($ruta)
 }
 if(!('CuboBikeStores' -as [type])){
  Add-Type -Path (Join-Path $PSScriptRoot 'modelo.cs') -ReferencedAssemblies @('System.dll','System.Core.dll','System.Data.dll','System.Xml.dll',
   (Join-Path $gac 'Microsoft.AnalysisServices.Core\v4.0_15.0.0.0__89845dcd8080cc91\Microsoft.AnalysisServices.Core.dll'),
   (Join-Path $gac 'Microsoft.AnalysisServices\v4.0_15.0.0.0__89845dcd8080cc91\Microsoft.AnalysisServices.dll'))
 }
}
function CrearXmla{
 $db=[CuboBikeStores]::Crear($sql,('127.0.0.1,'+$ctx.Puerto))
 $errores=New-Object Microsoft.AnalysisServices.ValidationErrorCollection
 $valido=$db.Validate($errores,$true,[Microsoft.AnalysisServices.ServerEdition]::Developer)
 if(!$valido){throw ('Modelo AMO inválido: '+(($errores|ForEach-Object {$_.FullErrorText}) -join ' | '))}
 $sw=New-Object IO.StringWriter;$ajustes=New-Object Xml.XmlWriterSettings;$ajustes.Indent=$true;$ajustes.OmitXmlDeclaration=$true
 $w=[Xml.XmlWriter]::Create($sw,$ajustes)
 try{(New-Object Microsoft.AnalysisServices.Scripter).ScriptCreate([Microsoft.AnalysisServices.MajorObject[]]@($db),$w,$false);$w.Flush();$texto=$sw.ToString()}finally{$w.Dispose();$sw.Dispose()}
 [IO.File]::WriteAllText($modelo,$texto,[Text.UTF8Encoding]::new($false))
 Write-Output 'Modelo generado y validado por AMO: seis dimensiones base, ocho roles de cubo y seis medidas.'|Out-Host
 return $db
}
function ConectarAS{
 $s=New-Object Microsoft.AnalysisServices.Server
 try{$s.Connect('Data Source='+$Servidor+';Integrated Security=SSPI;Connect Timeout=8');return $s}catch{$s.Dispose();throw ('No se pudo conectar a SSAS '+$Servidor+'. Completar ssas\instalar.ps1 como administrador. '+$_.Exception.Message)}
}
function ComprobarPropiedad($db){
 if(!$db){throw 'No existe BikeStoresOLAP en la instancia SSAS.'}
 $db.Refresh()
 if(!$db.Annotations.Contains('Proyecto')){throw 'La base SSAS no tiene la marca del proyecto; no se modificará.'}
 $marca=$db.Annotations['Proyecto'].Value
 if($marca -is [Xml.XmlNode]){$marca=$marca.InnerText}
 if([string]$marca -ne [CuboBikeStores]::Identidad){throw 'La base SSAS no pertenece a este proyecto; no se modificará.'}
}
function MDX([string]$consulta){
 $cn=New-Object Microsoft.AnalysisServices.AdomdClient.AdomdConnection('Data Source='+$Servidor+';Initial Catalog=BikeStoresOLAP;Integrated Security=SSPI;Connect Timeout=8')
 try{$cn.Open();$cmd=$cn.CreateCommand();$cmd.CommandText=$consulta;$cmd.CommandTimeout=120;return $cmd.ExecuteCellSet()}finally{$cn.Dispose()}
}
function Verificar{
 $db=$as.Databases.FindByName('BikeStoresOLAP');ComprobarPropiedad $db
 foreach($d in $db.Dimensions){if($d.State -ne 'Processed'){throw ('Dimensión sin procesar: '+$d.Name)}}
 $n=0
 $s=ConsultaRegistro $sql 'SELECT SUM(CONVERT(bigint,Cantidad)) AS Unidades,SUM(ImporteBruto) AS Bruto,SUM(ImporteDescuento) AS Descuento,SUM(ImporteNeto) AS Neto,COUNT_BIG(*) AS Lineas,COUNT(DISTINCT OrdenKey) AS Ordenes FROM dw.FactVenta;'
 $r=MDX 'SELECT {[Measures].[Unidades Vendidas],[Measures].[Ventas Brutas],[Measures].[Descuentos],[Measures].[Ventas Netas],[Measures].[Lineas Venta],[Measures].[Ordenes]} ON 0 FROM [Ventas]'
 $columnas=@('Unidades','Bruto','Descuento','Neto','Lineas','Ordenes')
 for($i=0;$i -lt $columnas.Count;$i++){
  if([decimal]$r.Cells[$i].Value -ne [decimal]$s.Rows[0][$columnas[$i]]){throw ('No coincide el total '+$columnas[$i])};$n++;Write-Output ('OK: '+$columnas[$i]+' coincide con SQL.')
 }
 foreach($caso in @(
  @('Fecha Orden','FechaOrdenKey'),@('Fecha Requerida','FechaRequeridaKey'),@('Fecha Envio','FechaEnvioKey'))){
  $q='SELECT {[Measures].[Ventas Netas]} ON 0, NON EMPTY EXCEPT(['+$caso[0]+'].[Fecha].[Fecha].Members,{['+$caso[0]+'].[Fecha].UnknownMember}) ON 1 FROM [Ventas]'
  $celdas=MDX $q;$total=[decimal]0;foreach($celda in $celdas.Cells){if($null -ne $celda.Value){$total+=[decimal]$celda.Value}}
  $esperado=ConsultaRegistro $sql ('SELECT SUM(ImporteNeto) AS N FROM dw.FactVenta WHERE '+$caso[1]+' IS NOT NULL;')
  if($total -ne [decimal]$esperado.Rows[0].N){throw ('No coincide el rol '+$caso[0])};$n++;Write-Output ('OK: '+$caso[0]+' conserva sus ventas con fecha.')
 }
 $sinFecha=MDX 'SELECT {[Measures].[Ventas Netas]} ON 0 FROM [Ventas] WHERE ([Fecha Envio].[Fecha].UnknownMember)'
 $esperado=ConsultaRegistro $sql 'SELECT COALESCE(SUM(ImporteNeto),0) AS N FROM dw.FactVenta WHERE FechaEnvioKey IS NULL;'
 $valor=$(if($null -eq $sinFecha.Cells[0].Value){[decimal]0}else{[decimal]$sinFecha.Cells[0].Value})
 if($valor -ne [decimal]$esperado.Rows[0].N){throw 'Las ventas sin envío no coinciden.'};$n++;Write-Output 'OK: envíos sin fecha conservados en Sin fecha.'
 $t=MDX 'SELECT {[Measures].[Ventas Netas],[Measures].[Ordenes]} ON 0, NON EMPTY [Tienda].[Tienda].[Tienda].Members ON 1 FROM [Ventas]'
 $esperado=ConsultaRegistro $sql 'SELECT t.NombreTienda,SUM(f.ImporteNeto) AS Neto,COUNT(DISTINCT f.OrdenKey) AS Ordenes FROM dw.FactVenta f JOIN dw.DimTienda t ON t.TiendaKey=f.TiendaKey GROUP BY t.NombreTienda;'
 if($t.Axes[1].Positions.Count -ne $esperado.Rows.Count){throw 'No coincide el número de tiendas.'}
 for($j=0;$j -lt $t.Axes[1].Positions.Count;$j++){
  $nombre=$t.Axes[1].Positions[$j].Members[0].Caption;$fila=@($esperado.Rows|Where-Object {$_.NombreTienda -eq $nombre})
  if($fila.Count -ne 1 -or [decimal]$t.Cells.get_Item([int[]]@(0,$j)).Value -ne [decimal]$fila[0].Neto -or [int]$t.Cells.get_Item([int[]]@(1,$j)).Value -ne [int]$fila[0].Ordenes){throw ('No coincide tienda '+$nombre)}
 };$n++;Write-Output 'OK: ventas y órdenes por tienda coinciden con SQL.'
 # Contrastes que detectan dimensiones desconectadas aunque el total general coincida.
 $casos=@(
  @('[Producto].[Categoria].[Categoria]','SELECT p.Categoria AS Clave,SUM(f.ImporteNeto) AS Neto,SUM(CONVERT(bigint,f.Cantidad)) AS Unidades,COUNT(DISTINCT f.OrdenKey) AS Ordenes FROM dw.FactVenta f JOIN dw.DimProducto p ON p.ProductoKey=f.ProductoKey GROUP BY p.Categoria','Texto','categoría'),
  @('[Producto].[Marca].[Marca]','SELECT p.Marca AS Clave,SUM(f.ImporteNeto) AS Neto,SUM(CONVERT(bigint,f.Cantidad)) AS Unidades,COUNT(DISTINCT f.OrdenKey) AS Ordenes FROM dw.FactVenta f JOIN dw.DimProducto p ON p.ProductoKey=f.ProductoKey GROUP BY p.Marca','Texto','marca'),
  @('[Producto].[Producto ID].[Producto ID]','SELECT p.ProductoID AS Clave,SUM(f.ImporteNeto) AS Neto,SUM(CONVERT(bigint,f.Cantidad)) AS Unidades,COUNT(DISTINCT f.OrdenKey) AS Ordenes FROM dw.FactVenta f JOIN dw.DimProducto p ON p.ProductoKey=f.ProductoKey GROUP BY p.ProductoID','Clave','producto natural'),
  @('[Cliente].[Cliente].[Cliente]','SELECT f.ClienteKey AS Clave,SUM(f.ImporteNeto) AS Neto,SUM(CONVERT(bigint,f.Cantidad)) AS Unidades,COUNT(DISTINCT f.OrdenKey) AS Ordenes FROM dw.FactVenta f GROUP BY f.ClienteKey','Clave','versión de cliente'),
  @('[Empleado].[Empleado].[Empleado]','SELECT f.EmpleadoKey AS Clave,SUM(f.ImporteNeto) AS Neto,SUM(CONVERT(bigint,f.Cantidad)) AS Unidades,COUNT(DISTINCT f.OrdenKey) AS Ordenes FROM dw.FactVenta f GROUP BY f.EmpleadoKey','Clave','empleado'),
  @('[Orden].[Estado].[Estado]','SELECT o.EstadoCodigo AS Clave,SUM(f.ImporteNeto) AS Neto,SUM(CONVERT(bigint,f.Cantidad)) AS Unidades,COUNT(DISTINCT f.OrdenKey) AS Ordenes FROM dw.FactVenta f JOIN dw.DimOrden o ON o.OrdenKey=f.OrdenKey GROUP BY o.EstadoCodigo','Clave','estado de orden')
 )
 foreach($caso in $casos){
  $datos=MDX ('SELECT {[Measures].[Ventas Netas],[Measures].[Unidades Vendidas],[Measures].[Ordenes]} ON 0, NON EMPTY '+$caso[0]+'.Members ON 1 FROM [Ventas]')
  $esperado=ConsultaRegistro $sql $caso[1]
  if($datos.Axes[1].Positions.Count -ne $esperado.Rows.Count){throw ('No coincide la cantidad de miembros por '+$caso[3])}
  for($j=0;$j -lt $datos.Axes[1].Positions.Count;$j++){
   $miembro=$datos.Axes[1].Positions[$j].Members[0]
   if($caso[2] -eq 'Texto'){$clave=$miembro.Caption}else{
    $coincide=[regex]::Match($miembro.UniqueName,'&\[(\d+)\]$')
    if(!$coincide.Success){throw ('No se pudo identificar la clave de '+$miembro.UniqueName)}
    $clave=$coincide.Groups[1].Value
   }
   $fila=@($esperado.Rows|Where-Object {[string]$_.Clave -eq $clave})
   if($fila.Count -ne 1 -or [decimal]$datos.Cells.get_Item([int[]]@(0,$j)).Value -ne [decimal]$fila[0].Neto -or [long]$datos.Cells.get_Item([int[]]@(1,$j)).Value -ne [long]$fila[0].Unidades -or [long]$datos.Cells.get_Item([int[]]@(2,$j)).Value -ne [long]$fila[0].Ordenes){throw ('No coincide el desglose por '+$caso[3]+': '+$clave)}
  }
  $n++;Write-Output ('OK: ventas, unidades y órdenes por '+$caso[3]+' coinciden con SQL.')
 }

 $carpeta=Join-Path $raiz 'tmp\ssas';New-Item -ItemType Directory -Force -Path $carpeta|Out-Null
 [pscustomobject]@{Estado='Correcta';Pruebas=$n;Servidor=$Servidor;Base='BikeStoresOLAP';Cubo='Ventas';FechaUtc=[DateTime]::UtcNow.ToString('o');Totales=@{Unidades=[long]$s.Rows[0].Unidades;Bruto=[decimal]$s.Rows[0].Bruto;Descuento=[decimal]$s.Rows[0].Descuento;Neto=[decimal]$s.Rows[0].Neto;Lineas=[long]$s.Rows[0].Lineas;Ordenes=[int]$s.Rows[0].Ordenes}}|ConvertTo-Json -Depth 4|Set-Content -LiteralPath (Join-Path $carpeta 'verificacion.json') -Encoding UTF8
 Write-Output ('Comprobaciones MDX/SQL aprobadas: '+$n)
}
try{
 CargarBibliotecas;$sql=AbrirRegistro $ctx;$sql.ChangeDatabase('BikeStoresDW_IntegralSSIS')
 $r=ConsultaRegistro $sql "DECLARE @r int; EXEC @r=sys.sp_getapplock @Resource=N'BikeStoresDW.CargaInicial',@LockMode=N'Exclusive',@LockOwner=N'Session',@LockTimeout=0; SELECT @r AS R;"
 if($r.Rows[0].R -lt 0){throw 'Hay otra carga/proceso del DW en curso; esperar antes de procesar el cubo.'};$gate=$true
 if($Accion -eq 'Generar'){[void](CrearXmla)}elseif($Accion -eq 'PrepararOrigen'){PrepararLectura;Write-Output 'Origen preparado: login de lectura y .env.ssas con procesamiento desactivado.'}else{
  $as=ConectarAS
  if($Accion -eq 'Publicar'){
   $existente=$as.Databases.FindByName('BikeStoresOLAP');if($existente){ComprobarPropiedad $existente}
   PrepararLectura;[void](CrearXmla)
   [xml]$xml=Get-Content -LiteralPath $modelo -Raw
   $xml.DocumentElement.SetAttribute('AllowOverwrite','true')
   $nodo=$xml.SelectSingleNode("//*[local-name()='DataSource']/*[local-name()='ConnectionString']")
   $cs=New-Object Data.OleDb.OleDbConnectionStringBuilder($nodo.InnerText);$cs['Password']=$claveLectura;$nodo.InnerText=$cs.ConnectionString
   # Un solo Batch transaccional evita descubrir metadatos todavía no confirmados.
   [xml]$batch='<Batch xmlns="http://schemas.microsoft.com/analysisservices/2003/engine" Transaction="true"><Process><Object><DatabaseID>BikeStoresOLAP</DatabaseID></Object><Type>ProcessFull</Type></Process></Batch>'
   $crear=$batch.ImportNode($xml.DocumentElement,$true)
   [void]$batch.DocumentElement.PrependChild($crear)
   $mensajes=$as.Execute($batch.OuterXml)
   foreach($res in $mensajes){foreach($m in $res.Messages){if($m -is [Microsoft.AnalysisServices.XmlaError]){throw $m.Description}}}
   # Nueva conexión: la base creada/procesada ya está confirmada.
   $as.Disconnect();$as.Dispose();$as=ConectarAS
   Verificar
   # Solo habilitar el procesamiento periódico después de publicación y verificación reales.
   [IO.File]::WriteAllText($local,('SSAS_SQL_PASSWORD='+$claveLectura+"`nSSAS_HABILITADO=1`nSSAS_SERVIDOR="+$Servidor+"`n"),[Text.UTF8Encoding]::new($false))
   Write-Output 'Cubo publicado, procesado y verificado.'
  }elseif($Accion -eq 'Procesar'){
   $db=$as.Databases.FindByName('BikeStoresOLAP');ComprobarPropiedad $db
   $db.Process([Microsoft.AnalysisServices.ProcessType]::ProcessFull);Verificar
  }else{Verificar}
 }
}catch{
 if($as -and $tx){try{$as.RollbackTransaction()}catch{}}
 $m=DepurarMensaje $_.Exception.Message $ctx.Clave
 if(!$claveLectura){$d=DatosLocales;$claveLectura=$d.SSAS_SQL_PASSWORD};if($claveLectura){$m=$m.Replace($claveLectura,'[oculto]')}
 [Console]::Error.WriteLine($m);exit 1
}finally{
 if($sql){if($gate){try{[void](ConsultaRegistro $sql "EXEC sys.sp_releaseapplock @Resource=N'BikeStoresDW.CargaInicial',@LockOwner=N'Session';")}catch{}};$sql.Dispose()}
 if($as){$as.Dispose()}
}
