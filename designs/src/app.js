// Shared pieces (captions, detail panels) and the shell that switches between designs.
'use strict';

const esc = s => String(s).replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));

// His words, one sentence at a time, each word lighting as he says it. Yours appear as you speak.
class Caption {
  constructor(el, dir) { this.el = el; this.dir = dir; this.key = ''; el.innerHTML = '<p class="you"></p><p class="him"></p>'; this.you = el.firstChild; this.him = el.lastChild; }
  clear() { this.key = ''; this.spans = null; this.you.textContent = this.him.textContent = ''; }
  update() {
    const d = this.dir; const asking = d.mode === 'listening' || d.mode === 'thinking';
    if (asking) { const n = Math.min(d.asked.length, Math.floor((d.since() - .25) / .035)), s = d.mode === 'thinking' ? d.asked : d.asked.slice(0, Math.max(0, n)); if (this.you.textContent !== s) this.you.textContent = s; this.key = ''; }
    this.el.dataset.mode = d.mode;
    if (d.mode === 'speaking' && d.words.length) {
      let a = 0, sent = 0; const W = d.words, cur = Math.max(0, d.word); for (let i = 0; i < W.length; i++) if (/[.?]$/.test(W[i].w)) { if (cur <= i) { const k = d.line + d.run + ':' + sent; if (this.key !== k) { this.key = k; this.from = a; this.him.innerHTML = W.slice(a, i + 1).map(x => `<span>${esc(x.w)}</span>`).join(' '); this.spans = [...this.him.children]; } break; } a = i + 1; sent++; }
      if (this.spans) this.spans.forEach((s, i) => s.classList.toggle('on', i + this.from <= d.word));
    }
    const hide = d.mode === 'idle' && d.since() > 1.4; this.el.classList.toggle('out', hide);
  }
}

// The detail each design shows for a repo or a task. Same facts, dressed by each design's own styles.
const Panels = {
  ledger: () => `<h2>${byId.ledger.repo}</h2><p class="lede" data-cue="open">${byId.ledger.task}</p>
    <dl><div data-cue="cause"><dt>Cause</dt><dd>The retry job was running twice</dd></div>
    <div data-cue="fix"><dt>Fix</dt><dd>3 files changed <ins>+${LEDGER_FILES.reduce((a, f) => a + f.add, 0)}</ins> <del>−${LEDGER_FILES.reduce((a, f) => a + f.del, 0)}</del></dd></div>
    <div data-cue="tests"><dt>Tests</dt><dd><span data-tests></span> of ${TESTS.total} passing<i class="bar"><b></b></i></dd></div></dl>`,
  atlas: () => `<h2>${byId.atlas.repo}</h2><p class="lede" data-lede>Wants to run a database migration</p>
    <dl><div data-cue="column"><dt>Change</dt><dd>Adds <code>${MIGRATION.column}</code> to <code>${MIGRATION.table}</code></dd></div>
    <div data-cue="undo"><dt>Undo</dt><dd>Yes, the column can be dropped again</dd></div></dl>
    <div class="acts" data-cue="ask"><button class="yes" data-ask="go">Approve</button><span class="or">or say “go ahead”</span></div>`,
  sync(el, d, tests) {
    const past = d.mode === 'idle' || d.line === 'go' || d.line === 'done';
    el.querySelectorAll('[data-cue]').forEach(n => { const on = d.has(n.dataset.cue) || past && d.line !== null; n.classList.toggle('on', !!on); });
    const t = el.querySelector('[data-tests]'); if (t) { const s = String(Math.round(tests * TESTS.total)); if (t.textContent !== s) t.textContent = s; el.querySelector('.bar b').style.transform = `scaleX(${tests.toFixed(4)})`; }
    const l = el.querySelector('[data-lede]'); if (l) { const s = d.landed ? 'Migration finished. Checkout tests are passing.' : d.approved ? 'Approved. Running the migration now.' : 'Wants to run a database migration'; if (l.textContent !== s) l.textContent = s; el.classList.toggle('approved', d.approved); const b = el.querySelector('.yes'); b.disabled = d.approved; }
  },
};

const DESIGNS = [
  { key: 'heads', name: 'Heads-up', year: '2008', make: (...a) => new HeadsUp(...a), line: 'You are inside the helmet. Five instruments, one per session, fly to the centre when he mentions them.' },
  { key: 'shop', name: 'Workshop', year: '2010', make: (...a) => new Workshop(...a), line: 'Your repo is a machine on the bench. Spin it, watch the changed parts slide out, and fit the new one when you approve.' },
  { key: 'mind', name: 'Mind', year: '2015', make: (...a) => new Mind(...a), line: 'You see Jarvis himself: a gold sphere of circuitry that turns to face whatever he is thinking about.' },
  { key: 'glass', name: 'Glass', year: '2026', make: (...a) => new Glass(...a), line: 'He lives in the notch above your real work, opens when you speak, and tucks himself away again.' },
];

const app = {
  calm: matchMedia('(prefers-reduced-motion: reduce)').matches, ptr: { x: 0, y: 0, px: 0, py: 0 }, scenes: {}, i: -1, started: false,
  init() {
    this.stage = document.getElementById('stage'); this.canvas = document.getElementById('gl'); this.dir = new Director(); this.dir.app = this;
    try { this.e = new Engine(this.canvas); } catch (err) { document.getElementById('intro').innerHTML = `<div class="fail"><h1>This preview needs WebGL2</h1><p>${esc(err.message)}</p></div>`; return; }
    this.dir.on = (k, v) => { if (k === 'mode' || k === 'end') this.chrome(); const s = this.scenes[this.i]; if (s && s.on_) s.on_(k, v); };
    this.tabs = document.getElementById('tabs'); this.tabs.innerHTML = DESIGNS.map((d, i) => `<button data-i="${i}" title="Press ${i + 1}"><kbd>${i + 1}</kbd>${d.name}</button>`).join('');
    this.tabs.onclick = ev => { const b = ev.target.closest('button'); if (b) this.show(+b.dataset.i); };
    this.say = document.getElementById('say'); this.say.innerHTML = ORDER.map(k => `<button data-k="${k}">${LINES[k].ask}</button>`).join(''); this.say.onclick = ev => { const b = ev.target.closest('button'); if (b) this.ask(b.dataset.k); };
    const vs = document.getElementById('voice'), names = window.CLIPS ? Object.keys(window.CLIPS) : []; vs.innerHTML = names.map(n => `<option value="${n}">${esc(window.CLIPS[n].label || n)}</option>`).join('') || '<option>Silent preview</option>'; vs.onchange = () => { vs.blur(); clearTimeout(this.hi); this.dir.voice = vs.value; const k = this.dir.line && this.dir.mode !== 'idle' ? this.dir.line : 'greet'; if (k === 'greet') this.dir.approved = this.dir.landed = false; this.dir.play(k); };   // blur, or the keys stay with the menu
    if (names.length) this.dir.voice = names[0];
    const mu = document.getElementById('mute'); mu.onclick = () => { this.dir.mute(!this.dir.muted); mu.setAttribute('aria-pressed', this.dir.muted); mu.textContent = this.dir.muted ? 'Sound off' : 'Sound on'; };
    document.getElementById('full').onclick = () => document.fullscreenElement ? document.exitFullscreen() : document.documentElement.requestFullscreen?.().catch(() => {});
    const cards = document.getElementById('cards'); cards.innerHTML = DESIGNS.map((d, i) => `<button data-i="${i}"><span class="shot" style="${window.SHOTS && SHOTS[d.key] ? `background-image:url(${SHOTS[d.key]})` : ''}"></span><b>${d.name}</b><span>${d.line}</span></button>`).join('');
    cards.onclick = ev => { const b = ev.target.closest('button'); if (b) this.start(+b.dataset.i); };
    addEventListener('pointermove', ev => { const r = this.stage.getBoundingClientRect(); this.ptr.px = ev.clientX - r.left; this.ptr.py = ev.clientY - r.top; this.ptr.x = clamp((ev.clientX - r.left) / r.width * 2 - 1, -1, 1); this.ptr.y = clamp((ev.clientY - r.top) / r.height * 2 - 1, -1, 1); });
    addEventListener('keydown', ev => {
      if (ev.metaKey || ev.ctrlKey || ev.altKey || ev.target.closest('select')) return; const k = ev.key.length === 1 ? ev.key.toLowerCase() : ev.key;
      if (k >= '1' && k <= String(DESIGNS.length)) { this.started ? this.show(+k - 1) : this.start(+k - 1); ev.preventDefault(); } else if (!this.started) return;
      else if (k === ' ' && !ev.repeat) { ev.preventDefault(); this.next(); } else if (k === 'Escape') clearTimeout(this.hi), this.dir.stop(), this.dir.setMode('idle'), this.dir.modeAt -= 1.5; else if (k === 'm') mu.click(); else if (k === 'f') document.getElementById('full').click(); else if (k === 'h') document.body.classList.toggle('bare'), this.size();
    });
    addEventListener('resize', () => this.size()); this.size(); this.last = performance.now(); if (!/shot/.test(location.hash)) requestAnimationFrame(t => this.loop(t));
  },
  size() { const r = this.stage.getBoundingClientRect(); this.e.resize(r.width, r.height, Math.min(devicePixelRatio || 1, this.maxDpr || 2)); },
  start(i) { this.started = true; document.body.classList.add('started'); this.dir.audio(); this.show(i, true); },
  show(i, first) {
    if (i === this.i) return; const old = this.scenes[this.i]; if (old) { old.root.hidden = true; old.leave && old.leave(); } this.dir.reset(); this.dir.modeAt -= 10; this.i = i;   // no old caption on the design coming in
    if (!this.scenes[i]) { const root = document.createElement('div'); this.stage.append(root); this.scenes[i] = DESIGNS[i].make(this.e, root, this.dir); }
    const s = this.scenes[i]; s.root.hidden = false; s.cap && s.cap.clear(); s.enter && s.enter(first); document.body.dataset.design = DESIGNS[i].key; [...this.tabs.children].forEach((b, j) => b.setAttribute('aria-pressed', j === i)); this.chrome(); this.dir.blip('boot');
    clearTimeout(this.hi); if (!this.dir.manual) this.hi = setTimeout(() => this.dir.play('greet'), 1500);
  },
  ask(k) { clearTimeout(this.hi); if (k !== 'go') this.dir.approved = this.dir.landed = false; if (k === 'go' && this.dir.approved) return; this.dir.play(k); this.chrome(); },
  next() { const k = this.nextKey(); this.ask(k); },
  nextKey() { const l = this.dir.line; if (!l || l === 'greet' || l === 'done') return 'overview'; const i = ORDER.indexOf(l); return ORDER[Math.min(i + 1, ORDER.length - 1)] === l ? 'overview' : ORDER[i + 1]; },
  chrome() { const n = this.nextKey(); [...this.say.children].forEach(b => { b.classList.toggle('next', b.dataset.k === n && this.dir.mode === 'idle'); b.setAttribute('aria-pressed', b.dataset.k === this.dir.line && this.dir.mode !== 'idle'); }); },
  step(dt, real = dt) { this.e.time = (this.e.time || 0) + dt; this.dir.tick(real); this.scenes[this.i].update(dt, this.ptr); },
  loop(t) {
    requestAnimationFrame(q => this.loop(q)); if (document.hidden) return; const raw = (t - this.last) / 1000; this.last = t; if (this.i < 0) return; const real = Math.min(30, Math.max(.001, raw)), dt = Math.min(.05, real);
    // The story keeps real time even when a frame is late or the tab was hidden.
    this.step(dt, real);
    this.scenes[this.i].render();
    this.slow = lerp(this.slow || .016, Math.min(raw, .05), .02); if (this.slow > .026 && !this.maxDpr) { this.maxDpr = 1.5; this.size(); }   // stay smooth on slower machines
  },
  // For checking the work: jump to an exact moment without sound.
  async seek(i, line, t, opt = {}) {
    this.dir.manual = true; document.getElementById('intro').className = 'now'; document.body.classList.add('started'); this.started = true; this.size(); this.show(i, false); clearTimeout(this.hi); this.ptr.x = opt.x || 0; this.ptr.y = opt.y || 0;
    const run = async s => { for (let k = 0; k < s * 60; k++) { this.step(1 / 60); for (let j = 0; j < 6; j++) await null; } };
    await run(3); if (opt.before) for (const b of opt.before) { this.dir.play(b, { solo: true }); await run(this.dir.length(b) + 3.2); }
    if (line) { this.dir.play(line, { solo: !opt.chain }); await run(t); } this.scenes[this.i].render(); await new Promise(r => setTimeout(r, 420)); this.scenes[this.i].render(); return [this.dir.mode, this.dir.line, this.dir.word];
  },
};
