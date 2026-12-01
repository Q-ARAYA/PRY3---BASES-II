-- Primera preparación. No borra ni reemplaza bases existentes.
USE master;
GO
IF DB_ID(N'BikeStoresDW') IS NULL
    EXEC(N'CREATE DATABASE BikeStoresDW');
GO
SELECT name, state_desc
FROM sys.databases
WHERE name IN (N'BikeStores', N'BikeStoresDW');
GO
-- BikeStores se importará del conjunto original en la siguiente tarea.
