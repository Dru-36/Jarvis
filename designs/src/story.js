// The made-up workload and script every design plays, so they can be compared fairly.
'use strict';

const SESSIONS = [
  { id: 'ledger', repo: 'ledger-api', task: 'Fix duplicate payouts', state: 'working', word: 'Working', since: '14 min', note: 'Running tests' },
  { id: 'atlas', repo: 'atlas-web', task: 'New checkout page', state: 'waiting', word: 'Needs you', since: '6 min', note: 'Wants to run a migration' },
  { id: 'trip', repo: 'trip-planner', task: 'Offline maps', state: 'done', word: 'Finished', since: '20 min ago', note: '9 files changed' },
  { id: 'home', repo: 'home-lab', task: 'Nightly backups', state: 'working', word: 'Working', since: '3 min', note: 'Reading logs' },
  { id: 'notes', repo: 'notes-sync', task: 'Merge conflicts', state: 'quiet', word: 'Quiet', since: 'since yesterday', note: 'No activity for 26 hours' },
];
const byId = Object.fromEntries(SESSIONS.map((s, i) => [s.id, Object.assign(s, { i })]));

const LEDGER_FILES = [
  { path: 'jobs/retry_payouts.py', add: 41, del: 28, why: 'The retry ran twice' },
  { path: 'payouts/service.py', add: 63, del: 12, why: 'Now checks for a sent payout' },
  { path: 'tests/test_payouts.py', add: 80, del: 4, why: 'Covers the double run' },
];
const TESTS = { passed: 227, total: 340 };
const MIGRATION = { sql: 'ALTER TABLE orders ADD COLUMN discount_code text', table: 'orders', column: 'discount_code' };

// `at` maps a spoken word to the moment something appears, so the picture keeps pace with the voice.
const LINES = {
  greet: { say: "Welcome back, sir. Five sessions are open, and one of them needs you.", at: [['five', 'all'], ['one', 'atlas']] },
  overview: { ask: "What's running?", say: "Two are working. Trip planner finished twenty minutes ago. Notes sync hasn't moved since yesterday. And Atlas is waiting for your approval.", at: [['two', 'working'], ['trip', 'trip'], ['notes', 'notes'], ['atlas', 'atlas']] },
  ledger: { ask: "What's happening in ledger?", say: "It found the duplicate payouts, sir. The retry job was running twice. The fix is written, and the tests are about two thirds through.", at: [['it', 'open'], ['retry', 'cause'], ['fix', 'fix'], ['tests', 'tests']] },
  atlas: { ask: 'What does Atlas need?', say: "Permission to run a database migration. It adds one column to the orders table, and it can be undone. Shall I approve it?", at: [['permission', 'open'], ['adds', 'column'], ['undone', 'undo'], ['shall', 'ask']] },
  go: { ask: 'Go ahead.', say: "Very good, sir. I'll tell you when it's done.", at: [['very', 'approve']] },
  done: { say: "The migration is finished, sir, and the checkout tests are passing. You may want a look before it ships.", at: [['finished', 'landed'], ['checkout', 'passing']] },
};
const ORDER = ['overview', 'ledger', 'atlas', 'go'];

// Runs the conversation: ask, listen, think, speak, and fire each cue on the word that names it.
class Director {
  constructor() { this.mode = 'idle'; this.line = null; this.cues = {}; this.t = 0; this.level = 0; this.bands = new Float32Array(24); this.words = []; this.word = -1; this.on = () => {}; this.approved = false; this.landed = false; this.seen = new Set(); this.run = 0; this.voice = 'george'; this.muted = false; this.asked = ''; this.modeAt = 0; this.clock = 0; this.manual = false; }
  setMode(m) { this.mode = m; this.modeAt = this.clock; this.on('mode', m); }
  since() { return this.clock - this.modeAt; }
  audio() {
    if (this.ctx) return; const C = window.AudioContext || window.webkitAudioContext; if (!C) return; const c = this.ctx = new C();
    this.an = c.createAnalyser(); this.an.fftSize = 1024; this.an.smoothingTimeConstant = 0.62;
    // A touch of clarity and a small room, so he sounds present rather than recorded.
    const hp = c.createBiquadFilter(); hp.type = 'highpass'; hp.frequency.value = 95;
    const pres = c.createBiquadFilter(); pres.type = 'peaking'; pres.frequency.value = 3100; pres.gain.value = 2.5; pres.Q.value = 0.8;
    const wet = c.createGain(); wet.gain.value = 0.11; const rev = c.createConvolver(); const len = c.sampleRate * 0.55, ir = c.createBuffer(2, len, c.sampleRate), r = rng(5);
    for (let ch = 0; ch < 2; ch++) { const d = ir.getChannelData(ch); for (let i = 0; i < len; i++) d[i] = (r() * 2 - 1) * Math.pow(1 - i / len, 3.4); } rev.buffer = ir;
    this.out = c.createGain(); this.voiceIn = hp; hp.connect(pres); pres.connect(this.an); pres.connect(this.out); pres.connect(rev); rev.connect(wet); wet.connect(this.out); this.out.connect(c.destination);
    this.fx = c.createGain(); this.fx.gain.value = 0.5; this.fx.connect(this.out);
    this.freq = new Uint8Array(this.an.frequencyBinCount); this.wave = new Uint8Array(this.an.fftSize); this.buffers = {};
    this.out.gain.value = this.muted ? 0 : 1;
  }
  mute(m) { this.muted = m; if (this.out) this.out.gain.setTargetAtTime(m ? 0 : 1, this.ctx.currentTime, 0.02); }
  // Quiet interface sounds, made on the spot.
  blip(kind) {
    if (!this.ctx || this.manual) return; const c = this.ctx, t = c.currentTime;
    const tone = (f, at, d, g, type = 'sine', to) => { const o = c.createOscillator(), a = c.createGain(); o.type = type; o.frequency.setValueAtTime(f, t + at); if (to) o.frequency.exponentialRampToValueAtTime(to, t + at + d); a.gain.setValueAtTime(0, t + at); a.gain.linearRampToValueAtTime(g, t + at + 0.008); a.gain.exponentialRampToValueAtTime(0.0001, t + at + d); o.connect(a); a.connect(this.fx); o.start(t + at); o.stop(t + at + d + 0.02); };
    if (kind === 'wake') { tone(520, 0, 0.09, 0.05); tone(780, 0.06, 0.14, 0.05); }
    if (kind === 'cue') tone(1240, 0, 0.05, 0.018);
    if (kind === 'boot') { tone(58, 0, 1.5, 0.12, 'sine', 116); tone(880, 0.55, 0.3, 0.02); tone(1320, 0.75, 0.4, 0.018); }
    if (kind === 'lock') { tone(196, 0, 0.35, 0.1); tone(392, 0.02, 0.5, 0.05); tone(588, 0.05, 0.7, 0.035); }
  }
  async clip(id) {
    const v = (window.CLIPS || {})[this.voice], k = this.voice + '/' + id; if (!v || !v[id] || !this.ctx) return null;
    if (!this.buffers[k]) { const s = atob(v[id].audio), u = new Uint8Array(s.length); for (let i = 0; i < s.length; i++) u[i] = s.charCodeAt(i); this.buffers[k] = await this.ctx.decodeAudioData(u.buffer); }
    return this.buffers[k];
  }
  length(id) { const m = ((window.CLIPS || {})[this.voice] || {})[id]; return m ? m.dur : LINES[id].say.length * 0.062; }
  // Word start times: measured from the recording when we have them, otherwise estimated.
  timing(id, dur) {
    const text = LINES[id].say.split(' '), m = ((window.CLIPS || {})[this.voice] || {})[id]; const w = m && m.words;
    if (w && w.length === text.length) return text.map((x, i) => ({ w: x, s: w[i][0], e: w[i][1] }));
    const cost = text.map(x => x.length + 2 + (/[.,?]$/.test(x) ? 6 : 0)), sum = cost.reduce((a, b) => a + b, 0); let t = 0.12; const span = dur - 0.35;
    return text.map((x, i) => { const s = t; t += cost[i] / sum * span; return { w: x, s, e: t - (/[.,?]$/.test(x) ? 6 / sum * span : 0) }; });
  }
  stop() { this.run++; if (this.src) { try { this.src.stop(); } catch (_) {} this.src = null; } }
  // Asking again while he is talking cuts him off at once.
  async play(id, opts = {}) {
    const L = LINES[id]; if (!L) return; this.stop(); const run = this.run; this.audio(); if (this.ctx && this.ctx.state === 'suspended') this.ctx.resume();
    this.words = []; this.word = -1;
    if (L.ask) {
      this.asked = L.ask; this.line = id; this.setMode('listening'); this.blip('wake'); if (!(await this.wait(0.55 + L.ask.length * 0.035, run))) return;
      this.setMode('thinking'); if (!(await this.wait(0.55, run))) return;
    } else this.asked = '';
    this.line = id; this.cues = {}; const buf = this.manual ? null : await this.clip(id); if (run !== this.run) return;
    const dur = buf ? buf.duration : this.length(id); this.words = this.timing(id, dur); this.dur = dur; this.setMode('speaking'); this.speakAt = this.clock; this.startCtx = null;
    if (buf) { this.src = this.ctx.createBufferSource(); this.src.buffer = buf; this.src.connect(this.voiceIn); this.src.start(); this.startCtx = this.ctx.currentTime; }
    if (!(await this.wait(dur + 0.25, run))) return;
    this.src = null; this.seen.add(id); this.setMode('idle'); this.on('end', id);
    if (id === 'go' && !opts.solo) { if (!(await this.wait(3.4, run))) return; this.play('done'); }
  }
  wait(s, run) { const until = this.clock + s; return new Promise(res => { this.waits = this.waits || []; this.waits.push({ until, res: () => res(run === this.run) }); }); }
  now() { return this.startCtx != null && !this.manual ? this.ctx.currentTime - this.startCtx : this.clock - this.speakAt; }
  tick(dt) {
    this.clock += dt; if (this.waits) { const due = this.waits.filter(w => w.until <= this.clock); this.waits = this.waits.filter(w => w.until > this.clock); due.forEach(w => w.res()); }
    let lv = 0; const live = this.mode === 'speaking' && this.src && this.an && !this.manual;
    if (live) {
      this.an.getByteFrequencyData(this.freq); this.an.getByteTimeDomainData(this.wave); let s = 0; for (const x of this.wave) s += (x - 128) * (x - 128); lv = clamp(Math.sqrt(s / this.wave.length) / 34);
      const hz = this.ctx.sampleRate / this.an.fftSize; for (let i = 0; i < 24; i++) { const a = Math.floor(110 * Math.pow(2, i * 0.235) / hz), b = Math.max(a + 1, Math.floor(110 * Math.pow(2, (i + 1) * 0.235) / hz)); let m = 0; for (let j = a; j < b; j++) m = Math.max(m, this.freq[j] || 0); this.bands[i] = lerp(this.bands[i], m / 255, 0.5); }
    } else if (this.mode === 'speaking' || this.mode === 'listening') {
      const t = this.clock, w = this.words[this.word], quiet = this.mode === 'speaking' && !(w && this.now() < w.e + 0.05);
      lv = quiet ? 0 : (0.34 + 0.3 * Math.sin(t * 17) * Math.sin(t * 5.3) + 0.16 * Math.sin(t * 31)) * (this.mode === 'listening' ? 0.7 : 1);
      for (let i = 0; i < 24; i++) this.bands[i] = lerp(this.bands[i], clamp(lv * (1.15 - i / 30) * (0.62 + 0.5 * Math.sin(t * (7 + i * 1.7) + i * 2.1))), 0.35);
    } else for (let i = 0; i < 24; i++) this.bands[i] *= Math.pow(0.02, dt);
    this.level += (lv - this.level) * (1 - Math.exp(-dt * (lv > this.level ? 38 : 13)));
    if (this.mode === 'speaking') {
      const n = this.now(); let k = this.word; while (k + 1 < this.words.length && this.words[k + 1].s <= n) k++;
      if (k !== this.word) { for (let j = this.word + 1; j <= k; j++) { const bare = this.words[j].w.toLowerCase().replace(/[^a-z']/g, ''); for (const [w, c] of LINES[this.line].at) if (w === bare && !(c in this.cues)) this.cue(c); } this.word = k; this.on('word', k); }
    }
  }
  cue(c) { this.cues[c] = this.clock; if (c === 'approve') { this.approved = true; this.approvedAt = this.clock; this.blip('lock'); } else if (c === 'landed') { this.landed = true; this.landedAt = this.clock; this.blip('lock'); } else this.blip('cue'); this.on('cue', c); }
  has(c) { return c in this.cues; }
  // Which session is being talked about at this instant.
  focus() {
    const asking = this.mode === 'listening' || this.mode === 'thinking';
    if (this.line === 'go' || this.line === 'done' || this.line === 'atlas' && !asking) return 'atlas';   // "Go ahead" is still about Atlas
    return this.line === 'ledger' && !asking ? 'ledger' : null;
  }
  named() { if (this.line !== 'overview' && this.line !== 'greet') return []; let last = null, t = -1; for (const c in this.cues) if (this.cues[c] >= t) { t = this.cues[c]; last = c; } if (this.mode !== 'speaking' || !last || last === 'all') return []; return last === 'working' ? ['ledger', 'home'] : [last]; }
  stateOf(id) { if (id === 'atlas' && this.approved) return this.landed ? 'done' : 'working'; return byId[id].state; }
  wordOf(id) { if (id === 'atlas' && this.approved) return this.landed ? 'Finished' : 'Working'; return byId[id].word; }
  noteOf(id) { if (id === 'atlas' && this.approved) return this.landed ? 'Checkout tests passing' : 'Running the migration'; return byId[id].note; }
  sinceOf(id) { if (id === 'atlas' && this.approved) return 'just now'; return byId[id].since; }
  reset() { this.stop(); this.waits = []; this.approved = this.landed = false; this.line = null; this.cues = {}; this.words = []; this.word = -1; this.asked = ''; this.setMode('idle'); }
}
