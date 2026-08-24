-- =========================================================================
-- 03_analysis.sql
-- Objetivo: responder preguntas de negocio reales usando las vistas
-- limpias generadas en 02_data_cleaning.sql. Cada bloque documenta la
-- pregunta que responde y la técnica SQL utilizada.
--
-- Cubre los 4 análisis requeridos:
--   (1) Top clientes            -> ver PREGUNTA 1
--   (2) Tendencias temporales   -> ver PREGUNTA 2
--   (3) Productos menos vendidos -> ver PREGUNTA 3
--   (4) Window functions        -> RANK, ROW_NUMBER y LAG se usan en
--                                   varias preguntas (1, 2, 3 y 5)
-- =========================================================================


-- =========================================================================
-- PREGUNTA 1: TOP CLIENTES
-- ¿Cuáles son los 10 clientes con mayor gasto acumulado en pedidos
-- completados, y qué perfil tienen (ciudad, cantidad de pedidos)?
-- Técnica: JOIN de 3 tablas + GROUP BY + RANK() (window function) para
-- generar el ranking sin perder el detalle de cada cliente en la misma fila.
-- =========================================================================
SELECT
    c.cliente_id,
    c.nombre_cliente,
    c.ciudad,
    COUNT(DISTINCT p.pedido_id)                                    AS cantidad_pedidos,
    SUM(dp.cantidad * dp.precio_unitario)                          AS gasto_total,
    RANK() OVER (ORDER BY SUM(dp.cantidad * dp.precio_unitario) DESC) AS ranking_gasto
FROM clientes_limpio c
JOIN pedidos_limpio p           ON p.cliente_id = c.cliente_id
JOIN detalle_pedidos_limpio dp  ON dp.pedido_id = p.pedido_id
WHERE p.estado = 'completado'
GROUP BY c.cliente_id, c.nombre_cliente, c.ciudad
ORDER BY gasto_total DESC
LIMIT 10;


-- =========================================================================
-- PREGUNTA 2: TENDENCIAS TEMPORALES
-- ¿Cómo evolucionan las ventas mes a mes y cuál fue la variación
-- porcentual respecto al mes anterior?
-- Técnica: funciones de fecha (DATE_TRUNC, EXTRACT) + GROUP BY temporal +
-- LAG() (window function) para comparar cada mes contra el anterior sin
-- necesidad de un self-join.
-- =========================================================================
WITH ventas_mensuales AS (
    SELECT
        DATE_TRUNC('month', p.fecha_pedido)::DATE  AS mes,
        EXTRACT(YEAR  FROM p.fecha_pedido)::INT     AS anio,
        EXTRACT(MONTH FROM p.fecha_pedido)::INT     AS numero_mes,
        SUM(dp.cantidad * dp.precio_unitario)       AS ventas_totales
    FROM pedidos_limpio p
    JOIN detalle_pedidos_limpio dp ON dp.pedido_id = p.pedido_id
    WHERE p.estado = 'completado'
    GROUP BY DATE_TRUNC('month', p.fecha_pedido),
             EXTRACT(YEAR FROM p.fecha_pedido),
             EXTRACT(MONTH FROM p.fecha_pedido)
)
SELECT
    anio,
    numero_mes,
    ventas_totales,
    LAG(ventas_totales) OVER (ORDER BY mes)                         AS ventas_mes_anterior,
    ROUND(
        100.0 * (ventas_totales - LAG(ventas_totales) OVER (ORDER BY mes))
        / NULLIF(LAG(ventas_totales) OVER (ORDER BY mes), 0)
    , 2) AS variacion_pct_mes_anterior
FROM ventas_mensuales
ORDER BY mes;


-- =========================================================================
-- PREGUNTA 3: PRODUCTOS MENOS VENDIDOS
-- ¿Cuáles son los 10 productos con menor volumen de unidades vendidas?
-- Sirve para detectar productos que conviene sacar de catálogo o
-- promocionar antes de dar de baja el stock.
-- Técnica: JOIN + GROUP BY + RANK() (window function) ordenado ASC.
-- Se usa LEFT JOIN desde productos para que un producto con CERO ventas
-- también aparezca en el resultado (con INNER JOIN desaparecería).
-- =========================================================================
SELECT
    prod.producto_id,
    prod.nombre_producto,
    cat.nombre_categoria,
    COALESCE(SUM(dp.cantidad), 0)                                        AS unidades_vendidas,
    RANK() OVER (ORDER BY COALESCE(SUM(dp.cantidad), 0) ASC)             AS ranking_menos_vendido
FROM productos prod
JOIN categorias cat
    ON cat.categoria_id = prod.categoria_id
LEFT JOIN detalle_pedidos_limpio dp
    ON dp.producto_id = prod.producto_id
LEFT JOIN pedidos_limpio p
    ON p.pedido_id = dp.pedido_id
   AND p.estado = 'completado'
GROUP BY prod.producto_id, prod.nombre_producto, cat.nombre_categoria
ORDER BY unidades_vendidas ASC
LIMIT 10;


-- =========================================================================
-- PREGUNTA 4: PRODUCTOS MÁS VENDIDOS POR CATEGORÍA (top 3 de cada rubro)
-- No el top general, sino el top DENTRO de cada categoría: relevante para
-- decidir reposición de stock por rubro.
-- Técnica: JOIN + GROUP BY + ROW_NUMBER() con PARTITION BY (window
-- function). Se filtra con una sub-consulta porque PostgreSQL no soporta
-- la cláusula QUALIFY (sí existe en Snowflake/BigQuery); esta es la forma
-- estándar y portable de aplicar el filtro sobre el resultado de una
-- window function.
-- =========================================================================
WITH ventas_por_producto AS (
    SELECT
        cat.nombre_categoria,
        prod.nombre_producto,
        SUM(dp.cantidad)                     AS unidades_vendidas,
        ROW_NUMBER() OVER (
            PARTITION BY cat.nombre_categoria
            ORDER BY SUM(dp.cantidad) DESC
        ) AS puesto_en_categoria
    FROM detalle_pedidos_limpio dp
    JOIN productos prod      ON prod.producto_id = dp.producto_id
    JOIN categorias cat      ON cat.categoria_id = prod.categoria_id
    JOIN pedidos_limpio p    ON p.pedido_id = dp.pedido_id
    WHERE p.estado = 'completado'
    GROUP BY cat.nombre_categoria, prod.nombre_producto
)
SELECT nombre_categoria, nombre_producto, unidades_vendidas, puesto_en_categoria
FROM ventas_por_producto
WHERE puesto_en_categoria <= 3
ORDER BY nombre_categoria, puesto_en_categoria;


-- =========================================================================
-- PREGUNTA 5: CLIENTES RECURRENTES VS. DE COMPRA ÚNICA
-- ¿Qué porcentaje de la base de clientes volvió a comprar (2+ pedidos
-- completados) frente a quienes compraron una sola vez o nunca?
-- Técnica: LEFT JOIN + GROUP BY + CASE para segmentar, y una window
-- function (SUM() OVER) para calcular el porcentaje sobre el total sin
-- necesidad de una segunda consulta al total general.
-- =========================================================================
WITH pedidos_por_cliente AS (
    SELECT
        c.cliente_id,
        COUNT(p.pedido_id) AS cantidad_pedidos_completados
    FROM clientes_limpio c
    LEFT JOIN pedidos_limpio p
           ON p.cliente_id = c.cliente_id
          AND p.estado = 'completado'
    GROUP BY c.cliente_id
),
clientes_segmentados AS (
    SELECT
        cliente_id,
        CASE
            WHEN cantidad_pedidos_completados = 0 THEN 'Nunca compró'
            WHEN cantidad_pedidos_completados = 1 THEN 'Compra única'
            ELSE 'Recurrente'
        END AS segmento
    FROM pedidos_por_cliente
)
SELECT
    segmento,
    COUNT(*)                                            AS cantidad_clientes,
    ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 2)   AS porcentaje_del_total
FROM clientes_segmentados
GROUP BY segmento
ORDER BY cantidad_clientes DESC;


-- =========================================================================
-- PREGUNTA 6: TICKET PROMEDIO POR CIUDAD VS. PROMEDIO GENERAL
-- ¿En qué ciudades el ticket promedio por línea de pedido supera el
-- promedio general de la tienda?
-- Técnica: GROUP BY + AVG() OVER () (window function SIN partición) para
-- traer el promedio general en la misma pasada, evitando una sub-consulta
-- escalar separada que recorrería la tabla una segunda vez.
-- =========================================================================
WITH ticket_por_ciudad AS (
    SELECT
        c.ciudad,
        COUNT(DISTINCT p.pedido_id)                    AS cantidad_pedidos,
        AVG(dp.cantidad * dp.precio_unitario)          AS ticket_promedio_ciudad,
        AVG(AVG(dp.cantidad * dp.precio_unitario)) OVER () AS ticket_promedio_general
    FROM clientes_limpio c
    JOIN pedidos_limpio p           ON p.cliente_id = c.cliente_id
    JOIN detalle_pedidos_limpio dp  ON dp.pedido_id = p.pedido_id
    WHERE p.estado = 'completado'
    GROUP BY c.ciudad
)
SELECT
    ciudad,
    cantidad_pedidos,
    ROUND(ticket_promedio_ciudad, 2)  AS ticket_promedio_ciudad,
    ROUND(ticket_promedio_general, 2) AS ticket_promedio_general_tienda,
    CASE
        WHEN ticket_promedio_ciudad > ticket_promedio_general THEN 'Por encima del promedio'
        ELSE 'Por debajo del promedio'
    END AS comparacion_vs_general
FROM ticket_por_ciudad
ORDER BY ticket_promedio_ciudad DESC;


-- =========================================================================
-- PREGUNTA 7 (bonus): SEGMENTACIÓN DE CLIENTES POR VALOR (VIP / Regular /
-- Ocasional) usando CASE sobre el gasto acumulado por cliente.
-- La sub-consulta (derived table) acá SÍ es necesaria: CASE necesita
-- evaluar el gasto YA agregado por cliente, y SQL no permite anidar una
-- función de agregación dentro de otra en el mismo nivel (SUM dentro de
-- CASE dentro de SUM), por eso se resuelve en dos pasos.
-- =========================================================================
SELECT
    segmento,
    COUNT(*)                   AS cantidad_clientes,
    ROUND(AVG(gasto_total), 2) AS gasto_promedio_del_segmento
FROM (
    SELECT
        c.cliente_id,
        SUM(dp.cantidad * dp.precio_unitario) AS gasto_total,
        CASE
            WHEN SUM(dp.cantidad * dp.precio_unitario) >= 100000 THEN 'VIP'
            WHEN SUM(dp.cantidad * dp.precio_unitario) >= 30000  THEN 'Regular'
            ELSE 'Ocasional'
        END AS segmento
    FROM clientes_limpio c
    JOIN pedidos_limpio p           ON p.cliente_id = c.cliente_id
    JOIN detalle_pedidos_limpio dp  ON dp.pedido_id = p.pedido_id
    WHERE p.estado = 'completado'
    GROUP BY c.cliente_id
) AS gasto_por_cliente
GROUP BY segmento
ORDER BY gasto_promedio_del_segmento DESC;
