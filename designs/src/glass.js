// 4. Glass (2026). He lives in the notch over your real work, opens when you speak, then tucks himself away.
'use strict';

const CODE = [
  ['k', 'def '], ['f', 'retry_failed_payouts'], ['', '(now):\n'],
  ['c', '    # Skip anything the bank has already accepted.\n'],
  ['', '    due = Payout.objects.filter(status='], ['s', '"failed"'], ['', ', retry_at__lte=now)\n'],
  ['k', '    for '], ['', 'payout '], ['k', 'in '], ['', 'due.select_for_update(skip_locked='], ['k', 'True'], ['', '):\n'],
  ['k', '        if '], ['', 'payout.already_sent():\n'], ['', '            payout.mark_settled()\n'], ['k', '            continue\n'], ['', '        payout.send(idempotency_key=payout.key)\n\n\n'],
  ['k', 'class '], ['f', 'RetryJob'], ['', '(Job):\n'], ['', '    lock = '], ['s', '"payouts.retry"'], ['c', '   # only one copy may run\n'], ['', '    every = minutes('], ['n', '10'], ['', ')\n\n'], ['k', '    def '], ['f', 'run'], ['', '(self):\n'], ['', '        retry_failed_payouts(now=clock.now())\n'],
];

class Glass {
  constructor(e, root, dir) {
    this.e = e; this.root = root; this.dir = dir;
    this.sky = e.program('layout(location=0) in vec2 k; out vec2 v; void main(){ v = k * .5 + .5; gl_Position = vec4(k, 0., 1.); }', `
      in vec2 v; out vec4 o; uniform vec2 res, par; uniform float time;
      float h(float n){ return fract(sin(n) * 43758.5453); } float n1(float x){ float i = floor(x), f = fract(x); f = f * f * (3. - 2. * f); return mix(h(i), h(i + 1.), f); }
      float ridge(float x, float s){ return n1(x * 1.7 + s) * .55 + n1(x * 4.1 + s * 2.) * .26 + n1(x * 9.3 + s * 3.) * .12 + n1(x * 23. + s) * .045; }
      void main(){
        float asp = res.x / res.y; vec2 p = vec2(v.x * asp, v.y);
        vec3 c = mix(vec3(1., .77, .58), vec3(.93, .74, .74), smoothstep(.38, .62, p.y)); c = mix(c, vec3(.55, .66, .86), smoothstep(.56, 1.05, p.y));
        vec2 s = p - vec2(asp * .70, .52); c += vec3(1., .62, .30) * exp(-dot(s, s) * 5.) * .42; c = mix(c, vec3(1., .95, .84), smoothstep(.052, .049, length(s)));
        for (int i = 0; i < 6; i++) { float f = float(i) / 5., y = mix(.50, -.02, f) + (ridge(p.x * mix(.8, 1.15, f) + par.x * mix(.004, .05, f) + f * 7., f * 31. + 3.) - .5) * mix(.16, .36, f);
          vec3 k = mix(vec3(.90, .66, .62), vec3(.09, .19, .27), pow(f, .72)); k = mix(k, vec3(1., .78, .62), (1. - f) * .35 * smoothstep(.0, .5, y - p.y + .1)); c = mix(c, k, smoothstep(.0015, -.0015, p.y - y)); }
        o = vec4(c, 1.); }`);
    this.w = new Spring(286, .38, .86); this.h = new Spring(34, .38, .86); this.sheet = new Spring(0, .42, .9); this.sh = new Spring(120, .4, 1); this.tests = new Spring(0, 1); this.boot = 0; this.key = ''; this.dom();
  }
  dom() {
    this.root.className = 'layer glass'; const files = ['jobs', '  retry_payouts.py', '  settle.py', 'payouts', '  models.py', '  service.py', 'tests', '  test_payouts.py', 'pyproject.toml'];
    const icon = st => `<svg viewBox="0 0 20 20" class="ic ${st}" aria-hidden="true"><circle cx="10" cy="10" r="7.5"/>${{ working: '<path class="arc" d="M10 2.5a7.5 7.5 0 0 1 7.5 7.5"/>', waiting: '<path d="M10 6v5M10 13.7v.1"/>', done: '<path d="M6.6 10.3l2.4 2.4 4.6-5"/>', quiet: '<path d="M7 10h6"/>' }[st]}</svg>`; this.icon = icon;
    this.root.innerHTML = `<div class="mb"><span><b>Editor</b> File Edit Selection View Go Run</span><span class="clk"></span></div>
      <div class="win" aria-hidden="true"><div class="tb"><i></i><i></i><i></i><span>retry_payouts.py, ledger-api</span></div><div class="bd"><ul>${files.map((f, i) => `<li class="${f[0] === ' ' ? 'in' : ''} ${i === 1 ? 'sel' : ''} ${[1, 5, 7].includes(i) ? 'ch' : ''}">${esc(f.trim())}</li>`).join('')}</ul><pre>${CODE.map(([c, t]) => c ? `<span class="${c}">${esc(t)}</span>` : esc(t)).join('')}</pre></div><div class="tm"><p>$ pytest -q</p><p class="dots"></p></div></div>
      <div class="sheet"><div class="sh-in"></div></div>
      <div class="notch"><canvas class="core" width="120" height="120"></canvas><div class="cap"></div><button class="need" title="What does Atlas need?"><i></i><span></span></button></div>`;
    const $ = s => this.root.querySelector(s); this.notch = $('.notch'); this.core = $('.core'); this.need = $('.need'); this.sheetEl = $('.sheet'); this.inn = $('.sh-in'); this.clk = $('.clk'); this.dots = $('.dots'); this.cap = new Caption($('.cap'), this.dir); this.need.onclick = () => app.ask(this.dir.stateOf('atlas') === 'waiting' ? 'atlas' : 'overview');
    this.sheetEl.onpointerenter = () => this.over = true; this.sheetEl.onpointerleave = () => this.over = false;
    this.inn.addEventListener('click', ev => { const b = ev.target.closest('[data-ask]'); if (b) app.ask(b.dataset.ask); });
  }
  enter() { this.over = false; this.boot = 0; this.sheet.snap(0); this.w.snap(200); this.h.snap(32); this.key = ''; }
  // Which card belongs on the glass right now, if any.
  want() {
    const d = this.dir, talk = d.mode === 'speaking', l = d.line; if (!l || d.mode === 'listening' || d.mode === 'thinking') return ''; // It stays a few seconds after he stops (longer while the pointer rests on it), then goes home to the notch.
    const hold = d.mode === 'idle' && (this.over || d.since() < (l === 'atlas' || l === 'go' ? 3.5 : 3));
    if (!(talk || hold)) return ''; if (l === 'greet' || l === 'overview') return l === 'greet' && !d.has('all') ? '' : 'list'; if (l === 'ledger') return 'ledger'; return 'atlas';
  }
  fill(k) {
    const d = this.dir; this.key = k; if (k === 'list') this.inn.innerHTML = `<ul class="rows">${SESSIONS.map(s => `<li data-id="${s.id}">${this.icon(d.stateOf(s.id))}<div><b>${s.repo}</b><span>${s.task}</span></div><em></em></li>`).join('')}</ul>`; else if (k) this.inn.innerHTML = Panels[k](d);
  }
  update(dt) {
    const d = this.dir, e = this.e; this.boot += dt; this.cap.update(); if (d.mode === 'listening' || d.mode === 'thinking') this.over = false; const k = this.want(); if (k && k !== this.key) this.fill(k); this.sheet.to = k ? 1 : 0; this.sheet.step(dt);
    const lis = d.mode === 'listening' || d.mode === 'thinking', talk = d.mode === 'speaking' || (d.mode === 'idle' && d.since() < 1.4 && d.line), W = Math.min(e.cssW - 40, 560); this.w.to = lis ? 430 : talk ? W : 286; this.h.to = lis ? 62 : talk ? Math.max(62, this.cap.him.offsetHeight + 36) : 34; this.w.step(dt); this.h.step(dt);
    this.notch.style.width = this.w.x.toFixed(1) + 'px'; this.notch.style.height = this.h.x.toFixed(1) + 'px'; this.notch.classList.toggle('open', lis || talk); this.big = this.big || new Spring(0, .38); this.big.to = lis || talk ? 1 : 0; this.big.step(dt); { const b = this.big.x, sz = lerp(22, 40, b); this.core.style.transform = `translate(${lerp(9, 17, b).toFixed(1)}px,${((this.h.x - sz) / 2).toFixed(1)}px) scale(${(sz / 40).toFixed(3)})`; } const wait = SESSIONS.filter(s => d.stateOf(s.id) === 'waiting').length, run = d.approved && !d.landed, s = wait ? wait + ' needs you' : run ? 'Migrating' : 'All clear'; if (this.need.lastChild.textContent !== s) this.need.lastChild.textContent = s; this.need.className = 'need ' + (wait ? 'w' : run ? 'r' : ''); this.need.title = wait ? 'What does Atlas need?' : 'What’s running?';
    if (this.key) {
      if (this.key === 'list') { const nm = d.named(); this.inn.querySelectorAll('li').forEach(li => { const id = li.dataset.id; li.classList.toggle('hot', nm.includes(id)); li.classList.toggle('dim', nm.length > 0 && !nm.includes(id)); const t = d.wordOf(id) + (d.stateOf(id) === 'quiet' ? ' ' : ', ') + d.sinceOf(id), m = li.querySelector('em'); if (m.textContent !== t) { m.textContent = t; m.className = d.stateOf(id); } }); } else { Panels.sync(this.inn, d, this.tests.x); this.inn.classList.toggle('landed', d.landed); }
      this.sh.to = this.inn.offsetHeight; if (this.sheet.x < .05) this.sh.snap(this.sh.to); this.sh.step(dt);
    }
    this.tests.to = this.key === 'ledger' && (d.has('tests') || d.mode === 'idle') ? TESTS.passed / TESTS.total : 0; this.tests.step(dt);
    const q = clamp(this.sheet.x, 0, 1.05), S = this.sheetEl.style; S.width = Math.min(e.cssW - 40, 560) + 'px'; S.height = this.sh.x.toFixed(1) + 'px'; S.opacity = clamp(q * 1.6 - .2).toFixed(3); S.transform = `translate(-50%,${(this.h.x + 10 - (1 - q) * 46).toFixed(1)}px) scale(${lerp(.90, 1, q).toFixed(4)})`; S.visibility = q < .01 ? 'hidden' : 'visible'; S.pointerEvents = q > .8 ? 'auto' : 'none';
    const r = (app.ptr.px - (e.cssW - 560) / 2), y = app.ptr.py - this.h.x; S.setProperty('--mx', r.toFixed(0) + 'px'); S.setProperty('--my', y.toFixed(0) + 'px');
    const n = new Date().toLocaleString('en-GB', { weekday: 'short', day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' }).replace(/,/g, ''); if (this.clk.textContent !== n) this.clk.textContent = n; const dn = Math.min(TESTS.passed, 170 + Math.floor(this.boot * 1.5)), ds = '.'.repeat(Math.round(dn / 3)) + ` ${Math.round(dn / TESTS.total * 100)}%`; if (this.dots.textContent !== ds) this.dots.textContent = ds;
  }
  render() {
    const e = this.e; e.blit(this.sky, null, { res: [e.w, e.h], par: [app.calm ? 0 : app.ptr.x, 0], time: 0 });
    // The little reactor: his ring of light. It turns with thought and opens with his voice.
    const d = this.dir, c = this.core.getContext('2d'), t = this.boot, z = 120, m = z / 2, lv = d.level; c.clearRect(0, 0, z, z); c.lineCap = 'round'; const think = d.mode === 'thinking', col = d.stateOf('atlas') === 'waiting' && d.mode === 'idle' ? '#ffb25e' : '#8fe6ff';
    const g = c.createRadialGradient(m, m, 2, m, m, 56); g.addColorStop(0, col + 'aa'); g.addColorStop(.5, col + '22'); g.addColorStop(1, col + '00'); c.globalAlpha = .35 + lv * .65; c.fillStyle = g; c.fillRect(0, 0, z, z); c.globalAlpha = 1; c.strokeStyle = col; c.lineWidth = 7;
    for (let i = 0; i < 10; i++) { const a = i / 10 * TAU + t * (think ? 5 : .35), b = d.bands[(i * 2 + 1) % 24], r = 36 + b * 13; c.globalAlpha = think ? .25 + .75 * ((i / 10 + t * 1.5) % 1) : .75 + b * .25; c.beginPath(); c.arc(m, m, r, a, a + .40); c.stroke(); } c.globalAlpha = 1; c.fillStyle = '#fff'; c.beginPath(); c.arc(m, m, 11 + lv * 9, 0, TAU); c.fill();
  }
}
