// Collects the Wowhead WoW Forever data gen_sources.py needs. Wowhead's CDN answers 403 to
// scripts on /forever/, so this runs in a browser tab on https://www.wowhead.com/forever/ :
// paste it into the console, then
//   copy(await AXF.lists())   -> save as tools/forever_lists.json (17 list pages, ~25 s)
//   await AXF.crawl()         -> every recipe item page, then its vendors' NPC pages (~1 h, 1.2 s apart;
//                                progress survives a reload in localStorage, so just run it again)
//   copy(await AXF.dump())    -> save as tools/forever_crawl.json
window.AXF = (() => {
  const STORE = 'AXF_out';
  const out = JSON.parse(localStorage.getItem(STORE) || '{}');
  const save = () => localStorage.setItem(STORE, JSON.stringify(out));
  const sleep = ms => new Promise(r => setTimeout(r, ms));
  const unquote = s => JSON.parse(s.replace(/([{,])([A-Za-z_]\w*):/g, '$1"$2":'));

  // the JSON array starting at html[i] (string-aware bracket match)
  function arrayAt(h, i) {
    let depth = 0, str = false;
    for (let j = i; j < h.length; j++) {
      const c = h[j];
      if (str) { if (c === '\\') j++; else if (c === '"') str = false; continue; }
      if (c === '"') str = true;
      else if (c === '[') depth++;
      else if (c === ']' && --depth === 0) return h.slice(i, j + 1);
    }
  }
  function tab(h, id) {
    const i = h.indexOf("id: '" + id + "'");
    if (i < 0) return [];
    const d = h.indexOf('data:', i);
    const a = arrayAt(h, h.indexOf('[', d));
    try { return JSON.parse(a); } catch (e) { return unquote(a); }
  }
  const listvar = (h, v) => { const m = h.match(new RegExp('var ' + v + ' = (\\[.*?\\]);\\n', 's')); return m ? unquote(m[1]) : []; };
  // names Wowhead ships with a page: type 3 = items, 17 = currencies
  function gathered(h, type) {
    const names = {};
    for (const m of h.matchAll(new RegExp('WH\\.Gatherer\\.addData\\(' + type + ', \\d+, (\\{.*?\\})\\);', 'g'))) {
      try { for (const [id, v] of Object.entries(JSON.parse(m[1]))) names[id] = v.name_enus; } catch (e) { }
    }
    return names;
  }

  const parse = {
    spells: h => listvar(h, 'listviewspells').map(s => [s.id, s.name, s.skill && s.skill[0], s.learnedat || 0, s.colors || null, s.source || [], s.trainingcost || 0]),
    items: h => listvar(h, 'listviewitems').map(s => [s.id, s.name, s.skill || 0, s.source || []]),
    // t: spells taught, s: sold by [npc, name, react, cost [[copper, [[currency, n]], [[item, n]]]], stock],
    // d: top 8 drops [npc, name, react], nd: number of droppers, f: fished-in zones, q: quests rewarding it,
    // o: containers (objects), c / i: names of currencies / items paid
    item: h => {
      const drop = tab(h, 'dropped-by').sort((a, b) => (b.count || 0) - (a.count || 0));
      const sold = tab(h, 'sold-by');
      const cur = gathered(h, 17), items = gathered(h, 3), c = {}, i = {};
      for (const n of sold) for (const k of n.cost || []) {
        for (const [id] of k[1] || []) c[id] = cur[id];
        for (const [id] of k[2] || []) i[id] = items[id];
      }
      return {
        t: tab(h, 'teaches-recipe').map(s => s.id),
        s: sold.map(n => [n.id, n.name, n.react || null, n.cost || null, n.stock]),
        d: drop.slice(0, 8).map(n => [n.id, n.name, n.react || null]), nd: drop.length,
        f: tab(h, 'fished-in').map(z => z.name),
        q: tab(h, 'reward-from-q').map(q => q.id),
        o: [...new Set(tab(h, 'contained-in-object').map(o => o.name))].slice(0, 4),
        c, i,
      };
    },
    spell: h => ({ items: tab(h, 'taught-by-item').map(i => [i.id, i.source || []]), npcs: tab(h, 'taught-by-npc').map(n => [n.id, n.tag || '']) }),
    npc: (h, id) => {
      const info = h.match(new RegExp('\\$\\.extend\\(g_npcs\\[' + id + '\\], (\\{.*?\\})\\);'));
      const i = info ? JSON.parse(info[1]) : {};
      const m = h.match(/var g_mapperData = (\{.*?\});\n/);
      let spot = null;
      if (m) for (const zone of Object.values(JSON.parse(m[1]))) {
        for (const z of zone) if (z.coords && z.coords.length) { spot = [z.uiMapId, z.uiMapName, z.coords[0][0], z.coords[0][1]]; break; }
        if (spot) break;
      }
      return [i.name || '?', (i.react || [null, null]).slice(0, 2), spot];
    },
  };

  let progress = { done: 0, total: 0, errors: [] };
  async function run(keys) {
    progress = { done: 0, total: keys.length, errors: [] };
    for (const k of keys) {
      if (!(k in out)) {
        for (let attempt = 0; ; attempt++) {
          const r = await fetch('/forever/' + k);
          if (r.status === 200) {
            const h = await r.text();
            const [kind, id] = k.startsWith('spells/') ? ['spells'] : k.startsWith('items=') ? ['items'] : k.split('=');
            try { out[k] = parse[kind](h, id); } catch (e) { progress.errors.push(k + ': ' + e); }
            break;
          }
          if (r.status === 404) { out[k] = null; break; }
          if (attempt >= 3) { progress.errors.push(k + ': HTTP ' + r.status); break; }
          await sleep(30000 * (attempt + 1)); // throttled: back off
        }
        if (k.startsWith('item=') || k.startsWith('npc=')) save();
        await sleep(1200); // be polite: >1.2 s between requests
      }
      progress.done++;
    }
    return progress;
  }
  // the profession spell lists and recipe item lists, in the shape gen_sources.py reads
  const SPELLS = ['professions/alchemy', 'professions/blacksmithing', 'professions/enchanting', 'professions/engineering',
    'professions/leatherworking', 'professions/tailoring', 'professions/mining', 'secondary-skills/cooking',
    'secondary-skills/first-aid'].map(p => 'spells/' + p);
  const ITEMS = { 'items=9.1': 165, 'items=9.2': 197, 'items=9.3': 202, 'items=9.4': 164, 'items=9.5': 185,
    'items=9.6': 171, 'items=9.7': 129, 'items=9.8': 333 };
  async function lists() {
    await run([...SPELLS, ...Object.keys(ITEMS)]);
    const byName = {}, spells = [], seen = new Set();
    for (const k of SPELLS) for (const s of out[k]) if (s[4]) {
      byName[s[2] + '|' + s[1]] = s[0];
      if (!seen.has(s[0])) { seen.add(s[0]); spells.push([s[0], s[2], s[3], s[4], s[5], s[6]]); }
    }
    const items = [];
    for (const k in ITEMS) for (const it of out[k]) {
      const sid = byName[ITEMS[k] + '|' + it[1].replace(/^[\w ]+: /, '')];
      items.push(sid ? [it[0], ITEMS[k], sid, it[2], it[3]] : [it[0], ITEMS[k], 0, it[2], it[3], it[1]]);
    }
    return JSON.stringify({ spells, items });
  }
  // every recipe item page, then the NPC page of every vendor found on them
  async function crawl() {
    await run(Object.keys(ITEMS));
    await run(Object.keys(ITEMS).flatMap(k => out[k].map(it => 'item=' + it[0])));
    const npcs = new Set();
    for (const k in out) if (k.startsWith('item=') && out[k]) for (const n of out[k].s) npcs.add('npc=' + n[0]);
    await run([...npcs]);
    return progress;
  }
  const dump = () => JSON.stringify(Object.fromEntries(Object.entries(out).filter(([k]) => /^(item|npc)=/.test(k))));
  // the slow crawl: one page at a time, 45-120 s apart, a 15-30 min break every 50 pages, each page saved
  // to localStorage as it lands; AXF.take() hands over the pages not yet copied to tools/forever_crawl.json.
  // A 403/405 or a verification page is never worked around: wait 60 min, try that page once, then 3 h, then stop.
  //   AXF.slow(<keys from forever_lists.json, vendor recipes first>, <keys already in forever_crawl.json>)
  const rand = (a, b) => (a + Math.random() * (b - a)) * 1000;
  // a real page is titled '... - WoW Forever'; anything else (a check page) counts as blocked
  const isPage = h => /<title>[^<]*WoW Forever<\/title>/.test(h) && !/<title>[^<]*(Verification|captcha|Just a moment)/i.test(h);
  const st = JSON.parse(localStorage.getItem('AXF_status') || '{"pages":0,"log":[],"synced":[]}');
  const note = o => { Object.assign(st, o, { at: new Date().toISOString() }); st.log.push([st.at, o.state, o.key || '', o.http || '']); localStorage.setItem('AXF_status', JSON.stringify(st)); };
  async function fetchPage(k) {  // -> [data] or 'blocked'
    for (const wait of [0, 60, 180]) {
      if (wait) { note({ state: 'paused', key: k, minutes: wait }); await sleep(wait * 60000); }
      const r = await fetch('/forever/' + k);
      if (r.status === 404) return [null];
      const h = r.status === 200 ? await r.text() : '';
      if (r.status === 200 && isPage(h)) {
        const [kind, id] = k.split('=');
        try { return [parse[kind](h, id)]; } catch (e) { note({ state: 'error', key: k, http: String(e) }); return [undefined]; }
      }
      note({ state: 'blocked', key: k, http: r.status });
    }
    return 'blocked';
  }
  async function slowRun(keys) {
    for (const k of keys) {
      if (k in out) continue;
      if (st.pages && st.pages % 50 === 0 && st.state !== 'break') { note({ state: 'break' }); await sleep(rand(900, 1800)); }
      const got = await fetchPage(k);
      if (got === 'blocked') return false;
      if (got[0] !== undefined) { out[k] = got[0]; save(); }
      st.pages++; st.state = 'running'; st.key = k; localStorage.setItem('AXF_status', JSON.stringify(st));
      await sleep(rand(45, 120));
    }
    return true;
  }
  async function slow(keys, onDisk) {
    st.synced = [...new Set([...st.synced, ...onDisk])];
    const ok = await slowRun(keys);
    const npcs = new Set();
    for (const k in out) if (k.startsWith('item=') && out[k]) for (const n of out[k].s) npcs.add('npc=' + n[0]);
    note({ state: ok && await slowRun([...npcs]) ? 'finished' : 'stopped' });
  }
  async function take() {
    const synced = new Set(st.synced);
    const data = Object.fromEntries(Object.entries(out).filter(([k]) => /^(item|npc)=/.test(k) && !synced.has(k)));
    const text = JSON.stringify(data);
    const sha = [...new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text)))].map(b => b.toString(16).padStart(2, '0')).join('');
    return { text, sha, n: Object.keys(data).length };
  }
  const ack = keys => { st.synced.push(...keys); localStorage.setItem('AXF_status', JSON.stringify(st)); };
  return { out, run, lists, crawl, slow, take, ack, status: () => st, dump, progress: () => progress, parse };
})();
