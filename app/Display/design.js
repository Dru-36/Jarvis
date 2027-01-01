// Cortex: a gold circuit shell with living neurons inside, one knot and one region of the shell per session.
// Copied from the mockup (cortex.js, Synapse and Kin in minds.js, circuit() in mind.js, captions in app.js)
// and changed to take its places, words and facts from real sessions. It only reads `live`; it never talks to the app.
'use strict';

const DEG = Math.PI / 180, NEURON = .86, SLOTS = 8;   // the living part sits just inside the shell
const STATE_N = { quiet: 0, working: 1, needsYou: 2, finished: 3, failed: 4 };

// Where the knots sit, as [turn, tilt] in degrees, spread over the front. Left to right.
const PLACES = [
  [],
  [[0, 8]],
  [[-32, 4], [32, -4]],
  [[-40, -18], [0, 30], [40, -18]],
  [[-40, 24], [-30, -26], [30, -26], [40, 24]],
  [[-58, 20], [-27, -30], [4, 33], [33, -22], [62, 16]],   // the mockup's own five
  [[-58, -12], [-38, 28], [-9, -30], [9, 33], [38, -28], [58, 14]],
  [[-60, 16], [-36, -24], [-24, 36], [0, -10], [24, 36], [36, -24], [60, 16]],
  [[-62, 18], [-50, -20], [-22, 38], [-18, -34], [18, -34], [22, 38], [50, -20], [62, 18]],
];
const placesFor = n => PLACES[n].map(([a, b]) => [Math.sin(a * DEG) * Math.cos(b * DEG), Math.sin(b * DEG), Math.cos(a * DEG) * Math.cos(b * DEG)]);
const pad = (list, fill) => Array.from({ length: SLOTS }, (_, i) => list[i] ?? fill);

const INNER = `uniform float uSt[8], uHot[8], uFoc[8]; uniform vec3 uDirs[8]; uniform float uAny, uThink, uIn, uWave, uHeart, uSize; uniform int uWaveAt;
  vec3 deform(vec3 p, vec4 e, float u){ float r = length(p); vec3 q = p + .014 * sin(uTime * vec3(.7, .9, .6) + p.yzx * 6.); q *= 1. + uLevel * .055 * sin(r * 10. - uTime * 11.) + uLevel * .03 - uThink * .05; return q * mix(.55, 1., 1. - pow(1. - uIn, 3.)); }
  vec4 tint(vec4 c, vec3 p, vec4 e, float u){ int k = int(e.x); float st = uSt[k], f = uFoc[k], near = 1. - smoothstep(.22 * uSize, .52 * uSize, distance(p, uDirs[k] * .64));
    float sp = (st < .5 ? 0. : st < 1.5 ? .55 : st < 2.5 ? .0 : st < 3.5 ? .10 : 0.) + uThink * 1.5, x = fract(u - uTime * sp * (.7 + e.z * .6) + e.y), pulse = exp(-x * 11.) * step(.001, sp);
    vec3 col = mix(vec3(.95, .20, .10), vec3(1., .64, .26), e.z); float a = c.a * (.6 + near * .6); a += pulse * (.35 + near * .5) * step(.01, e.w); col = mix(col, vec3(1., .93, .74), pulse * .85);
    float hot = uHot[k] * near; col = mix(col, vec3(.70, .88, 1.), hot); a *= mix(1., .34 + .10 * sin(uTime * 2.4), hot); if (st < .5) a *= mix(1., .32, near);
    if (st > 3.5) { col = mix(col, vec3(.42, .022, .02), near); a *= mix(1., .30, near); }
    if (uHeart > 0.) { float core = 1. - smoothstep(.05, .20, distance(p, uDirs[k] * .68));
      a *= e.w > .85 ? mix(1.5, 2.1, f) * (1. + 1.1 * hot * f) * (st > 3.5 ? .45 : 1.) : mix(1., .20 - .11 * f, core * uHeart);
      if (e.w > .85 && st < 3.5) col = mix(col, mix(vec3(1., .95, .82), vec3(1., .86, .52), f), .7 * (1. - hot)); }
    a *= mix(1., mix(.32, 1.3 - .3 * uHeart * f, f), uAny);
    float w = distance(p, uDirs[uWaveAt] * .64) - uWave * .6; a += exp(-w * w * 120.) * 1.1 * step(0., uWave);
    float z = (uModel * vec4(p, 0.)).z; a *= mix(.22, 1., smoothstep(-.85, .6, z)); return vec4(col, a * clamp(uIn * 2. - length(p) * .9, 0., 1.)); }`;

const SHELL = `uniform float uSt[8], uHot[8], uFoc[8], uBand[24]; uniform vec3 uDirs[8], uAt; uniform float uAny, uThink, uWave, uIn, uOpen, uTight; uniform int uWaveAt;
  vec3 deform(vec3 p, vec4 e, float u){
    vec3 n = normalize(p); float r = length(p); int b = int(clamp(abs(n.y) * 23., 0., 23.)); float g = clamp(uIn * 1.6 - e.w * .6, 0., 1.); g = 1. - pow(1. - g, 3.);
    r *= mix(1.5, 1., g) * (1. + uBand[b] * .085 * (.5 + e.z * .6) + uLevel * .018 - uThink * .045);
    float a = uThink * (e.z - .45) * 1.5 * sin(uTime * 2.1), c = cos(a), s = sin(a); n = vec3(c * n.x + s * n.z, n.y, c * n.z - s * n.x);
    float th = acos(clamp(dot(n, uAt), -1., 1.)), to = th + uOpen * (.44 + .05 * e.z) * pow(1. - th / 3.1416, 2.); vec3 side = n - uAt * dot(n, uAt); side /= max(length(side), 1e-4);
    n = uAt * cos(to) + side * sin(to); r *= 1. + uOpen * .06 * exp(-th * th * 4.); return n * r; }
  vec4 tint(vec4 c, vec3 p, vec4 e, float u){
    int k = int(e.x); vec3 n = normalize(p); float st = uSt[k], f = uFoc[k], near = max(0., dot(n, uDirs[k])), th = acos(clamp(dot(n, uAt), -1., 1.));
    float sp = (st < .5 ? 0. : st < 1.5 ? .42 : st < 2.5 ? 0. : st < 3.5 ? .07 : 0.) + uThink * 1.3, x = fract(u * .55 - uTime * sp + e.y), pulse = exp(-x * 9.) * step(.001, sp);
    vec3 col = mix(vec3(1., .34, .07), vec3(1., .70, .28), e.z); float a = c.a * (.40 + e.z * .28) + pulse * (st > .5 ? .7 : .25); col = mix(col, vec3(1., .91, .68), pulse * .8);
    float knot = smoothstep(uTight, .98, near), hot = uHot[k] * knot; col = mix(col, vec3(.74, .90, 1.), hot * .9); a *= 1. + hot * .25 * sin(uTime * 2.4); if (st < .5) a *= mix(1., .4, smoothstep(.55, .85, near));
    if (st > 3.5) { col = mix(col, vec3(.45, .03, .025), knot * .92); a *= mix(1., .55, knot); }
    a *= mix(1., mix(.40, 1.1, f), uAny); a *= 1. - uOpen * (1. - smoothstep(.24, .36, th)); a *= 1. + uOpen * .9 * exp(-pow((th - .40) * 8., 2.));   // the lip of the opening catches the light
    float w = acos(clamp(dot(n, uDirs[uWaveAt]), -1., 1.)) - max(0., uWave - .5); a += exp(-w * w * 60.) * 1.1 * step(.5, uWave) * smoothstep(3.6, 2., uWave);
    float z = (uModel * vec4(p, 0.)).z / length(uModel[0].xyz); a *= mix(.12, 1., smoothstep(-.75, .65, z)); return vec4(col, a * clamp(uIn * 1.6 - e.w * .6, 0., 1.)); }`;

// The geometry for a given number of knots.
class CortexArt {
  constructor(e, n) {
    this.e = e; this.n = n; this.dirs = placesFor(n);
    this.size = Math.min(1, Math.sqrt(5 / Math.max(1, n)));
    const dirs = this.dirs;
    const reg = p => { const m = V.norm(p); let b = 0, best = -9; dirs.forEach((d, i) => { const x = V.dot(m, d); if (x > best) { best = x; b = i; } }); return b; };
    const L = this.L = e.batch('line', false), P = this.P = e.batch('point', false);
    this.tissue(reg, L, P); this.chips(L, P);
    // The shell is the original's own circuitry, outer layers only.
    this.SL = e.batch('line', false); this.SP = e.batch('point', false); this.circuit(reg);
    this.tight = .84 + .06 * (1 - this.size) / (1 - Math.sqrt(5 / 8));
  }
  tissue(reg, L, P) {
    const r = rng(415), n3 = () => { const y = r() * 2 - 1, a = r() * TAU, s = Math.sqrt(1 - y * y); return [s * Math.cos(a), y, s * Math.sin(a)]; }, dirs = this.dirs, q = this.size, cells = [];
    dirs.forEach((c, k) => { for (let i = 0; i < 17; i++) cells.push({ p: V.add(V.mul(c, .64), V.mul(n3(), Math.pow(r(), .7) * .27 * q)), k, big: i === 0 }); });
    dirs.forEach((c, k) => { cells.find(x => x.k === k && x.big).p = V.mul(c, .66); });
    for (let i = 0; i < 95 + Math.max(0, 5 - this.n) * 14; i++) { const p = V.mul(n3(), .25 + Math.pow(r(), .5) * .72); cells.push({ p, k: reg(p), big: false }); }
    const grow = (p, dir, n, w, ex, u) => { for (let i = 0; i < n; i++) { dir = V.norm(V.add(dir, V.mul(n3(), .48))); const next = V.add(p, V.mul(dir, .020 + r() * .020)); L.line(p, next, [1, 1, 1, .16 + w * .15], Math.max(.8, w), ex, u, u + .06); u += .06; p = next; w *= .87; if (r() < .20 && n - i > 2) grow(p, V.norm(V.add(dir, V.mul(n3(), .9))), n - i - 2, w * .8, ex, u); } P.point(p, 1.6 + r(), [1, 1, 1, .5], ex); };
    for (const c of cells) { const z = r(), ex = [c.k, r(), z, .5], n = c.big ? 11 : 4 + Math.floor(r() * 4); for (let i = 0; i < n; i++) grow(c.p, n3(), c.big ? 11 : 6 + Math.floor(r() * 5), c.big ? 2.6 : 1.7, ex, 0); P.point(c.p, c.big ? 15 : 5 + r() * 4, [1, 1, 1, c.big ? 1 : .8], ex); P.point(c.p, c.big ? 34 : 14, [1, 1, 1, .14], ex); }
    for (let t = 0; t < 330; t++) { const a = cells[Math.floor(r() * cells.length)], pool = r() < .6 ? cells.filter(x => x.k === a.k) : cells, b = pool[Math.floor(r() * pool.length)]; if (a === b) continue; const m = V.add(V.mul(V.add(a.p, b.p), .5 * (.72 + r() * .3)), V.mul(n3(), .10)), ex = [a.k, r(), r() * .9, .8], N = 18, at = x => V.add(V.add(V.mul(a.p, (1 - x) * (1 - x)), V.mul(m, 2 * x * (1 - x))), V.mul(b.p, x * x)); for (let i = 0; i < N; i++) L.line(at(i / N), at((i + 1) / N), [1, 1, 1, .15], 1, ex, i / N * .9, (i + 1) / N * .9); }
    for (let i = 0; i < 1100; i++) { const R = .2 + Math.pow(r(), .5) * 1.5, p = V.mul(n3(), R); P.point(p, .9 + r() * 1.3, [1, 1, 1, .10 + r() * .16], [reg(p), r(), r(), 0]); }
  }
  // At the heart of each knot sits a chip, and nerves climb from it into the shell.
  chips(L, P) {
    const r = rng(3150), q = Math.max(.82, this.size);
    this.dirs.forEach((c, k) => {
      const a = V.norm(V.cross([0, 1, 0], c)), b = V.cross(c, a), at = (x, y) => V.add(V.mul(c, .70), V.add(V.mul(a, x * q), V.mul(b, y * q))), ex = [k, .1, 1, .95];
      for (const [s, w, al] of [[.030, 2, .9], [.048, 1, .55], [.078, 1.5, .75]]) for (let j = 0; j < 4; j++) { const p = [[-s, -s], [s, -s], [s, s], [-s, s]], m = p[j], n = p[(j + 1) % 4]; if (s > .07) { L.line(at(...m), at(lerp(m[0], n[0], .36), lerp(m[1], n[1], .36)), [1, 1, 1, al], w, ex, 0, .05); L.line(at(lerp(n[0], m[0], .36), lerp(n[1], m[1], .36)), at(...n), [1, 1, 1, al], w, ex, 0, .05); } else L.line(at(...m), at(...n), [1, 1, 1, al], w, ex, 0, .05); }
      for (let i = -2; i <= 2; i++) for (const s of [-1, 1]) { L.line(at(i * .018, s * .048), at(i * .018, s * .068), [1, 1, 1, .6], 1, ex, 0, .05); L.line(at(s * .048, i * .018), at(s * .068, i * .018), [1, 1, 1, .6], 1, ex, 0, .05); }
      const s = this.size;
      for (let t = 0; t < 26; t++) { const x = (r() * 2 - 1) * .62 * s, y = (r() * 2 - 1) * .62 * s, off = V.add(V.mul(a, x), V.mul(b, y)), end = V.mul(V.norm(V.add(c, off)), .985 / NEURON), from = V.add(V.mul(c, .66), V.mul(off, .22)), mid = V.add(V.mul(c, .90), V.mul(off, .38 + r() * .2)), N = 16, on = v => V.add(V.add(V.mul(from, (1 - v) * (1 - v)), V.mul(mid, 2 * v * (1 - v))), V.mul(end, v * v)), e2 = [k, r(), .9, .8]; for (let i = 0; i < N; i++) L.line(on(i / N), on((i + 1) / N), [1, 1, 1, .20], 1.1, e2, i / N * .9, (i + 1) / N * .9); P.point(end, 3.4, [1, 1, 1, .8], e2); }
    });
  }
  // Traces walk a square grid on each face of a cube, then the cube is inflated to a sphere.
  circuit(reg) {
    const r = rng(2015), G = 26, faces = [(u, v) => [u, v, 1], (u, v) => [-u, v, -1], (u, v) => [1, v, -u], (u, v) => [-1, v, u], (u, v) => [u, 1, -v], (u, v) => [u, -1, v]];
    const far = p => Math.hypot(...p) > .85, line = (a, b, ...x) => far(a) && far(b) && this.SL.line(a, b, ...x), point = (p, ...x) => far(p) && this.SP.point(p, ...x);
    const pt = (f, i, j, R) => { const s = x => Math.tan((x / G) * Math.PI / 4); return V.mul(V.norm(faces[f](s(i), s(j))), R); };
    for (const [R, count, zv] of [[1, 190, 1.0], [.90, 130, .8], [.77, 84, .55], [.60, 52, .3], [.40, 26, .1]]) for (let f = 0; f < 6; f++) {
      const used = new Set(), key = (i, j) => i * 1000 + j;
      for (let t = 0; t < count / 1.6; t++) {
        let i = Math.round((r() * 2 - 1) * G), j = Math.round((r() * 2 - 1) * G), d = Math.floor(r() * 4), n = 4 + Math.floor(r() * r() * 30), u = 0; if (used.has(key(i, j))) continue; const k = reg(pt(f, i, j, 1)), ph = r(), w = r(), ex = [k, ph, zv, w], wid = r() < .14 ? 1.9 : 1, al = .26 + r() * .30; let p = pt(f, i, j, R), first = p, steps = 0;
        while (n-- > 0) { if (r() < .30) d = (d + (r() < .5 ? 1 : 3)) % 4; const ni = i + [1, 0, -1, 0][d], nj = j + [0, 1, 0, -1][d]; if (Math.abs(ni) > G || Math.abs(nj) > G || used.has(key(ni, nj))) { d = (d + 1) % 4; continue; } used.add(key(ni, nj)); const next = pt(f, ni, nj, R); line(p, next, [1, .6, .2, al], wid, ex, u, u + .10); u += .10; p = next; i = ni; j = nj; steps++; }
        if (steps > 1) { point(p, 2.2 + r() * 1.6, [1, .8, .45, .8], ex); if (r() < .4) point(first, 2, [1, .8, .45, .6], ex); if (R > .6 && r() < .10) line(p, V.mul(p, .62), [1, .5, .15, .30], 1, ex, u, u + .5); }
      }
    }
    // A chip marks the middle of each region.
    const q = Math.max(.82, this.size);
    this.dirs.forEach((c, k) => {
      const a = V.norm(V.cross([0, 1, 0], c)), b = V.cross(c, a), at = (x, y) => V.mul(V.norm(V.add(c, V.add(V.mul(a, x * q), V.mul(b, y * q)))), 1.02), ex = [k, 0, 1, .2];
      [[.055, 2.2, .95], [.085, 1, .6], [.150, 1.4, .8]].forEach(([s, w, al], n) => { const P = [[-s, -s], [s, -s], [s, s], [-s, s]]; for (let i = 0; i < 4; i++) { const p = P[i], o = P[(i + 1) % 4]; if (n === 2) { line(at(...p), at(lerp(p[0], o[0], .38), lerp(p[1], o[1], .38)), [1, .8, .4, al], w, ex); line(at(lerp(o[0], p[0], .38), lerp(o[1], p[1], .38)), at(...o), [1, .8, .4, al], w, ex); } else line(at(...p), at(...o), [1, .8, .4, al], w, ex); } });
      for (let i = -3; i <= 3; i++) for (const s of [-1, 1]) { line(at(i * .024, s * .085), at(i * .024, s * .125), [1, .7, .3, .6], 1, ex, 0, .1); line(at(s * .085, i * .024), at(s * .125, i * .024), [1, .7, .3, .6], 1, ex, 0, .1); }
      point(at(0, 0), 5, [1, .9, .6, 1], ex);
    });
  }
  free() { for (const b of [this.L, this.P, this.SL, this.SP]) this.e.free(b); }
}

// ---------------------------------------------------------------- words and facts

const make = (tag, cls, text) => { const n = document.createElement(tag); if (cls) n.className = cls; if (text !== undefined && text !== null) { n.textContent = String(text); n.dir = 'auto'; } return n; };

// What is being said, like subtitles: who has the turn, your question, and his answer lighting word by word.
const BARS = 13;
const noteSign = () => {
  const NS = 'http://www.w3.org/2000/svg', svg = document.createElementNS(NS, 'svg'), path = document.createElementNS(NS, 'path');
  svg.setAttribute('viewBox', '0 0 16 16'); svg.setAttribute('aria-hidden', 'true'); path.setAttribute('d', 'M6 12.2V3.4l7.5-1.6v8.6M6 12.2a2.1 1.7 0 1 1-4.2 0 2.1 1.7 0 0 1 4.2 0Zm7.5-1.8a2.1 1.7 0 1 1-4.2 0 2.1 1.7 0 0 1 4.2 0Z'); svg.append(path); return svg;
};
class Caption {
  constructor(el, pick) {
    this.el = el; this.pick = pick; this.key = ''; this.offered = ''; this.spans = [];
    const voice = make('div', 'voice'), bars = make('div', 'bars'); bars.setAttribute('aria-hidden', 'true');
    this.bars = Array.from({ length: BARS }, () => { const b = make('i'); bars.append(b); return b; }); this.who = make('span'); voice.append(bars, this.who);
    this.was = make('p', 'was'); this.you = make('p', 'you'); this.him = make('p', 'him'); this.mark = make('p', 'mark'); this.hint = make('p', 'hint');
    this.song = make('p', 'song'); this.songText = make('span'); this.song.append(noteSign(), this.songText); this.picks = make('div', 'picks');
    el.append(voice, this.was, this.you, this.him, this.picks, this.song, this.mark, this.hint);
  }
  update(live, calm) {
    const put = (n, text) => { if (n.textContent !== text) n.textContent = text; };
    const asking = live.mode === 'listening' && !live.held || live.mode === 'thinking', turn = live.turn();
    this.el.dataset.mode = live.held ? 'idle' : live.mode; this.el.dataset.who = turn;
    put(this.who, turn === 'you' ? 'You' : turn === 'him' ? 'Jarvis' : live.mode === 'thinking' ? live.doing ? live.doing : (live.from ? 'Asking ' + live.from : 'Thinking') : live.mode === 'listening' ? 'Listening' : 'Jarvis');
    const now = clock();
    this.bars.forEach((b, i) => { const on = calm || !turn ? 0 : live.level * (.35 + .65 * Math.abs(Math.sin(now * (6 + i * 1.3) + i * 2.1))) * (1 - Math.abs(i - 6) / 9); b.style.transform = `scaleY(${(.14 + .86 * clamp(on * 1.3)).toFixed(3)})`; });
    put(this.you, asking ? live.asked : live.question); put(this.was, asking && live.asked.length < 90 ? live.before : '');
    put(this.hint, live.small ? 'Say \u201cgo on\u201d and I\u2019ll answer' : 'Say \u201cgo on\u201d or press Space, and I\u2019ll answer'); this.hint.classList.toggle('on', live.hint());
    this.mark.hidden = !live.from || asking; put(this.mark, live.from ? 'From ' + live.from : ''); this.mark.classList.toggle('on', live.mode !== 'speaking');
    this.song.hidden = !live.note || asking; put(this.songText, live.note);
    const offered = asking ? '' : JSON.stringify(live.choices);
    if (offered !== this.offered) { this.offered = offered; this.picks.textContent = ''; if (!asking) live.choices.forEach((text, n) => { const b = make('button', 'pick', text); b.onclick = () => this.pick(n); this.picks.append(b); }); }
    this.picks.hidden = !this.picks.children.length;
    if (asking) { this.key = ''; return; }
    const W = live.words; if (!W.length) { this.him.textContent = ''; this.key = ''; return; }
    const { lead, from, to } = live.page(), key = live.say + ':' + from;
    if (this.key !== key) {
      this.key = key; this.him.textContent = ''; this.him.dir = 'auto'; let first = true;
      const add = (text, on) => { if (!first) this.him.append(' '); first = false; const s = make('span', on ? 'on' : '', text); s.removeAttribute('dir'); this.him.append(s); return s; };
      for (const w of lead) add(w, true);
      this.spans = W.slice(from, to).map(w => add(w.text, false));
    }
    this.spans.forEach((s, i) => s.classList.toggle('on', live.mode !== 'speaking' || i + from <= live.word));
  }
}

const clipPath = p => { const parts = String(p).split('/'); return parts.length > 2 ? '…/' + parts.slice(-2).join('/') : String(p); };

// Characters that hide, or turn text around, are written out, so a command reads exactly as it will run.
const spelled = s => String(s).replace(/[\u0000-\u0008\u000B-\u001F\u007F-\u009F\u00AD\u061C\u180E\u200B-\u200F\u2028-\u202E\u2060-\u2064\u2066-\u2069\uFEFF]/g, c => `⟨U+${c.charCodeAt(0).toString(16).toUpperCase().padStart(4, '0')}⟩`);

// The side panel. Only facts that arrived in the message; nothing is made up.
function buildPanel(panel, live, choose) {
  const box = document.createDocumentFragment();
  const row = (list, label, value, cls) => { const d = make('div', 'row ' + (cls || '')); d.append(make('dt', '', label), value instanceof Node ? value : make('dd', '', value)); list.append(d); return d; };
  if (panel.kind === 'session') {
    const s = panel.session, p = panel.project, list = make('dl');
    box.append(make('h2', '', s.project), ...(s.title && s.title !== s.project ? [make('p', 'lede', s.title)] : []), make('p', 'state ' + s.state));
    if (s.state === 'needsYou' && s.waitingFor) row(list, 'Waiting for', s.waitingFor, 'ask');
    if (s.doing) row(list, 'Last step', s.doing, 'doing');
    if (p && p.changes && p.changes.length) {
      const n = p.changes.length, most = innerHeight < 800 ? 3 : 5, dd = make('dd', 'files');
      for (const f of p.changes.slice(0, most)) { const line = make('div', 'file'); line.append(make('span', 'path', clipPath(f.path))); if (f.isNew) line.append(make('span', 'new', 'new')); line.append(make('ins', '', '+' + f.added), make('del', '', '−' + f.removed)); dd.append(line); }
      if (n > most) dd.append(make('div', 'rest', `and ${n - most} more`));
      row(list, n === 1 ? '1 changed file' : `${n} changed files`, dd);
    }
    if (p && p.branch) row(list, 'Branch', p.branch, 'branch');
    box.append(list);
  } else if (panel.kind === 'approval') {
    const a = panel.approval, list = make('dl'), word = a.risk && a.risk.level === 'high' ? a.risk.say : null;
    box.append(make('h2', '', a.project), make('p', 'lede needsYou', 'Needs your approval'));
    const exact = make('dd'), pre = make('pre', 'exact', spelled(a.exact)); pre.dir = 'ltr'; pre.tabIndex = 0; exact.append(pre, make('p', 'longer', 'There is more. Scroll to read it all before you approve.'));
    row(list, a.tool === 'Bash' ? 'Exact command' : a.tool === 'Task' ? 'The task' : 'Exact change', exact);
    if (a.tool === 'Task' && a.folder) row(list, 'Folder', a.folder, 'folder');
    if (a.note) row(list, 'Mind', a.note, 'ask');
    if (a.claim) row(list, 'Claude says', '“' + a.claim + '”', 'claim');
    const acts = make('div', 'acts'), yes = make('button', 'yes', 'Approve'), no = make('button', 'no', 'Refuse'), hint = make('span', 'or', word ? `or press the talk key and say “approve ${word}”` : 'or say “go ahead”');
    yes.onclick = () => choose(true, a.id); no.onclick = () => choose(false, a.id);
    acts.append(yes, no, hint); box.append(list, acts);
  }
  return box;
}

// ---------------------------------------------------------------- the scene

class Cortex {
  constructor(e, root, live, hooks) {
    Object.assign(this, { e, root, live, hooks });
    const S = (v, r, d) => new Spring(v, r, d);
    this.s = { yaw: S(0, 1), pit: S(0, 1), zoom: S(5.28, 1), sx: S(0, .9), sy: S(.53, .9), names: S(0, .5), any: S(0, .5), think: S(0, .5), panel: S(0, .4), open: S(0, 1.15) };
    this.sp = new Map(); this.lab = new Map(); this.boot = 0; this.wave = -1; this.waveAt = 0; this.at = [0, 0, 1]; this.key = ''; this.mix = 1;
    this.lm = e.lineMaterial(INNER); this.pm = e.pointMaterial(INNER); this.sl = e.lineMaterial(SHELL); this.spm = e.pointMaterial(SHELL); this.pl = e.lineMaterial(); this.R = e.batch('line');
    this.art = null; this.old = null;
    root.textContent = ''; root.className = 'layer mind';
    const NS = 'http://www.w3.org/2000/svg'; this.svg = document.createElementNS(NS, 'svg'); this.svg.setAttribute('class', 'm-lines'); this.svg.setAttribute('aria-hidden', 'true');
    this.more = make('p', 'm-more'); this.pan = make('section', 'm-panel'); this.pan.setAttribute('aria-live', 'polite'); const cap = make('div', 'cap'); this.cap = new Caption(cap, n => hooks.pick(n));
    this.cap.him.onclick = () => hooks.stop();
    root.append(this.svg, this.more, this.pan, cap);
  }
  // A new number of sessions means new artwork. The old fades out as the new fades in.
  setCount(n, instant) {
    if (this.art && this.art.n === n) return false;
    if (this.old) this.old.free();
    if (instant && this.art) this.art.free();
    this.old = instant ? null : this.art; this.art = new CortexArt(this.e, n); this.mix = this.old ? 0 : 1; return true;
  }
  wake(calm) { if (!calm) this.boot = .45; this.wave = -1; this.fresh = true; }
  approved(index) { this.wave = 0; this.waveAt = Math.max(0, index); this.pan.classList.add('decided'); }
  spring(id) { let x = this.sp.get(id); if (!x) { x = { foc: new Spring(0, .6), hot: new Spring(0, .9) }; this.sp.set(id, x); } return x; }
  update(dt, calm) {
    const { e, live, s, art } = this, shown = live.shown(), small = live.small, panel = live.card(), f = small ? -1 : live.focus(), nm = live.named();
    this.boot += dt; if (this.wave >= 0) { this.wave += dt * 1.7; if (this.wave > 4 || calm) this.wave = -1; }
    if (this.mix < 1) { this.mix = calm ? 1 : Math.min(1, this.mix + dt / .7); if (this.mix === 1 && this.old) { this.old.free(); this.old = null; } }
    s.any.to = f >= 0 || nm.length ? 1 : 0; s.think.to = live.mode === 'thinking' ? 1 : 0; s.panel.to = panel ? 1 : 0; s.open.to = f >= 0 ? 1 : 0;
    shown.forEach((ses, i) => { const x = this.spring(ses.id); x.foc.to = i === f || nm.includes(i) ? 1 : 0; x.hot.to = ses.state === 'needsYou' ? 1 : 0; if (this.fresh || calm) x.hot.snap(x.hot.to); if (calm) x.foc.snap(x.foc.to); x.foc.step(dt); x.hot.step(dt); });
    // Turn towards whatever he is talking about.
    const look = f >= 0 ? f : nm.length === 1 ? nm[0] : -1, c = art.dirs[look] || null, part = f >= 0 ? .97 : .38, sway = calm ? 0 : Math.sin(this.boot * .21) * .1;
    s.yaw.to = (c ? -Math.atan2(c[0], c[2]) * part : 0) + sway * (f >= 0 ? .5 : 1); s.pit.to = c ? Math.asin(c[1]) * part * .85 : 0;
    s.names.to = live.projects && !small ? 1 : 0;
    s.zoom.to = small ? 3.25 : f >= 0 ? 4.3 : 5.28; s.sx.to = panel && !small ? -.78 * clamp(e.cssW / e.cssH / 1.6, .6, 1.15) * (f >= 0 ? 1.13 : 1.22) : 0; s.sy.to = small ? 0 : f >= 0 ? .44 : live.projects ? .46 : .53;   // he floats above his words
    if (c && f >= 0) { if (s.open.x < .03) this.at = c; const k = calm ? 1 : Math.min(1, dt * 4); this.at = V.norm(V.add(V.mul(this.at, 1 - k), V.mul(c, k))); }
    for (const k in s) { if (calm || this.fresh && k !== 'open' && k !== 'panel') s[k].snap(s[k].to); else s[k].step(dt); }
    this.fresh = false;
    this.vm = M4.mul(M4.persp(38 * DEG, e.cssW / e.cssH, .1, 40), M4.move(s.sx.x, s.sy.x, -s.zoom.x)); e.view = this.vm; this.md = M4.mul(M4.rx(s.pit.x), M4.ry(s.yaw.x));
    const g = e.project([0, 0, 0]); this.gx = g.x / e.cssW; this.gy = 1 - g.y / e.cssH;
    this.cap.update(live, calm); if (!small) this.labels(dt, f, nm, shown, calm); this.side(panel); this.arrange(small);
  }
  // The captions sit under the sphere, or beside it in the strip. An approval in work mode stands on the strip.
  arrange(small) {
    const el = this.cap.el, gl = this.e.canvas, H = innerHeight, set = (n, k, v) => { if (n.style[k] !== v) n.style[k] = v; };
    if (small) {
      set(el, 'left', ''); set(el, 'top', ''); const r = el.getBoundingClientRect();
      set(gl, 'left', r.left + 2 + 'px'); set(gl, 'top', Math.round(r.top + (r.height - 146) / 2) + 'px'); set(this.pan, 'bottom', Math.round(H - r.top + 14) + 'px');
    } else {
      set(gl, 'left', ''); set(gl, 'top', ''); set(this.pan, 'bottom', '');
      set(el, 'left', (this.gx * innerWidth).toFixed(1) + 'px'); set(el, 'top', Math.round(Math.min(H * .735, H - el.offsetHeight - 30)) + 'px');
    }
  }
  // Names around the sphere, kept clear of it, of each other and of the caption.
  labels(dt, f, nm, shown, calm) {
    const e = this.e, o = e.project([0, 0, 0]), W = e.cssW, H = e.cssH, R = Math.min(H * .375, W * .27), edge = e.project([1.04, 0, 0]), Rs = Math.abs(edge.x - o.x), top = 38, bottom = H * .735 - 48, panel = this.live.panel(), there = clamp(this.s.names.x);
    const seen = new Set(), counts = {}; shown.forEach(s => counts[s.project] = (counts[s.project] || 0) + 1);
    const items = shown.map((ses, i) => {
      seen.add(ses.id); let it = this.lab.get(ses.id);
      if (!it) { const el = make('div', 'm-l'), b = make('b'), t = make('em'), sp = make('span'); el.append(b, t, sp); const path = document.createElementNS('http://www.w3.org/2000/svg', 'path'); this.svg.append(path); this.root.insertBefore(el, this.more); it = { el, b, t, sp, path, x: null, y: 0 }; this.lab.set(ses.id, it); }
      if (it.b.textContent !== ses.project) { it.b.textContent = ses.project; it.b.dir = 'auto'; }
      const title = counts[ses.project] > 1 && ses.title !== ses.project ? ses.title : ''; if (it.t.textContent !== title) { it.t.textContent = title; it.t.dir = 'auto'; } it.t.hidden = !title;
      const word = this.live.lineOf(ses.id); if (it.sp.textContent !== word) it.sp.textContent = word;
      const cls = 'm-l ' + ses.state; if (it.el.className !== cls) it.el.className = cls;
      const a = e.project(V.mul(this.art.dirs[i] || [0, 0, 1], 1.03), this.md); let dx = a.x - o.x, dy = a.y - o.y; const L = Math.hypot(dx, dy) || 1; dx /= L; dy /= L;
      const side = Math.abs(dx) < .22 ? 0 : Math.sign(dx);
      return { it, i, a, dx, dy, side, h: title ? 70 : 50, y: side ? clamp(o.y + dy * R, top, bottom) : clamp(o.y + (dy < .2 ? -R : R), top, bottom) };
    });
    for (const [id, it] of this.lab) if (!seen.has(id)) { it.el.remove(); it.path.remove(); this.lab.delete(id); }
    const rest = this.live.hidden();
    if (rest) { this.more.textContent = `and ${rest} more`; items.push({ side: 1, h: 30, y: bottom, dx: .8, extra: true }); }
    this.more.hidden = !rest;
    for (const side of [-1, 1]) {
      const col = items.filter(x => x.side === side).sort((p, q) => (p.extra ? 1 : q.extra ? -1 : p.y - q.y));
      for (let k = 1; k < col.length; k++) col[k].y = Math.max(col[k].y, col[k - 1].y + (col[k - 1].h + col[k].h) / 2 + 8);
      for (let k = col.length - 1, limit = bottom; k >= 0; k--) { col[k].y = Math.min(col[k].y, limit); if (k) limit = col[k].y - (col[k - 1].h + col[k].h) / 2 - 8; }
    }
    for (const m of items) {
      const half = Math.sqrt(Math.max(0, Rs * Rs - (m.y - o.y) ** 2));
      let x = m.side ? o.x + m.side * Math.max(Math.abs(m.dx) * R * 1.18, half + 34) : o.x + m.dx * R * 1.18;
      if (m.side && (m.side > 0 ? W - x : x) - 14 < 180) x = m.side > 0 ? W - 194 : 194;
      if (m.extra) { this.more.style.transform = `translate(${x.toFixed(1)}px,${m.y.toFixed(1)}px) translate(0,-50%)`; this.more.style.opacity = (panel ? 0 : there * (calm ? 1 : clamp(this.boot * 1.3 - 1))).toFixed(2); continue; }
      const it = m.it, k = it.x === null || calm ? 1 : Math.min(1, dt * 9); it.x = it.x === null ? x : lerp(it.x, x, k); it.y = k === 1 ? m.y : lerp(it.y, m.y, k);
      const named = nm.includes(m.i), show = there * (panel ? 0 : nm.length && !named ? .6 : 1) * (calm ? 1 : clamp(this.boot * 1.3 - 1 - m.i * .06));
      it.el.style.transform = `translate(${it.x.toFixed(1)}px,${it.y.toFixed(1)}px) translate(${m.side === 0 ? -50 : m.side > 0 ? 0 : -100}%,-50%)`; it.el.style.textAlign = m.side === 0 ? 'center' : m.side > 0 ? 'left' : 'right'; it.el.style.opacity = show.toFixed(2);
      const ex = it.x - m.side * 10, ey = m.side === 0 ? it.y + (it.y < o.y ? m.h / 2 + 2 : -m.h / 2 - 2) : it.y, a = m.a;
      it.path.setAttribute('d', `M${a.x.toFixed(1)} ${a.y.toFixed(1)}L${(m.side === 0 ? a.x : ex - m.side * 24).toFixed(1)} ${ey.toFixed(1)}L${ex.toFixed(1)} ${ey.toFixed(1)}`); it.path.style.opacity = (show * .55).toFixed(2); it.path.setAttribute('class', shown[m.i].state);
    }
  }
  side(panel) {
    const key = panel ? JSON.stringify(panel) : '';
    if (panel && key !== this.key) { this.key = key; this.pan.textContent = ''; this.pan.classList.remove('decided'); this.pan.append(buildPanel(panel, this.live, (yes, id) => this.hooks.choose(yes, id))); this.pan.dataset.kind = panel.kind; const pre = this.pan.querySelector('pre'); if (pre) this.pan.querySelector('.longer').hidden = pre.scrollHeight <= pre.clientHeight + 1; }
    if (panel && panel.kind === 'session') { const n = this.pan.querySelector('.state'); if (n) { const t = this.live.lineOf(panel.session.id, panel.session); if (n.textContent !== t) n.textContent = t; } }
    const a = clamp(this.s.panel.x * 1.5 - .4); this.pan.style.opacity = a.toFixed(2); this.pan.style.visibility = a > 0 ? 'visible' : 'hidden'; this.pan.style.pointerEvents = panel && a > .5 ? 'auto' : 'none';
    if (!panel && a === 0 && this.key) this.clearSide();
  }
  clearSide() { this.key = ''; this.pan.textContent = ''; }
  // The mockup's picture was 52px shorter than the window, under its bar of buttons; 975 gives the same light.
  fine() { const e = this.e; return lerp(clamp(Math.pow(Math.min(e.cssH / 975, e.cssW / 1470), 1.3), .65, 1), 1, clamp(this.s.panel.x)); }
  render(calm) {
    const { e, live, s } = this, t = this.boot, k = clamp(t / 1.6), o = clamp(s.open.x, 0, 1), l = e.level, R = this.R.clear(), shown = live.shown();
    const ring = (r, tilt, spin, n, a, w, skip) => { const M = M4.rx(tilt), q = i => { const x = i / n * TAU + spin; return M4.apply(M, [r * Math.cos(x), 0, r * Math.sin(x)]); }; for (let i = 0; i < n; i++) { if (i % skip === skip - 1 || i / n > k) continue; const p = q(i), z = q(i + 1), al = a * lerp(.25, 1, smooth(-1.2, 1.2, p[2])); R.line(p, z, [1, .62, .24, al], w); if (i % skip === 0) R.line(p, V.mul(p, 1.035), [1, .72, .34, al], w); if (i % (skip * 2) === 1) R.line(V.mul(p, 1.035), V.mul(z, 1.035), [1, .72, .34, al * 1.2], w * 1.5); } }, spin = calm ? 0 : t;
    ring(1.26 + l * .05, .42, spin * .05, 96, .32, 1, 12); ring(1.42 + l * .09, -.30, -spin * .035, 72, .22, 1, 9);
    e.begin(this.vm);
    const uSt = pad(shown.map(x => STATE_N[x.state] ?? 0), 3), uFoc = pad(shown.map(x => this.spring(x.id).foc.x), 0), uHot = pad(shown.map(x => this.spring(x.id).hot.x), 0);
    const draw = (art, part) => {
      const dirs = pad(art.dirs, [0, 0, -9]).flat(), stale = art !== this.art;
      const common = { uSt, uFoc: stale ? pad([], 0) : uFoc, uHot, uDirs: dirs, uAny: s.any.x, uThink: s.think.x, uWave: this.wave, uWaveAt: this.waveAt, uFocusZ: s.zoom.x - .58 };
      const inner = { ...common, uModel: M4.mul(this.md, M4.scale(NEURON)), uIn: clamp((t - .5) / 1.6), uHeart: lerp(.5, 1, o), uDof: lerp(3, 8, o), uSize: art.size };
      const crowd = lerp(art.size, 1, o);   // more knots pack more light into the same sphere
      e.draw(art.L, this.lm, { ...inner, uGain: this.fine() * lerp(.62, .95, o) * crowd * part }); e.draw(art.P, this.pm, { ...inner, uGain: this.fine() * lerp(.70, .92, o) * crowd * part });
      const shell = { ...common, uModel: this.md, uAt: this.at, uOpen: o, uBand: live.bands, uIn: clamp(t / 1.5), uDof: 5 * o, uTight: art.tight };
      e.draw(art.SL, this.sl, { ...shell, uGain: this.fine() * .92 * part }); e.draw(art.SP, this.spm, { ...shell, uGain: this.fine() * .75 * part });
    };
    draw(this.art, this.mix); if (this.old) draw(this.old, 1 - this.mix);
    e.draw(R, this.pl, { uModel: M4.rx(s.pit.x * .4), uGain: 1 - o * .75 });
    e.end({ bgA: [.017, .008, .007], bgB: [.022, .009, .007], glow: [.110 + l * .11, .034 + l * .034, .013 + l * .009], glowAt: [this.gx || .5, this.gy || .55], glowR: .46, bloom: .58, spread: .95, vig: .57, ca: .006, grain: .02 });
  }
}
