# Reportes automáticos (correo y WhatsApp)

Cada día un navegador automático (GitHub Actions) abre la app publicada, entra con una
cuenta técnica de **solo lectura**, fotografía los reportes tal como se ven en pantalla y los
envía. No reescribe ninguna regla: lo que llega es lo que muestra la app.

| Hora (Lima) | Reporte | Correo | WhatsApp (2 números) |
|---|---|---|---|
| 7:07 | Alerta de Insumos, pestaña «Stock mínimo» | ✅ | ✅ |
| 7:07 | Cuadre de Alas (7 días, hasta ayer) | ✅ | ✅ |
| 7:07 | Consumo y rendimiento (anteayer y ayer, con «Filtra alertas») | ✅ | — |
| 14:07 | Cotejos de bebidas (anteayer y ayer, por día; es el cuadro Cotejos de Consolidado Bebidas) | ✅ | — |

> **Repositorio público:** los registros de GitHub Actions los puede ver cualquiera. Por eso el
> script no imprime datos del negocio ni sube las imágenes como *artifacts*. Mantén eso así.

## Puesta en marcha (una sola vez)

### 1. Cuenta técnica en Supabase
1. Supabase → Authentication → Users → **Add user**: correo `reportes@wingsbox.pe` (no necesita
   buzón), una contraseña larga y aleatoria, *Auto Confirm User* activado.
2. Crea un rol de **solo lectura** y asígnaselo (SQL Editor de Supabase):

   ```sql
   insert into core.roles (nombre, descripcion)
   select 'lector_reportes', 'Cuenta automática de solo lectura: reportes de inventario y ventas'
   where not exists (select 1 from core.roles where nombre = 'lector_reportes');

   insert into core.rol_permiso (rol_id, permiso_id)
   select r.id, p.id
   from core.roles r, core.permisos p
   where r.nombre = 'lector_reportes'
     and ((p.modulo = 'inventario' and p.accion = 'ver') or (p.modulo = 'ventas' and p.accion = 'ver'))
     and not exists (select 1 from core.rol_permiso x where x.rol_id = r.id and x.permiso_id = p.id);

   select core.asignar_rol('reportes@wingsbox.pe', 'lector_reportes');
   ```

   Comprobación: debe listar exactamente `inventario/ver` y `ventas/ver`:

   ```sql
   select p.modulo, p.accion from core.roles r
   join core.rol_permiso rp on rp.rol_id = r.id
   join core.permisos p on p.id = rp.permiso_id
   where r.nombre = 'lector_reportes';
   ```
3. La app decide los menús por correo en el navegador; el script lo añade en memoria al abrir la
   app, así que **no hace falta tocar `index.html`**. La seguridad real son las políticas de la
   base según el rol del paso 2.

### 2. Gmail (envío del correo)
La cuenta que envía (por ejemplo `multiboxes.peru@gmail.com`) necesita verificación en dos pasos y
una **contraseña de aplicación** (cuenta de Google → Seguridad → Contraseñas de aplicaciones).

### 3. WhatsApp (API oficial de Meta)
1. En tu cuenta de Meta Business crea una cuenta de WhatsApp Business (WABA) y agrega el número
   que enviará los reportes.
   * Si usas el número del negocio que ya está en la app **WhatsApp Business**, hay que activar la
     *coexistencia* (la app debe ser v2.24.17 o superior y abrirse al menos cada 13 días).
     Si Meta no ofrece esa opción en tu cuenta, usa **otro número** solo para la API.
2. Crea una **plantilla** (WhatsApp Manager → Plantillas de mensajes):
   * Nombre: `reporte_wingsbox` · Categoría: **Utilidad** · Idioma: Español
   * Encabezado: **Imagen** (sube cualquier imagen de ejemplo)
   * Cuerpo: `Reporte automático de Wingsbox: {{1}}. Revisa la imagen adjunta.`
     (ejemplo de la variable: `Insumos en alerta · Stock mínimo · 10/12/2026`)
3. Business Settings → Usuarios del sistema: crea uno, asígnale la app y el WABA, y genera un
   **token permanente** con los permisos `whatsapp_business_messaging` y
   `whatsapp_business_management`.
4. Anota el **ID del número de teléfono** (WhatsApp Manager → Configuración de la API).

### 4. Secretos y variables en GitHub
Repositorio → Settings → Secrets and variables → Actions.

**Secrets**

| Nombre | Valor |
|---|---|
| `REPORT_EMAIL` / `REPORT_PASSWORD` | La cuenta técnica del paso 1 |
| `SMTP_USER` / `SMTP_APP_PASSWORD` | Gmail que envía y su contraseña de aplicación |
| `MAIL_TO` | `multiboxes.peru@gmail.com` (si se omite, usa `SMTP_USER`) |
| `WA_TOKEN` / `WA_PHONE_ID` | Token permanente e ID del número |
| `WA_TO` | Los 2 números de destino con código de país, separados por coma: `51999111222,51999333444` |

**Variables** (opcionales): `WA_TEMPLATE` (por defecto `reporte_wingsbox`) y `WA_LANG` (por defecto `es`).

### 5. Primera prueba
Actions → «Reportes de la mañana» → **Run workflow** → marca *solo correo*. Revisa el correo.
Si se ve bien, vuelve a ejecutarlo sin marcar la casilla para probar WhatsApp.
Haz lo mismo con «Cotejos».

## Qué pasa si algo falla
* Si un reporte no se puede generar, los demás se envían y el correo trae un aviso en rojo.
* Si falla WhatsApp, llega un segundo correo «⚠ falló el envío por WhatsApp» con el código de Meta.
* Si falla el correo mismo, la ejecución queda en rojo en la pestaña Actions.

## Ajustes
* **Horas:** `cron` en `.github/workflows/*.yml` (en UTC; Lima = UTC−5). GitHub puede retrasar
  los flujos programados unos minutos u horas en momentos de mucha carga. Si necesitas puntualidad
  exacta, se puede disparar desde Supabase (pg_cron) con `workflow_dispatch`.
* **Rangos y filtros:** funciones de `capturar.py` (`cuadre_de_alas`, `cotejos_anteayer_y_ayer`, …).
* **Si cambias una pantalla de la app** y un reporte deja de salir, el correo avisa; normalmente
  basta ajustar el selector en `capturar.py`.
* **Versión de la API de Meta:** variable `WA_API_VERSION` (por defecto `v23.0`).

## Prueba local
`SOLO_CAPTURAR=./salida python ejecutar.py manana` (con `REPORT_EMAIL`, `REPORT_PASSWORD` y, si
no tienes Chrome de Playwright, `CHROME_PATH`) guarda las imágenes en disco sin enviar nada.

## Horario exacto con Supabase (pg_cron)

El `schedule` de GitHub Actions no es puntual: puede retrasarse horas o saltarse una corrida.
Para que salga a la hora, Supabase llama a GitHub (`workflow_dispatch`) con `pg_cron`.

1. En GitHub: Settings → Developer settings → Personal access tokens → **Fine-grained tokens** →
   *Generate new token*. Solo este repositorio, permiso **Actions: Read and write**, vencimiento a elección.
2. En Supabase → SQL Editor (pega tu token donde dice `PEGA_AQUI_EL_TOKEN`):

```sql
create extension if not exists pg_net;
create extension if not exists pg_cron;

-- Esquema privado (core está expuesto por la API; este no).
create schema if not exists automatizacion;
revoke all on schema automatizacion from public, anon, authenticated;

select vault.create_secret('PEGA_AQUI_EL_TOKEN', 'github_dispatch_token');

create or replace function automatizacion.disparar_reporte(p_flujo text)
returns void language plpgsql security definer set search_path = '' as $$
declare v_token text;
begin
  select decrypted_secret into v_token from vault.decrypted_secrets
   where name = 'github_dispatch_token';
  perform net.http_post(
    url := 'https://api.github.com/repos/rgsolorzano/planilla-wingsbox/actions/workflows/'
           || p_flujo || '/dispatches',
    headers := jsonb_build_object(
      'Authorization', 'Bearer ' || v_token,
      'Accept', 'application/vnd.github+json',
      'X-GitHub-Api-Version', '2022-11-28',
      'User-Agent', 'wingsbox-pg-cron'),
    body := jsonb_build_object('ref', 'main'));
end $$;
revoke all on function automatizacion.disparar_reporte(text) from public, anon, authenticated;

-- Horas en UTC (Lima = UTC-5): 7:07 → 12:07, 14:07 → 19:07.
select cron.schedule('reportes-manana', '7 12 * * *',
  $$select automatizacion.disparar_reporte('reportes-manana.yml')$$);
select cron.schedule('reportes-cotejos', '7 19 * * *',
  $$select automatizacion.disparar_reporte('reportes-cotejos.yml')$$);
```

3. Prueba: `select automatizacion.disparar_reporte('reportes-manana.yml');` → en la pestaña
   Actions debe aparecer una corrida nueva (evento *workflow_dispatch*).
4. Las líneas `schedule:` de los dos flujos ya se quitaron: el único disparador es Supabase.
