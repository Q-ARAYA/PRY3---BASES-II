# Validación de la definición local. No instala, publica ni procesa SSAS.
param([switch]$ProbarLectura)
$ErrorActionPreference='Stop';[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)
if($PSVersionTable.PSEdition -ne 'Desktop'){throw 'Usar Windows PowerShell 5.1.'}
[xml]$x=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'BikeStoresOLAP.xmla') -Raw
$ns=New-Object Xml.XmlNamespaceManager($x.NameTable);$ns.AddNamespace('a','http://schemas.microsoft.com/analysisservices/2003/engine')
$db=$x.SelectSingleNode('/a:Create/a:ObjectDefinition/a:Database',$ns)
$n=0
function OK([bool]$v,[string]$m){if(!$v){throw $m};$script:n++;Write-Output ('OK: '+$m)}
OK ($db.ID -eq 'BikeStoresOLAP' -and $db.Annotations.Annotation.Value -eq 'PRY3.BikeStoresOLAP.v1') 'La base y su marca de propiedad corresponden al proyecto.'
$dims=@($db.SelectNodes('a:Dimensions/a:Dimension',$ns));$cube=$db.SelectSingleNode('a:Cubes/a:Cube',$ns)
OK ($dims.Count -eq 6 -and $cube.ID -eq 'Ventas') 'Hay seis dimensiones base y un cubo de ventas.'
$roles=@($cube.SelectNodes('a:Dimensions/a:Dimension',$ns))
OK ($roles.Count -eq 8 -and @($roles|Where-Object {$_.DimensionID -eq 'Fecha'}).Count -eq 3) 'El cubo usa ocho dimensiones, con tres roles de fecha.'
$fechas=@($roles|Where-Object {$_.DimensionID -eq 'Fecha'}|ForEach-Object ID)
OK (@($fechas|Where-Object {$_ -in @('Fecha Orden','Fecha Requerida','Fecha Envio')}).Count -eq 3) 'Los roles son orden, requerida y envío.'
$grupos=@($cube.SelectNodes('a:MeasureGroups/a:MeasureGroup',$ns))
$medidas=@($cube.SelectNodes('a:MeasureGroups/a:MeasureGroup/a:Measures/a:Measure',$ns))
OK ($grupos.Count -eq 2 -and $medidas.Count -eq 6) 'Seis medidas están distribuidas en dos grupos.'
$distintos=@($grupos|Where-Object {$_.ID -eq 'Ordenes distintas'})
OK ($distintos.Count -eq 1 -and $distintos[0].Measures.Measure.ID -eq 'Ordenes' -and $distintos[0].Measures.Measure.AggregateFunction -eq 'DistinctCount') 'Las órdenes usan DistinctCount en un grupo separado.'
foreach($g in $grupos){
 $rel=@($g.SelectNodes('a:Dimensions/a:Dimension',$ns))
 OK ($rel.Count -eq 8) ('El grupo '+$g.ID+' relaciona sus ocho dimensiones.')
 $ship=$g.SelectSingleNode("a:Dimensions/a:Dimension[a:CubeDimensionID='Fecha Envio']/a:Attributes/a:Attribute/a:KeyColumns/a:KeyColumn",$ns)
 OK ($ship.NullProcessing -eq 'UnknownMember' -and $ship.Source.ColumnID -eq 'FechaEnvioKey') ('El grupo '+$g.ID+' conserva los envíos sin fecha.')
}
$fecha=$db.SelectSingleNode("a:Dimensions/a:Dimension[a:ID='Fecha']",$ns)
OK ($fecha.UnknownMember -eq 'Visible' -and $fecha.UnknownMemberName -eq 'Sin fecha') 'La fecha desconocida es visible y no se inventa una fecha de envío.'
foreach($par in @(@('Cliente','ClienteKey'),@('Producto','ProductoKey'))){
 $key=$db.SelectSingleNode("a:Dimensions/a:Dimension[a:ID='"+$par[0]+"']/a:Attributes/a:Attribute[a:Usage='Key']/a:KeyColumns/a:KeyColumn/a:Source",$ns)
 OK ($key.ColumnID -eq $par[1]) ('La dimensión '+$par[0]+' usa la clave sustituta para respetar SCD2.')
}
$cs=[string]$db.DataSources.DataSource.ConnectionString
OK ($cs -match 'User ID=bikestores_ssas' -and $cs -notmatch '(?i)(Password|Pwd)\s*=') 'La definición utiliza un lector dedicado y no contiene contraseña.'
OK ($db.SelectNodes('a:DataSourceViews/a:DataSourceView',$ns).Count -eq 1) 'Existe una vista de origen de datos.'
foreach($m in @('Ventas Brutas','Descuentos','Ventas Netas')){
 $me=@($medidas|Where-Object {$_.ID -eq $m})
 OK ($me.Count -eq 1 -and $me[0].DataType -eq 'Currency' -and $me[0].FormatString -eq '#,##0.0000') ($m+' conserva cuatro decimales.')
}
foreach($nombre in @('Unidades Vendidas','Ventas Brutas','Descuentos','Ventas Netas')){
 $m=@($medidas|Where-Object {$_.ID -eq $nombre})
 OK ($m.Count -eq 1 -and [string]$m[0].DataType -eq [string]$m[0].Source.DataType) ('El tipo agregado y de origen coincide en '+$nombre+'.')
}
if($ProbarLectura){
 $raiz=Split-Path $PSScriptRoot -Parent
 . (Join-Path $raiz 'ssis\registro.ps1')
 $ctx=ContextoRegistro $raiz;$d=@{}
 Get-Content -LiteralPath (Join-Path $raiz '.env.ssas')|ForEach-Object{if($_ -match '^([A-Z_]+)=(.*)$'){$d[$matches[1]]=$matches[2]}}
 $b=New-Object Data.SqlClient.SqlConnectionStringBuilder
 $b['Data Source']='tcp:127.0.0.1,'+$ctx.Puerto;$b['Initial Catalog']='BikeStoresDW_IntegralSSIS';$b['User ID']='bikestores_ssas';$b['Password']=$d.SSAS_SQL_PASSWORD;$b['Encrypt']=$true;$b['TrustServerCertificate']=$true;$b['Connect Timeout']=5
 $cn=New-Object Data.SqlClient.SqlConnection($b.ConnectionString)
 try{
  $cn.Open();$tabla=ConsultaRegistro $cn "SELECT SUSER_SNAME() AS Usuario,IS_SRVROLEMEMBER('sysadmin') AS Administrador,(SELECT COUNT(*) FROM dw.FactVenta) AS Filas;"
  OK ($tabla.Rows[0].Usuario -eq 'bikestores_ssas' -and $tabla.Rows[0].Administrador -eq 0 -and $tabla.Rows[0].Filas -gt 0) 'El lector consulta hechos sin ser administrador SQL.'
  foreach($consulta in @('UPDATE dw.DimTienda SET NombreTienda=NombreTienda WHERE 1=0;','SELECT COUNT(*) FROM etl.Ejecuciones;')){
   $denegado=$false;try{[void](ConsultaRegistro $cn $consulta)}catch{$e=$_.Exception.GetBaseException();if($e -is [Data.SqlClient.SqlException] -and $e.Number -eq 229){$denegado=$true}else{throw}}
   OK $denegado ('El lector no puede ejecutar: '+$consulta)
  }
 }finally{$cn.Dispose()}
}
Write-Output ('Comprobaciones de definición SSAS aprobadas: '+$n)
