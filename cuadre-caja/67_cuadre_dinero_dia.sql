-- Cuadre de dinero de un día (para llenar la hoja CAJA).
-- Devuelve las órdenes CERRADAS del día operativo (lo cobrado antes de las 05:00
-- cuenta para el día anterior, igual que ventas_tarjeta_por_vendedor), cada una
-- con su total y la lista de medios de pago, y cuántas órdenes siguen abiertas.
-- La base no guarda el monto de cada pago: el reparto lo decide el script.
-- Solo lectura. Mismo esquema de permisos que ventas_tarjeta_por_vendedor
-- (la cuenta cargador_ventas tiene ventas:ver).
create or replace function core.cuadre_dinero_dia(p_fecha date)
 returns jsonb
 language sql
 stable
 set search_path to 'core', 'externo', 'public'
as $function$
  select jsonb_build_object(
    'fecha', p_fecha,
    'abiertas', (
      select count(*)
        from externo.ventas_orden o
       where not o.cerrada
         and (case when o.hora_apertura < time '05:00' then o.fecha_apertura - 1 else o.fecha_apertura end) = p_fecha
    ),
    'ordenes', coalesce((
      select jsonb_agg(jsonb_build_object('ov', d.numero_orden, 'total', d.total, 'medios', d.medios)
                       order by d.numero_orden)
        from (
          select o.numero_orden, o.total,
                 coalesce((
                   select jsonb_agg(x.m order by x.k)
                     from (
                       select k, btrim(p.datos ->> k) as m
                         from externo.ventas_producto p
                        cross join unnest(array['MEDIO DE PAGO 1','MEDIO DE PAGO 2','MEDIO DE PAGO 3','MEDIO DE PAGO 4']) k
                        where p.numero_orden = o.numero_orden and p.linea = 1
                     ) x
                    where x.m is not null and x.m not in ('', '-')
                 ), '[]'::jsonb) as medios
            from externo.ventas_orden o
           where o.cerrada
             and o.fecha_venta between p_fecha and p_fecha + 1
             and (case when o.hora_venta < time '05:00' then o.fecha_venta - 1 else o.fecha_venta end) = p_fecha
        ) d
    ), '[]'::jsonb)
  );
$function$;

grant execute on function core.cuadre_dinero_dia(date) to authenticated;
notify pgrst, 'reload schema';

-- Comprobación (solo lectura): debe dar 25 órdenes el 10/12/2026.
-- select jsonb_array_length(core.cuadre_dinero_dia('2026-12-10') -> 'ordenes');
