-- Pruebas previas a la primera carga. No sustituyen la ejecución del paquete SSIS.
-- Las filas usadas para probar la publicación se insertan y revierten en transacciones.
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
IF EXISTS (SELECT 1 FROM dw.FactVenta) OR EXISTS (SELECT 1 FROM dw.DimCliente WHERE ClienteKey <> 0)
    THROW 51400, N'Esta prueba es previa a la carga real y no debe ejecutarse sobre un DW cargado.', 1;
GO
-- Procedimiento temporal de esta conexión: solo construye el fixture de las pruebas.
CREATE PROCEDURE #PrepararFixture
AS
BEGIN
    INSERT etl.Clientes SELECT customer_id,
        CONVERT(nvarchar(511),LTRIM(RTRIM(first_name))+N' '+LTRIM(RTRIM(last_name))),
        email, phone, street, city, state, zip_code FROM BikeStores.sales.customers;
    INSERT etl.Productos SELECT p.product_id, p.product_name, p.brand_id, b.brand_name,
        p.category_id, c.category_name, p.model_year, p.list_price
    FROM BikeStores.production.products p JOIN BikeStores.production.brands b ON b.brand_id=p.brand_id
    JOIN BikeStores.production.categories c ON c.category_id=p.category_id;
    INSERT etl.Tiendas SELECT store_id, store_name, phone, email, street, city, state, zip_code FROM BikeStores.sales.stores;
    INSERT etl.Empleados SELECT staff_id,
        CONVERT(nvarchar(101),LTRIM(RTRIM(first_name))+N' '+LTRIM(RTRIM(last_name))),
        email, phone, active, store_id, manager_id FROM BikeStores.sales.staffs;
    INSERT etl.Ordenes SELECT order_id, order_status, customer_id, store_id, staff_id,
        order_date, required_date, shipped_date FROM BikeStores.sales.orders;
    INSERT etl.Lineas SELECT order_id, item_id, product_id, quantity, list_price, discount FROM BikeStores.sales.order_items;
    INSERT etl.Inventario SELECT store_id, product_id, quantity FROM BikeStores.production.stocks;
    ;WITH Limites AS (
        SELECT MIN(Fecha) AS Inicio, MAX(Fecha) AS Fin FROM (
            SELECT order_date AS Fecha FROM BikeStores.sales.orders
            UNION ALL SELECT required_date FROM BikeStores.sales.orders
            UNION ALL SELECT shipped_date FROM BikeStores.sales.orders WHERE shipped_date IS NOT NULL
            UNION ALL SELECT FechaCaptura FROM etl.ControlInicial) q),
    Fechas AS (SELECT Inicio AS Fecha FROM Limites UNION ALL
        SELECT CONVERT(date,DATEADD(day,1,f.Fecha)) FROM Fechas f CROSS JOIN Limites l WHERE f.Fecha<l.Fin)
    INSERT etl.Fechas
    SELECT CONVERT(int,CONVERT(char(8),Fecha,112)), Fecha, YEAR(Fecha), MONTH(Fecha), DAY(Fecha), DATEPART(quarter,Fecha),
        CASE MONTH(Fecha) WHEN 1 THEN N'Enero' WHEN 2 THEN N'Febrero' WHEN 3 THEN N'Marzo' WHEN 4 THEN N'Abril'
        WHEN 5 THEN N'Mayo' WHEN 6 THEN N'Junio' WHEN 7 THEN N'Julio' WHEN 8 THEN N'Agosto'
        WHEN 9 THEN N'Septiembre' WHEN 10 THEN N'Octubre' WHEN 11 THEN N'Noviembre' WHEN 12 THEN N'Diciembre' END
    FROM Fechas OPTION (MAXRECURSION 0);
END;
GO
SET NOCOUNT ON;
DECLARE @Rechazado bit = 0;
-- 1. Preparación incompleta: rechazar sin publicar filas de negocio.
BEGIN TRY
    BEGIN TRANSACTION;
    EXEC etl.usp_IniciarCargaInicial;
    EXEC etl.usp_PublicarCargaInicial;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    IF ERROR_NUMBER() <> 51311 THROW;
    SET @Rechazado = 1;
END CATCH;
IF @Rechazado = 0
BEGIN
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    THROW 51401, N'Se aceptó una preparación incompleta.', 1;
END;
PRINT N'1/4: preparación incompleta rechazada.';

-- 2. Error durante la publicación: el CHECK del descuento revierte también las dimensiones.
SET @Rechazado = 0;
BEGIN TRY
    BEGIN TRANSACTION;
    EXEC etl.usp_IniciarCargaInicial;
    EXEC #PrepararFixture;
    UPDATE TOP (1) etl.Lineas SET TasaDescuento = 1.10;
    EXEC etl.usp_PublicarCargaInicial;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    IF ERROR_NUMBER() <> 547 THROW;
    SET @Rechazado = 1;
END CATCH;
IF @Rechazado = 0
BEGIN
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    THROW 51402, N'Se aceptó un descuento inválido.', 1;
END;
IF EXISTS (SELECT 1 FROM dw.DimProducto) OR EXISTS (SELECT 1 FROM dw.FactVenta)
    THROW 51403, N'Una carga fallida dejó datos parciales.', 1;
PRINT N'2/4: fallo de publicación revertido sin dimensiones ni hechos parciales.';

-- 3. Una dimensión con marca incorrecta también debe revertir todo el DW.
SET @Rechazado = 0;
BEGIN TRY
    BEGIN TRANSACTION;
    EXEC etl.usp_IniciarCargaInicial;
    EXEC #PrepararFixture;
    UPDATE TOP (1) etl.Productos SET Marca = N'MARCA INCORRECTA DE PRUEBA';
    EXEC etl.usp_PublicarCargaInicial;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    IF ERROR_NUMBER() <> 51313 THROW;
    SET @Rechazado = 1;
END CATCH;
IF @Rechazado = 0
BEGIN
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    THROW 51406, N'Se publicó una marca incorrecta.', 1;
END;
IF EXISTS (SELECT 1 FROM dw.DimProducto) OR EXISTS (SELECT 1 FROM dw.FactVenta)
    THROW 51407, N'La validación de atributos dejó una publicación parcial.', 1;
PRINT N'3/4: atributo incorrecto detectado y publicación revertida.';

-- 4. Publicación correcta dentro de una transacción exterior que también se revierte.
BEGIN TRY
    BEGIN TRANSACTION;
    EXEC etl.usp_IniciarCargaInicial;
    EXEC #PrepararFixture;
    EXEC etl.usp_PublicarCargaInicial;
    IF (SELECT COUNT(*) FROM dw.FactVenta) <> 4722
        THROW 51404, N'La publicación de prueba no cargó todas las líneas.', 1;
    ROLLBACK TRANSACTION;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;
DROP PROCEDURE #PrepararFixture;
IF EXISTS (SELECT 1 FROM dw.FactVenta) OR EXISTS (SELECT 1 FROM dw.DimCliente WHERE ClienteKey <> 0)
    OR EXISTS (SELECT 1 FROM dw.DimProducto) OR EXISTS (SELECT 1 FROM dw.DimFecha)
    OR EXISTS (SELECT 1 FROM dw.FactInventario)
    THROW 51405, N'Los registros de prueba no fueron revertidos.', 1;
PRINT N'4/4: publicación y validación correctas, datos de prueba revertidos.';
GO
