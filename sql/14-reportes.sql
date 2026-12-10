-- Consultas de lectura para Power BI; no modifica hechos ni dimensiones.
USE BikeStoresDW_IntegralSSIS;
GO
CREATE OR ALTER VIEW dw.vReporteVentas
AS
SELECT f.VentaKey,o.OrdenID,p.ProductoID,p.NombreProducto AS Producto,p.Marca,p.Categoria,
       c.ClienteID,CONVERT(nvarchar(540),CONCAT(c.ClienteID,N' - ',c.NombreCompleto)) AS Cliente,
       e.EmpleadoID,e.NombreCompleto AS Empleado,t.TiendaID,t.NombreTienda AS Tienda,o.Estado,
       fo.Fecha AS FechaOrden,fr.Fecha AS FechaRequerida,fe.Fecha AS FechaEnvio,
       f.Cantidad,f.ImporteBruto,f.ImporteDescuento,f.ImporteNeto
FROM dw.FactVenta f
JOIN dw.DimOrden o ON o.OrdenKey=f.OrdenKey
JOIN dw.DimProducto p ON p.ProductoKey=f.ProductoKey
JOIN dw.DimCliente c ON c.ClienteKey=f.ClienteKey
JOIN dw.DimEmpleado e ON e.EmpleadoKey=f.EmpleadoKey
JOIN dw.DimTienda t ON t.TiendaKey=f.TiendaKey
JOIN dw.DimFecha fo ON fo.FechaKey=f.FechaOrdenKey
JOIN dw.DimFecha fr ON fr.FechaKey=f.FechaRequeridaKey
LEFT JOIN dw.DimFecha fe ON fe.FechaKey=f.FechaEnvioKey;
GO
CREATE OR ALTER VIEW dw.vReporteInventarioActual
AS
SELECT d.Fecha AS FechaCaptura,p.ProductoID,p.NombreProducto AS Producto,p.Marca,p.Categoria,
       t.TiendaID,t.NombreTienda AS Tienda,f.Cantidad,f.CapturadoEn
FROM dw.FactInventario f
JOIN dw.DimProducto p ON p.ProductoKey=f.ProductoKey
JOIN dw.DimTienda t ON t.TiendaKey=f.TiendaKey
JOIN dw.DimFecha d ON d.FechaKey=f.FechaKey
WHERE f.FechaKey=(SELECT MAX(FechaKey) FROM dw.FactInventario);
GO
PRINT N'Vistas de reportes instaladas. Inventario usa exclusivamente la última captura publicada.';
