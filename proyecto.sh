#!/usr/bin/env bash
# Ejecutar desde WSL: bash proyecto.sh iniciar|estado|preparar|importar|verificar|modelo|verificar-modelo|probar-modelo|preparar-etl|verificar-carga|preparar-scd|verificar-scd|probar-scd|preparar-registro|ver-ejecuciones|probar-registro|preparar-recuperacion|preparar-reportes|sql|detener
set -euo pipefail
cd -- "$(dirname -- "$0")"
case "${1:-}" in
  iniciar)
    docker compose up -d --wait --wait-timeout 240
    echo "Esperando que las bases existentes estén accesibles..."
    for intento in {1..30}; do
      if printf '%s\n' "IF DB_ID(N'BikeStores') IS NOT NULL EXEC(N'USE BikeStores; SELECT 1;'); IF DB_ID(N'BikeStoresDW') IS NOT NULL EXEC(N'USE BikeStoresDW; SELECT 1;');" | bash proyecto.sh sql >/dev/null 2>&1; then
        echo "SQL Server y bases disponibles."
        exit 0
      fi
      sleep 2
    done
    echo "Las bases aún no están disponibles; revisar docker compose logs sqlserver." >&2
    exit 1
    ;;
  estado)
    docker compose ps
    ;;
  importar)
    bash proyecto.sh sql < sql/01-bikestores.sql
    ;;
  verificar)
    bash proyecto.sh sql < sql/02-verificar-origen.sql
    ;;
  modelo)
    bash proyecto.sh sql < sql/03-modelo-dw.sql
    bash proyecto.sh verificar-modelo
    ;;
  verificar-modelo)
    bash proyecto.sh sql < sql/04-verificar-modelo.sql
    ;;
  probar-modelo)
    bash proyecto.sh sql < sql/05-probar-modelo.sql
    bash proyecto.sh verificar-modelo
    ;;
  preparar-etl)
    bash proyecto.sh sql < sql/06-etl-inicial.sql
    ;;
  verificar-carga)
    bash proyecto.sh sql < sql/07-verificar-carga.sql
    ;;
  preparar-scd)
    bash proyecto.sh preparar-etl
    bash proyecto.sh sql < sql/09-actualizar-scd.sql
    ;;
  verificar-scd)
    printf '%s\n' 'USE BikeStoresDW; EXEC etl.usp_VerificarActualizacion;' | bash proyecto.sh sql
    bash proyecto.sh verificar-modelo
    ;;
  probar-scd)
    bash proyecto.sh sql < sql/10-probar-scd.sql
    bash proyecto.sh verificar-scd
    ;;
  preparar-registro)
    bash proyecto.sh sql < sql/11-registro-ejecuciones.sql
    ;;
  ver-ejecuciones)
    printf '%s\n' 'USE BikeStoresDW; EXEC etl.usp_ListarEjecuciones;' | bash proyecto.sh sql
    ;;
  probar-registro)
    bash proyecto.sh sql < sql/12-probar-registro.sql
    ;;
  preparar-recuperacion)
    bash proyecto.sh preparar-registro
    bash proyecto.sh sql < sql/13-recuperacion.sql
    bash proyecto.sh preparar-scd
    ;;
  preparar-reportes)
    bash proyecto.sh sql < sql/14-reportes.sql
    ;;
  sql|preparar)
    if [ "${1}" = preparar ]; then
      bash proyecto.sh sql < sql/00-inicio.sql
    else
      docker compose exec -T sqlserver sh -c '
        export SQLCMDPASSWORD="$MSSQL_SA_PASSWORD"
        exec /opt/mssql-tools18/bin/sqlcmd -S localhost -U sa -C -I -b
      '
    fi
    ;;
  detener)
    docker compose stop
    ;;
  *)
    echo "Uso: bash proyecto.sh iniciar|estado|preparar|importar|verificar|modelo|verificar-modelo|probar-modelo|preparar-etl|verificar-carga|preparar-scd|verificar-scd|probar-scd|preparar-registro|ver-ejecuciones|probar-registro|preparar-recuperacion|preparar-reportes|sql|detener"
    exit 1
    ;;
esac
