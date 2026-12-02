# Proyecto 3 - Bases de Datos II

Solución de inteligencia de negocios para las ventas y el inventario de BikeStores.
Proyecto independiente de WideWorldImporters y de los nodos del Proyecto 2.

## Tecnología acordada

- SQL Server 2022 Developer en contenedor Linux, administrado desde WSL.
- Bases BikeStores (origen) y BikeStoresDW (almacén), en la misma instancia para esta práctica.
- SSIS 2022 Developer en Windows para las transformaciones y cargas. Paquete generado con el SDK de Microsoft; Visual Studio con su extensión SSIS permite editarlo gráficamente.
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
Carga inicial real completada mediante SSIS con resultado Success (01/12/2026, hora de Costa Rica).
El DW contiene dimensiones y hechos de BikeStores, además del cliente técnico 0.
Actualización SCD1/SCD2 implementada y ejecutada con SSIS (02/12/2026).
Están pendientes el cubo, el job y los dashboards.

## Estructura

- compose.yaml: instancia Linux y almacenamiento persistente.
- proyecto.sh: comandos de uso desde WSL.
- sql/: 00-inicio.sql prepara el DW, 01-bikestores.sql importa el origen y 02-verificar-origen.sql comprueba sus datos.
- ssis/: CargaInicial.dtsx, Actualizacion.dtsx, generador, lanzador y prueba integral; paquetes sin contraseñas guardadas.
- README.md: arranque, diseño y tareas. SSAS y Power BI se añadirán en sus tareas.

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
4. [x] Ejecutar la carga inicial en SSIS: paquete Success, conteos y totales contrastados con BikeStores.
5. [x] Implementar SCD1/SCD2; 17 comprobaciones SSIS, dos pruebas de rollback y doce de integridad aprobadas.
6. [ ] Crear el orquestador/job, registros de ejecución y recuperación ante fallos. Subtarea 6.1 completada; faltan 6.2 a 6.5.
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

En la actualización de la tarea 5, el ETL cierra la versión anterior e inserta otra cuando cambian atributos,
dentro de una misma transacción. No debe borrar la anterior ni redirigir las ventas pasadas
a la nueva clave. La verificación detecta intervalos solapados; los CHECK de cada fila y
los índices no sustituyen ese control entre filas ni la prueba del proceso ETL.

El origen solo contiene los valores actuales: la primera carga será una versión inicial
de lo conocido, también para las ventas históricas. No se inventará un historial anterior.
La política del inicio técnico y la resolución de ventas tardías están documentadas en la tarea 5. Las restricciones del modelo no comprueban por sí solas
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
Estas pruebas reutilizan las fechas existentes del calendario, si ya fue cargado; sus registros
de prueba se revierten y no reemplazan filas de negocio.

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
La carga inicial SSIS se completó en la tarea 4 y las actualizaciones en la tarea 5. Sigue la orquestación de la tarea 6.

## ETL inicial en SSIS: tarea 4

El paquete real ssis/CargaInicial.dtsx se genera con el SDK de SSIS 2022, no es una lista
de instrucciones para construirlo manualmente. Usa diez tareas encadenadas por éxito:

1. Preparar: tomar un bloqueo de sesión, comprobar que el DW no tiene carga de negocio y limpiar solo staging.
2. Clientes: origen OLE DB, columna derivada NombreCompleto y destino etl.Clientes.
3. Productos: unir productos, marcas y categorías y escribir etl.Productos.
4. Tiendas: extraer sucursales a etl.Tiendas.
5. Empleados: origen OLE DB, columna derivada NombreCompleto y destino etl.Empleados.
6. Órdenes: conservar estados, referencias y las tres fechas; envío admite NULL.
7. Líneas: extraer cantidad, precio y descuento como fracción, sin redondeos prematuros.
8. Inventario: extraer existencias actuales sin fabricar capturas antiguas.
9. Calendario: generar días entre la menor fecha del origen y la mayor fecha requerida/envío/captura.
10. Publicar: resolver claves sustitutas e insertar dimensiones y hechos en una única transacción SQL.

Los ocho flujos tienen origen y destino OLE DB reales. Los dos nombres completos se calculan
en componentes Derived Column con TRIM(Nombre) + " " + TRIM(Apellidos). Las conversiones
a Unicode y el enriquecimiento de producto están en las consultas de origen de los flujos.
La publicación SQL no reemplaza la extracción ni esas transformaciones de SSIS.

### Preparación y ejecución

Desde WSL, en la raíz del proyecto:

```bash
bash proyecto.sh iniciar
bash proyecto.sh preparar-etl
```

Desde Windows PowerShell 5.1 x64, en la raíz del mismo proyecto:

```powershell
powershell.exe -NoProfile -File .\ssis\generar.ps1
powershell.exe -NoProfile -File .\ssis\ejecutar.ps1 -Validar
powershell.exe -NoProfile -File .\ssis\ejecutar.ps1
```

El generador requiere conexión porque obtiene los metadatos reales de origen y staging.
El paquete se entrega sin contraseña. El lanzador la lee de .env, la inyecta solo en memoria
y no vuelve a guardar el paquete. No pasar contraseñas como argumentos de dtexec ni agregarlas al XML.
La conexión usa 127.0.0.1 y SQL_PORT para evitar problemas de resolución de localhost entre Windows y WSL.

Después de la ejecución completa, comprobar desde WSL:

```bash
bash proyecto.sh verificar-carga
bash proyecto.sh verificar-modelo
```

Las verificaciones contrastan conteos, cada línea de venta y sus referencias, las fechas nulas,
los nombres completos, cada cantidad de inventario y los tres importes contra BikeStores.
Solo el cliente técnico se excluye del conteo de clientes del origen.

### Límites de esta primera carga

- Es inicial, no incremental. Repetirla sobre un DW cargado falla antes de limpiar staging y no borra negocio.
- Un fallo antes de publicar deja únicamente preparación; se puede volver a intentar si el DW sigue vacío.
- Un fallo durante la publicación revierte dimensiones y hechos juntos; no deja medio DW cargado.
- El bloqueo requiere RetainSameConnection en Destino, ya configurado en el paquete. Evita dos cargas iniciales simultáneas.
- La fecha diaria de captura se fija al comenzar en hora de Costa Rica (UTC-6); el instante se guarda en UTC.
- El inicio 1900-01-01 de versiones iniciales es técnico: no afirma reconstruir el estado real de 2016.
- La extracción inicial debe hacerse con BikeStores sin cambios simultáneos. Las consultas de origen son seriales,
  no una instantánea global entre las ocho tablas. La validación detecta las diferencias comprobadas y revierte;
  no se promete aislamiento completo frente a cualquier cambio concurrente de atributos del origen.
- Este paquete inicial no crea versiones nuevas; Actualizacion.dtsx implementa los cambios SCD1/SCD2 de la tarea 5.
- La tarea 6 implementará programación y registro histórico de ejecuciones. ControlInicial es solo el estado de este lote.

### Herramientas y validación del entorno

Para ejecutar los flujos se necesita Integration Services completo de SQL Server 2022 Developer
en Windows. Tener DTExec y las DLL del asistente de importación de SQL Express no es suficiente.
La instalación parcial anterior rechazaba los flujos por falta de SSIS completo. Esa incidencia quedó
resuelta: el registro de instalación terminó Passed, FEATURES=IS y código 0. Con la instalación
completa, el mismo paquete validó y ejecutó sus ocho flujos con resultado Success.

Fuente de Microsoft:
https://learn.microsoft.com/en-us/sql/integration-services/install-windows/install-integration-services

Visual Studio no se detectó instalado. Para editar gráficamente, instalar Visual Studio 2022 y
SQL Server Integration Services Projects; crear un proyecto SSIS y agregar el paquete existente.
El servidor de las bases sigue en Linux; SSIS ejecuta los flujos desde Windows.

Pruebas del 01/12/2026: generación mediante SDK y validación del paquete aprobadas. La publicación
SQL pasó cuatro pruebas reversibles: preparación incompleta, rollback ante descuento inválido,
rollback ante marca incorrecta y publicación correcta con los conteos/totales del origen. Estas pruebas no cuentan como ejecución SSIS.
Su script es sql/08-probar-publicacion.sql, solo para un DW todavía sin carga de negocio:

```bash
bash proyecto.sh sql < sql/08-probar-publicacion.sql
```

Los fixtures de esa prueba se cargan con SQL dentro de transacciones y se revierten al final.
No usar ese script para cargar el DW: la carga real se realiza con el paquete .dtsx.

Instalación de SSIS: los intentos iniciales de elevación y la pantalla opcional de Azure fallaron.
El usuario completó después la instalación Developer de Integration Services. El registro de
SQL Server Setup confirmó Passed para IS. La base de datos sigue en Linux.

## Carga inicial real completada (01/12/2026)

Ejecución mediante ssis/ejecutar.ps1, usando el runtime SSIS 2022 Developer de Windows:
validación Success y ejecución Success. No se utilizó el fixture SQL para dejar datos cargados.

| Tabla del DW | Filas |
| --- | ---: |
| DimFecha | 3988 |
| DimCliente | 1446 (1445 reales + miembro técnico 0) |
| DimProducto | 321 |
| DimTienda | 3 |
| DimEmpleado | 10 |
| DimOrden | 1615 |
| FactVenta | 4722 |
| FactInventario | 939 |

La captura corresponde al 01/12/2026 de Costa Rica. El instante guardado es
2026-12-02 05:35:39.2947553 UTC (01/12/2026 23:35:39 de Costa Rica).
Publicada=1. Inventario: 13511 unidades.

Contrastes independientes después de ejecutar SSIS:

- 1615 órdenes distintas, 4722 líneas y 7078 unidades vendidas.
- Bruto 8578988.8800, descuento 889872.3224 y neto 7689116.5576, iguales al origen.
- Nombres completos, atributos de dimensiones, claves, fechas e inventario verificados contra BikeStores.
- Doce pruebas de integridad aprobadas también con el calendario y hechos ya cargados; fixtures revertidos.
- Una segunda ejecución SSIS se rechazó porque el DW ya tiene datos, antes de limpiar staging.
- El archivo del paquete conserva su SHA-256 después de ejecutarse: la contraseña solo se inyectó en memoria.
- Los nueve conteos y medidas del origen siguen intactos.

La carga inicial no se debe volver a ejecutar para actualizar datos. Actualizacion.dtsx implementa
las actualizaciones y el historial SCD1/SCD2. La programación automática corresponde a la tarea 6.

## Actualizaciones SCD1 y SCD2: tarea 5 (02/12/2026)

Implementadas y probadas con el paquete real ssis/Actualizacion.dtsx. Reutiliza los ocho
flujos de extracción y las columnas derivadas del paquete inicial. No hace una carga completa
del DW: extrae todas las filas a staging y publica únicamente altas/cambios sin reconstruir hechos
ni dimensiones. La extracción es completa; la aplicación al DW es incremental.

### Archivos y comandos

- sql/09-actualizar-scd.sql: inicio, publicación y verificación de las actualizaciones.
- sql/06-etl-inicial.sql: staging y comprobación común; ahora acepta la fecha de captura a verificar.
- sql/10-probar-scd.sql: dos pruebas reversibles de rollback sobre un DW cargado.
- ssis/generar.ps1 -Actualizar: genera Actualizacion.dtsx, conservando el paquete inicial.
- ssis/ejecutar.ps1 -Actualizar: ejecuta la actualización real.
- ssis/probar-actualizacion.ps1: prueba integral con registros propios y limpieza automática.

Desde WSL, una vez actualizado el código:

```bash
bash proyecto.sh iniciar
bash proyecto.sh preparar-scd
```

Desde Windows PowerShell 5.1 x64, en la raíz del proyecto:

```powershell
powershell.exe -NoProfile -File .\ssis\generar.ps1 -Actualizar
powershell.exe -NoProfile -File .\ssis\ejecutar.ps1 -Actualizar -Validar
powershell.exe -NoProfile -File .\ssis\ejecutar.ps1 -Actualizar
```

No es necesario regenerar el paquete en cada ejecución si no cambió su definición.
El comando verificar-carga elige la última actualización publicada; si aún no hay una, utiliza
la captura inicial. verificar-scd consulta explícitamente la actualización y la estructura.

```bash
bash proyecto.sh verificar-scd
bash proyecto.sh verificar-carga
```

### Qué hace cada tipo

SCD1 en Tienda, Empleado y Orden actualiza atributos conservando la clave sustituta e inserta
los identificadores nuevos. Fecha conserva su clave AAAAMMDD; agrega los días que falten y
mantiene sus atributos de calendario, sin generar versiones históricas de un mismo día.

SCD2 en Cliente y Producto compara todos los atributos de negocio con la versión actual.
EXCEPT distingue NULL de un valor; las cadenas se comparan como bytes para detectar también
cambios de mayúsculas y espacios. Si no cambió nada, la versión no se toca. Si cambió:

1. Cierra la anterior con VigenteHasta igual al instante UTC del lote y EsActual=0.
2. Inserta la nueva con otra clave sustituta, VigenteDesde igual a ese mismo instante y EsActual=1.

El índice filtrado mantiene una sola versión actual. El cliente técnico 0 se reserva para
órdenes sin cliente y nunca se sobrescribe con un identificador 0 procedente del origen.
La hora del lote debe ser posterior a las versiones existentes; si el reloj retrocede se rechaza.
Repetir una extracción sin cambios no añade versiones, ni siquiera después de volver a NULL.

### Ventas históricas y correcciones

Una venta ya cargada conserva ClienteKey y ProductoKey cuando sus identificadores de origen
y su fecha de orden no cambiaron. Cambiar el teléfono del cliente o el precio de catálogo no
redirige ventas pasadas a las versiones actuales ni cambia sus precios de venta.

Cantidad, precio de línea, descuento, estado de orden, empleado, tienda y fechas pueden
corregirse desde el origen. Se actualiza la misma VentaKey y se recalculan sus importes.
Si cambia el ID de cliente/producto o la fecha de orden, se vuelve a resolver la versión.

Para una línea nueva o una referencia corregida:

- Si su fecha es hoy o futura, se usa la versión conocida al extraer; no se inventa el futuro.
- Si es de un día anterior, se busca el intervalo vigente al inicio de ese día de Costa Rica (06:00 UTC).
- Si ese día precede a toda versión observada, se usa la primera conocida para ese ID.

BikeStores solo guarda la fecha de orden, no la hora. Estas reglas son una política explícita,
no una afirmación de conocer la hora real de cada venta ni los atributos anteriores a observarlos.
Las dimensiones originales tienen inicio técnico 1900-01-01; los IDs nuevos observados después
de la carga inicial comienzan en el instante de su primera extracción.

### Inventario y fallos

Una nueva fecha crea una captura por tienda/producto. Repetir el mismo día actualiza cantidad,
instante y versión del producto en esa misma fila. Los días anteriores quedan intactos.
No sumar existencias de distintos días para calcular el inventario actual.

Ambos paquetes toman el mismo bloqueo de sesión y comparten staging. Una segunda sesión no
puede empezar a limpiarlo mientras otra extrae. Todos los cambios de negocio, incluidos cierre
e inserción de versiones, se publican en una sola transacción; un error los revierte juntos.
ControlActualizacion registra el último intento y Publicada=0 si no termina. No es un historial
de ejecuciones ni una promesa de conservar el estado de control de un intento anterior:
el registro histórico y la programación se implementarán en la tarea 6.

La carga rechaza bajas físicas de dimensiones u órdenes/líneas presentes en el DW: no borra
silenciosamente historia. Esas bajas requieren una política adicional. Si desaparece una fila
de inventario dentro de una captura del mismo día, la comparación final también rechaza el
lote completo. Debe extraerse BikeStores sin cambios simultáneos, como en la carga inicial.

### Pruebas y evidencia

Para repetir las pruebas de publicación, después de una actualización correcta y con el origen estable:

```bash
bash proyecto.sh probar-scd
```

Para probar los cambios reales de SSIS (desde Windows PowerShell):

```powershell
powershell.exe -NoProfile -File .\ssis\probar-actualizacion.ps1
```

La prueba crea su propio cliente, producto, tienda, empleado, órdenes y existencias, con un GUID
de identificación. Cambia solo esos registros y al final los elimina del origen y del DW.
Antes de limpiar comprueba su propiedad y las referencias para no eliminar datos ajenos.
Los IDENTITY pueden quedar con saltos normales, también por caché y reinicios de SQL Server.

Ejecución aprobada: tmp/SCD5_bf6044470aff4065b7a0802a3f5c7689.json, estado Passed y limpieza true.
Ese archivo local no se sube a Git. Incluye 17 comprobaciones: nombres, altas, cambios SCD1/SCD2,
NULL, mayúsculas, intervalos contiguos, hechos históricos, líneas tardías, ventas de hoy,
correcciones, reintentos, captura diaria única, capturas pasadas y exclusión entre sesiones.
La huella SHA-256 de todas las columnas de las ventas originales coincidió antes y después.

Además pasaron dos pruebas SQL que fuerzan extracción incompleta y error de venta después
de cambiar una versión: dimensiones, hechos y metadatos del fixture quedan exactamente iguales.
Esas pruebas usan una transacción exterior para revertir también su preparación de control.
Las doce pruebas de integridad del modelo siguen aprobadas y BikeStores conserva sus nueve
conteos y los totales originales.

Estado final sin fixtures: 1446 filas de DimCliente (incluye el técnico), 321 productos, 3 tiendas,
10 empleados, 1615 órdenes y 4722 líneas. Calendario: 3989 días. Inventario: 1878 filas,
correspondientes a dos capturas de 939 registros (01 y 02/12/2026); la última tiene 13511 unidades.
Los importes siguen en bruto 8578988.8800, descuento 889872.3224 y neto 7689116.5576.

La tarea 6 se desarrolla por subtareas; el registro SQL de 6.1 está preparado y la conexión del lanzador corresponde a 6.2.

## Tarea 6: orquestación, dividida en subtareas

Se avanza una por una. La tarea completa todavía no está terminada.

- [x] 6.1 Registro SQL de ejecuciones: inicio, fin, resultado, duración y error.
- [ ] 6.2 Conectar el lanzador SSIS con el registro y comprobar ejecuciones reales registradas.
- [ ] 6.3 Reintentos controlados y recuperación de fallos/interrupciones.
- [ ] 6.4 Programar la ejecución en Windows, donde está instalado el runtime SSIS.
- [ ] 6.5 Probar el proceso completo, ejecución programada, errores y recuperación.

### 6.1 Registro SQL completado (02/12/2026)

sql/11-registro-ejecuciones.sql crea etl.Ejecuciones y tres procedimientos. No altera el
modelo dimensional ni ejecuta los paquetes. Se puede instalar de nuevo sin borrar su historial.

| Dato | Significado |
| --- | --- |
| EjecucionID | GUID para identificar una ejecución y reconocer reenvíos de la misma solicitud. |
| TipoCarga / Paquete | Inicial o Actualizacion; el nombre del paquete se deriva del tipo. |
| Origen | Manual, Programador o Prueba. |
| Estado | EnCurso, Correcta, Fallida o Interrumpida. |
| InicioUtc / FinUtc | Fechas del servidor en UTC; FinUtc está vacío mientras siga en curso. |
| CodigoSalida | 0 significa éxito; una falla tiene código distinto de 0; una interrupción puede no tener código conocido. |
| Mensaje | Detalle de hasta 2000 caracteres; el listado muestra los primeros 300. |
| DuracionMs | Duración calculada al terminar; NULL si todavía no tiene fin. |

Las operaciones son:

- etl.usp_RegistrarInicio: genera o recibe el ID y registra el estado EnCurso. Reenviar el
  mismo ID con el mismo tipo y origen devuelve el registro existente, sin abrirlo otra vez.
- etl.usp_RegistrarFin: cierra como Correcta, Fallida o Interrumpida. No permite éxito con
  código de error, ni cerrar un ID inexistente, ni cambiar el resultado ya cerrado.
  Reenviar exactamente el mismo resultado conserva la primera hora de fin.
- etl.usp_ListarEjecuciones: consulta las últimas 20; admite un límite entre 1 y 200.

Cada intento que se quiera registrar como una ejecución distinta necesita un ID nuevo.
No se borran los resultados fallidos para reemplazarlos por éxitos. La vinculación de
intentos y los reintentos automáticos se diseñarán en 6.3.

Desde WSL, en la raíz:

```bash
bash proyecto.sh iniciar
bash proyecto.sh preparar-registro
bash proyecto.sh probar-registro
bash proyecto.sh ver-ejecuciones
```

Para consultar un mensaje completo desde SQL:

```sql
USE BikeStoresDW;
SELECT EjecucionID,Estado,InicioUtc,FinUtc,CodigoSalida,Mensaje
FROM etl.Ejecuciones
ORDER BY InicioUtc DESC;
```

Pasaron doce comprobaciones reales del registro: inicio, reenvío de inicio, fin correcto,
reenvío de fin, error con mensaje, interrupción sin código conocido, resultado cerrado
inmutable, ID reutilizado para otro tipo, cierre sin inicio, éxito con código inválido,
tipo inválido y límite inválido. Todas las filas de prueba fueron revertidas.
La reinstalación conserva la tabla y la verificación del DW sigue aprobada.

Es normal que el historial siga vacío en esta etapa. No se inventan registros de cargas
anteriores: el lanzador aún no llama a estos procedimientos. Eso corresponde a 6.2.
Interrumpida es un estado disponible, no un detector automático de procesos muertos;
esa detección y la recuperación se implementarán en 6.3.

La conexión del lanzador deberá registrar solo errores depurados, sin contraseñas ni
cadenas de conexión completas. Esta tabla no redacta secretos automáticamente.
El siguiente paso es 6.2: conectar y probar el registro con SSIS.
