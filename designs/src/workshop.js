// 2. Workshop (2010). A repo is a machine on the bench: layers are folders, parts are files, amber parts are the ones that changed.
'use strict';

const REPO_SHAPES = {
  ledger: { seed: 4, layers: 8, r: t => 1.12 - .46 * t + .16 * Math.sin(t * 9), bore: .34, parts: [9, 17] },
  atlas: { seed: 21, layers: 7, r: t => .70 + .46 * Math.pow(Math.abs(t * 2 - 1), 1.4), bore: .30, parts: [8, 14] },
  trip: { seed: 33, layers: 7, r: t => 1.05 * Math.sqrt(1.04 - t * t * .92), bore: .22, parts: [7, 13] },
  home: { seed: 47, layers: 5, r: t => .92 - .08 * ((t * 5) % 2), bore: .46, parts: [6, 10] },
  notes: { seed: 58, layers: 6, r: t => .96 - .72 * t, bore: .12, parts: [5, 9] },
};

class Workshop {
  constructor(e, root, dir) {
    this.e = e; this.root = root; this.dir = dir; this.ICE = [.64, .84, 1]; this.WH = [.93, .97, 1]; this.AM = [1, .56, .16]; this.OK = [.56, .89, .72];
    const glsl = `uniform float uExp, uOut, uHot, uScan, uDim, uBuild, uAlive;
      vec3 deform(vec3 p, vec4 e, float u){
        float b = clamp(uBuild * 1.7 - e.w * .7, 0., 1.); b = 1. - pow(1. - b, 4.);
        p.y += e.x * uExp * 1.05 + (1. - b) * (1.4 + e.w);
        float o = uExp * .07 + step(.5, e.z) * uOut * .62;
        p.xz += vec2(sin(e.y), cos(e.y)) * o; return p; }
      vec4 tint(vec4 c, vec3 p, vec4 e, float u){
        vec3 q = deform(p, e, u); float z = (uModel * vec4(q, 1.)).z - uModel[3].z, s = length(uModel[0].xyz);
        float front = mix(.26, 1., smoothstep(-1.1, .8, z / s));
        float b = clamp(uBuild * 1.7 - e.w * .7, 0., 1.);
        float ch = step(.5, e.z) * uHot; vec3 k = mix(c.rgb, vec3(1., .50, .12) * 1.25, ch);
        float band = exp(-pow((q.y - uScan) * 9., 2.)), done = smoothstep(.03, -.03, q.y - uScan);
        k += vec3(.5, .8, 1.) * band * .9; float a = c.a * front * b * mix(1., .30, uDim * (1. - ch)) * (1. + done * .55 + band * 2.) * (1. + ch * .9);
        return vec4(k, a * uAlive); }`;
    this.lm = e.lineMaterial(glsl); this.fm = e.faceMaterial(glsl); this.pl = e.lineMaterial(); this.pf = e.faceMaterial();
    this.pp = e.pointMaterial(`vec3 deform(vec3 p, vec4 e, float u){ float h = fract(e.x + uTime * e.y); return vec3(p.x * (1. - h * .25) + sin(uTime * .3 + e.z * 6.) * .05, -1.25 + h * 3., p.z * (1. - h * .25)); }
      vec4 tint(vec4 c, vec3 p, vec4 e, float u){ float h = fract(e.x + uTime * e.y); return vec4(c.rgb, c.a * smoothstep(0., .12, h) * smoothstep(1., .5, h)); }`);
    this.m = SESSIONS.map((s, i) => { const M = this.repo(s.id); const x0 = (i - 2) * 1.27; return Object.assign(M, { s, i, x: new Spring(x0, .6), y: new Spring(-.62, .6), z: new Spring(-Math.abs(i - 2) * .30, .6), k: new Spring(.40, .6), exp: new Spring(0, .75, .85), out: new Spring(0, .7, .75), hot: new Spring(0, .4), dim: new Spring(0, .5), fade: new Spring(1, .5), rot: i * 1.3, vr: 0 }); });
    this.piece = this.newPart(); this.drop = new Spring(0, .55, .72); this.lift = new Spring(0, .6);
    this.bench = e.batch('line', false); this.buildBench(); this.dust = e.batch('point', false); const r = rng(8); for (let i = 0; i < 260; i++) { const a = r() * TAU, q = Math.sqrt(r()) * 1.9; this.dust.point([q * Math.sin(a), 0, q * Math.cos(a)], 1 + r() * 1.6, [.7, .85, 1, .30], [r(), .02 + r() * .035, r(), 0]); }
    this.fx = e.batch('line'); this.tests = new Spring(0, 1.1); this.boot = 0; this.shock = 9; this.tilt = new Spring(0, .5); this.sel = new Spring(0, .7); this.user = 0; this.dom();
  }
  look() { return { bgA: [.014, .016, .021], bgB: [.030, .031, .036], glow: [.040, .060, .085], glowAt: [this.gx || .5, .30], glowR: .55, bloom: .58, spread: .9, vig: .62, ca: .008, grain: .02 }; }
  repo(id) {
    const e = this.e, S = REPO_SHAPES[id], r = rng(S.seed), L = e.batch('line', false), F = e.batch('face', false), parts = [], H = 2.1 / S.layers;
    for (let l = 0; l < S.layers; l++) {
      const t = l / (S.layers - 1), R = S.r(t), n = Math.floor(lerp(S.parts[1], S.parts[0], t)), y = -1.05 + l * H, w = []; let sum = 0; for (let i = 0; i < n; i++) { const v = .45 + r() * r() * 2.2; w.push(v); sum += v; } let a = r() * TAU;
      for (let i = 0; i < n; i++) { const da = w[i] / sum * TAU, gap = .028; parts.push({ l, a0: a + gap, a1: a + da - gap, r0: S.bore + (r() < .3 ? .16 : 0), r1: R * (.86 + r() * .14), y: y + .015, h: H * (.62 + r() * .3), ex: t * 2 - 1, w: r(), ch: 0 }); a += da; }
    }
    // Put the files the story mentions where they can be seen from the front.
    const near = (l, ang) => parts.filter(p => p.l === l).reduce((b, p) => { const m = (p.a0 + p.a1) / 2, d = Math.abs(Math.atan2(Math.sin(m - ang), Math.cos(m - ang))); return d < b.d ? { d, p } : b; }, { d: 9 }).p; let picks = [];
    if (id === 'ledger') { picks = [near(6, 1.15), near(4, 1.35), near(1, 1.1)]; picks.forEach((p, i) => { p.ch = i + 1; const m = (p.a0 + p.a1) / 2; p.a0 = Math.max(p.a0, m - .34); p.a1 = Math.min(p.a1, m + .34); }); }
    if (id === 'atlas') { const p = near(4, 1.2); this.slot = Object.assign({}, p, { a0: (p.a0 + p.a1) / 2 - .27, a1: (p.a0 + p.a1) / 2 + .27, r1: p.r1 + .06, h: H * .84 }); parts.splice(parts.indexOf(p), 1); }
    for (const p of parts) this.solid(L, F, p, this.ICE, .42, .030);
    for (const q of [S.bore * .55, S.bore * .8]) for (let i = 0; i < 40; i++) { const a = i / 40 * TAU, b = (i + 1) / 40 * TAU; for (const y of [-1.06, 1.06]) L.line([q * Math.sin(a), y, q * Math.cos(a)], [q * Math.sin(b), y, q * Math.cos(b)], [...this.WH, .5], 1, [y, 0, 0, .2]); }
    return { L, F, parts, picks };
  }
  solid(L, F, p, c, a, fa, wid = 1) {
    const P = (r, t, y) => [r * Math.sin(t), y, r * Math.cos(t)], n = Math.max(2, Math.ceil((p.a1 - p.a0) / .13)), ex = [p.ex, (p.a0 + p.a1) / 2, p.ch, p.w], y0 = p.y, y1 = p.y + p.h, col = [...c, a], fc = [...c, fa];
    for (let i = 0; i < n; i++) { const t0 = lerp(p.a0, p.a1, i / n), t1 = lerp(p.a0, p.a1, (i + 1) / n);
      for (const [r, y] of [[p.r0, y0], [p.r0, y1], [p.r1, y0], [p.r1, y1]]) L.line(P(r, t0, y), P(r, t1, y), r === p.r1 ? col : [...c, a * .45], wid, ex);
      const A = P(p.r1, t0, y0), B = P(p.r1, t1, y0), C = P(p.r1, t1, y1), D = P(p.r1, t0, y1), E = P(p.r0, t0, y1), G = P(p.r0, t1, y1); F.tri(A, B, C, fc, ex); F.tri(A, C, D, fc, ex); F.tri(D, C, G, fc, ex); F.tri(D, G, E, fc, ex); }
    for (const t of [p.a0, p.a1]) { L.line(P(p.r1, t, y0), P(p.r1, t, y1), col, wid, ex); L.line(P(p.r0, t, y1), P(p.r1, t, y1), col, wid, ex); L.line(P(p.r0, t, y0), P(p.r1, t, y0), [...c, a * .5], wid, ex); }
  }
  newPart() { const L = this.e.batch('line', false), F = this.e.batch('face', false), O = this.e.batch('line', false), G = this.e.batch('face', false); this.solid(L, F, this.slot, [1, 1, 1], .95, .14, 1.6); this.solid(O, G, this.slot, this.AM, .40, 0, 1); return { L, F, O }; }
  buildBench() {
    const B = this.bench, y = -1.27, C = this.ICE, ring = (r, a, w, dash) => { const n = 144; for (let i = 0; i < n; i++) { if (dash && i % dash >= dash - 1) continue; const p = i / n * TAU, q = (i + 1) / n * TAU; B.line([r * Math.sin(p), y, r * Math.cos(p)], [r * Math.sin(q), y, r * Math.cos(q)], [...C, a], w); } };
    ring(1.55, .34, 1.4); ring(1.62, .16, 1, 4); ring(2.35, .16, 1); ring(3.3, .10, 1, 6); ring(4.6, .06, 1); for (let i = 0; i < 120; i++) { const a = i / 120 * TAU, b = i % 10 === 0 ? .16 : .06; B.line([1.68 * Math.sin(a), y, 1.68 * Math.cos(a)], [(1.68 + b) * Math.sin(a), y, (1.68 + b) * Math.cos(a)], [...C, .22], 1); }
    for (let i = -14; i <= 14; i++) for (let j = -8; j < 8; j++) { const f = Math.exp(-(i * i + j * j) / 90) * .055; B.line([i * .7, y - .01, j * .7], [i * .7, y - .01, (j + 1) * .7], [...C, f], 1); B.line([j * 1.225, y - .01, i * .4], [(j + 1) * 1.225, y - .01, i * .4], [...C, f], 1); }
  }
  dom() {
    this.root.className = 'layer shop';
    this.root.innerHTML = `<svg class="w-lines" aria-hidden="true">${[0, 1, 2, 3].map(() => '<path/><circle r="3"/>').join('')}</svg>
      ${SESSIONS.map(s => `<button class="w-l" data-id="${s.id}"><b>${s.repo}</b><span></span></button>`).join('')}
      <div class="w-head"><h2></h2><p></p></div>
      ${LEDGER_FILES.map(f => `<div class="w-c"><b>${f.path}</b><span>${f.why}</span><small><ins>+${f.add}</ins> <del>−${f.del}</del></small></div>`).join('')}
      <div class="w-c w-t"><b><span data-n>0</span> of ${TESTS.total}</b><span>tests passing so far</span></div>
      <div class="w-new"><b>New part: <code>${MIGRATION.column}</code></b><span>One column, added to <code>${MIGRATION.table}</code></span><span class="undo">It can be taken out again</span><div class="acts"><button class="yes">Approve</button><span class="or">or say “go ahead”</span></div></div>
      <p class="w-hint">Drag to turn it</p><div class="cap"></div>`;
    const $ = s => [...this.root.querySelectorAll(s)]; this.lab = $('.w-l'); this.call = $('.w-c'); this.paths = $('path'); this.dots = $('circle'); this.neu = $('.w-new')[0]; this.head = $('.w-head')[0]; this.hint = $('.w-hint')[0]; this.cap = new Caption($('.cap')[0], this.dir);
    this.lab.forEach(b => b.onclick = () => app.ask({ ledger: 'ledger', atlas: 'atlas' }[b.dataset.id] || 'overview')); $('.yes')[0].onclick = () => app.ask('go');
    // Turning the machine by hand: it follows the pointer exactly and keeps the speed you let go with.
    this.root.addEventListener('pointerdown', ev => { if (ev.button !== 0 || ev.target.closest('button')) return; for (const m of this.active()) m.vr = 0; this.grab = { x: ev.clientX, y: ev.clientY, t: performance.now(), v: 0 }; this.root.setPointerCapture(ev.pointerId); this.root.classList.add('grab'); });
    this.root.addEventListener('pointermove', ev => { const g = this.grab; if (!g) return; const n = performance.now(), dx = (ev.clientX - g.x) * .0075; g.v = lerp(g.v, dx / Math.max(.004, (n - g.t) / 1000), .5); this.turn(dx); this.user = 1; this.tilt.snap(clamp(this.tilt.x + (ev.clientY - g.y) * .003, -.35, .5)); g.x = ev.clientX; g.y = ev.clientY; g.t = n; });
    const up = () => { if (!this.grab) return; const M = this.active(); if (performance.now() - this.grab.t < 60) for (const m of M) m.vr = clamp(this.grab.v, -9, 9); this.grab = null; this.root.classList.remove('grab'); }; this.root.addEventListener('pointerup', up); this.root.addEventListener('pointercancel', up);
  }
  active() { const f = this.f; return f ? [this.m[byId[f].i]] : this.m; }
  turn(dx) { for (const m of this.active()) { m.rot += dx; m.vr = 0; } }
  enter() { this.boot = 0; }

  update(dt) {
    const d = this.dir, f = this.f = d.focus() || (d.line === 'go' ? 'atlas' : null), named = d.named(), still = app.calm; this.boot += dt; this.shock += dt; this.sel.to = f ? 1 : 0; this.sel.step(dt);
    if (f !== this.pf_ || d.run !== this.asked_) { this.pf_ = f; this.asked_ = d.run; this.user = 0; } const wide = clamp(this.e.cssW / this.e.cssH / 1.6, .62, 1.1); this.wide = wide;
    this.m.forEach((m, i) => {
      const id = m.s.id, F = f === id, N = named.includes(id), st = d.stateOf(id); let slot = i; if (f) slot = i - (i > byId[f].i ? 1 : 0);
      m.x.to = F ? -.92 * wide : f ? [-3.1, 2.0, 3.0, 4.0][slot] * wide * .92 : (i - 2) * 1.27 * wide; m.z.to = F ? .5 : f ? -3.2 : -Math.abs(i - 2) * .30 + (N ? .35 : 0); m.y.to = F ? .10 : f ? -.80 : N ? -.50 : -.68; m.k.to = F ? .80 : f ? .30 : (N ? .50 : .43) * lerp(.85, 1, wide); m.fade.to = f && !F ? .13 : 1;
      m.exp.to = F ? (id === 'atlas' ? (d.landed || d.approved ? .10 : .26) : .34) : 0; m.out.to = F && d.has('cause') || F && d.line === 'ledger' && d.mode === 'idle' ? 1 : 0; m.hot.to = F && id === 'ledger' && (d.has('open') || d.mode === 'idle') ? 1 : 0; m.dim.to = f && !F ? .8 : named.length && !N ? .7 : F && m.hot.to ? .55 : 0;
      for (const k of ['x', 'y', 'z', 'k', 'exp', 'out', 'hot', 'dim', 'fade']) m[k].step(dt);
      if (F && !this.user && !this.grab) { const to = id === 'ledger' ? -.10 : -.02, near = m.rot + Math.atan2(Math.sin(to - m.rot), Math.cos(to - m.rot)); m.rs = m.rs || new Spring(m.rot, .9); if (m.fresh !== this.run_) { m.rs.x = m.rot; m.rs.v = m.vr; m.fresh = this.run_; } m.rs.to = near; m.rot = m.rs.step(dt); m.vr = 0; }
      else { m.fresh = -1; m.vr *= Math.exp(-dt * 1.6); if (!this.grab) m.rot += dt * (m.vr + (still || st === 'quiet' || (F && this.user) ? 0 : (N ? .5 : st === 'working' ? .26 : .12))); }
    });
    this.run_ = f; this.bx = lerp(this.bx || 0, f ? this.m[byId[f].i].x.x : 0, 1 - Math.exp(-dt * 6)); this.tests.to = f === 'ledger' && (d.has('tests') || d.mode === 'idle') ? 1 : 0; this.tests.step(dt); if (!this.grab) { this.tilt.to = 0; this.tilt.step(dt * .5); }
    const showNew = f === 'atlas' && (d.has('column') || d.approved || d.mode === 'idle'); this.lift.to = showNew ? 1 : 0; this.lift.step(dt); const was = this.drop.x; this.drop.to = d.approved ? 1 : 0; this.drop.step(dt); if (was < .97 && this.drop.x >= .97 && d.approved) this.shock = 0; if (!d.approved && !f) this.drop.snap(0); if (d.landed && !this.was_) this.shock = 0; this.was_ = d.landed;
    const e = this.e, P = M4.persp(34 * DEG, e.cssW / e.cssH, .1, 60), px = still ? 0 : app.ptr.x, py = still ? 0 : app.ptr.y; this.cx = lerp(this.cx || 0, px, 1 - Math.exp(-dt * 4)); this.cy = lerp(this.cy || 0, py, 1 - Math.exp(-dt * 4));
    this.vm = M4.mul(P, M4.mul(M4.rx(.155 + this.cy * .03 + this.tilt.x * .5), M4.mul(M4.ry(this.cx * .05), M4.move(0, lerp(-.34, -.62, this.sel.x) - this.tilt.x * .9, -6.5)))); e.view = this.vm; this.cap.update(); this.text();
  }
  mat(m) { return M4.mul(M4.move(m.x.x, m.y.x + (app.calm ? 0 : .012 * Math.sin(this.boot * 1.1 + m.i)), m.z.x), M4.mul(M4.scale(m.k.x), M4.ry(m.rot))); }
  uni(m) { const id = m.s.id, st = this.dir.stateOf(id); const F = this.f === id; const scan = F && id === 'ledger' ? lerp(-3, -1.55 + 3.1 * TESTS.passed / TESTS.total, easeOut(this.tests.x)) : (st === 'working' && !F ? -1.3 + ((this.boot * .55 + m.i * .3) % 1.5) * 2.2 : -4); return { uModel: this.mat(m), uExp: m.exp.x, uOut: m.out.x, uHot: m.hot.x, uScan: scan, uDim: m.dim.x, uBuild: clamp((this.boot - .15 - m.i * .09) / 1.1), uAlive: st === 'quiet' ? .42 : 1, uGain: m.fade.x * lerp(.42, 1, clamp((m.k.x - .3) / .5)) }; }
  render() {
    const e = this.e, d = this.dir, X = this.fx.clear(), f = this.f, y = -1.26; e.level = d.level;
    // The bench ring under the machine moves with his voice.
    const cx = this.bx || 0, sel = clamp(this.sel.x), cz = .5 * sel, vz = lerp(2.23, .5, sel), vr = lerp(.35, 1.42, sel), act = d.mode === 'speaking' || d.mode === 'listening', N = 128;
    for (let i = 0; i < N; i++) { const a = i / N * TAU, mm = Math.abs(i / N * 2 - 1), b = act ? d.bands[Math.floor(mm * 23)] : 0, th = d.mode === 'thinking' ? .5 + .5 * Math.sin(a * 3 - this.boot * 13) : 0, r = vr, h = .02 + b * lerp(.09, .30, sel) + th * .05; X.line([cx + r * Math.sin(a), y, vz + r * Math.cos(a)], [cx + r * Math.sin(a), y + h, vz + r * Math.cos(a)], [lerp(this.ICE[0], 1, b), lerp(this.ICE[1], 1, b), 1, .30 + b * .7 + th * .5], 1.6); }
    this.m.forEach(m => { const ok = m.s.id === 'atlas' && d.landed, st = d.stateOf(m.s.id), k = m.k.x, r = 1.28 * k, A = st === 'waiting', c = A ? this.AM : ok ? this.OK : this.ICE, al = (ok ? .9 : A ? .62 + .32 * Math.sin(this.boot * 5) : st === 'quiet' ? .12 : .34) * (1 - m.dim.x * .5) * m.fade.x * clamp(this.boot * 1.4 - .4); if (f === m.s.id && !A && !ok) return; for (let i = 0; i < 56; i++) { if (st === 'working' && (i + Math.floor(this.boot * 9)) % 14 > 9) continue; const a = i / 56 * TAU, b = (i + 1) / 56 * TAU; X.line([m.x.x + r * Math.sin(a), y, m.z.x + r * Math.cos(a)], [m.x.x + r * Math.sin(b), y, m.z.x + r * Math.cos(b)], [...c, al], A || ok ? 2.2 : 1.4); } });
    if (this.shock < 1.2) { const s = easeOut(this.shock / 1.2), m = this.m[byId.atlas.i], r = .6 + s * 2.4; for (let i = 0; i < 96; i++) { const a = i / 96 * TAU, b = (i + 1) / 96 * TAU; X.line([m.x.x + r * Math.sin(a), y + .02, m.z.x + r * Math.cos(a)], [m.x.x + r * Math.sin(b), y + .02, m.z.x + r * Math.cos(b)], [...(d.landed ? this.OK : this.WH), (1 - s)], 2.4); } }
    e.begin(this.vm); const g = clamp(this.boot * 1.2); e.draw(this.bench, this.pl, { uGain: g * lerp(.5, 1, this.sel.x), uModel: M4.move(cx, 0, cz * .5) }); e.draw(this.dust, this.pp, { uGain: g * .8, uModel: M4.move(cx, 0, 0) }); e.draw(this.fx, this.pl);
    for (const m of this.m) { const u = this.uni(m); e.draw(m.F, this.fm, u); e.draw(m.L, this.lm, u); }
    const at = this.m[byId.atlas.i], u = this.uni(at), own = { ...u, uDim: 0, uHot: 0, uScan: -4, uAlive: 1 };
    if (this.lift.x > .01 || d.approved) { const dr = clamp(this.drop.x, 0, 1.08), q = this.slotVec(at, dr), M = M4.mul(this.mat(at), M4.move(...q)), warm = 1 - clamp(this.drop.x * 1.1 - .1), pulse = 1 + .22 * Math.sin(this.boot * 4.4) * warm, lit = d.approved ? Math.max(.8, this.lift.x) : this.lift.x; e.draw(this.piece.O, this.lm, { ...own, uGain: this.lift.x * warm * 1.3 }); e.draw(this.piece.F, this.fm, { ...own, uModel: M, uExp: at.exp.x, uGain: lit * pulse }); e.draw(this.piece.L, this.lm, { ...own, uModel: M, uExp: at.exp.x, uGain: lit * pulse }); }
    else if (f !== 'atlas') { e.draw(this.piece.O, this.lm, { ...own, uGain: .9 * (.6 + .4 * Math.sin(this.boot * 5)) }); }
    e.end(this.look()); this.gx = e.project([cx, 0, 0]).x / e.cssW;
  }
  slotVec(m, dr) { const a = (this.slot.a0 + this.slot.a1) / 2, o = 1 - dr, up = o * .72; const out = o * .74; return [Math.sin(a) * out, up, Math.cos(a) * out]; }
  anchor(m, p, extra = [0, 0, 0]) { const a = (p.a0 + p.a1) / 2, o = m.exp.x * .07 + (p.ch ? m.out.x * .62 : 0), r = p.r1 + o; return this.e.project([r * Math.sin(a) + extra[0], p.y + p.h / 2 + p.ex * m.exp.x * 1.05 + extra[1], r * Math.cos(a) + extra[2]], this.mat(m)); }
  text() {
    const e = this.e, d = this.dir, f = this.f, on = (el, v) => { el.classList.toggle('on', !!v); }, idle = d.mode === 'idle';
    this.m.forEach((m, i) => { const p = e.project([m.x.x, -1.26, m.z.x + 1.15 * m.k.x]), el = this.lab[i], id = m.s.id; el.style.transform = `translate(${p.x.toFixed(1)}px,${(p.y + 12).toFixed(1)}px) translate(-50%,0)`; el.style.opacity = (clamp(this.boot * 1.5 - 1 - i * .1) * (f ? 0 : 1 - m.dim.x * .5)).toFixed(2); el.style.pointerEvents = f ? 'none' : ''; el.className = 'w-l ' + d.stateOf(id) + (d.named().includes(id) ? ' hot' : '') + (f ? ' small' : ''); const s = d.wordOf(id) + (d.stateOf(id) === 'quiet' ? ' ' : ', ') + d.sinceOf(id); if (el.lastChild.textContent !== s) el.lastChild.textContent = s; });
    const M = f ? this.m[byId[f].i] : null, col = e.cssW * .5 + 150 * this.wide, wire = (i, el, a, show) => { on(el, show); this.paths[i].classList.toggle('on', !!show); this.dots[i].classList.toggle('on', !!show); if (!show || !a) return; const x = el._x, y = el._y; this.paths[i].setAttribute('d', `M${a.x.toFixed(1)} ${a.y.toFixed(1)}${i === 3 ? `L${Math.max(a.x, x - 90).toFixed(1)} ${a.y.toFixed(1)}` : ''}L${(x - 38).toFixed(1)} ${y.toFixed(1)}L${(x - 12).toFixed(1)} ${y.toFixed(1)}`); this.dots[i].setAttribute('cx', a.x.toFixed(1)); this.dots[i].setAttribute('cy', a.y.toFixed(1)); };
    const place = (el, x, y) => { el._x = x; el._y = y + 13; el.style.left = x.toFixed(1) + 'px'; el.style.top = y.toFixed(1) + 'px'; }, H = e.cssH;
    if (f) { this.head.querySelector('h2').textContent = byId[f].repo; const s = f === 'ledger' ? byId.ledger.task : d.landed ? 'Fitted. Checkout tests are passing.' : d.approved ? 'Fitting the new part' : 'Waiting for one part'; const q = this.head.querySelector('p'); if (q.textContent !== s) q.textContent = s; q.classList.toggle('ok', f === 'atlas' && d.landed); place(this.head, col, H * .13); } on(this.head, f);
    const L = f === 'ledger', ys = [.27, .53, .66]; LEDGER_FILES.forEach((_, i) => { place(this.call[i], col, H * ys[i]); wire(i, this.call[i], L ? this.anchor(M, M.picks[i]) : null, L && (idle || d.has(i ? 'fix' : 'cause'))); });
    place(this.call[3], col, H * .40); const ty = -1.55 + 3.1 * TESTS.passed / TESTS.total; let ta = null; if (L) ta = e.project([M.x.x + .80 * M.k.x, M.y.x + ty * M.k.x, M.z.x]); wire(3, this.call[3], ta, L && (idle || d.has('tests'))); const n = String(Math.round(TESTS.passed * easeOut(this.tests.x))); const nn = this.call[3].querySelector('[data-n]'); if (nn.textContent !== n) nn.textContent = n;
    const A = f === 'atlas'; place(this.neu, col, H * .30); const fitted = d.approved && (d.landed || d.clock - d.approvedAt > 1.5), told = A && !fitted && (d.has('column') || idle || d.approved); on(this.neu, told); this.neu.classList.toggle('u', idle || d.has('undo') || d.approved); this.neu.classList.toggle('a', A && (idle || d.has('ask')) && !d.approved); if (A) { const dr = clamp(this.drop.x), v = this.slotVec(M, dr), a = this.anchor(M, this.slot, v); this.paths[0].classList.toggle('on', told); this.dots[0].classList.toggle('on', told); this.paths[0].setAttribute('d', `M${a.x.toFixed(1)} ${a.y.toFixed(1)}L${(col - 38).toFixed(1)} ${this.neu._y.toFixed(1)}L${(col - 12).toFixed(1)} ${this.neu._y.toFixed(1)}`); this.dots[0].setAttribute('cx', a.x); this.dots[0].setAttribute('cy', a.y); }
    this.hint.classList.toggle('on', !!f && idle && !this.user);
  }
}
