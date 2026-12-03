-- Tarea 6.1: historial persistente. Aún no conecta ni programa el lanzador SSIS.
USE BikeStoresDW;
GO
SET QUOTED_IDENTIFIER ON;
SET ANSI_NULLS ON;
GO
IF OBJECT_ID(N'etl.Ejecuciones',N'U') IS NULL
BEGIN
    CREATE TABLE etl.Ejecuciones (
        EjecucionID uniqueidentifier NOT NULL CONSTRAINT PK_Ejecuciones PRIMARY KEY,
        TipoCarga nvarchar(20) NOT NULL,
        Paquete AS (CASE TipoCarga WHEN N'Inicial' THEN N'CargaInicial.dtsx' ELSE N'Actualizacion.dtsx' END),
        Origen nvarchar(20) NOT NULL,
        Estado nvarchar(20) NOT NULL CONSTRAINT DF_Ejecuciones_Estado DEFAULT N'EnCurso',
        InicioUtc datetime2(7) NOT NULL CONSTRAINT DF_Ejecuciones_Inicio DEFAULT SYSUTCDATETIME(),
        FinUtc datetime2(7) NULL,
        CodigoSalida int NULL,
        Mensaje nvarchar(2000) NULL,
        DuracionMs AS DATEDIFF_BIG(MILLISECOND,InicioUtc,FinUtc),
        CONSTRAINT CK_Ejecuciones_Tipo CHECK (TipoCarga IN (N'Inicial',N'Actualizacion')),
        CONSTRAINT CK_Ejecuciones_Origen CHECK (Origen IN (N'Manual',N'Programador',N'Prueba')),
        CONSTRAINT CK_Ejecuciones_Fechas CHECK (FinUtc IS NULL OR FinUtc>=InicioUtc),
        CONSTRAINT CK_Ejecuciones_Estado CHECK (
            (Estado=N'EnCurso' AND FinUtc IS NULL AND CodigoSalida IS NULL AND Mensaje IS NULL)
            OR (Estado=N'Correcta' AND FinUtc IS NOT NULL AND CodigoSalida IS NOT NULL AND CodigoSalida=0)
            OR (Estado=N'Fallida' AND FinUtc IS NOT NULL AND CodigoSalida IS NOT NULL AND CodigoSalida<>0)
            OR (Estado=N'Interrumpida' AND FinUtc IS NOT NULL AND (CodigoSalida IS NULL OR CodigoSalida<>0)))
    );
    CREATE INDEX IX_Ejecuciones_Inicio ON etl.Ejecuciones(InicioUtc DESC);
END;
GO
-- Metadatos de 6.3; las ejecuciones anteriores conservan su ID y resultado.
IF COL_LENGTH(N'etl.Ejecuciones',N'ProcesoID') IS NULL
BEGIN
    ALTER TABLE etl.Ejecuciones ADD ProcesoID uniqueidentifier NULL;
    EXEC(N'UPDATE etl.Ejecuciones SET ProcesoID=EjecucionID WHERE ProcesoID IS NULL');
    ALTER TABLE etl.Ejecuciones ALTER COLUMN ProcesoID uniqueidentifier NOT NULL;
    ALTER TABLE etl.Ejecuciones ADD CONSTRAINT DF_Ejecuciones_Proceso DEFAULT NEWID() FOR ProcesoID;
END;
IF COL_LENGTH(N'etl.Ejecuciones',N'Intento') IS NULL
    ALTER TABLE etl.Ejecuciones ADD Intento int NOT NULL CONSTRAINT DF_Ejecuciones_Intento DEFAULT 1
        CONSTRAINT CK_Ejecuciones_Intento CHECK(Intento BETWEEN 1 AND 3);
GO
IF NOT EXISTS(SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'etl.Ejecuciones') AND name=N'UX_Ejecuciones_Intento')
    CREATE UNIQUE INDEX UX_Ejecuciones_Intento ON etl.Ejecuciones(ProcesoID,Intento);
GO
CREATE OR ALTER PROCEDURE etl.usp_RegistrarInicio
    @TipoCarga nvarchar(20),
    @Origen nvarchar(20)=N'Manual',
    @EjecucionID uniqueidentifier=NULL OUTPUT,
    @ProcesoID uniqueidentifier=NULL, @Intento int=1, @InicioUtc datetime2(7)=NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @TipoCarga IS NULL OR @TipoCarga NOT IN (N'Inicial',N'Actualizacion')
        THROW 51800,N'Tipo de carga inválido.',1;
    IF @Origen IS NULL OR @Origen NOT IN (N'Manual',N'Programador',N'Prueba')
        THROW 51801,N'Origen de ejecución inválido.',1;
    IF @EjecucionID IS NULL SET @EjecucionID=NEWID();
    IF @ProcesoID IS NULL SET @ProcesoID=@EjecucionID;
    IF @Intento IS NULL OR @Intento NOT BETWEEN 1 AND 3 THROW 51809,N'Intento fuera de rango.',1;
    IF @InicioUtc IS NULL SET @InicioUtc=SYSUTCDATETIME();
    BEGIN TRY
        BEGIN TRANSACTION;
        -- Reutilizar el mismo ID al reenviar la solicitud evita duplicar el registro.
        IF EXISTS (SELECT 1 FROM etl.Ejecuciones WITH(UPDLOCK,HOLDLOCK) WHERE EjecucionID=@EjecucionID)
        BEGIN
            IF EXISTS (SELECT 1 FROM etl.Ejecuciones WHERE EjecucionID=@EjecucionID
                AND (TipoCarga<>@TipoCarga OR Origen<>@Origen OR ProcesoID<>@ProcesoID OR Intento<>@Intento))
                THROW 51802,N'El identificador ya pertenece a otra ejecución.',1;
        END
        ELSE
            INSERT etl.Ejecuciones(EjecucionID,TipoCarga,Origen,ProcesoID,Intento,InicioUtc)
            VALUES(@EjecucionID,@TipoCarga,@Origen,@ProcesoID,@Intento,@InicioUtc);
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
    SELECT EjecucionID,ProcesoID,Intento,TipoCarga,Estado,InicioUtc,FinUtc,CodigoSalida,DuracionMs
    FROM etl.Ejecuciones WHERE EjecucionID=@EjecucionID;
END;
GO
CREATE OR ALTER PROCEDURE etl.usp_RegistrarFin
    @EjecucionID uniqueidentifier,
    @Estado nvarchar(20),
    @CodigoSalida int=NULL,
    @Mensaje nvarchar(2000)=NULL,
    @FinUtc datetime2(7)=NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @EjecucionID IS NULL THROW 51803,N'Falta el identificador de ejecución.',1;
    IF @Estado IS NULL OR @Estado NOT IN (N'Correcta',N'Fallida',N'Interrumpida')
        THROW 51804,N'El estado final debe ser Correcta, Fallida o Interrumpida.',1;
    IF (@Estado=N'Correcta' AND (@CodigoSalida IS NULL OR @CodigoSalida<>0))
       OR (@Estado=N'Fallida' AND (@CodigoSalida IS NULL OR @CodigoSalida=0))
       OR (@Estado=N'Interrumpida' AND @CodigoSalida=0)
        THROW 51805,N'El código de salida no corresponde al estado final.',1;
    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @Anterior nvarchar(20);
        SELECT @Anterior=Estado FROM etl.Ejecuciones WITH(UPDLOCK,HOLDLOCK) WHERE EjecucionID=@EjecucionID;
        IF @Anterior IS NULL THROW 51806,N'No existe el inicio de esa ejecución.',1;
        IF @Anterior=N'EnCurso'
            UPDATE etl.Ejecuciones SET Estado=@Estado,FinUtc=COALESCE(@FinUtc,SYSUTCDATETIME()),CodigoSalida=@CodigoSalida,Mensaje=@Mensaje
            WHERE EjecucionID=@EjecucionID;
        ELSE IF EXISTS (
            SELECT Estado,CodigoSalida,Mensaje FROM etl.Ejecuciones WHERE EjecucionID=@EjecucionID
            EXCEPT SELECT @Estado,@CodigoSalida,@Mensaje)
            THROW 51807,N'Una ejecución terminada no puede cambiar de resultado.',1;
        -- Si se reenvía el mismo resultado, se conserva también la primera hora de fin.
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
    SELECT EjecucionID,ProcesoID,Intento,TipoCarga,Estado,InicioUtc,FinUtc,CodigoSalida,DuracionMs
    FROM etl.Ejecuciones WHERE EjecucionID=@EjecucionID;
END;
GO
CREATE OR ALTER PROCEDURE etl.usp_ListarEjecuciones
    @Limite int=20
AS
BEGIN
    SET NOCOUNT ON;
    IF @Limite IS NULL OR @Limite NOT BETWEEN 1 AND 200
        THROW 51808,N'El límite debe estar entre 1 y 200.',1;
    SELECT TOP(@Limite) EjecucionID,ProcesoID,Intento,TipoCarga,Paquete,Origen,Estado,InicioUtc,FinUtc,CodigoSalida,DuracionMs,
        LEFT(Mensaje,300) AS Mensaje
    FROM etl.Ejecuciones ORDER BY InicioUtc DESC,EjecucionID DESC;
END;
GO
PRINT N'Registro de ejecuciones preparado. La conexión con SSIS corresponde a la subtarea 6.2.';
