// Prueba de la lógica pura con las cifras reales del 9 al 12/12/2026 (agrupadas).
const fs = require('fs'), vm = require('vm');
const ctx = { Math, Object, String, Number, Date, JSON, Array, console };
vm.createContext(ctx); vm.runInContext(fs.readFileSync(__dirname + '/CuadreCaja.gs', 'utf8'), ctx);
let fallos = 0;
const eq = (n, a, b) => { const ok = JSON.stringify(a) === JSON.stringify(b); if (!ok) fallos++; console.log((ok ? 'OK   ' : 'FALLA') + ' ' + n + (ok ? '' : '  → ' + JSON.stringify(a) + ' ≠ ' + JSON.stringify(b))); };
// genera n órdenes de un medio que suman 'monto'
const gen = (medio, n, monto, pre) => Array.from({ length: n }, (_, i) => ({ ov: pre + medio + i, total: i === 0 ? +(monto - (n - 1) * 10).toFixed(2) : 10, medios: [medio] }));
const dia10 = [].concat(gen('EFECTIVO',2,116.9,'a'), gen('Izipay',7,494,'b'), gen('Justo',1,28.9,'c'), gen('Pedidos Ya',2,90.9,'d'), gen('Plin',1,54.9,'e'), gen('Tarjeta (Niubiz)',11,841.5,'f'), gen('Yape',1,26.9,'g'));
let r = ctx.cuadreCalcular_(dia10);
eq('10/12 órdenes (D=25)', r.ordenes, 25);
eq('10/12 montos F,G,I,J,K,L,O,P', ['F','G','I','J','K','L','O','P'].map(c => r.montos[c] / 100), [116.9, 26.9, 548.9, 0, 90.9, 28.9, 841.5, 0]);
eq('10/12 sin pendientes', r.pendientes.length, 0);
eq('10/12 total R = 1654.00', r.total / 100, 1654);
const dia9 = [].concat(gen('EFECTIVO',2,70.7,'a'), gen('Izipay',4,194.4,'b'), gen('Pedidos Ya',4,174.1,'c'), gen('Tarjeta (Niubiz)',6,949,'d'), gen('Yape',1,68.9,'e'),
  [{ ov:'OV-5970', total:114.7, medios:['Tarjeta (Niubiz)','EFECTIVO'] }, { ov:'OV-5974', total:59.8, medios:['EFECTIVO','Tarjeta (Niubiz)'] }, { ov:'OV-5983', total:50.9, medios:['Plin','Plin'] }]);
r = ctx.cuadreCalcular_(dia9);
eq('9/12 órdenes (D=20)', r.ordenes, 20);
eq('9/12 total R = 1682.50 (incluye las órdenes con 2 medios)', r.total / 100, 1682.5);
eq('9/12 Plin+Plin se asigna a I completo (194.4+50.9)', r.montos.I / 100, 245.3);
eq('9/12 dos pendientes (efectivo+tarjeta)', r.pendientes.map(p => p.ov), ['OV-5970', 'OV-5974']);
eq('9/12 pendiente suma 174.50', r.pendientes.reduce((a, p) => a + p.total, 0).toFixed(2), '174.50');
r = ctx.cuadreCalcular_([{ ov:'x', total:10, medios:['Plin','Izipay'] }, { ov:'y', total:5, medios:['Bitcoin'] }, { ov:'z', total:7, medios:[] }, { ov:'w', total:8, medios:['  tarjeta  (niubiz) '] }]);
eq('Plin+Izipay → I', r.montos.I, 1000);
eq('nombre con espacios/mayúsculas → O', r.montos.O, 800);
eq('medio desconocido y vacío quedan pendientes', r.pendientes.map(p => p.motivo.split(':')[0]), ['medio no reconocido', 'sin medio de pago']);
eq('fecha - 1 día (cruce de mes)', ctx.cuadreFechaMasDias_('2027-01-01', -1), '2026-12-31');
process.exit(fallos ? 1 : 0);
