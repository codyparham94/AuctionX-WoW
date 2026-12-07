// AuctionX Desktop. Reads the addon's saved data (via /data.json) and prices it with the
// same rules as the addon's Crafts.lua / Panels.lua. Read-only: nothing here writes to WoW.
'use strict';
const DAY = 86400, FRESH = 2 * 3600, AH_CUT = 0.95, SPIKE = 1.5, DEPOSIT = 0.6, SALE_RATE = 0.5, MIN_SALE_RATE = 0.1, DEAL = 0.8;
const VENDOR_SEED = { 2320: 10, 2321: 100, 4291: 500, 8343: 2000, 14341: 5000, 2678: 10, 159: 25 };
const $ = s => document.querySelector(s);
const ents = o => !o ? [] : Array.isArray(o) ? o.map((v, i) => [String(i + 1), v]) : Object.entries(o);
const vals = o => ents(o).map(e => e[1]);
const esc = s => String(s ?? '').replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
const lmed = l => l[Math.floor((l.length + 1) / 2) - 1]; // Lua's list[floor((#l+1)/2)]
const UI = JSON.parse(localStorage.ax || '{}'); // tab, sorts, toggles (app-only state)
const save = () => { localStorage.ax = JSON.stringify(UI); };
UI.sorts = UI.sorts || { ah: { key: 'name', dir: 1 } };

// ---------------------------------------------------------------------------
// Formatting
// ---------------------------------------------------------------------------
function M(c) {
  if (c == null || !isFinite(c)) return '<span class="faint">-</span>';
  const neg = c < 0; c = Math.round(Math.abs(c));
  const g = Math.floor(c / 10000), s = Math.floor(c / 100) % 100, cc = c % 100;
  let out = g > 0 ? `${g.toLocaleString()}<span class="g">g</span> ${String(s).padStart(2, '0')}<span class="s">s</span> ${String(cc).padStart(2, '0')}<span class="cc">c</span>`
    : s > 0 ? `${s}<span class="s">s</span> ${String(cc).padStart(2, '0')}<span class="cc">c</span>` : `${cc}<span class="cc">c</span>`;
  return (neg ? '-' : '') + out;
}
const N = v => v ? String(Math.round(v)) : '<span class="faint">-</span>';
const Pct = v => v == null || !isFinite(v) ? '<span class="faint">-</span>' : Math.round(v * 100) + '%';
const Col = (v, html) => `<span class="${v >= 0 ? 'good' : 'bad'}">${html}</span>`;
const Signed = c => Col(c, (c < 0 ? '-' : '+') + M(Math.abs(c)));
function Ago(t) {
  if (!t) return '<span class="faint">never</span>';
  const d = now() - t;
  if (d < 90) return 'just now';
  if (d < 5400) return Math.floor(d / 60) + 'm ago';
  if (d < 2 * DAY) return Math.floor(d / 3600) + 'h ago';
  return Math.floor(d / DAY) + 'd ago';
}
const Src = (src, t) => src ? `<span class="src ${src}">${src}</span> <span class="dim">${t ? Ago(t) : ''}</span>` : '';

// ---------------------------------------------------------------------------
// Data
// ---------------------------------------------------------------------------
let D, A, house, scans, latest, me, faction, tsmAt, memo;
const now = () => Math.floor(Date.now() / 1000);
const TS = id => D.tsm && D.tsm.items[id];
function TSM(key, id) { const t = TS(id); const v = t && t[key]; return v > 0 ? v : null; }
const item = id => (A.items || {})[id];
const Name = id => (item(id) && item(id).n) || 'item ' + id;
const Q = id => { const it = item(id); return it && it.q != null ? it.q : 1; };
const NameH = (id, txt) => `<span class="name q${Q(id)}">${esc(txt ?? Name(id))}</span>`;
const SellPrice = id => item(id) && item(id).v;
const VendorPrice = id => (A.vendor && A.vendor[id]) || VENDOR_SEED[id];

function Decode(s) {
  const out = [];
  if (!s || s[0] === 'S') return out;
  for (const t of s.split(',')) { const p = t.split(':'); if (p.length >= 2) out.push([+p[0], +p[1], +(p[2] || 0)]); }
  return out;
}
function Stats(s) {
  if (!s) return null;
  if (s[0] === 'S') { const p = s.slice(1).split(':').map(Number); return p; }
  const tiers = Decode(s);
  if (!tiers.length) return null;
  const total = tiers.reduce((a, t) => a + t[1], 0);
  let run = 0, median = tiers[tiers.length - 1][0];
  for (const t of tiers) { run += t[1]; if (run >= total / 2) { median = t[0]; break; } }
  return [tiers[0][0], total, median, tiers.length];
}
function PostPrice(s) {
  const tiers = Decode(s);
  if (!tiers.length) { const st = Stats(s); return st && Math.max(1, st[0] - 1); }
  let skipped = 0;
  for (let i = 0; i < tiers.length - 1; i++) {
    skipped += tiers[i][1];
    if (skipped > 3) break;
    if (tiers[i + 1][0] > tiers[i][0] * 1.2) return Math.max(1, tiers[i + 1][0] - 1);
  }
  return Math.max(1, tiers[0][0] - 1);
}
function BuyUpTo(s, max) {
  let qty = 0, cost = 0;
  for (const t of Decode(s)) { if (t[0] > max) return [qty, cost, t[0]]; const n = t[1] - (t[2] || 0); qty += n; cost += t[0] * n; } // your own listings can't be bought
  return [qty, cost, null];
}
function tiersOf(l) {
  if (!l.tiers) {
    let t = Decode(l.s);
    if (!t.length) { const st = Stats(l.s); if (st) t = [[st[0], st[1], 0]]; }
    l.tiers = t;
  }
  return l.tiers;
}

function build(data) {
  D = data; A = D.ax; memo = {};
  const houses = A.houses || {};
  house = Object.keys(houses).sort((a, b) => maxT(houses[b]) - maxT(houses[a]))[0];
  scans = vals(houses[house] && houses[house].scans).sort((a, b) => a.t - b.t);
  faction = (house || '').startsWith('Horde') ? 'Horde' : 'Alliance';
  tsmAt = D.tsm && D.tsm.realmAt || 0;
  latest = new Map();
  for (const sc of scans) {
    const src = 'AX';
    for (const [id, s] of ents(sc.items)) latest.set(+id, { t: sc.t, s, src, kind: sc.kind });
  }
  // BootyBay Broker's last full scan wins where it is newer than ours
  if (D.bbb) for (const [id, s] of ents(D.bbb.ladders)) {
    const l = latest.get(+id);
    if (!l || D.bbb.at > l.t) latest.set(+id, { t: D.bbb.at, s, src: 'BBB', kind: 'full' });
  }
  // per-item lowest ask per scan, last 7 days (usual price)
  const mins = new Map();
  for (const sc of scans) if (now() - sc.t <= 7 * DAY) for (const [id, s] of ents(sc.items)) {
    const m = /^S?(\d+)/.exec(s); if (!m) continue;
    let l = mins.get(+id); if (!l) mins.set(+id, l = []);
    l.push([sc.t, +m[1]]);
  }
  memo.mins = mins;
  const chars = HouseChars();
  if (!me || !A.chars[me]) me = UI.char && A.chars[UI.char] ? UI.char : (chars.sort((a, b) => (b.c.t || 0) - (a.c.t || 0))[0] || {}).key;
}
const maxT = h => Math.max(0, ...vals(h && h.scans).map(s => s.t));
const HouseChars = () => ents(A.chars).filter(([, c]) => c.house == null || c.house === house).map(([key, c]) => ({ key, c }));
function ScanUsual(id, days) {
  const l = (memo.mins.get(id) || []).filter(e => now() - e[0] <= days * DAY).map(e => e[1]).sort((a, b) => a - b);
  return lmed(l);
}
const histUsual = id => memo['u' + id] !== undefined ? memo['u' + id] : (memo['u' + id] = ScanUsual(id, 7) ?? null);
const Usual = id => histUsual(id) || TSM('market', id) || TSM('region_market', id); // our data first, as the addon (3.6.0)

function Gone(before, after) {
  const b = Decode(before), a = Decode(after);
  if (!b.length || !a.length) return Math.max(0, ((Stats(before) || [])[1] || 0) - ((Stats(after) || [])[1] || 0));
  const left = {}; for (const t of a) left[t[0]] = t[1];
  return b.reduce((n, t) => n + Math.max(0, t[1] - (left[t[0]] || 0)), 0);
}
function histGone(id) {
  const k = 'g' + id;
  if (memo[k] !== undefined) return memo[k];
  const fulls = scans.filter(s => s.kind === 'full' && now() - s.t <= 7 * DAY);
  let gone = 0, span = 0;
  for (let i = 1; i < fulls.length; i++) {
    const a = fulls[i - 1], b = fulls[i], dt = b.t - a.t;
    if (dt > 0 && dt <= 2 * DAY) {
      const sa = a.items[id], sb = b.items[id];
      if (sa || sb) { gone += sa ? (sb ? Gone(sa, sb) : (Stats(sa) || [])[1] || 0) : 0; span += dt; }
    }
  }
  return (memo[k] = span ? gone / span * DAY : null);
}
const GonePerDay = id => histGone(id) ?? TSM('region_sold_per_day', id);

// Inferred public sales: units gone from tiers at or below the top of the next detailed scan.
function MarketSales(id, n) {
  const k = 'ms' + id + ':' + n;
  if (memo[k] !== undefined) return memo[k];
  let prev = null; const events = [];
  for (const sc of scans) {
    const tiers = Decode(sc.items[id]);
    if (!tiers.length) continue;
    if (prev && sc.t - prev.t <= 2 * DAY) {
      const left = {}; for (const t of tiers) left[t[0]] = t[1];
      const top = tiers[tiers.length - 1][0];
      for (const t of prev.tiers) { const g = t[1] - (left[t[0]] || 0); if (t[0] <= top && g > 0) events.push({ t: sc.t, p: t[0], q: g }); }
    }
    prev = { t: sc.t, tiers };
  }
  const list = events.slice(-n).reverse();
  return (memo[k] = list.length ? { last: list[0].t, list } : null);
}

// Current listings: our ladder (or BootyBay's) unless TSM's realm data is clearly newer.
function Current(id) {
  const l = latest.get(id);
  const tiers = l ? tiersOf(l) : [];
  const mn = TSM('min_buyout', id);
  if (tiers.length && (now() - l.t < FRESH || !mn || l.t >= tsmAt - FRESH)) return { tiers, src: l.src, t: l.t, s: l.s };
  if (mn) return { tiers: [[mn, TSM('num_auctions', id) || Infinity, 0]], src: 'TSM', t: tsmAt };
  return { tiers, src: l && l.src, t: l && l.t, s: l && l.s };
}
function UnitCost(id, need) {
  const vendor = VendorPrice(id);
  let total = 0, top = null, left = need;
  for (const t of Current(id).tiers) {
    if (left <= 0 || (vendor && t[0] >= vendor)) break;
    const take = Math.min(left, t[1] - (t[2] || 0)); // your own listings can't be bought
    if (take > 0) { total += take * t[0]; left -= take; top = t[0]; }
  }
  const ah = need - left;
  if (left > 0 && vendor) { total += left * vendor; left = 0; }
  return { total, top, left, ah };
}

// ---------------------------------------------------------------------------
// Crafting (Crafts.lua)
// ---------------------------------------------------------------------------
const RECIPES = () => D.recipes || {};
const regs = s => s.split(',').map(r => r.split(':').map(Number));
function PriceRecipe(rec, crafts = 1) {
  const [name, out, count, reg, yellow, grey] = rec;
  const r = { name, out, units: count * crafts, cost: 0, usualCost: 0, mats: [] };
  for (let [id, qty] of regs(reg)) {
    qty *= crafts;
    const c = UnitCost(id, qty);
    r.cost += c.total;
    r.usualCost += qty * (VendorPrice(id) || Usual(id) || (qty > 0 ? c.total / qty : 0));
    if (c.left > 0) r.missing = true;
    const cur = Current(id);
    r.mats.push({ id, qty, cost: c.total, top: c.top, missing: c.left, ah: c.ah, vendor: VendorPrice(id), src: cur.src, seen: cur.t });
  }
  const cur = Current(out), usual = Usual(out);
  let post = null;
  if (cur.src === 'TSM') post = Math.max(1, cur.tiers[0][0] - 1);
  else if (cur.s) post = PostPrice(cur.s);
  let unit = post || usual;
  if (!unit) return null;
  if (post && usual && post > usual * SPIKE) { r.spike = true; unit = usual; }
  Object.assign(r, { post, unit, src: cur.src, yellow, grey, seen: cur.t });
  const listed = cur.tiers.reduce((a, t) => a + t[1], 0);
  r.listed = isFinite(listed) ? listed : null;
  r.sale = unit * r.units * AH_CUT;
  const sell = SellPrice(out);
  r.deposit = sell ? sell * DEPOSIT * r.units : 0;
  // a sale gets its deposit back; each unsold listing loses one: (1 - p) / p per sale (as the addon's AX.LostDeposits)
  const p = Math.max(MIN_SALE_RATE, TSM('region_sale_rate', out) ?? SALE_RATE);
  r.depositCost = r.deposit * (1 - p) / p;
  r.profit = r.sale - r.cost - r.depositCost;
  r.pct = r.cost > 0 ? r.profit / r.cost : null;
  r.sold = GonePerDay(out);
  return r;
}
function KnownSets() {
  const mine = new Set(), alts = new Set();
  for (const { key, c } of HouseChars()) {
    const into = key === me ? mine : alts;
    for (const prof of vals(c.recipes)) for (const [k, r] of ents(prof)) { into.add(k); if (r && r.name) into.add(r.name); }
  }
  return { mine, alts };
}
function Signal(r) {
  if (r.missing || r.profit <= 0 || r.spike || (r.usualCost > 0 && r.cost > r.usualCost * 1.2)) return 'Wait';
  if (r.sold != null && r.sold < 0.1) return 'Fair';
  if (r.usualCost <= 0 || r.cost <= r.usualCost * 1.05) return 'Buy';
  return 'Fair';
}
const prefs = () => { const p = (A.settings && A.settings.crafts) || {}; return { qty: p.qty || {}, tracked: p.tracked || {}, hidden: p.hidden || {}, fav: p.fav || {} }; };
function RankProfession(skill, crafts, knownOnly) {
  const { mine, alts } = KnownSets();
  const rows = [];
  for (const [spell, rec] of ents(RECIPES()[skill].recipes)) {
    const known = mine.has(spell) || mine.has(rec[0]) ? 'me' : alts.has(spell) || alts.has(rec[0]) ? 'alt' : null;
    if (knownOnly && !known) continue;
    const n = typeof crafts === 'object' ? (crafts[spell] || 1) : crafts || 1;
    const r = PriceRecipe(rec, n);
    if (!r) continue;
    Object.assign(r, { spell: +spell, known, crafts: n, signal: Signal(r) });
    const ms = MarketSales(rec[1], 1); r.lastSold = ms && ms.last;
    rows.push(r);
  }
  return rows.sort((a, b) => (!!a.missing - !!b.missing) || b.profit - a.profit);
}
let reagentSet;
function IsReagent(id) {
  if (!reagentSet) { reagentSet = new Set(); for (const p of vals(RECIPES())) for (const r of vals(p.recipes)) for (const [rid] of regs(r[3])) reagentSet.add(rid); }
  return reagentSet.has(id);
}
function ProfessionItems(skill) {
  const ids = new Set();
  for (const rec of vals(RECIPES()[skill].recipes)) { ids.add(rec[1]); for (const [id] of regs(rec[3])) ids.add(id); }
  return ids;
}
function Deals(skill, days) {
  const out = [];
  for (const id of ProfessionItems(skill)) {
    const cur = Current(id), usual = ScanUsual(id, days) || TSM('market', id);
    const first = cur.tiers.find(t => t[1] - (t[2] || 0) > 0), mn = first && first[0]; // your own units are not a deal
    if (!(mn && usual && IsReagent(id) && mn <= usual * DEAL && !VendorPrice(id))) continue;
    let n = 0, cost = 0, qty = 0;
    for (const t of cur.tiers) { const o = t[1] - (t[2] || 0); qty += o; if (t[0] <= usual * DEAL) { n += o; cost += t[0] * o; } }
    if (!isFinite(qty)) n = cost = qty = null;
    const re = new RegExp('(^|,)' + id + ':');
    const used = vals(RECIPES()[skill].recipes).filter(r => re.test(r[3])).length;
    out.push({ id, name: Name(id), now: mn, usual, off: 1 - mn / usual, save: usual - mn, n, cost, listed: qty, seen: cur.t, src: cur.src, used });
  }
  return out.sort((a, b) => b.off - a.off);
}

// ---------------------------------------------------------------------------
// Panels.lua
// ---------------------------------------------------------------------------
function Holdings() {
  const items = {};
  const add = (id, where, n) => { const h = items[id] || (items[id] = { id: +id, bags: 0, bank: 0, mail: 0, ah: 0 }); h[where] += n; };
  for (const { c } of HouseChars()) {
    for (const w of ['bags', 'bank', 'mail']) for (const [id, n] of ents(c[w])) add(id, w, n);
    for (const a of vals(c.auctions)) if (!a.sold) add(a.id, 'ah', a.q || 1);
  }
  return items;
}
function Value(id) {
  const l = latest.get(id);
  return Usual(id) || TSM('min_buyout', id) || (l && (Stats(l.s) || [])[0]) || SellPrice(id);
}
function ShoppingList() {
  const p = prefs(), need = {};
  let crafts = 0;
  for (const prof of vals(RECIPES())) for (const [spell, rec] of ents(prof.recipes)) {
    if (!p.tracked[spell]) continue;
    crafts++;
    const n = p.qty[spell] || 1;
    for (const [id, q] of regs(rec[3])) need[id] = (need[id] || 0) + q * n;
  }
  const held = Holdings(), rows = [];
  let total = 0;
  for (const [ids, n] of Object.entries(need)) {
    const id = +ids, h = held[id], have = h ? h.bags + h.bank + h.mail : 0, short = Math.max(0, n - have);
    const r = { id, name: Name(id), need: n, have, short };
    if (short > 0) {
      const c = UnitCost(id, short);
      r.cost = c.total; r.top = c.top || VendorPrice(id);
      r.src = c.left > 0 ? '<span class="bad">not enough listed</span>' : VendorPrice(id) ? 'vendor' : Current(id).src === 'TSM' ? 'AH (TSM price)' : 'AH';
      total += c.total;
    } else r.src = '<span class="good">have enough</span>';
    rows.push(r);
  }
  return { rows, crafts, total };
}
function MyAuctions() {
  const rows = [];
  for (const { key, c } of HouseChars()) for (const a of vals(c.auctions)) {
    const unit = a.u || a.b;
    const r = { id: a.id, name: Name(a.id), char: key.split('-')[0], q: a.q || 1, u: unit, sold: a.sold };
    if (a.left && c.auctionsAt) r.left = Math.max(0, a.left - (now() - c.auctionsAt));
    const l = latest.get(a.id);
    for (const t of l ? Decode(l.s) : []) {
      const others = t[1] - (t[2] || 0);
      if (others > 0) { r.other = r.other || t[0]; if (unit && t[0] < unit) r.ahead = (r.ahead || 0) + others; }
    }
    if (!r.other) { r.other = TSM('min_buyout', a.id); r.tsm = true; }
    if (r.other && unit && r.other < unit && !a.sold) { r.by = unit - r.other; r.repost = Math.max(1, r.other - 1); }
    rows.push(r);
  }
  return rows;
}
function LedgerSummary(days) {
  const rows = [], by = {}, keys = ['sold', 'revenue', 'bought', 'spent', 'expired', 'cancelled', 'sales'];
  const total = Object.fromEntries(keys.map(k => [k, 0]));
  for (const e of vals(A.ledger && A.ledger.list)) {
    if (now() - e.t > days * DAY) continue;
    const k = e.id || e.name;
    let r = by[k];
    if (!r) { r = by[k] = { id: e.id, name: e.name, ...Object.fromEntries(keys.map(k => [k, 0])) }; rows.push(r); }
    if (e.k === 'sold') { r.sold += e.q; r.revenue += e.g; r.sales++; }
    else if (e.k === 'bought') { r.bought += e.q; r.spent += e.g; }
    else if (e.k === 'expired') r.expired += e.q || 1;
    else if (e.k === 'cancelled') r.cancelled++;
  }
  for (const r of rows) {
    r.net = r.revenue - r.spent;
    r.expirePct = r.sold + r.expired > 0 ? r.expired / (r.sold + r.expired) : null;
    for (const k of keys) total[k] += r[k];
  }
  total.net = total.revenue - total.spent;
  total.expirePct = total.sold + total.expired > 0 ? total.expired / (total.sold + total.expired) : null;
  return { rows, total };
}
function PriceHistory(id, days) {
  const pts = [];
  for (const sc of scans) {
    const s = sc.items[id];
    if (s && now() - sc.t <= days * DAY) { const st = Stats(s); if (st) pts.push([sc.t, st[0], st[1]]); }
  }
  if (D.bbb && D.bbb.ladders[id] && now() - D.bbb.at <= days * DAY && !pts.some(p => p[0] === D.bbb.at)) {
    const st = Stats(D.bbb.ladders[id]); if (st) pts.push([D.bbb.at, st[0], st[1]]);
  }
  pts.sort((a, b) => a[0] - b[0]);
  const mins = pts.map(p => p[1]).sort((a, b) => a - b);
  const st = { n: pts.length, low: mins[0], high: mins[mins.length - 1], median: lmed(mins) };
  if (pts.length >= 6) {
    const third = Math.floor(pts.length / 3);
    const med = (a, b) => lmed(pts.slice(a, b).map(p => p[1]).sort((x, y) => x - y));
    const first = med(0, third), last = med(pts.length - third, pts.length);
    st.trend = first > 0 ? last / first - 1 : null;
  }
  return { pts, st };
}
function HourStats(pts) {
  const by = {};
  for (const [t, v] of pts) { const h = new Date(t * 1000).getHours(); (by[h] = by[h] || []).push(v); }
  const hours = []; let lo, hi, cheap, dear;
  for (const [h, l] of Object.entries(by)) {
    l.sort((a, b) => a - b); const v = lmed(l); hours[h] = v;
    if (lo == null || v < lo) { lo = v; cheap = +h; }
    if (hi == null || v > hi) { hi = v; dear = +h; }
  }
  return { hours, lo, hi, cheap, dear };
}
function VendorFlips() {
  const rows = [];
  for (const [id, l] of latest) {
    const v = SellPrice(id);
    if (!(v > 1)) continue;
    const [n, cost] = BuyUpTo(l.s, v - 1);
    if (n > 0) rows.push({ id, name: Name(id), now: Stats(l.s)[0], vendor: v, n, cost, profit: n * v - cost, seen: l.t, src: l.src });
  }
  return rows;
}

// Skill Up
function Thresholds(spell, r) {
  const s = D.sources && D.sources[spell];
  if (s) { const learn = Math.max(1, s[0]), yellow = Math.max(s[2], learn); return { learn, yellow, grey: Math.max(s[4], yellow + 1), s }; }
  if (r.yellow && r.grey && r.grey > r.yellow) return { learn: Math.max(1, 2 * r.yellow - r.grey), yellow: r.yellow, grey: r.grey };
  return null;
}
function RecipePrice(s) { const it = s[10]; return (s[6] || 0) + (it ? (Usual(it[0]) || 0) * it[1] : 0); }
function RecipeItem(name) {
  for (const p of ['Recipe: ', 'Pattern: ', 'Plans: ', 'Schematic: ', 'Formula: ', 'Manual: ', 'Design: ']) {
    const want = p + name;
    for (const [id, it] of ents(A.items)) if (it.n === want) return +id;
  }
  return null;
}
function Acquire(r, s) {
  if (r.known === 'me') return { cost: 0, how: 'known' };
  if (!s) return null;
  if (s[5] === 'trainer') return { cost: s[6] || 0, how: 'trainer' };
  if (s[5] === 'vendor') return { cost: RecipePrice(s), how: 'vendor', npc: s[8] };
  const it = s[7] || RecipeItem(r.name);
  const cur = it && Current(it);
  if (cur && cur.tiers[0]) return { cost: cur.tiers[0][0], how: 'AH', item: it };
  return null;
}
function SkillPlan(skill, rank, target, knownOnly, wait) {
  const cands = [];
  for (const r of RankProfession(skill, 1, knownOnly)) {
    if (r.missing || !(r.cost > 0)) continue;
    const th = Thresholds(r.spell, r); if (!th) continue;
    const acq = Acquire(r, th.s); if (!acq) continue;
    const cd = D.cooldown && D.cooldown[r.spell];
    cands.push({ r, ...th, acquire: acq.cost, how: acq.how, npc: acq.npc, vendors: th.s && th.s[9], costItem: th.s && th.s[10], cd,
      left: cd ? (wait ? Math.floor(wait / cd) + 1 : 0) : null });
  }
  const plan = []; let mats = 0, recipes = 0, cur = null;
  for (let at = rank; at < target; at++) {
    let best, bestScore, bestChance;
    for (const c of cands) {
      const chance = at < c.yellow ? 1 : (c.grey - at) / (c.grey - c.yellow);
      if (at >= c.learn && at < c.grey && (c.left == null || c.left >= 1 / chance)) {
        const score = c.r.cost / chance + (c.bought ? 0 : c.acquire / Math.max(1, Math.min(c.grey, target) - at));
        if (bestScore == null || score < bestScore) { best = c; bestScore = score; bestChance = chance; }
      }
    }
    if (!best) break;
    const cost = best.r.cost / bestChance;
    if (best.left != null) best.left -= 1 / bestChance;
    if (cur && cur.c === best) { cur.to = at + 1; cur.crafts += 1 / bestChance; cur.cost += cost; cur.chanceEnd = bestChance; }
    else {
      cur = { c: best, id: best.r.out, name: best.r.name, from: at, to: at + 1, crafts: 1 / bestChance, chance: bestChance, each: best.r.cost,
        cost, how: best.how, npc: best.npc, learn: best.learn, acquire: best.bought ? 0 : best.acquire, spell: best.r.spell, mats: best.r.mats,
        vendors: best.vendors, costItem: best.costItem, cd: best.cd };
      plan.push(cur);
      if (!best.bought) recipes += best.acquire;
      best.bought = true;
    }
    mats += cost;
  }
  return { plan, mats, recipes };
}
function RecipeVendor(ids) {
  if (!ids || !D.vendors) return null;
  const side = faction === 'Horde' ? 6 : 5;
  let best = null;
  for (const id of ids) {
    const v = D.vendors[id];
    if (v && v[side] === 1) return v;
    if (v && v[side] === 0 && !best) best = v;
  }
  return best || D.vendors[ids[0]] || null;
}
const VendorWhere = v => v ? `<span class="warn">${esc(v[0])}</span>${v[2] ? `, ${esc(v[2])}` : ''}${v[1] ? ` <span class="dim">${(+v[3]).toFixed(1)}, ${(+v[4]).toFixed(1)}</span>` : ''}` : '';

// Raid: the addon's RAID list (Panels.lua): category, recipe spell, item.
const RAID = [['Flask', 17635, 13510], ['Flask', 17636, 13511], ['Flask', 17637, 13512], ['Flask', 1293560, 274274], ['Flask', 1293559, 274273],
  ['Flask', 1293562, 274276], ['Flask', 1293561, 274275], ['Elixir', 17571, 13452], ['Elixir', 1250777, 250328], ['Elixir', 1250782, 250333],
  ['Elixir', 1250786, 250337], ['Elixir', 1250790, 250341], ['Elixir', 1250797, 250348], ['Elixir', 1250778, 250329], ['Elixir', 1250800, 250351],
  ['Elixir', 26277, 21546], ['Elixir', 17557, 13453], ['Elixir', 1250792, 250343], ['Elixir', 17573, 13454], ['Elixir', 11476, 9264], ['Elixir', null, 12820],
  ['Potion', 17580, 13444], ['Potion', 1251747, 250949], ['Potion', 17570, 13455], ['Potion', 1251740, 250943], ['Potion', 17552, 13442],
  ['Potion', 1251734, 250937], ['Potion', 17574, 13457], ['Potion', 1244436, 13446], ['Potion', 1231583, 241650], ['Potion', 6624, 5634],
  ['Rune', null, 20520], ['Rune', null, 12662], ['Food', 1250146, 250069], ['Food', 1249962, 249870], ['Food', 1250145, 250068], ['Food', 24801, 20452],
  ['Food', 18245, 13933], ['Other', null, 18042], ['Other', null, 10309], ['Other', null, 10310], ['Other', 9513, 7676], ['Other', 11343, 8928],
  ['Other', 22757, 18262], ['Reagent', null, 21177], ['Reagent', null, 17030], ['Reagent', null, 17020], ['Reagent', null, 17026],
  ['Reagent', null, 17029], ['Reagent', null, 18297]];
function RecipeBySpell(spell) {
  if (!memo.spellRec) { memo.spellRec = {}; for (const p of vals(RECIPES())) for (const [s, r] of ents(p.recipes)) memo.spellRec[s] = r; }
  return memo.spellRec[spell];
}
function RaidRows() {
  return RAID.map(([cat, spell, id]) => {
    const e = { id, name: Name(id), cat };
    const rec = spell && RecipeBySpell(spell), r = rec && PriceRecipe(rec, 1);
    if (r && !r.missing) Object.assign(e, { cost: r.cost, sale: r.sale, profit: r.profit });
    if (r) Object.assign(e, { spell, mats: r.mats });
    const src = spell && D.sources && D.sources[spell];
    if (src && src[5] === 'vendor') Object.assign(e, { vendors: src[9], recipeCost: RecipePrice(src) });
    const cur = Current(id); e.now = cur.tiers[0] && cur.tiers[0][0];
    const { pts, st } = PriceHistory(id, 7);
    e.usual = st.n >= 3 ? st.median : Usual(id);
    if (e.now && e.usual > 0) { e.vs = e.now / e.usual - 1; e.flip = e.vs <= -0.15 ? 'Buy' : e.vs >= 0.15 ? 'Sell' : 'Hold'; }
    const hs = HourStats(pts);
    if (hs.cheap !== hs.dear) { e.buyhr = hs.cheap; e.sellhr = hs.dear; }
    e.sold = GonePerDay(id);
    return e;
  });
}

// ---------------------------------------------------------------------------
// Table: sortable columns (desc, asc, off), virtual scrolling, expandable rows.
// cols: { k: label, w: css width, key: sort key, a: 'r'|'c'|'', f: row => html }
// ---------------------------------------------------------------------------
const ROW = 22;
function Table(host, id, cols, rows, opt = {}) {
  const s = UI.sorts[id] || (UI.sorts[id] = {});
  const tpl = cols.map(c => c.w || '1fr').join(' ');
  const el = document.createElement('div');
  el.className = 'tbl' + (opt.fixed ? ' fixed' : '');
  if (opt.height) el.style.height = opt.height + 'px';
  el.innerHTML = `<div class="thead" style="grid-template-columns:${tpl}">${cols.map((c, i) =>
    `<div class="${c.a ?? (i ? 'r' : '')}" data-i="${i}" title="${esc(c.tip || '')}">${c.k}${s.key && s.key === c.key ? ` <span class="arrow">${s.dir > 0 ? '▲' : '▼'}</span>` : ''}</div>`).join('')}</div>
    <div class="tbody"><div class="layer"></div></div>`;
  host.appendChild(el);
  el.querySelector('.thead').onclick = e => {
    const c = cols[e.target.closest('[data-i]')?.dataset.i];
    if (!c || !c.key) return;
    const named = c.key === 'name';
    if (s.key !== c.key) { s.key = c.key; s.dir = named ? 1 : -1; }
    else if (s.dir === (named ? 1 : -1)) s.dir = -s.dir;
    else { delete s.key; delete s.dir; }
    save(); render();
  };
  let list = rows.slice();
  if (s.key) {
    const v = r => { const x = r[s.key]; return x == null || (typeof x === 'number' && !isFinite(x)) ? null : x; };
    list.sort((a, b) => {
      const x = v(a), y = v(b);
      if (x == null) return y == null ? 0 : 1;
      if (y == null) return -1;
      return (typeof x === 'string' ? x.localeCompare(y) : x - y) * s.dir;
    });
  }
  if (opt.children) list = list.flatMap(r => [r, ...(opt.children(r) || []).map(c => (c.child = true, c))]);
  const body = el.querySelector('.tbody'), layer = el.querySelector('.layer');
  layer.style.height = list.length * ROW + 'px';
  if (!list.length) layer.innerHTML = `<div class="empty">${opt.empty || 'Nothing to show.'}</div>`;
  const draw = () => {
    if (!list.length) return;
    const first = Math.max(0, Math.floor(body.scrollTop / ROW) - 5), last = Math.min(list.length, first + Math.ceil(body.clientHeight / ROW) + 12);
    let h = `<div style="height:${first * ROW}px"></div>`;
    for (let i = first; i < last; i++) {
      const r = list[i];
      h += `<div class="tr${r.child ? ' child' : ''}${opt.click ? ' click' : ''}" data-i="${i}" style="grid-template-columns:${tpl}">${
        (r.cells ? r.cells : cols.map(c => c.f(r))).map((v, j) => `<div class="${cols[j].a ?? (j ? 'r' : '')}">${v ?? ''}</div>`).join('')}</div>`;
    }
    layer.innerHTML = h;
  };
  body.onscroll = draw;
  if (opt.keep && Table.scroll[id]) body.scrollTop = Table.scroll[id];
  body.addEventListener('scroll', () => { Table.scroll[id] = body.scrollTop; });
  layer.onclick = e => { const tr = e.target.closest('.tr'); if (tr && opt.click) opt.click(list[tr.dataset.i], e); };
  layer.oncontextmenu = e => {
    const tr = e.target.closest('.tr'); const r = tr && list[tr.dataset.i];
    if (r && r.id) { e.preventDefault(); showHistory(r.id); }
  };
  requestAnimationFrame(draw);
  draw();
  return el;
}
Table.scroll = {};

function el(html) { const d = document.createElement('div'); d.innerHTML = html.trim(); return d.firstChild; }
function Boxes(list) { return el(`<div class="boxes">${list.map(([l, v, n]) => `<div class="box"><div class="l">${l}</div><div class="v">${v ?? ''}</div><div class="n">${n ?? ''}</div></div>`).join('')}</div>`); }
function Bar(html) { return el(`<div class="bar">${html}</div>`); }
const Btns = (list, cur, key) => list.map(([v, l]) => `<button class="btn${v === cur ? ' on' : ''}" data-${key}="${v}">${l}</button>`).join('');
const Chk = (key, label) => `<label class="chk"><input type="checkbox" data-chk="${key}" ${UI[key] ? 'checked' : ''}>${label}</label>`;
function wire(root) {
  root.querySelectorAll('[data-chk]').forEach(i => i.onchange = () => { UI[i.dataset.chk] = i.checked; save(); render(); });
}

// ---------------------------------------------------------------------------
// Tabs
// ---------------------------------------------------------------------------
const TABS = [['ah', 'Auction House'], ['crafts', 'Crafts'], ['restock', 'Restock'], ['gold', 'Gold'], ['shopping', 'Shopping'],
  ['auctions', 'Auctions'], ['ledger', 'Ledger'], ['inventory', 'Inventory'], ['history', 'History'], ['finds', 'Finds'],
  ['skillup', 'Skill Up'], ['raid', 'Raid'], ['plan', 'Plan']];
UI.tab = UI.tab || 'ah';
function showHistory(id) { UI.hist = id; UI.tab = 'history'; save(); render(); }

const V = {};

// ---------------------------------------------------------------------------
// Auction House categories, like the game's sidebar. Class and subclass come from
// items.json (the game's Item table, tools/gen_items.py); empty subclasses are hidden.
// ---------------------------------------------------------------------------
let IT = {}, SUBS = {};
const SLOT = { 1: 'Head', 2: 'Neck', 3: 'Shoulder', 4: 'Shirt', 5: 'Chest', 20: 'Chest (robe)', 6: 'Waist', 7: 'Legs', 8: 'Feet', 9: 'Wrist',
  10: 'Hands', 11: 'Finger', 12: 'Trinket', 16: 'Back', 13: 'One-Hand', 14: 'Off Hand (shield)', 15: 'Ranged', 17: 'Two-Hand', 19: 'Tabard',
  21: 'Main Hand', 22: 'Off Hand', 23: 'Held In Off-hand', 25: 'Thrown', 26: 'Ranged (wand/gun)', 18: 'Bag', 28: 'Relic' };
const CATS = [
  ['Weapons', [2], [['One-Handed', [0, 4, 7, 13, 15, 11]], ['Two-Handed', [1, 5, 8, 6, 10, 12, 17]], ['Ranged', [2, 3, 18, 16, 19]], ['Miscellaneous', [14, 20, 9]]]],
  ['Armor', [4]], ['Containers', [1, 11]], ['Consumables', [0]], ['Trade Goods', [7]], ['Ammo', [6]], ['Recipes', [9]],
  ['Quest Items', [12]], ['Miscellaneous', [15, 5, 3, 8, 10, 13, 14, 16, 17, 18, 19, 20]],
];
function ahTree(rows) {
  if (memo.tree) return memo.tree;
  const count = {}; // "cls:sub" -> items
  for (const r of rows) count[r.cls + ':' + r.sub] = (count[r.cls + ':' + r.sub] || 0) + 1;
  const subNode = (key, cls, sub) => ({ key: `${key}/${cls}:${sub}`, name: (SUBS[cls] || {})[sub] || (cls === 11 ? 'Quivers' : 'Other'),
    n: count[cls + ':' + sub], test: r => r.cls === cls && r.sub === sub, kids: [] });
  const present = cls => Object.keys(count).filter(k => +k.split(':')[0] === cls).map(k => +k.split(':')[1]).sort((a, b) => a - b);
  memo.tree = CATS.map(([name, classes, groups]) => {
    const node = { key: name, name, path: name, test: r => classes.includes(r.cls), kids: [] };
    if (groups) node.kids = groups.map(([gname, subs]) => {
      const kid = { key: name + '/' + gname, name: gname, test: r => r.cls === classes[0] && subs.includes(r.sub) };
      kid.kids = subs.filter(sb => count[classes[0] + ':' + sb]).map(sb => subNode(kid.key, classes[0], sb));
      return kid;
    }).filter(k => k.kids.length);
    else for (const c of classes) for (const sb of present(c)) {
      const k = subNode(name, c, sb), same = node.kids.find(x => x.name === k.name); // e.g. two "Reagent" subclasses
      if (!same) node.kids.push(k);
      else { const t = same.test; same.test = r => t(r) || k.test(r); same.n += k.n; }
    }
    if (node.kids.length === 1 && !groups) node.kids = [];
    node.n = rows.filter(node.test).length;
    for (const k of node.kids) {
      k.n = k.n ?? rows.filter(k.test).length; k.path = node.path + ' › ' + k.name;
      for (const kk of k.kids) kk.path = k.path + ' › ' + kk.name;
    }
    return node;
  }).filter(n => n.n);
  return memo.tree;
}
function findCat(nodes, key) {
  for (const n of nodes) { if (n.key === key) return n; const k = findCat(n.kids, key); if (k) return k; }
  return null;
}
const parentCat = key => key.includes('/') ? key.slice(0, key.lastIndexOf('/')) : '';
function drawTree(nodes, cur, depth) {
  return nodes.map(n => {
    const on = cur && cur.key === n.key, inside = cur && (cur.key === n.key || cur.key.startsWith(n.key + '/'));
    return `<button class="cat d${depth}${on ? ' on' : ''}" data-cat="${esc(n.key)}">${esc(n.name)} <span class="dim">${n.n}</span></button>` +
      (inside ? drawTree(n.kids, cur, depth + 1) : '');
  }).join('');
}

V.ah = view => {
  if (!memo.ahRows) {
    const ids = new Set(latest.keys());
    if (D.tsm) for (const [id, t] of Object.entries(D.tsm.items)) if (t.min_buyout > 0) ids.add(+id);
    const lastFull = [...scans].reverse().find(s => s.kind === 'full');
    memo.lastFull = lastFull;
    memo.ahRows = [...ids].map(id => {
      const cur = Current(id), t = TS(id) || {}, l = latest.get(id), st = l && Stats(l.s);
      const full = lastFull && lastFull.items[id], fst = full && Stats(full);
      const bbb = D.bbb && D.bbb.ladders[id], bst = bbb && Stats(bbb);
      const price = cur.tiers[0] && cur.tiers[0][0];
      const listed = cur.tiers.reduce((a, x) => a + x[1], 0);
      const market = Usual(id);
      const it = IT[id] || [];
      return { id, name: Name(id), q: Q(id), cls: it[0] ?? 15, sub: it[1] ?? 0, inv: it[2] || 0, req: it[3] || 0, ilvl: it[4] || 0, price, src: cur.src, seen: cur.t, qty: isFinite(listed) ? listed : null, median: st && st[2],
        full: fst && fst[0], fullQty: fst && fst[1], tsmMin: t.min_buyout, market: t.market, bbb: bst && bst[0], region: t.region_market,
        sold: t.region_sold_per_day, vendor: SellPrice(id), vs: price && market ? price / market - 1 : null, ladder: l };
    });
  }
  const tree = ahTree(memo.ahRows), cat = findCat(tree, UI.ahCat);
  const f = UI.ahf || (UI.ahf = {});
  const q = (UI.ahq || '').toLowerCase(), g = k => f[k] === '' || f[k] == null ? null : +f[k];
  const lvMin = g('lvMin'), lvMax = g('lvMax'), pMin = g('pMin'), pMax = g('pMax');
  let rows = memo.ahRows.filter(r =>
    (!cat || cat.test(r)) && (!q || r.name.toLowerCase().includes(q)) &&
    (f.quality == null || f.quality === '' || r.q === +f.quality) && (!f.slot || r.inv === +f.slot) &&
    (lvMin == null || r.req >= lvMin) && (lvMax == null || r.req <= lvMax) &&
    (pMin == null || (r.price && r.price >= pMin * 10000)) && (pMax == null || (r.price && r.price <= pMax * 10000)) &&
    (!UI.ahDeals || (r.vs != null && r.vs <= -0.2)) && (!UI.ahListed || r.price));
  const open = UI.ahOpen;
  const lf = memo.lastFull;
  const wrap = el('<div class="ahwrap"><div class="cats"></div><div class="ahmain"></div></div>');
  view.append(wrap);
  const side = wrap.firstChild, main = wrap.lastChild;
  side.innerHTML = `<button class="cat${!cat ? ' on' : ''}" data-cat="">All items <span class="dim">${memo.ahRows.length}</span></button>` + drawTree(tree, cat, 0);
  side.onclick = e => { const b = e.target.closest('[data-cat]'); if (!b) return; UI.ahCat = b.dataset.cat === UI.ahCat ? parentCat(b.dataset.cat) : b.dataset.cat; save(); render(); };
  if (Table.scroll.cats) side.scrollTop = Table.scroll.cats;
  side.onscroll = () => { Table.scroll.cats = side.scrollTop; };
  const QUAL = [['', 'Any quality'], [0, 'Poor'], [1, 'Common'], [2, 'Uncommon'], [3, 'Rare'], [4, 'Epic'], [5, 'Legendary']];
  const slots = [...new Set((cat ? memo.ahRows.filter(cat.test) : memo.ahRows).map(r => r.inv).filter(i => SLOT[i]))].sort((a, b) => SLOT[a].localeCompare(SLOT[b]));
  main.append(Bar(`<span class="title">${cat ? esc(cat.path) : 'Auction House'}</span><span class="note">${rows.length.toLocaleString()} items · last full scan ${lf ? Ago(lf.t) + ` (${(lf.n || 0).toLocaleString()} auctions)` : 'never'} · newer TSM and BootyBay prices win</span>`));
  main.append(Bar(`<input type="search" data-f="ahq" id="ahq" placeholder="Search items" value="${esc(UI.ahq || '')}">
    <span class="note">Level</span><input type="number" class="num" data-f="lvMin" id="lvMin" min="0" max="80" placeholder="min" value="${esc(f.lvMin ?? '')}"><span class="note">-</span><input type="number" class="num" data-f="lvMax" id="lvMax" min="0" max="80" placeholder="max" value="${esc(f.lvMax ?? '')}">
    <span class="note">Price (g)</span><input type="number" class="num" data-f="pMin" id="pMin" min="0" step="any" placeholder="min" value="${esc(f.pMin ?? '')}"><span class="note">-</span><input type="number" class="num" data-f="pMax" id="pMax" min="0" step="any" placeholder="max" value="${esc(f.pMax ?? '')}">
    <select data-f="quality">${QUAL.map(([v, l]) => `<option value="${v}" ${String(f.quality ?? '') === String(v) ? 'selected' : ''}>${l}</option>`).join('')}</select>
    ${slots.length ? `<select data-f="slot"><option value="">Any slot</option>${slots.map(i => `<option value="${i}" ${+f.slot === i ? 'selected' : ''}>${SLOT[i]}</option>`).join('')}</select>` : ''}
    ${Chk('ahDeals', '20%+ under market')} ${Chk('ahListed', 'Listed now')}<span class="grow"></span><button class="btn" id="ahClear">Clear filters</button>`));
  main.querySelectorAll('[data-f]').forEach(i => {
    const set = () => { if (i.dataset.f === 'ahq') UI.ahq = i.value; else f[i.dataset.f] = i.value; save(); };
    if (i.tagName === 'SELECT') i.onchange = () => { set(); render(); };
    else i.oninput = () => { set(); clearTimeout(V.t); V.t = setTimeout(() => { render(); const n = document.getElementById(i.id); if (n) { n.focus(); if (n.type === 'search') n.setSelectionRange(n.value.length, n.value.length); } }, 200); };
  });
  main.querySelector('#ahClear').onclick = () => { UI.ahf = {}; UI.ahq = ''; UI.ahDeals = UI.ahListed = false; UI.ahCat = ''; save(); render(); };
  wire(main);
  view = main;
  Table(view, 'ah', [
    { k: 'Item', w: 'minmax(220px,3fr)', key: 'name', a: '', f: r => r.child ? r.label : (r.ladder && Decode(r.ladder.s).length > 1 ? `<span class="warn">${open === r.id ? '−' : '+'}</span> ` : '&nbsp;&nbsp; ') + NameH(r.id) },
    { k: 'Req', w: '.4fr', key: 'req', f: r => r.child ? '' : r.req || '', tip: 'Required level' },
    { k: 'Price now', w: '1.1fr', key: 'price', f: r => M(r.price), tip: 'Lowest unit price from the newest source' },
    { k: 'Source', w: '1.4fr', key: 'seen', a: 'c', f: r => r.child ? '' : Src(r.src, r.seen) },
    { k: 'Listed', w: '.7fr', key: 'qty', f: r => N(r.qty) },
    { k: 'Median', w: '1fr', key: 'median', f: r => M(r.median), tip: 'Unit-weighted median of our latest ladder' },
    { k: 'Full scan', w: '1fr', key: 'full', f: r => M(r.full), tip: 'Lowest ask in the last full scan' },
    { k: 'TSM min', w: '1fr', key: 'tsmMin', f: r => M(r.tsmMin) },
    { k: 'TSM market', w: '1fr', key: 'market', f: r => M(r.market) },
    { k: 'BootyBay', w: '1fr', key: 'bbb', f: r => M(r.bbb), tip: "BootyBay Broker's last full scan" },
    { k: 'Region', w: '1fr', key: 'region', f: r => M(r.region) },
    { k: 'Sold/d', w: '.6fr', key: 'sold', f: r => r.sold != null ? r.sold.toFixed(1) : N() },
    { k: 'Vendor', w: '.9fr', key: 'vendor', f: r => M(r.vendor) },
    { k: 'vs mkt', w: '.6fr', key: 'vs', f: r => r.vs == null ? N() : Col(-r.vs, (r.vs > 0 ? '+' : '') + Math.round(r.vs * 100) + '%') },
  ], rows, {
    keep: true,
    children: r => open === r.id && r.ladder ? Decode(r.ladder.s).slice(0, 40).map(t => ({ id: r.id, cells: [`<span class="dim">${t[1]} ×</span> ${M(t[0])}${t[2] ? ' <span class="warn">(' + t[2] + ' yours)</span>' : ''}`, '', '', '', t[1]] })) : [],
    click: (r, e) => { if (r.child) return; UI.ahOpen = open === r.id ? null : r.id; save(); render(); },
  });
  view.append(el(`<div class="foot">Click an item for its price ladder, right click for its history. Source: AX = AuctionX scan, BBB = BootyBay Broker scan, TSM = TSM realm min buyout (no ladder). A ladder beats TSM unless TSM's data is over 2 h newer.</div>`));
};

function skills() { return ents(RECIPES()).sort((a, b) => a[1].name.localeCompare(b[1].name)); }
function curSkill() {
  const all = skills();
  if (UI.skill && RECIPES()[UI.skill]) return UI.skill;
  const mine = (A.chars[me] || {}).skills || {};
  let best = null, most = -1;
  for (const [k, p] of all) { const n = Object.keys(p.recipes).length; if (mine[p.name] && n > most) { best = k; most = n; } }
  return best || (all[0] || [])[0];
}
function ProfBar(extra = '') {
  const sk = curSkill();
  return `<select id="skill">${skills().map(([k, p]) => `<option value="${k}" ${k === sk ? 'selected' : ''}>${esc(p.name)}</option>`).join('')}</select>${extra}`;
}
function wireSkill(view) { const s = view.querySelector('#skill'); if (s) s.onchange = () => { UI.skill = s.value; save(); render(); }; }

const SIG = { Buy: 'good', Fair: 'warn', Wait: 'bad' };
function craftCols(open) {
  return [
    { k: 'Craft', w: 'minmax(220px,2.6fr)', key: 'name', a: '', f: r => r.mat ? NameH(r.id) + ` <span class="dim">x${r.qty}</span>` : `<span class="warn">${open.has(r.spell) ? '−' : '+'}</span> ${NameH(r.out, r.name)}${r.known === 'me' ? ' <span class="good">●</span>' : r.known === 'alt' ? ' <span class="blue">●</span>' : ''}` },
    { k: 'Qty', w: '.5fr', key: 'crafts', a: 'c', f: r => r.mat ? '' : r.crafts },
    { k: 'Cost', w: '1.1fr', key: 'cost', f: r => r.mat ? M(r.cost) + (r.missing ? ' <span class="bad">short</span>' : '') : M(r.cost) },
    { k: 'Sells for', w: '1.1fr', key: 'sale', f: r => r.mat ? (r.vendor ? '<span class="blue">vendor</span>' : Src(r.src, r.seen)) : M(r.sale) + (r.spike ? ' <span class="bad">!</span>' : '') },
    { k: 'Profit', w: '1.1fr', key: 'profit', f: r => r.mat ? (r.qty ? `<span class="dim">${M(r.cost / r.qty)} ea</span>` : '') : Col(r.profit, M(r.profit)) },
    { k: 'Profit %', w: '.6fr', key: 'pct', f: r => r.mat ? '' : r.pct == null ? N() : Col(r.pct, Pct(r.pct)) },
    { k: 'Sold/d', w: '.6fr', key: 'sold', f: r => r.mat ? '' : r.sold != null ? r.sold.toFixed(1) : N() },
    { k: 'Last sold', w: '.8fr', key: 'lastSold', f: r => r.mat ? '' : r.lastSold ? Ago(r.lastSold) : N() },
    { k: 'Level', w: '.5fr', key: 'yellow', f: r => r.mat ? '' : r.yellow ? `<span class="${lvlClass(r)}">${r.yellow}</span>` : N() },
    { k: 'Signal', w: '.6fr', key: 'signal', a: 'c', f: r => r.mat ? '' : `<span class="${SIG[r.signal]}">${r.signal}</span>` },
    { k: 'Source', w: '1.6fr', a: '', f: r => r.mat ? '' : recipeSource(r) },
  ];
}
function lvlClass(r) {
  const sk = ((A.chars[me] || {}).skills || {})[RECIPES()[curSkill()].name];
  const rank = sk ? sk.r : 0;
  return rank < r.yellow ? 'orange' : rank < (r.grey || 999) ? 'warn' : 'dim';
}
function recipeSource(r) {
  if (r.known === 'me') return '<span class="good">known</span>';
  const s = D.sources && D.sources[r.spell];
  const alt = r.known === 'alt' ? '<span class="blue">alt knows</span> · ' : '';
  if (!s) return alt + '<span class="dim">trainer?</span>';
  if (s[5] === 'trainer') return alt + `trainer ${s[6] ? M(s[6]) : ''} <span class="dim">(${s[0]})</span>`;
  if (s[5] === 'vendor') return alt + `<span class="blue">vendor</span> ${VendorWhere(RecipeVendor(s[9])) || esc(s[8] || '')}`;
  const it = s[7] || RecipeItem(r.name), cur = it && Current(it);
  return alt + `${esc(s[5])}${cur && cur.tiers[0] ? ' · AH ' + M(cur.tiers[0][0]) : ''}`;
}

V.crafts = (view, restock) => {
  const sk = curSkill();
  if (!sk) { view.append(el('<div class="empty">No recipe table: AuctionX\\Recipes.lua was not found in the AddOns folder.</div>')); return; }
  const p = prefs();
  const open = new Set(UI.craftOpen || []);
  let rows = RankProfession(sk, p.qty, UI.knownOnly);
  rows = rows.filter(r => !p.hidden[r.spell]);
  if (restock) rows = rows.filter(r => p.tracked[r.spell] && r.profit > 0 && !onSale(r.out));
  if (!restock && UI.trackedOnly) rows = rows.filter(r => p.tracked[r.spell]);
  if (UI.profitOnly) rows = rows.filter(r => r.profit > 0 && !r.missing);
  const q = (UI.craftq || '').toLowerCase();
  if (q) rows = rows.filter(r => r.name.toLowerCase().includes(q));
  const prof = RECIPES()[sk].name, skl = ((A.chars[me] || {}).skills || {})[prof];
  view.append(Bar(`${ProfBar()}<span class="note">${skl ? `${esc(me)}: ${skl.r}/${skl.m}` : 'not learned by ' + esc(me || '?')} · ${rows.length} crafts ${restock ? '(ticked, profitable, none of yours listed)' : ''}</span><span class="grow"></span>
    ${restock ? '' : Chk('trackedOnly', 'Track crafts')} ${Chk('knownOnly', 'Known only')} ${Chk('profitOnly', 'Profitable')}
    <button class="btn" id="expAll">${UI.craftOpen && UI.craftOpen.length ? 'Collapse all' : 'Expand all'}</button>
    <input type="search" id="craftq" placeholder="Search crafts" value="${esc(UI.craftq || '')}">`));
  wireSkill(view); wire(view);
  const s = view.querySelector('#craftq');
  s.oninput = () => { UI.craftq = s.value; save(); clearTimeout(V.t); V.t = setTimeout(() => { render(); const n = $('#craftq'); n.focus(); n.setSelectionRange(n.value.length, n.value.length); }, 150); };
  view.querySelector('#expAll').onclick = () => { UI.craftOpen = UI.craftOpen && UI.craftOpen.length ? [] : rows.map(r => r.spell); save(); render(); };
  Table(view, 'crafts', craftCols(open), rows, {
    keep: true, empty: 'No priced crafts. Scan this profession in game, or untick filters.',
    children: r => open.has(r.spell) ? r.mats.map(m => ({ ...m, mat: true })) : [],
    click: r => { if (r.mat) return showHistory(r.id); open.has(r.spell) ? open.delete(r.spell) : open.add(r.spell); UI.craftOpen = [...open]; save(); render(); },
  });
  if (restock) return;
  const days = UI.dealDays || 7, deals = Deals(sk, days);
  view.append(Bar(`<span class="title">Deals</span><span class="note">${prof} reagents 20%+ under their usual price over the last</span>${Btns([[1, '1 day'], [3, '3 days'], [7, '7 days']], days, 'days')}<span class="note">${deals.length} found</span>`));
  view.querySelectorAll('[data-days]').forEach(b => b.onclick = () => { UI.dealDays = +b.dataset.days; save(); render(); });
  Table(view, 'deals', [
    { k: 'Item', w: '2.4fr', key: 'name', a: '', f: r => NameH(r.id) },
    { k: 'Price now', w: '1fr', key: 'now', f: r => M(r.now) + (r.src === 'TSM' ? ' <span class="src TSM">T</span>' : '') },
    { k: 'Usual', w: '1fr', key: 'usual', f: r => M(r.usual) }, { k: 'Discount', w: '.7fr', key: 'off', f: r => `<span class="good">${Pct(r.off)}</span>` },
    { k: 'Save/unit', w: '1fr', key: 'save', f: r => M(r.save) }, { k: 'Units', w: '.6fr', key: 'n', f: r => r.n == null ? '?' : N(r.n) },
    { k: 'Total cost', w: '1fr', key: 'cost', f: r => M(r.cost) }, { k: 'Used by', w: '.6fr', key: 'used', f: r => N(r.used) },
    { k: 'Avail', w: '.6fr', key: 'listed', f: r => r.listed == null ? '?' : N(r.listed) },
  ], deals, { fixed: true, height: 140, empty: 'No reagent deals right now.', click: r => showHistory(r.id) });
};
function onSale(id) { return HouseChars().some(({ c }) => vals(c.auctions).some(a => a.id === id && !a.sold)); }
V.restock = view => V.crafts(view, true);

V.gold = view => {
  const chars = ents(A.chars).filter(([, c]) => c.gold != null).map(([key, c]) => ({ key, c })).sort((a, b) => b.c.gold - a.c.gold);
  const total = chars.reduce((a, e) => a + e.c.gold, 0);
  const log = A.goldLog || {};
  const on = d => { const t = new Date(Date.now() - d * DAY * 1000); return log[`${t.getFullYear()}-${String(t.getMonth() + 1).padStart(2, '0')}-${String(t.getDate()).padStart(2, '0')}`]; };
  const ch = d => on(d) == null ? '<span class="dim">not enough history yet</span>' : Signed(total - on(d));
  view.append(Boxes([['Gold, all characters', M(total), chars.length + ' characters'], ['Change since yesterday', ch(1)], ['Change over 7 days', ch(7)]]));
  const top = chars[0] ? chars[0].c.gold : 1;
  const CLASS = { WARRIOR: '#c69b6d', ROGUE: '#fff468', HUNTER: '#aad372', MAGE: '#3fc7eb', PRIEST: '#fff', WARLOCK: '#8788ee', PALADIN: '#f48cba', DRUID: '#ff7c0a', SHAMAN: '#0070dd' };
  view.append(Bar('<span class="title">Characters</span>'));
  Table(view, 'chars', [
    { k: 'Character', w: '1.4fr', key: 'name', a: '', f: r => `<span style="color:${CLASS[r.c.class] || '#fff'}">${esc(r.key)}</span>${r.key === me ? ' <span class="warn">(selected)</span>' : ''}` },
    { k: 'Level', w: '.5fr', key: 'level', f: r => r.c.level || '' },
    { k: 'Gold', w: '1.2fr', key: 'gold', f: r => M(r.c.gold) },
    { k: '', w: '1.4fr', a: '', f: r => `<span class="goldbar" style="width:${Math.max(1, 100 * r.c.gold / Math.max(1, top))}%"></span>` },
    { k: 'Professions', w: '3fr', a: '', f: r => ents(r.c.skills).map(([n, s]) => `${esc(n)} <span class="dim">${s.r}/${s.m}</span>`).join(' · ') },
    { k: 'Last seen', w: '.8fr', key: 'seen', f: r => Ago(r.c.t) },
  ], chars.map(e => ({ ...e, name: e.key, level: e.c.level, gold: e.c.gold, seen: e.c.t })), { fixed: true, height: 24 + 22 * Math.max(3, chars.length), click: r => { setChar(r.key); } });
  const c = A.chars[me] || {}, st = ents(c.stats).sort((a, b) => a[0].localeCompare(b[0]));
  view.append(Bar(`<span class="title">Gold statistics</span><span class="note">${esc(me || '')} ${c.statsAt ? '· read ' + Ago(c.statsAt) : ''}${st.length ? '' : ': none recorded'}</span>`));
  view.append(el(`<div class="stats">${st.map(([n, v]) => `<div><span>${esc(n)}</span><span>${statMoney(v)}</span></div>`).join('')}</div>`));
  view.append(el('<div class="foot">Gold of each character is from its last login. Click a character to make it the selected one (known recipes, skills, Skill Up).</div>'));
};
// "9|TInterface\MoneyFrame\UI-GoldIcon...|t 12|T...Silver...|t 49|T...Copper...|t" -> money
function statMoney(v) {
  v = String(v);
  if (!v.includes('|T')) return esc(v);
  let c = 0;
  for (const m of v.matchAll(/(\d+)\|T[^|]*(Gold|Silver|Copper)Icon[^|]*\|t/g)) c += +m[1] * { Gold: 10000, Silver: 100, Copper: 1 }[m[2]];
  return M(c);
}

V.shopping = view => {
  const { rows, crafts, total } = ShoppingList();
  view.append(Boxes([['Tracked crafts', crafts], ['Materials to buy', rows.filter(r => r.short > 0).length + ' of ' + rows.length], ['Estimated cost', M(total)]]));
  view.append(Bar(`<span class="title">Shopping list</span><span class="note">${crafts ? '' : 'tick crafts on the addon\'s Crafts tab to fill it'}</span>`));
  Table(view, 'shopping', [
    { k: 'Material', w: '2.5fr', key: 'name', a: '', f: r => NameH(r.id) }, { k: 'Need', key: 'need', f: r => N(r.need) },
    { k: 'Have', key: 'have', f: r => N(r.have) }, { k: 'Short', key: 'short', f: r => N(r.short) },
    { k: 'Max price', w: '1.2fr', key: 'top', f: r => M(r.top) }, { k: 'Est. cost', w: '1.2fr', key: 'cost', f: r => M(r.cost) },
    { k: 'Source', w: '1.5fr', a: 'c', f: r => r.src },
  ], rows, { click: r => showHistory(r.id) });
  view.append(el('<div class="foot">Have = bags, bank and mail of every character on this auction house. Tracked crafts and quantities come from the addon. Buy by hand.</div>'));
};

V.auctions = view => {
  const rows = MyAuctions();
  let value = 0, under = 0, newest = 0;
  for (const r of rows) { if (!r.sold) value += (r.u || 0) * r.q; if (r.by) under++; }
  for (const { c } of HouseChars()) newest = Math.max(newest, c.auctionsAt || 0);
  view.append(Boxes([['Listings', rows.length], ['Value listed', M(value)], ['Undercut', under ? `<span class="bad">${under}</span>` : '<span class="good">0</span>'], ['Last read', Ago(newest)]]));
  const Hours = s => s == null ? N() : s < 3600 ? Math.floor(s / 60) + 'm' : Math.round(s / 3600) + 'h';
  Table(view, 'auctions', [
    { k: 'Item', w: '2.2fr', key: 'name', a: '', f: r => NameH(r.id) }, { k: 'Character', w: '.9fr', key: 'char', a: '', f: r => esc(r.char) },
    { k: 'Qty', w: '.5fr', key: 'q', f: r => N(r.q) }, { k: 'Your price', key: 'u', f: r => M(r.u) },
    { k: 'Lowest other', key: 'other', f: r => r.other ? M(r.other) + (r.tsm ? ' <span class="src TSM">T</span>' : '') : M() },
    { k: 'Undercut by', key: 'by', f: r => r.sold ? '<span class="good">sold</span>' : r.by ? `<span class="bad">${M(r.by)}</span>` : r.other ? '<span class="good">lowest</span>' : N() },
    { k: 'Ahead', w: '.5fr', key: 'ahead', f: r => N(r.ahead) }, { k: 'Time left', w: '.6fr', key: 'left', f: r => r.sold ? '' : Hours(r.left) },
    { k: 'Repost at', key: 'repost', f: r => r.repost ? M(r.repost) : '' },
  ], rows, { click: r => showHistory(r.id) });
  view.append(el('<div class="foot">Read when you open the auction house\'s Auctions tab in game. Lowest other comes from the latest scan (T = TSM, may include yours). Repost at is a suggestion.</div>'));
};

V.ledger = view => {
  const days = UI.ledgerDays || 7, { rows, total: t } = LedgerSummary(days);
  view.append(Boxes([['Revenue', M(t.revenue), t.sold + ' sold'], ['Spent', M(t.spent), t.bought + ' bought'], ['Net', Col(t.net, M(t.net))],
    ['Expired', Pct(t.expirePct), `${t.expired} units expired, ${t.cancelled} cancelled`]]));
  view.append(Bar(`<span class="title">Ledger</span><span class="note">last ${days} days, ${rows.length} items</span><span class="grow"></span>${Btns([[7, '7 days'], [30, '30 days'], [90, '90 days']], days, 'ld')}`));
  view.querySelectorAll('[data-ld]').forEach(b => b.onclick = () => { UI.ledgerDays = +b.dataset.ld; save(); render(); });
  Table(view, 'ledger', [
    { k: 'Item', w: '2.4fr', key: 'name', a: '', f: r => r.id ? NameH(r.id, r.name) : esc(r.name) }, { k: 'Sold', key: 'sold', f: r => N(r.sold) },
    { k: 'Revenue', w: '1.2fr', key: 'revenue', f: r => r.revenue ? M(r.revenue) : M() }, { k: 'Bought', key: 'bought', f: r => N(r.bought) },
    { k: 'Spent', w: '1.2fr', key: 'spent', f: r => r.spent ? M(r.spent) : M() }, { k: 'Net', w: '1.2fr', key: 'net', f: r => Col(r.net, M(r.net)) },
    { k: 'Expired', key: 'expired', f: r => N(r.expired) }, { k: 'Cancelled', key: 'cancelled', f: r => N(r.cancelled) },
    { k: 'Expire %', key: 'expirePct', f: r => Pct(r.expirePct) },
  ], rows.sort((a, b) => b.net - a.net), { click: r => r.id && showHistory(r.id) });
  view.append(el('<div class="foot">Read from auction house mail each time a mailbox is opened in game (sales after the 5% cut).</div>'));
};

V.inventory = view => {
  let items = 0, ah = 0;
  const rows = Object.values(Holdings()).map(h => {
    h.name = Name(h.id); h.total = h.bags + h.bank + h.mail + h.ah; h.unit = Value(h.id); h.value = h.unit ? h.unit * h.total : null;
    if (h.unit) { items += h.unit * (h.total - h.ah); ah += h.unit * h.ah; }
    return h;
  });
  const gold = HouseChars().reduce((a, e) => a + (e.c.gold || 0), 0);
  view.append(Boxes([['Gold', M(gold)], ['Items', M(items)], ['On auction', M(ah)], ['Net worth', M(gold + items + ah)]]));
  Table(view, 'inventory', [
    { k: 'Item', w: '2.6fr', key: 'name', a: '', f: r => NameH(r.id) }, { k: 'Bags', key: 'bags', f: r => N(r.bags) }, { k: 'Bank', key: 'bank', f: r => N(r.bank) },
    { k: 'Mail', key: 'mail', f: r => N(r.mail) }, { k: 'On AH', key: 'ah', f: r => N(r.ah) }, { k: 'Total', key: 'total', f: r => N(r.total) },
    { k: 'Unit value', w: '1.2fr', key: 'unit', f: r => M(r.unit) }, { k: 'Value', w: '1.2fr', key: 'value', f: r => M(r.value) },
  ], rows.sort((a, b) => (b.value || 0) - (a.value || 0)), { click: r => showHistory(r.id) });
  view.append(el('<div class="foot">Every character on this auction house, as of its last login (bank: last visit, mail: last mailbox). Valued at usual price (TSM market first), else the lowest listing, else vendor price.</div>'));
};

V.history = view => {
  const id = UI.hist, days = UI.histDays || 7;
  view.append(Bar(`<input type="search" id="hq" list="hnames" placeholder="Item name, Enter" style="width:260px"><datalist id="hnames"></datalist>
    <span class="title">${id ? NameH(id) : '<span class="dim">Type a name, or right click an item anywhere.</span>'}</span><span class="grow"></span>${Btns([[7, '7 days'], [30, '30 days']], days, 'hd')}`));
  view.querySelectorAll('[data-hd]').forEach(b => b.onclick = () => { UI.histDays = +b.dataset.hd; save(); render(); });
  const hq = view.querySelector('#hq');
  hq.oninput = () => {
    const q = hq.value.toLowerCase(); if (q.length < 2) return;
    view.querySelector('#hnames').innerHTML = ents(A.items).filter(([, it]) => it.n && it.n.toLowerCase().includes(q)).slice(0, 30).map(([, it]) => `<option value="${esc(it.n)}">`).join('');
  };
  hq.onkeydown = e => {
    if (e.key !== 'Enter') return;
    const q = hq.value.toLowerCase(); let best = null;
    for (const [i, it] of ents(A.items)) {
      const n = (it.n || '').toLowerCase();
      if (n === q) { best = +i; break; }
      if (n.includes(q) && latest.has(+i) && (!best || n.length < Name(best).length)) best = +i;
    }
    if (best) showHistory(best);
  };
  if (!id) return;
  const { pts, st } = PriceHistory(id, days), cur = Current(id);
  view.append(Boxes([['Now', M(cur.tiers[0] && cur.tiers[0][0]), cur.src ? cur.src + ' ' + Ago(cur.t) : ''], ['Low', M(st.low)], ['High', M(st.high)],
    ['Median', M(st.median), st.n + ' scans'], ['Trend', st.trend != null ? Col(-st.trend, (st.trend > 0 ? '+' : '') + Math.round(st.trend * 100) + '%') : '<span class="dim">need 6+ scans</span>']]));
  const n = days === 7 ? 42 : 30, span = days * DAY / n, slices = [];
  for (const [t, v] of pts) { const i = n - 1 - Math.floor((now() - t) / span); if (i >= 0 && i < n) slices[i] = Math.min(slices[i] ?? Infinity, v); }
  const hs = HourStats(pts);
  view.append(el(`<div class="split"><div>
    <div class="bar"><span class="title">Lowest price, last ${days} days</span><span class="note">one bar per ${days === 7 ? '4 hours' : 'day'}</span></div>${bars(slices, n, st.low, st.high, 170)}
    <div class="bar"><span class="title">By hour of day</span><span class="note">${hs.cheap != null ? `cheapest around ${String(hs.cheap).padStart(2, '0')}:00, dearest around ${String(hs.dear).padStart(2, '0')}:00 (your clock)` : 'no scans yet'}</span></div>${bars(hs.hours, 24, hs.lo, hs.hi, 80, true)}
    <div class="foot">TSM market ${M(TSM('market', id))}, min buyout ${M(TSM('min_buyout', id))}, region average ${M(TSM('region_market', id))}, sold per day ${GonePerDay(id) != null ? GonePerDay(id).toFixed(1) : '-'}, vendor ${M(SellPrice(id))}.</div>
    </div><div id="ladder"></div></div>`));
  const ll = latest.get(id), lad = ll ? tiersOf(ll) : cur.tiers; // the newest real ladder, even when TSM's price is newer
  const ms = MarketSales(id, 10);
  const host = view.querySelector('#ladder');
  host.append(Bar(`<span class="title">Listings</span><span class="note">${ll ? Src(ll.src, ll.t) : Src(cur.src, cur.t)}</span>`));
  let run = 0;
  Table(host, 'ladder', [{ k: 'Unit price', w: '1.2fr', a: '', f: r => M(r.p) + (r.own ? ' <span class="warn">(yours ' + r.own + ')</span>' : '') }, { k: 'Qty', f: r => isFinite(r.q) ? r.q : '?' }, { k: 'Running total', w: '1.2fr', f: r => isFinite(r.cum) ? M(r.cum) : '' }],
    lad.map(t => (run += t[0] * t[1], { p: t[0], q: t[1], own: t[2], cum: run })), {});
  host.append(Bar(`<span class="title">Recent sales</span><span class="note">estimated from scan differences</span>`));
  Table(host, 'sales', [{ k: 'When', a: '', f: r => Ago(r.t) }, { k: 'Unit price', f: r => M(r.p) }, { k: 'Units', f: r => r.q }], ms ? ms.list : [], { fixed: true, height: 150, empty: 'No sales seen between scans.' });
};
function bars(values, n, lo, hi, h, hours) {
  const W = 600, w = W / n;
  let out = '';
  for (let i = 0; i < n; i++) {
    const v = values[i]; if (v == null || !isFinite(v)) continue;
    const bh = 4 + (hi > lo ? (v - lo) / (hi - lo) : 0.5) * (h - 8);
    out += `<rect x="${i * w + 1}" y="${h - bh}" width="${Math.max(1, w - 2)}" height="${bh}"><title>${hours ? String(i).padStart(2, '0') + ':00 ' : ''}${(v / 10000).toFixed(4)}g</title></rect>`;
  }
  const labels = hours ? [0, 6, 12, 18].map(hr => `<text x="${hr * w + 2}" y="${h + 12}">${String(hr).padStart(2, '0')}:00</text>`).join('') : '';
  return `<svg class="chart" viewBox="0 0 ${W} ${h + (hours ? 16 : 0)}" preserveAspectRatio="none" style="width:100%;height:${h + (hours ? 16 : 0)}px">${out}${labels}</svg>`;
}

V.finds = view => {
  const rows = VendorFlips(), sum = rows.reduce((a, r) => a + r.profit, 0);
  view.append(Bar(`<span class="title">Vendor flips</span><span class="note">listings below what a vendor pays: ${rows.length}, ${M(sum)} if you buy them all</span>`));
  Table(view, 'finds', [
    { k: 'Item', w: '2.6fr', key: 'name', a: '', f: r => NameH(r.id) }, { k: 'Lowest ask', w: '1.1fr', key: 'now', f: r => M(r.now) },
    { k: 'Vendor pays', w: '1.1fr', key: 'vendor', f: r => M(r.vendor) }, { k: 'Units', key: 'n', f: r => N(r.n) },
    { k: 'Cost', w: '1.1fr', key: 'cost', f: r => M(r.cost) }, { k: 'Profit', w: '1.1fr', key: 'profit', f: r => `<span class="good">${M(r.profit)}</span>` },
    { k: 'Seen', w: '1fr', key: 'seen', a: 'c', f: r => Src(r.src, r.seen) },
  ], rows.sort((a, b) => b.profit - a.profit), { click: r => showHistory(r.id) });
  view.append(el('<div class="foot">Listings priced below what a vendor pays for the item, from the latest scans. Buy by hand and sell to any vendor.</div>'));
};

const CD = [[0, 'Cooldowns: skip'], [86400, 'Cooldowns: 1 day'], [3 * 86400, 'Cooldowns: 3 days'], [7 * 86400, 'Cooldowns: 1 week']];
V.skillup = view => {
  const sk = curSkill(); if (!sk) return;
  const prof = RECIPES()[sk].name, s = ((A.chars[me] || {}).skills || {})[prof];
  const rank = Math.max(1, s ? s.r : 1); let cap = s ? s.m : 300; if (cap <= rank) cap = 300;
  let target = Math.min(UI.skillTarget || cap, 300); if (target <= rank) target = Math.min(300, cap > rank ? cap : 300);
  const cd = UI.cd || 0;
  const { plan, mats, recipes } = SkillPlan(sk, rank, target, UI.knownOnly, cd || null);
  const reach = plan.length ? plan[plan.length - 1].to : rank;
  view.append(Boxes([['Skill', `${prof} ${rank}`, 'cap ' + cap], ['Materials', M(mats)], ['Recipes to learn', M(recipes)], ['Total', M(mats + recipes)]]));
  view.append(Bar(`${ProfBar()}<span class="title">Skill Up</span><span class="note">${esc(me || '')} ${rank} to ${reach}${reach < target ? ` (no priced recipe past ${reach}; scan its materials)` : ''}</span><span class="grow"></span>
    ${Chk('knownOnly', 'Known only')}<select id="cd">${CD.map(([v, l]) => `<option value="${v}" ${v === cd ? 'selected' : ''}>${l}</option>`).join('')}</select>
    ${Btns([[75, 'to 75'], [150, 'to 150'], [225, 'to 225'], [300, 'to 300']], UI.skillTarget || 0, 'tg')}`));
  wireSkill(view); wire(view);
  view.querySelector('#cd').onchange = e => { UI.cd = +e.target.value; save(); render(); };
  view.querySelectorAll('[data-tg]').forEach(b => b.onclick = () => { UI.skillTarget = +b.dataset.tg; save(); render(); });
  const open = new Set(UI.skillOpen || []);
  const CdT = x => x < 3600 ? Math.floor(x / 60) + 'm' : x < 2 * DAY ? Math.round(x / 3600) + 'h' : (x / DAY).toFixed(1) + 'd';
  for (const e of plan) e.waitT = e.cd ? (Math.ceil(e.crafts) - 1) * e.cd : 0;
  Table(view, 'skillup', [
    { k: 'Craft', w: '2.4fr', key: 'name', a: '', f: r => r.mat ? NameH(r.id) : r.pin ? `<span class="blue">Recipe from</span> ${VendorWhere(r.pin)}` : `<span class="warn">${open.has(r.spell) ? '−' : '+'}</span> ${NameH(r.id, r.name)}` },
    { k: 'Skill', w: '.7fr', key: 'from', a: 'c', f: r => r.mat || r.pin ? '' : `${r.from}-${r.to}` },
    { k: 'Crafts', w: '.6fr', key: 'crafts', f: r => r.mat ? N(r.need) : r.pin ? '' : Math.ceil(r.crafts) },
    { k: 'Chance', w: '.7fr', key: 'chance', f: r => r.mat || r.pin ? '' : r.chanceEnd && Math.round(r.chanceEnd * 100) !== Math.round(r.chance * 100) ? `${Math.round(r.chance * 100)}-${Pct(r.chanceEnd)}` : Pct(r.chance) },
    { k: 'Mats each', w: '1fr', key: 'each', f: r => r.mat ? M(r.need ? r.cost / r.need : null) : r.pin ? '' : M(r.each) },
    { k: 'Step cost', w: '1fr', key: 'cost', f: r => r.pin ? '' : M(r.cost) },
    { k: 'Recipe from', w: '1.8fr', a: '', f: r => r.mat ? (r.vendor ? '<span class="blue">vendor</span>' : r.src === 'TSM' ? 'AH (TSM price)' : 'AH') : r.pin ? '' : r.how === 'known' ? '<span class="good">known</span>' : r.how === 'trainer' ? 'trainer' : r.how === 'vendor' ? '<span class="blue">vendor</span> ' + (VendorWhere(RecipeVendor(r.vendors)) || esc(r.npc || '')) : '<span class="warn">AH</span>' },
    { k: 'Recipe cost', w: '1fr', key: 'acquire', f: r => r.pin ? M(r.price) : r.acquire > 0 ? M(r.acquire) : '' },
    { k: 'Learn', w: '.5fr', key: 'learn', f: r => r.mat || r.pin ? '' : r.learn },
    { k: 'Wait', w: '.5fr', key: 'waitT', f: r => r.cd ? `<span class="orange">${r.waitT > 0 ? CdT(r.waitT) : 'cd'}</span>` : '' },
  ], plan, {
    keep: true, empty: 'No plan: this character is at the target, or no recipe here is priced yet.',
    children: e => {
      if (!open.has(e.spell)) return [];
      const n = Math.ceil(e.crafts);
      const out = (e.mats || []).map(m => { const need = m.qty * n; return { id: m.id, mat: true, need, cost: UnitCost(m.id, need).total, vendor: m.vendor, src: m.src }; });
      const v = e.how === 'vendor' && RecipeVendor(e.vendors);
      if (v) out.push({ pin: v, price: e.acquire });
      return out;
    },
    click: r => { if (r.mat) return showHistory(r.id); if (r.pin) return; open.has(r.spell) ? open.delete(r.spell) : open.add(r.spell); UI.skillOpen = [...open]; save(); render(); },
  });
  view.append(el('<div class="foot">Cheapest expected cost per skill point at current prices. Trainer and vendor recipes always count; drop recipes only when listed on the AH. Click a step for its materials and the recipe vendor.</div>'));
};

V.raid = view => {
  const rows = RaidRows(), qty = UI.raidQty || 5, open = new Set(UI.raidOpen || []);
  const prof = rows.filter(e => e.profit > 0), best = prof.sort((a, b) => b.profit - a.profit)[0];
  view.append(Boxes([['Profitable crafts', prof.length], ['Best craft', best ? M(best.profit) : '-', best ? esc(best.name) : ''],
    ['Buy now', rows.filter(e => e.flip === 'Buy').length], ['Sell now', rows.filter(e => e.flip === 'Sell').length]]));
  view.append(Bar(`<span class="title">Raid consumables</span><span class="note">${rows.length} items: craft flips and timed flips</span><span class="grow"></span>${Btns([[1, 'x1'], [5, 'x5'], [10, 'x10'], [20, 'x20']], qty, 'rq')}`));
  view.querySelectorAll('[data-rq]').forEach(b => b.onclick = () => { UI.raidQty = +b.dataset.rq; save(); render(); });
  const Hr = h => h == null ? N() : String(h).padStart(2, '0') + ':00';
  const FL = { Buy: 'good', Sell: 'warn', Hold: 'dim' };
  Table(view, 'raid', [
    { k: 'Item', w: '2.2fr', key: 'name', a: '', f: r => r.mat ? NameH(r.id) + ` <span class="dim">x${r.need}</span>` : r.pin ? `<span class="blue">Recipe:</span> ${VendorWhere(r.pin)}` : `${r.mats || r.vendors ? `<span class="warn">${open.has(r.id) ? '−' : '+'}</span>` : '&nbsp;&nbsp;'} ${NameH(r.id)}` },
    { k: 'Type', w: '.6fr', key: 'cat', a: '', f: r => r.cat || '' },
    { k: 'Craft cost', key: 'cost', f: r => r.pin ? M(r.price) : M(r.cost) }, { k: 'Sells for', key: 'sale', f: r => r.mat ? (r.vendor ? '<span class="blue">vendor</span>' : r.src === 'TSM' ? 'AH (TSM)' : 'AH') : M(r.sale) },
    { k: 'Craft profit', key: 'profit', f: r => r.profit != null ? Col(r.profit, M(r.profit)) : r.mat || r.pin ? '' : N() },
    { k: 'Now', key: 'now', f: r => M(r.now) }, { k: 'Usual', key: 'usual', f: r => M(r.usual) },
    { k: 'vs', w: '.6fr', key: 'vs', f: r => r.vs != null ? Col(-r.vs, (r.vs > 0 ? '+' : '') + Math.round(r.vs * 100) + '%') : r.mat || r.pin ? '' : N() },
    { k: 'Buy hr', w: '.6fr', key: 'buyhr', f: r => r.mat || r.pin ? '' : Hr(r.buyhr) }, { k: 'Sell hr', w: '.6fr', key: 'sellhr', f: r => r.mat || r.pin ? '' : Hr(r.sellhr) },
    { k: 'Sold/d', w: '.6fr', key: 'sold', f: r => r.sold != null ? r.sold.toFixed(1) : r.mat || r.pin ? '' : N() },
    { k: 'Flip', w: '.5fr', key: 'flip', a: 'c', f: r => r.flip ? `<span class="${FL[r.flip]}">${r.flip}</span>` : '' },
  ], rows, {
    keep: true,
    children: e => {
      if (!open.has(e.id)) return [];
      const out = (e.mats || []).map(m => { const need = m.qty * qty; return { id: m.id, mat: true, need, cost: UnitCost(m.id, need).total, vendor: m.vendor, src: m.src }; });
      const v = RecipeVendor(e.vendors); if (v) out.push({ pin: v, price: e.recipeCost });
      return out;
    },
    click: r => { if (r.mat) return showHistory(r.id); if (r.pin || !(r.mats || r.vendors)) return; open.has(r.id) ? open.delete(r.id) : open.add(r.id); UI.raidOpen = [...open]; save(); render(); },
  });
  view.append(el('<div class="foot">Craft flip: materials now vs the post price after the 5% cut. Timed flip: Buy when the lowest ask is 15%+ under the 7-day median, Sell when 15%+ over; hours are the cheapest and dearest hour of day in your scans.</div>'));
};

V.plan = view => {
  const p = A.plan;
  if (!p) { view.append(el('<div class="empty">No plan imported. In game: /ax import.</div>')); return; }
  view.append(Bar(`<span class="title">Plan</span><span class="note">imported ${Ago(p.t)} · ${vals(p.list).length} entries</span><span class="grow"></span><button class="btn" id="copy">Copy plan string</button>`));
  view.append(el(`<textarea class="plan" readonly>${esc(p.raw)}</textarea>`));
  view.querySelector('#copy').onclick = () => navigator.clipboard.writeText(p.raw);
  const A2 = { B: '<span class="good">Buy</span>', S: '<span class="warn">Sell</span>', W: '<span class="dim">Watch</span>' };
  const rows = vals(p.list).map(e => {
    const cur = Current(e.id), mn = cur.tiers[0] && cur.tiers[0][0];
    const r = { ...e, name: Name(e.id), now: mn, src: cur.src, seen: cur.t };
    if (e.a === 'B' && cur.src !== 'TSM') { // TSM gives a price, not a ladder
      r.avail = r.availCost = 0;
      for (const [u, q] of cur.tiers) { if (u > e.p) break; r.avail += q; r.availCost += u * q; }
    }
    return r;
  });
  Table(view, 'plan', [
    { k: 'Action', w: '.6fr', key: 'a', a: 'c', f: r => A2[r.a] }, { k: 'Item', w: '2.4fr', key: 'name', a: '', f: r => NameH(r.id) },
    { k: 'Price', key: 'p', f: r => r.p ? M(r.p) : '' }, { k: 'Qty', w: '.5fr', key: 'q', f: r => N(r.q) },
    { k: 'Lowest now', key: 'now', f: r => M(r.now) }, { k: 'Source', a: 'c', f: r => Src(r.src, r.seen) },
    { k: 'At or under price', key: 'avail', f: r => r.a !== 'B' ? '' : r.avail == null ? '<span class="dim">no ladder</span>' : r.avail ? `${r.avail} for ${M(r.availCost)}` : N() },
  ], rows, { click: r => showHistory(r.id) });
  view.append(el('<div class="foot">Plans are advice only. Buy by hand in the game: one purchase per item.</div>'));
};

// ---------------------------------------------------------------------------
function setChar(key) { me = key; UI.char = key; save(); memo = { mins: memo.mins }; render(); }
function header() {
  const sel = $('#char');
  sel.innerHTML = HouseChars().map(({ key }) => `<option ${key === me ? 'selected' : ''}>${esc(key)}</option>`).join('');
  sel.onchange = () => setChar(sel.value);
  const lf = [...scans].reverse().find(s => s.kind === 'full');
  $('#fresh').innerHTML = `House <b>${esc(house || '?')}</b> · full scan <b>${lf ? Ago(lf.t) : 'never'}</b> · TSM <b>${D.tsm ? Ago(D.tsm.realmAt) : 'not found'}</b> · BootyBay <b>${D.bbb ? Ago(D.bbb.at) : 'not found'}</b> · saved <b>${Ago(D.svAt)}</b>`;
  $('#fresh').title = D.sv;
  $('#gold').innerHTML = M(HouseChars().reduce((a, e) => a + (e.c.gold || 0), 0));
  $('#tabs').innerHTML = TABS.map(([k, l]) => `<button class="${k === UI.tab ? 'on' : ''}" data-tab="${k}">${l}</button>`).join('');
}
$('#tabs').onclick = e => { const k = e.target.dataset.tab; if (k) { UI.tab = k; save(); render(); } };

function render() {
  if (!D) return;
  header();
  const view = $('#view');
  view.innerHTML = '';
  try { (V[UI.tab] || V.ah)(view); }
  catch (err) { console.error(err); view.innerHTML = `<div class="err">This tab failed to draw: ${esc(err.stack || err)}</div>`; }
}

let stamp = '';
async function refresh() {
  try {
    const st = await (await fetch('/stamp')).text();
    if (st === stamp) return;
    if (!IT.loaded) { const j = await (await fetch('/items.json')).json(); IT = j.items; SUBS = j.subs; IT.loaded = true; }
    const res = await fetch('/data.json');
    if (!res.ok) throw new Error(await res.text());
    build(await res.json());
    stamp = st;
    render();
    // first run: say once which optional price sources weren't found
    const miss = [!D.tsm && 'TradeSkillMaster (with its desktop app, for TSM realm and region prices)', !D.bbb && 'BootyBay Broker (for its full auction house scans)'].filter(Boolean);
    if (miss.length && !UI.depsNoticed) { UI.depsNoticed = true; save(); setTimeout(() => alert('AuctionX works without these, but they were not found and give better prices:\n\n' + miss.join('\n'))); }
  } catch (err) {
    if (!D) $('#view').innerHTML = `<div class="err">${esc(err.message || err)}</div>`;
  }
}
refresh();
setInterval(refresh, 5000); // WoW writes SavedVariables on /reload and logout
setInterval(() => { if (D && !document.querySelector('input:focus')) header(); }, 60000);
