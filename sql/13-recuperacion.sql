-- 6.3: confirmación duradera, escrita junto con los datos del DW.
USE BikeStoresDW;
GO
IF OBJECT_ID(N'etl.Publicaciones',N'U') IS NULL
CREATE TABLE etl.Publicaciones (
    EjecucionID uniqueidentifier NOT NULL PRIMARY KEY,
    TipoCarga nvarchar(20) NOT NULL CHECK(TipoCarga IN (N'Inicial',N'Actualizacion')),
    FechaCaptura date NOT NULL,
    PublicadoUtc datetime2(7) NOT NULL DEFAULT SYSUTCDATETIME(),
    CONSTRAINT FK_Publicaciones_Ejecucion FOREIGN KEY(EjecucionID) REFERENCES etl.Ejecuciones(EjecucionID)
);
GO
CREATE OR ALTER PROCEDURE etl.usp_ConfirmarPublicacion
    @TipoCarga nvarchar(20), @FechaCaptura date
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @ID uniqueidentifier=TRY_CONVERT(uniqueidentifier,SESSION_CONTEXT(N'EjecucionID'));
    -- Las pruebas SQL reversibles y los paquetes antiguos no establecen este contexto.
    IF @ID IS NULL RETURN;
    IF @@TRANCOUNT=0 OR XACT_STATE()<>1
        THROW 52000,N'La confirmación requiere la transacción de publicación activa.',1;
    IF NOT EXISTS(SELECT 1 FROM etl.Ejecuciones WHERE EjecucionID=@ID AND TipoCarga=@TipoCarga AND Estado=N'EnCurso')
        THROW 52001,N'La publicación no corresponde a una ejecución en curso.',1;
    INSERT etl.Publicaciones(EjecucionID,TipoCarga,FechaCaptura) VALUES(@ID,@TipoCarga,@FechaCaptura);
END;
GO
