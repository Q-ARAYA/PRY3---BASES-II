-- Solo lectura: comprueba el contrato del modelo y muestra lo que está cargado.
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
DECLARE @Tablas TABLE (Nombre sysname);
INSERT @Tablas VALUES (N'DimFecha'), (N'DimCliente'), (N'DimProducto'), (N'DimTienda'),
    (N'DimEmpleado'), (N'DimOrden'), (N'FactVenta'), (N'FactInventario');
IF EXISTS (SELECT 1 FROM @Tablas WHERE OBJECT_ID(N'dw.' + Nombre, N'U') IS NULL)
    THROW 51100, N'Faltan tablas del modelo dimensional.', 1;
IF (SELECT COUNT(*) FROM sys.foreign_keys
    WHERE parent_object_id IN (OBJECT_ID(N'dw.FactVenta'), OBJECT_ID(N'dw.FactInventario'))) <> 11
    THROW 51101, N'Las tablas de hechos deben tener once relaciones.', 1;
IF EXISTS (SELECT 1 FROM sys.foreign_keys
    WHERE parent_object_id IN (OBJECT_ID(N'dw.FactVenta'), OBJECT_ID(N'dw.FactInventario'))
    AND (is_disabled = 1 OR is_not_trusted = 1))
    THROW 51102, N'Hay relaciones del DW deshabilitadas o no verificadas.', 1;
IF (SELECT COUNT(*) FROM sys.indexes WHERE is_unique = 1 AND has_filter = 1
    AND ((object_id = OBJECT_ID(N'dw.DimCliente') AND name = N'UX_DimCliente_Actual')
      OR (object_id = OBJECT_ID(N'dw.DimProducto') AND name = N'UX_DimProducto_Actual'))) <> 2
    THROW 51103, N'Falta la restricción de una versión actual por cliente y producto.', 1;
IF NOT EXISTS (SELECT 1 FROM dw.DimCliente WHERE ClienteKey = 0 AND ClienteID = 0 AND EsActual = 1)
    THROW 51104, N'Falta el miembro técnico para las órdenes sin cliente.', 1;

-- La tarea SCD2 debe mantener los intervalos sin solapamientos, además de la unicidad actual.
IF EXISTS (SELECT 1 FROM dw.DimCliente a JOIN dw.DimCliente b
    ON a.ClienteID = b.ClienteID AND a.ClienteKey < b.ClienteKey
    AND a.VigenteDesde < b.VigenteHasta AND b.VigenteDesde < a.VigenteHasta)
    THROW 51105, N'Hay vigencias de clientes solapadas.', 1;
IF EXISTS (SELECT 1 FROM dw.DimProducto a JOIN dw.DimProducto b
    ON a.ProductoID = b.ProductoID AND a.ProductoKey < b.ProductoKey
    AND a.VigenteDesde < b.VigenteHasta AND b.VigenteDesde < a.VigenteHasta)
    THROW 51106, N'Hay vigencias de productos solapadas.', 1;

SELECT N'DimFecha' AS Tabla, COUNT_BIG(*) AS Filas FROM dw.DimFecha
UNION ALL SELECT N'DimCliente', COUNT_BIG(*) FROM dw.DimCliente
UNION ALL SELECT N'DimProducto', COUNT_BIG(*) FROM dw.DimProducto
UNION ALL SELECT N'DimTienda', COUNT_BIG(*) FROM dw.DimTienda
UNION ALL SELECT N'DimEmpleado', COUNT_BIG(*) FROM dw.DimEmpleado
UNION ALL SELECT N'DimOrden', COUNT_BIG(*) FROM dw.DimOrden
UNION ALL SELECT N'FactVenta', COUNT_BIG(*) FROM dw.FactVenta
UNION ALL SELECT N'FactInventario', COUNT_BIG(*) FROM dw.FactInventario;
PRINT N'Modelo verificado: seis dimensiones, dos hechos, once relaciones y dos dimensiones SCD2.';
GO
