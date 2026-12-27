// Four takes on Mind. Each keeps the glowing, living core but gives it a different body.
'use strict';

const STATE_N = { quiet: 0, working: 1, waiting: 2, done: 3 };

// Square-cornered traces walked over an inflated cube, as in the original Mind.
function circuitBall(L, P, o) {
  const r = rng(o.seed), G = o.G, faces = [(u, v) => [u, v, 1], (u, v) => [-u, v, -1], (u, v) => [1, v, -u], (u, v) => [-1, v, u], (u, v) => [u, 1, -v], (u, v) => [u, -1, v]];
  const pt = (f, i, j, R) => { const s = x => Math.tan((x / G) * Math.PI / 4); return V.mul(V.norm(faces[f](s(i), s(j))), R); };
  for (const [R, count, zv] of o.shells) for (let f = 0; f < 6; f++) {
    const used = new Set(), key = (i, j) => i * 1000 + j;
    for (let t = 0; t < count; t++) {
      let i = Math.round((r() * 2 - 1) * G), j = Math.round((r() * 2 - 1) * G), d = Math.floor(r() * 4), n = 4 + Math.floor(r() * r() * 26), u = 0, steps = 0; if (used.has(key(i, j))) continue;
      const ex = [0, r(), zv, r()], wid = r() < .16 ? 1.8 : 1, al = .28 + r() * .32; let p = pt(f, i, j, R);
      while (n-- > 0) { if (r() < .3) d = (d + (r() < .5 ? 1 : 3)) % 4; const ni = i + [1, 0, -1, 0][d], nj = j + [0, 1, 0, -1][d]; if (Math.abs(ni) > G || Math.abs(nj) > G || used.has(key(ni, nj))) { d = (d + 1) % 4; continue; } used.add(key(ni, nj)); const q = pt(f, ni, nj, R); L.line(p, q, [1, 1, 1, al], wid, ex, u, u + .1); u += .1; p = q; i = ni; j = nj; steps++; }
      if (steps > 1) { P.point(p, 2.2 + r() * 1.4, [1, 1, 1, .8], ex); if (r() < .1) L.line(p, V.mul(p, .6), [1, 1, 1, .22], 1, ex, u, u + .5); }
    }
  }
}

// One glowing ball: its own state, and it can open into two halves.
const BALL = `uniform float uS, uF, uH, uDim, uThink, uIn, uSplit, uBand[24]; uniform vec3 uLo, uHi, uPeak, uAsk;
  vec3 deform(vec3 p, vec4 e, float u){ vec3 n = normalize(p); float r = length(p); int b = int(clamp(abs(n.y) * 23., 0., 23.));
    float g = clamp(uIn * 1.6 - e.w * .6, 0., 1.); g = 1. - pow(1. - g, 3.); r *= mix(1.5, 1., g) * (1. + uBand[b] * .10 * (.4 + e.z * .6) + uLevel * .02 - uThink * .05);
    float a = uThink * (e.z - .45) * 1.5 * sin(uTime * 2.1), c = cos(a), s = sin(a); n = vec3(c * n.x + s * n.z, n.y, c * n.z - s * n.x);
    vec3 q = n * r; q.y += sign(p.y) * uSplit * smoothstep(.45, .75, e.z) * .30; return q; }
  vec4 tint(vec4 c, vec3 p, vec4 e, float u){ float sp = (uS < .5 ? 0. : uS < 1.5 ? .42 : uS < 2.5 ? 0. : .07) + uThink * 1.3, x = fract(u * .55 - uTime * sp + e.y), pulse = exp(-x * 9.) * step(.001, sp);
    vec3 col = mix(uLo, uHi, e.z); float a = c.a * (.5 + e.z * .3) + pulse * .9; col = mix(col, uPeak, pulse * .8);
    col = mix(col, uAsk, uH * .85); a *= 1. + uH * .35 * sin(uTime * 2.4); if (uS < .5) a *= .38; a *= mix(1., 1.35, uSplit * (1. - e.z));
    float z = (uModel * vec4(p, 0.)).z / length(uModel[0].xyz); a *= mix(.15, 1., smoothstep(-.75, .65, z)); return vec4(col, a * uDim * clamp(uIn * 1.6 - e.w * .6, 0., 1.)); }`;

class Kin {
  constructor(e, root, dir, cls) {
    Object.assign(this, { e, root, dir }); const S = (v, r, d) => new Spring(v, r, d);
    this.dirs = [[-58, 20], [-27, -30], [4, 33], [33, -22], [62, 16]].map(([a, b]) => polar(a * DEG, b * DEG, 1).map((v, i) => i === 2 ? -v : v));
    this.s = { yaw: S(0, 1), pit: S(0, 1), zoom: S(4.75, 1), sx: S(0, .9), sy: S(.17, .9), any: S(0, .5), think: S(0, .5), panel: S(0, .4), tests: S(0, 1), open: S(0, 1.15), fix: S(0, .8), plot: S(0, .6), land: S(0, .85, .82) };
    this.foc = SESSIONS.map(() => S(0, .6)); this.hot = SESSIONS.map(s => S(s.state === 'waiting' ? 1 : 0, .9)); this.boot = 0; this.wave = -1; this.pl = e.lineMaterial(); this.R = e.batch('line'); this.build(); this.dom(cls);
  }
  dom(cls) {
    this.root.className = 'layer mind ' + cls; this.root.innerHTML = `<svg class="m-lines" aria-hidden="true">${SESSIONS.map(() => '<path/>').join('')}</svg>${SESSIONS.map(s => `<button class="m-l" data-id="${s.id}"><b>${s.repo}</b><span></span></button>`).join('')}<section class="m-panel" aria-live="polite"></section><div class="cap"></div>`;
    this.lab = [...this.root.querySelectorAll('.m-l')]; this.paths = [...this.root.querySelectorAll('path')]; this.pan = this.root.querySelector('.m-panel'); this.cap = new Caption(this.root.querySelector('.cap'), this.dir); this.key = '';
    this.lab.forEach(b => b.onclick = () => app.ask({ ledger: 'ledger', atlas: 'atlas' }[b.dataset.id] || 'overview'));
  }
  enter() { this.boot = 0; this.wave = -1; }
  on_(k, v) { if (k === 'cue' && v === 'approve') this.wave = 0; }
  st(i) { return STATE_N[this.dir.stateOf(SESSIONS[i].id)]; }
  heart() { return [0, 0, 0]; }
  reach() { return Math.min(this.e.cssH * .375, this.e.cssW * .27); }
  update(dt) {
    const d = this.dir, f = d.focus(), nm = d.named(), s = this.s, e = this.e; this.f = f; this.nm = nm; this.still = app.calm; this.boot += dt; if (this.wave >= 0) { this.wave += dt * 1.7; if (this.wave > 4) this.wave = -1; }
    const past = d.mode === 'idle' || d.line === 'go' || d.line === 'done'; s.any.to = f || nm.length ? 1 : 0; s.think.to = d.mode === 'thinking' ? 1 : 0; s.panel.to = s.open.to = f ? 1 : 0; s.sy.to = f ? .20 : .17;
    s.tests.to = f === 'ledger' && (d.has('tests') || past) ? TESTS.passed / TESTS.total : 0; s.fix.to = f === 'ledger' && (d.has('fix') || past) ? 1 : 0; s.plot.to = f === 'atlas' && (d.has('column') || past) ? 1 : 0; s.land.to = d.approved ? 1 : 0;
    this.foc.forEach((x, i) => { x.to = SESSIONS[i].id === f || nm.includes(SESSIONS[i].id) ? 1 : 0; x.step(dt); }); this.hot.forEach((x, i) => { x.to = this.st(i) === 2 ? 1 : 0; x.step(dt); });
    s.sx.to = f ? -.78 * clamp(e.cssW / e.cssH / 1.6, .6, 1.15) : 0; this.aim(dt, f, nm); for (const k in s) s[k].step(dt);
    this.vm = M4.mul(M4.persp(38 * DEG, e.cssW / e.cssH, .1, 40), M4.move(s.sx.x, s.sy.x, -s.zoom.x)); e.view = this.vm; this.models && this.models(); const g = e.project(this.heart()); this.gx = g.x / e.cssW; this.gy = 1 - g.y / e.cssH;
    this.cap.update(); this.text(f, nm);
  }
  // Turn towards whatever he is talking about.
  face(f, nm, amount) { const look = f || (nm.length === 1 ? nm[0] : null), c = look ? this.dirs[byId[look].i] : null, part = f ? amount : .38, sway = this.still ? 0 : Math.sin(this.boot * .21) * .1; this.s.yaw.to = (c ? -Math.atan2(c[0], c[2]) * part : 0) + sway * (f ? .5 : 1) + (this.still ? 0 : app.ptr.x * .1); this.s.pit.to = (c ? Math.asin(c[1]) * part * .85 : 0) + (this.still ? 0 : app.ptr.y * .07); }
  fine() { const e = this.e; return lerp(clamp(Math.pow(Math.min(e.cssH / 919, e.cssW / 1470), 1.3), .65, 1), 1, this.s.panel.x); }
  text(f, nm) {
    const e = this.e, d = this.dir, o = e.project(this.heart()), R = this.reach();
    SESSIONS.forEach((ses, i) => {
      const id = ses.id, a = this.spot(i, o); let dx = a.x - o.x, dy = a.y - o.y; if (a.dx !== undefined) { dx = a.dx; dy = a.dy; } const L = Math.hypot(dx, dy) || 1; dx /= L; dy /= L;
      const side = Math.abs(dx) < .22 ? 0 : Math.sign(dx), x = a.lx ?? o.x + dx * R * 1.18, y = a.ly ?? Math.max(44, o.y + dy * R), el = this.lab[i], hot = nm.includes(id), show = (f ? 0 : nm.length && !hot ? .6 : 1) * clamp(this.boot * 1.3 - 1 - i * .1);
      el.style.transform = `translate(${x.toFixed(1)}px,${y.toFixed(1)}px) translate(${side === 0 ? -50 : side > 0 ? 0 : -100}%,-50%)`; el.style.textAlign = side === 0 ? 'center' : side > 0 ? 'left' : 'right'; el.style.opacity = show.toFixed(2); el.style.pointerEvents = show > .3 ? 'auto' : 'none'; el.className = 'm-l ' + d.stateOf(id);
      const t = d.wordOf(id) + (d.stateOf(id) === 'quiet' ? ' ' : ', ') + d.sinceOf(id); if (el.lastChild.textContent !== t) el.lastChild.textContent = t;
      const p = this.paths[i], ex = x - side * 10, ey = side === 0 ? y + (dy < 0 ? 26 : -26) : y; p.setAttribute('d', a.bare ? '' : `M${a.x.toFixed(1)} ${a.y.toFixed(1)}L${(side === 0 ? a.x : ex - side * 24).toFixed(1)} ${ey.toFixed(1)}L${ex.toFixed(1)} ${ey.toFixed(1)}`); p.style.opacity = (show * .55).toFixed(2); p.setAttribute('class', d.stateOf(id));
    });
    if (f && f !== this.key) { this.key = f; this.pan.innerHTML = Panels[f](d); this.pan.querySelectorAll('[data-ask]').forEach(b => b.onclick = () => app.ask(b.dataset.ask)); } if (this.key) Panels.sync(this.pan, d, this.s.tests.x);
    this.pan.style.opacity = clamp(this.s.panel.x * 1.5 - .4).toFixed(2); this.pan.style.pointerEvents = this.s.panel.x > .6 ? 'auto' : 'none';
  }
}

// ---------------------------------------------------------------- Reactor
// Five gimbal rings around a white-hot core. Ask about one and they all swing flat into an arc reactor.
class Reactor extends Kin {
  constructor(e, root, dir) { super(e, root, dir, 'reactor'); }
  build() {
    const e = this.e, r = rng(2008); this.rad = [1.24, .90, .73, 1.07, .57]; this.tilt = [[1.12, .35], [1.25, -.62], [.62, .95], [.95, -1.02], [1.35, .2]]; this.spin = [0, .4, 1, 2, 3]; this.rate = SESSIONS.map(() => new Spring(0, 1.2)); this.aimAt = [168, 218, 92, -38, 22].map(a => a * DEG);
    const glsl = `uniform float uS, uF, uH, uAny, uThink, uPlug, uIn, uWave;
      vec3 deform(vec3 p, vec4 e, float u){ if (e.w > .5) p.xy *= 1. + .20 * uPlug; float g = 1. - pow(1. - uIn, 4.); p.xy *= mix(1.7, 1., g) * (1. + uLevel * .015); return p; }
      vec4 tint(vec4 c, vec3 p, vec4 e, float u){ float sp = (uS < .5 ? 0. : uS < 1.5 ? .22 : uS < 2.5 ? 0. : .05) + uThink * .9, x = fract(u - uTime * sp + e.y), pulse = exp(-x * 8.) * step(.001, sp);
        vec3 col = mix(vec3(.10, .46, .95), vec3(.52, .86, 1.), e.z); float a = c.a * (.7 + .3 * e.z) + pulse * .55 * c.a; col = mix(col, vec3(.93, .98, 1.), pulse * .7 + uF * .35);
        vec3 ask = vec3(1., .56, .16); col = mix(col, ask, uH * .9); a *= 1. + uH * (.25 + .30 * sin(uTime * 2.4)); if (e.w > .5) { col = mix(col, vec3(1., .86, .62), uPlug * .6); a *= 1. + uPlug * .8; }
        if (uS < .5) a *= .36; a *= mix(1., mix(.34, 1.5, uF), uAny); float w = length(p.xy) - uWave * .6; a += exp(-w * w * 90.) * step(0., uWave) * c.a * 1.6;
        float z = (uModel * vec4(p, 0.)).z; a *= mix(.30, 1., smoothstep(-.9, .5, z)); return vec4(col, a * uIn); }`;
    this.lm = e.lineMaterial(glsl); this.fm = e.faceMaterial(glsl); this.bm = e.lineMaterial(BALL); this.bp = e.pointMaterial(BALL);
    this.rings = this.rad.map((q, k) => {
      const L = e.batch('line', false), F = e.batch('face', false), N = 192, W = .115, D = .035, gap = k === 1 ? [40, 62] : null, at = (a, rr, z) => [rr * Math.cos(a), rr * Math.sin(a), z], ang = i => i / N * TAU;
      for (let i = 0; i < N; i++) { const plug = gap && i >= gap[0] && i < gap[1] ? 1 : 0, a = ang(i), b = ang(i + 1), ex = [k, 0, .9, plug], u = i / N, v = (i + 1) / N; if (!plug && k === 2 && i % 48 === 47) continue;
        for (const z of [-D, D]) { L.line(at(a, q, z), at(b, q, z), [1, 1, 1, .62], 1.3, ex, u, v); L.line(at(a, q + W, z), at(b, q + W, z), [1, 1, 1, .72], 1.6, ex, u, v); }
        F.tri(at(a, q, D), at(b, q, D), at(b, q + W, D), [1, 1, 1, .05], ex); F.tri(at(a, q, D), at(b, q + W, D), at(a, q + W, D), [1, 1, 1, .05], ex);
        if (i % 4 === 0) L.line(at(a, q + W, D), at(a, q + W * (i % 16 ? .84 : .62), D), [1, 1, 1, .5], 1, ex, u, u); if (i % 24 === 0 || gap && (i === gap[0] || i === gap[1])) { L.line(at(a, q, D), at(a, q + W, D), [1, 1, 1, .7], 1.4, ex, u, u); L.line(at(a, q + W, -D), at(a, q + W, D), [1, 1, 1, .6], 1, ex, u, u); } }
      for (let t = 0; t < 46 + q * 70; t++) { let i = Math.floor(r() * N), j = 1 + Math.floor(r() * 3), n = 3 + Math.floor(r() * 10); const ex = [k, r() * .3, r() * .7, 0], lv = x => q + W * (.12 + x * .17); while (n-- > 0) { const plug = gap && i >= gap[0] - 1 && i <= gap[1]; if (plug) break; if (r() < .3) { const nj = clamp(j + (r() < .5 ? 1 : -1), 0, 4); L.line(at(ang(i), lv(j), D), at(ang(i), lv(nj), D), [1, 1, 1, .5], 1, ex, i / N, i / N); j = nj; } else { L.line(at(ang(i), lv(j), D), at(ang(i + 1), lv(j), D), [1, 1, 1, .5], 1, ex, i / N, (i + 1) / N); i = (i + 1) % N; } } }
      return { L, F };
    });
    this.B = e.batch('line', false); this.BP = e.batch('point', false); circuitBall(this.B, this.BP, { seed: 12, G: 12, shells: [[1, 30, 1], [.78, 20, .6], [.5, 12, .2]] });
  }
  look() { const l = this.dir.level; return { bgA: [.004, .010, .020], bgB: [.006, .012, .022], glow: [.035 + l * .06, .090 + l * .12, .145 + l * .14], glowAt: [this.gx || .5, this.gy || .55], glowR: .40, bloom: .62, spread: .95, vig: .55, ca: .006, grain: .02 }; }
  aim(dt, f) { const s = this.s; s.zoom.to = f ? 5.75 : 5.0; if (f) s.sy.to = .27; s.yaw.to = this.still ? 0 : app.ptr.x * .16 + Math.sin(this.boot * .23) * .12 * (f ? .7 : 1); s.pit.to = this.still ? 0 : app.ptr.y * .12 + Math.sin(this.boot * .17) * .07; this.rate.forEach((x, i) => { x.to = this.still ? 0 : [0, .22, 0, .03][this.st(i)] * (i % 2 ? -1 : 1); this.spin[i] += x.step(dt) * dt; }); }
  models() { const s = this.s, k = 1 - s.open.x, all = M4.mul(M4.rx(s.pit.x), M4.ry(s.yaw.x)), t = this.still ? 0 : this.boot; this.all = all; this.M = this.tilt.map(([a, b], i) => M4.mul(M4.mul(M4.move(0, 0, s.open.x * this.foc[i].x * .16), all), M4.mul(M4.mul(M4.rx(-a * k + Math.sin(t * .13 + i) * .05 * k), M4.ry(b * k + Math.sin(t * .11 + i * 2) * .06 * k)), M4.rz(this.spin[i])))); }
  reach() { return super.reach() * 1.08; }
  // The point on each ring that lies furthest in the direction of its label.
  spot(i, o) { const c = Math.cos(this.aimAt[i]), s = -Math.sin(this.aimAt[i]); let best = null, m = -1e9; for (let j = 0; j < 40; j++) { const a = j / 40 * TAU, q = this.rad[i] + .115, p = this.e.project([q * Math.cos(a), q * Math.sin(a), 0], this.M[i]), v = (p.x - o.x) * c + (p.y - o.y) * s - Math.abs((p.x - o.x) * s - (p.y - o.y) * c) * .6; if (v > m) { m = v; best = p; } } const k = (this.was = this.was || []); const w = k[i] = k[i] ? { x: lerp(k[i].x, best.x, .12), y: lerp(k[i].y, best.y, .12) } : { x: best.x, y: best.y }; return { x: w.x, y: w.y, dx: c, dy: s }; }
  render() {
    const e = this.e, d = this.dir, s = this.s, R = this.R.clear(), k = clamp(this.boot / 1.6), l = d.level; e.level = l; const at = (a, q, z = 0) => [q * Math.cos(a), q * Math.sin(a), z], ice = [.62, .90, 1];
    for (let i = 0; i < 10; i++) { const a = i / 10 * TAU, w = .22; for (const z of [-.03, .03]) { for (const [q, b] of [[.40, w], [.50, w * .86]]) for (let j = 0; j < 4; j++) R.line(at(a - b + j * b / 2, q, z), at(a - b + (j + 1) * b / 2, q, z), [...ice, lerp(.5, .85, s.open.x) * k], 1.8); for (const g of [-1, 1]) R.line(at(a + g * w, .40, z), at(a + g * w * .86, .50, z), [...ice, .7 * k], 1.5); } for (let j = -3; j <= 3; j++) R.line(at(a + j * .05, .415, .03), at(a + j * .05, .485, .03), [...ice, .35 * k], 1); }
    for (let i = 0; i < 96; i++) { const a = i / 96 * TAU, b = d.bands[Math.min(23, Math.floor(Math.abs(((i / 96 + .75) % 1) * 2 - 1) * 24))]; R.line(at(a, .325, .04), at(a, .335 + b * .10, .04), [.9, .98, 1, (.35 + b) * k], 1.6); }
    e.begin(this.vm); const face = M4.mul(M4.rx(s.pit.x), M4.ry(s.yaw.x));
    SESSIONS.forEach((_, i) => { const u = { uModel: this.M[i], uS: this.st(i), uF: this.foc[i].x, uH: this.hot[i].x, uAny: s.any.x, uThink: s.think.x, uPlug: i === 1 ? (1 - s.land.x) * lerp(.45, this.f === 'atlas' ? 1 : .15, s.open.x) : 0, uIn: clamp(this.boot / 1.4 - i * .12), uWave: this.wave, uGain: this.fine() }; e.draw(this.rings[i].F, this.fm, u); e.draw(this.rings[i].L, this.lm, u); });
    e.draw(R, this.pl, { uModel: face, uGain: lerp(1, .75, s.panel.x) }); const u = { uModel: M4.mul(M4.mul(face, M4.ry(this.still ? 0 : this.boot * .25)), M4.scale(.29 * (1 + l * .10))), uS: 1, uH: 0, uF: 0, uDim: lerp(.62, .95, s.open.x), uThink: s.think.x, uIn: k, uSplit: 0, uBand: d.bands, uLo: [.25, .65, 1], uHi: [.72, .93, 1], uPeak: [1, 1, 1], uAsk: [1, 1, 1] }; e.draw(this.B, this.bm, u); e.draw(this.BP, this.bp, u);
    // The chosen ring becomes a dial: how far the work has got.
    if (s.open.x > .02 && this.f) { const i = byId[this.f].i, P = this.rad[i] + .17, D = this.R2 = (this.R2 || e.batch('line')).clear(), done = i === 0 ? s.tests.x : s.land.x * (d.landed ? 1 : .55), c = this.hot[i].x > .5 ? [1, .6, .2] : [.93, .98, 1]; for (let j = 0; j < 120; j++) { const a = Math.PI / 2 - j / 120 * TAU, on = j / 120 < done; D.line(at(a, P), at(a, P + (on ? .055 : .022)), [...(on ? c : [.4, .7, 1]), on ? .95 : .3], on ? 2.2 : 1); } e.draw(D, this.pl, { uModel: M4.mul(M4.move(0, 0, .16), face), uGain: clamp(s.open.x * 1.6 - .6) }); }
    e.end(this.look());
  }
}

// ---------------------------------------------------------------- Synapse
// The mind as living tissue. Five knots of neurons, one per session, and he takes you inside the one you ask about.
class Synapse extends Kin {
  constructor(e, root, dir) { super(e, root, dir, 'synapse'); }
  build() {
    const e = this.e, r = rng(415), n3 = () => { const y = r() * 2 - 1, a = r() * TAU, q = Math.sqrt(1 - y * y); return [q * Math.cos(a), y, q * Math.sin(a)]; }, reg = p => { let b = 0, m = -9; this.dirs.forEach((d, i) => { const q = V.dot(V.norm(p), d); if (q > m) { m = q; b = i; } }); return b; };
    const glsl = `uniform float uSt[5], uHot[5], uFoc[5]; uniform vec3 uDirs[5]; uniform float uAny, uThink, uIn, uWave, uTests, uHeart; uniform int uWaveAt;
      vec3 deform(vec3 p, vec4 e, float u){ float r = length(p); vec3 q = p + .014 * sin(uTime * vec3(.7, .9, .6) + p.yzx * 6.); q *= 1. + uLevel * .055 * sin(r * 10. - uTime * 11.) + uLevel * .03 - uThink * .05; return q * mix(.55, 1., 1. - pow(1. - uIn, 3.)); }
      vec4 tint(vec4 c, vec3 p, vec4 e, float u){ int k = int(e.x); float st = uSt[k], f = uFoc[k], near = 1. - smoothstep(.22, .52, distance(p, uDirs[k] * .64));
        float sp = (st < .5 ? 0. : st < 1.5 ? .55 : st < 2.5 ? .0 : .10) + uThink * 1.5, x = fract(u - uTime * sp * (.7 + e.z * .6) + e.y), pulse = exp(-x * 11.) * step(.001, sp);
        vec3 col = mix(vec3(.95, .20, .10), vec3(1., .64, .26), e.z); float a = c.a * (.6 + near * .6); a += pulse * (.35 + near * .5) * step(.01, e.w); col = mix(col, vec3(1., .93, .74), pulse * .85);
        float hot = uHot[k] * near; col = mix(col, vec3(.70, .88, 1.), hot); a *= mix(1., .34 + .10 * sin(uTime * 2.4), hot); if (st < .5) a *= mix(1., .32, near);
        float ok = k == 0 ? near * step(e.y, uTests) : 0.; col = mix(col, vec3(1., .92, .70), ok * .8); a *= 1. + ok * mix(.7, .05, step(.01, uHeart));
        if (uHeart > 0.) { float core = 1. - smoothstep(.05, .20, distance(p, uDirs[k] * .68)); a *= e.w > .85 ? 1.5 : mix(1., mix(.20, .11, ok), core * uHeart); if (e.w > .85) col = mix(col, vec3(1., .95, .82), .7 * (1. - hot)); } a *= mix(1., mix(.32, 1.3, f), uAny);
        float w = distance(p, uDirs[uWaveAt] * .64) - uWave * .6; a += exp(-w * w * 120.) * 1.1 * step(0., uWave);
        float z = (uModel * vec4(p, 0.)).z; a *= mix(.22, 1., smoothstep(-.85, .6, z)); return vec4(col, a * clamp(uIn * 2. - length(p) * .9, 0., 1.)); }`;
    this.lm = e.lineMaterial(glsl); this.pm = e.pointMaterial(glsl); const L = this.L = e.batch('line', false), P = this.P = e.batch('point', false), cells = [];
    this.dirs.forEach((c, k) => { for (let i = 0; i < 17; i++) cells.push({ p: V.add(V.mul(c, .64), V.mul(n3(), Math.pow(r(), .7) * .27)), k, big: i === 0 }); }); this.dirs.forEach((c, k) => cells.find(x => x.k === k && x.big).p = V.mul(c, .66)); for (let i = 0; i < 95; i++) { const p = V.mul(n3(), .25 + Math.pow(r(), .5) * .72); cells.push({ p, k: reg(p), big: false }); }
    const grow = (p, dir, n, w, ex, u) => { for (let i = 0; i < n; i++) { dir = V.norm(V.add(dir, V.mul(n3(), .48))); const q = V.add(p, V.mul(dir, .020 + r() * .020)); L.line(p, q, [1, 1, 1, .16 + w * .15], Math.max(.8, w), ex, u, u + .06); u += .06; p = q; w *= .87; if (r() < .20 && n - i > 2) grow(p, V.norm(V.add(dir, V.mul(n3(), .9))), n - i - 2, w * .8, ex, u); } P.point(p, 1.6 + r(), [1, 1, 1, .5], ex); };
    for (const c of cells) { const z = r(), ex = [c.k, r(), z, .5], n = c.big ? 11 : 4 + Math.floor(r() * 4); for (let i = 0; i < n; i++) grow(c.p, n3(), c.big ? 11 : 6 + Math.floor(r() * 5), c.big ? 2.6 : 1.7, ex, 0); P.point(c.p, c.big ? 15 : 5 + r() * 4, [1, 1, 1, c.big ? 1 : .8], ex); P.point(c.p, c.big ? 34 : 14, [1, 1, 1, .14], ex); }
    for (let t = 0; t < 330; t++) { const a = cells[Math.floor(r() * cells.length)], pool = r() < .6 ? cells.filter(x => x.k === a.k) : cells, b = pool[Math.floor(r() * pool.length)]; if (a === b) continue; const m = V.add(V.mul(V.add(a.p, b.p), .5 * (.72 + r() * .3)), V.mul(n3(), .10)), ex = [a.k, r(), r() * .9, .8], N = 18, at = x => V.add(V.add(V.mul(a.p, (1 - x) * (1 - x)), V.mul(m, 2 * x * (1 - x))), V.mul(b.p, x * x)); for (let i = 0; i < N; i++) L.line(at(i / N), at((i + 1) / N), [1, 1, 1, .15], 1, ex, i / N * .9, (i + 1) / N * .9); }
    for (let i = 0; i < 1100; i++) { const R = .2 + Math.pow(r(), .5) * 1.5, p = V.mul(n3(), R); P.point(p, .9 + r() * 1.3, [1, 1, 1, .10 + r() * .16], [reg(p), r(), r(), 0]); }
  }
  look() { const l = this.dir.level; return { bgA: [.016, .006, .008], bgB: [.022, .008, .010], glow: [.115 + l * .11, .030 + l * .030, .022 + l * .012], glowAt: [this.gx || .5, this.gy || .55], glowR: .46, bloom: .62, spread: .95, vig: .6, ca: .007, grain: .022 }; }
  aim(dt, f, nm) { this.face(f, nm, .95); const s = this.s; s.zoom.to = f ? 2.35 : 4.15; if (f) { s.sx.to *= .52; s.sy.to = .12; } }
  models() { this.md = M4.mul(M4.rx(this.s.pit.x), M4.ry(this.s.yaw.x)); }
  spot(i) { return this.e.project(V.mul(this.dirs[i], .74), this.md); }
  render() { const e = this.e, d = this.dir, s = this.s; e.level = d.level; e.begin(this.vm); const u = { uModel: this.md, uSt: SESSIONS.map((_, i) => this.st(i)), uFoc: this.foc.map(x => x.x), uHot: this.hot.map(x => x.x), uDirs: this.dirs.flat(), uAny: s.any.x, uThink: s.think.x, uIn: clamp(this.boot / 1.7), uWave: this.wave, uWaveAt: 1, uTests: s.tests.x, uDof: lerp(4, 9, s.open.x), uFocusZ: s.zoom.x - .62, uGain: this.fine() * 1.05 }; e.draw(this.L, this.lm, u); e.draw(this.P, this.pm, u); e.end(this.look()); }
}

// ---------------------------------------------------------------- Unfold
// The sphere peels open into a map of circuit streets. Changed files stand up as towers; a new column lands on its plot.
class Unfold extends Kin {
  constructor(e, root, dir) { super(e, root, dir, 'unfold'); }
  build() {
    const e = this.e, r = rng(1987); this.ll = this.dirs.map(d => [Math.atan2(d[0], d[2]), Math.asin(d[1])]); this.atx = new Spring(0, .9); this.aty = new Spring(0, .9);
    const glsl = `uniform mat4 uSph, uPln; uniform vec2 uAt; uniform float uSt[5], uHot[5], uFoc[5], uBand[24]; uniform vec3 uDirs[5]; uniform float uOpen, uAny, uThink, uWave, uIn; uniform int uWaveAt;
      vec2 ll(vec3 n){ return vec2(atan(n.x, n.z), asin(clamp(n.y, -1., 1.))); }
      float peel(vec2 m){ float x = clamp(uOpen * 2.1 - length(m) * .36, 0., 1.); return x * x * (3. - 2. * x); }
      vec3 deform(vec3 p, vec4 e, float u){ vec3 n = normalize(p); float r = length(p); vec2 m = ll(n) - uAt; int b = int(clamp(abs(n.y) * 23., 0., 23.));
        float g = 1. - pow(1. - clamp(uIn * 1.5 - e.y * .5, 0., 1.), 3.); vec3 s = n * (r + (r - 1.) * step(1.0001, r) * .3) * mix(1.5, 1., g) * (1. + uBand[b] * .08 + uLevel * .018 - uThink * .045);
        vec3 q = vec3(m, r > 1.0001 ? (r - 1.) * 1.15 : (r - 1.) * .55); q.z += uLevel * .012 * sin(length(m) * 14. - uTime * 9.); float o = peel(m); vec3 a = (uSph * vec4(s, 1.)).xyz, c = (uPln * vec4(q, 1.)).xyz; vec3 x = mix(a, c, o); x.z += sin(o * 3.1416) * .35; return x; }
      vec4 tint(vec4 c, vec3 p, vec4 e, float u){ int k = int(e.x); vec3 n = normalize(p); vec2 m = ll(n) - uAt; float st = uSt[k], f = uFoc[k], near = max(0., dot(n, uDirs[k])), o = peel(m);
        float sp = (st < .5 ? 0. : st < 1.5 ? .42 : st < 2.5 ? 0. : .07) + uThink * 1.3, x = fract(u * .55 - uTime * sp + e.y), pulse = exp(-x * 9.) * step(.001, sp);
        vec3 col = mix(vec3(1., .30, .10), vec3(1., .70, .34), e.z); float a = c.a * (.55 + e.z * .35) + pulse * .85 * c.a * 1.8; col = mix(col, vec3(1., .93, .76), pulse * .8);
        float knot = smoothstep(.86, .97, near), hot = uHot[k] * knot; col = mix(col, vec3(.74, .90, 1.), hot); a *= 1. + hot * (.35 + .35 * sin(uTime * 2.4)); if (st < .5) a *= mix(1., .36, smoothstep(.6, .85, near)); a *= mix(1., mix(.40, 1.2, f), uAny);
        float w = acos(clamp(dot(n, uDirs[uWaveAt]), -1., 1.)) - uWave * .7; a += exp(-w * w * 90.) * .8 * step(0., uWave) * c.a * 2.;
        float z = (uSph * vec4(n, 0.)).z, back = mix(.14, 1., smoothstep(-.75, .65, z)), far = exp(-dot(m, m) * 1.1); return vec4(col, a * mix(back, far, o) * clamp(uIn * 1.6 - e.y * .6, 0., 1.)); }`;
    this.lm = e.lineMaterial(glsl); this.pm = e.pointMaterial(glsl); this.fm = e.faceMaterial(glsl); this.pf = e.faceMaterial(); this.T = e.batch('face');
    const L = this.L = e.batch('line', false), P = this.P = e.batch('point', false), F = this.F = e.batch('face', false), S = 3.5 * DEG, NX = 50, NY = 20, at = (i, j, R) => { const a = i * S, b = j * S; return [Math.sin(a) * Math.cos(b) * R, Math.sin(b) * R, Math.cos(a) * Math.cos(b) * R]; }, reg = p => { const n = V.norm(p); let b = 0, m = -9; this.dirs.forEach((d, i) => { const q = V.dot(n, d); if (q > m) { m = q; b = i; } }); return b; };
    for (const [R, count, zv] of [[1, 900, 1], [.90, 420, .7], [.76, 230, .35], [.55, 110, .1]]) { const used = new Set(), key = (i, j) => i * 1000 + j;
      for (let t = 0; t < count; t++) { let i = Math.round((r() * 2 - 1) * NX), j = Math.round((r() * 2 - 1) * NY), d = Math.floor(r() * 4), n = 3 + Math.floor(r() * r() * 26), u = 0, steps = 0; if (used.has(key(i, j))) continue; const ex = [reg(at(i, j, 1)), r(), zv, 0], w = r() < .16 ? 2 : 1, al = .28 + r() * .3; let p = at(i, j, R);
        while (n-- > 0) { if (r() < .28) d = (d + (r() < .5 ? 1 : 3)) % 4; const ni = i + [1, 0, -1, 0][d], nj = j + [0, 1, 0, -1][d]; if (Math.abs(ni) > NX || Math.abs(nj) > NY || used.has(key(ni, nj))) { d = (d + 1) % 4; continue; } used.add(key(ni, nj)); const q = at(ni, nj, R); L.line(p, q, [1, 1, 1, al], w, ex, u, u + .1); u += .1; p = q; i = ni; j = nj; steps++; } if (steps > 1) P.point(p, 2.3 + r() * 1.5, [1, 1, 1, .7], ex); } }
    // Low blocks along the streets. Each district keeps a clear square in the middle.
    for (let t = 0; t < 520; t++) { const i = (r() * 2 - 1) * NX * .92, j = (r() * 2 - 1) * NY * .95, a = i * S, b = j * S; if (this.ll.some(q => Math.abs(q[0] - a) < .15 && Math.abs(q[1] - b) < .13)) continue; const w = .22 + r() * .36, h = 1 + .012 + Math.pow(r(), 3) * .11, w2 = .22 + r() * .36, ex = [reg(at(i, j, 1)), r(), .55, 0], C = [[-w, -w2], [w, -w2], [w, w2], [-w, w2]], top = C.map(c => at(i + c[0], j + c[1], h)), bot = C.map(c => at(i + c[0], j + c[1], 1)); for (let q = 0; q < 4; q++) { L.line(top[q], top[(q + 1) % 4], [1, 1, 1, .5], 1, ex, 0, .1); L.line(bot[q], top[q], [1, 1, 1, .3], 1, ex, 0, .1); } F.tri(top[0], top[1], top[2], [1, 1, 1, .10], ex); F.tri(top[0], top[2], top[3], [1, 1, 1, .10], ex); }
    for (const s of [-1, 1]) for (const [b, al] of [[74, .5], [80, .35]]) for (let i = 0; i < 96; i++) { if (i % 12 === 11) continue; const q = x => [Math.sin(x) * Math.cos(b * DEG), s * Math.sin(b * DEG), Math.cos(x) * Math.cos(b * DEG)], x = -Math.PI + i / 96 * TAU, y = x + TAU / 96 - .0001; L.line(q(x), q(y), [1, 1, 1, al], 1.2, [reg(q(x)), .2, .9, 0], 0, .1); }
  }
  look() { const l = this.dir.level; return { bgA: [.018, .009, .006], bgB: [.024, .012, .007], glow: [.105 + l * .10, .040 + l * .036, .012 + l * .008], glowAt: [this.gx || .5, this.gy || .55], glowR: .50, bloom: .56, spread: .95, vig: .55, ca: .005, grain: .02 }; }
  aim(dt, f, nm) { this.face(f, nm, 1); const s = this.s; s.zoom.to = f ? 4.0 : 5.0; if (f) { const q = this.ll[byId[f].i]; if (s.open.x < .02) { this.atx.snap(q[0]); this.aty.snap(q[1]); } this.atx.to = q[0]; this.aty.to = q[1]; s.sx.to *= .95; } this.atx.step(dt); this.aty.step(dt); }
  models() { const s = this.s; this.sph = M4.mul(M4.rx(s.pit.x), M4.ry(s.yaw.x)); this.pln = M4.mul(M4.move(0, -.34, 0), M4.mul(M4.mul(M4.rx(-56 * DEG + (this.still ? 0 : app.ptr.y * .10)), M4.rz(.42 + (this.still ? 0 : app.ptr.x * .16 + Math.sin(this.boot * .15) * .08))), M4.scale(2.7))); }
  spot(i) { return this.e.project(V.mul(this.dirs[i], 1.03), this.sph); }
  reach() { return super.reach() * 1.03; }
  box(x, y, w, z0, z1, c, a, fill, wid = 1.6) { const C = [[-w, -w], [w, -w], [w, w], [-w, w]], p = (q, z) => [x + q[0], y + q[1], z]; for (let i = 0; i < 4; i++) { const m = C[i], n = C[(i + 1) % 4]; this.R.line(p(m, z1), p(n, z1), [...c, a], wid); this.R.line(p(m, z0), p(n, z0), [...c, a * .7], wid); this.R.line(p(m, z0), p(m, z1), [...c, a], wid); if (fill) { this.T.tri(p(m, z0), p(n, z0), p(n, z1), [...c, fill]); this.T.tri(p(m, z0), p(n, z1), p(m, z1), [...c, fill]); } } if (fill) { this.T.tri(p(C[0], z1), p(C[1], z1), p(C[2], z1), [...c, fill * 1.5]); this.T.tri(p(C[0], z1), p(C[2], z1), p(C[3], z1), [...c, fill * 1.5]); } }
  render() {
    const e = this.e, d = this.dir, s = this.s; e.level = d.level; this.R.clear(); this.T.clear(); e.begin(this.vm);
    const u = { uSph: this.sph, uPln: this.pln, uAt: [this.atx.x, this.aty.x], uSt: SESSIONS.map((_, i) => this.st(i)), uFoc: this.foc.map(x => x.x), uHot: this.hot.map(x => x.x), uBand: d.bands, uDirs: this.dirs.flat(), uOpen: s.open.x, uAny: s.any.x, uThink: s.think.x, uWave: this.wave, uWaveAt: 1, uIn: clamp(this.boot / 1.5), uGain: this.fine() }; e.draw(this.F, this.fm, u); e.draw(this.L, this.lm, u); e.draw(this.P, this.pm, u);
    const gold = [1, .74, .36], white = [1, .95, .82], blue = [.72, .90, 1], k = clamp(s.open.x * 2.4 - 1.4);
    if (this.f === 'ledger' && k > 0) { const most = 92; LEDGER_FILES.forEach((q, i) => { const h = .04 + (q.add + q.del) / most * .30 * clamp(s.fix.x * 1.3 - i * .15), x = [-.085, .02, .10][i], y = [-.03, .075, -.055][i], n = 12, lit = s.tests.x; this.box(x, y, .034, 0, h, gold, .85, .07); for (let j = 1; j < n; j++) { const on = j / n < lit; for (const m of [[-1, -1, 1, -1], [1, -1, 1, 1], [1, 1, -1, 1], [-1, 1, -1, -1]]) this.R.line([x + m[0] * .034, y + m[1] * .034, h * j / n], [x + m[2] * .034, y + m[3] * .034, h * j / n], [...(on ? white : gold), on ? .8 : .22], on ? 1.8 : 1); } }); }
    if (this.f === 'atlas' && k > 0) { for (let i = 0; i < 6; i++) { const x = -.115 + i * .046, y = 0; if (i < 5) this.box(x, y, .017, 0, .10, gold, .7, .05, 1.3); else { const l = s.land.x, br = .75 + .25 * Math.sin(this.boot * 3), z = (1 - l) * .20, c = blue.map((v, j) => lerp(v, white[j], clamp(l))); this.box(x, y, .021, 0, .002, c, s.plot.x * br, 0, 2); if (s.plot.x > .01) this.box(x, y, .017, z, z + .10, c, s.plot.x * (l > .5 ? 1 : .75 * br), .10 + l * .10, 1.8); if (l < .6) for (const g of [-1, 1]) this.R.line([x + g * .017, y, .004], [x + g * .017, y, z], [...c, s.plot.x * .35], 1); } } for (const y of [-.034, .034]) this.R.line([-.145, y, 0], [.145, y, 0], [...gold, .6], 1.4); }
    e.draw(this.T, this.pf, { uModel: this.pln, uGain: k }); e.draw(this.R, this.pl, { uModel: this.pln, uGain: k }); e.end(this.look());
  }
}

// ---------------------------------------------------------------- Orbit
// One mind and five smaller ones he has sent out. The one you ask about flies in and opens.
class Orbit extends Kin {
  constructor(e, root, dir) { super(e, root, dir, 'orbit'); }
  build() {
    const e = this.e, S = (v, r = .95) => new Spring(v, r, .92); this.bm = e.lineMaterial(BALL); this.bp = e.pointMaterial(BALL); this.A = e.batch('line', false); this.AP = e.batch('point', false); this.B = e.batch('line', false); this.BP = e.batch('point', false);
    circuitBall(this.A, this.AP, { seed: 77, G: 22, shells: [[1, 88, 1], [.88, 60, .7], [.70, 36, .4], [.45, 16, .1]] }); circuitBall(this.B, this.BP, { seed: 21, G: 13, shells: [[1, 34, 1], [.84, 24, .6], [.55, 14, .15]] });
    this.home = [[-1.62, .42, .2], [-1.14, -.56, .55], [.10, 1.13, -.2], [1.16, -.54, .5], [1.66, .40, -.1]]; this.size = [.30, .29, .25, .27, .20]; this.p = this.home.map(q => q.map(v => S(v * .3))); this.z = this.size.map(() => S(.02)); this.dm = this.size.map(() => S(1, .6)); this.c = [S(0), S(0), S(0)]; this.cz = S(.66); this.cd = S(1, .6); this.turn = [0, 1, 2, 3, 4];
    this.tm = e.lineMaterial(`uniform float uThink; vec3 deform(vec3 p, vec4 e, float u){ return p; } vec4 tint(vec4 c, vec3 p, vec4 e, float u){ float x = fract(u - uTime * (e.x + uThink) + e.y), q = exp(-x * 14.) * step(.001, e.x + uThink); return vec4(mix(c.rgb, vec3(1., .94, .8), q), c.a + q * .85 * e.z); }`);
    this.dust = e.batch('point', false); const r = rng(9); for (let i = 0; i < 700; i++) { const a = r() * TAU, q = 1.1 + r() * 2.2; this.dust.point([q * Math.cos(a), (r() - .5) * 1.8, q * Math.sin(a) - .6], .8 + r() * 1.3, [1, .45 + r() * .3, .22, .06 + r() * .2]); } this.pp = e.pointMaterial();
  }
  look() { const l = this.dir.level; return { bgA: [.022, .004, .005], bgB: [.030, .006, .006], glow: [.150 + l * .12, .022 + l * .034, .012 + l * .008], glowAt: [this.gx || .5, this.gy || .55], glowR: .52, bloom: .58, spread: .95, vig: .6, ca: .006, grain: .02 }; }
  enter() { super.enter(); this.z.forEach(s => s.snap(.02)); this.p.forEach((q, i) => q.forEach((s, j) => s.snap(this.home[i][j] * .3))); }
  aim(dt, f, nm) {
    const s = this.s, t = this.still ? 0 : this.boot, look = f ? byId[f].i : -1, e = this.e, far = 3, edge = .87 * (4.9 + far) * Math.tan(19 * DEG) * e.cssW / e.cssH - s.sx.to; let slot = 0; s.zoom.to = 4.9;   // while one is open, the rest wait in a column at the edge s.yaw.to = this.still ? 0 : app.ptr.x * .10; s.pit.to = this.still ? 0 : app.ptr.y * .06;
    this.p.forEach((q, i) => { const h = this.home[i], me = i === look, to = me ? [.05, .02, .55] : f ? [edge, .42 - .74 * slot++, -far] : [h[0] + Math.sin(t * .19 + i * 1.7) * .06, h[1] + Math.sin(t * .23 + i * 2.3) * .05, h[2] + (nm.includes(SESSIONS[i].id) ? .45 : 0)]; q.forEach((x, j) => { x.to = to[j]; x.step(dt); }); this.z[i].to = this.boot < .5 + i * .12 ? .02 : me ? .80 : this.size[i]; this.z[i].step(dt); this.dm[i].to = me ? 1.05 : f ? .55 : nm.length && !nm.includes(SESSIONS[i].id) ? .5 : 1.15; this.dm[i].step(dt); if (!this.still) this.turn[i] += dt * [.03, .55, 0, .10][this.st(i)]; });
    const ct = f ? [edge, 1.48, -far] : [0, -.10, 0]; this.c.forEach((x, j) => { x.to = ct[j]; x.step(dt); }); this.cz.to = f ? .52 : .60; this.cz.step(dt); this.cd.to = f ? .6 : nm.length ? .75 : 1; this.cd.step(dt);
  }
  models() { this.all = M4.mul(M4.rx(this.s.pit.x), M4.ry(this.s.yaw.x)); }
  heart() { return this.f ? this.p[byId[this.f].i].map(x => x.x) : [0, 0, 0]; }
  spot(i) { const q = this.p[i].map(x => x.x), a = this.e.project(q, this.all); if (i === 2) { const c = this.e.project([q[0] + this.z[i].x * 1.42, q[1], q[2]], this.all); return { x: a.x, y: a.y, bare: true, dx: 1, dy: 0, lx: c.x, ly: c.y }; } const b = this.e.project([q[0], q[1] - this.z[i].x * 1.45, q[2]], this.all); return { x: a.x, y: a.y, bare: true, dx: 0, dy: 1, lx: a.x, ly: b.y + 16 }; }
  render() {
    const e = this.e, d = this.dir, s = this.s, R = this.R.clear(), W = this.W = (this.W || e.batch('line')).clear(), t = this.boot, C = this.c.map(x => x.x); e.level = d.level; e.begin(this.vm);
    SESSIONS.forEach((_, i) => {
      const q = this.p[i].map(x => x.x), st = this.st(i), dim = Math.min(1, this.dm[i].x), z = this.z[i].x, v = V.sub(q, C), L = Math.hypot(...v), n = V.mul(v, 1 / L), a0 = V.add(C, V.mul(n, this.cz.x * .98)), b0 = V.sub(q, V.mul(n, z * 1.2)), sd = V.norm(V.cross(n, [0, 0, 1])), sp = [0, .5, 0, .08][st], hot = this.hot[i].x;
      for (let k = -1; k <= 1; k++) { const up = this.f === SESSIONS[i].id ? s.open.x : 0, hide = this.f && !up ? 1 - s.open.x : 1, m = V.add(V.add(V.mul(V.add(a0, b0), .5), V.mul(sd, .12 * k + .10 * (i % 2 ? 1 : -1))), [-up * .35, up * 2.3, 0]), at = x => V.add(V.add(V.mul(a0, (1 - x) * (1 - x)), V.mul(m, 2 * x * (1 - x))), V.mul(b0, x * x)), c = hot > .5 ? [.6, .82, 1] : [1, .42, .16]; for (let j = 0; j < 20; j++) { if (st === 0 && j % 3 === 2) continue; W.line(at(j / 20), at((j + 1) / 20), [...c, (st === 0 ? .10 : .20) * dim * hide], 1, [sp, .3 * k + i * .2, dim * hide, 0], j / 20, (j + 1) / 20); } }
      // The ring says how it is going: turning when working, broken when it needs you, whole when finished.
      const N = 96, rr = z * 1.24, turn = st === 1 ? t * .9 : 0, me = this.f === SESSIONS[i].id; for (let j = 0; j < N; j++) { const x = j / N; if (st === 1 && x % (1 / 3) > .25) continue; if (st === 2 && x > .08 && x < .17) continue; if (st === 0 && j % 6) continue; const a = p => [q[0] + rr * Math.cos(p * TAU + turn), q[1] + rr * Math.sin(p * TAU + turn), q[2]], c = st === 2 ? [.74, .9, 1] : st === 0 ? [.7, .35, .2] : [1, .72, .34]; R.line(a(x), a(x + 1 / N), [...c, (st === 2 ? .7 + .3 * Math.sin(t * 2.4) : .65) * dim], me ? 2.2 : 1.6); }
      if (me && s.open.x > .4 && i === 0) for (let j = 0; j < 120; j++) { const p = Math.PI / 2 - j / 120 * TAU, on = j / 120 < s.tests.x, g = rr * 1.07; R.line([q[0] + g * Math.cos(p), q[1] + g * Math.sin(p), q[2]], [q[0] + g * (on ? 1.07 : 1.02) * Math.cos(p), q[1] + g * (on ? 1.07 : 1.02) * Math.sin(p), q[2]], [1, on ? .92 : .5, on ? .72 : .2, on ? .9 : .3], on ? 2 : 1); }
      if (this.wave >= 0 && me) { const g = rr * (1 + this.wave * .35); for (let j = 0; j < N; j++) R.line([q[0] + g * Math.cos(j / N * TAU), q[1] + g * Math.sin(j / N * TAU), q[2]], [q[0] + g * Math.cos((j + 1) / N * TAU), q[1] + g * Math.sin((j + 1) / N * TAU), q[2]], [1, .9, .7, clamp(1 - this.wave / 2.5) * .7], 1.5); }
    });
    const zero = new Float32Array(24), pal = { uLo: [1, .10, .04], uHi: [1, .62, .22], uPeak: [1, .92, .70], uAsk: [.74, .90, 1] }, ball = (L, P, p, z, spin, tilt, x, g) => { const u = { uModel: M4.mul(this.all, M4.mul(M4.move(...p), M4.mul(M4.mul(M4.rx(tilt), M4.ry(spin)), M4.scale(z)))), ...pal, uThink: 0, uF: 0, uH: 0, uSplit: 0, uBand: zero, ...x, uGain: g }; e.draw(L, this.bm, u); e.draw(P, this.bp, { ...u, uGain: g * .8 }); };
    e.draw(this.dust, this.pp, { uModel: M4.mul(this.all, M4.ry(this.still ? 0 : t * .03)), uGain: clamp(t) }); ball(this.A, this.AP, C, this.cz.x, this.still ? 0 : t * .12, .15, { uS: 1, uDim: this.cd.x, uIn: clamp(t / 1.4), uThink: s.think.x, uBand: d.bands }, .85 * this.fine());
    SESSIONS.forEach((q, i) => { const me = this.f === q.id; ball(this.B, this.BP, this.p[i].map(x => x.x), this.z[i].x, this.turn[i], .25, { uS: this.st(i), uH: this.hot[i].x, uDim: this.dm[i].x, uIn: 1, uSplit: me ? s.open.x * (i === 1 ? 1 - clamp(s.land.x) * .85 : 1) : 0, uBand: me ? d.bands : zero }, me ? 1.25 : .72); });
    e.draw(W, this.tm, { uModel: this.all, uThink: s.think.x, uGain: clamp(t - .6) }); e.draw(R, this.pl, { uModel: this.all, uGain: clamp(t - .6) }); e.end(this.look());
  }
}

DESIGNS.splice(0, DESIGNS.length,
  { key: 'original', name: 'Original', make: (...a) => new Mind(...a), line: 'The one you picked, unchanged, so you can compare.' },
  { key: 'reactor', name: 'Reactor', make: (...a) => new Reactor(...a), line: 'Five rings around a white-hot core, one per session. Ask about one and they swing flat into the arc reactor from the 2008 film.' },
  { key: 'synapse', name: 'Synapse', make: (...a) => new Synapse(...a), line: 'A living mind. Each session is a knot of neurons, and he takes you inside the one you ask about.' },
  { key: 'unfold', name: 'Unfold', make: (...a) => new Unfold(...a), line: 'The sphere opens into a city of circuits. Changed files rise as towers, and what you approve lands on its plot.' },
  { key: 'orbit', name: 'Orbit', make: (...a) => new Orbit(...a), line: 'One mind and five smaller ones he has sent out to work. The one you ask about flies in and opens up.' });
