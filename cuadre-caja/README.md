# Llenado automático de CAJA con el cuadre de dinero de IDPOS

Dos piezas:

1. `67_cuadre_dinero_dia.sql` — se ejecuta una vez en el SQL Editor de Supabase. Crea `core.cuadre_dinero_dia(fecha)`.
2. `CuadreCaja.gs` — se pega como archivo nuevo en el proyecto de Apps Script (el de Base.gs). Usa las propiedades `SUPABASE_EMAIL` y `SUPABASE_PASSWORD` que ya existen.

Orden de instalación: SQL → pegar `CuadreCaja.gs` → ejecutar `probarCuadre()` y `compararCuadre()` (no escriben) → ejecutar `instalarDisparadorCuadre()` una vez.

`prueba.js` (`node prueba.js`) prueba la lógica de reparto con las cifras reales del 9 y 10/12/2026.
