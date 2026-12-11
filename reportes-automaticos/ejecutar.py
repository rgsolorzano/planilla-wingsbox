"""
Reportes automáticos de Wingsbox.

  python reportes-automaticos/ejecutar.py manana    # 7:00 a.m. (Lima)
  python reportes-automaticos/ejecutar.py cotejos   # 2:00 p.m. (Lima)

Variables de entorno (en GitHub: Settings → Secrets and variables → Actions):
  REPORT_EMAIL, REPORT_PASSWORD   cuenta técnica de solo lectura (Supabase)
  SMTP_USER, SMTP_APP_PASSWORD    cuenta de Gmail que envía (contraseña de aplicación)
  MAIL_TO                         destino del correo (por defecto, SMTP_USER)
  WA_TOKEN, WA_PHONE_ID           API de WhatsApp (token permanente e id del número)
  WA_TO                           los números de destino, separados por coma
  WA_TEMPLATE, WA_LANG            nombre e idioma de la plantilla (por defecto reporte_wingsbox / es)
  SOLO_CORREO=true                no envía WhatsApp (para pruebas)
  SOLO_CAPTURAR=<carpeta>         guarda las imágenes en disco y no envía nada (prueba local)
"""
import os
import sys
from datetime import datetime
from zoneinfo import ZoneInfo

import capturar
import enviar

# (título, función de captura, ¿también por WhatsApp?)
PLANES = {
    "manana": {
        "asunto": "Wingsbox · Reportes de la mañana",
        "reportes": [
            ("Insumos en alerta · Stock mínimo", capturar.insumos_en_alerta, True),
            ("Cuadre de Alas · hasta ayer", capturar.cuadre_de_alas, True),
            ("Consumo y rendimiento · anteayer y ayer (solo alertas)", capturar.consumo_y_rendimiento, False),
        ],
    },
    "cotejos": {
        "asunto": "Wingsbox · Cotejos de las 2 p. m.",
        "reportes": [
            ("Cotejos de bebidas · anteayer y ayer", capturar.cotejos_anteayer_y_ayer, False),
        ],
    },
}


def _env(nombre, defecto=None, obligatorio=True):
    v = os.environ.get(nombre) or defecto   # una variable vacía cuenta como ausente
    if obligatorio and not v:
        print(f"Falta la variable {nombre}.")
        sys.exit(2)
    return v


def _nombre_archivo(titulo):
    return "".join(c if c.isalnum() else "_" for c in titulo).strip("_")[:60] + ".png"


def main(plan_nombre):
    plan = PLANES[plan_nombre]
    fecha = datetime.now(ZoneInfo("America/Lima")).strftime("%d/%m/%Y")
    solo_capturar = os.environ.get("SOLO_CAPTURAR")
    solo_correo = os.environ.get("SOLO_CORREO", "").lower() in ("1", "true", "si", "sí")

    imagenes, para_wa, errores = [], [], []

    try:
        with capturar.sesion_app(_env("REPORT_EMAIL"), _env("REPORT_PASSWORD")) as page:
            for titulo, funcion, va_a_wa in plan["reportes"]:
                try:
                    png = funcion(page)
                    imagenes.append((titulo, png))
                    if va_a_wa:
                        para_wa.append((titulo, png))
                    print("OK    ", titulo)
                except Exception as e:  # un reporte que falla no tumba a los demás
                    errores.append(f"{titulo}: {type(e).__name__}: {str(e)[:200]}")
                    print("ERROR ", titulo)
    except Exception as e:
        errores.append(f"No se pudo abrir la app: {type(e).__name__}: {str(e)[:200]}")
        print("ERROR  sesión en la app")

    if solo_capturar:
        os.makedirs(solo_capturar, exist_ok=True)
        for titulo, png in imagenes:
            with open(os.path.join(solo_capturar, _nombre_archivo(titulo)), "wb") as f:
                f.write(png)
        print(f"Imágenes guardadas en {solo_capturar}: {len(imagenes)}")
        return 1 if errores else 0

    usuario = _env("SMTP_USER")
    avisos = [f"⚠ No se pudo generar: {e}" for e in errores]
    asunto = f"{plan['asunto']} · {fecha}"
    if errores:
        asunto = "⚠ " + asunto
    try:
        enviar.enviar_correo(
            asunto, imagenes, usuario=usuario, clave_app=_env("SMTP_APP_PASSWORD"),
            para=os.environ.get("MAIL_TO") or usuario, avisos=avisos)
        print("OK     correo enviado")
    except Exception as e:
        errores.append("correo")
        print("ERROR  correo:", type(e).__name__)

    errores_wa = []
    wa_configurado = any(os.environ.get(v) for v in ("WA_TOKEN", "WA_PHONE_ID", "WA_TO"))
    if para_wa and not solo_correo and not wa_configurado:
        print("AVISO  WhatsApp sin configurar: se omite (solo correo)")
    elif para_wa and not solo_correo:
        try:
            token, phone_id = _env("WA_TOKEN"), _env("WA_PHONE_ID")
            destinos = [n.strip() for n in _env("WA_TO").split(",") if n.strip()]
            plantilla = _env("WA_TEMPLATE", "reporte_wingsbox", obligatorio=False)
            idioma = _env("WA_LANG", "es", obligatorio=False)
            for titulo, png in para_wa:
                media = enviar.subir_imagen(png, _nombre_archivo(titulo),
                                            token=token, phone_id=phone_id)
                fallos = enviar.enviar_plantilla_imagen(
                    media, f"{titulo} · {fecha}", destinos, token=token,
                    phone_id=phone_id, plantilla=plantilla, idioma=idioma)
                for f in fallos:
                    errores_wa.append(f"WhatsApp {titulo}: {f}")
                    print("ERROR  WhatsApp", titulo, f)
                if not fallos:
                    print("OK     WhatsApp", titulo)
        except Exception as e:
            errores_wa.append(f"WhatsApp: {type(e).__name__}: {str(e)[:200]}")
            print("ERROR  WhatsApp:", type(e).__name__)

    if errores_wa:
        # El correo ya salió; este segundo aviso evita que el fallo pase en silencio.
        try:
            enviar.enviar_correo(
                f"⚠ Wingsbox · falló el envío por WhatsApp · {fecha}", [],
                usuario=usuario, clave_app=_env("SMTP_APP_PASSWORD"),
                para=os.environ.get("MAIL_TO") or usuario,
                avisos=["⚠ " + e for e in errores_wa])
        except Exception:
            print("ERROR  aviso de fallo de WhatsApp por correo")
        errores += errores_wa

    return 1 if errores else 0


if __name__ == "__main__":
    if len(sys.argv) != 2 or sys.argv[1] not in PLANES:
        print("Uso: ejecutar.py manana|cotejos")
        sys.exit(2)
    sys.exit(main(sys.argv[1]))
