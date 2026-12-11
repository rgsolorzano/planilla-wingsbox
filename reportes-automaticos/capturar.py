"""
Captura de reportes de la app Wingsbox con un navegador automático.

La app calcula sus alertas en el navegador, así que en vez de reescribir esas
reglas, aquí se abre la app publicada, se entra con una cuenta técnica de solo
lectura y se fotografía cada reporte tal como se ve en pantalla. Así lo que
llega por correo y WhatsApp coincide siempre con la app.

IMPORTANTE (repositorio público): los registros de GitHub Actions son
visibles para cualquiera. Este módulo no imprime datos del negocio ni sube
las imágenes como "artifacts": solo mensajes genéricos.
"""
import os
import time
from contextlib import contextmanager

from playwright.sync_api import sync_playwright, TimeoutError as PWTimeout

APP_URL = os.environ.get(
    "APP_URL", "https://rgsolorzano.github.io/planilla-wingsbox/index.html")

# Spreadsheet de inventario de la cuenta del local. En modo base no se usa
# para leer datos, pero con un ID fijo la app no intenta buscarlo en Google
# (y no muestra el aviso «Conectar con Google»).
INVENTARIO_GSHEET_ID = "1MksESd_BTXZpccGCH3X1lvgq08IGEqBSBcmRnZXrAzU"

# Módulos que necesita la cuenta técnica. La app decide qué menús mostrar por
# correo (ACCOUNT_ROLES, en el navegador); la seguridad REAL de los datos la
# imponen las políticas de la base (RLS) según el rol asignado en Supabase.
MODULOS = ['alertaInsumos', 'inventarioConsolidado', 'cotejos', 'consolidadoStockBebidas']

# Se aplica solo en la captura: oculta textos de ayuda y deja que las tablas
# anchas se vean completas en la imagen.
CSS_CAPTURA = """
.hint{display:none !important}
.table-wrap,.mx-outer{overflow:visible !important;max-width:none !important}
.card{width:max-content !important;max-width:none !important;min-width:900px}
"""

ESPERA_CARGA_MS = 120_000   # carga inicial de datos desde la base
ESPERA_PANTALLA_MS = 90_000  # porciones / ventas de cada pantalla


class ErrorCaptura(Exception):
    pass


def _esperar(page, expr, ms, que):
    try:
        page.wait_for_function(expr, timeout=ms)
    except PWTimeout:
        raise ErrorCaptura(f"Tiempo agotado: {que}") from None


@contextmanager
def sesion_app(correo, clave):
    """Abre el navegador, entra a la app y entrega la página lista."""
    with sync_playwright() as p:
        opciones = {"headless": True}
        if os.environ.get("CHROME_PATH"):
            opciones["executable_path"] = os.environ["CHROME_PATH"]
        navegador = p.chromium.launch(**opciones)
        try:
            contexto = navegador.new_context(
                viewport={"width": 1600, "height": 1000},
                device_scale_factor=1.5,
                locale="es-PE",
                timezone_id="America/Lima",
            )
            # La app lee de la base solo si este navegador lo declara.
            contexto.add_init_script(
                "try{localStorage.setItem('wb_fuente','base')}catch(e){}")
            # La base a veces corta la primera lectura grande por tiempo
            # («statement timeout», en frío); el segundo intento ya la
            # encuentra caliente. Se reintenta con una página nueva.
            for intento in range(1, 4):
                page = contexto.new_page()
                # Mensajes de error de la consola: solo para explicar un fallo
                # en el correo (nunca se imprimen en el log, que es público).
                page.__errores_consola = []
                page.on("console", lambda m, p=page: p.__errores_consola.append(m.text[:300])
                        if m.type == "error" else None)
                page.on("pageerror", lambda e, p=page: p.__errores_consola.append(str(e)[:300]))
                try:
                    _entrar(page, correo, clave)
                    break
                except ErrorCaptura as e:
                    if intento == 3 or "timeout" not in str(e).lower():
                        raise
                    print(f"AVISO  intento {intento} falló por tiempo; se reintenta", flush=True)
                    page.close()
                    time.sleep(20)
            yield page
        finally:
            navegador.close()


def _entrar(page, correo, clave):
    page.goto(APP_URL, wait_until="domcontentloaded", timeout=60_000)
    _esperar(page,
             "typeof sbCliente==='function' && typeof authTrySilentBase==='function'"
             " && typeof ACCOUNT_ROLES!=='undefined'",
             60_000, "carga de la app")

    resultado = page.evaluate(
        """async ({correo, clave, rol}) => {
            // Cuenta cuándo termina cada carga de datos (cargaFin la llama).
            window.__cargas = 0; window.__cargaError = null;
            const original = window.cargaFin;
            window.cargaFin = function(dominio, error){
              window.__cargas++; if(error) window.__cargaError = String(error);
              return original.apply(this, arguments);
            };
            const sb = await sbCliente();
            const r = await sb.auth.signInWithPassword({ email: correo, password: clave });
            if (r.error) return 'ERROR: ' + r.error.message;
            ACCOUNT_ROLES[correo.trim().toLowerCase()] = rol;
            localStorage.setItem(AUTH_KEYS.inicio, String(Date.now()));
            await authTrySilentBase();
            return 'ok';
        }""",
        {"correo": correo, "clave": clave, "rol": {
            "domain": "inventario",
            "inventarioGsheetId": INVENTARIO_GSHEET_ID,
            "modules": MODULOS,
        }},
    )
    if resultado != "ok":
        raise ErrorCaptura("No se pudo iniciar sesión en la app (" + resultado + ")")

    _esperar(page, "document.body.classList.contains('authed')", 30_000,
             "acceso a la app (¿falta el rol de la cuenta técnica en la base?)")
    _esperar(page, "window.__cargas >= 1", ESPERA_CARGA_MS,
             "carga de datos desde la base")
    motivo = page.evaluate("window.__cargaError")
    if motivo:
        extra = " | consola: " + " || ".join(page.__errores_consola[-3:]) \
            if getattr(page, "__errores_consola", None) else ""
        raise ErrorCaptura(("La app no pudo cargar los datos de la base: "
                            + str(motivo))[:700] + extra[:500])
    page.add_style_tag(content=CSS_CAPTURA)


def _foto(page, selector):
    cuadro = page.locator(selector).first
    try:
        cuadro.wait_for(state="visible", timeout=30_000)
    except PWTimeout:
        raise ErrorCaptura("No apareció el reporte en pantalla") from None
    # Un contenedor padre con overflow oculto recortaría las tablas anchas:
    # se liberan todos los ascendentes antes de fotografiar.
    cuadro.evaluate("""el => {
        for (let p = el.parentElement; p && p !== document.documentElement; p = p.parentElement) {
            p.style.setProperty('overflow', 'visible', 'important');
            p.style.setProperty('max-width', 'none', 'important');
            p.style.setProperty('width', 'max-content', 'important');
        }
    }""")
    page.wait_for_timeout(600)   # deja asentar el repintado
    return cuadro.screenshot(type="png")


# ── Reportes ────────────────────────────────────────────────────────────────

def _ir_a_alertas(page):
    page.evaluate("goto('alertaInsumos')")
    _esperar(page, "!vpdEstado.cargando && (alertaPorcionesDisponibles() || !!vpdEstado.error)",
             ESPERA_PANTALLA_MS, "porciones de ventas (Alerta de Insumos)")


def insumos_en_alerta(page):
    """Alerta de Insumos, pestaña «Stock mínimo»."""
    _ir_a_alertas(page)
    page.evaluate("alertaSetFilter('minimo')")
    return _foto(page, "#page-alertaInsumos .card:has(h2:has-text('Insumos en alerta')), "
                       "#page-alertaInsumos .card")


def cuadre_de_alas(page):
    """Cuadre de Alas: los últimos 7 días, hasta ayer (hoy no entra)."""
    _ir_a_alertas(page)
    page.evaluate("""() => {
        const hoy = fechaEnLima();
        alasCuadreFilter = { desde: fechaMasDias(hoy, -7), hasta: fechaMasDias(hoy, -1) };
        RENDERERS.alertaInsumos();
    }""")
    return _foto(page, "#page-alertaInsumos .card:has(h2:has-text('Cuadre de Alas'))")


def consumo_y_rendimiento(page):
    """Consumo y rendimiento con «Filtra alertas» activado: anteayer y ayer."""
    page.evaluate("""() => {
        goto('inventarioConsolidado');
        const hoy = fechaEnLima();
        invConsFilter = { desde: fechaMasDias(hoy, -2), hasta: fechaMasDias(hoy, -1) };
        invConsSoloAlertas = true;
        RENDERERS.inventarioConsolidado();
    }""")
    _esperar(page, """(() => {
        const hoy = fechaEnLima();
        const R = invPorcionesRango(fechaMasDias(hoy, -2), fechaMasDias(hoy, -1));
        return !vpdEstado.cargando && (vpdEstado.rango === R.desde + '|' + R.hasta || !!vpdEstado.error);
    })()""", ESPERA_PANTALLA_MS, "porciones de ventas (Consumo y rendimiento)")
    if page.evaluate("!!vpdEstado.error"):
        raise ErrorCaptura("Las porciones de ventas no se pudieron cargar")
    page.evaluate("RENDERERS.inventarioConsolidado()")
    return _foto(page, "#page-inventarioConsolidado .card:has(h2:has-text('Consumo y rendimiento'))")


def cotejos_anteayer_y_ayer(page):
    """Cotejos de bebidas (cuadro de Consolidado Bebidas): anteayer y ayer, por día."""
    page.evaluate("""() => {
        const hoy = fechaEnLima();
        // El rango es el filtro único de Consolidado Bebidas.
        consBebidasFilter = { desde: fechaMasDias(hoy, -2), hasta: fechaMasDias(hoy, -1),
                              categoria: '', busqueda: '' };
        cotFilter = { agrup: 'dia' };
        goto('consolidadoStockBebidas');
    }""")
    _esperar(page, """(() => {
        const hoy = fechaEnLima();
        const clave = fechaMasDias(hoy, -2) + '|' + fechaMasDias(hoy, -1);
        return !cotEstado.cargando && (cotEstado.rango === clave || !!cotEstado.error);
    })()""", ESPERA_PANTALLA_MS, "ventas de IDBI (Cotejos)")
    if page.evaluate("!!cotEstado.error"):
        raise ErrorCaptura("Las ventas no se pudieron cargar")
    page.evaluate("cotejosRepintar()")
    return _foto(page, "#cotejosCuadro #cotejosCard")
