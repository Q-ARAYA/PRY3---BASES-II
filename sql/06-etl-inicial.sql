-- Tarea 4. Preparación y publicación de la carga inicial ejecutada desde SSIS.
-- Las extracciones y la transformación de nombres se hacen en los flujos del .dtsx.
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
IF SCHEMA_ID(N'etl') IS NULL EXEC(N'CREATE SCHEMA etl AUTHORIZATION dbo');
GO
-- Las tablas de preparación no tienen claves sustitutas ni columnas calculadas.
IF OBJECT_ID(N'etl.Clientes') IS NULL
SELECT TOP (0) ClienteID, NombreCompleto, Email, Telefono, Direccion, Ciudad, Estado, CodigoPostal
INTO etl.Clientes FROM dw.DimCliente;
IF OBJECT_ID(N'etl.Productos') IS NULL
SELECT TOP (0) ProductoID, NombreProducto, MarcaID, Marca, CategoriaID, Categoria, AnioModelo, PrecioLista
INTO etl.Productos FROM dw.DimProducto;
IF OBJECT_ID(N'etl.Tiendas') IS NULL
SELECT TOP (0) TiendaID, NombreTienda, Telefono, Email, Direccion, Ciudad, Estado, CodigoPostal
INTO etl.Tiendas FROM dw.DimTienda;
IF OBJECT_ID(N'etl.Empleados') IS NULL
SELECT TOP (0) EmpleadoID, NombreCompleto, Email, Telefono, Activo, TiendaIDOrigen, GerenteIDOrigen
INTO etl.Empleados FROM dw.DimEmpleado;
IF OBJECT_ID(N'etl.Fechas') IS NULL
SELECT TOP (0) FechaKey, Fecha, Anio, Mes, Dia, Trimestre, NombreMes
INTO etl.Fechas FROM dw.DimFecha;
IF OBJECT_ID(N'etl.Ordenes') IS NULL
CREATE TABLE etl.Ordenes (
    OrdenID int NOT NULL, EstadoCodigo tinyint NOT NULL, ClienteID int NULL,
    TiendaID int NOT NULL, EmpleadoID int NOT NULL,
    FechaOrden date NOT NULL, FechaRequerida date NOT NULL, FechaEnvio date NULL
);
IF OBJECT_ID(N'etl.Lineas') IS NULL
CREATE TABLE etl.Lineas (
    OrdenID int NOT NULL, NumeroLinea int NOT NULL, ProductoID int NOT NULL,
    Cantidad int NOT NULL, PrecioUnitario decimal(10,2) NOT NULL, TasaDescuento decimal(4,2) NOT NULL
);
IF OBJECT_ID(N'etl.Inventario') IS NULL
CREATE TABLE etl.Inventario (TiendaID int NOT NULL, ProductoID int NOT NULL, Cantidad int NULL);
IF OBJECT_ID(N'etl.ControlInicial') IS NULL
CREATE TABLE etl.ControlInicial (
    ID int NOT NULL PRIMARY KEY CHECK (ID = 1),
    FechaCaptura date NOT NULL, CapturadoEn datetime2(7) NOT NULL, Publicada bit NOT NULL
);
IF OBJECT_ID(N'etl.ControlActualizacion') IS NULL
CREATE TABLE etl.ControlActualizacion (
    ID int NOT NULL PRIMARY KEY CHECK (ID = 1),
    FechaCaptura date NOT NULL, CapturadoEn datetime2(7) NOT NULL, Publicada bit NOT NULL
);
GO
CREATE OR ALTER PROCEDURE etl.usp_IniciarCargaInicial
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    -- El connection manager Destino conserva la misma sesión durante el paquete.
    DECLARE @Resultado int;
    EXEC @Resultado = sys.sp_getapplock @Resource = N'BikeStoresDW.CargaInicial',
        @LockMode = N'Exclusive', @LockOwner = N'Session', @LockTimeout = 0;
    IF @Resultado < 0 THROW 51300, N'Otra carga inicial está en ejecución.', 1;
    IF EXISTS (SELECT 1 FROM dw.FactVenta) OR EXISTS (SELECT 1 FROM dw.FactInventario)
       OR EXISTS (SELECT 1 FROM dw.DimCliente WHERE ClienteKey <> 0)
       OR EXISTS (SELECT 1 FROM dw.DimProducto) OR EXISTS (SELECT 1 FROM dw.DimTienda)
       OR EXISTS (SELECT 1 FROM dw.DimEmpleado) OR EXISTS (SELECT 1 FROM dw.DimOrden)
       OR EXISTS (SELECT 1 FROM dw.DimFecha)
        THROW 51301, N'El DW ya tiene datos. La carga inicial no se repite ni borra datos; las actualizaciones serán otra tarea.', 1;
    BEGIN TRANSACTION;
    TRUNCATE TABLE etl.Clientes;
    TRUNCATE TABLE etl.Productos;
    TRUNCATE TABLE etl.Tiendas;
    TRUNCATE TABLE etl.Empleados;
    TRUNCATE TABLE etl.Fechas;
    TRUNCATE TABLE etl.Ordenes;
    TRUNCATE TABLE etl.Lineas;
    TRUNCATE TABLE etl.Inventario;
    DELETE FROM etl.ControlInicial;
    -- Costa Rica es UTC-6. La fecha queda fijada al comenzar, incluso si cruza medianoche.
    INSERT etl.ControlInicial VALUES
        (1, CONVERT(date, DATEADD(hour, -6, SYSUTCDATETIME())), SYSUTCDATETIME(), 0);
    COMMIT TRANSACTION;
END;
GO
CREATE OR ALTER PROCEDURE etl.usp_VerificarCargaInicial
    @FechaCaptura date = NULL
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM etl.ControlInicial WHERE Publicada = 1)
        THROW 51302, N'No hay una carga inicial publicada.', 1;
    -- Compatibilidad del comando verificar-carga: consultar el último lote publicado.
    IF @FechaCaptura IS NULL
        SELECT @FechaCaptura=FechaCaptura FROM etl.ControlActualizacion WHERE Publicada=1;
    IF @FechaCaptura IS NULL
        SELECT @FechaCaptura=FechaCaptura FROM etl.ControlInicial WHERE Publicada=1;
    DECLARE @Conteos TABLE (Tabla nvarchar(30), Origen bigint, Destino bigint);
    INSERT @Conteos VALUES
        (N'Clientes', (SELECT COUNT_BIG(*) FROM BikeStores.sales.customers),
                     (SELECT COUNT_BIG(*) FROM dw.DimCliente WHERE ClienteID > 0 AND EsActual = 1)),
        (N'Productos', (SELECT COUNT_BIG(*) FROM BikeStores.production.products),
                      (SELECT COUNT_BIG(*) FROM dw.DimProducto WHERE EsActual = 1)),
        (N'Tiendas', (SELECT COUNT_BIG(*) FROM BikeStores.sales.stores), (SELECT COUNT_BIG(*) FROM dw.DimTienda)),
        (N'Empleados', (SELECT COUNT_BIG(*) FROM BikeStores.sales.staffs), (SELECT COUNT_BIG(*) FROM dw.DimEmpleado)),
        (N'Ordenes', (SELECT COUNT_BIG(*) FROM BikeStores.sales.orders), (SELECT COUNT_BIG(*) FROM dw.DimOrden)),
        (N'Lineas', (SELECT COUNT_BIG(*) FROM BikeStores.sales.order_items), (SELECT COUNT_BIG(*) FROM dw.FactVenta)),
        (N'Inventario', (SELECT COUNT_BIG(*) FROM BikeStores.production.stocks),
            (SELECT COUNT_BIG(*) FROM dw.FactInventario f
             WHERE f.FechaKey = CONVERT(int, CONVERT(char(8), @FechaCaptura, 112))));
    SELECT * FROM @Conteos;
    IF EXISTS (SELECT 1 FROM @Conteos WHERE Origen <> Destino)
        THROW 51303, N'Los conteos del DW no coinciden con el origen.', 1;
    -- Comparación por línea: se comprueba cada referencia, fecha y valor, no solo la suma.
    IF EXISTS (
        SELECT 1 FROM BikeStores.sales.order_items l
        JOIN BikeStores.sales.orders o ON o.order_id = l.order_id
        LEFT JOIN dw.DimOrden d ON d.OrdenID = o.order_id
        LEFT JOIN dw.FactVenta f ON f.OrdenKey = d.OrdenKey AND f.NumeroLinea = l.item_id
        LEFT JOIN dw.DimCliente c ON c.ClienteKey = f.ClienteKey
        LEFT JOIN dw.DimProducto p ON p.ProductoKey = f.ProductoKey
        LEFT JOIN dw.DimEmpleado e ON e.EmpleadoKey = f.EmpleadoKey
        LEFT JOIN dw.DimTienda t ON t.TiendaKey = f.TiendaKey
        WHERE f.VentaKey IS NULL OR p.ProductoID <> l.product_id OR e.EmpleadoID <> o.staff_id
           OR t.TiendaID <> o.store_id OR c.ClienteID <> COALESCE(o.customer_id, 0)
           OR f.FechaOrdenKey <> CONVERT(int, CONVERT(char(8), o.order_date, 112))
           OR f.FechaRequeridaKey <> CONVERT(int, CONVERT(char(8), o.required_date, 112))
           OR COALESCE(f.FechaEnvioKey, 0) <> COALESCE(CONVERT(int, CONVERT(char(8), o.shipped_date, 112)), 0)
           OR f.Cantidad <> l.quantity OR f.PrecioUnitario <> l.list_price OR f.TasaDescuento <> l.discount)
        THROW 51304, N'Hay líneas con valores o referencias diferentes al origen.', 1;
    IF EXISTS (SELECT 1 FROM BikeStores.sales.customers s
        LEFT JOIN dw.DimCliente d ON d.ClienteID = s.customer_id AND d.EsActual = 1
        WHERE d.ClienteKey IS NULL OR d.NombreCompleto <>
            CONVERT(nvarchar(511), LTRIM(RTRIM(s.first_name)) + N' ' + LTRIM(RTRIM(s.last_name))))
        THROW 51305, N'La transformación de nombre completo de clientes no coincide.', 1;
    IF EXISTS (SELECT 1 FROM BikeStores.sales.staffs s
        LEFT JOIN dw.DimEmpleado d ON d.EmpleadoID = s.staff_id
        WHERE d.EmpleadoKey IS NULL OR d.NombreCompleto <>
            CONVERT(nvarchar(101), LTRIM(RTRIM(s.first_name)) + N' ' + LTRIM(RTRIM(s.last_name))))
        THROW 51306, N'La transformación de nombre completo de empleados no coincide.', 1;
    IF EXISTS (SELECT 1 FROM BikeStores.production.stocks s
        CROSS APPLY (SELECT @FechaCaptura AS FechaCaptura) c
        LEFT JOIN dw.DimTienda t ON t.TiendaID = s.store_id
        LEFT JOIN dw.FactInventario f ON f.TiendaKey = t.TiendaKey AND f.ProductoID = s.product_id
            AND f.FechaKey = CONVERT(int, CONVERT(char(8), c.FechaCaptura, 112))
        WHERE f.ProductoKey IS NULL OR s.quantity IS NULL OR f.Cantidad <> s.quantity)
        THROW 51307, N'El inventario capturado no coincide con el origen.', 1;
    IF (SELECT SUM(ImporteBruto) FROM dw.FactVenta) <>
       (SELECT SUM(CONVERT(decimal(19,4), quantity * list_price)) FROM BikeStores.sales.order_items)
       OR (SELECT SUM(ImporteDescuento) FROM dw.FactVenta) <>
       (SELECT SUM(CONVERT(decimal(19,4), quantity * list_price * discount)) FROM BikeStores.sales.order_items)
       OR (SELECT SUM(ImporteNeto) FROM dw.FactVenta) <>
       (SELECT SUM(CONVERT(decimal(19,4), quantity * list_price * (1-discount))) FROM BikeStores.sales.order_items)
        THROW 51308, N'Los importes calculados no coinciden con el origen.', 1;
    -- EXCEPT compara también NULL de atributos opcionales, a diferencia de <>.
    IF EXISTS (SELECT customer_id, CONVERT(nvarchar(511),LTRIM(RTRIM(first_name))+N' '+LTRIM(RTRIM(last_name))),
            email,phone,street,city,state,zip_code FROM BikeStores.sales.customers
        EXCEPT SELECT ClienteID,NombreCompleto,Email,Telefono,Direccion,Ciudad,Estado,CodigoPostal
            FROM dw.DimCliente WHERE ClienteID>0 AND EsActual=1)
        THROW 51312, N'Los atributos de clientes no coinciden con el origen.', 1;
    IF EXISTS (SELECT p.product_id,p.product_name,p.brand_id,b.brand_name,p.category_id,c.category_name,p.model_year,p.list_price
            FROM BikeStores.production.products p JOIN BikeStores.production.brands b ON b.brand_id=p.brand_id
            JOIN BikeStores.production.categories c ON c.category_id=p.category_id
        EXCEPT SELECT ProductoID,NombreProducto,MarcaID,Marca,CategoriaID,Categoria,AnioModelo,PrecioLista
            FROM dw.DimProducto WHERE EsActual=1)
        THROW 51313, N'Producto, marca o categoría no coinciden con el origen.', 1;
    IF EXISTS (SELECT staff_id,CONVERT(nvarchar(101),LTRIM(RTRIM(first_name))+N' '+LTRIM(RTRIM(last_name))),
            email,phone,CONVERT(bit,active),store_id,manager_id FROM BikeStores.sales.staffs
        EXCEPT SELECT EmpleadoID,NombreCompleto,Email,Telefono,Activo,TiendaIDOrigen,GerenteIDOrigen FROM dw.DimEmpleado)
        THROW 51314, N'Los atributos de empleados no coinciden con el origen.', 1;
    IF EXISTS (SELECT store_id,store_name,phone,email,street,city,state,zip_code FROM BikeStores.sales.stores
        EXCEPT SELECT TiendaID,NombreTienda,Telefono,Email,Direccion,Ciudad,Estado,CodigoPostal FROM dw.DimTienda)
        THROW 51315, N'Los atributos de tiendas no coinciden con el origen.', 1;
    IF EXISTS (SELECT order_id,order_status FROM BikeStores.sales.orders
        EXCEPT SELECT OrdenID,EstadoCodigo FROM dw.DimOrden)
        THROW 51316, N'Los estados de órdenes no coinciden con el origen.', 1;
    SELECT COUNT_BIG(*) AS Lineas, COUNT(DISTINCT OrdenKey) AS Ordenes, SUM(Cantidad) AS Unidades,
        SUM(ImporteBruto) AS Bruto, SUM(ImporteDescuento) AS Descuento, SUM(ImporteNeto) AS Neto
    FROM dw.FactVenta;
    SELECT @FechaCaptura AS FechaVerificada;
END;
GO
CREATE OR ALTER PROCEDURE etl.usp_PublicarCargaInicial
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET ARITHABORT ON;
    SET ANSI_WARNINGS ON;
    SET ANSI_PADDING ON;
    SET CONCAT_NULL_YIELDS_NULL ON;
    SET NUMERIC_ROUNDABORT OFF;
    IF APPLOCK_MODE(N'public', N'BikeStoresDW.CargaInicial', N'Session') <> N'Exclusive'
        THROW 51309, N'La publicación debe ejecutarse desde la sesión inicial de SSIS.', 1;
    IF NOT EXISTS (SELECT 1 FROM etl.ControlInicial WHERE Publicada = 0)
        THROW 51310, N'No hay preparación pendiente para publicar.', 1;
    IF (SELECT COUNT_BIG(*) FROM etl.Clientes) <> (SELECT COUNT_BIG(*) FROM BikeStores.sales.customers)
       OR (SELECT COUNT_BIG(*) FROM etl.Productos) <> (SELECT COUNT_BIG(*) FROM BikeStores.production.products)
       OR (SELECT COUNT_BIG(*) FROM etl.Tiendas) <> (SELECT COUNT_BIG(*) FROM BikeStores.sales.stores)
       OR (SELECT COUNT_BIG(*) FROM etl.Empleados) <> (SELECT COUNT_BIG(*) FROM BikeStores.sales.staffs)
       OR (SELECT COUNT_BIG(*) FROM etl.Ordenes) <> (SELECT COUNT_BIG(*) FROM BikeStores.sales.orders)
       OR (SELECT COUNT_BIG(*) FROM etl.Lineas) <> (SELECT COUNT_BIG(*) FROM BikeStores.sales.order_items)
       OR (SELECT COUNT_BIG(*) FROM etl.Inventario) <> (SELECT COUNT_BIG(*) FROM BikeStores.production.stocks)
       OR NOT EXISTS (SELECT 1 FROM etl.Fechas)
        THROW 51311, N'La preparación está incompleta. No se publicará una carga parcial.', 1;
    BEGIN TRY
        BEGIN TRANSACTION;
        INSERT dw.DimFecha SELECT * FROM etl.Fechas;
        -- 1900 es el inicio técnico de la primera versión conocida, no historia reconstruida.
        INSERT dw.DimCliente (ClienteID, NombreCompleto, Email, Telefono, Direccion, Ciudad, Estado, CodigoPostal, VigenteDesde)
        SELECT ClienteID, NombreCompleto, Email, Telefono, Direccion, Ciudad, Estado, CodigoPostal, '1900-01-01' FROM etl.Clientes;
        INSERT dw.DimProducto (ProductoID, NombreProducto, MarcaID, Marca, CategoriaID, Categoria, AnioModelo, PrecioLista, VigenteDesde)
        SELECT ProductoID, NombreProducto, MarcaID, Marca, CategoriaID, Categoria, AnioModelo, PrecioLista, '1900-01-01' FROM etl.Productos;
        INSERT dw.DimTienda (TiendaID, NombreTienda, Telefono, Email, Direccion, Ciudad, Estado, CodigoPostal)
        SELECT * FROM etl.Tiendas;
        INSERT dw.DimEmpleado (EmpleadoID, NombreCompleto, Email, Telefono, Activo, TiendaIDOrigen, GerenteIDOrigen)
        SELECT * FROM etl.Empleados;
        INSERT dw.DimOrden (OrdenID, EstadoCodigo) SELECT OrdenID, EstadoCodigo FROM etl.Ordenes;
        INSERT dw.FactVenta (OrdenKey, NumeroLinea, ProductoKey, ClienteKey, EmpleadoKey, TiendaKey,
            FechaOrdenKey, FechaRequeridaKey, FechaEnvioKey, Cantidad, PrecioUnitario, TasaDescuento)
        SELECT d.OrdenKey, l.NumeroLinea, p.ProductoKey,
            CASE WHEN o.ClienteID IS NULL THEN 0 ELSE c.ClienteKey END, e.EmpleadoKey, t.TiendaKey,
            CONVERT(int, CONVERT(char(8), o.FechaOrden, 112)), CONVERT(int, CONVERT(char(8), o.FechaRequerida, 112)),
            CONVERT(int, CONVERT(char(8), o.FechaEnvio, 112)), l.Cantidad, l.PrecioUnitario, l.TasaDescuento
        FROM etl.Lineas l JOIN etl.Ordenes o ON o.OrdenID = l.OrdenID
        JOIN dw.DimOrden d ON d.OrdenID = o.OrdenID
        JOIN dw.DimProducto p ON p.ProductoID = l.ProductoID AND p.EsActual = 1
        LEFT JOIN dw.DimCliente c ON c.ClienteID = o.ClienteID AND c.EsActual = 1
        JOIN dw.DimEmpleado e ON e.EmpleadoID = o.EmpleadoID
        JOIN dw.DimTienda t ON t.TiendaID = o.TiendaID;
        INSERT dw.FactInventario (FechaKey, TiendaKey, ProductoID, ProductoKey, Cantidad, CapturadoEn)
        SELECT CONVERT(int, CONVERT(char(8), c.FechaCaptura, 112)), t.TiendaKey,
            i.ProductoID, p.ProductoKey, i.Cantidad, c.CapturadoEn
        FROM etl.Inventario i JOIN dw.DimTienda t ON t.TiendaID = i.TiendaID
        JOIN dw.DimProducto p ON p.ProductoID = i.ProductoID AND p.EsActual = 1
        CROSS JOIN etl.ControlInicial c;
        UPDATE etl.ControlInicial SET Publicada = 1;
        -- Si una referencia se perdió en un JOIN o cambió el origen, todo se revierte.
        EXEC etl.usp_VerificarCargaInicial;
        IF OBJECT_ID(N'etl.usp_ConfirmarPublicacion',N'P') IS NOT NULL
        BEGIN
            DECLARE @FechaConfirmada date=(SELECT FechaCaptura FROM etl.ControlInicial);
            EXEC etl.usp_ConfirmarPublicacion @TipoCarga=N'Inicial',@FechaCaptura=@FechaConfirmada;
        END;
        COMMIT TRANSACTION;
        EXEC sys.sp_releaseapplock @Resource = N'BikeStoresDW.CargaInicial', @LockOwner = N'Session';
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO
PRINT N'Preparación ETL instalada. Ejecutar el paquete SSIS para extraer y cargar los datos.';
