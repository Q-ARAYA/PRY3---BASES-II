-- Tarea 3: estructura dimensional. No carga datos del origen ni reemplaza tablas.
USE BikeStoresDW;
GO
-- Opciones requeridas por índices filtrados y columnas calculadas persistidas.
SET QUOTED_IDENTIFIER ON;
SET ANSI_NULLS ON;
SET ANSI_PADDING ON;
SET ANSI_WARNINGS ON;
SET ARITHABORT ON;
SET CONCAT_NULL_YIELDS_NULL ON;
SET NUMERIC_ROUNDABORT OFF;
GO
SET NOCOUNT ON;
SET XACT_ABORT ON;
BEGIN TRANSACTION;
IF SCHEMA_ID(N'dw') IS NULL EXEC(N'CREATE SCHEMA dw AUTHORIZATION dbo');

-- Fecha se reutiliza con los roles de orden, requerida, envío y captura.
IF OBJECT_ID(N'dw.DimFecha', N'U') IS NULL
CREATE TABLE dw.DimFecha (
    FechaKey int NOT NULL CONSTRAINT PK_DimFecha PRIMARY KEY,
    Fecha date NOT NULL CONSTRAINT UQ_DimFecha_Fecha UNIQUE,
    Anio smallint NOT NULL,
    Mes tinyint NOT NULL,
    Dia tinyint NOT NULL,
    Trimestre tinyint NOT NULL,
    NombreMes nvarchar(10) NOT NULL,
    CONSTRAINT CK_DimFecha_Calendario CHECK (
        FechaKey = YEAR(Fecha) * 10000 + MONTH(Fecha) * 100 + DAY(Fecha)
        AND Anio = YEAR(Fecha) AND Mes = MONTH(Fecha) AND Dia = DAY(Fecha)
        AND Trimestre = DATEPART(QUARTER, Fecha))
);

-- SCD2: una clave sustituta por versión, un solo registro actual por cliente.
-- Intervalo de vigencia: [VigenteDesde, VigenteHasta), sin incluir el extremo final.
IF OBJECT_ID(N'dw.DimCliente', N'U') IS NULL
BEGIN
    CREATE TABLE dw.DimCliente (
        ClienteKey int IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimCliente PRIMARY KEY,
        ClienteID int NOT NULL,
        NombreCompleto nvarchar(511) NOT NULL,
        Email nvarchar(255) NULL,
        Telefono nvarchar(25) NULL,
        Direccion nvarchar(255) NULL,
        Ciudad nvarchar(50) NULL,
        Estado nvarchar(25) NULL,
        CodigoPostal nvarchar(5) NULL,
        VigenteDesde datetime2(7) NOT NULL,
        VigenteHasta datetime2(7) NOT NULL CONSTRAINT DF_DimCliente_Hasta DEFAULT '9999-12-31T23:59:59.9999999',
        EsActual bit NOT NULL CONSTRAINT DF_DimCliente_Actual DEFAULT 1,
        CONSTRAINT UQ_DimCliente_Version UNIQUE (ClienteID, VigenteDesde),
        CONSTRAINT CK_DimCliente_ID CHECK (ClienteID >= 0),
        CONSTRAINT CK_DimCliente_Vigencia CHECK (VigenteDesde < VigenteHasta),
        CONSTRAINT CK_DimCliente_Actual CHECK (
            (EsActual = 1 AND VigenteHasta = '9999-12-31T23:59:59.9999999') OR
            (EsActual = 0 AND VigenteHasta < '9999-12-31T23:59:59.9999999'))
    );
    CREATE UNIQUE INDEX UX_DimCliente_Actual ON dw.DimCliente(ClienteID) WHERE EsActual = 1;
END;

IF OBJECT_ID(N'dw.DimProducto', N'U') IS NULL
BEGIN
    CREATE TABLE dw.DimProducto (
        ProductoKey int IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimProducto PRIMARY KEY,
        ProductoID int NOT NULL,
        NombreProducto nvarchar(255) NOT NULL,
        MarcaID int NOT NULL,
        Marca nvarchar(255) NOT NULL,
        CategoriaID int NOT NULL,
        Categoria nvarchar(255) NOT NULL,
        AnioModelo smallint NOT NULL,
        PrecioLista decimal(10,2) NOT NULL,
        VigenteDesde datetime2(7) NOT NULL,
        VigenteHasta datetime2(7) NOT NULL CONSTRAINT DF_DimProducto_Hasta DEFAULT '9999-12-31T23:59:59.9999999',
        EsActual bit NOT NULL CONSTRAINT DF_DimProducto_Actual DEFAULT 1,
        CONSTRAINT UQ_DimProducto_Version UNIQUE (ProductoID, VigenteDesde),
        -- Permite comprobar en inventario que la versión y el ID pertenecen al mismo producto.
        CONSTRAINT UQ_DimProducto_ClaveID UNIQUE (ProductoKey, ProductoID),
        CONSTRAINT CK_DimProducto_Valores CHECK (ProductoID > 0 AND MarcaID > 0 AND CategoriaID > 0 AND PrecioLista >= 0),
        CONSTRAINT CK_DimProducto_Vigencia CHECK (VigenteDesde < VigenteHasta),
        CONSTRAINT CK_DimProducto_Actual CHECK (
            (EsActual = 1 AND VigenteHasta = '9999-12-31T23:59:59.9999999') OR
            (EsActual = 0 AND VigenteHasta < '9999-12-31T23:59:59.9999999'))
    );
    CREATE UNIQUE INDEX UX_DimProducto_Actual ON dw.DimProducto(ProductoID) WHERE EsActual = 1;
END;

-- SCD1: se actualizan los atributos de estas dimensiones sin crear versiones.
IF OBJECT_ID(N'dw.DimTienda', N'U') IS NULL
CREATE TABLE dw.DimTienda (
    TiendaKey int IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimTienda PRIMARY KEY,
    TiendaID int NOT NULL CONSTRAINT UQ_DimTienda_ID UNIQUE,
    NombreTienda nvarchar(255) NOT NULL,
    Telefono nvarchar(25) NULL,
    Email nvarchar(255) NULL,
    Direccion nvarchar(255) NULL,
    Ciudad nvarchar(255) NULL,
    Estado nvarchar(10) NULL,
    CodigoPostal nvarchar(5) NULL
);

IF OBJECT_ID(N'dw.DimEmpleado', N'U') IS NULL
CREATE TABLE dw.DimEmpleado (
    EmpleadoKey int IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimEmpleado PRIMARY KEY,
    EmpleadoID int NOT NULL CONSTRAINT UQ_DimEmpleado_ID UNIQUE,
    NombreCompleto nvarchar(101) NOT NULL,
    Email nvarchar(255) NOT NULL,
    Telefono nvarchar(25) NULL,
    Activo bit NOT NULL,
    TiendaIDOrigen int NOT NULL,
    GerenteIDOrigen int NULL
);

IF OBJECT_ID(N'dw.DimOrden', N'U') IS NULL
CREATE TABLE dw.DimOrden (
    OrdenKey int IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimOrden PRIMARY KEY,
    OrdenID int NOT NULL CONSTRAINT UQ_DimOrden_ID UNIQUE,
    EstadoCodigo tinyint NOT NULL,
    Estado AS (CASE EstadoCodigo WHEN 1 THEN N'Pendiente' WHEN 2 THEN N'Procesando'
        WHEN 3 THEN N'Rechazada' WHEN 4 THEN N'Completada' END) PERSISTED,
    CONSTRAINT CK_DimOrden_Estado CHECK (EstadoCodigo BETWEEN 1 AND 4)
);

-- Único miembro técnico inicial: permite representar órdenes sin cliente en el origen.
IF NOT EXISTS (SELECT 1 FROM dw.DimCliente WHERE ClienteKey = 0)
BEGIN
    SET IDENTITY_INSERT dw.DimCliente ON;
    INSERT dw.DimCliente (ClienteKey, ClienteID, NombreCompleto, VigenteDesde)
    VALUES (0, 0, N'Sin cliente identificado', '1900-01-01');
    SET IDENTITY_INSERT dw.DimCliente OFF;
END;

-- Grano: una línea de una orden. No sumar líneas para contar órdenes.
IF OBJECT_ID(N'dw.FactVenta', N'U') IS NULL
BEGIN
    CREATE TABLE dw.FactVenta (
        VentaKey bigint IDENTITY(1,1) NOT NULL CONSTRAINT PK_FactVenta PRIMARY KEY,
        OrdenKey int NOT NULL,
        NumeroLinea int NOT NULL,
        ProductoKey int NOT NULL,
        ClienteKey int NOT NULL CONSTRAINT DF_FactVenta_Cliente DEFAULT 0,
        EmpleadoKey int NOT NULL,
        TiendaKey int NOT NULL,
        FechaOrdenKey int NOT NULL,
        FechaRequeridaKey int NOT NULL,
        FechaEnvioKey int NULL,
        Cantidad int NOT NULL,
        PrecioUnitario decimal(10,2) NOT NULL,
        TasaDescuento decimal(4,2) NOT NULL,
        ImporteBruto AS CONVERT(decimal(19,4), Cantidad * PrecioUnitario) PERSISTED,
        ImporteDescuento AS CONVERT(decimal(19,4), Cantidad * PrecioUnitario * TasaDescuento) PERSISTED,
        ImporteNeto AS CONVERT(decimal(19,4), Cantidad * PrecioUnitario * (1 - TasaDescuento)) PERSISTED,
        CargadoEn datetime2(7) NOT NULL CONSTRAINT DF_FactVenta_Carga DEFAULT SYSUTCDATETIME(),
        CONSTRAINT UQ_FactVenta_Linea UNIQUE (OrdenKey, NumeroLinea),
        CONSTRAINT CK_FactVenta_Valores CHECK (NumeroLinea > 0 AND Cantidad > 0 AND PrecioUnitario >= 0 AND TasaDescuento BETWEEN 0 AND 1),
        CONSTRAINT FK_FactVenta_Orden FOREIGN KEY (OrdenKey) REFERENCES dw.DimOrden(OrdenKey),
        CONSTRAINT FK_FactVenta_Producto FOREIGN KEY (ProductoKey) REFERENCES dw.DimProducto(ProductoKey),
        CONSTRAINT FK_FactVenta_Cliente FOREIGN KEY (ClienteKey) REFERENCES dw.DimCliente(ClienteKey),
        CONSTRAINT FK_FactVenta_Empleado FOREIGN KEY (EmpleadoKey) REFERENCES dw.DimEmpleado(EmpleadoKey),
        CONSTRAINT FK_FactVenta_Tienda FOREIGN KEY (TiendaKey) REFERENCES dw.DimTienda(TiendaKey),
        CONSTRAINT FK_FactVenta_FechaOrden FOREIGN KEY (FechaOrdenKey) REFERENCES dw.DimFecha(FechaKey),
        CONSTRAINT FK_FactVenta_FechaRequerida FOREIGN KEY (FechaRequeridaKey) REFERENCES dw.DimFecha(FechaKey),
        CONSTRAINT FK_FactVenta_FechaEnvio FOREIGN KEY (FechaEnvioKey) REFERENCES dw.DimFecha(FechaKey)
    );
    CREATE INDEX IX_FactVenta_FechaOrden ON dw.FactVenta(FechaOrdenKey);
END;

-- Grano: día + tienda + producto de origen, aunque el producto tenga varias versiones SCD2.
IF OBJECT_ID(N'dw.FactInventario', N'U') IS NULL
BEGIN
    CREATE TABLE dw.FactInventario (
        FechaKey int NOT NULL,
        TiendaKey int NOT NULL,
        ProductoID int NOT NULL,
        ProductoKey int NOT NULL,
        Cantidad int NOT NULL,
        CapturadoEn datetime2(7) NOT NULL CONSTRAINT DF_FactInventario_Captura DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_FactInventario PRIMARY KEY (FechaKey, TiendaKey, ProductoID),
        CONSTRAINT CK_FactInventario_Cantidad CHECK (Cantidad >= 0),
        CONSTRAINT FK_FactInventario_Fecha FOREIGN KEY (FechaKey) REFERENCES dw.DimFecha(FechaKey),
        CONSTRAINT FK_FactInventario_Tienda FOREIGN KEY (TiendaKey) REFERENCES dw.DimTienda(TiendaKey),
        CONSTRAINT FK_FactInventario_Producto FOREIGN KEY (ProductoKey, ProductoID) REFERENCES dw.DimProducto(ProductoKey, ProductoID)
    );
END;
COMMIT TRANSACTION;
PRINT N'Modelo dimensional creado o conservado. La carga de negocio se hará con SSIS.';
GO
