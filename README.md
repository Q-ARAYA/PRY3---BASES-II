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
| `sql/` | Origen, modelo dimensional, cargas, reglas SCD, auditoría y vistas. |
| `ssis/` | Paquetes, ejecución, programación y pruebas del ETL. |
| `ssas/` | Modelo, publicación, procesamiento y consultas MDX del cubo. |
| `powerbi/` | Dashboards de Ventas e Inventario y modelo de datos. |
| `iniciar-reportes.ps1` | Arranque de la sesión de demostración. |

## Supuestos y decisiones de diseño

- BikeStores no contiene facturas fiscales: se cuentan **órdenes distintas** como equivalente operativo, sin confundirlas con las líneas de venta.
- Inventario muestra únicamente la **última captura diaria**; no suma existencias de fechas diferentes.
- Se conservan las fechas de orden, requerida y envío. Los envíos sin fecha permanecen nulos.
- Los importes mantienen la moneda del origen. El detalle de Ventas está debajo de los gráficos y se accede desplazando la página.

## Prompts Utilizados

- no debo conectar ole db command a ole db destination?


No. OLE DB Command va al final de la rama de actualización. El UPDATE que configuraste ahí ya escribe directamente en dw.DimTienda.
Lookup
├─ Sin coincidencia → OLE DB Destination  (inserta tiendas nuevas)
└─ Con coincidencia → Conditional Split
                      ├─ TiendasModificadas → OLE DB Command  (actualiza)
                      └─ Salida predeterminada → sin conectar
Dejá la salida de OLE DB Command sin conectar. Si la conectaras al OLE DB Destination, ese destino intentaría insertar otra vez la tienda que acabás de actualizar.

##

- Este lookup esta bien conectado?

Sí, el Lookup está bien conectado para el SCD tipo 2 de Clientes.
- Lookup No Match Output → OLE DB Destination inserta los clientes que no tienen una versión vigente en el almacén.
- Lookup Match Output → Conditional Split envía los clientes existentes a comparar sus datos con la versión vigente.
- ClientesModificados → OLE DB Command cierra la versión anterior e inserta la nueva dentro de la misma transacción.
La captura muestra que los 1.445 clientes encontraron coincidencia y solo 1 pasó por ClientesModificados. Esa es la flecha que podés señalarle al profesor para mostrar que SSIS detectó el cambio. Después, en SSMS, mostrá las dos versiones del cliente para confirmar que el historial quedó guardado.

##

- el orquestador deberia tener la validacion de carga inicial y actualizacion no? no es necesario reemplazarlo en dos?

Tu proyecto necesita realizar la carga inicial y las actualizaciones, y puede hacer ambas con un solo Orquestador.dtsx.
Primera ejecución: se insertan los clientes
Antes de ejecutar el orquestador, la tabla dw.DimCliente ya está creada en Integral, con sus columnas y claves. Todavía faltan las filas de clientes del origen.

El paquete lee los clientes de BikeStores. Para cada uno, el Lookup busca si existe su ClienteID en una versión vigente de dw.DimCliente. Como en la primera carga todavía no encuentra esos clientes, los manda por Lookup No Match Output → OLE DB Destination. Esa rama inserta la primera versión de cada cliente.
Siguiente ejecución: se aplican los cambios
Si mañana ejecutás el mismo orquestador, el Lookup vuelve a buscar cada ClienteID. Ahora pueden pasar tres cosas:
Qué pasa con el cliente	Qué hace el paquete
Es nuevo	El Lookup no encuentra coincidencia y lo manda a insertar, igual que en la primera carga.
Ya existe y sigue igual	El Lookup encuentra su versión vigente. Conditional Split compara los atributos y, al ver que son iguales, no envía la fila al comando de actualización.
Ya existe y cambió, por ejemplo, su correo	Conditional Split envía la fila por ClientesModificados. OLE DB Command cierra la versión anterior y guarda la nueva en una transacción.


Eso es lo que viste en la captura. El Lookup encontró una versión vigente para los 1.445 clientes, pero solo uno tenía algún dato diferente. Por eso la flecha ClientesModificados mostró 1 fila.
Por qué la decisión está dentro de cada paquete
Imaginá que una corrida carga Tiendas y después falla en Empleados. Cuando volvés a ejecutar el orquestador, el almacén está parcialmente cargado: las tiendas ya existen y todavía faltan empleados. Los Lookup permiten que Tiendas reconozca lo que ya guardó y que Empleados inserte lo que falta. La misma lógica sirve si una actualización trae clientes nuevos y modificados en la misma corrida.

##

- que debo hacer diferente en el flujo de paquetes para que se aplique correctamente el scd2 y en clientes y no sea un scd tipo 1 como los anteriores?

a diferencia con Tiendas o Empleados está en lo que hace OLE DB Command cuando recibe un cliente modificado.
Cuando cambia un atributo	SCD1, como Tiendas	SCD2, como Clientes
¿Qué pasa con la fila anterior?	Se actualiza el atributo en esa misma fila.	Se conserva el atributo anterior y se cierra su vigencia.
¿Qué pasa con la clave?	Se conserva la misma TiendaKey.	La versión anterior conserva su ClienteKey y la nueva recibe otra.
¿Cuántas filas quedan después de un cambio?	Una fila para esa tienda.	Dos versiones del mismo cliente, con una sola vigente.

Qué revisar en CargarClientes.dtsx
1. Lookup. En Conexión, verificá que la consulta de dw.DimCliente tenga WHERE EsActual = 1. En Columnas, la unión es customer_id → ClienteID y una de las salidas es ClienteKey. Buscás por el ID del cliente y recuperás la clave de su versión vigente.
2. Conditional Split. La salida ClientesModificados debe recibir solo filas con algún atributo distinto. Por ejemplo, compara Email del origen con EmailActual del Lookup.
3. OLE DB Command. Abrí Propiedades del componente → SqlCommand. Tiene que hacer dos escrituras en una transacción:
   - El UPDATE usa la ClienteKey del Lookup para poner EsActual = 0 y asignar VigenteHasta. La fila anterior conserva su nombre, correo y demás atributos.
   - El INSERT guarda los datos nuevos con el mismo ClienteID y usa esa misma fecha como VigenteDesde. SQL Server genera otra ClienteKey y la fila nueva queda vigente.
La rama sin coincidencia → OLE DB Destination sigue insertando la primera versión de los clientes nuevos. La rama ClientesModificados termina en OLE DB Command, porque ese comando ya hace tanto el cierre como la inserción.

La forma de comprobarlo es mirar el resultado en SSMS. Si cambiás el correo y ves el correo anterior en una fila cerrada y el nuevo en otra fila vigente, aplicaste SCD2. Si solo queda una fila con el correo reemplazado, el comportamiento es SCD1.

##

- pienso que la mejor opcion es seleccionar clientes como scd2 y la otra inventario pero no se si en vez de inventario seleccionar productos

Para BikeStores, elegiría DimCliente y DimProducto como las dos dimensiones SCD tipo 2. Sus atributos pueden cambiar con el tiempo, y conservar sus versiones permite explicar con qué información se registraron las ventas anteriores. El enunciado exige al menos dos dimensiones SCD2 y deja abierta la elección de cuáles usar.
Clientes: conservar el contexto de las ventas anteriores
Supongamos que un cliente vivía en Cartago cuando hizo una compra y después actualizó su dirección a Heredia. Si aplicáramos SCD tipo 1, reemplazaríamos la ciudad en la misma fila. Como la venta anterior sigue vinculada a esa fila, al analizarla por ciudad aparecería asociada a Heredia.

Con SCD tipo 2, la versión de Cartago queda guardada y se cierra. Se crea una versión vigente con Heredia. Las dos filas comparten el mismo ClienteID, porque representan a la misma persona, y cada una tiene una ClienteKey distinta. La venta que ya estaba cargada conserva su vínculo con la versión de Cartago. Las nuevas líneas que incorpora el ETL usan la versión vigente.
ClienteID	ClienteKey	Ciudad	EsActual
25	100	Cartago	0
25	280	Heredia	1


Productos: conservar la clasificación y el precio de lista
Un producto puede cambiar de categoría, marca, nombre o precio de lista. Por ejemplo, si lo reclasificamos de una categoría a otra, la versión anterior permite que las ventas ya registradas sigan asociadas a la clasificación que tenían al cargarse.

En DimProducto, el ProductoID sigue identificando al mismo producto. Cuando cambian sus atributos, el ETL cierra la versión vigente y crea otra con una nueva ProductoKey. Esto también permite consultar qué precio de lista tenía cada versión.

Para explicarlo al profesor, conviene distinguir dos datos. DimProducto.PrecioLista describe el precio de lista del producto en esa versión. FactVenta.PrecioUnitario guarda el precio unitario registrado para la línea de venta. Los importes de la venta se calculan con los datos de esa línea, incluida su tasa de descuento.
Inventario: conservar el historial con capturas diarias
En tu modelo, Inventario es una tabla de hechos. La cantidad disponible es una medida que se observa para una fecha, tienda y producto. Por eso guardamos el historial en FactInventario, con una fila por esa combinación.
Fecha	Tienda	Producto	Cantidad
9 de diciembre	Tienda A	Producto 25	10
10 de diciembre	Tienda A	Producto 25	8


Las dos filas responden a la pregunta «¿cuántas unidades había en esta tienda cada día?». Si el ETL se vuelve a ejecutar el mismo día y cambia la cantidad, actualiza la captura de ese día. Las capturas de días anteriores se conservan. El dashboard usa la última captura para mostrar existencias actuales sin sumar cantidades de fechas distintas.

##

- ok primero me dio error en empleados porque no habia puesto correctamente la tabla integral y ahora da error el cargartiendas, supongo porque ya se cargo en la anterior ejecucion entonces al intentar de nuvo aparece el error, que podemos hacer en ese caso?

Para volver a probar el orquestador completo, basta con vaciar dw.DimTienda en Integral y ejecutarlo de nuevo. Así podés conservar todas las conexiones que acabás de configurar.
1. Salí de depuración con Shift+F5 y guardá la corrección de Empleados.
2. En una ventana de consulta de SQL Server, ejecutá esta instrucción. El nombre completo apunta únicamente a la tabla de tiendas de Integral:
   DELETE FROM BikeStoresDW_IntegralSSIS.dw.DimTienda;
3. Volvé a Visual Studio y hacé clic derecho en Orquestador.dtsx → Ejecutar paquete.
Este reinicio es para la prueba de carga inicial. La actualización que vamos a entregar debe poder repetirse sobre datos existentes sin duplicar filas ni versiones.

##

- como crear el paquete calendario

1. Creá CargarCalendario.dtsx con el mismo ProtectionLevel del proyecto. Agregá Data Flow Task → OLE DB Source.
2. En el origen, elegí la conexión a BikeStores y el modo Comando SQL. Pegá esta consulta. Genera una fila por día desde la fecha más antigua de las órdenes hasta la última fecha registrada o el día de la captura de inventario en Costa Rica, lo que quede más adelante.
WITH Limites AS (
    SELECT MIN(Fecha) AS Inicio, MAX(Fecha) AS Fin
    FROM (
        SELECT order_date AS Fecha FROM sales.orders
        UNION ALL SELECT required_date FROM sales.orders
        UNION ALL SELECT shipped_date FROM sales.orders
        UNION ALL SELECT CONVERT(date, DATEADD(hour, -6, SYSUTCDATETIME()))
    ) AS FechasOrigen
),
Calendario AS (
    SELECT Inicio AS Fecha FROM Limites
    UNION ALL
    SELECT DATEADD(day, 1, c.Fecha)
    FROM Calendario AS c
    CROSS JOIN Limites AS l
    WHERE c.Fecha < l.Fin
)
SELECT
    CONVERT(int, CONVERT(char(8), Fecha, 112)) AS FechaKey,
    Fecha,
    CONVERT(smallint, YEAR(Fecha)) AS Anio,
    CONVERT(tinyint, MONTH(Fecha)) AS Mes,
    CONVERT(tinyint, DAY(Fecha)) AS Dia,
    CONVERT(tinyint, DATEPART(quarter, Fecha)) AS Trimestre,
    CONVERT(nvarchar(10), CHOOSE(MONTH(Fecha),
        N'Enero', N'Febrero', N'Marzo', N'Abril', N'Mayo', N'Junio',
        N'Julio', N'Agosto', N'Septiembre', N'Octubre', N'Noviembre',
        N'Diciembre')) AS NombreMes
FROM Calendario
OPTION (MAXRECURSION 0)

Guardá y ejecutá solo CargarCalendario.dtsx. En Progreso, verificá que el destino haya escrito filas y que la ejecución termine en verde.

##

- Paquete inventario

el último paquete que falta adaptar. La regla es una fila por fecha, tienda y producto. Si la combinación ya existe y cambió el stock, actualizamos la captura de ese día. Las capturas de fechas anteriores se conservan.
1. Detectá si la captura ya existe
En CargarInventario.dtsx, agregá un Lookup después del Lookup de Producto y antes del destino. En General, elegí Redirigir filas a la salida sin coincidencia. En Conexión, usá BikeStoresDW_IntegralSSIS y pegá:
SELECT FechaKey, TiendaKey, ProductoID,
       ProductoKey AS ProductoKeyActual,
       Cantidad AS CantidadActual
FROM dw.FactInventario
En Columnas, hacé tres uniones: FechaKey → FechaKey, TiendaKey → TiendaKey y ProductoID → ProductoID. Marcá como salidas ProductoKeyActual y CantidadActual. Conectá la salida sin coincidencia al OLE DB Destination existente.
2. Actualizá las capturas que cambiaron
Conectá la salida de coincidencias a Conditional Split. Creá la salida InventarioModificado con esta condición:
([Cantidad] != [CantidadActual])
|| ([ProductoKey] != [ProductoKeyActual])
Configurá OLE DB Command, Guardá y ejecutá solo CargarInventario.dtsx si Calendario ya incluye la fecha de hoy. Si cambió el día desde la última prueba, primero ejecutá CargarCalendario.dtsx. Para una fecha nueva, Inventario debería insertar 939 filas. Para una fecha ya cargada, debería insertar 0 y actualizar solo las capturas que cambiaron. Una segunda corrida el mismo día, con el origen igual, debe quedar en verde con 0 inserciones y 0 modificaciones.

##

TITLE: Microsoft Visual Studio
------------------------------

Error en Data Flow Task [Conditional Split [277]]: Attempt to find the input column named "FechaOrdenKeyActual" failed with error code 0xC0010009. The input column specified was not found in the input column collection.

Error en Data Flow Task [Conditional Split [277]]: Attempt to parse the expression "([Cantidad] != [CantidadActual])
|| ([PrecioUnitario] != [PrecioUnitarioActual])
|| ([TasaDescuento] != [TasaDescuentoActual])
|| ([FechaOrdenKey] != [FechaOrdenKeyActual])
|| ([FechaRequeridaKey] != [FechaRequeridaKeyActual])
|| ((ISNULL([FechaEnvioKey]) || ISNULL([FechaEnvioKeyActual]))
    ? (ISNULL([FechaEnvioKey]) != ISNULL([FechaEnvioKeyActual]))
    : ([FechaEnvioKey] != [FechaEnvioKeyActual]))" failed and returned error code 0xC00470A2. The expression cannot be parsed. It might contain invalid elements or it might not be well-formed. There may also be an out-of-memory error.

Ahora el error señala una columna concreta: FechaOrdenKeyActual todavía no llega al Conditional Split. Hay que sacarla del último Lookup, Buscar línea existente.
1. Cerrá el aviso con OK y abrí el Lookup Buscar línea existente. Es el que consulta dw.FactVenta, justo antes de Conditional Split.
2. En Conexión, verificá que tu SELECT incluya estas tres columnas:
   FechaOrdenKey AS FechaOrdenKeyActual,
   FechaRequeridaKey AS FechaRequeridaKeyActual,
   FechaEnvioKey AS FechaEnvioKeyActual
3. Entrá a Columnas. En la lista de la derecha, marcá las tres casillas FechaOrdenKeyActual, FechaRequeridaKeyActual y FechaEnvioKeyActual. Verificá que aparezcan en la cuadrícula inferior como columnas de salida y pulsá Aceptar.
Volvé a Conditional Split y expandí la carpeta Columnas. Si las tres aparecen ahí, la expresión del mensaje anterior ya puede usarlas. Si todavía no aparecen, reconectá la flecha Salida de coincidencias del Lookup al Conditional Split para refrescar su entrada.

##

- en ventasModificadas no cambia todos los valores

En VentasModificadas, agregá esto al final de la condición que ya tenés. La última comparación también detecta cuando una fecha de envío pasa de NULL a una fecha o viceversa.
|| ([FechaOrdenKey] != [FechaOrdenKeyActual])
|| ([FechaRequeridaKey] != [FechaRequeridaKeyActual])
|| ((ISNULL([FechaEnvioKey]) || ISNULL([FechaEnvioKeyActual]))
    ? (ISNULL([FechaEnvioKey]) != ISNULL([FechaEnvioKeyActual]))
    : ([FechaEnvioKey] != [FechaEnvioKeyActual]))
