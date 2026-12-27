// The final mix: the original's gold circuit sphere as the outside, Synapse's neurons as the inside.
'use strict';

const NEURON = .86;   // the living part sits just inside the shell

class Cortex extends Synapse {
  build() {
    super.build(); const e = this.e, r = rng(3150); this.root.dataset.kind = 'cortex';
    // At the heart of each knot sits the original's chip.
    this.dirs.forEach((c, k) => { const a = V.norm(V.cross([0, 1, 0], c)), b = V.cross(c, a), at = (x, y) => V.add(V.mul(c, .70), V.add(V.mul(a, x), V.mul(b, y))), ex = [k, .1, 1, .95];
      for (const [s, w, al] of [[.030, 2, .9], [.048, 1, .55], [.078, 1.5, .75]]) for (let q = 0; q < 4; q++) { const p = [[-s, -s], [s, -s], [s, s], [-s, s]], m = p[q], n = p[(q + 1) % 4]; if (s > .07) { this.L.line(at(...m), at(lerp(m[0], n[0], .36), lerp(m[1], n[1], .36)), [1, 1, 1, al], w, ex, 0, .05); this.L.line(at(lerp(n[0], m[0], .36), lerp(n[1], m[1], .36)), at(...n), [1, 1, 1, al], w, ex, 0, .05); } else this.L.line(at(...m), at(...n), [1, 1, 1, al], w, ex, 0, .05); }
      for (let i = -2; i <= 2; i++) for (const s of [-1, 1]) { this.L.line(at(i * .018, s * .048), at(i * .018, s * .068), [1, 1, 1, .6], 1, ex, 0, .05); this.L.line(at(s * .048, i * .018), at(s * .068, i * .018), [1, 1, 1, .6], 1, ex, 0, .05); }
      // Nerves climb from each knot and plug into the shell, so its thoughts surface as light in the circuits.
      for (let t = 0; t < 26; t++) { const x = (r() * 2 - 1) * .62, y = (r() * 2 - 1) * .62, end = V.mul(V.norm(V.add(c, V.add(V.mul(a, x), V.mul(b, y)))), .985 / NEURON), from = V.add(V.mul(c, .66), V.mul(V.add(V.mul(a, x), V.mul(b, y)), .22)), mid = V.add(V.mul(c, .90), V.mul(V.add(V.mul(a, x), V.mul(b, y)), .38 + r() * .2)), N = 16, at2 = v => V.add(V.add(V.mul(from, (1 - v) * (1 - v)), V.mul(mid, 2 * v * (1 - v))), V.mul(end, v * v)), e2 = [k, r(), .9, .8]; for (let i = 0; i < N; i++) this.L.line(at2(i / N), at2((i + 1) / N), [1, 1, 1, .20], 1.1, e2, i / N * .9, (i + 1) / N * .9); this.P.point(end, 3.4, [1, 1, 1, .8], e2); } });
    // The shell is the original's own circuitry, outer layers only.
    this.SL = e.batch('line', false); this.SP = e.batch('point', false); const far = p => Math.hypot(...p) > .85;
    Mind.prototype.circuit.call({ dirs: this.dirs, L: { line: (a, b, ...x) => far(a) && far(b) && this.SL.line(a, b, ...x) }, P: { point: (p, ...x) => far(p) && this.SP.point(p, ...x) } });
    const glsl = `uniform float uSt[5], uHot[5], uFoc[5], uBand[24]; uniform vec3 uDirs[5], uAt; uniform float uAny, uThink, uWave, uIn, uOpen; uniform int uWaveAt;
      vec3 deform(vec3 p, vec4 e, float u){
        vec3 n = normalize(p); float r = length(p); int b = int(clamp(abs(n.y) * 23., 0., 23.)); float g = clamp(uIn * 1.6 - e.w * .6, 0., 1.); g = 1. - pow(1. - g, 3.);
        r *= mix(1.5, 1., g) * (1. + uBand[b] * .085 * (.5 + e.z * .6) + uLevel * .018 - uThink * .045);
        float a = uThink * (e.z - .45) * 1.5 * sin(uTime * 2.1), c = cos(a), s = sin(a); n = vec3(c * n.x + s * n.z, n.y, c * n.z - s * n.x);
        float th = acos(clamp(dot(n, uAt), -1., 1.)), to = th + uOpen * (.44 + .05 * e.z) * pow(1. - th / 3.1416, 2.); vec3 side = n - uAt * dot(n, uAt); side /= max(length(side), 1e-4);
        n = uAt * cos(to) + side * sin(to); r *= 1. + uOpen * .06 * exp(-th * th * 4.); return n * r; }
      vec4 tint(vec4 c, vec3 p, vec4 e, float u){
        int k = int(e.x); vec3 n = normalize(p); float st = uSt[k], f = uFoc[k], near = max(0., dot(n, uDirs[k])), th = acos(clamp(dot(n, uAt), -1., 1.));
        float sp = (st < .5 ? 0. : st < 1.5 ? .42 : st < 2.5 ? 0. : .07) + uThink * 1.3, x = fract(u * .55 - uTime * sp + e.y), pulse = exp(-x * 9.) * step(.001, sp);
        vec3 col = mix(vec3(1., .34, .07), vec3(1., .70, .28), e.z); float a = c.a * (.40 + e.z * .28) + pulse * (st > .5 ? .7 : .25); col = mix(col, vec3(1., .91, .68), pulse * .8);
        float knot = smoothstep(.84, .98, near), hot = uHot[k] * knot; col = mix(col, vec3(.74, .90, 1.), hot * .9); a *= 1. + hot * .25 * sin(uTime * 2.4); if (st < .5) a *= mix(1., .4, smoothstep(.55, .85, near));
        a *= mix(1., mix(.40, 1.1, f), uAny); a *= 1. - uOpen * (1. - smoothstep(.24, .36, th)); a *= 1. + uOpen * .9 * exp(-pow((th - .40) * 8., 2.));   // the lip of the opening catches the light
        float w = acos(clamp(dot(n, uDirs[uWaveAt]), -1., 1.)) - max(0., uWave - .5); a += exp(-w * w * 60.) * 1.1 * step(.5, uWave) * smoothstep(3.6, 2., uWave);
        float z = (uModel * vec4(p, 0.)).z / length(uModel[0].xyz); a *= mix(.12, 1., smoothstep(-.75, .65, z)); return vec4(col, a * clamp(uIn * 1.6 - e.w * .6, 0., 1.)); }`;
    this.sl = e.lineMaterial(glsl); this.sp = e.pointMaterial(glsl); this.at = [0, 0, 1];
  }
  look() { const l = this.dir.level; return { bgA: [.017, .008, .007], bgB: [.022, .009, .007], glow: [.110 + l * .11, .034 + l * .034, .013 + l * .009], glowAt: [this.gx || .5, this.gy || .55], glowR: .46, bloom: .58, spread: .95, vig: .57, ca: .006, grain: .02 }; }
  aim(dt, f, nm) { this.face(f, nm, .97); const s = this.s; s.zoom.to = f ? 3.5 : 4.75; if (f) { s.sx.to *= .92; s.sy.to = .16; if (s.open.x < .03) this.at = this.dirs[byId[f].i]; const g = this.dirs[byId[f].i]; this.at = V.norm(V.add(V.mul(this.at, 1 - Math.min(1, dt * 4)), V.mul(g, Math.min(1, dt * 4)))); } }
  spot(i) { return this.e.project(V.mul(this.dirs[i], 1.03), this.md); }
  render() {
    const e = this.e, d = this.dir, s = this.s, t = this.boot, k = clamp(t / 1.6), o = clamp(s.open.x, 0, 1), l = d.level, R = this.R.clear(); e.level = l;
    const ring = (r, tilt, spin, n, a, w, skip) => { const M = M4.rx(tilt), q = i => { const x = i / n * TAU + spin; return M4.apply(M, [r * Math.cos(x), 0, r * Math.sin(x)]); }; for (let i = 0; i < n; i++) { if (i % skip === skip - 1 || i / n > k) continue; const p = q(i), z = q(i + 1), al = a * lerp(.25, 1, smooth(-1.2, 1.2, p[2])); R.line(p, z, [1, .62, .24, al], w); if (i % skip === 0) R.line(p, V.mul(p, 1.035), [1, .72, .34, al], w); if (i % (skip * 2) === 1) R.line(V.mul(p, 1.035), V.mul(z, 1.035), [1, .72, .34, al * 1.2], w * 1.5); } }, spin = this.still ? 0 : t; ring(1.26 + l * .05, .42, spin * .05, 96, .32, 1, 12); ring(1.42 + l * .09, -.30, -spin * .035, 72, .22, 1, 9);
    const common = { uSt: SESSIONS.map((_, i) => this.st(i)), uFoc: this.foc.map(x => x.x), uHot: this.hot.map(x => x.x), uDirs: this.dirs.flat(), uAny: s.any.x, uThink: s.think.x, uWave: this.wave, uWaveAt: 1, uFocusZ: s.zoom.x - .58 }, inner = { ...common, uModel: M4.mul(this.md, M4.scale(NEURON)), uIn: clamp((t - .5) / 1.6), uTests: s.tests.x, uHeart: lerp(.5, 1, o), uDof: lerp(3, 8, o) };
    e.begin(this.vm); e.draw(this.L, this.lm, { ...inner, uGain: this.fine() * lerp(.62, .95, o) }); e.draw(this.P, this.pm, { ...inner, uGain: this.fine() * lerp(.70, .92, o) });
    const shell = { ...common, uModel: this.md, uAt: this.at, uOpen: o, uBand: d.bands, uIn: clamp(t / 1.5), uDof: 5 * o }; e.draw(this.SL, this.sl, { ...shell, uGain: this.fine() * .92 }); e.draw(this.SP, this.sp, { ...shell, uGain: this.fine() * .75 });
    e.draw(R, this.pl, { uModel: M4.rx(s.pit.x * .4), uGain: 1 - o * .75 }); e.end(this.look());
  }
}

{ const [original, , synapse] = DESIGNS; synapse.line = 'The living one you picked, unchanged, so you can compare.';
  DESIGNS.splice(0, DESIGNS.length, { key: 'cortex', name: 'Cortex', make: (...a) => new Cortex(...a), line: 'The two together. A gold circuit shell with living neurons inside. Ask about a session and the shell opens to let you in.' }, original, synapse); }
