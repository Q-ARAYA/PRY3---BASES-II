# Contrastes de vistas y filtros contra SQL; no sustituye la prueba visual en Power BI.
$ErrorActionPreference='Stop';[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)
$raiz=Split-Path $PSScriptRoot -Parent
. (Join-Path $raiz 'ssis\registro.ps1')
$ctx=ContextoRegistro $raiz;$sql=AbrirRegistro $ctx;$sql.ChangeDatabase('BikeStoresDW_IntegralSSIS');$lector=$null;$n=0
function OK([bool]$v,[string]$m){if(!$v){throw $m};$script:n++;Write-Output ('OK: '+$m)}
function Tabla([string]$s,[hashtable]$p=@{}){return ,(ConsultaRegistro $sql $s $p)}
try{
 $d=@{};Get-Content -LiteralPath (Join-Path $raiz '.env.ssas')|ForEach-Object{if($_ -match '^([A-Z_]+)=(.*)$'){$d[$matches[1]]=$matches[2]}}
 $b=New-Object Data.SqlClient.SqlConnectionStringBuilder($sql.ConnectionString);$b['Initial Catalog']=$sql.Database;$b['User ID']='bikestores_ssas';$b['Password']=$d.SSAS_SQL_PASSWORD
 $lector=New-Object Data.SqlClient.SqlConnection($b.ConnectionString);$lector.Open()
 $ventas=ConsultaRegistro $lector 'SELECT SUM(CONVERT(bigint,Cantidad)) AS Unidades,SUM(ImporteBruto) AS Bruto,SUM(ImporteDescuento) AS Descuento,SUM(ImporteNeto) AS Neto,COUNT_BIG(*) AS Lineas,COUNT(DISTINCT OrdenID) AS Ordenes FROM dw.vReporteVentas;'
 $origen=Tabla 'SELECT SUM(CONVERT(bigint,quantity)) AS Unidades,SUM(CONVERT(decimal(19,4),quantity*list_price)) AS Bruto,SUM(CONVERT(decimal(19,4),quantity*list_price*discount)) AS Descuento,SUM(CONVERT(decimal(19,4),quantity*list_price*(1-discount))) AS Neto,COUNT_BIG(*) AS Lineas,COUNT(DISTINCT order_id) AS Ordenes FROM BikeStores.sales.order_items;'
 foreach($col in @('Unidades','Bruto','Descuento','Neto','Lineas','Ordenes')){OK ([decimal]$ventas.Rows[0][$col] -eq [decimal]$origen.Rows[0][$col]) ('Ventas '+$col+' coincide con BikeStores.')}
 $t=Tabla 'SELECT COUNT_BIG(*) AS N,COUNT(DISTINCT VentaKey) AS Unicas FROM dw.vReporteVentas;'
 OK ($t.Rows[0].N -eq $t.Rows[0].Unicas) 'La vista conserva una fila por línea de venta.'
 $t=Tabla 'SELECT (SELECT COUNT(*) FROM dw.vReporteVentas WHERE FechaEnvio IS NULL) AS Vista,(SELECT COUNT(*) FROM dw.FactVenta WHERE FechaEnvioKey IS NULL) AS Hecho;'
 OK ($t.Rows[0].Vista -eq $t.Rows[0].Hecho) 'Los envíos sin fecha permanecen nulos.'
 $m=(Tabla 'SELECT TOP(1) ClienteID,Marca,FechaOrden FROM dw.vReporteVentas WHERE ClienteID>0 ORDER BY VentaKey;').Rows[0]
 $p=@{'@c'=[int]$m.ClienteID;'@m'=[string]$m.Marca;'@a'=[DateTime]$m.FechaOrden;'@b'=([DateTime]$m.FechaOrden).AddDays(30)}
 $casos=@(@('cliente','c.ClienteID=@c','ClienteID=@c'),@('marca','p.Marca=@m','Marca=@m'),@('fechas','d.Fecha BETWEEN @a AND @b','FechaOrden BETWEEN @a AND @b'),@('combinación','c.ClienteID=@c AND p.Marca=@m AND d.Fecha BETWEEN @a AND @b','ClienteID=@c AND Marca=@m AND FechaOrden BETWEEN @a AND @b'))
 foreach($caso in $casos){
  $esperado=Tabla ('SELECT SUM(CONVERT(bigint,f.Cantidad)) AS U,SUM(f.ImporteNeto) AS N,COUNT(DISTINCT f.OrdenKey) AS O FROM dw.FactVenta f JOIN dw.DimCliente c ON c.ClienteKey=f.ClienteKey JOIN dw.DimProducto p ON p.ProductoKey=f.ProductoKey JOIN dw.DimFecha d ON d.FechaKey=f.FechaOrdenKey WHERE '+$caso[1]) $p
  $actual=Tabla ('SELECT SUM(CONVERT(bigint,Cantidad)) AS U,SUM(ImporteNeto) AS N,COUNT(DISTINCT OrdenID) AS O FROM dw.vReporteVentas WHERE '+$caso[2]) $p
  OK ($actual.Rows[0].O -gt 0 -and [decimal]$actual.Rows[0].U -eq [decimal]$esperado.Rows[0].U -and [decimal]$actual.Rows[0].N -eq [decimal]$esperado.Rows[0].N -and $actual.Rows[0].O -eq $esperado.Rows[0].O) ('El filtro SQL de '+$caso[0]+' conserva unidades, neto y órdenes.')
 }
 $inv=ConsultaRegistro $lector 'SELECT SUM(CONVERT(bigint,Cantidad)) AS Unidades,COUNT_BIG(*) AS Filas,MIN(FechaCaptura) AS Desde,MAX(FechaCaptura) AS Hasta FROM dw.vReporteInventarioActual;'
 $stock=Tabla 'SELECT SUM(CONVERT(bigint,quantity)) AS Unidades,COUNT_BIG(*) AS Filas FROM BikeStores.production.stocks;'
 OK ($inv.Rows[0].Unidades -eq $stock.Rows[0].Unidades -and $inv.Rows[0].Filas -eq $stock.Rows[0].Filas) 'La última captura coincide con las existencias actuales de BikeStores.'
 $fecha=(Tabla 'SELECT CONVERT(date,CONVERT(char(8),MAX(FechaKey))) AS F FROM dw.FactInventario;').Rows[0].F
 OK ($inv.Rows[0].Desde -eq $fecha -and $inv.Rows[0].Hasta -eq $fecha) 'Inventario contiene una sola fecha: la última publicada.'
 $t=Tabla 'SELECT COUNT_BIG(*) AS N,(SELECT COUNT(*) FROM (SELECT TiendaID,ProductoID FROM dw.vReporteInventarioActual GROUP BY TiendaID,ProductoID) q) AS Unicas FROM dw.vReporteInventarioActual;'
 OK ($t.Rows[0].N -eq $t.Rows[0].Unicas) 'No se duplican productos por tienda ni se suman capturas históricas.'
 $m=(Tabla 'SELECT TOP(1) TiendaID,Categoria FROM dw.vReporteInventarioActual ORDER BY TiendaID,ProductoID;').Rows[0]
 $p=@{'@t'=[int]$m.TiendaID;'@c'=[string]$m.Categoria}
 $esperado=Tabla 'SELECT SUM(CONVERT(bigint,f.Cantidad)) AS U FROM dw.FactInventario f JOIN dw.DimTienda t ON t.TiendaKey=f.TiendaKey JOIN dw.DimProducto p ON p.ProductoKey=f.ProductoKey WHERE f.FechaKey=(SELECT MAX(FechaKey) FROM dw.FactInventario) AND t.TiendaID=@t AND p.Categoria=@c;' $p
 $actual=Tabla 'SELECT SUM(CONVERT(bigint,Cantidad)) AS U FROM dw.vReporteInventarioActual WHERE TiendaID=@t AND Categoria=@c;' $p
 OK ($actual.Rows[0].U -eq $esperado.Rows[0].U) 'El filtro combinado de sucursal y categoría conserva las existencias.'
 $bim=Join-Path $PSScriptRoot 'BikeStores.SemanticModel\model.bim'
 $tmdl=Join-Path $PSScriptRoot 'BikeStores.SemanticModel\definition\tables'
 if(Test-Path -LiteralPath $bim){
  $modelo=Get-Content -LiteralPath $bim -Raw|ConvertFrom-Json
 }elseif(Test-Path -LiteralPath $tmdl){
  # Leer nombres y modo de las tablas guardadas por Desktop; no sustituye su parser DAX.
  $tablas=@(Get-ChildItem -LiteralPath $tmdl -Filter *.tmdl|ForEach-Object{
   $texto=Get-Content -LiteralPath $_.FullName -Raw
   $columnas=@([regex]::Matches($texto,"(?m)^\tcolumn (?:'([^']+)'|([^\r\n]+))")|ForEach-Object{[pscustomobject]@{name=($_.Groups[1].Value+$_.Groups[2].Value).Trim()}})
   $medidas=@([regex]::Matches($texto,"(?m)^\tmeasure (?:'([^']+)'|([^=\r\n]+))\s*=")|ForEach-Object{[pscustomobject]@{name=($_.Groups[1].Value+$_.Groups[2].Value).Trim()}})
   $modos=@([regex]::Matches($texto,'(?m)^\t\tmode: (\w+)')|ForEach-Object{[pscustomobject]@{mode=$_.Groups[1].Value}})
   [pscustomobject]@{name=$_.BaseName;columns=$columnas;measures=$medidas;partitions=$modos}
  })
  $modelo=[pscustomobject]@{model=[pscustomobject]@{tables=$tablas}}
 }else{throw 'No se encontró el modelo BIM ni las tablas TMDL.'}
 OK ($modelo.model.tables.Count -eq 2 -and @($modelo.model.tables|Where-Object {$_.partitions[0].mode -ne 'directQuery'}).Count -eq 0) 'Las dos tablas del modelo utilizan DirectQuery al DW.'
 $reporte=Join-Path $PSScriptRoot 'BikeStores.Report\definition\pages'
 $paginas=@(Get-ChildItem -LiteralPath $reporte -Directory)
 OK ($paginas.Count -eq 2) 'Existen las dos páginas: Ventas e Inventario.'
 $visuales=@(Get-ChildItem -LiteralPath $reporte -Recurse -Filter visual.json)
 foreach($f in $visuales){
  $v=Get-Content -LiteralPath $f.FullName -Raw|ConvertFrom-Json
  foreach($rol in $v.visual.query.queryState.PSObject.Properties){foreach($pr in $rol.Value.projections){
   $campo=$(if($pr.field.Measure){$pr.field.Measure}else{$pr.field.Column});$tabla=@($modelo.model.tables|Where-Object {$_.name -eq $campo.Expression.SourceRef.Entity})
   $nombres=$(if($pr.field.Measure){@($tabla.measures.name)}else{@($tabla.columns.name)})
   if($tabla.Count -ne 1 -or $campo.Property -notin $nombres){throw ('Campo no definido en '+$v.name)}
  }}
  $pagina=Get-Content -LiteralPath (Join-Path $f.Directory.Parent.Parent.FullName 'page.json') -Raw|ConvertFrom-Json
  if($v.position.x -lt 0 -or $v.position.y -lt 0 -or $v.position.x+$v.position.width -gt $pagina.width -or $v.position.y+$v.position.height -gt $pagina.height){throw ('Visual fuera de página: '+$v.name)}
 }
 OK ($visuales.Count -eq 30) 'Los 30 visuales caben en página y sus campos existen en el modelo.'
 $carpeta=Join-Path $raiz 'tmp\powerbi';New-Item -ItemType Directory -Force -Path $carpeta|Out-Null
 $archivos=@(Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot 'BikeStores.Report\definition') -Recurse -File;if(Test-Path (Join-Path $PSScriptRoot 'BikeStores.SemanticModel\definition')){Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot 'BikeStores.SemanticModel\definition') -Recurse -File}else{Get-Item -LiteralPath $bim})
 $huellas=($archivos|Sort-Object FullName|ForEach-Object{$_.FullName.Substring($PSScriptRoot.Length)+':'+(Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash}) -join "`n"
 $sha=[Security.Cryptography.SHA256]::Create()
 try{$huella=[BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($huellas))).Replace('-','')}finally{$sha.Dispose()}
 $visualArchivo=Join-Path $carpeta 'validacion-visual.json'
 $visualPendiente=$true
 if(Test-Path -LiteralPath $visualArchivo){$evidencia=Get-Content -LiteralPath $visualArchivo -Raw|ConvertFrom-Json;$visualPendiente=($evidencia.Estado -ne 'Comprobada' -or $evidencia.HuellaDefinicion -ne $huella)}
 [pscustomobject]@{Estado='Correcta';Pruebas=$n;FechaUtc=[DateTime]::UtcNow.ToString('o');VentasNetas=[decimal]$ventas.Rows[0].Neto;Ordenes=[int]$ventas.Rows[0].Ordenes;UnidadesVendidas=[long]$ventas.Rows[0].Unidades;Inventario=[long]$inv.Rows[0].Unidades;FilasInventario=[long]$inv.Rows[0].Filas;FechaCaptura=([DateTime]$fecha).ToString('yyyy-MM-dd');ValidacionVisualPendiente=$visualPendiente}|ConvertTo-Json|Set-Content -LiteralPath (Join-Path $carpeta 'verificacion.json') -Encoding UTF8
 Write-Output ('Comprobaciones de datos y definición Power BI aprobadas: '+$n)
}finally{if($lector){$lector.Dispose()};$sql.Dispose()}
