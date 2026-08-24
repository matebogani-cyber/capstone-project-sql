# Capstone Project — Análisis de Datos con PostgreSQL

## 1. Problema de negocio

**TiendaAndes** es un e-commerce que vende productos de electrónica, hogar,
indumentaria, deportes, belleza, juguetería, libros y mascotas en distintas
ciudades de Argentina. El equipo directivo necesita respuestas concretas
para tomar decisiones comerciales:

1. ¿Quiénes son los clientes más valiosos y qué perfil tienen?
2. ¿Las ventas están creciendo o cayendo mes a mes?
3. ¿Qué productos conviene sacar de catálogo por bajo rendimiento?
4. ¿Qué productos hay que priorizar en stock dentro de cada categoría?
5. ¿Conviene invertir en retención (clientes recurrentes) o en adquisición
   (clientes nuevos)?
6. ¿En qué ciudades el ticket promedio es más alto, para orientar campañas
   de marketing local?

Este repositorio contiene el modelo de datos, la carga, la limpieza y las
consultas SQL que responden esas preguntas sobre la base **`capstone_project`**.

> **Nota sobre el dataset:** los datos son **sintéticos**, generados con
> Python + Faker para simular un e-commerce real, incluyendo problemas
> típicos de datos "sucios" (emails faltantes, ciudades mal escritas,
> clientes duplicados, pedidos sin estado confirmado y productos de bajísima
> rotación). El esquema es genérico y reemplazable por un dataset real sin
> tocar la lógica de las consultas.

## 2. Estructura del repositorio

```
capstone_project/
├── README.md
├── data/
│   ├── categorias.csv
│   ├── productos.csv
│   ├── clientes.csv
│   ├── pedidos.csv
│   └── detalle_pedidos.csv
└── sql/
    ├── 01_schema_and_load.sql   # DDL + carga de datos crudos
    ├── 02_data_cleaning.sql     # limpieza y transformación (vistas *_limpio)
    └── 03_analysis.sql          # 7 consultas de análisis de negocio
```

## 3. Modelo de datos (esquema)

```
categorias (categoria_id PK, nombre_categoria)
        │ 1:N
        ▼
productos (producto_id PK, nombre_producto, categoria_id FK, precio, costo)
        │ 1:N
        ▼
detalle_pedidos (detalle_id PK, pedido_id FK, producto_id FK, cantidad, precio_unitario)
        ▲ 1:N
        │
pedidos (pedido_id PK, cliente_id FK, fecha_pedido, estado)
        ▲ 1:N
        │
clientes (cliente_id PK, nombre_cliente, email, ciudad, fecha_registro)
```

`fecha_pedido` y `fecha_registro` usan tipo `DATE` (no texto), y todos los
valores monetarios usan `NUMERIC(10,2)` en vez de `FLOAT`, para evitar
errores de redondeo en cálculos financieros. Podés generar el diagrama
entidad-relación automáticamente en pgAdmin: clic derecho sobre la base →
**ERD Tool**.

## 4. Cómo ejecutar el proyecto

Requisitos: PostgreSQL (probado en versión 16) y `psql` en el PATH.

```bash
# 1. Crear la base de datos con el nombre exacto que espera este proyecto
createdb capstone_project

# 2. Pararse en la RAÍZ del repositorio (los \copy usan rutas relativas a 'data/')
cd capstone_project

# 3. Correr los scripts en orden, conectado a capstone_project
psql -d capstone_project -f sql/01_schema_and_load.sql
psql -d capstone_project -f sql/02_data_cleaning.sql
psql -d capstone_project -f sql/03_analysis.sql
```

Los tres scripts son **idempotentes**: se pueden ejecutar las veces que
sean necesarias sin dejar la base en un estado inconsistente (usan
`DROP ... IF EXISTS ... CASCADE`, `CREATE OR REPLACE VIEW` y restricciones
`CHECK` para garantizar datos válidos). Esto se validó corriendo los tres
scripts dos veces seguidas de punta a punta sin errores.

## 5. Etapa de limpieza de datos

Antes de analizar, se detectaron y resolvieron los siguientes problemas
(ver `sql/02_data_cleaning.sql`, con el reporte de calidad ejecutable al
final del archivo):

| Problema encontrado | Cantidad detectada | Solución aplicada |
|---|---|---|
| Emails vacíos (`''`) | 29 clientes | `NULLIF(TRIM(email), '')` los convierte en `NULL` explícito; nunca se tratan como texto real en agrupaciones |
| Clientes duplicados (mismo email, distinto ID) | 6 registros | `ROW_NUMBER()` particionado por email; se conserva el `cliente_id` más antiguo |
| Ciudades con mayúsculas/minúsculas/tildes inconsistentes (22 variantes crudas) | 22 → 8 ciudades reales | `TRANSLATE` (saca tildes) + `LOWER` para comparar, `CASE` para devolver el nombre canónico correcto |
| Pedidos con `estado` nulo (falla del sistema de origen) | 187 pedidos | `COALESCE(estado, 'sin_confirmar')`; un `NULL` **no** se asume como pedido cancelado |
| Cantidades o precios inválidos en el detalle | 0 (validado) | `CHECK (cantidad > 0)` y `CHECK (precio_unitario > 0)` a nivel de esquema, más un filtro defensivo en `detalle_pedidos_limpio` |

**Regla general aplicada:** nunca se sobrescriben los datos crudos con
`UPDATE`. La limpieza se implementa como vistas (`clientes_limpio`,
`pedidos_limpio`, `detalle_pedidos_limpio`) para mantener trazabilidad
completa y poder auditar el dato original en cualquier momento — práctica
estándar en un pipeline de análisis profesional.

## 6. Hallazgos y conclusiones estratégicas

*(Cifras obtenidas al correr `03_analysis.sql` sobre los datos de este
repositorio. Con datos reales estas conclusiones deben re-validarse, pero
la metodología de análisis es directamente reutilizable.)*

**1. El gasto está muy concentrado en pocos clientes (patrón 80/20).**
El segmento "VIP" (gasto acumulado ≥ $100.000) representa solo el 291 de
~397 clientes activos pero con un gasto promedio de ~$618.700, muy por
encima de los segmentos "Regular" (~$70.100) y "Ocasional" (~$14.800).
*Interpretación:* perder a un solo cliente VIP equivale a perder decenas de
clientes ocasionales. **Recomendación:** crear un programa de fidelización
o atención prioritaria específico para este segmento, en vez de repartir
el presupuesto de marketing de forma pareja entre toda la base.

**2. La retención ya funciona, pero hay una oportunidad de conversión
grande.** El 54% de los clientes son recurrentes (2+ pedidos), pero un 25%
compró una sola vez y un 21% nunca convirtió a pesar de estar registrado.
*Interpretación:* el problema no es retener — ya se retiene bien — sino
**activar** a ese 21% que se registró y no compró. **Recomendación:**
campaña de reactivación (descuento de primera compra) dirigida
específicamente a los clientes sin pedidos, en vez de gastar más en
adquirir tráfico nuevo.

**3. Las ventas tienen estacionalidad marcada, no una tendencia sostenida.**
El análisis mes a mes muestra variaciones de hasta +63% y -47% entre meses
consecutivos (ej: octubre 2024 +63%, junio 2025 -47%), sin una dirección
clara de crecimiento o caída sostenida en el período. *Interpretación:*
antes de invertir en más inventario "porque las ventas están creciendo",
hay que confirmar si el pico es estacional (fechas comerciales) o
estructural. **Recomendación:** planificar compras de stock y presupuesto
de marketing alineados a los meses de pico histórico en vez de a un
promedio plano.

**4. Hay productos que están ocupando espacio de catálogo sin aportar.**
"Libro de Cocina" y "Webcam HD" empatan como los productos menos vendidos
(28 unidades cada uno en todo el período), muy por debajo del promedio de
categoría. *Interpretación:* son candidatos claros a liquidación de stock
o a directamente sacarlos del catálogo antes de la próxima reposición.
**Recomendación:** cruzar este ranking con el margen por producto
(`precio - costo`, ya disponible en la tabla `productos`) antes de decidir
si se liquidan o se promocionan una última vez.

**5. Hay oportunidad comercial fuera de Buenos Aires.** Tucumán, Córdoba y
Rosario tienen ticket promedio por encima del promedio general de la
tienda ($85.969), superando incluso a Buenos Aires. *Interpretación:* el
foco comercial no debería estar únicamente en el área metropolitana.
**Recomendación:** evaluar campañas de marketing local o acuerdos de
envío en esas ciudades, donde el cliente promedio ya gasta más por pedido.

## 7. Decisiones técnicas y buenas prácticas aplicadas

- **Tipos de datos correctos:** `DATE` para fechas (permite usar
  `DATE_TRUNC`/`EXTRACT` sin conversiones) y `NUMERIC(10,2)` para montos
  (evita errores de redondeo de `FLOAT` en cálculos financieros), reforzado
  con restricciones `CHECK` para que la base rechace datos inválidos desde
  la carga.
- **Índices selectivos:** solo se indexaron las columnas usadas en
  `JOIN`/`WHERE` en `03_analysis.sql` (claves foráneas y `fecha_pedido`).
  Indexar columnas que no se consultan solo ralentiza las cargas sin
  aportar velocidad de lectura.
- **JOINs verificados:** se comprobó que la cadena
  `detalle_pedidos → pedidos → clientes` no duplica filas antes de agregar
  (evitando el clásico problema de "explosión de filas" en JOINs
  muchos-a-muchos), y se usó `LEFT JOIN` deliberadamente en la Pregunta 3
  para no perder productos con cero ventas.
- **Subconsultas solo cuando son necesarias:** en la Pregunta 6 (ticket
  promedio vs. general) se reemplazó una sub-consulta escalar por
  `AVG(...) OVER ()`, calculando el promedio general en la misma pasada en
  vez de recorrer la tabla dos veces. La única sub-consulta que se
  mantiene (Pregunta 7) es estructuralmente necesaria: SQL no permite
  anidar una función de agregación dentro de un `CASE` que está dentro de
  otra agregación en el mismo nivel, así que se resuelve en dos pasos con
  una tabla derivada.
- **Portabilidad:** se evitó la cláusula `QUALIFY` (propia de
  Snowflake/BigQuery, no soportada en PostgreSQL) reemplazándola por el
  patrón estándar de sub-consulta con `ROW_NUMBER()`.
- **Nombres descriptivos y comentarios:** todas las tablas, vistas y
  columnas están en español y describen su contenido de negocio
  (`clientes_limpio`, `ranking_menos_vendido`, `ticket_promedio_general`).
  Cada consulta en `03_analysis.sql` documenta qué pregunta responde y por
  qué se eligió esa técnica, no solo qué hace la sintaxis.
