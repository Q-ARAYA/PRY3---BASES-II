-- Verificación del conjunto original; no modifica datos.
USE BikeStores;
GO
SET NOCOUNT ON;
DECLARE @Conteos TABLE (Tabla nvarchar(100), Esperadas bigint, Reales bigint);
INSERT @Conteos VALUES
    (N'production.brands', 9, (SELECT COUNT_BIG(*) FROM production.brands)),
    (N'production.categories', 7, (SELECT COUNT_BIG(*) FROM production.categories)),
    (N'production.products', 321, (SELECT COUNT_BIG(*) FROM production.products)),
    (N'production.stocks', 939, (SELECT COUNT_BIG(*) FROM production.stocks)),
    (N'sales.customers', 1445, (SELECT COUNT_BIG(*) FROM sales.customers)),
    (N'sales.staffs', 10, (SELECT COUNT_BIG(*) FROM sales.staffs)),
    (N'sales.stores', 3, (SELECT COUNT_BIG(*) FROM sales.stores)),
    (N'sales.orders', 1615, (SELECT COUNT_BIG(*) FROM sales.orders)),
    (N'sales.order_items', 4722, (SELECT COUNT_BIG(*) FROM sales.order_items));
SELECT Tabla, Esperadas, Reales FROM @Conteos ORDER BY Tabla;
IF EXISTS (SELECT 1 FROM @Conteos WHERE Esperadas <> Reales)
    THROW 51001, N'Los conteos no coinciden con el conjunto original BikeStores.', 1;
IF EXISTS (SELECT 1 FROM sys.foreign_keys WHERE is_disabled = 1 OR is_not_trusted = 1)
    THROW 51002, N'Hay relaciones deshabilitadas o no verificadas.', 1;

-- Medidas de referencia para contrastar el futuro almacén de datos.
SELECT COUNT(DISTINCT order_id) AS Ordenes,
       SUM(quantity) AS Unidades,
       SUM(CONVERT(decimal(19,4), quantity * list_price)) AS ImporteBruto,
       SUM(CONVERT(decimal(19,4), quantity * list_price * discount)) AS Descuento,
       SUM(CONVERT(decimal(19,4), quantity * list_price * (1 - discount))) AS ImporteNeto
FROM sales.order_items;
SELECT MIN(order_date) AS PrimeraOrden, MAX(order_date) AS UltimaOrden,
       SUM(CASE WHEN shipped_date IS NULL THEN 1 ELSE 0 END) AS OrdenesSinEnvio
FROM sales.orders;
SELECT SUM(quantity) AS UnidadesEnInventario FROM production.stocks;
PRINT N'BikeStores: nueve tablas y relaciones verificadas.';
GO
