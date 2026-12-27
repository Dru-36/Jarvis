// 1. Heads-up (2008). You are inside the helmet: every instrument sits on a sphere around your head.
'use strict';

const polar = (az, el, R = 10) => [R * Math.sin(az) * Math.cos(el), R * Math.sin(el), -R * Math.cos(az) * Math.cos(el)];
const DEG = Math.PI / 180;

class HeadsUp {
  constructor(e, root, dir) {
    this.e = e; this.root = root; this.dir = dir;
    this.CY = [0.30, 0.84, 1.0]; this.DP = [0.07, 0.40, 0.78]; this.WH = [0.82, 0.96, 1.0]; this.AL = [1.0, 0.50, 0.14];
    this.lm = e.lineMaterial(); this.pm = e.pointMaterial();
    this.wm = e.lineMaterial(`uniform float uScan;
      vec3 deform(vec3 p, vec4 e, float u){ return p; }
      vec4 tint(vec4 c, vec3 p, vec4 e, float u){ float d = -p.z; float s = exp(-pow((d - uScan) / 2.2, 2.)); return vec4(c.rgb + vec3(.25,.5,.5) * s, c.a * (1. + 5. * s)); }`);
    this.dyn = e.batch('line'); this.pts = e.batch('point'); this.world = e.batch('line', false); this.buildWorld();
    this.yaw = new Spring(0, 0.7); this.pitch = new Spring(0, 0.7); this.hy = new Spring(0, 1.0); this.hp = new Spring(0, 1.0);
    this.g = SESSIONS.map((s, i) => ({ s, az: new Spring((i - 2) * 11.6 * DEG, 0.5), el: new Spring(-16.4 * DEG, 0.5), k: new Spring(1, 0.5), hot: new Spring(0, 0.3), dim: new Spring(0, 0.4), home: (i - 2) * 11.6 * DEG }));
    this.ret = { az: new Spring(0, 0.55), el: new Spring(3.5 * DEG, 0.55), k: new Spring(1, 0.55), open: new Spring(0, 0.35) };
    this.panel = new Spring(0, 0.4); this.asked = new Spring(-6, 0.5); this.trim = new Spring(0, 0.45); this.spin = 0; this.tests = new Spring(0, 0.9); this.boot = 0; this.lockFx = 9;
    this.dom();
  }
  look() { return { bgA: [0.004, 0.022, 0.045], bgB: [0.004, 0.045, 0.075], glow: [0.0, 0.05, 0.085], glowAt: [0.5, 0.42], glowR: 0.7, bloom: 0.62, spread: 0.92, vig: 0.85, ca: 0.010, grain: 0.02 }; }
  buildWorld() {
    const r = rng(11), W = this.world, H = (x, z) => { const a = Math.abs(x) / 16; const n = Math.sin(x * .33 + z * .21) * .5 + Math.sin(x * .71 - z * .37 + 2) * .3 + Math.sin(x * 1.7 + z * .9) * .13; return -3.3 + Math.pow(clamp(a - .28), 1.5) * (3.4 + n * 3.6) * (0.35 + z / 60) + n * .16; };
    const rows = 30, cols = 96, Z = i => 9 + Math.pow(i / rows, 1.6) * 62, X = (j, z) => (j / cols - .5) * z * 2.7;
    for (let i = 0; i <= rows; i++) for (let j = 0; j < cols; j++) {
      const z = Z(i), f = (1 - i / rows) * .7 + .3, c = [this.DP[0], this.DP[1], this.DP[2], .20 * f], a = [X(j, z), H(X(j, z), z), -z];
      W.line(a, [X(j + 1, z), H(X(j + 1, z), z), -z], c, 1);
      if (i < rows && j % 2 === 0) { const z2 = Z(i + 1); W.line(a, [X(j, z2), H(X(j, z2), z2), -z2], [c[0], c[1], c[2], c[3] * .6], 1); }
    }
    void r;
  }
  dom() {
    this.root.className = 'layer heads';
    this.root.innerHTML = `<div class="h-tape"></div><div class="h-ev"></div>
      ${SESSIONS.map(s => `<button class="h-g" data-id="${s.id}"><b>${s.repo}</b><span></span></button>`).join('')}
      <section class="h-panel" aria-live="polite"></section><div class="cap"></div>`;
    this.lab = [...this.root.querySelectorAll('.h-g')]; this.pan = this.root.querySelector('.h-panel'); this.tape = this.root.querySelector('.h-tape'); this.ev = this.root.querySelector('.h-ev');
    this.cap = new Caption(this.root.querySelector('.cap'), this.dir); this.panKey = '';
    this.lab.forEach(b => b.onclick = () => app.ask({ ledger: 'ledger', atlas: 'atlas' }[b.dataset.id] || 'overview'));
    this.hours = []; for (let i = 0; i < 9; i++) { const d = document.createElement('i'); this.tape.append(d); this.hours.push(d); }
  }
  enter() { this.boot = 0; }
  // A point on an instrument: centre direction plus a small offset in its own plane.
  at(g, x, y) { const c = Math.cos(g.az), s = Math.sin(g.az), ce = Math.cos(g.el), se = Math.sin(g.el), R = 10; return [R * (s * ce + c * x - s * se * y), R * (se + ce * y), R * (-c * ce + s * x + c * se * y)]; }
  arc(g, r, a0, a1, col, w = 1, seg) { const n = seg || Math.max(2, Math.ceil(Math.abs(a1 - a0) / .09)); let p = this.at(g, r * Math.sin(a0), r * Math.cos(a0)); for (let i = 1; i <= n; i++) { const a = lerp(a0, a1, i / n), q = this.at(g, r * Math.sin(a), r * Math.cos(a)); this.dyn.line(p, q, col, w); p = q; } }
  seg(g, x0, y0, x1, y1, col, w = 1) { this.dyn.line(this.at(g, x0, y0), this.at(g, x1, y1), col, w); }
  col(c, a) { return [c[0], c[1], c[2], a]; }

  update(dt, ptr) {
    const d = this.dir, still = app.calm; this.boot += dt; this.spin += dt; this.lockFx += dt;
    this.yaw.to = still ? 0 : ptr.x * 6.5 * DEG; this.pitch.to = still ? 0 : ptr.y * 3.6 * DEG; this.yaw.step(dt); this.pitch.step(dt);
    this.hy.to = this.yaw.x; this.hp.to = this.pitch.x; this.hy.step(dt); this.hp.step(dt);   // the instruments trail the head slightly, as they did in the film
    const f = this.focus(), named = d.named();
    this.g.forEach((g, i) => {
      const id = g.s.id, isF = f === id, isN = named.includes(id);
      g.az.to = isF ? -11.5 * DEG : g.home * (f ? 1.04 : 1); g.el.to = isF ? 5.6 * DEG : (isN ? -15.2 : -16.4) * DEG; g.k.to = isF ? 2.15 : isN ? 1.22 : f ? .80 : .94; g.hot.to = isF || isN ? 1 : 0; g.dim.to = (f && !isF) || (named.length && !isN) ? 1 : 0;
      for (const k of ['az', 'el', 'k', 'hot', 'dim']) g[k].step(dt);
    });
    this.ret.az.to = f ? -11.5 * DEG : 0; this.ret.el.to = (f ? 5.6 : 4.8) * DEG; this.ret.k.to = f ? 1.48 : 1; this.ret.open.to = d.mode === 'listening' ? 1 : 0; for (const k in this.ret) this.ret[k].step(dt);
    this.panel.to = f && (d.has('open') || f === 'atlas' && d.line !== 'atlas') ? 1 : 0; this.panel.step(dt);
    this.tests.to = d.has('tests') || (f !== 'ledger') ? TESTS.passed / TESTS.total : 0; this.tests.step(dt);
    if ((d.approved && d.clock - d.approvedAt < dt * 1.5) || (d.landed && d.clock - d.landedAt < dt * 1.5)) this.lockFx = 0;
    // Atlas's mark on the tape slides from when it asked to now, once you have answered.
    this.asked.to = d.approved ? -1 : -6; this.asked.step(dt); this.trim.to = d.approved ? 1 : 0; this.trim.step(dt);
    this.scan = d.mode === 'thinking' ? 6 + ((d.since() * 90) % 80) : -50;
    this.view();
    this.cap.update(); this.text(f);
  }
  // Saying "go ahead" is still about Atlas, so it stays in the centre while he listens.
  focus() { return this.dir.line === 'go' ? 'atlas' : this.dir.focus(); }
  view() {
    const e = this.e; this.P = M4.persp(52 * DEG, e.cssW / e.cssH, .1, 200); this.fit = clamp((e.cssW / e.cssH) / 1.45, .62, 1.12);
    this.vm = M4.mul(this.P, M4.mul(M4.rx(-this.pitch.x), M4.ry(this.yaw.x)));
    this.hud = M4.mul(M4.ry(-this.hy.x * .72), M4.rx(this.hp.x * .72)); this.hud = M4.mul(this.hud, M4.scale(1));
  }
  G(g) { return { az: g.az.x * this.fit, el: g.el.x, k: g.k.x }; }
  on(t0, len = .6) { return easeOut((this.boot - t0) / len); }

  render() {
    const e = this.e, d = this.dir, B = this.dyn.clear(), C = this.CY, W = this.WH, A = this.AL, t = this.spin; this.pts.clear();
    // Time across the top: the last hour, with a mark where each session last changed.
    const tp = this.on(.25, .9), span = 27 * DEG * this.fit, el = 19.2 * DEG, X = m => (m + 60) / 75 * 2 * span - span, now = new Date();
    for (let m = -60; m <= 15; m++) { const a = X(m); if (Math.abs(a) > span * tp) continue; const mm = (now.getMinutes() + m + 1440) % 60, big = mm % 10 === 0, g = { az: a, el }; const past = m <= 0 ? 1 : .45; this.seg(g, 0, 0, 0, big ? .021 : .010, this.col(C, (big ? .75 : .32) * past), big ? 1.4 : 1); }
    this.arc({ az: 0, el }, 0, 0, 0, C); let p = null; for (let i = -40; i <= 40; i++) { const a = i / 40 * span * tp, q = polar(a, el - .004); if (p) B.line(p, q, this.col(C, .35), 1); p = q; }
    const nowG = { az: X(0), el }; this.seg(nowG, 0, -.016, 0, .036, this.col(W, .95 * tp), 1.6);
    const marks = { ledger: -14, atlas: this.asked.x, trip: -20, home: -3 }; const nm = d.named().concat(this.focus() || []);
    for (const id in marks) { const g = { az: X(marks[id]), el }, h = nm.includes(id) ? 1 : 0, c = d.stateOf(id) === 'waiting' ? A : W, z = .005 + h * .003; this.seg(g, 0, -.010 - z, z, -.010, this.col(c, .9 * tp), 1.4); this.seg(g, z, -.010, 0, -.010 + z, this.col(c, .9 * tp), 1.4); this.seg(g, 0, -.010 + z, -z, -.010, this.col(c, .9 * tp), 1.4); this.seg(g, -z, -.010, 0, -.010 - z, this.col(c, .9 * tp), 1.4); if (h) this.seg(g, 0, -.018, 0, -.034, this.col(c, .8), 1); }

    // Edges: how loud you are on the left, how loud he is on the right.
    for (const side of [-1, 1]) { const g = { az: 0, el: 1 * DEG }, r = .60 * this.fit, k = this.on(.1, .9), live = side < 0 ? (d.mode === 'listening' ? d.level : 0) : (d.mode === 'speaking' ? d.level : 0);
      for (let i = -26; i <= 26; i++) { if (Math.abs(i) > 26 * k) continue; const a = side * (Math.PI / 2 + i * .0165), lit = Math.abs(i) < live * 27, s = Math.sin(a), c = Math.cos(a), L = lit ? .030 : i % 13 === 0 ? .020 : .010; this.seg(g, r * s, r * c, (r - L) * s, (r - L) * c, this.col(lit ? W : C, lit ? .95 : .30), lit ? 1.8 : 1); }
      this.arc(g, r + .008, side * (Math.PI / 2 - .46 * k), side * (Math.PI / 2 + .46 * k), this.col(C, .28), 1, 30); }

    // The voice: a ring of bars that follows what he is actually saying.
    const R = { az: this.ret.az.x * this.fit, el: this.ret.el.x }, k = this.ret.k.x, rk = this.on(.35, .8), f = this.focus(), lift = d.level, think = d.mode === 'thinking' ? 1 : 0, op = this.ret.open.x;
    const r0 = .083 * k, N = 96;
    for (let i = 0; i < N; i++) { if (i / N > rk) break; const m = Math.abs(((i + N / 4) % N) / N * 2 - 1), b = d.bands[Math.min(23, Math.floor(m * 23))] || 0, a = i / N * TAU, L = .0045 + (d.mode === 'speaking' || d.mode === 'listening' ? b * .040 * Math.sqrt(k) : 0) + (think ? .012 * Math.max(0, Math.sin(a * 2 - t * 14)) : 0), s = Math.sin(a), c = Math.cos(a), hot = clamp(b * 1.5); this.seg(R, r0 * s, r0 * c, (r0 + L) * s, (r0 + L) * c, [lerp(C[0], W[0], hot), lerp(C[1], W[1], hot), 1, .42 + hot * .58], 1.5); }
    const w1 = t * (.22 + think * 3), w2 = -t * (.15 + think * 2.2), rr = r0 * .88;
    for (let i = 0; i < 3; i++) { const a = w1 + i * TAU / 3, L = lerp(1.25, 2.09, op) * rk; this.arc(R, rr, a, a + L, this.col(C, .55 + lift * .4), 1.6); }
    for (let i = 0; i < 4; i++) { const a = w2 + i * TAU / 4; this.arc(R, r0 * 1.62 + .008, a, a + .72 * rk, this.col(C, .26), 1); this.arc(R, r0 * 1.62 + .013, a + .1, a + .34 * rk, this.col(W, .5), 2); }
    if (!f) { const q = r0 * .60; this.arc(R, q, 0, TAU * rk, this.col(C, .16), 1); for (let i = 0; i < 4; i++) { const a = i * Math.PI / 2, s = Math.sin(a), c = Math.cos(a), z = q * lerp(.36, .20, op); this.seg(R, z * s, z * c, q * .62 * s, q * .62 * c, this.col(W, .55), 1.2); } this.pts.point(this.at(R, 0, 0), 3 + lift * 7, this.col(W, .9 * rk)); }

    // Five instruments, one per session.
    this.g.forEach((g, i) => {
      const q = this.G(g), b = this.on(.5 + i * .07, .6), st = d.stateOf(g.s.id), hot = g.hot.x, dim = 1 - g.dim.x * .62, al = st === 'waiting', base = al ? A : C, r = .046 * q.k * lerp(.7, 1, b); if (b <= 0) return;
      const pulse = al ? .72 + .28 * Math.sin(t * 5.2) : 1, a1 = (.34 + hot * .3) * dim * b;
      for (let j = 0; j < 48; j++) { const a = j / 48 * TAU, big = j % 12 === 0, s = Math.sin(a), c = Math.cos(a), o = r * 1.17; this.seg(q, o * s, o * c, (o + r * (big ? .16 : .08)) * s, (o + r * (big ? .16 : .08)) * c, this.col(base, a1 * (st === 'quiet' ? .45 : 1)), 1); }
      if (st === 'working') {
        const id = g.s.id, prog = id === 'ledger' ? this.tests.x : id === 'atlas' ? Math.min(.97, (d.clock - d.approvedAt) / 9.2) : null;
        this.arc(q, r, 0, TAU, this.col(C, .20 * dim * b), 1);
        if (prog != null) { this.arc(q, r, 0, TAU * prog * b, this.col(W, (.85 + hot * .15) * dim), 2.6 + hot * 1.6); const a = TAU * prog * b; this.seg(q, r * .9 * Math.sin(a), r * .9 * Math.cos(a), r * 1.1 * Math.sin(a), r * 1.1 * Math.cos(a), this.col(W, dim), 1.6); }
        else { const a = t * 1.5; this.arc(q, r, a, a + 1.5, this.col(W, .85 * dim * b), 2.6); }
        for (let j = 0; j < 3; j++) { const a = -t * .9 + j * TAU / 3; this.arc(q, r * .55, a, a + 1.15, this.col(C, .7 * dim * b), 1.4); }
      } else if (al) {
        for (let j = 0; j < 4; j++) { const a = j * Math.PI / 2 + Math.PI / 4; this.arc(q, r * (1 + .04 * Math.sin(t * 5.2)), a - .5, a + .5, this.col(A, pulse * b * Math.max(dim, .8)), 3.2); }
        this.seg(q, 0, r * .42, 0, -r * .10, this.col(A, pulse * b), 3); this.pts.point(this.at(q, 0, -r * .36), 4 * Math.sqrt(q.k), this.col(A, pulse * b));
      } else if (st === 'done') {
        this.arc(q, r, 0, TAU * b, this.col(C, .8 * dim), 2.2); // His tick is drawn, not dropped in.
        const w = g.s.id === 'atlas' ? clamp((d.clock - d.landedAt) / .55) : 1, u = easeOut(clamp(w * 2.2)), v = easeOut(clamp(w * 1.8 - .8)), c = this.col(W, .95 * dim * b);
        this.seg(q, -r * .34, 0, lerp(-r * .34, -r * .08, u), lerp(0, -r * .27, u), c, 2.2); if (v > 0) this.seg(q, -r * .08, -r * .27, lerp(-r * .08, r * .38, v), lerp(-r * .27, r * .30, v), c, 2.2);
      } else { for (let j = 0; j < 24; j++) { const a = j / 24 * TAU; this.arc(q, r, a, a + .08, this.col(C, .34 * dim * b), 1.4, 1); } this.seg(q, -r * .26, 0, r * .26, 0, this.col(C, .45 * dim * b), 1.8); }
      if (g.s.id === 'atlas' && this.lockFx < 1.1) { const z = this.lockFx; this.arc(q, r * (1.1 + easeOut(z) * .6), 0, TAU, this.col(W, (1 - z / 1.1) * .9), 2, 72); }
    });
    // The readout frame, joined to the instrument by a leader line.
    const pk = clamp(this.panel.x); if (pk > .01 && this.panRect) {
      const L = this.panRect, un = (x, y) => this.unproject(x, y), c = this.col(C, .75 * pk), x0 = L.x - 16, y0 = L.y - 14, x1 = L.x + L.w + 16, y1 = L.y + L.h + 14 - L.cut * clamp(this.trim.x), s = 16;
      const ln = (a, b, col = c, w = 1.3) => B.line(un(...a), un(...b), col, w);
      ln([x0, y0 + s], [x0, y0]); ln([x0, y0], [x0 + s, y0]); ln([x0, y1 - s], [x0, y1]); ln([x0, y1], [x0 + s, y1]); ln([x1, y0 + s], [x1, y0]); ln([x1, y0], [x1 - s, y0]); ln([x1, y1 - s], [x1, y1]); ln([x1, y1], [x1 - s, y1]);
      const o = e.project(this.at(R, r0 * 1.62 + .02, 0), this.hud), yb = clamp(o.y, y0 + 24, y1 - 24); ln([o.x, o.y], [lerp(o.x, x0, pk), yb], this.col(C, .6 * pk), 1); this.pts.point(un(o.x, o.y), 4, this.col(W, pk));
    }
    e.level = d.level; e.begin(this.vm);
    e.draw(this.world, this.wm, { uScan: this.scan, uGain: this.on(0, 1.2) }); e.draw(this.dyn, this.lm, { uModel: this.hud }); e.draw(this.pts, this.pm, { uModel: this.hud }); e.end(this.look());
  }
  // CSS pixels back onto the instrument sphere, so drawn frames line up with real text.
  unproject(x, y) {
    const e = this.e, th = Math.tan(26 * DEG), nx = (x / e.cssW * 2 - 1) * th * e.cssW / e.cssH, ny = (1 - y / e.cssH * 2) * th; let v = V.norm([nx, ny, -1]);
    const inv = m => [m[0], m[4], m[8], 0, m[1], m[5], m[9], 0, m[2], m[6], m[10], 0, 0, 0, 0, 1]; const w = M4.apply(inv(M4.mul(M4.mul(M4.rx(-this.pitch.x), M4.ry(this.yaw.x)), this.hud)), v); return [w[0] * 10, w[1] * 10, w[2] * 10];
  }
  text(f) {
    const e = this.e, d = this.dir; e.view = this.vm; const pr = (g, x, y) => e.project(this.at(g, x, y), this.hud);
    this.g.forEach((g, i) => { const q = this.G(g), r = .046 * q.k, p = pr(q, 0, -r * 1.42 - .006), el = this.lab[i], b = this.on(.65 + i * .07, .5), id = g.s.id, isF = f === id; el.style.transform = `translate(${p.x.toFixed(1)}px,${p.y.toFixed(1)}px) translate(-50%,0) scale(${lerp(1, 1.12, g.hot.x).toFixed(3)})`; el.style.opacity = (isF ? 0 : b * (1 - g.dim.x * .3)).toFixed(2); el.className = 'h-g ' + d.stateOf(id) + (isF ? ' focus' : ''); const tx = isF ? '' : d.wordOf(id) + (d.stateOf(id) === 'quiet' ? ' ' : ', ') + d.sinceOf(id); if (el.lastChild.textContent !== tx) el.lastChild.textContent = tx; });
    const now = new Date(), span = 27 * DEG * this.fit, X = m => (m + 60) / 75 * 2 * span - span, off = now.getMinutes() % 10; let n = 0;
    for (let m = -off - 50; m <= 15 && n < 9; m += 10) { if (m < -60) continue; const p = pr({ az: X(m), el: 19.2 * DEG }, 0, .030), h = new Date(now.getTime() + m * 60000), el = this.hours[n++]; el.style.transform = `translate(${p.x.toFixed(1)}px,${p.y.toFixed(1)}px) translate(-50%,-100%)`; el.style.opacity = this.on(.6) * (m > 0 ? .5 : 1); const s = h.toTimeString().slice(0, 5); if (el.textContent !== s) el.textContent = s; }
    for (; n < 9; n++) this.hours[n].style.opacity = 0;
    const marks = { trip: [-20, 'finished'], ledger: [-14, 'started'], atlas: d.approved ? [-1, d.landed ? 'finished' : 'approved'] : [-6, 'asked'], home: [-3, 'started'] }, nm = d.named().concat(f || []).find(x => marks[x] && x !== 'home');
    if (nm) { const [m, v] = marks[nm], p = pr({ az: X(nm === 'atlas' ? this.asked.x : m), el: 19.2 * DEG }, 0, -.040); this.ev.style.transform = `translate(${p.x.toFixed(1)}px,${p.y.toFixed(1)}px) translate(-50%,0)`; const s = `${byId[nm].repo} ${v} ${new Date(now.getTime() + m * 60000).toTimeString().slice(0, 5)}`; if (this.ev.textContent !== s) this.ev.textContent = s; this.ev.style.opacity = 1; } else this.ev.style.opacity = 0;
    const key = f || ''; if (key && key !== this.panKey) { this.panKey = key; this.pan.innerHTML = Panels[key](d); this.pan.querySelectorAll('[data-ask]').forEach(b => b.onclick = () => app.ask(b.dataset.ask)); }
    if (key) Panels.sync(this.pan, d, this.tests.x);
    const p = pr({ az: 2.6 * DEG * this.fit, el: 5.6 * DEG }, 0, 0); const h = this.pan.offsetHeight, w = this.pan.offsetWidth; const x = clamp(p.x, 0, e.cssW - w - 30), y = clamp(p.y - h / 2, 60, e.cssH - h - 210); this.pan.style.transform = `translate(${x.toFixed(1)}px,${y.toFixed(1)}px)`; this.pan.style.opacity = clamp(this.panel.x * 1.4 - .3).toFixed(2); this.pan.style.pointerEvents = this.panel.x > .6 ? 'auto' : 'none'; const acts = this.pan.querySelector('.acts'); this.panRect = f || this.panel.x > .02 ? { x, y, w, h, cut: acts ? acts.offsetHeight + 12 : 0 } : null;
  }
}
