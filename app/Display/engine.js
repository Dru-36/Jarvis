// Small WebGL2 renderer: glowing lines, points and translucent faces, with bloom.
// Copied from the mockup. One change: the last pass writes premultiplied alpha, so the page is see-through.
// Written from scratch so the visual layer has no third-party code in it.
'use strict';

const V = {
  add: (a, b) => [a[0] + b[0], a[1] + b[1], a[2] + b[2]],
  sub: (a, b) => [a[0] - b[0], a[1] - b[1], a[2] - b[2]],
  mul: (a, s) => [a[0] * s, a[1] * s, a[2] * s],
  dot: (a, b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2],
  cross: (a, b) => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]],
  norm: a => { const l = Math.hypot(a[0], a[1], a[2]) || 1; return [a[0] / l, a[1] / l, a[2] / l]; },
};
const clamp = (x, a = 0, b = 1) => Math.min(b, Math.max(a, x));
const lerp = (a, b, t) => a + (b - a) * t;
const smooth = (a, b, x) => { const t = clamp((x - a) / (b - a)); return t * t * (3 - 2 * t); };
const easeOut = t => 1 - Math.pow(1 - clamp(t), 4);
const TAU = Math.PI * 2;

// Repeatable random numbers, so the artwork is the same on every launch.
function rng(seed) {
  let s = seed >>> 0;
  return () => { s = (s + 0x6D2B79F5) >>> 0; let t = s; t = Math.imul(t ^ (t >>> 15), t | 1); t ^= t + Math.imul(t ^ (t >>> 7), t | 61); return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
}

// A spring that can be retargeted mid-flight without a jump.
class Spring {
  constructor(v = 0, response = 0.45, damping = 1) { this.x = v; this.v = 0; this.to = v; this.r = response; this.d = damping; }
  step(dt) {
    const w = TAU / this.r, n = Math.max(1, Math.ceil(dt / 0.008)), h = dt / n;
    for (let i = 0; i < n; i++) { this.v += (w * w * (this.to - this.x) - 2 * this.d * w * this.v) * h; this.x += this.v * h; }
    return this.x;
  }
  snap(v) { this.x = this.to = v; this.v = 0; }
}

const M4 = {
  ident: () => [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1],
  mul(a, b) { const o = new Array(16); for (let c = 0; c < 4; c++) for (let r = 0; r < 4; r++) o[c * 4 + r] = a[r] * b[c * 4] + a[4 + r] * b[c * 4 + 1] + a[8 + r] * b[c * 4 + 2] + a[12 + r] * b[c * 4 + 3]; return o; },
  persp(fovy, asp, n, f) { const t = 1 / Math.tan(fovy / 2); return [t / asp, 0, 0, 0, 0, t, 0, 0, 0, 0, (f + n) / (n - f), -1, 0, 0, 2 * f * n / (n - f), 0]; },
  move: (x, y, z) => [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, x, y, z, 1],
  scale: s => [s, 0, 0, 0, 0, s, 0, 0, 0, 0, s, 0, 0, 0, 0, 1],
  rx(a) { const c = Math.cos(a), s = Math.sin(a); return [1, 0, 0, 0, 0, c, s, 0, 0, -s, c, 0, 0, 0, 0, 1]; },
  ry(a) { const c = Math.cos(a), s = Math.sin(a); return [c, 0, -s, 0, 0, 1, 0, 0, s, 0, c, 0, 0, 0, 0, 1]; },
  rz(a) { const c = Math.cos(a), s = Math.sin(a); return [c, s, 0, 0, -s, c, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]; },
  apply(m, p) { return [m[0] * p[0] + m[4] * p[1] + m[8] * p[2] + m[12], m[1] * p[0] + m[5] * p[1] + m[9] * p[2] + m[13], m[2] * p[0] + m[6] * p[1] + m[10] * p[2] + m[14], m[3] * p[0] + m[7] * p[1] + m[11] * p[2] + m[15]]; },
};

const LINE_F = 19, POINT_F = 12, FACE_F = 11;

class Engine {
  constructor(canvas) {
    this.canvas = canvas;
    const gl = this.gl = canvas.getContext('webgl2', { alpha: true, premultipliedAlpha: true, antialias: false, powerPreference: 'high-performance' });
    if (!gl) throw new Error('WebGL2 is not available');
    this.hdr = !!gl.getExtension('EXT_color_buffer_float') || !!gl.getExtension('EXT_color_buffer_half_float');
    gl.getExtension('OES_texture_float_linear');
    this.quad = gl.createVertexArray();
    this.corner = this.staticBuf(new Float32Array([0, -1, 1, -1, 0, 1, 1, 1]));
    this.square = this.staticBuf(new Float32Array([-1, -1, 1, -1, -1, 1, 1, 1]));
    this.post();
    this.targets = null;
  }
  staticBuf(data) { const gl = this.gl, b = gl.createBuffer(); gl.bindBuffer(gl.ARRAY_BUFFER, b); gl.bufferData(gl.ARRAY_BUFFER, data, gl.STATIC_DRAW); return b; }
  program(vs, fs) {
    const gl = this.gl, p = gl.createProgram();
    for (const [t, src] of [[gl.VERTEX_SHADER, vs], [gl.FRAGMENT_SHADER, fs]]) {
      const s = gl.createShader(t); gl.shaderSource(s, '#version 300 es\nprecision highp float;\n' + src); gl.compileShader(s);
      if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(s) + '\n' + src.split('\n').map((l, i) => (i + 3) + ' ' + l).join('\n'));
      gl.attachShader(p, s);
    }
    gl.linkProgram(p);
    if (!gl.getProgramParameter(p, gl.LINK_STATUS)) throw new Error(gl.getProgramInfoLog(p));
    const u = {}, n = gl.getProgramParameter(p, gl.ACTIVE_UNIFORMS);
    for (let i = 0; i < n; i++) { const a = gl.getActiveUniform(p, i), k = a.name.replace(/\[0\]$/, ''); u[k] = { loc: gl.getUniformLocation(p, a.name), type: a.type, size: a.size }; }
    return { p, u };
  }
  set(prog, vals) {
    const gl = this.gl;
    for (const k in vals) {
      const d = prog.u[k]; if (!d) continue; const v = vals[k];
      switch (d.type) {
        case gl.FLOAT: d.size > 1 ? gl.uniform1fv(d.loc, v) : gl.uniform1f(d.loc, v); break;
        case gl.FLOAT_VEC2: gl.uniform2fv(d.loc, v); break;
        case gl.FLOAT_VEC3: gl.uniform3fv(d.loc, v); break;
        case gl.FLOAT_VEC4: gl.uniform4fv(d.loc, v); break;
        case gl.FLOAT_MAT4: gl.uniformMatrix4fv(d.loc, false, v); break;
        default: gl.uniform1i(d.loc, v);
      }
    }
  }
  // Every material shares this head. `deform` moves a point; `tint` changes its colour.
  static HEAD = `
    uniform mat4 uView, uModel; uniform vec2 uRes; uniform float uTime, uLevel, uPx, uGain;
    uniform float uFocusZ, uDof;
    float h11(float p){ p = fract(p * .1031); p *= p + 33.33; p *= p + p; return fract(p); }
  `;
  // deform: vec3 deform(vec3 p, vec4 e, float u) ; tint: vec4 tint(vec4 c, vec3 p, vec4 e, float u)
  lineMaterial(glsl = '') {
    const hook = glsl || 'vec3 deform(vec3 p, vec4 e, float u){ return p; } vec4 tint(vec4 c, vec3 p, vec4 e, float u){ return c; }';
    return this.program(`
      layout(location=0) in vec2 k; layout(location=1) in vec3 a; layout(location=2) in vec3 b; layout(location=3) in vec4 col;
      layout(location=4) in float wid; layout(location=5) in vec4 ex; layout(location=6) in vec2 uv;
      ${Engine.HEAD}
      ${hook}
      out vec4 vC; out float vS; out float vW;
      void main(){
        vec3 pa = deform(a, ex, uv.x), pb = deform(b, ex, uv.y);
        vec4 A = uView * uModel * vec4(pa, 1.), B = uView * uModel * vec4(pb, 1.);
        float n = .02;
        if (A.w < n && B.w < n) { gl_Position = vec4(2.,2.,2.,1.); return; }
        if (A.w < n) A = mix(B, A, (B.w - n) / (B.w - A.w)); else if (B.w < n) B = mix(A, B, (A.w - n) / (A.w - B.w));
        vec2 sa = A.xy / A.w * uRes * .5, sb = B.xy / B.w * uRes * .5, d = sb - sa; float L = length(d);
        d = L > 1e-4 ? d / L : vec2(1.,0.);
        vec4 P = mix(A, B, k.x);
        float blur = uDof * abs(P.w - uFocusZ) / max(P.w, .1);
        float w = max(wid, .6) * uPx + blur * uPx, half_ = w * .5 + 1.25;
        vec2 off = vec2(-d.y, d.x) * k.y * half_ + d * (k.x * 2. - 1.) * min(half_, 1.5);
        P.xy += off / (uRes * .5) * P.w;
        gl_Position = P; vS = k.y * half_; vW = w * .5;
        vec4 c = mix(tint(col, a, ex, uv.x), tint(col, b, ex, uv.y), k.x);
        vC = vec4(c.rgb, c.a * min(1., wid * uPx / max(w, .001) + .0) * uGain);
      }`, `
      in vec4 vC; in float vS; in float vW; out vec4 o;
      void main(){ float a = 1. - smoothstep(vW - .5, vW + 1., abs(vS)); o = vec4(vC.rgb * vC.a * a, 1.); }`);
  }
  pointMaterial(glsl = '') {
    const hook = glsl || 'vec3 deform(vec3 p, vec4 e, float u){ return p; } vec4 tint(vec4 c, vec3 p, vec4 e, float u){ return c; }';
    return this.program(`
      layout(location=0) in vec2 k; layout(location=1) in vec3 a; layout(location=2) in float siz; layout(location=3) in vec4 col; layout(location=4) in vec4 ex;
      ${Engine.HEAD}
      ${hook}
      out vec2 vK; out vec4 vC;
      void main(){
        vec4 P = uView * uModel * vec4(deform(a, ex, 0.), 1.);
        if (P.w < .02) { gl_Position = vec4(2.,2.,2.,1.); return; }
        float blur = uDof * 1.6 * abs(P.w - uFocusZ) / max(P.w, .1);
        float r = siz * uPx * .5, R = r + blur * uPx + .75;
        P.xy += k * R / (uRes * .5) * P.w; gl_Position = P; vK = k;
        vec4 c = tint(col, a, ex, 0.); vC = vec4(c.rgb, c.a * uGain * min(1., (r * r + .5) / (R * R)) );
      }`, `
      in vec2 vK; in vec4 vC; out vec4 o;
      void main(){ float d = length(vK); float a = smoothstep(1., .15, d); o = vec4(vC.rgb * vC.a * a * a, 1.); }`);
  }
  faceMaterial(glsl = '') {
    const hook = glsl || 'vec3 deform(vec3 p, vec4 e, float u){ return p; } vec4 tint(vec4 c, vec3 p, vec4 e, float u){ return c; }';
    return this.program(`
      layout(location=0) in vec3 a; layout(location=1) in vec4 col; layout(location=2) in vec4 ex;
      ${Engine.HEAD}
      ${hook}
      out vec4 vC;
      void main(){ gl_Position = uView * uModel * vec4(deform(a, ex, 0.), 1.); vec4 c = tint(col, a, ex, 0.); vC = vec4(c.rgb, c.a * uGain); }`, `
      in vec4 vC; out vec4 o; void main(){ o = vec4(vC.rgb * vC.a, 1.); }`);
  }
  batch(kind, dynamic = true) {
    const gl = this.gl, F = { line: LINE_F, point: POINT_F, face: FACE_F }[kind], vao = gl.createVertexArray(), buf = gl.createBuffer();
    gl.bindVertexArray(vao);
    const attr = (list, div) => { let o = 0; for (const [loc, n] of list) { gl.enableVertexAttribArray(loc); gl.vertexAttribPointer(loc, n, gl.FLOAT, false, F * 4, o * 4); gl.vertexAttribDivisor(loc, div); o += n; } };
    if (kind !== 'face') { gl.bindBuffer(gl.ARRAY_BUFFER, kind === 'line' ? this.corner : this.square); gl.enableVertexAttribArray(0); gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0); }
    gl.bindBuffer(gl.ARRAY_BUFFER, buf);
    if (kind === 'line') attr([[1, 3], [2, 3], [3, 4], [4, 1], [5, 4], [6, 2]], 1);
    if (kind === 'point') attr([[1, 3], [2, 1], [3, 4], [4, 4]], 1);
    if (kind === 'face') attr([[0, 3], [1, 4], [2, 4]], 0);
    gl.bindVertexArray(null);
    return new Batch(this, kind, F, vao, buf, dynamic);
  }
  draw(batch, mat, uniforms = {}) {
    if (!batch.n) return; const gl = this.gl; batch.flush();
    gl.useProgram(mat.p);
    this.set(mat, { uView: this.view, uModel: uniforms.uModel || M4.ident(), uRes: [this.w, this.h], uTime: this.time, uLevel: this.level || 0, uPx: this.dpr, uGain: 1, uDof: 0, uFocusZ: 1, ...uniforms });
    gl.bindVertexArray(batch.vao);
    if (batch.kind === 'face') gl.drawArrays(gl.TRIANGLES, 0, batch.n); else gl.drawArraysInstanced(gl.TRIANGLE_STRIP, 0, 4, batch.n);
    gl.bindVertexArray(null);
  }
  resize(cssW, cssH, dpr) {
    const w = Math.max(2, Math.round(cssW * dpr)), h = Math.max(2, Math.round(cssH * dpr));
    if (this.w === w && this.h === h && this.targets) return;
    this.w = this.canvas.width = w; this.h = this.canvas.height = h; this.dpr = dpr; this.cssW = cssW; this.cssH = cssH;
    const gl = this.gl; if (this.targets) for (const t of this.targets) { gl.deleteTexture(t.tex); gl.deleteFramebuffer(t.fb); }
    this.targets = []; let tw = w, th = h;
    for (let i = 0; i < 7; i++) { this.targets.push(this.target(tw, th)); tw = Math.max(1, tw >> 1); th = Math.max(1, th >> 1); }
  }
  target(w, h) {
    const gl = this.gl, tex = gl.createTexture(), fb = gl.createFramebuffer();
    gl.bindTexture(gl.TEXTURE_2D, tex);
    if (this.hdr) gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA16F, w, h, 0, gl.RGBA, gl.HALF_FLOAT, null); else gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, w, h, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
    for (const [k, v] of [[gl.TEXTURE_MIN_FILTER, gl.LINEAR], [gl.TEXTURE_MAG_FILTER, gl.LINEAR], [gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE], [gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE]]) gl.texParameteri(gl.TEXTURE_2D, k, v);
    gl.bindFramebuffer(gl.FRAMEBUFFER, fb); gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, tex, 0);
    return { tex, fb, w, h };
  }
  post() {
    const vs = 'layout(location=0) in vec2 k; out vec2 v; void main(){ v = k * .5 + .5; gl_Position = vec4(k, 0., 1.); }';
    const gl = this.gl; gl.bindVertexArray(this.quad); gl.bindBuffer(gl.ARRAY_BUFFER, this.square); gl.enableVertexAttribArray(0); gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0); gl.bindVertexArray(null);
    this.down = this.program(vs, `in vec2 v; out vec4 o; uniform sampler2D s; uniform vec2 px;
      void main(){ vec3 c = texture(s, v).rgb * .125;
        c += (texture(s, v + px * vec2(-1.,-1.)).rgb + texture(s, v + px * vec2(1.,-1.)).rgb + texture(s, v + px * vec2(-1.,1.)).rgb + texture(s, v + px * vec2(1.,1.)).rgb) * .125;
        c += (texture(s, v + px * vec2(-2.,0.)).rgb + texture(s, v + px * vec2(2.,0.)).rgb + texture(s, v + px * vec2(0.,-2.)).rgb + texture(s, v + px * vec2(0.,2.)).rgb) * .0625;
        c += (texture(s, v + px * vec2(-2.,-2.)).rgb + texture(s, v + px * vec2(2.,-2.)).rgb + texture(s, v + px * vec2(-2.,2.)).rgb + texture(s, v + px * vec2(2.,2.)).rgb) * .03125;
        o = vec4(min(c, vec3(40.)), 1.); }`);
    this.up = this.program(vs, `in vec2 v; out vec4 o; uniform sampler2D s; uniform vec2 px; uniform float g;
      void main(){ vec3 c = texture(s, v).rgb * 4.;
        c += (texture(s, v + px * vec2(-1.,0.)).rgb + texture(s, v + px * vec2(1.,0.)).rgb + texture(s, v + px * vec2(0.,-1.)).rgb + texture(s, v + px * vec2(0.,1.)).rgb) * 2.;
        c += texture(s, v + px * vec2(-1.,-1.)).rgb + texture(s, v + px * vec2(1.,-1.)).rgb + texture(s, v + px * vec2(-1.,1.)).rgb + texture(s, v + px * vec2(1.,1.)).rgb;
        o = vec4(c / 16. * g, 1.); }`);
    this.final = this.program(vs, `in vec2 v; out vec4 o; uniform sampler2D s, b; uniform vec2 res; uniform vec3 bgA, bgB, glow; uniform vec2 glowAt; uniform float bloom, time, vig, ca, grain, glowR, veil;
      float n(vec2 p){ return fract(sin(dot(p, vec2(12.9898, 78.233)) + time) * 43758.5453); }
      void main(){
        vec2 c = v - .5; float asp = res.x / res.y, r2 = dot(c, c);
        vec2 q = c * ca * r2;
        vec3 sc = vec3(texture(s, v + q).r, texture(s, v).g, texture(s, v - q).b);
        vec3 bl = texture(b, v).rgb;
        vec3 bg = mix(bgB, bgA, smoothstep(0., 1., v.y));
        vec2 gp = (v - glowAt) * vec2(asp, 1.); bg += glow * exp(-dot(gp, gp) / (glowR * glowR));
        vec3 x = sc + bl * bloom; x = x / (1. + max(max(x.r, x.g), x.b) * .32);   // keeps hue when bright
        x += bg; x *= 1. - vig * smoothstep(.12, .62, r2);
        x = pow(max(x, 0.), vec3(1. / 1.06));
        x = clamp(x + (n(v * res) - .5) * grain, 0., 1.);
        // Premultiplied: never less than the veil, and as solid as the light is bright.
        float al = max(veil, max(max(x.r, x.g), x.b)); o = vec4(x, al); }`);
  }
  begin(view) {
    const gl = this.gl; this.view = view; const t = this.targets[0];
    gl.bindFramebuffer(gl.FRAMEBUFFER, t.fb); gl.viewport(0, 0, t.w, t.h); gl.clearColor(0, 0, 0, 1); gl.clear(gl.COLOR_BUFFER_BIT);
    gl.disable(gl.DEPTH_TEST); gl.enable(gl.BLEND); gl.blendFunc(gl.ONE, gl.ONE);
  }
  blit(prog, dst, uni, blend) {
    const gl = this.gl; gl.useProgram(prog.p); gl.bindFramebuffer(gl.FRAMEBUFFER, dst ? dst.fb : null); gl.viewport(0, 0, dst ? dst.w : this.w, dst ? dst.h : this.h);
    if (blend) gl.enable(gl.BLEND); else gl.disable(gl.BLEND); this.set(prog, uni); gl.bindVertexArray(this.quad); gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4); gl.bindVertexArray(null);
  }
  end(look) {
    const gl = this.gl, T = this.targets, tex = (t, u) => { gl.activeTexture(gl.TEXTURE0 + u); gl.bindTexture(gl.TEXTURE_2D, t.tex); };
    for (let i = 1; i < T.length; i++) { tex(T[i - 1], 0); this.blit(this.down, T[i], { s: 0, px: [1 / T[i - 1].w, 1 / T[i - 1].h] }); }
    for (let i = T.length - 1; i > 1; i--) { tex(T[i], 0); this.blit(this.up, T[i - 1], { s: 0, px: [1 / T[i].w, 1 / T[i].h], g: look.spread ?? 0.85 }, true); }
    tex(T[0], 0); tex(T[1], 1);
    this.blit(this.final, null, { s: 0, b: 1, res: [this.w, this.h], time: (this.time * 7) % 10, bloom: 0.5, vig: 0.6, ca: 0.0, grain: 0.018, glow: [0, 0, 0], glowAt: [0.5, 0.5], glowR: 0.5, bgA: [0, 0, 0], bgB: [0, 0, 0], veil: .88, ...look });
  }
  // Leaves nothing at all on screen.
  wipe() { const gl = this.gl; gl.bindFramebuffer(gl.FRAMEBUFFER, null); gl.clearColor(0, 0, 0, 0); gl.clear(gl.COLOR_BUFFER_BIT); }
  free(batch) { this.gl.deleteVertexArray(batch.vao); this.gl.deleteBuffer(batch.buf); }
  // World position to CSS pixels, for placing real text over the drawing.
  project(p, model) {
    const w = model ? M4.apply(model, p) : [p[0], p[1], p[2], 1], c = M4.apply(this.view, w);
    return { x: (c[0] / c[3] * .5 + .5) * this.cssW, y: (.5 - c[1] / c[3] * .5) * this.cssH, z: c[3], ok: c[3] > 0.05 };
  }
}

class Batch {
  constructor(e, kind, F, vao, buf, dynamic) { Object.assign(this, { e, kind, F, vao, buf, dynamic }); this.d = new Float32Array(F * 1024); this.n = 0; this.dirty = false; this.cap = 0; }
  clear() { this.n = 0; this.dirty = true; return this; }
  room() { if ((this.n + 1) * this.F > this.d.length) { const g = new Float32Array(this.d.length * 2); g.set(this.d); this.d = g; } this.dirty = true; return this.n++ * this.F; }
  line(a, b, c, w = 1, ex, u0 = 0, u1 = 1) { const d = this.d.length < (this.n + 1) * this.F ? null : this.d; const o = this.room(), t = d || this.d; t[o] = a[0]; t[o + 1] = a[1]; t[o + 2] = a[2]; t[o + 3] = b[0]; t[o + 4] = b[1]; t[o + 5] = b[2]; t[o + 6] = c[0]; t[o + 7] = c[1]; t[o + 8] = c[2]; t[o + 9] = c[3] ?? 1; t[o + 10] = w; if (ex) { t[o + 11] = ex[0]; t[o + 12] = ex[1]; t[o + 13] = ex[2]; t[o + 14] = ex[3]; } else t[o + 11] = t[o + 12] = t[o + 13] = t[o + 14] = 0; t[o + 15] = u0; t[o + 16] = u1; t[o + 17] = 0; t[o + 18] = 0; }
  point(p, size, c, ex) { const o = this.room(), t = this.d; t[o] = p[0]; t[o + 1] = p[1]; t[o + 2] = p[2]; t[o + 3] = size; t[o + 4] = c[0]; t[o + 5] = c[1]; t[o + 6] = c[2]; t[o + 7] = c[3] ?? 1; for (let i = 0; i < 4; i++) t[o + 8 + i] = ex ? ex[i] : 0; }
  vert(p, c, ex) { const o = this.room(), t = this.d; t[o] = p[0]; t[o + 1] = p[1]; t[o + 2] = p[2]; t[o + 3] = c[0]; t[o + 4] = c[1]; t[o + 5] = c[2]; t[o + 6] = c[3] ?? 1; for (let i = 0; i < 4; i++) t[o + 7 + i] = ex ? ex[i] : 0; }
  tri(a, b, c, col, ex) { this.vert(a, col, ex); this.vert(b, col, ex); this.vert(c, col, ex); }
  flush() {
    if (!this.dirty) return; const gl = this.e.gl, len = this.n * this.F; gl.bindBuffer(gl.ARRAY_BUFFER, this.buf);
    if (len > this.cap) { this.cap = this.d.length; gl.bufferData(gl.ARRAY_BUFFER, this.d, this.dynamic ? gl.DYNAMIC_DRAW : gl.STATIC_DRAW); } else gl.bufferSubData(gl.ARRAY_BUFFER, 0, this.d, 0, len);
    this.dirty = false;
  }
}
