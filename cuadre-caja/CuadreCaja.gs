/**
 * CuadreCaja.gs — llena la hoja CAJA con el cuadre de dinero de IDPOS.
 *
 * Cada día (disparador 7 am) escribe, en la fila de AYER de la pestaña CAJA:
 *   D = número de órdenes cerradas del día
 *   F = EFECTIVO · G = Yape · I = Plin + Izipay · J = Rappi · K = Pedidos Ya
 *   L = Justo · O = Tarjeta (Niubiz) · P = Mercado Pago
 *   R = «Monto total» del Reporte de Ventas (suma de los totales de las órdenes cerradas
 *       del día, sin propina; no depende del método de pago, así que se llena siempre completo)
 * Los montos son lo COBRADO (sin propina). Los datos salen de la base
 * (core.cuadre_dinero_dia), que ya recibe las ventas de IDPOS.
 *
 * Reglas:
 *  - Día operativo: lo cobrado antes de las 05:00 cuenta para el día anterior.
 *  - Si el día todavía tiene órdenes abiertas, no escribe nada y avisa.
 *  - No sobrescribe: si D o cualquiera de esas columnas ya tiene un valor distinto
 *    de 0, no toca la fila (tus correcciones a mano quedan intactas) y avisa.
 *    La columna R se trata aparte: se llena solo si está vacía o en 0.
 *  - Si no existe la fila de la fecha en la columna A, no la crea: avisa
 *    (si el día no tuvo ventas, no avisa).
 *  - Una orden pagada con DOS medios que caen en columnas distintas no se puede
 *    repartir (la base no guarda el monto de cada pago): ese monto NO se escribe
 *    y se avisa por correo con la orden y el monto pendiente. Plin + Izipay, o dos
 *    veces el mismo medio, sí se asignan completos.
 *
 * Funciones para usar a mano:  probarCuadre()  (no escribe)  ·  compararCuadre()
 * (no escribe)  ·  cuadreCajaAyer()  ·  instalarDisparadorCuadre()
 *
 * Propiedades del script (las mismas de Base.gs): SUPABASE_EMAIL y SUPABASE_PASSWORD.
 */
var CUADRE_SHEET_ID  = '1xaXmIizPSPPu9UCewuVBe0avJNaqyrSijoYzogFteJ0';
var CUADRE_PESTANA   = 'CAJA';
var CUADRE_CORREO    = 'multiboxes.peru@gmail.com';
var CUADRE_ZONA      = 'America/Lima';
var CUADRE_SB_URL    = 'https://ylarfmswevnkzpqqkklg.supabase.co';
var CUADRE_SB_KEY    = 'sb_publishable_tO34kGlfOe9z2WE1t_bgYw_iKWmOGBq';   // clave pública (la misma de la app)
var CUADRE_COL_VENTAS = 'D';
var CUADRE_COL_TOTAL  = 'R';   // Monto total del Reporte de Ventas
// Nombre del medio en IDPOS (sin tildes ni mayúsculas) → columna de CAJA.
var CUADRE_MEDIOS = {
  'EFECTIVO': 'F', 'YAPE': 'G', 'PLIN': 'I', 'IZIPAY': 'I', 'RAPPI': 'J',
  'PEDIDOS YA': 'K', 'JUSTO': 'L', 'TARJETA (NIUBIZ)': 'O', 'MERCADO PAGO': 'P'
};
var CUADRE_COLUMNAS_MONTO = ['F', 'G', 'I', 'J', 'K', 'L', 'O', 'P'];

/* ───────── Lógica pura (se prueba sin Google) ───────── */
function cuadreNorm_(t) {
  return String(t == null ? '' : t).normalize('NFD').replace(/[̀-ͯ]/g, '')
    .replace(/\s+/g, ' ').trim().toUpperCase();
}
function cuadreFechaMasDias_(f, n) {
  var d = new Date(Date.UTC(+f.slice(0, 4), +f.slice(5, 7) - 1, +f.slice(8, 10) + n));
  return d.toISOString().slice(0, 10);
}
/** ordenes = [{ov, total, medios:[...]}]  →  { ordenes, montos:{col:centimos}, pendientes:[{ov,total,motivo}] } */
function cuadreCalcular_(ordenes) {
  var montos = {}, pendientes = [], totalCents = 0;
  CUADRE_COLUMNAS_MONTO.forEach(function (c) { montos[c] = 0; });
  (ordenes || []).forEach(function (o) {
    var cents = Math.round(Number(o.total) * 100), cols = {}, desconocidos = [];
    totalCents += cents;
    (o.medios || []).forEach(function (m) {
      var col = CUADRE_MEDIOS[cuadreNorm_(m)];
      if (col) cols[col] = true; else desconocidos.push(m);
    });
    var lista = Object.keys(cols);
    if (desconocidos.length) pendientes.push({ ov: o.ov, total: cents / 100, motivo: 'medio no reconocido: ' + desconocidos.join(', ') });
    else if (!lista.length) pendientes.push({ ov: o.ov, total: cents / 100, motivo: 'sin medio de pago' });
    else if (lista.length > 1) pendientes.push({ ov: o.ov, total: cents / 100, motivo: 'pagada con ' + (o.medios || []).join(' + ') + ' (no se puede repartir el monto)' });
    else montos[lista[0]] += cents;
  });
  return { ordenes: (ordenes || []).length, montos: montos, total: totalCents, pendientes: pendientes };
}

/* ───────── Base de datos ───────── */
var cuadreToken_ = null;
function cuadreLogin_() {
  if (cuadreToken_) return cuadreToken_;
  var p = PropertiesService.getScriptProperties();
  var email = p.getProperty('SUPABASE_EMAIL'), pass = p.getProperty('SUPABASE_PASSWORD');
  if (!email || !pass) throw new Error('Faltan las propiedades SUPABASE_EMAIL y SUPABASE_PASSWORD del script.');
  var r = UrlFetchApp.fetch(CUADRE_SB_URL + '/auth/v1/token?grant_type=password', {
    method: 'post', contentType: 'application/json', muteHttpExceptions: true,
    headers: { apikey: CUADRE_SB_KEY }, payload: JSON.stringify({ email: email, password: pass })
  });
  if (r.getResponseCode() !== 200) throw new Error('No se pudo iniciar sesión en la base (HTTP ' + r.getResponseCode() + ').');
  cuadreToken_ = JSON.parse(r.getContentText()).access_token;
  return cuadreToken_;
}
function cuadreLeerDia_(fecha) {
  var r = UrlFetchApp.fetch(CUADRE_SB_URL + '/rest/v1/rpc/cuadre_dinero_dia', {
    method: 'post', contentType: 'application/json', muteHttpExceptions: true,
    headers: { apikey: CUADRE_SB_KEY, Authorization: 'Bearer ' + cuadreLogin_(), 'Content-Profile': 'core' },
    payload: JSON.stringify({ p_fecha: fecha })
  });
  if (r.getResponseCode() !== 200) throw new Error('La base respondió HTTP ' + r.getResponseCode() + ' al leer ' + fecha + ': ' + r.getContentText().slice(0, 200));
  return JSON.parse(r.getContentText());
}

/* ───────── Hoja ───────── */
function cuadreHoja_() {
  var ss = SpreadsheetApp.openById(CUADRE_SHEET_ID), sh = ss.getSheetByName(CUADRE_PESTANA);
  if (!sh) throw new Error('No existe la pestaña «' + CUADRE_PESTANA + '» en el spreadsheet. Pestañas: ' +
    ss.getSheets().map(function (s) { return s.getName(); }).join(', '));
  return { ss: ss, sh: sh, tz: ss.getSpreadsheetTimeZone() };
}
// Número de fila (1-based) de la fecha 'YYYY-MM-DD' en la columna A, o 0.
function cuadreFila_(h, fecha) {
  var vals = h.sh.getRange(1, 1, Math.max(h.sh.getLastRow(), 1), 1).getValues();
  for (var i = vals.length - 1; i >= 0; i--) {
    var v = vals[i][0], f = '';
    if (Object.prototype.toString.call(v) === '[object Date]') f = Utilities.formatDate(v, h.tz, 'yyyy-MM-dd');
    else {
      var m = String(v).trim().match(/^(\d{1,2})\/(\d{1,2})\/(\d{4})$/);
      if (m) f = m[3] + '-' + ('0' + m[2]).slice(-2) + '-' + ('0' + m[1]).slice(-2);
    }
    if (f === fecha) return i + 1;
  }
  return 0;
}
function cuadreCeldaVacia_(v) { return v === '' || v === null || v === 0 || v === '0'; }
function cuadreYaTieneValores_(h, fila) {
  return [CUADRE_COL_VENTAS].concat(CUADRE_COLUMNAS_MONTO).filter(function (c) {
    return !cuadreCeldaVacia_(h.sh.getRange(c + fila).getValue());
  });
}

/**
 * Procesa un día. escribir=false → solo calcula (prueba).
 * Devuelve { fecha, estado, avisos:[...], calc }.  estado: ok | sin-ventas | abierto | sin-fila | ya-lleno
 */
function cuadreProcesarDia_(fecha, escribir) {
  var dia = cuadreLeerDia_(fecha), calc = cuadreCalcular_(dia.ordenes), avisos = [];
  var res = { fecha: fecha, estado: 'ok', avisos: avisos, calc: calc, abiertas: dia.abiertas };
  if (dia.abiertas > 0) { res.estado = 'abierto'; avisos.push(fecha + ': hay ' + dia.abiertas + ' orden(es) abiertas; no se escribió nada.'); return res; }
  if (calc.ordenes === 0) { res.estado = 'sin-ventas'; return res; }
  var h = cuadreHoja_(), fila = cuadreFila_(h, fecha);
  if (!fila) { res.estado = 'sin-fila'; avisos.push(fecha + ': no existe la fila de esa fecha en ' + CUADRE_PESTANA + ' (columna A); no se escribió nada. Hubo ' + calc.ordenes + ' órdenes.'); return res; }
  res.fila = fila;
  var ocupadas = cuadreYaTieneValores_(h, fila);
  var rVacia = cuadreCeldaVacia_(h.sh.getRange(CUADRE_COL_TOTAL + fila).getValue());
  // R (Monto total) va aparte: se llena si está vacía, aunque el resto de la fila ya tenga valores.
  if (escribir && rVacia && calc.total > 0) { h.sh.getRange(CUADRE_COL_TOTAL + fila).setValue(calc.total / 100); res.escritoR = true; }
  if (ocupadas.length) { res.estado = 'ya-lleno'; avisos.push(fecha + ': la fila ' + fila + ' ya tiene valores en ' + ocupadas.join(', ') + '; no se tocó' + (res.escritoR ? ' (salvo la columna R, que estaba vacía y se llenó)' : '') + '.'); return res; }
  if (escribir) {
    h.sh.getRange(CUADRE_COL_VENTAS + fila).setValue(calc.ordenes);
    CUADRE_COLUMNAS_MONTO.forEach(function (c) { if (calc.montos[c] > 0) h.sh.getRange(c + fila).setValue(calc.montos[c] / 100); });
    SpreadsheetApp.flush();
  }
  if (calc.pendientes.length) {
    var suma = calc.pendientes.reduce(function (a, p) { return a + p.total; }, 0);
    avisos.push(fecha + ': ' + calc.pendientes.length + ' orden(es) sin asignar a una columna (S/ ' + suma.toFixed(2) + ' en total), complétalas a mano:\n' +
      calc.pendientes.map(function (p) { return '   · ' + p.ov + ' · S/ ' + p.total.toFixed(2) + ' · ' + p.motivo; }).join('\n'));
  }
  return res;
}

/* ───────── Puntos de entrada ───────── */
function cuadreAyer_() { return cuadreFechaMasDias_(Utilities.formatDate(new Date(), CUADRE_ZONA, 'yyyy-MM-dd'), -1); }
function cuadreAvisar_(asunto, cuerpo) { MailApp.sendEmail(CUADRE_CORREO, '[Wingsbox] ' + asunto, cuerpo); }

/** Lo que corre a diario. */
function cuadreCajaAyer() {
  var lock = LockService.getScriptLock();
  if (!lock.tryLock(30000)) return;
  var fecha = cuadreAyer_();
  try {
    var r = cuadreProcesarDia_(fecha, true);
    Logger.log(fecha + ' → ' + r.estado + (r.fila ? ' (fila ' + r.fila + ')' : '') + ' · órdenes ' + r.calc.ordenes);
    if (r.avisos.length) cuadreAvisar_('CAJA ' + fecha + ': revisar', r.avisos.join('\n\n'));
  } catch (e) {
    Logger.log('ERROR ' + e);
    cuadreAvisar_('CAJA ' + fecha + ': error al llenar', 'No se pudo llenar la hoja CAJA de ' + fecha + ':\n' + e);
  } finally { lock.releaseLock(); }
}
/** Prueba: calcula ayer (o la fecha que pongas aquí) y muestra qué escribiría. NO escribe. */
function probarCuadre() {
  var fecha = cuadreAyer_();          // ← para otro día: var fecha = '2026-12-10';
  var r = cuadreProcesarDia_(fecha, false);
  Logger.log(JSON.stringify(r, null, 1));
}
/** Compara los últimos 14 días con lo que ya hay en la hoja. NO escribe. Las diferencias son
 *  esperadas donde corregiste un método a mano en el Excel. */
function compararCuadre() {
  var h = cuadreHoja_(), hoy = cuadreAyer_(), out = [];
  for (var i = 13; i >= 0; i--) {
    var f = cuadreFechaMasDias_(hoy, -i), fila = cuadreFila_(h, f), dia = cuadreLeerDia_(f), c = cuadreCalcular_(dia.ordenes);
    if (!fila) { out.push(f + ': sin fila en la hoja (órdenes en la base: ' + c.ordenes + ')'); continue; }
    var difs = [];
    var d = Number(h.sh.getRange(CUADRE_COL_VENTAS + fila).getValue()) || 0;
    if (d !== c.ordenes) difs.push('D hoja ' + d + ' / base ' + c.ordenes);
    CUADRE_COLUMNAS_MONTO.forEach(function (col) {
      var hoja = Math.round((Number(h.sh.getRange(col + fila).getValue()) || 0) * 100);
      var base = c.montos[col];
      if (hoja !== base) difs.push(col + ' hoja ' + (hoja / 100).toFixed(2) + ' / base ' + (base / 100).toFixed(2));
    });
    var hojaR = Math.round((Number(h.sh.getRange(CUADRE_COL_TOTAL + fila).getValue()) || 0) * 100);
    if (hojaR !== c.total) difs.push('R hoja ' + (hojaR / 100).toFixed(2) + ' / base ' + (c.total / 100).toFixed(2));
    out.push(f + ': ' + (difs.length ? difs.join(' · ') : 'igual') + (c.pendientes.length ? '  [' + c.pendientes.length + ' orden(es) con 2 medios]' : '') + (dia.abiertas ? '  [abiertas: ' + dia.abiertas + ']' : ''));
  }
  Logger.log(out.join('\n'));
}
/** Se ejecuta UNA vez: crea el disparador diario (entre 7:00 y 8:00, hora de Lima). */
function instalarDisparadorCuadre() {
  ScriptApp.getProjectTriggers().forEach(function (t) { if (t.getHandlerFunction() === 'cuadreCajaAyer') ScriptApp.deleteTrigger(t); });
  ScriptApp.newTrigger('cuadreCajaAyer').timeBased().atHour(7).everyDays(1).inTimezone(CUADRE_ZONA).create();
  Logger.log('Disparador instalado: cuadreCajaAyer, todos los días entre las 7:00 y las 8:00 (hora de Lima).');
}
