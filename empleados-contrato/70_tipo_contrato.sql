-- ============================================================================
-- 70 · TIPO DE CONTRATO Y SUELDOS MENSUALES EN LAS CONDICIONES LABORALES
-- ----------------------------------------------------------------------------
-- Agrega a core.condiciones_laborales:
--   tipo_contrato    'Libre' | 'Proceso' | 'Planilla'
--   sueldo_bruto     sueldo mensual bruto
--   planilla_mensual sueldo planilla mensual
-- Las columnas antiguas NO se tocan: sueldo_quincenal (pago quincenal total) y
-- sueldo_planilla (pago quincenal planilla) pasan a ser valores derivados que
-- la app sigue escribiendo, y horas_cierre queda como histórico. Así nada que
-- ya lee esas columnas cambia y los períodos pasados dan lo mismo que antes.
--
-- Los empleados actuales se convierten con:
--   libre                    -> Libre,   bruto 0,                   planilla 0
--   sueldo_planilla > 0      -> Planilla, bruto = 2*quincenal + AFP - ajuste,
--                                          planilla = 2*planilla + AFP
--   resto                    -> Proceso, bruto = 2*quincenal,       planilla 0
--
-- También reemplaza core.guardar_condicion_laboral por una versión que recibe
-- los tres datos nuevos (con valor por defecto, así que una llamada antigua
-- sigue funcionando). Los permisos de la función se conservan.
--
-- Orden: ejecutar ESTE script ANTES de aprobar el PR. Se puede repetir.
-- ============================================================================
begin;

-- 1) Columnas nuevas ---------------------------------------------------------
alter table core.condiciones_laborales
  add column if not exists tipo_contrato    text,
  add column if not exists sueldo_bruto     numeric not null default 0,
  add column if not exists planilla_mensual numeric not null default 0;

alter table core.condiciones_laborales drop constraint if exists condiciones_tipo_contrato_check;
alter table core.condiciones_laborales
  add constraint condiciones_tipo_contrato_check
  check (tipo_contrato is null or tipo_contrato in ('Libre','Proceso','Planilla'));

-- 2) Conversión de las condiciones existentes (solo las que aún no la tienen)
update core.condiciones_laborales set
  tipo_contrato    = case when es_libre then 'Libre'
                          when sueldo_planilla > 0 then 'Planilla'
                          else 'Proceso' end,
  sueldo_bruto     = case when es_libre then 0
                          when sueldo_planilla > 0 then round(2*sueldo_quincenal + afp_comision - ajuste_planilla, 2)
                          else round(2*sueldo_quincenal, 2) end,
  planilla_mensual = case when not es_libre and sueldo_planilla > 0
                          then round(2*sueldo_planilla + afp_comision, 2) else 0 end
where tipo_contrato is null;

-- 3) Reemplazar la función conservando sus permisos ---------------------------
-- Todo en UN bloque (sin tablas temporales: el editor puede separar sentencias).
-- Permisos: los de la función anterior; si ya no existe (reintento), los de
-- core.guardar_empleado, que se publica igual.
do $bloque$
declare
  v_acl aclitem[];
  v_viejo regprocedure := to_regprocedure('core.guardar_condicion_laboral(text,text,uuid,date,date,text,boolean,numeric,numeric,numeric,numeric,numeric,numeric,integer)');
  v_nuevo regprocedure;
  r record;
begin
  if v_viejo is not null then
    select proacl into v_acl from pg_proc where oid = v_viejo;
  else
    select p.proacl into v_acl from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'core' and p.proname = 'guardar_empleado' limit 1;
  end if;

  drop function if exists core.guardar_condicion_laboral(text,text,uuid,date,date,text,boolean,numeric,numeric,numeric,numeric,numeric,numeric,integer);
  drop function if exists core.guardar_condicion_laboral(text,text,uuid,date,date,text,boolean,numeric,numeric,numeric,numeric,numeric,numeric,integer,text,numeric,numeric);

  execute $fn$
create function core.guardar_condicion_laboral(
  p_clave text, p_id_externo text, p_empleado uuid, p_desde date,
  p_hasta date DEFAULT NULL::date, p_puesto text DEFAULT NULL::text, p_es_libre boolean DEFAULT false,
  p_sueldo_quincenal numeric DEFAULT 0, p_sueldo_hora numeric DEFAULT 0, p_sueldo_planilla numeric DEFAULT 0,
  p_afp_comision numeric DEFAULT 0, p_ajuste_planilla numeric DEFAULT 0, p_horas_cierre numeric DEFAULT 0,
  p_version integer DEFAULT NULL::integer,
  p_tipo_contrato text DEFAULT NULL::text, p_sueldo_bruto numeric DEFAULT 0, p_planilla_mensual numeric DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'core', 'public'
AS $cuerpo$
declare
  v_previo jsonb; v_actual core.condiciones_laborales%rowtype; v_filas integer; v_result jsonb;
  v_tipo text;
begin
  if p_clave is not null then
    v_previo := audit.fn_idem_leer(p_clave);
    if v_previo is not null then return v_previo || jsonb_build_object('estado','repetido'); end if;
  end if;
  if p_id_externo is null or btrim(p_id_externo) = '' then
    return jsonb_build_object('estado','conflicto','motivo','falta el identificador de la condición');
  end if;
  if p_desde is null then
    return jsonb_build_object('estado','conflicto','motivo','la condición necesita una fecha de inicio');
  end if;
  if p_puesto is null or btrim(p_puesto) = '' then
    return jsonb_build_object('estado','conflicto','motivo','la condición necesita un puesto');
  end if;

  -- Si la llamada no trae el tipo de contrato (versión antigua de la app), se deriva.
  v_tipo := coalesce(nullif(btrim(p_tipo_contrato), ''),
                     case when coalesce(p_es_libre,false) then 'Libre'
                          when coalesce(p_sueldo_planilla,0) > 0 then 'Planilla'
                          else 'Proceso' end);

  select * into v_actual from core.condiciones_laborales where id_externo = p_id_externo;

  begin
    if not found then
      insert into core.condiciones_laborales (id_externo, empleado_id, desde, hasta, puesto, es_libre,
             sueldo_quincenal, sueldo_hora, sueldo_planilla, afp_comision, ajuste_planilla, horas_cierre,
             tipo_contrato, sueldo_bruto, planilla_mensual)
      values (p_id_externo, p_empleado, p_desde, p_hasta, btrim(p_puesto), coalesce(p_es_libre,false),
              coalesce(p_sueldo_quincenal,0), coalesce(p_sueldo_hora,0), coalesce(p_sueldo_planilla,0),
              coalesce(p_afp_comision,0), coalesce(p_ajuste_planilla,0), coalesce(p_horas_cierre,0),
              v_tipo, coalesce(p_sueldo_bruto,0), coalesce(p_planilla_mensual,0))
      returning * into v_actual;
      v_result := jsonb_build_object('estado','creado','id',v_actual.id,'version',v_actual.version);
    else
      if v_actual.empleado_id <> p_empleado then
        return jsonb_build_object('estado','conflicto','motivo','esa condición pertenece a otro empleado');
      end if;
      if p_version is null or p_version <> v_actual.version then
        return jsonb_build_object('estado','conflicto',
          'motivo', case when p_version is null then 'ya existe esa condición'
                         else 'alguien más la modificó mientras la editabas' end,
          'id', v_actual.id, 'version', v_actual.version,
          'actual', jsonb_build_object('desde', v_actual.desde, 'hasta', v_actual.hasta,
                                       'puesto', v_actual.puesto,
                                       'sueldo_quincenal', v_actual.sueldo_quincenal,
                                       'actualizado_en', v_actual.actualizado_en,
                                       'actualizado_por', v_actual.actualizado_por));
      end if;
      update core.condiciones_laborales
         set desde = p_desde, hasta = p_hasta, puesto = btrim(p_puesto),
             es_libre = coalesce(p_es_libre,false),
             sueldo_quincenal = coalesce(p_sueldo_quincenal,0), sueldo_hora = coalesce(p_sueldo_hora,0),
             sueldo_planilla = coalesce(p_sueldo_planilla,0), afp_comision = coalesce(p_afp_comision,0),
             ajuste_planilla = coalesce(p_ajuste_planilla,0), horas_cierre = coalesce(p_horas_cierre,0),
             tipo_contrato = v_tipo, sueldo_bruto = coalesce(p_sueldo_bruto,0),
             planilla_mensual = coalesce(p_planilla_mensual,0)
       where id = v_actual.id and version = p_version
       returning * into v_actual;
      get diagnostics v_filas = row_count;
      if v_filas = 0 then return jsonb_build_object('estado','denegado','accion','actualizar'); end if;
      v_result := jsonb_build_object('estado','actualizado','id',v_actual.id,'version',v_actual.version);
    end if;
  exception
    when exclusion_violation then
      return jsonb_build_object('estado','conflicto',
        'motivo','esa vigencia se solapa con otra condición del mismo empleado: cierra primero la anterior');
    when check_violation then
      return jsonb_build_object('estado','conflicto','motivo','la fecha de fin es anterior a la de inicio o el tipo de contrato no es válido');
    when foreign_key_violation then
      return jsonb_build_object('estado','conflicto','motivo','ese empleado no existe');
    when insufficient_privilege then
      return jsonb_build_object('estado','denegado','accion','guardar');
    when others then
      if sqlerrm like '%row-level security%' or sqlerrm like '%seguridad a nivel de fila%'
        then return jsonb_build_object('estado','denegado','accion','guardar'); end if;
      raise;
  end;

  if p_clave is not null then perform audit.fn_idem_guardar(p_clave, 'guardar_condicion_laboral', v_result); end if;
  return v_result;
end $cuerpo$
  $fn$;

  v_nuevo := to_regprocedure('core.guardar_condicion_laboral(text,text,uuid,date,date,text,boolean,numeric,numeric,numeric,numeric,numeric,numeric,integer,text,numeric,numeric)');
  if v_acl is not null then
    execute format('revoke all on function %s from public', v_nuevo);
    for r in select grantee, privilege_type from aclexplode(v_acl) where privilege_type = 'EXECUTE' loop
      execute format('grant execute on function %s to %s', v_nuevo,
        case when r.grantee = 0 then 'public' else quote_ident((select rolname from pg_roles where oid = r.grantee)) end);
    end loop;
  end if;
end
$bloque$;

commit;

-- Verificación:
-- select tipo_contrato, count(*), sum(sueldo_bruto) from core.condiciones_laborales group by 1;
-- select proacl from pg_proc where proname = 'guardar_condicion_laboral';  -- debe coincidir con los permisos de antes
