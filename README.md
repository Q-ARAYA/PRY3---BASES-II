# Proyecto 3 - Bases de Datos II

Solución de inteligencia de negocios para las ventas y el inventario de BikeStores.
Proyecto independiente de WideWorldImporters y de los nodos del Proyecto 2.

## Tecnología acordada

- SQL Server 2022 Developer en contenedor Linux, administrado desde WSL.
- Bases BikeStores (origen) y BikeStoresDW (almacén), en la misma instancia para esta práctica.
- SSIS, desarrollado con Visual Studio en Windows, para las transformaciones y cargas.
- Ejecución programada del ETL: pendiente elegir el mecanismo compatible con SSIS.
  SQL Server Agent en Linux admite trabajos T-SQL, pero no el subsistema SSIS.
- SSAS en Windows para publicar y procesar el cubo; pendiente de instalación y configuración.
- Power BI Desktop en Windows, conectado al DW, para ambos dashboards.

No se sustituirá SSIS por un ETL solo en SQL sin acordarlo primero.
Fuente de las restricciones de plataforma:
https://learn.microsoft.com/en-us/sql/linux/sql-server-linux-editions-and-components-2022

## Estado actual

Infraestructura validada: Compose y Bash correctos, contenedor healthy y BikeStoresDW ONLINE (29/11/2026).
BikeStores importada y verificada con sus nueve tablas originales (01/12/2026).
Modelo dimensional instalado y verificado en BikeStoresDW (01/12/2026).
Aún no hay datos de negocio cargados en el DW: solo el miembro técnico de cliente 0.
Están pendientes los paquetes ETL, sus actualizaciones históricas, el cubo, el job y los dashboards.

## Estructura

- compose.yaml: instancia Linux y almacenamiento persistente.
- proyecto.sh: comandos de uso desde WSL.
- sql/: 00-inicio.sql prepara el DW, 01-bikestores.sql importa el origen y 02-verificar-origen.sql comprueba sus datos.
- README.md: arranque, diseño y tareas. Se añadirán archivos SSIS, SSAS y Power BI cuando se desarrollen.

## Arranque desde WSL

Entrar a la carpeta:

```bash
cd "/mnt/c/Users/quiri/OneDrive/Documents/Proyectos TEC/Bases II/PRY3---BASES-II"
bash proyecto.sh iniciar
bash proyecto.sh estado
bash proyecto.sh preparar
```

El archivo .env local contiene una contraseña generada para esta instalación.
Si no existe, copiar .env.example a .env y reemplazar su contraseña antes de arrancar.
No reemplazar .env cuando ya haya datos en el volumen.

Si Docker devuelve permiso denegado, ejecutar los comandos como:
`sudo bash proyecto.sh iniciar` (y lo mismo con estado y preparar).

Conexión desde las herramientas Windows:

| Dato | Valor |
| --- | --- |
| Servidor | localhost,1436 |
| Autenticación inicial | SQL Server |
| Usuario inicial de desarrollo | sa |
| Contraseña | MSSQL_SA_PASSWORD del archivo .env local |
| Base del almacén | BikeStoresDW |

La importación de BikeStores ya se completó en esta instalación. El puerto 1436 evita los puertos
1433, 1434 y 1435 del Proyecto 2. Cambiar SQL_PORT en .env si 1436 ya está ocupado.
Para detener conservando datos: `bash proyecto.sh detener`.
Para enviar consultas: `bash proyecto.sh sql < sql/00-inicio.sql`.

## Plan de trabajo

1. [x] Validar el arranque de SQL Server en Linux y crear BikeStoresDW. Herramientas Windows pendientes de comprobar.
2. [x] Obtener, revisar e importar BikeStores y comprobar sus tablas y cantidades.
3. [x] Diseñar y crear el modelo dimensional del DW; doce pruebas reales aprobadas.
4. [ ] Construir en SSIS las transformaciones y cargas iniciales.
5. [ ] Implementar las actualizaciones SCD1 y SCD2 y probarlas con cambios controlados.
6. [ ] Crear el orquestador/job, registros de ejecución y recuperación ante fallos.
7. [ ] Crear y publicar el cubo en SSAS.
8. [ ] Crear los dashboards de ventas e inventario conectados al DW.
9. [ ] Validar indicadores contra BikeStores y preparar la demostración.

## Modelo dimensional: tarea 3

La estructura está en sql/03-modelo-dw.sql, dentro del esquema dw de BikeStoresDW.
Contiene seis dimensiones y dos tablas de hechos relacionadas por claves sustitutas.
No utiliza claves foráneas hacia BikeStores: el DW conserva su independencia del origen.

| Tabla | Origen y finalidad | Actualización |
| --- | --- | --- |
| DimCliente | sales.customers; nombre completo, contacto y dirección | SCD2 |
| DimProducto | production.products, brands y categories; producto, marca y categoría | SCD2 |
| DimEmpleado | sales.staffs; nombre completo, contacto y asignación actual | SCD1 |
| DimTienda | sales.stores; sucursal y ubicación | SCD1 |
| DimOrden | sales.orders; identificador y estado legible | SCD1 |
| DimFecha | Calendario diario con clave AAAAMMDD | Calendario estable, sin versiones SCD2 |
| FactVenta | sales.orders + sales.order_items; una fila por línea de orden | Insertar o actualizar la misma línea |
| FactInventario | production.stocks; captura diaria por tienda y producto | Una captura por día; actualizar al repetir ese día |

La dimensión Fecha no necesita conservar versiones: sus atributos de calendario no cambian.
Se mantiene como dimensión de tipo 1 en el tratamiento de la carga.

### Relaciones

```mermaid
flowchart LR
    Cliente[DimCliente - SCD2] --> Ventas[FactVenta]
    Producto[DimProducto - SCD2] --> Ventas
    Empleado[DimEmpleado - SCD1] --> Ventas
    Tienda[DimTienda - SCD1] --> Ventas
    Orden[DimOrden - SCD1] --> Ventas
    Fecha[DimFecha - calendario diario] -->|orden, requerida, envío| Ventas
    Producto --> Inventario[FactInventario]
    Tienda --> Inventario
    Fecha -->|captura| Inventario
```

Marca y categoría están dentro de DimProducto para mantener un modelo estrella sencillo.
TiendaIDOrigen y GerenteIDOrigen en Empleado son atributos de referencia del origen;
la tienda de cada venta se toma de la orden y se conecta directamente a DimTienda.

### Ventas y medidas

La combinación OrdenKey + NumeroLinea es única: repetir una carga no debe insertar esa línea otra vez.
Cantidad, PrecioUnitario y TasaDescuento vienen de order_items. El descuento es una fracción:
0.10 significa 10%, no 10. Los importes se calculan y almacenan como columnas calculadas persistidas:

- ImporteBruto = Cantidad * PrecioUnitario.
- ImporteDescuento = Cantidad * PrecioUnitario * TasaDescuento.
- ImporteNeto = Cantidad * PrecioUnitario * (1 - TasaDescuento).

Los importes conservan cuatro decimales para reproducir los descuentos del origen.
SSIS debe cargar los valores base, no escribir directamente en estas columnas calculadas.
El precio de la venta proviene de la línea, no del precio de catálogo actual.

La cantidad de órdenes se calcula con COUNT(DISTINCT OrdenKey), nunca contando líneas.
BikeStores no tiene una tabla de facturas: se documenta la orden como equivalente operativo
para el indicador solicitado; no se afirma que exista una factura fiscal independiente.
Los totales de referencia de la tarea 2 incluyen todos los estados. Los dashboards deben
mostrar o permitir filtrar el estado, sin confundir ese total con solo órdenes completadas.

### Fechas y valores ausentes

FactVenta tiene FechaOrdenKey y FechaRequeridaKey obligatorias, y FechaEnvioKey nullable.
Las tres apuntan a DimFecha; en SSAS/Power BI se usarán roles de fecha separados.
No se convertirá una orden sin envío en una fecha inventada ni en la fecha de orden.
La dimensión de calendario se llenará con SSIS; la estructura por sí sola no inserta fechas.

ClienteKey = 0 es el único miembro técnico inicial: "Sin cliente identificado".
Permite representar customer_id NULL sin eliminar esas ventas. Un ID no nulo que no exista
no debe convertirse silenciosamente a 0: la carga deberá reportar la inconsistencia.
Los nombres completos se formarán en el ETL como nombre + espacio + apellidos,
eliminando espacios sobrantes. No se cargan datos personales en esta tarea de estructura.

### Historial SCD2

ClienteID y ProductoID identifican al registro original; ClienteKey y ProductoKey identifican
a su versión. VigenteDesde, VigenteHasta y EsActual describen el intervalo [desde, hasta).
La versión actual termina en 9999-12-31 23:59:59.9999999. Hay un índice único filtrado
que impide tener dos versiones actuales del mismo ID.

En la tarea 5, el ETL cerrará la versión anterior e insertará otra cuando cambien atributos,
dentro de una misma transacción. No debe borrar la anterior ni redirigir las ventas pasadas
a la nueva clave. La verificación detecta intervalos solapados; los CHECK de cada fila y
los índices no sustituyen ese control entre filas ni la prueba del proceso ETL.

El origen solo contiene los valores actuales: la primera carga será una versión inicial
de lo conocido, también para las ventas históricas. No se inventará un historial anterior.
La política exacta del inicio técnico y la resolución de ventas tardías se implementará y
documentará al crear las cargas. Las restricciones del modelo no comprueban por sí solas
la correspondencia temporal entre hechos y versiones: esa responsabilidad es del ETL.

### Inventario

La clave es FechaKey + TiendaKey + ProductoID, para evitar dos capturas del mismo producto
en un día aunque cambie su versión SCD2. ProductoKey selecciona la versión; una relación
compuesta comprueba que esa clave y ProductoID correspondan al mismo producto.
CapturadoEn registra el instante UTC; la fecha de negocio diaria se definirá en el ETL.
Al repetir una carga ese día, se actualizarán cantidad, versión y momento de captura de
la misma fila. No se crea otra captura. La cantidad puede ser cero, pero no negativa.

BikeStores solo contiene existencias actuales; no se fabricarán capturas de años pasados.
El historial comienza al ejecutar las cargas. Inventario es un hecho medible, conectado
a Producto, Tienda y Fecha; no se crea una dimensión artificial de cantidades.
Los inventarios no se suman entre días: para un total de existencias se selecciona una
fecha de captura. En el cubo deberán tratarse como medidas semi-aditivas en el tiempo.

### Comandos del modelo

```bash
bash proyecto.sh iniciar
bash proyecto.sh modelo
bash proyecto.sh verificar-modelo
bash proyecto.sh probar-modelo
```

modelo crea solo las tablas que falten y conserva los datos; no migra automáticamente
versiones incompatibles de tablas existentes. verificar-modelo es de solo lectura.
probar-modelo inserta registros temporales, comprueba doce casos de integridad y revierte
la transacción. Los IDENTITY pueden presentar saltos normales aunque se reviertan esas filas.
Estas pruebas corresponden a la etapa previa a la carga: usan fechas de noviembre/diciembre
de 2026. Cuando SSIS cargue el calendario, sus fixtures deberán reutilizar las fechas existentes.

Pruebas: cálculos monetarios y datos ausentes; unicidad de versiones actuales de cliente y
producto; conservación de referencias históricas; líneas repetidas; clave inexistente;
descuento inválido; captura diaria duplicada incluso con otra versión; versión de producto
incorrecta; existencias negativas; vigencia vacía y clave de calendario inconsistente.

La tarea 3 prepara la estructura SCD2 y prueba sus restricciones. No implementa aún los
paquetes SSIS ni las actualizaciones automáticas SCD1/SCD2 de las tareas 4 y 5.

## Decisiones por confirmar

El documento menciona un cubo aunque no lo separa en la rúbrica; se incluye en el plan.
La fecha escrita es 6 de diciembre de 2025 y debe confirmarse con el profesor.
La arquitectura acordada permite herramientas Windows con servidor de base de datos en Linux.
El orquestador debe ejecutar realmente SSIS: habilitar Agent en el contenedor no resuelve por sí
solo la programación de paquetes.

## Importación de BikeStores: tarea 2

Completada el 01/12/2026 en la instancia Linux del Proyecto 3 (localhost,1436).
Se utilizaron los scripts originales de creación y carga, conservando los avisos de su autor.
No se utilizó el script de borrado incluido en el ZIP.

Fuente indicada en el enunciado:
https://www.sqlservertutorial.net/getting-started/sql-server-sample-database/

Descarga:
https://www.sqlservertutorial.net/wp-content/uploads/SQL-Server-Sample-Database.zip

SHA-256 del ZIP original:
e14d2a18d57c72bbb51772025000ad7df2e2e4db8f6e3b858bc7131f739f7148

Para una instalación nueva, después de iniciar el contenedor, ejecutar:

```bash
bash proyecto.sh importar
bash proyecto.sh verificar
```

importar se detiene si BikeStores ya existe. La estructura y los datos se cargan en una
transacción y se verifican antes de confirmar. Si falla esa transacción, los cambios de tablas
y registros se revierten; la base recién creada puede quedar vacía para inspección.
No borra ni repara automáticamente bases existentes.

verificar es de solo lectura y contrasta el conjunto original; si se agregan datos de prueba
posteriormente, la diferencia de conteos deberá revisarse, no corregirse borrando datos.

| Tabla | Filas verificadas |
| --- | ---: |
| production.brands | 9 |
| production.categories | 7 |
| production.products | 321 |
| production.stocks | 939 |
| sales.customers | 1445 |
| sales.staffs | 10 |
| sales.stores | 3 |
| sales.orders | 1615 |
| sales.order_items | 4722 |

Referencia inicial para validar el futuro DW (todas las órdenes, sin filtrar estado):

- Unidades en líneas de venta: 7078.
- Importe bruto: 8578988.8800.
- Descuento: 889872.3224.
- Importe neto: 7689116.5576.
- Unidades actuales en inventario: 13511.
- Fechas de orden: 2016-01-01 a 2018-12-28.
- Órdenes sin fecha de envío: 170; no se deben inventar sus fechas.

La verificación también comprueba que no haya claves foráneas deshabilitadas o no verificadas.
BikeStoresDW ya tiene el modelo de la tarea 3. La tarea 4 cargará las dimensiones y hechos con SSIS.

## Validación de la tarea 3 (01/12/2026)

- Estructura creada en la instancia real de SQL Server Linux: seis dimensiones y dos hechos.
- Once claves foráneas activas y verificadas; dos índices únicos filtrados para versiones actuales.
- Doce pruebas SQL aprobadas y registros temporales revertidos. Solo permanece el cliente técnico 0.
- Repetir la instalación conserva las tablas y los datos existentes.
- Los nueve conteos y los totales de BikeStores siguen coincidiendo con la referencia de la tarea 2.
- Bash pasó su revisión de sintaxis. El arranque espera también a que las bases existentes estén accesibles,
  porque master puede responder antes de que termine su recuperación tras reiniciar WSL.

Las sesiones que escriban en el DW deben conservar las opciones de SQL del encabezado de
03-modelo-dw.sql (incluidos QUOTED_IDENTIFIER y ARITHABORT). Son necesarias para los índices
filtrados y las columnas calculadas. Se configurarán también en las conexiones del ETL.
La siguiente tarea es construir y ejecutar los paquetes SSIS de carga inicial.
