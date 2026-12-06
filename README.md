# Proyecto 3 - Bases de Datos II

Solución de inteligencia de negocios para las ventas y el inventario de BikeStores.
Proyecto independiente de WideWorldImporters y de los nodos del Proyecto 2.

## Tecnología acordada

- SQL Server 2022 Developer en contenedor Linux, administrado desde WSL.
- Bases BikeStores (origen) y BikeStoresDW (almacén), en la misma instancia para esta práctica.
- SSIS 2022 Developer en Windows para las transformaciones y cargas. Paquete generado con el SDK de Microsoft; Visual Studio con su extensión SSIS permite editarlo gráficamente.
- Ejecución programada del ETL: Programador de tareas de Windows, cada hora, con SSIS Windows y SQL en Linux.
  SQL Server Agent en Linux admite trabajos T-SQL, pero no el subsistema SSIS.
- SSAS 2022 Developer multidimensional instalado en Windows; cubo Ventas publicado y procesado en localhost:2384.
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
Job registrado y validado por horario con fallos y recuperación (tarea 6 completa). Cubo SSAS publicado, procesado y contrastado contra SQL (tarea 7 completa). Dashboards conectados y verificados en Desktop, con filtros contrastados contra SQL y detalle de importes/unidades (06/12/2026).

## Estructura

- compose.yaml: instancia Linux y almacenamiento persistente.
- proyecto.sh: comandos de uso desde WSL.
- sql/: 00-inicio.sql prepara el DW, 01-bikestores.sql importa el origen y 02-verificar-origen.sql comprueba sus datos.
- ssis/: CargaInicial.dtsx, Actualizacion.dtsx, generador, lanzador y prueba integral; paquetes sin contraseñas guardadas.
- ssas/: modelo multidimensional, definición XMLA, instalador, publicación/procesamiento y consultas MDX.
- powerbi/: proyecto BikeStores.pbip, dos páginas, modelo DirectQuery, generador y pruebas.
- README.md: arranque, diseño y tareas.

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

1. [x] Validar el arranque de SQL Server en Linux y crear BikeStoresDW. Herramientas Windows comprobadas en las tareas posteriores.
2. [x] Obtener, revisar e importar BikeStores y comprobar sus tablas y cantidades.
3. [x] Diseñar y crear el modelo dimensional del DW; doce pruebas reales aprobadas.
4. [x] Ejecutar la carga inicial en SSIS: paquete Success, conteos y totales contrastados con BikeStores.
5. [x] Implementar SCD1/SCD2; 17 comprobaciones SSIS, dos pruebas de rollback y doce de integridad aprobadas.
6. [x] Crear el orquestador/job, registros de ejecución y recuperación ante fallos. Subtareas 6.1 a 6.5 completadas.
7. [x] Crear y publicar el cubo en SSAS: 25 comprobaciones de definición/permisos, 17 MDX/SQL y 11 del job integrado aprobadas.
8. [x] Dashboards Ventas e Inventario conectados y verificados con datos reales y filtros; detalle de cantidades incluido.
9. [x] Indicadores contrastados con BikeStores y pruebas visuales completadas; arranque, comprobación integral y guion de demostración preparados.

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
La carga inicial SSIS se completó en la tarea 4 y las actualizaciones en la tarea 5. La orquestación también se completó en la tarea 6.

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
bash proyecto.sh preparar-registro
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
- La tarea 6 implementa programación y registro histórico de ejecuciones. ControlInicial es solo el estado de este lote.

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
el registro histórico y la programación están implementados y comprobados en la tarea 6.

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

Las tareas 6 y 7 están completas: automatización y cubo SSAS comprobados. Sigue la tarea 8: dashboards.

## Tarea 6: orquestación, dividida en subtareas

Las cinco subtareas se completaron y comprobaron una por una.

- [x] 6.1 Registro SQL de ejecuciones: inicio, fin, resultado, duración y error.
- [x] 6.2 Conectar el lanzador SSIS con el registro y comprobar ejecuciones reales registradas.
- [x] 6.3 Reintentos controlados y recuperación de fallos/interrupciones.
- [x] 6.4 Programar la ejecución en Windows, donde está instalado el runtime SSIS.
- [x] 6.5 Probar el proceso completo, ejecución programada, errores y recuperación.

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
intentos; los reintentos automáticos están implementados en 6.3.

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

Al terminar 6.1 el historial estaba vacío: sus pruebas se revirtieron y todavía no existía
la conexión con SSIS. Desde 6.2 se conservan los intentos reales; no se inventan registros de cargas anteriores.
Interrumpida es un estado disponible, no un detector automático de procesos muertos;
esa detección y la recuperación están implementadas en 6.3.

La tabla no redacta secretos automáticamente. La depuración antes de escribir mensajes se implementó
en el lanzador de 6.2. La recuperación de 6.3 se describe más abajo; la programación de 6.4 también está descrita más abajo.

### 6.2 Lanzador conectado al registro (02/12/2026)

Completada después del commit 1387e07 de la subtarea 6.1. El cambio está en
ssis/ejecutar.ps1; no agrega un segundo ejecutor ni cambia los paquetes .dtsx.

Cada ejecución real hace lo siguiente:

1. Lee la configuración local y genera un GUID nuevo para ese intento.
2. Registra EnCurso en una conexión SQL independiente, antes de cargar y ejecutar el paquete.
3. Ejecuta CargaInicial o Actualizacion con SSIS, inyectando las credenciales solo en memoria.
4. Registra Correcta/código 0 o Fallida/código 1 y un mensaje depurado.
5. Libera paquete y conexiones, sin guardar otra vez el XML del paquete.

El GUID aparece en la consola como "Ejecución: ..." y permite buscar exactamente la fila.
Inicio y fin se guardan en UTC y la duración la calcula SQL Server.
La opción -Origen admite Manual (predeterminado), Programador o Prueba. Esto identifica
al llamador; aún no hay una tarea programada creada.

Preparar el registro desde WSL, antes de usar el nuevo lanzador:

```bash
bash proyecto.sh iniciar
bash proyecto.sh preparar-registro
```

Ejecutar una actualización desde Windows PowerShell 5.1 x64:

```powershell
powershell.exe -NoProfile -File .\ssis\ejecutar.ps1 -Actualizar
```

Consultar desde WSL:

```bash
bash proyecto.sh ver-ejecuciones
```

La carga inicial también se registra si se invoca sin -Actualizar. Sobre este DW ya cargado,
su rechazo es esperado y aparece como Fallida, sin borrar ni duplicar datos.
No usarla para actualizar: para eso existe -Actualizar.

### Validación, errores y alcance

- -Validar comprueba el paquete, pero no crea registros ni ejecuta el ETL. Funciona en ambos modos.
- Si no se confirma el registro de inicio, SSIS no se ejecuta. No se hace una carga sin trazabilidad.
- La contraseña literal, Password/Pwd y las líneas con cadenas de conexión se depuran antes
  de llegar a consola o tabla. El mensaje almacenado está limitado a 2000 caracteres.
- La salida de consola es UTF-8; los arneses capturan stdout/stderr crudos para evitar que
  PowerShell divida un mensaje y rompa su comprobación.
- Si SSIS terminó correctamente pero no se pudo confirmar el cierre de auditoría, se informa
  esa situación y se devuelve código 2. No se lo convierte en una falla de negocio ni se vuelve a ejecutar.
- Si falla el paquete y tampoco se puede cerrar la auditoría, se informa el ID y se devuelve 2.
  La fila puede seguir EnCurso. Usar la recuperación de 6.3 antes de iniciar otra carga.
- Si falta .env o el entorno Windows requerido, no puede iniciarse el registro SQL; se informa
  el error local. Con .env disponible, 6.3 guarda además un archivo local por intento antes de conectar a SQL.

| Código del proceso | Significado |
| --- | --- |
| 0 | Ejecución y auditoría correctas, o validación correcta sin ejecución. |
| 1 | Error de paquete/validación/configuración; si se registró un inicio y SQL está disponible, queda Fallida. |
| 2 | No se pudo confirmar el inicio o cierre de auditoría; revisar el ID informado. |

En 6.2 no se implementaron reintentos ni recuperación; se añadieron en 6.3, descrita abajo. La programación se completó posteriormente en 6.4.
Tampoco se reconstruyó el historial de ejecuciones anteriores a conectar el lanzador.

### Pruebas de 6.2

Desde Windows PowerShell:

```powershell
powershell.exe -NoProfile -File .\ssis\probar-registro.ps1
```

Pasaron 16 comprobaciones: actualización real, estado EnCurso observable mientras corre,
una fila por intento, fin/código/duración, asociación de GUID/tipo/paquete/origen, validación
sin filas ni cambios de datos, rechazo de la carga inicial con error concreto registrado,
datos de negocio intactos tras el rechazo, depuración de secretos, rechazo si no hay SQL
para el inicio y SHA-256 de ambos paquetes sin modificaciones por credenciales.

La prueba del fallo de registro usa un puerto local reservado sin escucha y un directorio
temporal con contraseña falsa; no detiene SQL ni cambia .env real. Se limpia al terminar.
Las filas de Origen=Prueba se conservan porque corresponden a ejecuciones reales de SSIS,
incluidos fallos provocados; no son registros ficticios creados con SQL.

Se volvió a ejecutar el arnés SCD con el lanzador integrado. Usa Origen=Prueba y mantiene
la limpieza de sus registros de negocio. La programación se completó posteriormente en 6.4; los reintentos se describen abajo.


## 6.3 Reintentos y recuperación

Preparar o actualizar los procedimientos desde WSL (conserva los registros existentes):

```bash
bash proyecto.sh iniciar
bash proyecto.sh preparar-recuperacion
```

Desde Windows PowerShell 5.1 x64, ejecutar el supervisor:

```powershell
powershell.exe -NoProfile -File .\ssis\orquestar.ps1
# Solo conciliar cierres pendientes; nunca ejecuta SSIS:
powershell.exe -NoProfile -File .\ssis\orquestar.ps1 -Recuperar
# Opcional: dos intentos, con tres segundos entre ellos:
powershell.exe -NoProfile -File .\ssis\orquestar.ps1 -MaxIntentos 2 -EsperaSegundos 3
```

El modo normal actualiza el DW. Tiene hasta tres intentos, cinco segundos entre intentos
y un máximo de 120 segundos por trabajador. Los parámetros admiten 1–3 intentos, 1–30
segundos de espera y 30–300 segundos de tiempo máximo. Cada intento recibe un EjecucionID
distinto; todos comparten ProcesoID y tienen Intento consecutivo. Los registros antiguos
conservan sus resultados y reciben su propio ProcesoID e Intento=1.

Solo se repite una actualización con error transitorio y resultado fallido confirmado,
o cuando se sabe que SSIS todavía no se ejecutó. Errores de contraseña, configuración y
reglas de negocio detienen el proceso. Con -Inicial se permite siempre un solo intento;
en el DW ya cargado se rechaza, como antes. ejecutar.ps1 sigue disponible como trabajador
de un solo intento, y conserva -Actualizar, -Validar y -Origen.

### Cómo sabe si ya se publicó

El trabajador establece su ID en SESSION_CONTEXT, en memoria, sin modificar el .dtsx.
Los publicadores insertan etl.Publicaciones dentro de la misma transacción que publica
dimensiones y hechos. Si se pierde la respuesta después del COMMIT, la confirmación
permite cerrar la auditoría como Correcta sin volver a cargar datos. El procedimiento
de confirmación requiere una transacción y un registro EnCurso del mismo tipo.
Las pruebas SQL antiguas sin contexto de ejecución siguen funcionando sin insertar marcadores.

Antes de conectar a SQL se escribe un archivo por intento en tmp/ejecuciones, excluido de
Git. Contiene IDs, equipo, PID y hora de inicio del proceso, fases y mensajes depurados;
no contiene la contraseña. Las actualizaciones del archivo son atómicas. Conservar esta
carpeta si quedan cierres pendientes. Si falta .env o no se puede escribir el archivo,
la carga no se inicia.

Al recuperar, primero se comprueba que el proceso original haya terminado, usando PID
y su hora de inicio. Un proceso vivo no se considera abandonado por ser antiguo. También
se comprueba el bloqueo SQL que comparten las cargas: una sesión que todavía trabaja no
se cierra. Si existe una confirmación, queda Correcta; si ya existe un resultado terminal
SQL se conserva exactamente; si se conoce el fallo, se registra Fallida; si no se conoce
el resultado ni hay publicación, queda Interrumpida. Recuperar no ejecuta paquetes.

Si otra sesión conserva el bloqueo SQL, el error original se informa y el cierre se difiere; recuperar cuando termine esa sesión. Se desactiva el pool OLEDB del trabajador para que no retenga su propio bloqueo al desechar el paquete.

Si SQL no está disponible después de una posible ejecución, se devuelve 2 y se detienen
los reintentos de ETL. Cuando vuelva SQL, ejecutar -Recuperar. Un error previo a ejecutar
SSIS puede dejar un registro local pendiente y permitir otro intento; se concilia después
con -Recuperar. El código 0 indica carga confirmada, 1 un fallo confirmado y 2 una situación
pendiente o imposibilidad de iniciar/recuperar. Consultar también ver-ejecuciones.

El archivo supervisor.lock evita dos supervisores locales simultáneos; Windows libera
su candado al terminar el proceso. Los archivos corruptos, de otro equipo o con un proceso
que no puede comprobarse bloquean nuevas cargas para que se revisen. No se adivina el
resultado de filas antiguas EnCurso sin archivo local: requieren revisión manual. Esta
solución supone un solo equipo Windows ejecutor; no coordina varios equipos por OneDrive.
Los datos de origen deben estar estables durante la extracción, como en las cargas anteriores.

### Pruebas de 6.3

```powershell
powershell.exe -NoProfile -File .\ssis\probar-recuperacion.ps1
```

Pasaron las 14 comprobaciones del arnés. Comprueba interrupciones, repetición de la recuperación, procesos vivos y PID
reutilizados, huella de datos sin cambios durante recuperación, clasificación de errores,
rechazo de reintentar la carga inicial, agotamiento de dos intentos sin conexión y éxito
del segundo intento cuando vuelve la conexión. Usa un puerto propio reservado sin escucha
para simular la indisponibilidad: no detiene el servidor. También interrumpe un trabajador
propio después de publicar y antes de cerrar la auditoría, y comprueba su recuperación
desde la confirmación transaccional sin otra publicación. No termina procesos ajenos.

Las pruebas conservan auditoría con Origen=Prueba. Dos casos crean registros sintéticos
de procesos abandonados; los demás corresponden a trabajadores reales. El directorio
temporal está dentro de tmp y se elimina al terminar; una copia temporal de .env usada
para restablecer la conexión nunca se agrega a Git. La prueba no cambia datos del origen.

Archivos principales: ssis/orquestar.ps1 supervisa; ssis/ejecutar.ps1 ejecuta; ssis/registro.ps1
comparte registro y recuperación; sql/11-registro-ejecuciones.sql agrupa los intentos;
sql/13-recuperacion.sql confirma publicaciones; sql/06-etl-inicial.sql y
sql/09-actualizar-scd.sql escriben esa confirmación al publicar.

Al terminar 6.3 aún no se había creado una tarea programada. La siguiente sección documenta
la instalación de 6.4; queda 6.5 para la comprobación integral de la automatización.

Validación al terminar 6.3: 14 comprobaciones de recuperación, 16 del lanzador, 12 del registro SQL y 17 SCD aprobadas. verificar-scd confirmó los datos originales; quedaron cero ejecuciones EnCurso y cero archivos pendientes. Los paquetes .dtsx conservaron su SHA-256.


## 6.4 Ejecución periódica en Windows

La tarea **PRY3-BikeStoresDW-Actualizar** está instalada para el usuario Windows de esta
instalación, con un intervalo de **60 minutos**, sin caducidad. Esta frecuencia es una
decisión configurable del proyecto. La primera ejecución automática queda una hora
después de instalarla; pedir una ejecución manual no cambia el horario.

En Windows PowerShell 5.1 x64, desde la raíz:

```powershell
# Consultar estado, última ejecución/resultado y próxima ejecución:
powershell.exe -NoProfile -File .\ssis\programar.ps1 -Accion Estado
# Solicitar una ejecución al Programador (no espera a que termine):
powershell.exe -NoProfile -File .\ssis\programar.ps1 -Accion Ejecutar
# Instalar en otro equipo o cambiar la frecuencia, por ejemplo cada 30 minutos:
powershell.exe -NoProfile -File .\ssis\programar.ps1 -CadaMinutos 30
# Dejar de iniciar nuevas cargas; no cancela la que esté en curso:
powershell.exe -NoProfile -File .\ssis\programar.ps1 -Accion Desactivar
# Reactivar con la frecuencia deseada (reinstala la misma tarea):
powershell.exe -NoProfile -File .\ssis\programar.ps1 -CadaMinutos 60
# Quitar solamente esta tarea; conserva datos, paquetes e historial:
powershell.exe -NoProfile -File .\ssis\programar.ps1 -Accion Eliminar
```

El intervalo permitido es 15–1440 minutos. Instalar otra vez actualiza la misma tarea;
no crea copias. Si hay una tarea con ese nombre que pertenece a otra ubicación, el script
la rechaza. Tampoco cambia/elimina la tarea mientras esté ejecutándose. Si se mueve la
carpeta, eliminar la tarea desde la ubicación anterior antes de volver a instalarla.

### Recorrido de una ejecución

1. Windows abre ejecutar-programado.ps1 con PowerShell 5.1 x64, sin ventana y con la raíz
   del proyecto como directorio de trabajo. Las rutas con espacios quedan entre comillas.
2. El script abre una sesión en la distribución WSL predeterminada con el usuario Linux
   root, el mismo que se utilizó para preparar Docker. Convierte la ruta con wslpath y
   ejecuta bash proyecto.sh iniciar. Se espera a que SQL y las bases estén disponibles;
   esto no vuelve a importar BikeStores ni reinstala el modelo.
3. Mantiene esa sesión WSL abierta mientras llama orquestar.ps1 -Origen Programador.
   El supervisor conserva los reintentos, bloqueo y recuperación de 6.3. Cada intento
   queda asociado a su proceso en etl.Ejecuciones y a su confirmación en etl.Publicaciones.
4. Guarda la salida depurada y el código final en tmp/programador/*.log, y cierra su
   sesión WSL. El código se devuelve al Programador de tareas.

La entrada estándar mantiene viva la sesión Linux y la libera al finalizar; hay además
un límite de veinte minutos. No se instala un servicio que mantenga WSL permanentemente
encendido, ni se detiene el contenedor al terminar. WSL conserva su comportamiento normal
de apagado cuando no quedan sesiones activas.

La preparación tiene límite de 360 segundos y el supervisor de 480 segundos. La tarea
completa tiene límite de veinte minutos. Windows usa IgnoreNew: omite un inicio si esa
tarea sigue corriendo. No se configuran reintentos en Windows; el supervisor es quien
decide cuándo repetir una carga. Su candado también protege contra supervisores manuales.
Si se corta Windows o se cancela por fuerza, se aplica la recuperación de 6.3 en la próxima
ejecución; el resultado incierto no se convierte en una carga correcta sin confirmación.

### Sesión y requisitos

La tarea usa Interactive y Limited: requiere que **tu sesión de Windows esté abierta**,
aunque puede estar bloqueada. El equipo debe estar encendido y activo. No guarda tu
contraseña Windows, no usa SYSTEM y no requiere ejecutar SSIS como administrador.
El usuario necesita acceso a su distribución WSL, Docker y los archivos locales de OneDrive.
Si se cierra sesión o se apaga/suspende el equipo no se garantiza una carga en ese instante;
StartWhenAvailable permite ejecutar un inicio omitido cuando Windows pueda hacerlo.

La contraseña SQL se obtiene de .env al ejecutar, no de la definición de la tarea. Los logs
y archivos locales están excluidos de Git por tmp/. Si WSL/Docker no pueden arrancar, queda
un log local con código 2; todavía no se crea un intento SSIS porque este no se inició.
Los registros Programador corresponden a actualizaciones reales; no se marcan Prueba solo
porque se hayan solicitado para comprobar el job.

En Estado, Resultado=0 indica que la última ejecución terminó correctamente. Los valores
267009 y 267011 significan, respectivamente, en ejecución y todavía no ejecutada; no son
fallos de SSIS. Los códigos finales 1 y 2 tienen los significados de 6.3. El estado Ready
solo indica que la tarea está disponible para el próximo disparo, no que ya haya cargado.

### Verificación de 6.4

```powershell
# Seis comprobaciones de definición, sin ejecutar ETL:
powershell.exe -NoProfile -File .\ssis\probar-programacion.ps1
# Añadir una ejecución real desde el Programador y contrastarla con SQL:
powershell.exe -NoProfile -File .\ssis\probar-programacion.ps1 -Ejecutar
```

Se comprobó el arranque real con WSL/SQL inicialmente apagados. El log confirmó preparación,
SSIS Success y código 0. La prueba comprueba también rutas, intervalo sin caducidad,
sesión/privilegios, exclusión de instancias, límite y ausencia de contraseñas en la definición.
La opción -Ejecutar verifica además el código final, el log sin secretos y los intentos
SQL cerrados con Origen=Programador y confirmación transaccional. No altera datos del origen.

Archivos añadidos: ssis/programar.ps1 administra la tarea, ssis/ejecutar-programado.ps1
prepara Linux y llama al supervisor, y ssis/probar-programacion.ps1 comprueba la instalación.
Al terminar 6.4 faltaba comprobar el disparo por horario y el flujo completo
con errores y recuperación bajo el Programador; la sección 6.5 documenta esa prueba completada. Las ejecuciones solicitadas con
Start-ScheduledTask en 6.4 comprueban la acción real, no sustituyen esa prueba por horario.

Referencia del mecanismo: [disparadores periódicos](https://learn.microsoft.com/en-us/powershell/module/scheduledtasks/new-scheduledtasktrigger)
y [configuración de instancias y límites](https://learn.microsoft.com/en-us/powershell/module/scheduledtasks/new-scheduledtasksettingsset).

Resultado de 6.4: pasaron las 11 comprobaciones con ejecución real. Se observaron dos ejecuciones solicitadas al Programador con SSIS Success y resultado Windows 0, y la reinstalación mantuvo una única tarea horaria Ready. Las ejecuciones conservan Origen=Programador y confirmación SQL; no se hizo todavía la prueba de disparo por horario de 6.5.


## 6.5 Automatización completa comprobada

La tarea 6 queda completada. Pasaron **26 comprobaciones** en cinco disparos
iniciados por el horario de Windows. El arnés no usa Start-ScheduledTask. Cambia
temporalmente el disparador de la tarea de esta carpeta a una hora veinte segundos
en el futuro, observa su ejecución y restaura la definición original al terminar.

Desde Windows PowerShell 5.1 x64:

```powershell
powershell.exe -NoProfile -File .\ssis\probar-automatizacion.ps1
```

Requiere la tarea instalada, habilitada y sin una ejecución en curso. Mantener abierta
la sesión Windows y no iniciar otras cargas ni cambiar datos del origen mientras corre.
La prueba tarda varios minutos. Conserva WSL activo durante las comprobaciones SQL y
no cambia .env, los paquetes, los procedimientos ni los datos del origen.

| Disparo | Comportamiento comprobado | Resultado Windows |
| --- | --- | --- |
| Normal | SSIS publica una vez; auditoría Correcta y Origen=Programador | 0 |
| Bloqueo | Otra sesión retiene el candado SQL; SSIS rechaza la carga; no publica ni modifica negocio | 2, cierre pendiente |
| RecuperarFallo | El siguiente horario cierra la fila anterior como Fallida con su error original y hace una actualización normal | 0 |
| Interrupcion | Se interrumpe únicamente el trabajador de la prueba después del COMMIT, reteniendo el cierre de auditoría | 2, cierre pendiente |
| RecuperarCierre | El siguiente horario reconoce la publicación anterior, cierra su auditoría como Correcta y realiza su actualización normal | 0 |

En la interrupción, el arnés identifica el trabajador mediante su archivo nuevo, equipo,
PID y hora de inicio. Retiene un bloqueo de actualización en su fila de auditoría para
alcanzar el punto posterior al COMMIT, finaliza solo ese trabajador y libera el bloqueo.
No termina procesos ajenos ni detiene SQL. La marca de publicación del intento interrumpido
sigue siendo una sola y su FinUtc recuperado coincide con el PublicadoUtc original.
La actualización normal del siguiente horario tiene su propio ID y su propia publicación;
no se confunde con repetir el intento anterior.

Se comparan huellas SHA-256 de las nueve tablas BikeStores y de las seis dimensiones y
dos hechos del DW. Para las actualizaciones correctas se excluye CapturadoEn del inventario,
que cambia al volver a capturar el mismo día; cantidades, claves y demás datos de negocio
se conservan. Las pruebas de 6.3 ya comprueban que recuperar solo metadatos no cambia el
lote publicado. Al terminar estas cinco fases no quedaron archivos pendientes ni filas
EnCurso, y ambos .dtsx conservaron su SHA-256. Ejecutar fuera del cambio de día para que
la incorporación legítima de una nueva captura diaria no altere la comparación.

La configuración original se exporta antes de tocar el disparador y se restaura en finally,
incluso ante errores de la prueba. También se liberan bloqueos y la sesión WSL propia.
Los archivos de evidencia se conservan en tmp/automatizacion_<GUID>/:
tarea-original.xml y resultado.json. Los logs de cada disparo permanecen en tmp/programador/.
Todo está excluido de Git; no contiene la contraseña SQL. Si Windows termina por fuerza el
arnés y no ejecuta finally, usar tarea-original.xml para restaurar la tarea con
Register-ScheduledTask -TaskName PRY3-BikeStoresDW-Actualizar -TaskPath '\' -Xml
(Get-Content -LiteralPath <ruta-del-xml> -Raw) -Force, y revisar los intentos pendientes
con orquestar.ps1 -Recuperar. No eliminar archivos pendientes para ocultar una interrupción.

Ejecuciones observadas (horas con el desplazamiento de zona de Windows):

| Fase | Hora prevista | Hora real | ProcesoID | Código |
| --- | --- | --- | --- | --- |
| Normal | 2026-12-02T20:38:29.5025024-06:00 | 2026-12-02T20:38:29.0000000-06:00 | 34162f59-f8fd-4c23-b375-c3480f4e60ed | 0 |
| Bloqueo | 2026-12-02T20:39:19.9661338-06:00 | 2026-12-02T20:39:19.0000000-06:00 | d801908f-24b4-49f4-a8e0-77e0c9bde577 | 2 |
| RecuperarFallo | 2026-12-02T20:39:53.3865072-06:00 | 2026-12-02T20:39:53.0000000-06:00 | 39ed2a9c-b3e8-4629-a164-4e269816c392 | 0 |
| Interrupcion | 2026-12-02T20:40:34.9585733-06:00 | 2026-12-02T20:40:34.0000000-06:00 | ee4587df-a91d-43a3-be28-ec72214403f6 | 2 |
| RecuperarCierre | 2026-12-02T20:41:35.9048477-06:00 | 2026-12-02T20:41:35.0000000-06:00 | 01aaac3f-2bc2-406b-a82f-154c71f61e5d | 0 |

Evidencia de esta comprobación: tmp/automatizacion_cac67d3ab20e44b195a7604a495ca55c/resultado.json.
El horario original de una hora quedó restaurado y la tarea habilitada para continuar.
La programación requiere sesión Windows abierta, como se explicó en 6.4; esta prueba no
la convierte en un servicio que ejecute con la sesión cerrada.

El cubo SSAS de la tarea 7 se documenta a continuación. Quedan los dashboards de Power BI
y la validación final de indicadores y demostración; el proyecto completo todavía no está terminado.

Verificación final tras 6.5: verificar-scd aprobó las seis dimensiones, dos hechos, once relaciones y dos dimensiones SCD2. Se conservaron las 4722 líneas originales, las 7078 unidades vendidas y el neto 7689116.5576; inventario actual con 939 filas y 13511 unidades. La tarea quedó Ready, habilitada, con intervalo PT1H y último resultado 0.


## Tarea 7: cubo SSAS de ventas completado

El cubo está **publicado, procesado y verificado realmente** en SQL Server Analysis Services
2022 Developer, en modo multidimensional. La definición local no contiene contraseñas.

| Conexión | Valor |
| --- | --- |
| Tipo de servidor en SSMS | Analysis Services |
| Servidor | localhost:2384 |
| Autenticación | Windows, usuario autorizado por la instalación |
| Instancia / servicio | BIKESTORES / MSOLAP$BIKESTORES, inicio automático |
| Base multidimensional | BikeStoresOLAP |
| Cubo | Ventas |
| Origen relacional | BikeStoresDW, SQL Server Linux en localhost,1436 |

No confundir Analysis Services con Database Engine. Para explorar el cubo en SSMS,
conectar al primero, abrir BikeStoresOLAP y el cubo Ventas. consultas.mdx contiene
ejemplos para totales, categorías, tiendas, calendario y ventas sin fecha de envío.
Cada consulta se ejecuta por separado en una ventana MDX, no en T-SQL.

- [x] 7.1 Modelo AMO y XMLA sin contraseñas, con pruebas locales.
- [x] 7.2 SSAS 2022 Developer instalado y servicio iniciado en modo multidimensional.
- [x] 7.3 Publicación y procesamiento completo del cubo Ventas; republicación comprobada.
- [x] 7.4 Consultas MDX contrastadas contra SQL, con evidencia real.
- [x] 7.5 Procesamiento después del ETL activado y ejecución integrada desde el Programador comprobada con resultado 0.

### Dimensiones y medidas

Las seis dimensiones base son Cliente, Producto, Tienda, Empleado, Orden y Fecha.
Fecha se usa con tres roles: Fecha Orden, Fecha Requerida y Fecha Envio. El cubo tiene
ocho dimensiones de uso. El calendario permite Año -> Mes -> Fecha, ordenado por clave;
Producto permite categoría y marca hasta producto. Estado es un atributo de Orden.

| Medida | Agregación |
| --- | --- |
| Unidades Vendidas | SUM(Cantidad), origen y medida BigInt |
| Ventas Brutas | SUM(ImporteBruto), Currency de cuatro decimales |
| Descuentos | SUM(ImporteDescuento), Currency de cuatro decimales |
| Ventas Netas | SUM(ImporteNeto), Currency de cuatro decimales |
| Lineas Venta | COUNT(VentaKey) |
| Ordenes | DISTINCTCOUNT(OrdenKey), en su propio grupo de medidas |

Ordenes es el equivalente operativo de facturas documentado para BikeStores; no es un
conteo de líneas ni supone una factura fiscal. El total contempla todos los estados;
filtrar Completada cambia ese alcance. No se impone un símbolo de moneda al origen.

Cliente y Producto se relacionan por claves sustitutas de versión SCD2, sin filtrar a
EsActual=1. Sus IDs naturales permiten agrupar versiones sin redirigir ventas históricas.
Los envíos nulos se conservan en Sin fecha; no se sustituyen por fechas inventadas.
Una clave no nula inexistente debe detener el procesamiento. FactInventario permanece
en el DW para su dashboard; no se suma el inventario de varias capturas como venta.

### Archivos y comandos

- modelo.cs: modelo generado con AMO, dimensiones, relaciones, jerarquías y medidas.
- BikeStoresOLAP.xmla: definición multidimensional MOLAP sin contraseñas.
- cubo.ps1: generación, preparación del lector, publicación, procesamiento y verificación.
- instalar.ps1: instalación administrativa de Analysis Services, con firma Microsoft verificada.
- probar-modelo.ps1: comprobaciones de definición y permisos del lector.
- consultas.mdx: ejemplos para SSMS.

Primero mantener SQL en Linux disponible durante la operación. Desde WSL:

```bash
bash proyecto.sh iniciar
```

Desde Windows PowerShell 5.1 x64 normal, en la raíz:

```powershell
# Solo generar/validar la definición, sin publicar:
powershell.exe -NoProfile -File .\ssas\cubo.ps1 -Accion Generar
powershell.exe -NoProfile -File .\ssas\probar-modelo.ps1 -ProbarLectura

# Publicar o reemplazar exclusivamente el modelo propio y procesarlo:
powershell.exe -NoProfile -File .\ssas\cubo.ps1 -Accion Publicar

# Actualizar la copia MOLAP desde el DW y verificarla:
powershell.exe -NoProfile -File .\ssas\cubo.ps1 -Accion Procesar

# Consultar/contrastar el cubo ya procesado, sin volver a procesarlo:
powershell.exe -NoProfile -File .\ssas\cubo.ps1 -Accion Verificar
```

La publicación valida la marca de propiedad antes de reemplazar una base existente.
Crear y procesar se envían en un único Batch XMLA con Transaction=true: un fallo del lote
revierte esa publicación. Se reconecta después para consultar los metadatos confirmados.
AMO devuelve la anotación de propiedad como nodo XML; se compara su texto, no el objeto.
Los tipos de origen y agregación de las sumas coinciden, como exige SSAS.

El procesamiento mantiene el mismo bloqueo SQL de las cargas para evitar cambios del DW
durante su lectura. Si otra carga tiene el recurso, se informa el conflicto. Generar solo
lee esquemas y exporta el XMLA local. El script no modifica datos de negocio del DW.

### Credenciales e integración horaria

SSAS utiliza el login bikestores_ssas con SELECT sobre el esquema dw; no almacena sa en
su origen de datos. Se comprobó que el lector puede consultar los hechos, no es sysadmin,
no puede escribir en dw ni consultar etl.Ejecuciones. La contraseña se genera localmente
en .env.ssas, excluido de Git, y se incorpora al XMLA solo en memoria al publicar.
El servidor conserva su configuración de conexión; el XMLA versionado no contiene secretos.

Después de Publicar y Verificar correctamente se escribe SSAS_HABILITADO=1 y
SSAS_SERVIDOR=localhost:2384 en .env.ssas. El job horario ejecuta SSIS primero y procesa
SSAS solo si el ETL termina correctamente. Su log distingue un error del cubo de un ETL
correcto. La sesión WSL permanece abierta hasta terminar ambas etapas. Hay un límite
adicional de 300 segundos para SSAS y se conserva el límite global de veinte minutos.
Para desactivar solo la etapa del cubo, cambiar SSAS_HABILITADO a 0, sin borrar la contraseña.

El job requiere sesión Windows abierta, como antes. Se probó una ejecución solicitada
al Programador con SSIS Success, procesamiento/verificación de SSAS y Fin. Codigo=0.
Las interrupciones generales del equipo o la sesión requieren el tratamiento descrito
en la automatización; esta prueba no garantiza ejecución con Windows apagado.

### Evidencia y resultados

- 25 comprobaciones locales/de permisos: 22 del modelo y 3 del lector SQL.
- 17 comprobaciones MDX/SQL: seis totales, tres roles de fecha, envíos sin fecha, tiendas
  y seis desgloses adicionales (categoría, marca, producto natural, cliente por versión,
  empleado y estado de orden). Se comparan ventas, unidades y órdenes en esos desgloses.
- 11 comprobaciones del job integrado: inicio real desde el Programador, código 0,
  auditoría Programador y confirmación de publicación, además de su configuración.

| Indicador contrastado | Valor |
| --- | ---: |
| Unidades vendidas | 7078 |
| Ventas brutas | 8578988.8800 |
| Descuentos | 889872.3224 |
| Ventas netas | 7689116.5576 |
| Líneas | 4722 |
| Órdenes distintas | 1615 |

Los archivos locales tmp/ssas/instalacion.json y tmp/ssas/verificacion.json registran
el resultado real. Los logs del job están en tmp/programador/. Estas evidencias quedan
fuera de Git. No se reconstruye ni se inventa una ejecución histórica del cubo.

Para instalar en otro equipo, usar Windows PowerShell 5.1 x64 como administrador:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\ssas\instalar.ps1
```

Requiere el medio SQL Server 2022 Developer en C:\SQL2022\Developer_ENU\setup.exe
o la ruta indicada con -Medio. Instala solo Analysis Services, configura el puerto 2384,
arranque automático y acceso del usuario Windows; no instala otro motor relacional,
no abre reglas de firewall y no modifica SQLEXPRESS ni los contenedores. Si se usa otra
cuenta para elevar, indicar -Administrador con la cuenta que ejecutará el proyecto.

Referencias Microsoft: [instalación de Analysis Services](https://learn.microsoft.com/en-us/analysis-services/instances/install-windows/install-analysis-services),
[objetos OLAP con AMO](https://learn.microsoft.com/en-us/analysis-services/amo/programming-amo-olap-basic-objects)
y [tipos de datos de Analysis Services](https://learn.microsoft.com/en-us/analysis-services/multidimensional-models/olap-physical/data-types-in-analysis-services).

Las tareas 8 y 9 se completaron con la revisión local descrita a continuación.


## Dashboards Power BI y entrega: tareas 8 y 9

Implementación y revisión local completadas el 06/12/2026. Abrir
`powerbi/BikeStores.pbip` conservando juntas sus carpetas Report y SemanticModel.
Power BI consulta el DW mediante DirectQuery; SSAS contiene por separado el cubo
multidimensional de ventas, publicado y procesado. No se necesita publicar en la nube.

Desde Windows PowerShell 5.1 x64, en la raíz:

```powershell
powershell.exe -NoProfile -File .\iniciar-reportes.ps1
# En otra ventana, con SQL disponible:
powershell.exe -NoProfile -File .\verificar-entrega.ps1
```

El arranque prepara SQL y las vistas, abre Power BI y mantiene WSL disponible hasta
pulsar Enter. Mantener esa ventana abierta durante la presentación. Al salir libera
esa sesión; conserva los contenedores y sus datos. El job horario requiere una sesión
Windows abierta y el equipo encendido.

La conexión local es `127.0.0.1,1436`, base `BikeStoresDW`, autenticación **Base de datos**,
usuario `bikestores_ssas` y contraseña `SSAS_SQL_PASSWORD` de `.env.ssas`.
Las credenciales se introducen manualmente una vez en cada equipo. Power BI puede
solicitar confirmar compatibilidad con cifrado para este contenedor local de práctica;
es una decisión manual, no un error del ETL. No incluir contraseñas en Git o la entrega.

| Dashboard | Contenido comprobado |
| --- | --- |
| Ventas | Importe neto/bruto, descuentos, unidades, órdenes distintas y líneas; gráficos por categoría, tienda, empleado, producto, cliente y fecha. Filtros por cliente, marca, inicio/fin y estado. |
| Detalle de Ventas | Debajo de los gráficos, desplazando la página: producto, cliente, tienda, empleado, categoría, importe, unidades y órdenes. Los gráficos incluyen unidades y órdenes en su ayuda contextual. |
| Inventario | Existencias exactas, productos y tiendas con stock, fecha de captura, gráficos por categoría/marca/tienda y detalle; filtros de sucursal/categoría/marca. |

`sql/14-reportes.sql` crea las vistas sin copiar los datos. Ventas conserva la granularidad
por línea y sus versiones SCD2; inventario toma exclusivamente la última captura diaria.
Órdenes distintas representa los pedidos del origen como aproximación a facturas: BikeStores
no tiene un módulo separado de facturación fiscal. Los importes conservan la moneda del origen.

### Validaciones de cierre

La comprobación integral reúne 67 comprobaciones: programador 6, modelo/permisos SSAS 25,
cubo MDX/SQL 17 y vistas/definición de Power BI 19. Aprobadas el 06/12/2026.
Se revisaron además las dos páginas reales en Desktop y se contrastaron con SQL:

| Caso de revisión visual | Resultado |
| --- | --- |
| Ventas sin filtros | 7078 unidades, 1615 órdenes, 4722 líneas; detalle neto 7689116.56, redondeado a dos decimales. |
| Marca Trek | 1839 unidades y 883 órdenes; neto SQL 4602754.3509. |
| Cliente Debra Burks | 17 unidades y 3 órdenes; neto SQL 27888.1834. |
| Debra, 01/01/2018–28/12/2018 | 10 unidades y 2 órdenes; neto SQL 18689.0277. |
| Inventario sin filtros | 13511 unidades, 313 productos con stock, 3 tiendas; captura 06/12/2026. |
| Baldwin Bikes | 4359 unidades. |
| Baldwin + Mountain Bikes | 877 unidades, igual que SQL. |

El job real del 06/12/2026 terminó con SSIS Success, cubo verificado y código 0.
Evidencias locales en `tmp/entrega`, `tmp/programador` y `tmp/powerbi`.
La revisión visual se registra por separado en `tmp/powerbi/validacion-visual.json`,
con huella de la definición revisada. Si cambia el modelo o los visuales, la comprobación
vuelve a indicar revisión visual pendiente. Los archivos temporales y `.pbi/` no se versionan.
Estas cifras corresponden al origen revisado; pueden cambiar tras modificaciones y nuevas cargas.

Power BI guarda el modelo en TMDL. `powerbi/probar.ps1` admite TMDL y BIM; el generador
se detiene ante un modelo TMDL para conservar las ediciones de Desktop. Para generar
el diseño inicial, usar una copia nueva de `generar.mjs` en una carpeta vacía.

### Guion de presentación

1. Arrancar con `iniciar-reportes.ps1` y ejecutar `verificar-entrega.ps1`.
2. Mostrar en SSIS los paquetes inicial/incremental y las transformaciones SCD1/SCD2;
   explicar dimensiones, claves sustitutas y capturas diarias.
3. Mostrar el Programador, `etl.Ejecuciones` y un log correcto, más la recuperación
   ante fallos implementada; el job ejecuta SSIS y después procesa el cubo.
4. Consultar el cubo Ventas en `localhost:2384` y contrastar sus indicadores con el DW.
5. Demostrar Ventas: marca, cliente, fechas, gráficos y tabla inferior con cantidades.
6. Demostrar Inventario: sucursal y categoría; limpiar filtros y guardar.
7. Entregar el repositorio con sus scripts, paquetes SSIS, modelo SSAS y proyecto PBIP;
   conservar `.env`/`.env.ssas` únicamente en el equipo. La instalación de otro equipo
   requiere configurar sus credenciales y herramientas, como se describe en este README.
