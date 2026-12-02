# Genera un paquete SSIS real mediante el SDK instalado de SQL Server 2022.
# No ejecuta la carga. Requiere Windows PowerShell 5.1 x64 y conexión con SQL en Linux.
param([switch]$Actualizar, [string]$Raiz = (Split-Path $PSScriptRoot -Parent))
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -ne 'Desktop' -or ![Environment]::Is64BitProcess) { throw 'Usar Windows PowerShell 5.1 x64.' }
$gac = "$env:windir\Microsoft.NET\assembly"
$managed = "$gac\GAC_MSIL\Microsoft.SqlServer.ManagedDTS\v4.0_16.0.0.0__89845dcd8080cc91\Microsoft.SqlServer.ManagedDTS.dll"
$pipeline = "$gac\GAC_MSIL\Microsoft.SqlServer.DTSPipelineWrap\v4.0_16.0.0.0__89845dcd8080cc91\Microsoft.SqlServer.DTSPipelineWrap.dll"
$runtime = "$gac\GAC_64\Microsoft.SqlServer.DTSRuntimeWrap\v4.0_16.0.0.0__89845dcd8080cc91\Microsoft.SqlServer.DTSRuntimeWrap.dll"
foreach ($dll in @($managed,$pipeline,$runtime)) { [void][Reflection.Assembly]::LoadFrom($dll) }
$valores = @{}
Get-Content -LiteralPath (Join-Path $Raiz '.env') | ForEach-Object {
    if ($_ -match '^([A-Z_]+)=(.*)$') { $valores[$matches[1]] = $matches[2] }
}
if (!$valores.MSSQL_SA_PASSWORD) { throw 'Falta MSSQL_SA_PASSWORD en .env.' }
$servidor = '127.0.0.1,' + $(if ($valores.SQL_PORT) { $valores.SQL_PORT } else { '1436' })
$codigo = @'
using System;
using System.Data.OleDb;
using Microsoft.SqlServer.Dts.Runtime;
using Microsoft.SqlServer.Dts.Pipeline.Wrapper;

public static class GeneradorBikeStores {
    static Package paquete;
    static bool actualizacion;
    public static string Errores() { var texto = ""; if(paquete!=null) foreach(DtsError e in paquete.Errors) texto+=e.Description+"\n"; return texto; }
    static ConnectionManager origen, destino;
    static TaskHost anterior;

    static ConnectionManager Conexion(string nombre, string baseDatos, string servidor, string clave) {
        var c = paquete.Connections.Add("OLEDB"); c.Name = nombre;
        var b = new OleDbConnectionStringBuilder();
        b.Provider = "MSOLEDBSQL"; b["Data Source"] = servidor; b["Initial Catalog"] = baseDatos;
        b["User ID"] = "sa"; b["Password"] = clave; b["Connect Timeout"] = 10;
        b["Use Encryption for Data"] = true; b["Trust Server Certificate"] = true;
        c.ConnectionString = b.ConnectionString;
        c.Properties["RetainSameConnection"].SetValue(c, true);
        return c;
    }
    static void Encadenar(TaskHost tarea) {
        tarea.FailPackageOnFailure = true;
        if (anterior != null) paquete.PrecedenceConstraints.Add(anterior,tarea).Value = DTSExecResult.Success;
        anterior = tarea;
    }
    static void Sql(string nombre,string consulta) {
        var t = (TaskHost)paquete.Executables.Add("STOCK:SQLTask"); t.Name = nombre;
        t.Properties["Connection"].SetValue(t, destino.ID);
        t.Properties["SqlStatementSource"].SetValue(t, consulta);
        t.Properties["BypassPrepare"].SetValue(t, true);
        Encadenar(t);
    }
    static void Conectar(IDTSComponentMetaData100 componente,ConnectionManager conexion) {
        componente.RuntimeConnectionCollection[0].ConnectionManager = DtsConvert.GetExtendedInterface(conexion);
        componente.RuntimeConnectionCollection[0].ConnectionManagerID = conexion.ID;
    }
    static IDTSComponentMetaData100 Nuevo(MainPipe p,string clase,string nombre) {
        var m = p.ComponentMetaDataCollection.New(); m.ComponentClassID = clase;
        m.Instantiate().ProvideComponentProperties(); m.Name = nombre; return m;
    }
    static void Camino(MainPipe p,IDTSComponentMetaData100 a,IDTSComponentMetaData100 b) {
        p.PathCollection.New().AttachPathAndPropagateNotifications(a.OutputCollection[0],b.InputCollection[0]);
    }
    static void Flujo(string nombre,string consulta,string tabla,int longitudNombre = 0) {
        if(actualizacion) consulta=consulta.Replace("BikeStoresDW.etl.ControlInicial","BikeStoresDW.etl.ControlActualizacion");
        Console.WriteLine("Preparando " + nombre);
        var t = (TaskHost)paquete.Executables.Add("STOCK:PipelineTask"); t.Name = nombre;
        t.DelayValidation = false;
        var p = (MainPipe)t.InnerObject;
        var s = Nuevo(p,"DTSAdapter.OLEDBSource.8","Origen BikeStores");
        Conectar(s,origen);
        var sc = s.Instantiate(); sc.SetComponentProperty("AccessMode",2);
        sc.SetComponentProperty("SqlCommand",consulta);
        sc.AcquireConnections(null); sc.ReinitializeMetaData(); sc.ReleaseConnections();
        var ultimo = s;
        if (longitudNombre > 0) {
            var d = Nuevo(p,"DTSTransform.DerivedColumn.8","Nombre completo"); Camino(p,s,d);
            var dc = d.Instantiate(); var input = d.InputCollection[0];
            var virtualInput = input.GetVirtualInput();
            int nombreId=0, apellidosId=0;
            foreach(IDTSVirtualInputColumn100 c in virtualInput.VirtualInputColumnCollection) {
                dc.SetUsageType(input.ID,virtualInput,c.LineageID,DTSUsageType.UT_READONLY);
                if(c.Name=="Nombre") nombreId=c.LineageID;
                if(c.Name=="Apellidos") apellidosId=c.LineageID;
            }
            var output = d.OutputCollection[0];
            var nuevo = dc.InsertOutputColumnAt(output.ID,output.OutputColumnCollection.Count,"NombreCompleto", "Nombre y apellidos sin espacios sobrantes");
            nuevo.SetDataTypeProperties(Microsoft.SqlServer.Dts.Runtime.Wrapper.DataType.DT_WSTR,longitudNombre,0,0,0);
            dc.SetOutputColumnProperty(output.ID,nuevo.ID,"Expression","TRIM(#"+nombreId+") + \" \" + TRIM(#"+apellidosId+")");
            dc.SetOutputColumnProperty(output.ID,nuevo.ID,"FriendlyExpression","TRIM(Nombre) + \" \" + TRIM(Apellidos)");
            ultimo = d;
        }
        var dest = Nuevo(p,"DTSAdapter.OLEDBDestination.8","Preparacion " + tabla);
        Conectar(dest,destino); Camino(p,ultimo,dest);
        var des = dest.Instantiate();
        des.SetComponentProperty("AccessMode",3);
        des.SetComponentProperty("OpenRowset","[etl].["+tabla+"]");
        des.SetComponentProperty("FastLoadKeepNulls",true);
        des.SetComponentProperty("FastLoadOptions","TABLOCK,CHECK_CONSTRAINTS");
        des.SetComponentProperty("FastLoadMaxInsertCommitSize",0);
        des.AcquireConnections(null); des.ReinitializeMetaData(); des.ReleaseConnections();
        var entrada = dest.InputCollection[0]; var v = entrada.GetVirtualInput();
        foreach(IDTSVirtualInputColumn100 c in v.VirtualInputColumnCollection) {
            foreach(IDTSExternalMetadataColumn100 e in entrada.ExternalMetadataColumnCollection) {
                if (e.Name != c.Name) continue;
                var columna = des.SetUsageType(entrada.ID,v,c.LineageID,DTSUsageType.UT_READONLY);
                des.MapInputColumn(entrada.ID,columna.ID,e.ID);
            }
        }
        Encadenar(t);
    }
    public static void Crear(string archivo,string servidor,string clave,bool actualizar) {
        anterior=null; actualizacion=actualizar;
        paquete = new Package(); paquete.Name = actualizar?"ActualizacionBikeStores":"CargaInicialBikeStores";
        paquete.Description = actualizar?"Extraccion SSIS y publicacion SCD1/SCD2 con historial y capturas diarias.":"Carga inicial SSIS con publicacion atomica.";
        paquete.ProtectionLevel = DTSProtectionLevel.DontSaveSensitive;
        paquete.TransactionOption = DTSTransactionOption.NotSupported;
        paquete.MaxConcurrentExecutables = 1;
        origen = Conexion("Origen BikeStores","BikeStores",servidor,clave);
        destino = Conexion("Destino BikeStoresDW","BikeStoresDW",servidor,clave);
        Sql("01 Preparar carga", actualizar?"EXEC etl.usp_IniciarActualizacion;":"EXEC etl.usp_IniciarCargaInicial;");
        Flujo("02 Clientes", @"SELECT customer_id AS ClienteID,
          CONVERT(nvarchar(255),first_name) AS Nombre, CONVERT(nvarchar(255),last_name) AS Apellidos,
          CONVERT(nvarchar(255),email) AS Email, CONVERT(nvarchar(25),phone) AS Telefono,
          CONVERT(nvarchar(255),street) AS Direccion, CONVERT(nvarchar(50),city) AS Ciudad,
          CONVERT(nvarchar(25),state) AS Estado, CONVERT(nvarchar(5),zip_code) AS CodigoPostal
          FROM sales.customers", "Clientes",511);
        Flujo("03 Productos", @"SELECT p.product_id AS ProductoID, CONVERT(nvarchar(255),p.product_name) AS NombreProducto,
          p.brand_id AS MarcaID, CONVERT(nvarchar(255),b.brand_name) AS Marca,
          p.category_id AS CategoriaID, CONVERT(nvarchar(255),c.category_name) AS Categoria,
          p.model_year AS AnioModelo, p.list_price AS PrecioLista
          FROM production.products p JOIN production.brands b ON b.brand_id=p.brand_id
          JOIN production.categories c ON c.category_id=p.category_id", "Productos");
        Flujo("04 Tiendas", @"SELECT store_id AS TiendaID, CONVERT(nvarchar(255),store_name) AS NombreTienda,
          CONVERT(nvarchar(25),phone) AS Telefono, CONVERT(nvarchar(255),email) AS Email,
          CONVERT(nvarchar(255),street) AS Direccion, CONVERT(nvarchar(255),city) AS Ciudad,
          CONVERT(nvarchar(10),state) AS Estado, CONVERT(nvarchar(5),zip_code) AS CodigoPostal
          FROM sales.stores", "Tiendas");
        Flujo("05 Empleados", @"SELECT staff_id AS EmpleadoID,
          CONVERT(nvarchar(50),first_name) AS Nombre, CONVERT(nvarchar(50),last_name) AS Apellidos,
          CONVERT(nvarchar(255),email) AS Email, CONVERT(nvarchar(25),phone) AS Telefono,
          CONVERT(bit,active) AS Activo, store_id AS TiendaIDOrigen, manager_id AS GerenteIDOrigen
          FROM sales.staffs", "Empleados",101);
        Flujo("06 Ordenes", @"SELECT order_id AS OrdenID, order_status AS EstadoCodigo, customer_id AS ClienteID,
          store_id AS TiendaID, staff_id AS EmpleadoID, order_date AS FechaOrden,
          required_date AS FechaRequerida, shipped_date AS FechaEnvio FROM sales.orders", "Ordenes");
        Flujo("07 Lineas", @"SELECT order_id AS OrdenID, item_id AS NumeroLinea, product_id AS ProductoID,
          quantity AS Cantidad, list_price AS PrecioUnitario, discount AS TasaDescuento FROM sales.order_items", "Lineas");
        Flujo("08 Inventario", @"SELECT store_id AS TiendaID, product_id AS ProductoID, quantity AS Cantidad
          FROM production.stocks", "Inventario");
        Flujo("09 Calendario", @"WITH Limites AS (
          SELECT MIN(Fecha) AS Inicio, MAX(Fecha) AS Fin FROM (
            SELECT order_date AS Fecha FROM sales.orders UNION ALL SELECT required_date FROM sales.orders
            UNION ALL SELECT shipped_date FROM sales.orders WHERE shipped_date IS NOT NULL
            UNION ALL SELECT FechaCaptura FROM BikeStoresDW.etl.ControlInicial) q),
          Fechas AS (SELECT Inicio AS Fecha FROM Limites WHERE Inicio IS NOT NULL UNION ALL
            SELECT CONVERT(date,DATEADD(day,1,f.Fecha)) FROM Fechas f CROSS JOIN Limites l WHERE f.Fecha<l.Fin)
          SELECT CONVERT(int,CONVERT(char(8),Fecha,112)) AS FechaKey, Fecha,
            CONVERT(smallint,YEAR(Fecha)) AS Anio, CONVERT(tinyint,MONTH(Fecha)) AS Mes,
            CONVERT(tinyint,DAY(Fecha)) AS Dia, CONVERT(tinyint,DATEPART(quarter,Fecha)) AS Trimestre,
            CONVERT(nvarchar(10),CASE MONTH(Fecha) WHEN 1 THEN N'Enero' WHEN 2 THEN N'Febrero'
              WHEN 3 THEN N'Marzo' WHEN 4 THEN N'Abril' WHEN 5 THEN N'Mayo' WHEN 6 THEN N'Junio'
              WHEN 7 THEN N'Julio' WHEN 8 THEN N'Agosto' WHEN 9 THEN N'Septiembre'
              WHEN 10 THEN N'Octubre' WHEN 11 THEN N'Noviembre' WHEN 12 THEN N'Diciembre' END) AS NombreMes
          FROM Fechas OPTION (MAXRECURSION 0)", "Fechas");
        Sql("10 Publicar y verificar", actualizar?"EXEC etl.usp_PublicarActualizacion;":"EXEC etl.usp_PublicarCargaInicial;");
        // Nunca persistir la contraseña ni depender de un secreto cifrado para un usuario Windows.
        foreach(ConnectionManager c in paquete.Connections) {
            var b = new OleDbConnectionStringBuilder(c.ConnectionString); b.Remove("Password");
            c.ConnectionString = b.ConnectionString;
        }
        new Application().SaveToXml(archivo,paquete,null);
        if (System.IO.File.ReadAllText(archivo).Contains(clave)) throw new Exception("Se detecto un secreto en el paquete guardado.");
    }
}
'@
Add-Type -TypeDefinition $codigo -ReferencedAssemblies @($managed,$pipeline,$runtime,'System.Data')
try {
    $archivo = Join-Path $PSScriptRoot $(if ($Actualizar) { 'Actualizacion.dtsx' } else { 'CargaInicial.dtsx' })
    [GeneradorBikeStores]::Crear($archivo,$servidor,$valores.MSSQL_SA_PASSWORD,[bool]$Actualizar)
    Write-Output 'Paquete SSIS creado sin contraseñas guardadas.'
} catch {
    $mensaje = ($_.Exception.ToString() + [GeneradorBikeStores]::Errores()).Replace($valores.MSSQL_SA_PASSWORD,'[oculto]')
    throw $mensaje
}
