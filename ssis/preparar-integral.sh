#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
{
  printf '%s\n' "IF DB_ID(N'BikeStoresDW_IntegralSSIS') IS NULL CREATE DATABASE BikeStoresDW_IntegralSSIS;" 'GO'
  sed 's/^USE BikeStoresDW;/USE BikeStoresDW_IntegralSSIS;/' sql/03-modelo-dw.sql
} | bash proyecto.sh sql
bash proyecto.sh preparar-reportes
