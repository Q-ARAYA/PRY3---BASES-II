-- Pruebas de integridad reales. Todos los registros se revierten al terminar.
-- Los IDENTITY pueden avanzar aunque se revierta la transacción; esos saltos son normales.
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
SET XACT_ABORT OFF;
BEGIN TRY
    BEGIN TRANSACTION;
    DECLARE @Pruebas int = 0, @Rechazado bit;
    -- Identificadores de prueba fuera del rango del conjunto original.
    IF NOT EXISTS (SELECT 1 FROM dw.DimFecha WHERE FechaKey = 20261130)
        INSERT dw.DimFecha VALUES (20261130, '2026-11-30', 2026, 11, 30, 4, N'Noviembre');
    IF NOT EXISTS (SELECT 1 FROM dw.DimFecha WHERE FechaKey = 20261201)
        INSERT dw.DimFecha VALUES (20261201, '2026-12-01', 2026, 12, 1, 4, N'Diciembre');
    INSERT dw.DimTienda (TiendaID, NombreTienda) VALUES (2147483000, N'Prueba temporal');
    DECLARE @Tienda int = SCOPE_IDENTITY();
    INSERT dw.DimEmpleado (EmpleadoID, NombreCompleto, Email, Activo, TiendaIDOrigen)
    VALUES (2147483000, N'Persona de Prueba', N'prueba@example.com', 1, 2147483000);
    DECLARE @Empleado int = SCOPE_IDENTITY();
    INSERT dw.DimOrden (OrdenID, EstadoCodigo) VALUES (2147483000, 4);
    DECLARE @Orden int = SCOPE_IDENTITY();
    INSERT dw.DimCliente (ClienteID, NombreCompleto, VigenteDesde)
    VALUES (2147483000, N'Cliente de Prueba', '2016-01-01');
    INSERT dw.DimProducto (ProductoID, NombreProducto, MarcaID, Marca, CategoriaID, Categoria,
        AnioModelo, PrecioLista, VigenteDesde)
    VALUES (2147483000, N'Producto de Prueba', 1, N'Marca', 1, N'Categoría', 2026, 100, '2016-01-01');
    DECLARE @ProductoAnterior int = SCOPE_IDENTITY();

    -- 1. Dos unidades a 100 con 10% de descuento: 200 bruto, 20 descuento, 180 neto.
    -- No se envía ClienteKey: se usa el miembro técnico 0; FechaEnvioKey puede ser NULL.
    INSERT dw.FactVenta (OrdenKey, NumeroLinea, ProductoKey, EmpleadoKey, TiendaKey,
        FechaOrdenKey, FechaRequeridaKey, Cantidad, PrecioUnitario, TasaDescuento)
    VALUES (@Orden, 1, @ProductoAnterior, @Empleado, @Tienda, 20261130, 20261201, 2, 100, 0.10);
    IF NOT EXISTS (SELECT 1 FROM dw.FactVenta WHERE OrdenKey = @Orden AND NumeroLinea = 1
        AND ImporteBruto = 200 AND ImporteDescuento = 20 AND ImporteNeto = 180
        AND ClienteKey = 0 AND FechaEnvioKey IS NULL)
        THROW 51200, N'Falló el cálculo o el tratamiento de valores ausentes.', 1;
    SET @Pruebas += 1;

    -- 2 y 3. No se permite más de una versión actual por ID de cliente o producto.
    SET @Rechazado = 0;
    BEGIN TRY
        INSERT dw.DimCliente (ClienteID, NombreCompleto, VigenteDesde)
        VALUES (2147483000, N'Duplicado', '2026-12-01');
    END TRY BEGIN CATCH
        IF ERROR_NUMBER() NOT IN (2601,2627) THROW;
        SET @Rechazado = 1;
    END CATCH;
    IF @Rechazado = 0 THROW 51201, N'Se aceptaron dos clientes actuales.', 1;
    SET @Pruebas += 1;
    SET @Rechazado = 0;
    BEGIN TRY
        INSERT dw.DimProducto (ProductoID, NombreProducto, MarcaID, Marca, CategoriaID, Categoria,
            AnioModelo, PrecioLista, VigenteDesde)
        VALUES (2147483000, N'Duplicado', 1, N'Marca', 1, N'Categoría', 2026, 120, '2026-12-01');
    END TRY BEGIN CATCH
        IF ERROR_NUMBER() NOT IN (2601,2627) THROW;
        SET @Rechazado = 1;
    END CATCH;
    IF @Rechazado = 0 THROW 51202, N'Se aceptaron dos productos actuales.', 1;
    SET @Pruebas += 1;

    -- 4. Cerrar la versión e insertar otra conserva la clave y el precio de la venta pasada.
    UPDATE dw.DimProducto SET EsActual = 0, VigenteHasta = '2026-12-01T12:00:00'
    WHERE ProductoKey = @ProductoAnterior;
    INSERT dw.DimProducto (ProductoID, NombreProducto, MarcaID, Marca, CategoriaID, Categoria,
        AnioModelo, PrecioLista, VigenteDesde)
    VALUES (2147483000, N'Producto nuevo', 1, N'Marca', 1, N'Categoría', 2026, 120, '2026-12-01T12:00:00');
    DECLARE @ProductoNuevo int = SCOPE_IDENTITY();
    IF @ProductoNuevo = @ProductoAnterior OR NOT EXISTS (
        SELECT 1 FROM dw.FactVenta WHERE OrdenKey = @Orden
        AND ProductoKey = @ProductoAnterior AND PrecioUnitario = 100)
        THROW 51203, N'No se conservó la referencia histórica de la venta.', 1;
    SET @Pruebas += 1;

    -- 5. La misma línea no puede cargarse dos veces, incluso con otra versión del producto.
    SET @Rechazado = 0;
    BEGIN TRY
        INSERT dw.FactVenta (OrdenKey, NumeroLinea, ProductoKey, EmpleadoKey, TiendaKey,
            FechaOrdenKey, FechaRequeridaKey, Cantidad, PrecioUnitario, TasaDescuento)
        VALUES (@Orden, 1, @ProductoNuevo, @Empleado, @Tienda, 20261130, 20261201, 2, 120, 0);
    END TRY BEGIN CATCH
        IF ERROR_NUMBER() NOT IN (2601,2627) THROW;
        SET @Rechazado = 1;
    END CATCH;
    IF @Rechazado = 0 THROW 51204, N'Se duplicó una línea de venta.', 1;
    SET @Pruebas += 1;

    -- 6 y 7. Una clave inexistente y un descuento mayor al 100% deben rechazarse.
    SET @Rechazado = 0;
    BEGIN TRY
        INSERT dw.FactVenta (OrdenKey, NumeroLinea, ProductoKey, EmpleadoKey, TiendaKey,
            FechaOrdenKey, FechaRequeridaKey, Cantidad, PrecioUnitario, TasaDescuento)
        VALUES (@Orden, 2, 2147483647, @Empleado, @Tienda, 20261130, 20261201, 1, 100, 0);
    END TRY BEGIN CATCH
        IF ERROR_NUMBER() <> 547 THROW;
        SET @Rechazado = 1;
    END CATCH;
    IF @Rechazado = 0 THROW 51205, N'Se aceptó una clave sin dimensión.', 1;
    SET @Pruebas += 1;
    SET @Rechazado = 0;
    BEGIN TRY
        INSERT dw.FactVenta (OrdenKey, NumeroLinea, ProductoKey, EmpleadoKey, TiendaKey,
            FechaOrdenKey, FechaRequeridaKey, Cantidad, PrecioUnitario, TasaDescuento)
        VALUES (@Orden, 2, @ProductoNuevo, @Empleado, @Tienda, 20261201, 20261201, 1, 100, 1.10);
    END TRY BEGIN CATCH
        IF ERROR_NUMBER() <> 547 THROW;
        SET @Rechazado = 1;
    END CATCH;
    IF @Rechazado = 0 THROW 51206, N'Se aceptó un descuento inválido.', 1;
    SET @Pruebas += 1;

    -- 8. La captura es única por día/tienda/producto de origen, no por versión SCD2.
    INSERT dw.FactInventario (FechaKey, TiendaKey, ProductoID, ProductoKey, Cantidad, CapturadoEn)
    VALUES (20261201, @Tienda, 2147483000, @ProductoAnterior, 5, '2026-12-01T09:00:00');
    SET @Rechazado = 0;
    BEGIN TRY
        INSERT dw.FactInventario (FechaKey, TiendaKey, ProductoID, ProductoKey, Cantidad, CapturadoEn)
        VALUES (20261201, @Tienda, 2147483000, @ProductoNuevo, 7, '2026-12-01T13:00:00');
    END TRY BEGIN CATCH
        IF ERROR_NUMBER() NOT IN (2601,2627) THROW;
        SET @Rechazado = 1;
    END CATCH;
    IF @Rechazado = 0 THROW 51207, N'Se duplicó una captura diaria con otra versión.', 1;
    SET @Pruebas += 1;

    -- 9 y 10. El ID del producto debe corresponder a su versión; no hay stock negativo.
    SET @Rechazado = 0;
    BEGIN TRY
        INSERT dw.FactInventario (FechaKey, TiendaKey, ProductoID, ProductoKey, Cantidad)
        VALUES (20261201, @Tienda, 2147483001, @ProductoNuevo, 7);
    END TRY BEGIN CATCH
        IF ERROR_NUMBER() <> 547 THROW;
        SET @Rechazado = 1;
    END CATCH;
    IF @Rechazado = 0 THROW 51208, N'Se aceptó una versión de otro producto.', 1;
    SET @Pruebas += 1;
    SET @Rechazado = 0;
    BEGIN TRY
        INSERT dw.FactInventario (FechaKey, TiendaKey, ProductoID, ProductoKey, Cantidad)
        VALUES (20261130, @Tienda, 2147483000, @ProductoAnterior, -1);
    END TRY BEGIN CATCH
        IF ERROR_NUMBER() <> 547 THROW;
        SET @Rechazado = 1;
    END CATCH;
    IF @Rechazado = 0 THROW 51209, N'Se aceptó inventario negativo.', 1;
    SET @Pruebas += 1;

    -- 11 y 12. Intervalos vacíos y claves de fecha inconsistentes deben rechazarse.
    SET @Rechazado = 0;
    BEGIN TRY
        INSERT dw.DimCliente (ClienteID, NombreCompleto, VigenteDesde, VigenteHasta, EsActual)
        VALUES (2147483001, N'Vigencia inválida', '2026-01-01', '2026-01-01', 0);
    END TRY BEGIN CATCH
        IF ERROR_NUMBER() <> 547 THROW;
        SET @Rechazado = 1;
    END CATCH;
    IF @Rechazado = 0 THROW 51210, N'Se aceptó un intervalo de vigencia vacío.', 1;
    SET @Pruebas += 1;
    SET @Rechazado = 0;
    BEGIN TRY
        INSERT dw.DimFecha VALUES (-1, '0001-01-01', 1, 1, 1, 1, N'Enero');
    END TRY BEGIN CATCH
        IF ERROR_NUMBER() <> 547 THROW;
        SET @Rechazado = 1;
    END CATCH;
    IF @Rechazado = 0 THROW 51211, N'Se aceptó una clave de fecha inconsistente.', 1;
    SET @Pruebas += 1;

    ROLLBACK TRANSACTION;
    SELECT @Pruebas AS PruebasAprobadas, N'Registros de prueba revertidos' AS Limpieza;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;
GO
