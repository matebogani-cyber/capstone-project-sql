-- =========================================================================
-- 02_data_cleaning.sql
-- Objetivo: dejar los datos listos para análisis, documentando cada
-- decisión sobre cómo tratar lo faltante o inconsistente.
--
-- Problemas detectados en los datos crudos (evidencia en la sección 5 del
-- README y en el reporte de calidad al final de este script):
--   1. clientes.ciudad llega con mayúsculas/minúsculas, espacios y
--      variantes con/sin tilde inconsistentes (ej: 'tucuman' / 'TUCUMAN' /
--      'Tucumán' deberían ser la misma ciudad).
--   2. clientes.email puede venir vacío ('').
--   3. Hay clientes duplicados: mismo email, distinto cliente_id.
--   4. pedidos.estado puede venir NULL (falla del sistema de origen).
--
-- Estrategia: en vez de sobreescribir los datos crudos (UPDATE destructivo),
-- se generan vistas "_limpio" que dejan trazabilidad completa de la
-- transformación. Esto permite auditar el dato original en cualquier
-- momento y es la práctica recomendada en un pipeline de análisis real.
-- =========================================================================

-- -------------------------------------------------------------------------
-- 2.1 clientes_limpio: normalización de ciudad, email vacío -> NULL
-- explícito, y deduplicación por email.
-- -------------------------------------------------------------------------
DROP VIEW IF EXISTS clientes_limpio;
CREATE VIEW clientes_limpio AS
WITH clientes_normalizados AS (
    SELECT
        cliente_id,
        nombre_cliente,
        -- '' -> NULL explícito (NULLIF). Un NULL representa "dato
        -- desconocido"; un string vacío es ambiguo y rompe agregaciones.
        NULLIF(TRIM(email), '') AS email,
        -- Normalizamos ciudad comparando SIN tildes (TRANSLATE) y en
        -- minúsculas, pero devolvemos siempre el nombre canónico correcto.
        CASE LOWER(TRIM(TRANSLATE(ciudad, 'áéíóúÁÉÍÓÚ', 'aeiouAEIOU')))
            WHEN 'buenos aires'   THEN 'Buenos Aires'
            WHEN 'bs as'          THEN 'Buenos Aires'
            WHEN 'cordoba'        THEN 'Córdoba'
            WHEN 'rosario'        THEN 'Rosario'
            WHEN 'mendoza'        THEN 'Mendoza'
            WHEN 'la plata'       THEN 'La Plata'
            WHEN 'salta'          THEN 'Salta'
            WHEN 'mar del plata'  THEN 'Mar del Plata'
            WHEN 'tucuman'        THEN 'Tucumán'
            ELSE INITCAP(TRIM(ciudad))  -- red de seguridad ante ciudades no previstas
        END AS ciudad,
        fecha_registro,
        -- Detectamos duplicados por email; si no tiene email, se trata
        -- como único (no se puede deduplicar sin una clave confiable).
        ROW_NUMBER() OVER (
            PARTITION BY COALESCE(NULLIF(TRIM(email), ''), 'sin_email_' || cliente_id)
            ORDER BY cliente_id
        ) AS orden_por_email
    FROM clientes
)
SELECT
    cliente_id,
    nombre_cliente,
    email,
    COALESCE(email, 'sin registrar') AS email_para_mostrar,  -- solo para reportes, nunca para agrupar
    ciudad,
    fecha_registro
FROM clientes_normalizados
WHERE orden_por_email = 1;  -- se descarta todo registro duplicado (se conserva el cliente_id más antiguo)

-- -------------------------------------------------------------------------
-- 2.2 pedidos_limpio: estado NULL -> 'sin_confirmar' explícito.
-- Regla de negocio: un NULL NO equivale a 'cancelado'; representa que el
-- sistema de origen no logró confirmar el estado del pedido.
-- -------------------------------------------------------------------------
DROP VIEW IF EXISTS pedidos_limpio;
CREATE VIEW pedidos_limpio AS
SELECT
    pedido_id,
    cliente_id,
    fecha_pedido,
    COALESCE(estado, 'sin_confirmar') AS estado
FROM pedidos;

-- -------------------------------------------------------------------------
-- 2.3 detalle_pedidos_limpio: descarta líneas con cantidad o precio
-- inválidos (defensivo; en este dataset no debería haber ninguna gracias a
-- los CHECK del esquema, pero en un pipeline real siempre se valida antes
-- de confiar en los datos).
-- -------------------------------------------------------------------------
DROP VIEW IF EXISTS detalle_pedidos_limpio;
CREATE VIEW detalle_pedidos_limpio AS
SELECT *
FROM detalle_pedidos
WHERE cantidad > 0
  AND precio_unitario > 0;

-- -------------------------------------------------------------------------
-- 2.4 Reporte de calidad de datos: evidencia cuantificada de la limpieza
-- -------------------------------------------------------------------------
SELECT
    (SELECT COUNT(*) FROM clientes)                                          AS clientes_crudos,
    (SELECT COUNT(*) FROM clientes_limpio)                                   AS clientes_unicos_tras_limpieza,
    (SELECT COUNT(*) FROM clientes WHERE NULLIF(TRIM(email), '') IS NULL)    AS emails_faltantes_detectados,
    (SELECT COUNT(*) FROM pedidos WHERE estado IS NULL)                      AS pedidos_sin_estado_detectados,
    (SELECT COUNT(DISTINCT ciudad) FROM clientes)                            AS variantes_de_ciudad_crudas,
    (SELECT COUNT(DISTINCT ciudad) FROM clientes_limpio)                     AS ciudades_unicas_tras_limpieza;
