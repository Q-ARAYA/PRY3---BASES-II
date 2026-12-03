# Pruebas reales de SSIS con registros propios, identificados por GUID y limpiados al terminar.
# Ejecutar con Windows PowerShell 5.1 x64. No modifica clientes/productos originales.
param([string]$Raiz = (Split-Path $PSScriptRoot -Parent))
$ErrorActionPreference='Stop'
[Console]::OutputEncoding=[System.Text.UTF8Encoding]::new($false)
if ($PSVersionTable.PSEdition -ne 'Desktop') { throw 'Usar powershell.exe 5.1 x64.' }
$valores=@{}
Get-Content -LiteralPath (Join-Path $Raiz '.env') | ForEach-Object {
    if ($_ -match '^([A-Z_]+)=(.*)$') { $valores[$matches[1]]=$matches[2] }
}
$b=New-Object System.Data.SqlClient.SqlConnectionStringBuilder
$b['Data Source']='tcp:127.0.0.1,' + $(if($valores.SQL_PORT){$valores.SQL_PORT}else{'1436'})
$b['Initial Catalog']='BikeStoresDW'; $b['User ID']='sa'; $b['Password']=$valores.MSSQL_SA_PASSWORD
$b['Encrypt']=$true; $b['TrustServerCertificate']=$true; $b['Connect Timeout']=15
$conexion=New-Object System.Data.SqlClient.SqlConnection($b.ConnectionString)
$conexion.Open()
function Tabla([string]$sql) {
    $cmd=$conexion.CreateCommand(); $cmd.CommandText=$sql; $cmd.CommandTimeout=120
    $adapter=New-Object System.Data.SqlClient.SqlDataAdapter($cmd)
    $tabla=New-Object System.Data.DataTable
    try { [void]$adapter.Fill($tabla); return ,$tabla } finally { $adapter.Dispose(); $cmd.Dispose() }
}
function Ejecutar([string]$sql) {
    $cmd=$conexion.CreateCommand(); $cmd.CommandText=$sql; $cmd.CommandTimeout=120
    try { [void]$cmd.ExecuteNonQuery() } finally { $cmd.Dispose() }
}
$script:Aprobadas=0
function Comprobar([bool]$condicion,[string]$mensaje) {
    if(!$condicion) { throw $mensaje }
    $script:Aprobadas++
    Write-Output ('OK: '+$mensaje)
}
function Paquete([string]$FalloEsperado='') {
    # Capturar stdout/stderr crudos evita que PowerShell reformatee y parta el error.
    $info=New-Object Diagnostics.ProcessStartInfo
    $info.FileName="$env:windir\System32\WindowsPowerShell\v1.0\powershell.exe"
    $info.Arguments='-NoProfile -ExecutionPolicy Bypass -File "'+(Join-Path $Raiz 'ssis\ejecutar.ps1')+'" -Actualizar -Origen Prueba'
    $info.UseShellExecute=$false; $info.CreateNoWindow=$true
    $info.RedirectStandardOutput=$true; $info.RedirectStandardError=$true
    $info.StandardOutputEncoding=[Text.UTF8Encoding]::new($false)
    $info.StandardErrorEncoding=[Text.UTF8Encoding]::new($false)
    $p=New-Object Diagnostics.Process; $p.StartInfo=$info
    try {
        [void]$p.Start()
        $salidaTask=$p.StandardOutput.ReadToEndAsync(); $errorTask=$p.StandardError.ReadToEndAsync()
        while(!$p.WaitForExit(200)) {}
        $salida=$salidaTask.GetAwaiter().GetResult()+$errorTask.GetAwaiter().GetResult()
        $codigo=$p.ExitCode
    } finally { $p.Dispose() }
    if($FalloEsperado) {
        if($codigo -eq 0 -or $salida -notmatch [regex]::Escape($FalloEsperado)) { throw ('Fallo esperado no observado: '+$salida) }
    } elseif($codigo -ne 0) { throw $salida }
    else { Write-Output 'SSIS: Success' }
}
function HuellaVentas {
    $r=(Tabla "SELECT CONVERT(varchar(64),HASHBYTES('SHA2_256',(SELECT * FROM dw.FactVenta ORDER BY VentaKey FOR JSON PATH,INCLUDE_NULL_VALUES)),2) AS Hash;").Rows[0]
    return [string]$r.Hash
}
$tag='SCD5_'+[Guid]::NewGuid().ToString('N')
$correo=$tag+'@example.com'
$ids=$null; $ordenHoy=0; $fallo=$null; $limpio=$false
$carpeta=Join-Path $Raiz 'tmp'; New-Item -ItemType Directory -Force -Path $carpeta | Out-Null
$reporte=Join-Path $carpeta ($tag+'.json')
$estado=@{tag=$tag;estado='En curso';inicioUTC=[DateTime]::UtcNow.ToString('o')}
$estado | ConvertTo-Json | Set-Content -LiteralPath $reporte -Encoding UTF8
try {
    $huellaAntes=HuellaVentas
    $historiaAntes=[string](Tabla "SELECT CONVERT(varchar(64),HASHBYTES('SHA2_256',(SELECT * FROM dw.FactInventario WHERE FechaKey<CONVERT(int,CONVERT(char(8),CONVERT(date,DATEADD(hour,-6,SYSUTCDATETIME())),112)) ORDER BY FechaKey,TiendaKey,ProductoID FOR JSON PATH,INCLUDE_NULL_VALUES)),2) AS Hash;").Rows[0].Hash
    Write-Output 'Fase 1: crear registros de prueba y cargarlos mediante SSIS.'
    $ids=(Tabla @"
SET XACT_ABORT ON;
BEGIN TRANSACTION;
INSERT BikeStores.sales.stores(store_name,email) VALUES(N'$tag',N'$correo');
DECLARE @Tienda int=SCOPE_IDENTITY();
INSERT BikeStores.sales.staffs(first_name,last_name,email,active,store_id)
VALUES(N' Ana ',N' Prueba ',N'$correo',1,@Tienda);
DECLARE @Empleado int=SCOPE_IDENTITY();
INSERT BikeStores.sales.customers(first_name,last_name,email) VALUES(N' Cliente ',N' Prueba ',N'$correo');
DECLARE @Cliente int=SCOPE_IDENTITY();
INSERT BikeStores.production.products(product_name,brand_id,category_id,model_year,list_price)
SELECT N'$tag',MIN(brand_id),(SELECT MIN(category_id) FROM BikeStores.production.categories),2026,100
FROM BikeStores.production.brands;
DECLARE @Producto int=SCOPE_IDENTITY();
INSERT BikeStores.sales.orders(customer_id,order_status,order_date,required_date,store_id,staff_id)
VALUES(@Cliente,1,'2017-01-02','2017-01-03',@Tienda,@Empleado);
DECLARE @Orden int=SCOPE_IDENTITY();
INSERT BikeStores.sales.order_items VALUES(@Orden,1,@Producto,2,100,0.10);
INSERT BikeStores.production.stocks VALUES(@Tienda,@Producto,7);
COMMIT TRANSACTION;
SELECT @Tienda AS Tienda,@Empleado AS Empleado,@Cliente AS Cliente,@Producto AS Producto,@Orden AS Orden;
"@).Rows[0]
    $tienda=[int]$ids.Tienda; $empleado=[int]$ids.Empleado; $cliente=[int]$ids.Cliente
    $producto=[int]$ids.Producto; $orden=[int]$ids.Orden
    $estado.ids=@{tienda=$tienda;empleado=$empleado;cliente=$cliente;producto=$producto;orden=$orden}
    $estado | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $reporte -Encoding UTF8
    Paquete
    $primero=(Tabla @"
SELECT c.ClienteKey,p.ProductoKey,t.TiendaKey,e.EmpleadoKey,o.OrdenKey,f.VentaKey,
c.NombreCompleto AS ClienteNombre,e.NombreCompleto AS EmpleadoNombre,f.ImporteNeto
FROM dw.DimCliente c CROSS JOIN dw.DimProducto p CROSS JOIN dw.DimTienda t CROSS JOIN dw.DimEmpleado e
CROSS JOIN dw.DimOrden o JOIN dw.FactVenta f ON f.OrdenKey=o.OrdenKey AND f.NumeroLinea=1
WHERE c.ClienteID=$cliente AND c.EsActual=1 AND p.ProductoID=$producto AND p.EsActual=1
AND t.TiendaID=$tienda AND e.EmpleadoID=$empleado AND o.OrdenID=$orden;
"@).Rows[0]
    Comprobar ($primero.ClienteNombre -ceq 'Cliente Prueba' -and $primero.EmpleadoNombre -ceq 'Ana Prueba') 'Los nombres se transforman en SSIS.'
    Comprobar ($primero.ImporteNeto -eq 180) 'La línea nueva tiene su importe correcto.'
    $p1=[int]$primero.ProductoKey; $c1=[int]$primero.ClienteKey
    Comprobar ($p1 -gt 0 -and $c1 -gt 0) 'Una venta tardía puede usar la primera versión conocida.'

    Write-Output 'Fase 2: cambiar SCD1/SCD2, corregir la venta y crear ventas nuevas.'
    Ejecutar @"
SET XACT_ABORT ON; BEGIN TRANSACTION;
UPDATE BikeStores.sales.customers SET city=N'Ciudad de prueba',phone=N'22220000' WHERE customer_id=$cliente;
UPDATE BikeStores.production.products SET product_name=N'$tag-V2',list_price=120,
category_id=(SELECT MAX(category_id) FROM BikeStores.production.categories) WHERE product_id=$producto;
UPDATE BikeStores.sales.stores SET store_name=N'$tag TIENDA2',phone=N'22221111' WHERE store_id=$tienda;
UPDATE BikeStores.sales.staffs SET first_name=N' Maria ',phone=N'22222222',active=0 WHERE staff_id=$empleado;
UPDATE BikeStores.sales.orders SET order_status=4,shipped_date='2017-01-03' WHERE order_id=$orden;
UPDATE BikeStores.sales.order_items SET quantity=3,list_price=110,discount=0.20 WHERE order_id=$orden AND item_id=1;
INSERT BikeStores.sales.order_items VALUES($orden,2,$producto,1,120,0);
UPDATE BikeStores.production.stocks SET quantity=9 WHERE store_id=$tienda AND product_id=$producto;
COMMIT TRANSACTION;
"@
    $ordenHoy=[int](Tabla @"
INSERT BikeStores.sales.orders(customer_id,order_status,order_date,required_date,store_id,staff_id)
VALUES($cliente,1,CONVERT(date,DATEADD(hour,-6,SYSUTCDATETIME())),CONVERT(date,DATEADD(hour,-6,SYSUTCDATETIME())),$tienda,$empleado);
DECLARE @Orden int=SCOPE_IDENTITY();
INSERT BikeStores.sales.order_items VALUES(@Orden,1,$producto,1,120,0);
SELECT @Orden AS Orden;
"@).Rows[0].Orden
    $estado.ids.ordenHoy=$ordenHoy
    $estado | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $reporte -Encoding UTF8
    Paquete
    $segundo=(Tabla @"
SELECT (SELECT COUNT(*) FROM dw.DimCliente WHERE ClienteID=$cliente) AS Clientes,
(SELECT COUNT(*) FROM dw.DimProducto WHERE ProductoID=$producto) AS Productos,
(SELECT ClienteKey FROM dw.DimCliente WHERE ClienteID=$cliente AND EsActual=1) AS ClienteKey,
(SELECT ProductoKey FROM dw.DimProducto WHERE ProductoID=$producto AND EsActual=1) AS ProductoKey,
(SELECT TiendaKey FROM dw.DimTienda WHERE TiendaID=$tienda) AS TiendaKey,
(SELECT EmpleadoKey FROM dw.DimEmpleado WHERE EmpleadoID=$empleado) AS EmpleadoKey,
(SELECT OrdenKey FROM dw.DimOrden WHERE OrdenID=$orden) AS OrdenKey;
"@).Rows[0]
    $p2=[int]$segundo.ProductoKey; $c2=[int]$segundo.ClienteKey
    Comprobar ($segundo.Clientes -eq 2 -and $segundo.Productos -eq 2 -and $p2 -ne $p1 -and $c2 -ne $c1) 'Los cambios crean una versión SCD2 adicional.'
    Comprobar ($segundo.TiendaKey -eq $primero.TiendaKey -and $segundo.EmpleadoKey -eq $primero.EmpleadoKey -and $segundo.OrdenKey -eq $primero.OrdenKey) 'SCD1 conserva las claves sustitutas.'
    $fila=(Tabla "SELECT e.NombreCompleto,e.Activo,t.NombreTienda,o.EstadoCodigo FROM dw.DimEmpleado e CROSS JOIN dw.DimTienda t CROSS JOIN dw.DimOrden o WHERE e.EmpleadoID=$empleado AND t.TiendaID=$tienda AND o.OrdenID=$orden;").Rows[0]
    Comprobar ($fila.NombreCompleto -ceq 'Maria Prueba' -and !$fila.Activo -and $fila.NombreTienda -eq "$tag TIENDA2" -and $fila.EstadoCodigo -eq 4) 'SCD1 sobreescribe los atributos.'
    $ventas=Tabla "SELECT o.OrdenID,f.* FROM dw.FactVenta f JOIN dw.DimOrden o ON o.OrdenKey=f.OrdenKey WHERE o.OrdenID IN ($orden,$ordenHoy);"
    $antigua=@($ventas.Rows | Where-Object { $_.OrdenID -eq $orden -and $_.NumeroLinea -eq 1 })[0]
    $tardia=@($ventas.Rows | Where-Object { $_.OrdenID -eq $orden -and $_.NumeroLinea -eq 2 })[0]
    $hoy=@($ventas.Rows | Where-Object { $_.OrdenID -eq $ordenHoy })[0]
    Comprobar ($antigua.VentaKey -eq $primero.VentaKey -and $antigua.ProductoKey -eq $p1 -and $antigua.ClienteKey -eq $c1 -and $antigua.ImporteNeto -eq 264 -and !$antigua.IsNull('FechaEnvioKey')) 'La corrección de una venta conserva sus referencias históricas.'
    Comprobar ($tardia.ProductoKey -eq $p1 -and $tardia.ClienteKey -eq $c1) 'Una línea histórica que llega tarde usa la versión histórica o primera conocida.'
    Comprobar ($hoy.ProductoKey -eq $p2 -and $hoy.ClienteKey -eq $c2) 'La venta nueva de hoy usa las versiones actuales.'
    $snap=(Tabla "SELECT COUNT(*) AS Filas,MAX(f.ProductoKey) AS ProductoKey,MAX(f.Cantidad) AS Cantidad FROM dw.FactInventario f JOIN dw.DimTienda t ON t.TiendaKey=f.TiendaKey JOIN etl.ControlActualizacion a ON f.FechaKey=CONVERT(int,CONVERT(char(8),a.FechaCaptura,112)) WHERE t.TiendaID=$tienda AND f.ProductoID=$producto;").Rows[0]
    Comprobar ($snap.Filas -eq 1 -and $snap.ProductoKey -eq $p2 -and $snap.Cantidad -eq 9) 'La captura del mismo día se actualiza sin duplicarse.'

    Write-Output 'Fase 3: repetir sin cambios.'
    Paquete
    $repetido=(Tabla "SELECT (SELECT COUNT(*) FROM dw.DimCliente WHERE ClienteID=$cliente) AS Clientes,(SELECT COUNT(*) FROM dw.DimProducto WHERE ProductoID=$producto) AS Productos,(SELECT ProductoKey FROM dw.DimProducto WHERE ProductoID=$producto AND EsActual=1) AS ProductoKey,(SELECT ClienteKey FROM dw.DimCliente WHERE ClienteID=$cliente AND EsActual=1) AS ClienteKey,(SELECT COUNT(*) FROM dw.FactVenta f JOIN dw.DimOrden o ON o.OrdenKey=f.OrdenKey WHERE o.OrdenID IN ($orden,$ordenHoy)) AS Ventas;").Rows[0]
    Comprobar ($repetido.Clientes -eq 2 -and $repetido.Productos -eq 2 -and $repetido.ClienteKey -eq $c2 -and $repetido.ProductoKey -eq $p2 -and $repetido.Ventas -eq 3) 'Repetir la carga no duplica dimensiones, versiones ni ventas.'

    Write-Output 'Fase 4: volver a NULL y cambiar solo mayúsculas/minúsculas.'
    $nombreProducto=($tag+'-V2').ToLowerInvariant()
    Ejecutar "UPDATE BikeStores.sales.customers SET city=NULL,phone=NULL,first_name=N' CLIENTE ' WHERE customer_id=$cliente; UPDATE BikeStores.production.products SET product_name=N'$nombreProducto',list_price=100,category_id=(SELECT MIN(category_id) FROM BikeStores.production.categories) WHERE product_id=$producto;"
    Paquete
    $tercero=(Tabla "SELECT (SELECT COUNT(*) FROM dw.DimCliente WHERE ClienteID=$cliente) AS Clientes,(SELECT COUNT(*) FROM dw.DimProducto WHERE ProductoID=$producto) AS Productos,(SELECT NombreCompleto FROM dw.DimCliente WHERE ClienteID=$cliente AND EsActual=1) AS Nombre,(SELECT ProductoKey FROM dw.DimProducto WHERE ProductoID=$producto AND EsActual=1) AS ProductoKey,(SELECT COUNT(*) FROM dw.DimCliente WHERE ClienteID=$cliente AND EsActual=1 AND Ciudad IS NULL AND Telefono IS NULL) AS Nulos;").Rows[0]
    Comprobar ($tercero.Clientes -eq 3 -and $tercero.Productos -eq 3 -and $tercero.Nulos -eq 1 -and $tercero.Nombre -ceq 'CLIENTE Prueba') 'Los cambios desde/hacia NULL y de mayúsculas se conservan en SCD2.'
    $vigencias=(Tabla @"
WITH v AS (
 SELECT VigenteDesde,VigenteHasta,LEAD(VigenteDesde) OVER(ORDER BY VigenteDesde) AS Siguiente
 FROM dw.DimCliente WHERE ClienteID=$cliente
 UNION ALL
 SELECT VigenteDesde,VigenteHasta,LEAD(VigenteDesde) OVER(ORDER BY VigenteDesde) FROM dw.DimProducto WHERE ProductoID=$producto)
SELECT COUNT(*) AS Malas FROM v WHERE Siguiente IS NOT NULL AND VigenteHasta<>Siguiente;
"@).Rows[0]
    Comprobar ($vigencias.Malas -eq 0) 'Las versiones cierran exactamente cuando empieza la siguiente.'
    $historicas=(Tabla "SELECT COUNT(*) AS Correctas FROM dw.FactVenta f JOIN dw.DimOrden o ON o.OrdenKey=f.OrdenKey WHERE (o.OrdenID=$orden AND f.ProductoKey=$p1 AND f.ClienteKey=$c1) OR (o.OrdenID=$ordenHoy AND f.ProductoKey=$p2 AND f.ClienteKey=$c2);").Rows[0]
    Comprobar ($historicas.Correctas -eq 3) 'Una tercera versión no redirige ventas ya publicadas.'
    $historiaDespues=[string](Tabla "SELECT CONVERT(varchar(64),HASHBYTES('SHA2_256',(SELECT * FROM dw.FactInventario WHERE FechaKey<CONVERT(int,CONVERT(char(8),CONVERT(date,DATEADD(hour,-6,SYSUTCDATETIME())),112)) ORDER BY FechaKey,TiendaKey,ProductoID FOR JSON PATH,INCLUDE_NULL_VALUES)),2) AS Hash;").Rows[0].Hash
    Comprobar ($historiaAntes -eq $historiaDespues) 'Las capturas de días anteriores permanecen intactas.'

    Write-Output 'Fase 5: comprobar exclusión de otra sesión.'
    Ejecutar "DECLARE @r int; EXEC @r=sys.sp_getapplock @Resource=N'BikeStoresDW.CargaInicial',@LockMode=N'Exclusive',@LockOwner=N'Session',@LockTimeout=0; IF @r<0 THROW 51600,N'No se pudo adquirir el bloqueo de prueba.',1;"
    try { Paquete 'Otra carga está en ejecución.'; Comprobar $true 'Otra sesión no puede empezar a limpiar la preparación.' }
    finally { Ejecutar "EXEC sys.sp_releaseapplock @Resource=N'BikeStoresDW.CargaInicial',@LockOwner=N'Session';" }
} catch { $fallo=$_.Exception.Message.Replace($valores.MSSQL_SA_PASSWORD,'[oculto]') }
finally {
    try {
        if($ids) {
            Write-Output 'Limpiando únicamente los registros de esta prueba.'
            Ejecutar @"
SET XACT_ABORT ON;
BEGIN TRANSACTION;
IF NOT EXISTS (SELECT 1 FROM BikeStores.sales.customers WHERE customer_id=$cliente AND email=N'$correo')
 OR NOT EXISTS (SELECT 1 FROM BikeStores.sales.staffs WHERE staff_id=$empleado AND email=N'$correo')
 OR NOT EXISTS (SELECT 1 FROM BikeStores.sales.stores WHERE store_id=$tienda AND store_name LIKE N'$tag%')
 OR NOT EXISTS (SELECT 1 FROM BikeStores.production.products WHERE product_id=$producto AND product_name LIKE N'$tag%')
 THROW 51601,N'Los identificadores ya no corresponden a los fixtures. No limpiar automáticamente.',1;
IF EXISTS (SELECT 1 FROM BikeStores.sales.orders WHERE (customer_id=$cliente OR staff_id=$empleado OR store_id=$tienda) AND order_id NOT IN ($orden,$ordenHoy))
 OR EXISTS (SELECT 1 FROM BikeStores.sales.order_items WHERE product_id=$producto AND order_id NOT IN ($orden,$ordenHoy))
 OR EXISTS (SELECT 1 FROM BikeStores.production.stocks WHERE (store_id=$tienda OR product_id=$producto) AND NOT(store_id=$tienda AND product_id=$producto))
 OR EXISTS (SELECT 1 FROM BikeStores.sales.staffs WHERE store_id=$tienda AND staff_id<>$empleado)
 THROW 51602,N'Hay referencias ajenas a los fixtures. No limpiar automáticamente.',1;
DELETE f FROM dw.FactVenta f JOIN dw.DimOrden o ON o.OrdenKey=f.OrdenKey WHERE o.OrdenID IN ($orden,$ordenHoy);
DELETE f FROM dw.FactInventario f JOIN dw.DimTienda t ON t.TiendaKey=f.TiendaKey WHERE t.TiendaID=$tienda AND f.ProductoID=$producto;
DELETE FROM dw.DimOrden WHERE OrdenID IN ($orden,$ordenHoy);
DELETE FROM dw.DimCliente WHERE ClienteID=$cliente;
DELETE FROM dw.DimProducto WHERE ProductoID=$producto;
DELETE FROM dw.DimEmpleado WHERE EmpleadoID=$empleado;
DELETE FROM dw.DimTienda WHERE TiendaID=$tienda;
DELETE FROM BikeStores.sales.orders WHERE order_id IN ($orden,$ordenHoy) AND customer_id=$cliente;
DELETE FROM BikeStores.production.stocks WHERE store_id=$tienda AND product_id=$producto;
DELETE FROM BikeStores.production.products WHERE product_id=$producto;
DELETE FROM BikeStores.sales.customers WHERE customer_id=$cliente;
DELETE FROM BikeStores.sales.staffs WHERE staff_id=$empleado;
DELETE FROM BikeStores.sales.stores WHERE store_id=$tienda;
COMMIT TRANSACTION;
"@
            $limpio=$true
            Paquete
            Comprobar ((HuellaVentas) -eq $huellaAntes) 'Las ventas originales conservan exactamente todas sus columnas.'
        }
    } catch { $fallo=($fallo+' Limpieza: '+$_.Exception.Message).Trim() }
    $conexion.Dispose()
    $estado.estado=$(if($fallo){'Falló'}else{'Passed'})
    $estado.limpieza=$limpio; $estado.pruebas=$script:Aprobadas; $estado.finUTC=[DateTime]::UtcNow.ToString('o')
    if($fallo){$estado.error=$fallo}
    $estado | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $reporte -Encoding UTF8
}
Write-Output ('Evidencia: '+$reporte)
if($fallo){throw $fallo}
Write-Output ('Pruebas de actualización aprobadas: '+$script:Aprobadas)
