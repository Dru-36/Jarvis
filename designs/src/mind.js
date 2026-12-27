// 3. Mind (2015). Jarvis himself: a gold sphere of angular circuitry. Each session is a region of it.
'use strict';

class Mind {
  constructor(e, root, dir) {
    this.e = e; this.root = root; this.dir = dir;
    this.dirs = [[-58, 20], [-27, -30], [4, 33], [33, -22], [62, 16]].map(([a, b]) => polar(a * DEG, b * DEG, 1).map((v, i) => i === 2 ? -v : v));   // all five face you when he is at rest
    const glsl = `uniform float uSt[5], uHot[5], uFoc[5], uBand[24]; uniform vec3 uDirs[5]; uniform float uAny, uThink, uWave, uIn; uniform int uWaveAt;
      vec3 swirl(vec3 p, float a){ float c = cos(a), s = sin(a); return vec3(c * p.x + s * p.z, p.y, c * p.z - s * p.x); }
      vec3 deform(vec3 p, vec4 e, float u){
        vec3 n = normalize(p); float r = length(p), lat = abs(n.y); int b = int(clamp(lat * 23., 0., 23.));
        float grow = clamp(uIn * 1.6 - e.w * .6, 0., 1.); grow = 1. - pow(1. - grow, 3.);
        r *= mix(1.5, 1., grow) * (1. + uBand[b] * .085 * (.5 + e.z * .6) + uLevel * .018 - uThink * .045);
        return swirl(n, uThink * (e.z - .45) * 1.5 * sin(uTime * 2.1)) * r; }
      vec4 tint(vec4 c, vec3 p, vec4 e, float u){
        int k = int(e.x); vec3 n = normalize(p); float st = uSt[k], f = uFoc[k], near = max(0., dot(n, uDirs[k]));
        float speed = st < .5 ? .0 : st < 1.5 ? .42 : st < 2.5 ? .0 : .07; speed += uThink * 1.3;
        float x = fract(u * .55 - uTime * speed + e.y), pulse = exp(-x * 9.) * step(.001, speed);
        vec3 gold = mix(vec3(1., .27, .05), vec3(1., .66, .24), e.z), col = gold; float a = c.a * (.50 + e.z * .30);
        a += pulse * (st > .5 ? .95 : .3); col = mix(col, vec3(1., .90, .66), pulse * .8);
        float knot = smoothstep(.80, .97, near);
        float hot = uHot[k] * knot, breathe = .80 + .20 * sin(uTime * 2.4);   // needs you: eases to and from white-blue, and stays short of burning out
        col = mix(col, vec3(.74, .90, 1.), hot); a += hot * breathe * mix(.20, .16, f) * (.3 + .7 * e.z); a *= mix(1., mix(.66, 1., f), hot);
        if (st < .5) a *= mix(1., mix(.30, 1.1, f), smoothstep(.55, .85, near));
        if (st > 2.5) a += knot * .30;
        a *= mix(1., mix(.30, 1.25, f), uAny);
        float w = acos(clamp(dot(n, uDirs[uWaveAt]), -1., 1.)) - uWave; a += exp(-w * w * 60.) * 1.3 * step(0., uWave) * smoothstep(3.6, 2., uWave);
        float z = (uModel * vec4(p, 0.)).z / length(uModel[0].xyz); a *= mix(.13, 1., smoothstep(-.75, .65, z));
        float grow = clamp(uIn * 1.6 - e.w * .6, 0., 1.); return vec4(col, a * grow); }`;
    this.lm = e.lineMaterial(glsl); this.pm = e.pointMaterial(glsl); this.pl = e.lineMaterial();
    this.halo = e.pointMaterial(`vec3 deform(vec3 p, vec4 e, float u){ float a = uTime * e.x + e.y, c = cos(a), s = sin(a); vec3 q = vec3(c * p.x + s * p.z, p.y + sin(uTime * .4 + e.y * 9.) * .03, c * p.z - s * p.x); return q * (1. + uLevel * .16 * e.z); } vec4 tint(vec4 c, vec3 p, vec4 e, float u){ return vec4(c.rgb, c.a * (.7 + uLevel * 1.2)); }`);
    this.L = e.batch('line', false); this.P = e.batch('point', false); this.H = e.batch('point', false); this.R = e.batch('line'); this.circuit();
    const r = rng(77); for (let i = 0; i < 1500; i++) { const y = r() * 2 - 1, a = r() * TAU, q = Math.sqrt(1 - y * y), R = 1.10 + Math.pow(r(), 2.2) * 1.15; this.H.point([q * Math.cos(a) * R, y * R, q * Math.sin(a) * R], .8 + r() * 1.5, [1, .55 + r() * .25, .22, .10 + r() * .28], [(.02 + r() * .05) / R, r() * TAU, r(), 0]); }
    this.yaw = new Spring(0, 1.0); this.pit = new Spring(0, 1.0); this.zoom = new Spring(4.75, .9); this.sx = new Spring(0, .9); this.sy = new Spring(.20, .9); this.any = new Spring(0, .5); this.think = new Spring(0, .5); this.foc = SESSIONS.map(() => new Spring(0, .5)); this.hot = SESSIONS.map(s => new Spring(s.state === 'waiting' ? 1 : 0, .9)); this.panel = new Spring(0, .4); this.tests = new Spring(0, 1); this.boot = 0; this.wave = -1; this.dom();
  }
  look() { const l = this.dir.level; return { bgA: [.017, .008, .006], bgB: [.022, .010, .006], glow: [.105 + l * .10, .036 + l * .036, .010 + l * .008], glowAt: [this.gx || .5, this.gy || .55], glowR: .46, bloom: .60, spread: .95, vig: .55, ca: .006, grain: .02 }; }
  // Traces walk a square grid on each face of a cube, then the cube is inflated to a sphere, which keeps the corners crisp.
  circuit() {
    const r = rng(2015), G = 26, faces = [(u, v) => [u, v, 1], (u, v) => [-u, v, -1], (u, v) => [1, v, -u], (u, v) => [-1, v, u], (u, v) => [u, 1, -v], (u, v) => [u, -1, v]];
    const pt = (f, i, j, R) => { const s = x => Math.tan((x / G) * Math.PI / 4); return V.mul(V.norm(faces[f](s(i), s(j))), R); }, reg = p => { const n = V.norm(p); let b = 0, m = -9; this.dirs.forEach((d, i) => { const q = V.dot(n, d); if (q > m) { m = q; b = i; } }); return b; };
    const shells = [[1, 190, 1.0], [.90, 130, .8], [.77, 84, .55], [.60, 52, .3], [.40, 26, .1]];
    for (const [R, count, zv] of shells) for (let f = 0; f < 6; f++) {
      const used = new Set(), key = (i, j) => i * 1000 + j;
      for (let t = 0; t < count / 1.6; t++) {
        let i = Math.round((r() * 2 - 1) * G), j = Math.round((r() * 2 - 1) * G), d = Math.floor(r() * 4), n = 4 + Math.floor(r() * r() * 30), u = 0; if (used.has(key(i, j))) continue; const k = reg(pt(f, i, j, 1)), ph = r(), w = r(), ex = [k, ph, zv, w], wid = r() < .14 ? 1.9 : 1, al = .26 + r() * .30; let p = pt(f, i, j, R), first = p, steps = 0;
        while (n-- > 0) { if (r() < .30) d = (d + (r() < .5 ? 1 : 3)) % 4; const di = [1, 0, -1, 0][d], dj = [0, 1, 0, -1][d], ni = i + di, nj = j + dj; if (Math.abs(ni) > G || Math.abs(nj) > G || used.has(key(ni, nj))) { d = (d + 1) % 4; continue; } used.add(key(ni, nj)); const q = pt(f, ni, nj, R); this.L.line(p, q, [1, .6, .2, al], wid, ex, u, u + .10); u += .10; p = q; i = ni; j = nj; steps++; }
        if (steps > 1) { this.P.point(p, 2.2 + r() * 1.6, [1, .8, .45, .8], ex); if (r() < .4) this.P.point(first, 2, [1, .8, .45, .6], ex); if (R > .6 && r() < .10) { const deep = V.mul(p, .62 / 1); this.L.line(p, deep, [1, .5, .15, .30], 1, ex, u, u + .5); } }
      }
    }
    // A chip marks the middle of each region.
    this.dirs.forEach((c, k) => { const up = Math.abs(c[1]) > .9 ? [1, 0, 0] : [0, 1, 0], a = V.norm(V.cross(up, c)), b = V.cross(c, a), at = (x, y, R) => V.mul(V.norm(V.add(c, V.add(V.mul(a, x), V.mul(b, y)))), R); const ex = [k, 0, 1, .2];
      [[.055, 2.2, .95], [.085, 1, .6], [.150, 1.4, .8]].forEach(([s, w, al], n) => { const P = [[-s, -s], [s, -s], [s, s], [-s, s]]; for (let i = 0; i < 4; i++) { const p = P[i], q = P[(i + 1) % 4]; if (n === 2) { const m = .38; this.L.line(at(...p, 1.02), at(lerp(p[0], q[0], m), lerp(p[1], q[1], m), 1.02), [1, .8, .4, al], w, ex); this.L.line(at(lerp(q[0], p[0], m), lerp(q[1], p[1], m), 1.02), at(...q, 1.02), [1, .8, .4, al], w, ex); } else this.L.line(at(...p, 1.02), at(...q, 1.02), [1, .8, .4, al], w, ex); } });
      for (let i = -3; i <= 3; i++) for (const s of [-1, 1]) { this.L.line(at(i * .024, s * .085, 1.02), at(i * .024, s * .125, 1.02), [1, .7, .3, .6], 1, ex, 0, .1); this.L.line(at(s * .085, i * .024, 1.02), at(s * .125, i * .024, 1.02), [1, .7, .3, .6], 1, ex, 0, .1); } this.P.point(at(0, 0, 1.02), 5, [1, .9, .6, 1], ex); });
  }
  dom() {
    this.root.className = 'layer mind'; this.root.innerHTML = `<svg class="m-lines" aria-hidden="true">${SESSIONS.map(() => '<path/>').join('')}</svg>${SESSIONS.map(s => `<button class="m-l" data-id="${s.id}"><b>${s.repo}</b><span></span></button>`).join('')}<section class="m-panel" aria-live="polite"></section><div class="cap"></div>`;
    this.lab = [...this.root.querySelectorAll('.m-l')]; this.paths = [...this.root.querySelectorAll('path')]; this.pan = this.root.querySelector('.m-panel'); this.cap = new Caption(this.root.querySelector('.cap'), this.dir); this.key = '';
    this.lab.forEach(b => b.onclick = () => app.ask({ ledger: 'ledger', atlas: 'atlas' }[b.dataset.id] || 'overview'));
  }
  enter() { this.boot = 0; this.wave = -1; }
  on_(k, v) { if (k === 'cue' && v === 'approve') this.wave = 0; }

  update(dt) {
    const d = this.dir, f = d.focus(), nm = d.named(), still = app.calm; this.boot += dt; if (this.wave >= 0) { this.wave += dt * 1.7; if (this.wave > 4) this.wave = -1; }
    const look = f || (nm.length === 1 ? nm[0] : null), c = look ? this.dirs[byId[look].i] : null, part = f ? 1 : .38, sway = still ? 0 : Math.sin(this.boot * .21) * .10;
    this.yaw.to = (c ? -Math.atan2(c[0], c[2]) * part : 0) + sway * (f ? .5 : 1) + (still ? 0 : app.ptr.x * .10); this.pit.to = (c ? Math.asin(c[1]) * part * .85 : 0) + (still ? 0 : app.ptr.y * .07);
    this.zoom.to = f ? 3.75 : 4.75; const w = this.e.cssW / this.e.cssH; this.sx.to = f ? -.78 * clamp(w / 1.6, .6, 1.15) : 0; this.sy.to = f ? .20 : .17; this.any.to = f || nm.length ? 1 : 0; this.think.to = d.mode === 'thinking' ? 1 : 0; this.foc.forEach((s, i) => { s.to = SESSIONS[i].id === f || nm.includes(SESSIONS[i].id) ? 1 : 0; s.step(dt); }); this.hot.forEach((s, i) => { s.to = d.stateOf(SESSIONS[i].id) === 'waiting' ? 1 : 0; s.step(dt); });
    this.panel.to = f ? 1 : 0; this.tests.to = f === 'ledger' && (d.has('tests') || d.mode === 'idle') ? TESTS.passed / TESTS.total : 0; for (const k of ['yaw', 'pit', 'zoom', 'sx', 'sy', 'any', 'think', 'panel', 'tests']) this[k].step(dt);
    const e = this.e; this.vm = M4.mul(M4.persp(38 * DEG, w, .1, 40), M4.move(this.sx.x, this.sy.x, -this.zoom.x)); this.md = M4.mul(M4.rx(this.pit.x), M4.ry(this.yaw.x)); e.view = this.vm; const g = e.project([0, 0, 0]); this.gx = g.x / e.cssW; this.gy = 1 - g.y / e.cssH;
    this.cap.update(); this.text(f, nm);
  }
  render() {
    const e = this.e, d = this.dir, R = this.R.clear(), t = this.boot, k = clamp(t / 1.6); e.level = d.level; const st = SESSIONS.map(s => ({ quiet: 0, working: 1, waiting: 2, done: 3 }[d.stateOf(s.id)]));
    // Angular orbit rings: segments with stepped edges, never plain circles.
    const ring = (r, tilt, spin, n, a, w, skip) => { const M = M4.mul(M4.rx(tilt), M4.ry(0)), q = i => { const x = i / n * TAU + spin; const p = [r * Math.cos(x), 0, r * Math.sin(x)]; return M4.apply(M, p); }; for (let i = 0; i < n; i++) { if (i % skip === skip - 1 || i / n > k) continue; const p = q(i), s = q(i + 1), al = a * lerp(.25, 1, smooth(-1.2, 1.2, p[2])); R.line(p, s, [1, .62, .24, al], w); if (i % skip === 0) { const o = 1.035; R.line(p, V.mul(p, o), [1, .72, .34, al], w); } if (i % (skip * 2) === 1) R.line(V.mul(p, 1.035), V.mul(s, 1.035), [1, .72, .34, al * 1.2], w * 1.5); } };
    const l = d.level; ring(1.26 + l * .05, .42, t * .05, 96, .34, 1, 12); ring(1.42 + l * .09, -.30, -t * .035, 72, .24, 1, 9); ring(1.62 + l * .12, .12, t * .022, 60, .16, 1, 6);
    e.begin(this.vm); const u = { uModel: this.md, uSt: st, uFoc: this.foc.map(s => s.x), uHot: this.hot.map(s => s.x), uBand: d.bands, uDirs: this.dirs.flat(), uAny: this.any.x, uThink: this.think.x, uWave: this.wave, uWaveAt: byId.atlas.i, uIn: clamp(t / 1.5) };
    const fine = clamp(Math.pow(Math.min(e.cssH / 919, e.cssW / 1470), 1.3), .65, 1), g = lerp(fine, 1, this.panel.x);   // a smaller sphere packs its traces tighter, so each one is dimmer
    e.draw(this.L, this.lm, { ...u, uGain: g }); e.draw(this.P, this.pm, { ...u, uGain: .9 * g }); e.draw(this.H, this.halo, { uModel: this.md, uGain: k * lerp(1, .6, this.any.x) }); e.draw(this.R, this.pl, { uModel: M4.rx(this.pit.x * .4), uGain: lerp(1, .55, this.panel.x) }); e.end(this.look());
  }
  text(f, nm) {
    const e = this.e, d = this.dir, o = e.project([0, 0, 0]);
    this.dirs.forEach((c, i) => {
      const id = SESSIONS[i].id, a = e.project(V.mul(c, 1.03), this.md), b = e.project(V.mul(c, 1.03 + .01), this.md); let dx = a.x - o.x, dy = a.y - o.y; const L = Math.hypot(dx, dy) || 1, R = Math.min(e.cssH * .375, e.cssW * .27), side = Math.abs(dx) < 40 ? 0 : Math.sign(dx); dx /= L; dy /= L; void b;
      const x = o.x + dx * R * 1.18, y = Math.max(44, o.y + dy * R), el = this.lab[i], hot = nm.includes(id), show = (f ? 0 : nm.length && !hot ? .6 : 1) * clamp(this.boot * 1.3 - 1 - i * .1); el.style.transform = `translate(${x.toFixed(1)}px,${y.toFixed(1)}px) translate(${side === 0 ? -50 : side > 0 ? 0 : -100}%,-50%)`; el.style.textAlign = side === 0 ? 'center' : side > 0 ? 'left' : 'right'; el.style.opacity = show.toFixed(2); el.style.pointerEvents = show > .3 ? 'auto' : 'none'; el.className = 'm-l ' + d.stateOf(id); const s = d.wordOf(id) + (d.stateOf(id) === 'quiet' ? ' ' : ', ') + d.sinceOf(id); if (el.lastChild.textContent !== s) el.lastChild.textContent = s;
      const p = this.paths[i], ex = x - side * 10, ey = side === 0 ? y + (dy < 0 ? 26 : -26) : y; p.setAttribute('d', `M${a.x.toFixed(1)} ${a.y.toFixed(1)}L${(side === 0 ? a.x : ex - side * 24).toFixed(1)} ${ey.toFixed(1)}L${ex.toFixed(1)} ${ey.toFixed(1)}`); p.style.opacity = (show * .55).toFixed(2); p.setAttribute('class', d.stateOf(id));
    });
    if (f && f !== this.key) { this.key = f; this.pan.innerHTML = Panels[f](d); this.pan.querySelectorAll('[data-ask]').forEach(b => b.onclick = () => app.ask(b.dataset.ask)); } if (this.key) Panels.sync(this.pan, d, this.tests.x); this.pan.style.opacity = clamp(this.panel.x * 1.5 - .4).toFixed(2); this.pan.style.pointerEvents = this.panel.x > .6 ? 'auto' : 'none';
  }
}
