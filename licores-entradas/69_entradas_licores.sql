-- ============================================================================
-- 69 · ENTRADAS DE BOTELLAS DE LICORES
-- ----------------------------------------------------------------------------
-- Para qué: poder registrar las botellas que LLEGAN (compra al proveedor) en
-- el Inventario Diario de Licores, de modo que el cotejo no las cuente como
-- consumo negativo (caso del vino del 18/12: entraron 12 botellas).
--
-- Qué cambia: SOLO la regla movimientos_tipo_check, que pasa de aceptar
-- ingreso | salida | merma | traslado  a aceptar además  entrada.
--   · 'ingreso' de un licor sigue siendo el INVENTARIO CONTADO del día.
--   · 'entrada' = botellas que llegaron ese día (cantidad y cantidad_botellas
--     llevan el nº de botellas). Una por licor y día (ya lo garantiza la
--     clave única articulo + fecha + tipo).
--
-- Qué NO cambia: core.guardar_movimiento y core.borrar_movimiento no validan
-- el tipo (lo hace esta regla), así que no se tocan. Ninguna fila existente
-- se modifica: todas cumplen la regla nueva.
--
-- Orden: ejecutar ESTE script ANTES de aprobar el PR de la app. Se puede
-- ejecutar más de una vez sin problema.
-- ============================================================================
begin;

alter table core.movimientos drop constraint if exists movimientos_tipo_check;

alter table core.movimientos
  add constraint movimientos_tipo_check
  check (tipo = any (array['ingreso'::text, 'salida'::text, 'merma'::text, 'traslado'::text, 'entrada'::text]));

commit;

-- Verificación (debe listar los cinco tipos):
-- select pg_get_constraintdef(oid) from pg_constraint where conname = 'movimientos_tipo_check';
