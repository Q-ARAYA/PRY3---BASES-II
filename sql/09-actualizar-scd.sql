-- Tarea 5: publicación de las extracciones completas hechas por Actualizacion.dtsx.
-- SCD1: sobreescribir atributos. SCD2: cerrar la versión anterior e insertar otra.
USE BikeStoresDW;
GO
SET QUOTED_IDENTIFIER ON;
SET ANSI_NULLS ON;
SET ANSI_PADDING ON;
SET ANSI_WARNINGS ON;
SET ARITHABORT ON;
SET CONCAT_NULL_YIELDS_NULL ON;
SET NUMERIC_ROUNDABORT OFF;
GO
IF OBJECT_ID(N'etl.ControlActualizacion') IS NULL
CREATE TABLE etl.ControlActualizacion (
    ID int NOT NULL PRIMARY KEY CHECK (ID = 1),
    FechaCaptura date NOT NULL, CapturadoEn datetime2(7) NOT NULL, Publicada bit NOT NULL
);
GO
CREATE OR ALTER PROCEDURE etl.usp_IniciarActualizacion
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @Resultado int;
    -- El mismo recurso de la carga inicial: ambos paquetes comparten las tablas etl.
    EXEC @Resultado = sys.sp_getapplock @Resource = N'BikeStoresDW.CargaInicial',
        @LockMode = N'Exclusive', @LockOwner = N'Session', @LockTimeout = 0;
    IF @Resultado < 0 THROW 51500, N'Otra carga está en ejecución.', 1;
    IF NOT EXISTS (SELECT 1 FROM etl.ControlInicial WHERE Publicada = 1)
        THROW 51501, N'Primero debe completarse la carga inicial.', 1;
    BEGIN TRANSACTION;
    TRUNCATE TABLE etl.Clientes;
    TRUNCATE TABLE etl.Productos;
    TRUNCATE TABLE etl.Tiendas;
    TRUNCATE TABLE etl.Empleados;
    TRUNCATE TABLE etl.Fechas;
    TRUNCATE TABLE etl.Ordenes;
    TRUNCATE TABLE etl.Lineas;
    TRUNCATE TABLE etl.Inventario;
    DELETE FROM etl.ControlActualizacion;
    INSERT etl.ControlActualizacion VALUES
        (1, CONVERT(date, DATEADD(hour,-6,SYSUTCDATETIME())), SYSUTCDATETIME(), 0);
    COMMIT TRANSACTION;
END;
GO
CREATE OR ALTER PROCEDURE etl.usp_VerificarActualizacion
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Fecha date = (SELECT FechaCaptura FROM etl.ControlActualizacion WHERE Publicada = 1);
    IF @Fecha IS NULL THROW 51502, N'No hay actualización publicada.', 1;
    EXEC etl.usp_VerificarCargaInicial @FechaCaptura = @Fecha;
    IF EXISTS (
        SELECT 1 FROM dw.FactInventario f
        JOIN dw.DimProducto p ON p.ProductoID = f.ProductoID AND p.EsActual = 1
        WHERE f.FechaKey = CONVERT(int,CONVERT(char(8),@Fecha,112)) AND f.ProductoKey <> p.ProductoKey)
        THROW 51503, N'La captura actual no apunta a la versión actual del producto.', 1;
    IF EXISTS (SELECT 1 FROM dw.DimCliente a JOIN dw.DimCliente b
        ON a.ClienteID=b.ClienteID AND a.ClienteKey<b.ClienteKey
        AND a.VigenteDesde<b.VigenteHasta AND b.VigenteDesde<a.VigenteHasta)
       OR EXISTS (SELECT 1 FROM dw.DimProducto a JOIN dw.DimProducto b
        ON a.ProductoID=b.ProductoID AND a.ProductoKey<b.ProductoKey
        AND a.VigenteDesde<b.VigenteHasta AND b.VigenteDesde<a.VigenteHasta)
        THROW 51504, N'Hay vigencias SCD2 solapadas.', 1;
    SELECT FechaCaptura, CapturadoEn, Publicada FROM etl.ControlActualizacion;
END;
GO
CREATE OR ALTER PROCEDURE etl.usp_PublicarActualizacion
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET ARITHABORT ON;
    SET ANSI_WARNINGS ON;
    SET ANSI_PADDING ON;
    SET CONCAT_NULL_YIELDS_NULL ON;
    SET NUMERIC_ROUNDABORT OFF;
    IF APPLOCK_MODE(N'public',N'BikeStoresDW.CargaInicial',N'Session') <> N'Exclusive'
        THROW 51505, N'Publicar desde la sesión que inició la extracción SSIS.', 1;
    DECLARE @Momento datetime2(7), @Fecha date;
    SELECT @Momento=CapturadoEn, @Fecha=FechaCaptura FROM etl.ControlActualizacion WHERE Publicada=0;
    IF @Momento IS NULL THROW 51506, N'No hay actualización pendiente de publicar.', 1;
    IF (SELECT COUNT_BIG(*) FROM etl.Clientes) <> (SELECT COUNT_BIG(*) FROM BikeStores.sales.customers)
       OR (SELECT COUNT_BIG(*) FROM etl.Productos) <> (SELECT COUNT_BIG(*) FROM BikeStores.production.products)
       OR (SELECT COUNT_BIG(*) FROM etl.Tiendas) <> (SELECT COUNT_BIG(*) FROM BikeStores.sales.stores)
       OR (SELECT COUNT_BIG(*) FROM etl.Empleados) <> (SELECT COUNT_BIG(*) FROM BikeStores.sales.staffs)
       OR (SELECT COUNT_BIG(*) FROM etl.Ordenes) <> (SELECT COUNT_BIG(*) FROM BikeStores.sales.orders)
       OR (SELECT COUNT_BIG(*) FROM etl.Lineas) <> (SELECT COUNT_BIG(*) FROM BikeStores.sales.order_items)
       OR (SELECT COUNT_BIG(*) FROM etl.Inventario) <> (SELECT COUNT_BIG(*) FROM BikeStores.production.stocks)
       OR NOT EXISTS(SELECT 1 FROM etl.Fechas)
        THROW 51507, N'La extracción está incompleta. Se conserva el DW anterior.', 1;
    IF EXISTS (SELECT 1 FROM etl.Clientes WHERE ClienteID<=0)
       OR EXISTS (SELECT 1 FROM etl.Productos WHERE ProductoID<=0)
        THROW 51511, N'Los identificadores de origen deben ser positivos; el cliente 0 es técnico.', 1;
    -- Las bajas físicas necesitan una política explícita; no borrar silenciosamente historia.
    IF EXISTS (SELECT ClienteID FROM dw.DimCliente WHERE ClienteID>0 EXCEPT SELECT ClienteID FROM etl.Clientes)
       OR EXISTS (SELECT ProductoID FROM dw.DimProducto EXCEPT SELECT ProductoID FROM etl.Productos)
       OR EXISTS (SELECT TiendaID FROM dw.DimTienda EXCEPT SELECT TiendaID FROM etl.Tiendas)
       OR EXISTS (SELECT EmpleadoID FROM dw.DimEmpleado EXCEPT SELECT EmpleadoID FROM etl.Empleados)
       OR EXISTS (SELECT OrdenID FROM dw.DimOrden EXCEPT SELECT OrdenID FROM etl.Ordenes)
       OR EXISTS (SELECT o.OrdenID,f.NumeroLinea FROM dw.FactVenta f JOIN dw.DimOrden o ON o.OrdenKey=f.OrdenKey
                  EXCEPT SELECT OrdenID,NumeroLinea FROM etl.Lineas)
        THROW 51508, N'Hay eliminaciones físicas en el origen. Esta carga conserva historia y requiere revisar esas bajas.', 1;
    IF EXISTS (SELECT 1 FROM dw.DimCliente WHERE EsActual=1 AND VigenteDesde>=@Momento)
       OR EXISTS (SELECT 1 FROM dw.DimProducto WHERE EsActual=1 AND VigenteDesde>=@Momento)
        THROW 51509, N'La hora de extracción debe ser posterior a las versiones existentes.', 1;
    IF EXISTS (SELECT ClienteID FROM dw.DimCliente EXCEPT SELECT ClienteID FROM dw.DimCliente WHERE EsActual=1)
       OR EXISTS (SELECT ProductoID FROM dw.DimProducto EXCEPT SELECT ProductoID FROM dw.DimProducto WHERE EsActual=1)
        THROW 51510, N'Hay dimensiones sin versión actual. Revisar antes de actualizar.', 1;

    BEGIN TRY
        BEGIN TRANSACTION;
        -- 1. Calendario y dimensiones SCD1: conservar sus claves sustitutas.
        UPDATE d SET Anio=s.Anio,Mes=s.Mes,Dia=s.Dia,Trimestre=s.Trimestre,NombreMes=s.NombreMes
        FROM dw.DimFecha d JOIN etl.Fechas s ON s.FechaKey=d.FechaKey;
        INSERT dw.DimFecha SELECT s.* FROM etl.Fechas s
        WHERE NOT EXISTS (SELECT 1 FROM dw.DimFecha d WHERE d.FechaKey=s.FechaKey);
        UPDATE d SET NombreTienda=s.NombreTienda,Telefono=s.Telefono,Email=s.Email,Direccion=s.Direccion,
            Ciudad=s.Ciudad,Estado=s.Estado,CodigoPostal=s.CodigoPostal
        FROM dw.DimTienda d JOIN etl.Tiendas s ON s.TiendaID=d.TiendaID;
        INSERT dw.DimTienda (TiendaID,NombreTienda,Telefono,Email,Direccion,Ciudad,Estado,CodigoPostal)
        SELECT s.* FROM etl.Tiendas s WHERE NOT EXISTS (SELECT 1 FROM dw.DimTienda d WHERE d.TiendaID=s.TiendaID);
        UPDATE d SET NombreCompleto=s.NombreCompleto,Email=s.Email,Telefono=s.Telefono,Activo=s.Activo,
            TiendaIDOrigen=s.TiendaIDOrigen,GerenteIDOrigen=s.GerenteIDOrigen
        FROM dw.DimEmpleado d JOIN etl.Empleados s ON s.EmpleadoID=d.EmpleadoID;
        INSERT dw.DimEmpleado (EmpleadoID,NombreCompleto,Email,Telefono,Activo,TiendaIDOrigen,GerenteIDOrigen)
        SELECT s.* FROM etl.Empleados s WHERE NOT EXISTS (SELECT 1 FROM dw.DimEmpleado d WHERE d.EmpleadoID=s.EmpleadoID);
        UPDATE d SET EstadoCodigo=s.EstadoCodigo FROM dw.DimOrden d JOIN etl.Ordenes s ON s.OrdenID=d.OrdenID;
        INSERT dw.DimOrden (OrdenID,EstadoCodigo) SELECT s.OrdenID,s.EstadoCodigo FROM etl.Ordenes s
        WHERE NOT EXISTS (SELECT 1 FROM dw.DimOrden d WHERE d.OrdenID=s.OrdenID);

        -- 2. Cliente SCD2: EXCEPT distingue NULL; varbinary detecta mayúsculas y espacios.
        SELECT d.ClienteKey INTO #ClientesCambiados
        FROM dw.DimCliente d JOIN etl.Clientes s ON s.ClienteID=d.ClienteID
        WHERE d.EsActual=1 AND EXISTS (
            SELECT CONVERT(varbinary(max),d.NombreCompleto),CONVERT(varbinary(max),d.Email),
                CONVERT(varbinary(max),d.Telefono),CONVERT(varbinary(max),d.Direccion),
                CONVERT(varbinary(max),d.Ciudad),CONVERT(varbinary(max),d.Estado),CONVERT(varbinary(max),d.CodigoPostal)
            EXCEPT SELECT CONVERT(varbinary(max),s.NombreCompleto),CONVERT(varbinary(max),s.Email),
                CONVERT(varbinary(max),s.Telefono),CONVERT(varbinary(max),s.Direccion),
                CONVERT(varbinary(max),s.Ciudad),CONVERT(varbinary(max),s.Estado),CONVERT(varbinary(max),s.CodigoPostal));
        UPDATE d SET EsActual=0,VigenteHasta=@Momento FROM dw.DimCliente d
        JOIN #ClientesCambiados c ON c.ClienteKey=d.ClienteKey;
        INSERT dw.DimCliente (ClienteID,NombreCompleto,Email,Telefono,Direccion,Ciudad,Estado,CodigoPostal,VigenteDesde)
        SELECT s.ClienteID,s.NombreCompleto,s.Email,s.Telefono,s.Direccion,s.Ciudad,s.Estado,s.CodigoPostal,@Momento
        FROM etl.Clientes s WHERE NOT EXISTS (SELECT 1 FROM dw.DimCliente d WHERE d.ClienteID=s.ClienteID AND d.EsActual=1);

        -- 3. Producto SCD2: cerrar solo si cambió algún atributo, insertar una versión nueva.
        SELECT d.ProductoKey INTO #ProductosCambiados
        FROM dw.DimProducto d JOIN etl.Productos s ON s.ProductoID=d.ProductoID
        WHERE d.EsActual=1 AND EXISTS (
            SELECT CONVERT(varbinary(max),d.NombreProducto),d.MarcaID,CONVERT(varbinary(max),d.Marca),
                d.CategoriaID,CONVERT(varbinary(max),d.Categoria),d.AnioModelo,d.PrecioLista
            EXCEPT SELECT CONVERT(varbinary(max),s.NombreProducto),s.MarcaID,CONVERT(varbinary(max),s.Marca),
                s.CategoriaID,CONVERT(varbinary(max),s.Categoria),s.AnioModelo,s.PrecioLista);
        UPDATE d SET EsActual=0,VigenteHasta=@Momento FROM dw.DimProducto d
        JOIN #ProductosCambiados c ON c.ProductoKey=d.ProductoKey;
        INSERT dw.DimProducto (ProductoID,NombreProducto,MarcaID,Marca,CategoriaID,Categoria,AnioModelo,PrecioLista,VigenteDesde)
        SELECT s.ProductoID,s.NombreProducto,s.MarcaID,s.Marca,s.CategoriaID,s.Categoria,s.AnioModelo,s.PrecioLista,@Momento
        FROM etl.Productos s WHERE NOT EXISTS (SELECT 1 FROM dw.DimProducto d WHERE d.ProductoID=s.ProductoID AND d.EsActual=1);

        -- 4. Resolver versiones para ventas nuevas o referencias corregidas.
        -- Día pasado: inicio del día de Costa Rica. Hoy/futuro: versión conocida al extraer.
        -- Si el día precede a toda versión observada, usar la primera conocida, sin inventar historia.
        SELECT d.OrdenKey,l.NumeroLinea,l.ProductoID,COALESCE(o.ClienteID,0) AS ClienteID,
            COALESCE(p.ProductoKey,p0.ProductoKey) AS ProductoKey,
            CASE WHEN o.ClienteID IS NULL THEN 0 ELSE COALESCE(c.ClienteKey,c0.ClienteKey) END AS ClienteKey,
            e.EmpleadoKey,t.TiendaKey,CONVERT(int,CONVERT(char(8),o.FechaOrden,112)) AS FechaOrdenKey,
            CONVERT(int,CONVERT(char(8),o.FechaRequerida,112)) AS FechaRequeridaKey,
            CONVERT(int,CONVERT(char(8),o.FechaEnvio,112)) AS FechaEnvioKey,
            l.Cantidad,l.PrecioUnitario,l.TasaDescuento
        INTO #VentasResueltas
        FROM etl.Lineas l JOIN etl.Ordenes o ON o.OrdenID=l.OrdenID
        JOIN dw.DimOrden d ON d.OrdenID=o.OrdenID
        JOIN dw.DimEmpleado e ON e.EmpleadoID=o.EmpleadoID
        JOIN dw.DimTienda t ON t.TiendaID=o.TiendaID
        CROSS APPLY (SELECT CASE WHEN o.FechaOrden<@Fecha
            THEN DATEADD(hour,6,CONVERT(datetime2(7),o.FechaOrden)) ELSE @Momento END AS Instante) r
        OUTER APPLY (SELECT TOP(1) ProductoKey FROM dw.DimProducto
            WHERE ProductoID=l.ProductoID AND VigenteDesde<=r.Instante AND VigenteHasta>r.Instante
            ORDER BY VigenteDesde DESC) p
        OUTER APPLY (SELECT TOP(1) ProductoKey FROM dw.DimProducto WHERE ProductoID=l.ProductoID ORDER BY VigenteDesde) p0
        OUTER APPLY (SELECT TOP(1) ClienteKey FROM dw.DimCliente
            WHERE ClienteID=o.ClienteID AND VigenteDesde<=r.Instante AND VigenteHasta>r.Instante
            ORDER BY VigenteDesde DESC) c
        OUTER APPLY (SELECT TOP(1) ClienteKey FROM dw.DimCliente WHERE ClienteID=o.ClienteID ORDER BY VigenteDesde) c0;
        UPDATE f SET
            ProductoKey=CASE WHEN p.ProductoID=s.ProductoID AND f.FechaOrdenKey=s.FechaOrdenKey THEN f.ProductoKey ELSE s.ProductoKey END,
            ClienteKey=CASE WHEN c.ClienteID=s.ClienteID AND f.FechaOrdenKey=s.FechaOrdenKey THEN f.ClienteKey ELSE s.ClienteKey END,
            EmpleadoKey=s.EmpleadoKey,TiendaKey=s.TiendaKey,FechaOrdenKey=s.FechaOrdenKey,
            FechaRequeridaKey=s.FechaRequeridaKey,FechaEnvioKey=s.FechaEnvioKey,
            Cantidad=s.Cantidad,PrecioUnitario=s.PrecioUnitario,TasaDescuento=s.TasaDescuento
        FROM dw.FactVenta f JOIN #VentasResueltas s ON s.OrdenKey=f.OrdenKey AND s.NumeroLinea=f.NumeroLinea
        JOIN dw.DimProducto p ON p.ProductoKey=f.ProductoKey JOIN dw.DimCliente c ON c.ClienteKey=f.ClienteKey;
        INSERT dw.FactVenta (OrdenKey,NumeroLinea,ProductoKey,ClienteKey,EmpleadoKey,TiendaKey,
            FechaOrdenKey,FechaRequeridaKey,FechaEnvioKey,Cantidad,PrecioUnitario,TasaDescuento)
        SELECT s.OrdenKey,s.NumeroLinea,s.ProductoKey,s.ClienteKey,s.EmpleadoKey,s.TiendaKey,
            s.FechaOrdenKey,s.FechaRequeridaKey,s.FechaEnvioKey,s.Cantidad,s.PrecioUnitario,s.TasaDescuento
        FROM #VentasResueltas s WHERE NOT EXISTS (SELECT 1 FROM dw.FactVenta f WHERE f.OrdenKey=s.OrdenKey AND f.NumeroLinea=s.NumeroLinea);

        -- 5. Captura actual: actualizar la misma fila diaria; conservar todos los días previos.
        DECLARE @FechaKey int=CONVERT(int,CONVERT(char(8),@Fecha,112));
        UPDATE f SET ProductoKey=p.ProductoKey,Cantidad=s.Cantidad,CapturadoEn=@Momento
        FROM dw.FactInventario f JOIN dw.DimTienda t ON t.TiendaKey=f.TiendaKey
        JOIN etl.Inventario s ON s.TiendaID=t.TiendaID AND s.ProductoID=f.ProductoID
        JOIN dw.DimProducto p ON p.ProductoID=s.ProductoID AND p.EsActual=1 WHERE f.FechaKey=@FechaKey;
        INSERT dw.FactInventario (FechaKey,TiendaKey,ProductoID,ProductoKey,Cantidad,CapturadoEn)
        SELECT @FechaKey,t.TiendaKey,s.ProductoID,p.ProductoKey,s.Cantidad,@Momento
        FROM etl.Inventario s JOIN dw.DimTienda t ON t.TiendaID=s.TiendaID
        JOIN dw.DimProducto p ON p.ProductoID=s.ProductoID AND p.EsActual=1
        WHERE NOT EXISTS (SELECT 1 FROM dw.FactInventario f WHERE f.FechaKey=@FechaKey AND f.TiendaKey=t.TiendaKey AND f.ProductoID=s.ProductoID);
        UPDATE etl.ControlActualizacion SET Publicada=1;
        EXEC etl.usp_VerificarActualizacion;
        IF OBJECT_ID(N'etl.usp_ConfirmarPublicacion',N'P') IS NOT NULL
            EXEC etl.usp_ConfirmarPublicacion @TipoCarga=N'Actualizacion',@FechaCaptura=@Fecha;
        COMMIT TRANSACTION;
        EXEC sys.sp_releaseapplock @Resource=N'BikeStoresDW.CargaInicial',@LockOwner=N'Session';
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO
PRINT N'Actualizaciones SCD1/SCD2 instaladas. Ejecutar Actualizacion.dtsx para extraer y publicar.';
