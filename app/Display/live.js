// The real conversation, in place of the mockup's made-up story.
// The app calls jarvis.receive(json). The page answers through window.webkit.messageHandlers.jarvis,
// or collects what it would have sent in jarvis.sent. Everything that arrives is shown as text only.
'use strict';

const STAY = 8, FADE = .45, FULL_DPR = 2, LOW_DPR = 1.5;
const WORD = { working: 'Working', needsYou: 'Needs you', finished: 'Finished', quiet: 'Quiet', failed: 'Failed' };
const RANK = { needsYou: 0, failed: 1, working: 2, finished: 3, quiet: 4 };
const clock = () => performance.now() / 1000;
const plain = s => ' ' + String(s).toLowerCase().replace(/[^\p{L}\p{N}]+/gu, ' ').trim() + ' ';

// An idea can take minutes to tell. The newest words are the ones to see.
const tail = s => s.length <= 150 ? s : '\u2026 ' + s.slice(-150).replace(/^\S*\s+/, '');

// The letters that fit in one caption: four short lines under him, two in the strip.
const ROOM = { full: 165, small: 92 };

// Who made the answer, when it wasn't he himself.
const source = m => typeof m.by === 'string' && m.by ? m.by.slice(0, 30) : m.claude === true ? 'Claude' : '';

const live = {
  mode: 'idle', words: [], chunks: [0], word: -1, level: 0, bands: new Float32Array(24), asked: '', say: 0, from: '', note: '', doing: '', choices: [],
  small: false, projects: false, question: '', before: '', lead: [], joins: false,
  list: [], slots: [], answer: null, done: null, about: null, held: false, said: '', saidAt: 0, cues: new Set(), loud: [], start: 0, end: 0, mic: 0, micAt: 0,

  byId(id) { return this.list.find(s => s.id === id); },
  shown() { return this.slots.map(id => this.byId(id)).filter(Boolean); },
  hidden() { return Math.max(0, this.list.length - this.slots.length); },
  panel() {
    const p = this.answer; if (!p || this.mode === 'listening' && !this.held || this.mode === 'thinking') return null;
    return p.kind === 'session' && p.session || p.kind === 'approval' && p.approval ? p : null;
  },
  // What stands beside him. The strip has room for nothing but an approval.
  card() { const p = this.panel(); return this.small && p && p.kind !== 'approval' ? null : p; },
  // Whose voice it is now.
  turn() {
    if (this.mode === 'speaking') return 'him';
    return this.mode === 'listening' && !this.held && clock() - this.saidAt < 1.2 ? 'you' : '';
  },
  // The words on show: what came before in the same breath, and this part of the answer.
  page() {
    const cur = Math.max(0, this.word); let c = this.chunks.length - 1; while (c > 0 && this.chunks[c] > cur) c--;
    return { lead: c ? [] : this.lead, from: this.chunks[c] || 0, to: this.chunks[c + 1] ?? this.words.length };
  },
  text() { if (!this.words.length) return ''; const p = this.page(); return [...p.lead, ...this.words.slice(p.from, p.to).map(w => w.text)].join(' '); },
  // The session the panel is about, wherever it sits.
  subject() {
    const p = this.panel(); if (!p) return null;
    if (p.kind === 'session') return p.session.id;
    const same = this.list.filter(s => s.project === p.approval.project || s.id === this.about);
    return (same.find(s => s.id === this.about) || same.find(s => s.state === 'needsYou') || same[0] || {}).id || null;
  },
  focus() { const id = this.subject(); return id ? this.slots.indexOf(id) : -1; },
  // Sessions he has just named, by their place.
  named() {
    if (this.mode !== 'speaking' || this.panel()) return [];
    const said = plain(this.words.slice(0, this.word + 1).map(w => w.text).join(' ')), shown = this.shown();
    let at = -1, out = [];
    shown.forEach((s, i) => {
      const name = plain(s.project); if (name.trim() === '') return;
      let p = said.lastIndexOf(name);
      const first = name.trim().split(' ')[0];
      if (p < 0 && first.length > 3 && shown.every(o => o === s || o.project === s.project || plain(o.project).trim().split(' ')[0] !== first)) p = said.lastIndexOf(' ' + first + ' ');
      if (p > at) { at = p; out = [i]; } else if (p === at && p >= 0) out.push(i);
    });
    if (!out.length && this.about) { const i = this.slots.indexOf(this.about); if (i >= 0) out = [i]; }
    return out;
  },
  stateOf(id) { return (this.byId(id) || {}).state || 'quiet'; },
  wordOf(id) { return WORD[this.stateOf(id)] || ''; },
  noteOf(id) { return (this.byId(id) || {}).doing || ''; },
  sinceOf(id, fact) {
    const s = this.byId(id) || fact; if (!s || !Number.isFinite(s.since)) return '';
    const min = Math.max(0, Math.floor((Date.now() - s.since) / 60000));
    if (s.state === 'quiet') {
      const midnight = new Date(); midnight.setHours(0, 0, 0, 0);
      if (s.since < midnight && s.since >= midnight - 86400000 && min >= 600) return 'since yesterday';
    }
    const t = min < 1 ? '' : min < 60 ? `${min} min` : min < 1440 ? `${Math.floor(min / 60)} h` : min < 2880 ? '1 day' : `${Math.floor(min / 1440)} days`;
    if (!t) return 'just now';
    return s.state === 'finished' || s.state === 'failed' ? t + ' ago' : s.state === 'quiet' ? 'for ' + t : t;
  },
  // "Working, 14 min"
  lineOf(id, fact) {
    const s = this.byId(id) || fact; if (!s) return '';
    const word = WORD[s.state] || '', since = this.sinceOf(id, fact);
    return !since ? word : word + (s.state === 'quiet' ? ' ' : ', ') + since;
  },
  has(cue) { return this.cues.has(cue); },

  // Up to eight places. Who needs you comes first; a session keeps its place while it stays.
  place() {
    const order = [...this.list].sort((a, b) => (RANK[a.state] ?? 4) - (RANK[b.state] ?? 4) || (this.slots.includes(b.id) - this.slots.includes(a.id)));
    const chosen = order.slice(0, SLOTS).map(s => s.id), about = this.subject();
    if (about && this.byId(about) && !chosen.includes(about)) chosen[chosen.length - 1] = about;
    const next = this.slots.map(id => chosen.includes(id) ? id : null), fresh = this.list.map(s => s.id).filter(id => chosen.includes(id) && !next.includes(id));
    for (let i = 0; i < next.length && fresh.length; i++) if (next[i] === null) next[i] = fresh.shift();
    this.slots = [...next, ...fresh].filter(id => id !== null);
  },

  // He is waiting for the owner to finish, and says how.
  hint() { return this.mode === 'listening' && !this.held && this.asked !== '' && clock() - this.saidAt > 4; },
  waits() { return !!(this.answer && this.answer.kind === 'approval' && this.done !== (this.answer.approval && this.answer.approval.id)); },
  clear() { this.held = false; this.question = ''; this.lead = []; this.joins = false; this.projects = false; this.answer = null; this.about = null; this.from = ''; this.note = ''; this.doing = ''; this.choices = []; this.words = []; this.word = -1; },

  speak(m) {
    const text = String(m.text || '');
    let words = Array.isArray(m.words) ? m.words.filter(w => w && typeof w.text === 'string') : [];
    if (!words.length && text.trim()) { let t = .1; words = text.trim().split(/\s+/).map(x => { const s = t; t += (x.length + 1) * .06; return { text: x, start: s, end: t }; }); }
    const from = source(m), size = list => list.reduce((n, w) => n + w.length + 1, 0), room = this.small ? ROOM.small : ROOM.full;
    const lead = this.joins && from === this.from && this.words.length ? this.text().split(' ') : [];
    if (this.asked) this.question = this.asked;
    this.words = words; this.word = -1; this.say++; this.from = from; this.doing = '';
    this.note = typeof m.note === 'string' ? m.note.slice(0, 140) : ''; this.choices = (Array.isArray(m.choices) ? m.choices : []).filter(x => typeof x === 'string' && x).slice(0, 2); this.asked = ''; this.before = ''; this.joins = true;
    this.about = typeof m.about === 'string' ? m.about : null; this.answer = m.panel && m.panel.kind !== 'none' ? m.panel : null;
    this.loud = Array.isArray(m.loudness) ? m.loudness : [];
    this.start = clock(); this.end = Math.max(words.length ? words[words.length - 1].end : 0, this.loud.length / 60);
    // Whole sentences share a caption while they fit. Only a sentence too long for one is broken, at a comma if it can be.
    const parts = [], ends = w => /[.?!]["\u201d\u2019)]?$/.test(w.text); let at = 0;
    while (at < words.length) {
      let end = at; while (end + 1 < words.length && !ends(words[end])) end++;
      const all = size(words.slice(at, end + 1).map(w => w.text)), share = all / Math.ceil(all / room); let len = 0;     // even pieces, so no two words are left over
      for (let i = at; i <= end; i++) { len += words[i].text.length + 1; if (i === end || share < all && (len > share * .75 && /[,;:]$/.test(words[i].text) || len > share)) { parts.push([at, len]); at = i + 1; len = 0; } }
    }
    const before = size(lead); let full = parts.length && before + parts[0][1] <= room ? before : 0;
    this.lead = full ? lead : []; this.chunks = [0];
    for (const [i, n] of parts) { if (i && full + n > room) { this.chunks.push(i); full = 0; } full += n; }
    const said = plain(text); this.projects = !!this.answer || !!this.about || this.shown().some(s => s.project.length > 2 && said.includes(plain(s.project))) || this.lead.length > 0 && this.projects;
    this.done = null; this.held = false; this.mode = 'speaking';
  },

  tick(dt) {
    const now = clock(); let lv = 0;
    if (this.mode === 'speaking') {
      const t = now - this.start;
      while (this.word + 1 < this.words.length && this.words[this.word + 1].start <= t) this.word++;
      lv = clamp(this.loud[Math.floor(t * 60)] || 0);
      if (t > this.end + .25) { this.mode = 'idle'; this.word = this.words.length - 1; jarvis.linger(); }
    } else if (this.mode === 'listening') lv = now - this.micAt < .3 ? this.mic : 0;
    this.level += (lv - this.level) * (1 - Math.exp(-dt * (lv > this.level ? 38 : 13)));
    const moving = this.mode === 'speaking' || this.mode === 'listening';
    for (let i = 0; i < 24; i++) this.bands[i] = moving ? lerp(this.bands[i], clamp(lv * (1.15 - i / 30) * (0.62 + 0.5 * Math.sin(now * (7 + i * 1.7) + i * 2.1))), 0.35) : this.bands[i] * Math.pow(0.02, dt);
  },
};

const jarvis = window.jarvis = {
  sent: [], visible: false, running: false, frames: 0, hideAt: 0, goneAt: 0, last: 0, scene: null, e: null,
  calmQuery: matchMedia('(prefers-reduced-motion: reduce)'),
  dpr: FULL_DPR, slow: [], warm: 0, retryAt: 0, backoff: 20, shapes: '[]',

  post(m) {
    const text = JSON.stringify(m), h = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.jarvis;
    if (h) h.postMessage(text); else this.sent.push(text);
  },

  receive(json) {
    let m; try { m = typeof json === 'string' ? JSON.parse(json) : json; } catch (_) { return; }
    if (!m || typeof m !== 'object') return;
    switch (m.type) {
      case 'sessions':
        live.list = (Array.isArray(m.list) ? m.list : []).filter(s => s && typeof s.id === 'string').map(s => ({ ...s, project: String(s.project ?? ''), title: String(s.title ?? '') }));
        break;
      case 'view':
        if (live.small === (m.small === true)) return;
        live.small = !live.small; this.dress(); return;
      case 'listening':
        live.joins = false;
        // What he just said and showed stays until the owner says something new.
        live.held = (live.mode === 'speaking' || live.mode === 'idle') && live.words.length > 0 && this.visible;
        live.mode = 'listening'; live.asked = ''; live.said = ''; live.mic = 0;
        if (live.held) live.word = live.words.length - 1; else live.clear(); this.wake(); break;
      case 'level': if (live.mode !== 'listening') return; live.mic = clamp(Number(m.value) || 0); live.micAt = clock(); return;
      case 'heard': { const said = plain(m.text ?? ''); if (said !== live.said) { live.said = said; live.saidAt = clock(); } } live.asked = tail(String(m.text ?? '')); live.joins = false; if (live.held && !live.waits()) { live.before = live.asked ? live.text() : ''; live.clear(); } if (live.mode !== 'thinking') live.mode = 'listening'; this.wake(); break;
      case 'thinking': live.doing = typeof m.doing === 'string' ? m.doing.slice(0, 60) : ''; live.note = ''; live.choices = []; live.asked = live.asked || (live.mode === 'speaking' || live.doing ? live.question : ''); if (!live.asked) live.before = ''; live.question = ''; live.joins = false; live.projects = false; live.held = false; live.mode = 'thinking'; live.answer = null; live.words = []; live.word = -1; live.from = source(m); this.wake(); break;
      case 'speaking': live.cues.clear(); live.speak(m); if (this.scene && this.scene.pan.classList.contains('decided')) this.scene.key = null; this.wake(); break;
      case 'news':
        if (live.mode !== 'idle') return;
        live.clear(); live.speak({ text: m.text }); live.mode = 'idle'; live.word = live.words.length - 1; this.wake(); this.linger(); break;
      case 'idle': live.joins = false; if (live.mode !== 'idle') { live.mode = 'idle'; live.word = live.words.length - 1; live.asked = ''; } this.linger(); break;
      default: return;
    }
    live.place();
    if (this.scene && this.visible) this.recount();
  },

  // An approval stays until it is decided.
  linger() { this.hideAt = live.waits() ? Infinity : clock() + STAY; },

  recount() { if (this.scene.setCount(live.slots.length)) this.settle(1); },
  // Frame times right after a change say nothing about how fast this Mac is.
  settle(s) { this.warm = clock() + s; this.slow.length = 0; },

  wake() {
    this.hideAt = 0; if (!this.scene) return;
    if (!this.visible) {
      const fromNothing = !this.running;
      this.visible = true; this.goneAt = 0; document.body.classList.add('shown');
      if (fromNothing) { this.dpr = FULL_DPR; this.backoff = 20; this.retryAt = 0; this.scene.wake(this.calm()); this.e.level = live.level = 0; }
      this.size(); live.place(); this.scene.setCount(live.slots.length, fromNothing); this.settle(1.5);
    }
    if (!this.running) { this.running = true; this.last = 0; requestAnimationFrame(t => this.loop(t)); }
  },
  // Changes between the whole view and the strip.
  dress() {
    document.body.classList.toggle('small', live.small); if (!this.scene) return;
    this.scene.fresh = true; this.scene.key = null; this.scene.clearSide(); this.scene.s.panel.snap(0); this.size();
    if (this.visible) { this.settle(1.5); if (!this.calm()) document.getElementById('stage').animate([{ opacity: 0 }, { opacity: 1 }], { duration: 260, easing: 'ease-out' }); }
  },
  // How much of the bottom of the screen the Dock takes.
  floor(px) { document.body.style.setProperty('--floor', Math.max(36, Math.round(Number(px) || 0) + 16) + 'px'); },
  hide() {
    if (!this.visible) return;
    this.visible = false; this.hideAt = 0; this.goneAt = clock() + (this.calm() ? .05 : FADE); document.body.classList.remove('shown'); this.shape([]);
  },
  // Nothing on screen and nothing running until he is called again.
  sleep() {
    this.running = false; this.e.wipe(); live.mode = 'idle'; live.answer = null; live.words = []; live.word = -1; live.clear(); live.asked = ''; live.before = '';
    this.scene.clearSide(); this.scene.pan.style.visibility = 'hidden'; this.scene.s.panel.snap(0); this.scene.s.open.snap(0);
  },

  calm() { return this.calmQuery.matches; },
  size() {
    if (live.small) return this.e.resize(438, 438, Math.min(devicePixelRatio || 1, LOW_DPR));     // drawn larger than it is shown, so its lines stay fine
    const w = innerWidth, h = innerHeight; if (w > 1 && h > 1) this.e.resize(w, h, Math.min(devicePixelRatio || 1, this.dpr));
  },

  // Drop the sharpness only after a long slow stretch, and try the full sharpness again later.
  sharpness(gap) {
    const now = clock(); if (live.small || now < this.warm || gap > .25) return;
    this.slow.push(gap > .022 ? 1 : 0); if (this.slow.length > 120) this.slow.shift();
    const full = Math.min(devicePixelRatio || 1, FULL_DPR);
    if (this.dpr > LOW_DPR && full > LOW_DPR && this.slow.length === 120 && this.slow.reduce((a, b) => a + b, 0) > 48) { this.dpr = LOW_DPR; this.retryAt = now + this.backoff; this.backoff = Math.min(300, this.backoff * 2); this.size(); this.settle(1); }
    else if (this.dpr < FULL_DPR && now > this.retryAt) { this.dpr = FULL_DPR; this.size(); this.settle(1); }
  },

  loop(t) {
    if (!this.running) return;
    const gap = this.last ? (t - this.last) / 1000 : 1 / 60; this.last = t;
    const now = clock(), dt = clamp(gap, .001, .05), calm = this.calm();
    if (this.hideAt && now >= this.hideAt) this.hide();
    if (!this.visible && now >= this.goneAt) return this.sleep();
    requestAnimationFrame(q => this.loop(q));
    this.size(); live.tick(dt);
    this.e.time = calm ? 20 : (this.e.time || 0) + dt; this.e.level = calm ? 0 : live.level; if (calm) live.bands.fill(0);
    if (this.visible) this.recount();
    this.scene.update(dt, calm); this.scene.render(calm); this.frames++;
    if (this.visible) { this.sharpness(gap); this.catchers(); }
  },

  // The parts of the window that should catch clicks, as [x, y, width, height] from the top left.
  catchers() {
    const rects = [], add = el => { const r = el.getBoundingClientRect(); if (r.width > 0 && r.height > 0) rects.push([Math.floor(r.x), Math.floor(r.y), Math.ceil(r.width), Math.ceil(r.height)]); };
    const p = live.card(), pan = this.scene.pan;
    if (p && p.kind === 'approval' && pan.style.pointerEvents === 'auto') add(pan);
    if (live.small) add(this.scene.cap.el);        // or a click would go to something behind the strip
    else if (live.mode === 'speaking' && this.scene.cap.him.textContent) add(this.scene.cap.him);
    for (const b of this.scene.cap.picks.children) if (!live.small) add(b);
    this.shape(rects);
  },
  shape(rects) { const s = JSON.stringify(rects); if (s !== this.shapes) { this.shapes = s; this.post({ type: 'shape', rects }); } },

  choose(approve, id) {
    const pan = this.scene.pan; if (pan.classList.contains('decided')) return;
    this.post({ type: 'click', approve, id });
    live.done = id;
    if (live.mode === 'idle') this.linger();
    for (const b of pan.querySelectorAll('button')) b.disabled = true;
    const hint = pan.querySelector('.or'); if (hint) hint.textContent = approve ? 'You approved this.' : 'You refused this.';
    if (approve) { live.cues.add('approve'); this.scene.approved(live.focus()); } else pan.classList.add('decided');
  },
  pick(n) { if (!live.choices.length) return; live.choices = []; this.post({ type: 'click', approve: true, id: 'choice-' + n }); },
  stop() { this.post({ type: 'stop' }); },

  // For the checks only: what the page is doing. It draws nothing.
  stats() { return { frames: this.frames, visible: this.visible, running: this.running, dpr: this.e && this.e.dpr, mode: live.mode, word: live.word, places: live.slots.slice(), count: this.scene && this.scene.art && this.scene.art.n, error: this.error || null }; },

  boot() {
    const canvas = document.getElementById('gl'), start = () => {
      try {
        this.e = new Engine(canvas);
        this.scene = new Cortex(this.e, document.getElementById('words'), live, { choose: (a, id) => this.choose(a, id), stop: () => this.stop(), pick: n => this.pick(n) });
        this.size(); this.scene.setCount(live.slots.length, true); this.e.wipe();
      } catch (err) { this.error = String(err && err.message || err); console.error(this.error); }
    };
    canvas.addEventListener('webglcontextlost', ev => { ev.preventDefault(); this.running = false; this.visible = false; document.body.classList.remove('shown'); this.shape([]); });
    canvas.addEventListener('webglcontextrestored', () => { start(); if (live.mode !== 'idle') this.wake(); });
    addEventListener('resize', () => { if (this.visible) { this.size(); this.settle(1); } });
    addEventListener('keydown', ev => { if (ev.key === 'Escape' && this.visible) { this.stop(); this.hide(); } });
    start();
  },
};

jarvis.boot();
