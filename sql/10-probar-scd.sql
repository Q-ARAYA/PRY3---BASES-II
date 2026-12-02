-- Pruebas reversibles sobre un DW ya cargado. No modifica el origen.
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
SET NOCOUNT ON;
IF NOT EXISTS(SELECT 1 FROM etl.ControlActualizacion WHERE Publicada=1)
    THROW 51700,N'Ejecutar una actualización SSIS correcta antes de estas pruebas.',1;
SELECT * INTO #Antes_DimFecha FROM dw.DimFecha;
SELECT * INTO #Antes_DimCliente FROM dw.DimCliente;
SELECT * INTO #Antes_DimProducto FROM dw.DimProducto;
SELECT * INTO #Antes_DimTienda FROM dw.DimTienda;
SELECT * INTO #Antes_DimEmpleado FROM dw.DimEmpleado;
SELECT * INTO #Antes_DimOrden FROM dw.DimOrden;
SELECT * INTO #Antes_FactVenta FROM dw.FactVenta;
SELECT * INTO #Antes_FactInventario FROM dw.FactInventario;
SELECT * INTO #Stage_Clientes FROM etl.Clientes;
SELECT * INTO #Stage_Productos FROM etl.Productos;
SELECT * INTO #Stage_Tiendas FROM etl.Tiendas;
SELECT * INTO #Stage_Empleados FROM etl.Empleados;
SELECT * INTO #Stage_Fechas FROM etl.Fechas;
SELECT * INTO #Stage_Ordenes FROM etl.Ordenes;
SELECT * INTO #Stage_Lineas FROM etl.Lineas;
SELECT * INTO #Stage_Inventario FROM etl.Inventario;
SELECT * INTO #AntesControl FROM etl.ControlActualizacion;
GO
CREATE PROCEDURE #ComprobarSinCambios
AS
BEGIN
    IF EXISTS(SELECT * FROM dw.DimFecha EXCEPT SELECT * FROM #Antes_DimFecha)
       OR EXISTS(SELECT * FROM #Antes_DimFecha EXCEPT SELECT * FROM dw.DimFecha)
       OR EXISTS(SELECT * FROM dw.DimCliente EXCEPT SELECT * FROM #Antes_DimCliente)
       OR EXISTS(SELECT * FROM #Antes_DimCliente EXCEPT SELECT * FROM dw.DimCliente)
       OR EXISTS(SELECT * FROM dw.DimProducto EXCEPT SELECT * FROM #Antes_DimProducto)
       OR EXISTS(SELECT * FROM #Antes_DimProducto EXCEPT SELECT * FROM dw.DimProducto)
       OR EXISTS(SELECT * FROM dw.DimTienda EXCEPT SELECT * FROM #Antes_DimTienda)
       OR EXISTS(SELECT * FROM #Antes_DimTienda EXCEPT SELECT * FROM dw.DimTienda)
       OR EXISTS(SELECT * FROM dw.DimEmpleado EXCEPT SELECT * FROM #Antes_DimEmpleado)
       OR EXISTS(SELECT * FROM #Antes_DimEmpleado EXCEPT SELECT * FROM dw.DimEmpleado)
       OR EXISTS(SELECT * FROM dw.DimOrden EXCEPT SELECT * FROM #Antes_DimOrden)
       OR EXISTS(SELECT * FROM #Antes_DimOrden EXCEPT SELECT * FROM dw.DimOrden)
       OR EXISTS(SELECT * FROM dw.FactVenta EXCEPT SELECT * FROM #Antes_FactVenta)
       OR EXISTS(SELECT * FROM #Antes_FactVenta EXCEPT SELECT * FROM dw.FactVenta)
       OR EXISTS(SELECT * FROM dw.FactInventario EXCEPT SELECT * FROM #Antes_FactInventario)
       OR EXISTS(SELECT * FROM #Antes_FactInventario EXCEPT SELECT * FROM dw.FactInventario)
       OR EXISTS(SELECT * FROM etl.ControlActualizacion EXCEPT SELECT * FROM #AntesControl)
       OR EXISTS(SELECT * FROM #AntesControl EXCEPT SELECT * FROM etl.ControlActualizacion)
        THROW 51701,N'Una publicación fallida cambió datos o metadatos publicados.',1;
END;
GO
DECLARE @Rechazado bit=0;
-- 1. La extracción parcial se rechaza sin tocar el DW publicado.
BEGIN TRY
    BEGIN TRANSACTION;
    EXEC etl.usp_IniciarActualizacion;
    EXEC etl.usp_PublicarActualizacion;
END TRY
BEGIN CATCH
    IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
    IF ERROR_NUMBER()<>51507 THROW;
    SET @Rechazado=1;
END CATCH;
IF @Rechazado=0
BEGIN
    IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
    THROW 51702,N'Se aceptó una extracción incompleta.',1;
END;
EXEC #ComprobarSinCambios;
PRINT N'1/2: extracción incompleta rechazada; DW y metadatos intactos.';

-- 2. Cambiar un producto preparado crea una versión; un error de venta debe revertirla.
SET @Rechazado=0;
BEGIN TRY
    BEGIN TRANSACTION;
    EXEC etl.usp_IniciarActualizacion;
    INSERT etl.Clientes SELECT * FROM #Stage_Clientes;
    INSERT etl.Productos SELECT * FROM #Stage_Productos;
    INSERT etl.Tiendas SELECT * FROM #Stage_Tiendas;
    INSERT etl.Empleados SELECT * FROM #Stage_Empleados;
    INSERT etl.Fechas SELECT * FROM #Stage_Fechas;
    INSERT etl.Ordenes SELECT * FROM #Stage_Ordenes;
    INSERT etl.Lineas SELECT * FROM #Stage_Lineas;
    INSERT etl.Inventario SELECT * FROM #Stage_Inventario;
    UPDATE TOP(1) etl.Productos SET PrecioLista=PrecioLista+0.01 WHERE PrecioLista<99999999;
    UPDATE TOP(1) etl.Lineas SET TasaDescuento=1.10;
    EXEC etl.usp_PublicarActualizacion;
END TRY
BEGIN CATCH
    IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
    IF ERROR_NUMBER()<>547 OR ERROR_MESSAGE() NOT LIKE N'%CK_FactVenta_Valores%' THROW;
    SET @Rechazado=1;
END CATCH;
IF @Rechazado=0
BEGIN
    IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
    THROW 51703,N'No se rechazó el descuento inválido.',1;
END;
EXEC #ComprobarSinCambios;
WHILE APPLOCK_MODE(N'public',N'BikeStoresDW.CargaInicial',N'Session')=N'Exclusive'
    EXEC sys.sp_releaseapplock @Resource=N'BikeStoresDW.CargaInicial',@LockOwner=N'Session';
PRINT N'2/2: error de venta revierte también los cambios SCD1/SCD2 y el lote.';
DROP PROCEDURE #ComprobarSinCambios;
GO
