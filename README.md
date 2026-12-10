# Proyecto #3 — Inteligencia de Negocios con BikeStores

## Integrante

**Quiriat Mata Araya — Carné 2023379891**

**Curso:** Bases de Datos II

**Profesor:** Cristian Campos

**Universidad:** Instituto Tecnológico de Costa Rica (TEC)

**Estado del proyecto:** Completo

## Descripción general

Solución de inteligencia de negocios basada en BikeStores para analizar ventas e
inventario. Incluye un almacén de datos, procesos ETL en SSIS, un job de actualización,
un cubo multidimensional en SSAS y dos dashboards en Power BI.

SQL Server se ejecuta en Linux mediante Docker y WSL. SSIS, SSAS y Power BI se ejecutan
en Windows. Es un proyecto independiente de los proyectos anteriores.

## Objetivos alcanzados

- Extracción, transformación y carga de BikeStores al almacén `BikeStoresDW_IntegralSSIS` mediante SSIS.
- Unión de nombres y apellidos de clientes y empleados en un nombre completo.
- Dimensiones de producto, cliente, tienda, empleado, orden y fecha.
- Historial SCD2 para clientes y productos; actualización SCD1 para las demás dimensiones.
- Ventas por línea de orden e inventario mediante capturas diarias.
- Job horario con auditoría, control de ejecuciones simultáneas y recuperación ante fallos.
- Cubo `Ventas` publicado en SSAS, con importes, descuentos, unidades y órdenes distintas.
- Dashboard de Ventas con filtros de cliente, marca y rango de fechas, gráficos y detalle de cantidades.
- Dashboard de Inventario con filtros de sucursal, categoría y marca.
- Comprobaciones de datos y componentes, además de pruebas visuales de los dashboards.

## Tecnologías

| Componente | Tecnología |
| --- | --- |
| Origen y almacén de datos | SQL Server 2022 Developer en Linux |
| Infraestructura | Docker Compose y WSL |
| ETL | SQL Server Integration Services (SSIS) 2022 |
| Programación | Programador de tareas de Windows y Windows PowerShell 5.1 |
| Cubo | SQL Server Analysis Services (SSAS) 2022 multidimensional |
| Dashboards | Power BI Desktop con DirectQuery al DW |

## Cómo ejecutar

Requiere Docker y WSL configurados, SSIS y SSAS instalados, Power BI Desktop y las
bases cargadas. Los archivos locales `.env` y `.env.ssas` contienen la configuración
y las contraseñas del equipo; no se incluyen en Git.

Desde **Windows PowerShell 5.1**, en la raíz del repositorio:

```powershell
powershell.exe -NoProfile -File .\iniciar-reportes.ps1
```

El comando inicia SQL, prepara las vistas y abre `powerbi/BikeStores.pbip`.
**Mantener la ventana abierta durante el uso de los reportes.** Pulsar Enter al finalizar.

En el primer acceso de Power BI, elegir autenticación **Base de datos**:

| Dato | Valor |
| --- | --- |
| Servidor SQL | `127.0.0.1,1436` |
| Base | `BikeStoresDW_IntegralSSIS` |
| Usuario de lectura | `bikestores_ssas` |
| Contraseña | Valor de `SSAS_SQL_PASSWORD` en `.env.ssas` |
| Servidor SSAS | `localhost:2384`, autenticación Windows |
| Base y cubo SSAS | `BikeStoresOLAP` / `Ventas` |

Las credenciales y cualquier aviso de compatibilidad con cifrado se configuran
manualmente en Power BI. No es necesario publicar los reportes en la nube.

Para consultar el estado desde WSL, en la raíz del repositorio:

```bash
bash proyecto.sh estado
bash proyecto.sh verificar-modelo
bash proyecto.sh ver-ejecuciones
```

## Cómo comprobar el proyecto

Desde otra ventana de Windows PowerShell 5.1, en la raíz:

```powershell
# Comprobar programador, modelo SSAS, cubo y reportes: 67 comprobaciones.
powershell.exe -NoProfile -File .\verificar-entrega.ps1

# Iniciar una ejecución real del job y comprobar su resultado.
powershell.exe -NoProfile -File .\ssis\probar-programacion.ps1 -Ejecutar

# Probar SCD1/SCD2 con registros propios que se limpian al terminar.
# Ejecutar cuando no haya otra carga en curso.
powershell.exe -NoProfile -File .\ssis\probar-actualizacion.ps1
```

El job se llama `PRY3-BikeStoresDW-Actualizar`: ejecuta SSIS y después procesa el cubo.
Requiere el equipo encendido y una sesión Windows abierta. Los registros y evidencias
se guardan en `tmp/`, fuera de Git. La revisión visual se registra por separado y
vuelve a quedar pendiente si cambia la definición del reporte.

## Estructura del proyecto

| Archivo o carpeta | Contenido |
| --- | --- |
| `compose.yaml` | SQL Server en Linux y almacenamiento persistente. |
| `proyecto.sh` | Comandos de administración y consulta desde WSL. |
| `sql/` | Origen, modelo dimensional, cargas, reglas SCD, auditoría y vistas. |
| `ssis/` | Paquetes, ejecución, programación y pruebas del ETL. |
| `ssas/` | Modelo, publicación, procesamiento y consultas MDX del cubo. |
| `powerbi/` | Dashboards de Ventas e Inventario y modelo de datos. |
| `iniciar-reportes.ps1` | Arranque de la sesión de demostración. |
| `verificar-entrega.ps1` | Comprobación integral de los componentes. |

## Supuestos y decisiones de diseño

- BikeStores no contiene facturas fiscales: se cuentan **órdenes distintas** como equivalente operativo, sin confundirlas con las líneas de venta.
- Inventario muestra únicamente la **última captura diaria**; no suma existencias de fechas diferentes.
- Se conservan las fechas de orden, requerida y envío. Los envíos sin fecha permanecen nulos.
- Los importes mantienen la moneda del origen. El detalle de Ventas está debajo de los gráficos y se accede desplazando la página.
