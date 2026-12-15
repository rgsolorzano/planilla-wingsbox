-- Peso de botella de los licores (2026-12-15).
-- Agrega core.articulos.peso_botella (oz, por defecto 0) y deja que guardar_articulo lo reciba.
-- EJECUTAR ANTES de publicar la versión 2026-12-15.1 de la app: la app nueva lee la columna.
-- La app vieja sigue funcionando después de este SQL: no manda el parámetro nuevo y el peso se conserva.
begin;

alter table core.articulos add column if not exists peso_botella numeric not null default 0;

-- guardar_articulo cambia de firma (un parámetro más al final). Se guardan los permisos actuales
-- y se vuelven a dar a la función nueva.
do $$
declare v_grantees text[];
begin
  select coalesce(array_agg(distinct case when a.grantee = 0 then 'public' else quote_ident(r.rolname) end), '{}')
    into v_grantees
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
    left join pg_roles r on r.oid = a.grantee
   where n.nspname = 'core' and p.proname = 'guardar_articulo' and a.privilege_type = 'EXECUTE';
  perform set_config('wb.grantees', array_to_string(v_grantees, ','), true);
end $$;

drop function core.guardar_articulo(text, uuid, text, text, text, text, numeric, numeric, numeric, boolean, integer, text, numeric, text, numeric);

CREATE OR REPLACE FUNCTION core.guardar_articulo(p_clave text, p_id uuid DEFAULT NULL::uuid, p_categoria text DEFAULT NULL::text, p_nombre text DEFAULT NULL::text, p_unidad text DEFAULT NULL::text, p_subcategoria text DEFAULT NULL::text, p_tamano_ml numeric DEFAULT NULL::numeric, p_oz_botella numeric DEFAULT NULL::numeric, p_stock_minimo numeric DEFAULT NULL::numeric, p_activo boolean DEFAULT true, p_version integer DEFAULT NULL::integer, p_id_externo text DEFAULT NULL::text, p_botellas_vacias numeric DEFAULT NULL::numeric, p_unidades text DEFAULT NULL::text, p_orden numeric DEFAULT NULL::numeric, p_peso_botella numeric DEFAULT NULL::numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'core', 'public'
AS $function$
declare
  v_previo jsonb; v_actual core.articulos%rowtype; v_filas integer; v_result jsonb;
  v_retirado core.articulos%rowtype;
begin
  if p_clave is not null then
    v_previo := audit.fn_idem_leer(p_clave);
    if v_previo is not null then return v_previo || jsonb_build_object('estado','repetido'); end if;
  end if;
  if p_nombre is null or btrim(p_nombre) = '' then
    return jsonb_build_object('estado','conflicto','motivo','el artículo necesita un nombre');
  end if;

  /* ── Alta ── */
  if p_id is null then
    begin
      insert into core.articulos (id_externo, categoria, nombre, unidad, subcategoria, tamano_ml,
                                  oz_por_botella, peso_botella, stock_minimo, botellas_vacias, unidades, orden, activo)
      values (nullif(btrim(p_id_externo),''), p_categoria, btrim(p_nombre), p_unidad, p_subcategoria,
              p_tamano_ml, p_oz_botella, coalesce(p_peso_botella, 0), p_stock_minimo, p_botellas_vacias, p_unidades,
              round(p_orden)::integer, coalesce(p_activo, true))
      returning * into v_actual;
      v_result := jsonb_build_object('estado','creado','id',v_actual.id,'version',v_actual.version);
    exception
      when insufficient_privilege then return jsonb_build_object('estado','denegado','accion','crear');
      when check_violation then
        return jsonb_build_object('estado','conflicto','motivo','categoría no válida: '||coalesce(p_categoria,'(nula)'));
      when not_null_violation then
        return jsonb_build_object('estado','conflicto','motivo','falta la categoría del artículo');
      when unique_violation then
        if exists (select 1 from core.articulos where id_externo = nullif(btrim(p_id_externo),'')) then
          return jsonb_build_object('estado','conflicto','motivo','ya existe un artículo con ese identificador');
        end if;
        /* ¿Choca con uno RETIRADO del mismo nombre y unidad? Entonces es el
           mismo producto que vuelve: se recupera, con su historia, y pasa a
           llevar el id que la app le acaba de dar. */
        select * into v_retirado from core.articulos
         where categoria = p_categoria and nombre = btrim(p_nombre)
           and unidad is not distinct from p_unidad
           and (not activo or eliminado);
        if not found then
          return jsonb_build_object('estado','conflicto',
            'motivo','ya existe un artículo con ese nombre y unidad en esa categoría');
        end if;
        update core.articulos
           set id_externo = nullif(btrim(p_id_externo),''), activo = coalesce(p_activo, true), eliminado = false,
               subcategoria = p_subcategoria, tamano_ml = p_tamano_ml, oz_por_botella = p_oz_botella,
               peso_botella = coalesce(p_peso_botella, peso_botella),
               stock_minimo = p_stock_minimo, botellas_vacias = p_botellas_vacias,
               unidades = p_unidades, orden = round(p_orden)::integer
         where id = v_retirado.id
         returning * into v_actual;
        get diagnostics v_filas = row_count;
        if v_filas = 0 then return jsonb_build_object('estado','denegado','accion','crear'); end if;
        v_result := jsonb_build_object('estado','creado','id',v_actual.id,'version',v_actual.version,
                                       'recuperado', true);
      when others then
        if sqlerrm like '%row-level security%' or sqlerrm like '%seguridad a nivel de fila%'
          then return jsonb_build_object('estado','denegado','accion','crear'); end if;
        raise;
    end;

  /* ── Edición: solo las columnas que la pestaña de esa categoría lleva ── */
  else
    select * into v_actual from core.articulos where id = p_id;
    if not found then
      return jsonb_build_object('estado','conflicto','motivo','ese artículo no está disponible');
    end if;
    if p_version is null or p_version <> v_actual.version then
      return jsonb_build_object('estado','conflicto',
        'motivo', case when p_version is null then 'falta indicar qué versión del artículo estabas editando'
                       else 'alguien más lo modificó mientras lo editabas' end,
        'id', v_actual.id, 'version', v_actual.version,
        'actual', jsonb_build_object('nombre', v_actual.nombre, 'unidad', v_actual.unidad,
                                     'activo', v_actual.activo, 'actualizado_en', v_actual.actualizado_en,
                                     'actualizado_por', v_actual.actualizado_por));
    end if;
    begin
      /* Cada pestaña lleva sus columnas y nada más. Lo que la pestaña no
         trae, la pantalla no lo ve, así que no puede estar "dejándolo en
         blanco" a propósito: se conserva. La categoría y el id_externo no se
         tocan nunca: son la identidad de la ficha. */
      update core.articulos a
         set nombre          = btrim(p_nombre),
             unidad          = case when a.categoria = 'cocina'  then p_unidad          else a.unidad end,
             subcategoria    = case when a.categoria = 'bebidas' then p_subcategoria    else a.subcategoria end,
             tamano_ml       = case when a.categoria = 'licores' then p_tamano_ml       else a.tamano_ml end,
             oz_por_botella  = case when a.categoria = 'licores' then p_oz_botella      else a.oz_por_botella end,
             peso_botella    = case when a.categoria = 'licores' then coalesce(p_peso_botella, a.peso_botella) else a.peso_botella end,
             stock_minimo    = case when a.categoria = 'bebidas' then p_stock_minimo    else a.stock_minimo end,
             botellas_vacias = case when a.categoria = 'bebidas' then p_botellas_vacias else a.botellas_vacias end,
             unidades        = case when a.categoria = 'salon'   then p_unidades        else a.unidades end,
             orden           = case when a.categoria = 'cocina'  then round(p_orden)::integer else a.orden end,
             /* activo, en cambio, vale para TODAS las categorías si se pide:
                la primera versión lo limitaba a bebidas, y entonces desactivar
                un artículo de salón respondía "actualizado" sin desactivarlo.
                Quien no quiera tocarlo manda null. */
             activo          = coalesce(p_activo, a.activo)
       where a.id = p_id and a.version = p_version
       returning * into v_actual;
    exception
      when unique_violation then
        return jsonb_build_object('estado','conflicto','motivo','ya existe otro artículo con ese nombre y unidad en esa categoría');
    end;
    get diagnostics v_filas = row_count;
    if v_filas = 0 then return jsonb_build_object('estado','denegado','accion','actualizar'); end if;
    v_result := jsonb_build_object('estado','actualizado','id',v_actual.id,'version',v_actual.version);
  end if;

  if p_clave is not null then perform audit.fn_idem_guardar(p_clave, 'guardar_articulo', v_result); end if;
  return v_result;
end $function$;

-- Vuelve a dar los permisos que tenía la función anterior.
do $$
declare g text;
begin
  foreach g in array string_to_array(nullif(current_setting('wb.grantees', true), ''), ',') loop
    execute format('grant execute on function core.guardar_articulo(text, uuid, text, text, text, text, numeric, numeric, numeric, boolean, integer, text, numeric, text, numeric, numeric) to %s', g);
  end loop;
end $$;

commit;
notify pgrst, 'reload schema';

-- Comprobaciones (solo lectura):
-- select count(*) filter (where peso_botella = 0) as en_cero, count(*) as licores from core.articulos where categoria = 'licores';
-- select grantee from information_schema.routine_privileges where routine_schema = 'core' and routine_name = 'guardar_articulo';
