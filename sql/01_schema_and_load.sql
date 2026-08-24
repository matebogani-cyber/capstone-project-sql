-- =========================================================================
-- 01_schema_and_load.sql
-- Proyecto Capstone: Análisis de Datos con PostgreSQL
-- Base de datos objetivo: capstone_project
--
-- Este script debe correrse ya CONECTADO a la base 'capstone_project'.
-- Si todavía no existe, crearla primero desde la terminal (fuera de psql):
--     createdb capstone_project
-- o, dentro de psql conectado a otra base (ej. 'postgres'):
--     CREATE DATABASE capstone_project;
--     \c capstone_project
-- =========================================================================

-- Empezamos limpio: si ya existían las tablas de una corrida anterior, las
-- eliminamos para poder recrear el esquema desde cero. CASCADE es necesario
-- porque 02_data_cleaning.sql crea vistas que dependen de estas tablas;
-- sin CASCADE, correr este script una segunda vez fallaría.
DROP TABLE IF EXISTS detalle_pedidos CASCADE;
DROP TABLE IF EXISTS pedidos CASCADE;
DROP TABLE IF EXISTS productos CASCADE;
DROP TABLE IF EXISTS categorias CASCADE;
DROP TABLE IF EXISTS clientes CASCADE;

-- -------------------------------------------------------------------------
-- Tabla: categorias
-- Catálogo de categorías de productos.
-- -------------------------------------------------------------------------
CREATE TABLE categorias (
    categoria_id     INTEGER PRIMARY KEY,
    nombre_categoria VARCHAR(50) NOT NULL
);

-- -------------------------------------------------------------------------
-- Tabla: productos
-- Catálogo de productos. precio = precio de venta actual, costo = costo
-- interno (necesario para calcular márgenes en análisis futuros).
-- Tipos NUMERIC(10,2) para valores monetarios: evita los errores de
-- redondeo de FLOAT/REAL en cálculos financieros.
-- -------------------------------------------------------------------------
CREATE TABLE productos (
    producto_id      INTEGER PRIMARY KEY,
    nombre_producto  VARCHAR(100) NOT NULL,
    categoria_id     INTEGER REFERENCES categorias(categoria_id),
    precio           NUMERIC(10, 2) NOT NULL CHECK (precio > 0),
    costo            NUMERIC(10, 2) NOT NULL CHECK (costo > 0)
);

-- -------------------------------------------------------------------------
-- Tabla: clientes
-- 'ciudad' llega sin normalizar (mayúsculas, espacios, tildes) y 'email'
-- puede venir vacío -> se resuelve en 02_data_cleaning.sql
-- -------------------------------------------------------------------------
CREATE TABLE clientes (
    cliente_id       INTEGER PRIMARY KEY,
    nombre_cliente   VARCHAR(100) NOT NULL,
    email            VARCHAR(150),
    ciudad           VARCHAR(50),
    fecha_registro   DATE
);

-- -------------------------------------------------------------------------
-- Tabla: pedidos
-- Cabecera de pedidos. 'estado' puede venir NULL cuando el sistema de
-- origen no logró confirmar el estado (falla de integración real).
-- fecha_pedido usa tipo DATE (no VARCHAR) para poder aplicar funciones de
-- fecha (DATE_TRUNC, EXTRACT) directamente sin conversiones.
-- -------------------------------------------------------------------------
CREATE TABLE pedidos (
    pedido_id     INTEGER PRIMARY KEY,
    cliente_id    INTEGER REFERENCES clientes(cliente_id),
    fecha_pedido  DATE NOT NULL,
    estado        VARCHAR(20)
);

-- -------------------------------------------------------------------------
-- Tabla: detalle_pedidos
-- Detalle de cada pedido (relación muchos-a-muchos entre pedidos y
-- productos). precio_unitario se guarda "congelado" al momento de la
-- venta, por eso puede diferir levemente del precio actual en productos.
-- -------------------------------------------------------------------------
CREATE TABLE detalle_pedidos (
    detalle_id       INTEGER PRIMARY KEY,
    pedido_id        INTEGER REFERENCES pedidos(pedido_id),
    producto_id      INTEGER REFERENCES productos(producto_id),
    cantidad         INTEGER NOT NULL CHECK (cantidad > 0),
    precio_unitario  NUMERIC(10, 2) NOT NULL CHECK (precio_unitario > 0)
);

-- -------------------------------------------------------------------------
-- Índices: solo sobre las columnas que se usan en JOIN/WHERE en
-- 03_analysis.sql. Indexar columnas que no se consultan solo ralentiza las
-- cargas sin aportar velocidad de lectura (ver README, sección 7).
-- -------------------------------------------------------------------------
CREATE INDEX idx_productos_categoria       ON productos(categoria_id);
CREATE INDEX idx_pedidos_cliente           ON pedidos(cliente_id);
CREATE INDEX idx_pedidos_fecha             ON pedidos(fecha_pedido);
CREATE INDEX idx_detalle_pedidos_pedido    ON detalle_pedidos(pedido_id);
CREATE INDEX idx_detalle_pedidos_producto  ON detalle_pedidos(producto_id);

-- =========================================================================
-- CARGA DE DATOS
-- \copy es un meta-comando de psql (se ejecuta del lado del cliente, no
-- requiere permisos de superusuario en el servidor, a diferencia de COPY).
-- Ejecutar este archivo con psql desde la RAÍZ del repositorio, conectado
-- a la base capstone_project:
--   psql -d capstone_project -f sql/01_schema_and_load.sql
-- =========================================================================
\copy categorias        FROM 'data/categorias.csv'        WITH (FORMAT csv, HEADER true, ENCODING 'UTF8');
\copy productos          FROM 'data/productos.csv'          WITH (FORMAT csv, HEADER true, ENCODING 'UTF8');
\copy clientes          FROM 'data/clientes.csv'          WITH (FORMAT csv, HEADER true, ENCODING 'UTF8');
\copy pedidos            FROM 'data/pedidos.csv'            WITH (FORMAT csv, HEADER true, NULL '');
\copy detalle_pedidos    FROM 'data/detalle_pedidos.csv'    WITH (FORMAT csv, HEADER true);

-- Verificación rápida de la carga (conteo de filas por tabla)
SELECT 'categorias'         AS tabla, COUNT(*) AS filas FROM categorias
UNION ALL
SELECT 'productos',                  COUNT(*) FROM productos
UNION ALL
SELECT 'clientes',                   COUNT(*) FROM clientes
UNION ALL
SELECT 'pedidos',                    COUNT(*) FROM pedidos
UNION ALL
SELECT 'detalle_pedidos',            COUNT(*) FROM detalle_pedidos;
