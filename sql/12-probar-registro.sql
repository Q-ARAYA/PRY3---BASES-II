-- Subtarea 6.1: pruebas del registro, sin ejecutar SSIS ni dejar filas de prueba.
USE BikeStoresDW;
GO
SET NOCOUNT ON;
SELECT * INTO #Antes FROM etl.Ejecuciones;
DECLARE @ID uniqueidentifier, @Fin datetime2(7), @Pruebas int=0, @ErrorEsperado bit;

-- Inicio y fin normales, con reenvíos que no duplican ni cambian el resultado.
BEGIN TRY
    BEGIN TRANSACTION;
    EXEC etl.usp_RegistrarInicio @TipoCarga=N'Actualizacion',@Origen=N'Prueba',@EjecucionID=@ID OUTPUT;
    IF NOT EXISTS(SELECT 1 FROM etl.Ejecuciones WHERE EjecucionID=@ID AND Estado=N'EnCurso'
        AND FinUtc IS NULL AND CodigoSalida IS NULL AND Paquete=N'Actualizacion.dtsx')
        THROW 51900,N'No se creó correctamente el inicio.',1;
    SET @Pruebas+=1;
    EXEC etl.usp_RegistrarInicio @TipoCarga=N'Actualizacion',@Origen=N'Prueba',@EjecucionID=@ID OUTPUT;
    IF (SELECT COUNT(*) FROM etl.Ejecuciones WHERE EjecucionID=@ID)<>1
        THROW 51901,N'Reenviar el inicio duplicó el registro.',1;
    SET @Pruebas+=1;
    EXEC etl.usp_RegistrarFin @EjecucionID=@ID,@Estado=N'Correcta',@CodigoSalida=0;
    SELECT @Fin=FinUtc FROM etl.Ejecuciones WHERE EjecucionID=@ID;
    IF NOT EXISTS(SELECT 1 FROM etl.Ejecuciones WHERE EjecucionID=@ID AND Estado=N'Correcta'
        AND FinUtc>=InicioUtc AND DuracionMs>=0 AND CodigoSalida=0)
        THROW 51902,N'No se registró correctamente el éxito y la duración.',1;
    SET @Pruebas+=1;
    EXEC etl.usp_RegistrarFin @EjecucionID=@ID,@Estado=N'Correcta',@CodigoSalida=0;
    IF NOT EXISTS(SELECT 1 FROM etl.Ejecuciones WHERE EjecucionID=@ID AND FinUtc=@Fin)
        THROW 51903,N'Reenviar el fin cambió la hora.',1;
    SET @Pruebas+=1;
    ROLLBACK TRANSACTION;
END TRY
BEGIN CATCH
    IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;

BEGIN TRY
    BEGIN TRANSACTION;
    SET @ID=NULL;
    EXEC etl.usp_RegistrarInicio @TipoCarga=N'Inicial',@Origen=N'Prueba',@EjecucionID=@ID OUTPUT;
    EXEC etl.usp_RegistrarFin @EjecucionID=@ID,@Estado=N'Fallida',@CodigoSalida=1,@Mensaje=N'Error simulado: conexión no disponible.';
    IF NOT EXISTS(SELECT 1 FROM etl.Ejecuciones WHERE EjecucionID=@ID AND Estado=N'Fallida'
        AND CodigoSalida=1 AND Mensaje=N'Error simulado: conexión no disponible.' AND Paquete=N'CargaInicial.dtsx')
        THROW 51904,N'No se conservó el error registrado.',1;
    SET @Pruebas+=1;
    ROLLBACK TRANSACTION;
END TRY
BEGIN CATCH
    IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;

BEGIN TRY
    BEGIN TRANSACTION;
    SET @ID=NULL;
    EXEC etl.usp_RegistrarInicio @TipoCarga=N'Actualizacion',@Origen=N'Prueba',@EjecucionID=@ID OUTPUT;
    EXEC etl.usp_RegistrarFin @EjecucionID=@ID,@Estado=N'Interrumpida',@Mensaje=N'El proceso terminó sin resultado conocido.';
    IF NOT EXISTS(SELECT 1 FROM etl.Ejecuciones WHERE EjecucionID=@ID AND Estado=N'Interrumpida'
        AND CodigoSalida IS NULL AND FinUtc IS NOT NULL)
        THROW 51905,N'No se puede representar una interrupción con código desconocido.',1;
    SET @Pruebas+=1;
    ROLLBACK TRANSACTION;
END TRY
BEGIN CATCH
    IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;

SET @ErrorEsperado=0;
BEGIN TRY
    BEGIN TRANSACTION;
    SET @ID=NULL;
    EXEC etl.usp_RegistrarInicio @TipoCarga=N'Actualizacion',@Origen=N'Prueba',@EjecucionID=@ID OUTPUT;
    EXEC etl.usp_RegistrarFin @EjecucionID=@ID,@Estado=N'Correcta',@CodigoSalida=0;
    EXEC etl.usp_RegistrarFin @EjecucionID=@ID,@Estado=N'Fallida',@CodigoSalida=1;
END TRY
BEGIN CATCH
    IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
    IF ERROR_NUMBER()<>51807 THROW;
    SET @ErrorEsperado=1;
END CATCH;
IF @ErrorEsperado=0
BEGIN
    IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
    THROW 51906,N'Se pudo cambiar una ejecución ya terminada.',1;
END;
SET @Pruebas+=1;

SET @ErrorEsperado=0;
BEGIN TRY
    BEGIN TRANSACTION;
    SET @ID=NULL;
    EXEC etl.usp_RegistrarInicio @TipoCarga=N'Inicial',@Origen=N'Prueba',@EjecucionID=@ID OUTPUT;
    EXEC etl.usp_RegistrarInicio @TipoCarga=N'Actualizacion',@Origen=N'Prueba',@EjecucionID=@ID OUTPUT;
END TRY
BEGIN CATCH
    IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
    IF ERROR_NUMBER()<>51802 THROW;
    SET @ErrorEsperado=1;
END CATCH;
IF @ErrorEsperado=0
BEGIN
    IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
    THROW 51907,N'Se reutilizó el ID para otra carga.',1;
END;
SET @Pruebas+=1;

SET @ErrorEsperado=0;
BEGIN TRY
    SET @ID=NEWID();
    EXEC etl.usp_RegistrarFin @EjecucionID=@ID,@Estado=N'Correcta',@CodigoSalida=0;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER()<>51806 THROW;
    SET @ErrorEsperado=1;
END CATCH;
IF @ErrorEsperado=0 THROW 51908,N'Se cerró una ejecución sin inicio.',1;
SET @Pruebas+=1;

SET @ErrorEsperado=0;
BEGIN TRY
    EXEC etl.usp_RegistrarFin @EjecucionID=@ID,@Estado=N'Correcta',@CodigoSalida=1;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER()<>51805 THROW;
    SET @ErrorEsperado=1;
END CATCH;
IF @ErrorEsperado=0 THROW 51909,N'Se aceptó un éxito con código de error.',1;
SET @Pruebas+=1;

SET @ErrorEsperado=0;
BEGIN TRY
    EXEC etl.usp_RegistrarInicio @TipoCarga=N'Desconocida',@Origen=N'Prueba';
END TRY
BEGIN CATCH
    IF ERROR_NUMBER()<>51800 THROW;
    SET @ErrorEsperado=1;
END CATCH;
IF @ErrorEsperado=0 THROW 51910,N'Se aceptó un tipo inválido.',1;
SET @Pruebas+=1;

SET @ErrorEsperado=0;
BEGIN TRY
    EXEC etl.usp_ListarEjecuciones @Limite=0;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER()<>51808 THROW;
    SET @ErrorEsperado=1;
END CATCH;
IF @ErrorEsperado=0 THROW 51911,N'Se aceptó un límite inválido.',1;
SET @Pruebas+=1;

IF EXISTS(SELECT * FROM etl.Ejecuciones EXCEPT SELECT * FROM #Antes)
   OR EXISTS(SELECT * FROM #Antes EXCEPT SELECT * FROM etl.Ejecuciones)
    THROW 51912,N'Las pruebas alteraron el historial o dejaron filas de prueba.',1;
SELECT @Pruebas AS PruebasAprobadas,N'Historial conservado, registros de prueba revertidos' AS Limpieza;
GO
