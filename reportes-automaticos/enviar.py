"""
Envío de los reportes: correo (SMTP de Gmail) y WhatsApp (API oficial de Meta).

Repositorio público: aquí tampoco se imprimen datos. Los secretos viven en
GitHub Secrets y GitHub los enmascara si llegaran a aparecer en un registro.
"""
import os
import re
import smtplib
import ssl
from email.message import EmailMessage
from email.utils import make_msgid

import requests

WA_VERSION = os.environ.get("WA_API_VERSION", "v23.0")
WA_BASE = os.environ.get("WA_API_BASE", "https://graph.facebook.com")


# ── Correo ──────────────────────────────────────────────────────────────────

def enviar_correo(asunto, imagenes, *, usuario, clave_app, para, avisos=None):
    """Envía un correo con las imágenes incrustadas.

    imagenes: lista de (titulo, bytes PNG). avisos: líneas de texto opcionales
    (por ejemplo, reportes que fallaron).
    """
    msg = EmailMessage()
    msg["Subject"] = asunto
    msg["From"] = usuario
    msg["To"] = para

    texto = [asunto, ""] + [f"- {t}" for t, _ in imagenes] + [""] + (avisos or [])
    msg.set_content("\n".join(texto))

    bloques, cids = [], []
    for titulo, _ in imagenes:
        cid = make_msgid(domain="wingsbox.local")
        cids.append(cid)
        bloques.append(
            f'<h3 style="font-family:Arial,sans-serif;color:#1f1638">{_esc(titulo)}</h3>'
            f'<p><img src="cid:{cid[1:-1]}" style="max-width:100%;height:auto;border:1px solid #e6e1f1"></p>')
    html_avisos = "".join(
        f'<p style="font-family:Arial,sans-serif;color:#b91c1c"><b>{_esc(a)}</b></p>'
        for a in (avisos or []))
    msg.add_alternative(
        f'<html><body>{html_avisos}{"".join(bloques)}</body></html>', subtype="html")
    parte_html = msg.get_payload()[1]
    for cid, (titulo, png) in zip(cids, imagenes):
        parte_html.add_related(png, maintype="image", subtype="png", cid=cid)

    host = os.environ.get("SMTP_HOST", "smtp.gmail.com")
    puerto = int(os.environ.get("SMTP_PORT", "465"))
    with smtplib.SMTP_SSL(host, puerto, context=ssl.create_default_context(), timeout=60) as s:
        s.login(usuario, clave_app)
        s.send_message(msg)


def _esc(s):
    return (str(s).replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;"))


# ── WhatsApp (Cloud API de Meta) ────────────────────────────────────────────

class ErrorWhatsApp(Exception):
    pass


def _solo_digitos(numero):
    return re.sub(r"\D", "", numero or "")


def _error_de(resp):
    """Resumen seguro de un error de la API (sin cabeceras ni token)."""
    try:
        e = resp.json().get("error", {})
        return f"HTTP {resp.status_code} · código {e.get('code')} · {str(e.get('message'))[:160]}"
    except Exception:
        return f"HTTP {resp.status_code}"


def subir_imagen(png, nombre, *, token, phone_id):
    """Sube la imagen a Meta y devuelve su media id (vale 30 días)."""
    r = requests.post(
        f"{WA_BASE}/{WA_VERSION}/{phone_id}/media",
        headers={"Authorization": f"Bearer {token}"},
        data={"messaging_product": "whatsapp", "type": "image/png"},
        files={"file": (nombre, png, "image/png")},
        timeout=60,
    )
    if not r.ok:
        raise ErrorWhatsApp("No se pudo subir la imagen: " + _error_de(r))
    return r.json()["id"]


def enviar_plantilla_imagen(media_id, titulo, destinos, *, token, phone_id,
                            plantilla, idioma="es"):
    """Envía la plantilla (encabezado = imagen, cuerpo = un texto) a cada número.

    Devuelve la lista de errores (vacía si todo salió bien); un número que
    falla no impide que se intente con los demás.
    """
    errores = []
    for i, numero in enumerate(destinos, start=1):
        cuerpo = {
            "messaging_product": "whatsapp",
            "to": _solo_digitos(numero),
            "type": "template",
            "template": {
                "name": plantilla,
                "language": {"code": idioma},
                "components": [
                    {"type": "header",
                     "parameters": [{"type": "image", "image": {"id": media_id}}]},
                    {"type": "body",
                     "parameters": [{"type": "text", "text": titulo}]},
                ],
            },
        }
        r = requests.post(
            f"{WA_BASE}/{WA_VERSION}/{phone_id}/messages",
            headers={"Authorization": f"Bearer {token}"},
            json=cuerpo, timeout=60)
        if not r.ok:
            errores.append(f"destino {i}: " + _error_de(r))
    return errores
