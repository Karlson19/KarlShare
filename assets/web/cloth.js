// The cloth of a device, exactly as the app draws it: lib/design/weave.dart,
// drape.dart and cloth.dart. Two phones must show the same one, so change both
// or neither. test/web_page_test.dart holds them to that.

const THREADS = 38, PICKS = 84, PX = 4;
const TALL = THREADS * PX, WIDE = PICKS * PX;

const vat = [0x13, 0x1b, 0x52], indigo = [0x3b, 0x4f, 0xb4];
const washed = [0x6f, 0x84, 0xdb], sky = [0xab, 0xbd, 0xf4];
const cotton = [0xf4, 0xf5, 0xfc];
const accents = [
  [0xd8, 0x45, 0x5c], [0x3a, 0xa8, 0x76], [0xd9, 0x77, 0x2b],
  [0x29, 0xa9, 0xbd], [0xb0, 0x7b, 0xe4], [0xf0, 0x8f, 0xa0],
];

class Dice {
  constructor(seed) { this.state = seed >>> 0; }
  next() {
    this.state = (this.state + 0x6d2b79f5) >>> 0;
    let t = this.state;
    t = Math.imul(t ^ (t >>> 15), t | 1) >>> 0;
    t = (t ^ ((t + Math.imul(t ^ (t >>> 7), t | 61)) >>> 0)) >>> 0;
    return (t ^ (t >>> 14)) >>> 0;
  }
  below(n) { return this.next() % n; }
  coin() { return (this.next() & 1) === 0; }
  part() { return this.next() / 0x100000000; }
}

export function design(id) {
  let seed = 0x811c9dc5;
  for (let i = 0; i < id.length; i++) {
    seed = Math.imul(seed ^ id.charCodeAt(i), 0x01000193) >>> 0;
  }
  const dice = new Dice(seed);
  const pick = (from) => from[dice.below(from.length)];
  const half = THREADS / 2;
  const accent = pick(accents);
  const deep = dice.coin() ? vat : indigo;
  const light = dice.below(3) === 0 ? sky : cotton;

  const side = [washed];
  const accentAt = 1 + dice.below(3);
  let band = 0;
  let isDeep = dice.coin();
  while (side.length < half) {
    const wide = isDeep ? 3 + dice.below(5) : 1 + dice.below(4);
    const colour = isDeep
      ? (band > 1 && dice.below(3) === 0 ? indigo : deep)
      : (dice.below(4) === 0 ? washed : light);
    for (let i = 0; i < wide; i++) side.push(colour);
    if (++band === accentAt) {
      for (let i = 1 + dice.below(2); i > 0; i--) side.push(accent);
    }
    isDeep = !isDeep;
  }
  side.length = half;
  const warp = [...side, ...[...side].reverse()];

  const bars = new Array(PICKS).fill(null);
  const step = pick([0, 21, 28, 28, 42]);
  if (step > 0) {
    const wide = 2 + dice.below(4);
    const colour = pick([light, light, washed, accent]);
    const twin = dice.coin();
    for (let p = 0; p < PICKS; p += step) {
      for (let i = 0; i < wide; i++) {
        const at = p + Math.floor(step / 3) + i;
        bars[at % PICKS] = colour;
        if (twin) bars[(at + wide + 3) % PICKS] = colour;
      }
    }
  }
  return { warp, bars, seed };
}

export function paintCloth({ warp, bars, seed }) {
  const out = new Uint8ClampedArray(WIDE * TALL * 4);
  const dice = new Dice(seed);
  const round = [.80, 1.05, 1.0, .74], lying = [.95, 1.03, 1.03, .95];
  for (let t = 0; t < THREADS; t++) {
    const slub = .96 + dice.part() * .08;
    for (let p = 0; p < PICKS; p++) {
      const bar = bars[p];
      const warpOnTop = (t + p) % 2 === 0;
      const showsBar = bar !== null && (warp[t] === vat || warp[t] === indigo);
      const c = showsBar ? bar : warp[t];
      const lift = showsBar || warpOnTop ? 1 : .87;
      const grain = .97 + dice.part() * .06;
      for (let y = 0; y < PX; y++) {
        for (let x = 0; x < PX; x++) {
          const across = showsBar ? round[x] : round[y];
          const along = showsBar ? 1 : (warpOnTop ? lying[x] : 1);
          const v = slub * lift * grain * across * along;
          const at = ((t * PX + y) * WIDE + p * PX + x) * 4;
          for (let i = 0; i < 3; i++) {
            out[at + i] = Math.floor(Math.min(255, c[i] * v));
          }
          out[at + 3] = 255;
        }
      }
    }
  }
  return out;
}

function paintWarp({ warp }, tint) {
  const out = new Uint8ClampedArray(WIDE * TALL * 4);
  for (let t = 0; t < THREADS; t++) {
    const even = t % 2 === 0, mix = even ? .4 : .6;
    const c = warp[t].map((v, i) => v + (tint[i] - v) * mix);
    for (let y = 1; y < 3; y++) {
      const a = (even ? .62 : .30) * (y === 1 ? 1 : .55);
      for (let x = 0; x < WIDE; x++) {
        const at = ((t * PX + y) * WIDE + x) * 4;
        out[at] = c[0]; out[at + 1] = c[1]; out[at + 2] = c[2];
        out[at + 3] = 255 * a;
      }
    }
  }
  return out;
}

const woven = new Map();

/** The pictures of one cloth: woven, and its bare threads by day and night. */
export function weave(id) {
  let w = woven.get(id);
  if (!w) {
    const d = design(id);
    const picture = (pixels) => {
      const c = document.createElement('canvas');
      c.width = WIDE; c.height = TALL;
      c.getContext('2d').putImageData(new ImageData(pixels, WIDE, TALL), 0, 0);
      return c;
    };
    w = {
      cloth: picture(paintCloth(d)),
      day: picture(paintWarp(d, indigo)),
      night: picture(paintWarp(d, washed)),
    };
    woven.set(id, w);
  }
  return w;
}

const still = matchMedia('(prefers-reduced-motion: reduce)');
const night = matchMedia('(prefers-color-scheme: dark)');

const inOut = (t) => t < .5 ? 4 * t * t * t : 1 - Math.pow(-2 * t + 2, 3) / 2;

// ---- a cloth that hangs ----------------------------------------------------

/** Points held together by threads, moved by gravity, air and fingers. */
class Drape {
  constructor(width, height, cols, rows, seed) {
    Object.assign(this, { width, height, cols, rows });
    const fullness = 1.17, dice = new Dice(seed);
    this.now = new Float64Array(cols * rows * 3);
    this.before = new Float64Array(cols * rows * 3);
    this.pin = new Float64Array(cols * 2);
    this.dx = width * fullness / (cols - 1);
    this.dy = height / (rows - 1);
    const folds = Math.max(1.5, width / 58) + dice.part() * .5;
    const k = folds * 2 * Math.PI / width;
    const depth = 2 * Math.sqrt(fullness - 1) / k;
    const turn = dice.part() * 2 * Math.PI;
    for (let c = 0; c < cols; c++) {
      const x = c / (cols - 1) * width;
      this.pin[c * 2] = x;
      this.pin[c * 2 + 1] = depth * Math.sin(k * x + turn);
    }
    this.wind = 0; this.left = 0; this.out = 1; this.quiet = 0;
    this.fineCols = cols * 2 - 1;
    this.fineRows = rows * 2 - 1;
    this.fine = new Float64Array(this.fineCols * this.fineRows * 3);
    this.place();
  }

  place() {
    const { now, before, pin, cols } = this;
    for (let i = 0; i < now.length; i += 3) {
      const c = i / 3 % cols, r = Math.floor(i / 3 / cols);
      now[i] = before[i] = pin[c * 2];
      now[i + 1] = before[i + 1] = r * this.dy * this.out;
      now[i + 2] = before[i + 2] = pin[c * 2 + 1];
    }
    this.quiet = 0;
  }

  /** Rolled up at the rod, about to be let down. */
  gather() { this.out = .06; this.place(); }

  get asleep() { return this.quiet > 24; }

  push(px, py, vx, vy) {
    const { now, before } = this, reach = 56;
    for (let i = this.cols * 3; i < now.length; i += 3) {
      const dx = now[i] - px, dy = now[i + 1] - py;
      const near = 1 - (dx * dx + dy * dy) / (reach * reach);
      if (near <= 0) continue;
      before[i] -= vx * near * .5;
      before[i + 1] -= vy * near * .25;
      before[i + 2] += near * 1.6;
    }
    this.quiet = 0;
  }

  advance(dt) {
    this.left = Math.min(this.left + dt, 3 / 60);
    while (this.left >= 1 / 60) { this.left -= 1 / 60; this.step(); }
  }

  settle(steps = 160) { while (steps-- > 0) this.step(); }

  step() {
    const { now: p, before: q, pin, cols, rows } = this;
    if (this.out < 1) {
      this.out = Math.min(1, this.out + 1 / 60 / .42 * (.35 + this.out));
    }
    const down = this.dy * this.out, gravity = 1900 / 3600;
    this.wind *= .965;
    const windX = this.wind * .22, windZ = this.wind * .5;
    let fastest = 0;
    for (let i = cols * 3; i < p.length; i += 3) {
      const low = Math.floor(i / (cols * 3)) / rows;
      for (let a = 0; a < 3; a++) {
        const v = (p[i + a] - q[i + a]) * .975;
        q[i + a] = p[i + a];
        p[i + a] += v;
        if (Math.abs(v) > fastest) fastest = Math.abs(v);
      }
      const c = i / 3 % cols;
      p[i] += windX * low + (pin[c * 2] - p[i]) * .006;
      p[i + 1] += gravity;
      p[i + 2] += windZ * low * (.6 + .4 * Math.sin(p[i] * .05 + this.wind * 3))
        + (pin[c * 2 + 1] - p[i + 2]) * .02;
    }
    for (let c = 0; c < cols; c++) {
      p[c * 3] = pin[c * 2]; p[c * 3 + 1] = 0; p[c * 3 + 2] = pin[c * 2 + 1];
    }
    for (let n = 0; n < 5; n++) {
      for (let r = 1; r < rows; r++) {
        for (let c = 0; c < cols; c++) {
          const i = r * cols + c;
          this.pull(i - cols, i, down, r === 1 ? 0 : .35);
          if (c > 0) this.pull(i - 1, i, this.dx, .5);
          if (c > 1) this.soften(i - 2, i, this.dx * 2);
        }
      }
    }
    this.quiet = fastest < .035 && Math.abs(this.wind) < .02 && this.out === 1
      ? this.quiet + 1 : 0;
  }

  pull(a, b, rest, up) {
    const p = this.now, i = a * 3, j = b * 3;
    const dx = p[j] - p[i], dy = p[j + 1] - p[i + 1], dz = p[j + 2] - p[i + 2];
    const d = Math.sqrt(dx * dx + dy * dy + dz * dz);
    if (d < 1e-6) return;
    const f = (d - rest) / d, low = 1 - up;
    p[i] += dx * f * up; p[i + 1] += dy * f * up; p[i + 2] += dz * f * up;
    p[j] -= dx * f * low; p[j + 1] -= dy * f * low; p[j + 2] -= dz * f * low;
  }

  soften(a, b, rest) {
    const p = this.now, i = a * 3, j = b * 3;
    const dx = p[j] - p[i], dy = p[j + 1] - p[i + 1], dz = p[j + 2] - p[i + 2];
    const d = Math.sqrt(dx * dx + dy * dy + dz * dz), least = rest * .72;
    if (d >= least || d < 1e-6) return;
    const f = (d - least) / d * .25;
    p[i] += dx * f; p[i + 2] += dz * f;
    p[j] -= dx * f; p[j + 2] -= dz * f;
  }

  /** A curve laid through the points, twice as fine each way. */
  smooth() {
    const { fine: f, now, cols, rows, fineCols, fineRows } = this;
    const wide = fineCols * 3;
    for (let r = 0; r < rows; r++) {
      for (let c = 0; c < cols; c++) {
        const from = (r * cols + c) * 3, to = r * 2 * wide + c * 6;
        f[to] = now[from]; f[to + 1] = now[from + 1]; f[to + 2] = now[from + 2];
      }
    }
    const between = (at, step, first, last) => {
      for (let i = at; i < at + 3; i++) {
        const b = f[i - step], c = f[i + step];
        const a = first ? 2 * b - c : f[i - step * 3];
        const d = last ? 2 * c - b : f[i + step * 3];
        f[i] = (9 * (b + c) - a - d) / 16;
      }
    };
    for (let r = 0; r < fineRows; r += 2) {
      for (let c = 1; c < fineCols; c += 2) {
        between(r * wide + c * 3, 3, c === 1, c === fineCols - 2);
      }
    }
    for (let r = 1; r < fineRows; r += 2) {
      for (let c = 0; c < fineCols; c++) {
        between(r * wide + c * 3, wide, r === 1, r === fineRows - 2);
      }
    }
  }

  light(c, r) {
    const f = this.fine, w = this.fineCols;
    const o = (r * w + Math.min(w - 1, c + 1)) * 3;
    const l = (r * w + Math.max(0, c - 1)) * 3;
    const d = (Math.min(this.fineRows - 1, r + 1) * w + c) * 3;
    const u = (Math.max(0, r - 1) * w + c) * 3;
    const ax = f[o] - f[l], ay = f[o + 1] - f[l + 1], az = f[o + 2] - f[l + 2];
    const bx = f[d] - f[u], by = f[d + 1] - f[u + 1], bz = f[d + 2] - f[u + 2];
    const nx = ay * bz - az * by, ny = az * bx - ax * bz, nz = ax * by - ay * bx;
    const n = Math.sqrt(nx * nx + ny * ny + nz * nz);
    return n < 1e-6 ? 1 : (nx * -.60 + ny * -.20 + nz * .775) / n;
  }
}

const EDGE = 30; // Folds reach past the cloth's own box.

const vertexCode = `#version 300 es
in vec2 place; in vec2 thread; in float lit;
uniform vec2 size;
out vec2 at; out float shine;
void main() {
  at = thread; shine = lit;
  gl_Position = vec4(place.x / size.x * 2. - 1., 1. - place.y / size.y * 2., 0, 1);
}`;
const pixelCode = `#version 300 es
precision highp float;
in vec2 at; in float shine;
uniform sampler2D cloth;
out vec4 colour;
void main() {
  // Folds that turn away fall into blue shadow.
  colour = vec4(texture(cloth, at).rgb
    * vec3(shine, shine, min(1., shine * .88 + .12)), 1);
}`;

/** The cloth of one device, hanging in [box]. Touch it and it moves. */
export class Hanging {
  constructor(box) {
    this.box = box;
    this.canvas = document.createElement('canvas');
    this.canvas.className = 'cloth-canvas';
    this.shade = document.createElement('div');
    this.shade.className = 'cloth-shade';
    box.append(this.canvas, this.shade);
    this.tick = this.tick.bind(this);
    this.id = null;
    new ResizeObserver(() => this.fit()).observe(box);
    let last = null;
    box.addEventListener('pointermove', (e) => {
      if (!this.drape || still.matches) return;
      const r = box.getBoundingClientRect();
      const x = e.clientX - r.left, y = e.clientY - r.top;
      if (last) { this.drape.push(x, y, x - last.x, y - last.y); this.wake(); }
      last = { x, y };
    });
    const forget = () => { last = null; };
    for (const e of ['pointerup', 'pointerleave', 'pointercancel']) {
      box.addEventListener(e, forget);
    }
    // Safari takes the drawing away from a page that was away for long.
    this.canvas.addEventListener('webglcontextlost', (e) => {
      e.preventDefault(); this.gl = null;
    });
    this.canvas.addEventListener('webglcontextrestored', () => {
      this.gl = undefined; this.wake();
    });
  }

  show(id) {
    if (this.id === id) return;
    this.id = id;
    this.gl = undefined;
    this.width = 0;
    this.fit(true);
  }

  fit(drops = false) {
    const w = this.box.clientWidth, h = this.box.clientHeight;
    if (!this.id || !w || !h || (w === this.width && h === this.height)) return;
    this.width = w; this.height = h;
    this.strips = Math.max(3, Math.round(w / 44));
    const per = Math.max(3, Math.round(w / this.strips / 11));
    let seed = 0;
    for (const c of this.id) seed = Math.imul(seed ^ c.charCodeAt(0), 16777619);
    this.drape = new Drape(
      w, h, this.strips * per + 1, Math.max(8, Math.round(h / 17)), seed);
    if (drops && !still.matches) this.drape.gather();
    else this.drape.settle();
    this.wake();
  }

  wake() {
    if (this.running || !this.drape) return;
    this.running = true;
    this.last = 0;
    requestAnimationFrame(this.tick);
  }

  tick(now) {
    const dt = this.last ? Math.min((now - this.last) / 1000, .05) : 0;
    this.last = now;
    // Not in sight: nothing to compute.
    if (!this.box.clientWidth) { this.running = false; this.width = 0; return; }
    if (!still.matches) this.drape.advance(dt);
    this.draw();
    if (this.drape.asleep || still.matches) { this.running = false; return; }
    requestAnimationFrame(this.tick);
  }

  start() {
    const gl = this.canvas.getContext('webgl2', { antialias: true });
    if (!gl) return null;
    const code = (kind, text) => {
      const s = gl.createShader(kind);
      gl.shaderSource(s, text); gl.compileShader(s);
      return s;
    };
    const p = gl.createProgram();
    gl.attachShader(p, code(gl.VERTEX_SHADER, vertexCode));
    gl.attachShader(p, code(gl.FRAGMENT_SHADER, pixelCode));
    gl.linkProgram(p);
    if (!gl.getProgramParameter(p, gl.LINK_STATUS)) return null;
    gl.useProgram(p);
    gl.bindTexture(gl.TEXTURE_2D, gl.createTexture());
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE,
      weave(this.id).cloth);
    gl.generateMipmap(gl.TEXTURE_2D);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.REPEAT);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER,
      gl.LINEAR_MIPMAP_LINEAR);
    gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
    ['place', 'thread', 'lit'].forEach((name, i) => {
      const at = gl.getAttribLocation(p, name);
      gl.enableVertexAttribArray(at);
      gl.vertexAttribPointer(at, i < 2 ? 2 : 1, gl.FLOAT, false, 20, i * 8);
    });
    gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, gl.createBuffer());
    this.size = gl.getUniformLocation(p, 'size');
    return gl;
  }

  draw() {
    const { canvas, drape, width, height, strips } = this;
    if (this.gl === null) return;
    const dpr = Math.min(devicePixelRatio || 1, 3);
    const w = width + EDGE * 2, h = height + EDGE;
    if (canvas.width !== Math.round(w * dpr)
        || canvas.height !== Math.round(h * dpr)) {
      canvas.width = Math.round(w * dpr); canvas.height = Math.round(h * dpr);
      canvas.style.width = w + 'px'; canvas.style.height = h + 'px';
    }
    if (this.gl === undefined) {
      this.gl = this.start();
      if (!this.gl) return this.flat();
    }
    const gl = this.gl;
    drape.smooth();
    const { fine, fineCols, fineRows } = drape;
    const per = (fineCols - 1) / strips;
    const count = strips * (per + 1) * fineRows;
    if (!this.points || this.points.length !== count * 5) {
      this.points = new Float32Array(count * 5);
      this.order = new Uint16Array(strips * per * (fineRows - 1) * 6);
    }
    const { points, order } = this;
    const step = drape.dy / 2 * (TALL / (width / strips)) / WIDE;
    let v = 0, o = 0;
    for (let s = 0; s < strips; s++) {
      const shift = (s * .37) % 1;
      for (let i = 0; i <= per; i++) {
        for (let r = 0; r < fineRows; r++) {
          const c = s * per + i, from = (r * fineCols + c) * 3, to = v * 5;
          const near = 1 + fine[from + 2] / 900;
          points[to] = (fine[from] - width / 2) * near + width / 2 + EDGE;
          points[to + 1] = fine[from + 1] * near;
          points[to + 2] = shift + r * step;
          points[to + 3] = (.5 + i / per * (TALL - 1)) / TALL;
          points[to + 4] =
            Math.min(1, .26 + .84 * Math.max(0, drape.light(c, r)));
          if (i < per && r < fineRows - 1) {
            order[o++] = v; order[o++] = v + 1; order[o++] = v + fineRows;
            order[o++] = v + 1; order[o++] = v + fineRows + 1;
            order[o++] = v + fineRows;
          }
          v++;
        }
      }
    }
    gl.viewport(0, 0, canvas.width, canvas.height);
    gl.uniform2f(this.size, w, h);
    gl.bufferData(gl.ARRAY_BUFFER, points, gl.DYNAMIC_DRAW);
    gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, order, gl.DYNAMIC_DRAW);
    gl.drawElements(gl.TRIANGLES, o, gl.UNSIGNED_SHORT, 0);
    this.shade.style.transform = `scaleY(${drape.out})`;
    canvas.classList.add('there');
  }

  /** Without WebGL it hangs straight, which is still the right cloth. */
  flat() {
    const ctx = this.canvas.getContext('2d');
    if (!ctx) return;
    const { width, height, strips } = this;
    const cut = width / strips, scale = cut / TALL;
    const dpr = this.canvas.width / (width + EDGE * 2);
    const pattern = ctx.createPattern(weave(this.id).cloth, 'repeat');
    for (let s = 0; s < strips; s++) {
      ctx.setTransform(0, dpr * scale, -dpr * scale, 0,
        dpr * (EDGE + (s + 1) * cut), 0);
      ctx.translate(-((s * .37) % 1) * WIDE, 0);
      ctx.fillStyle = pattern;
      ctx.fillRect(((s * .37) % 1) * WIDE, 0, height / scale, TALL);
    }
  }
}

// ---- a cloth that is being woven -------------------------------------------

export const CELLS = 120;

/**
 * Which parts of everything have arrived, as [CELLS] equal slices.
 * [files] is a list of [size, bytes that are there].
 */
export function picture(files) {
  const out = new Float32Array(CELLS);
  const total = files.reduce((n, [size]) => n + size, 0);
  if (!total) return out;
  const cell = total / CELLS;
  let at = 0;
  for (const [size, done] of files) {
    const to = at + Math.min(size, done);
    for (let c = Math.floor(at / cell); c < CELLS && c * cell < to; c++) {
      out[c] += (Math.min(to, (c + 1) * cell) - Math.max(at, c * cell)) / cell;
    }
    at += size;
  }
  return out.map((v) => v > .9999 ? 1 : v);
}

/** Bare threads where something is still to come, cloth where it has arrived. */
export class Loom {
  constructor(canvas) {
    this.canvas = canvas;
    this.ctx = canvas.getContext('2d');
    this.shown = new Float32Array(CELLS);
    this.target = new Float32Array(CELLS);
    this.dim = 1;
    this.shuttle = 0;
    this.beat = this.beat.bind(this);
    new ResizeObserver(() => { this.dirty = true; this.wake(); })
      .observe(canvas);
    night.addEventListener('change', () => { this.dirty = true; this.wake(); });
  }

  /** [searching] sends the shuttle through; [resting] dims it. */
  show(id, cells, { searching = false, resting = false } = {}) {
    if (this.id !== id || this.fresh) {
      this.id = id;
      this.fresh = false;
      this.shown.fill(0);
    }
    this.target = cells;
    this.searching = searching;
    this.resting = resting;
    this.dirty = true;
    this.wake();
  }

  /** The next thing shown starts from bare threads. */
  clear() { this.fresh = true; }

  wake() {
    if (this.running || !this.id) return;
    this.running = true;
    this.last = performance.now();
    requestAnimationFrame(this.beat);
  }

  // Weaving goes in beats, and only the shuttle needs every frame. Sending
  // must have the power, not drawing.
  beat(now) {
    const dt = (now - this.last) / 1000;
    if (!this.searching && dt < .038) return requestAnimationFrame(this.beat);
    this.last = now;
    const follow = still.matches ? 1 : 1 - Math.exp(-Math.min(dt, .2) / .12);
    let busy = false;
    for (let i = 0; i < CELLS; i++) {
      const gap = this.target[i] - this.shown[i];
      if (gap === 0) continue;
      this.dirty = true;
      // A browser sends from front to back, so only the edge is still moving.
      const passed = this.target[i] === 1 && this.target[i + 1] > 0;
      if (passed || Math.abs(gap) < .004) this.shown[i] = this.target[i];
      else { this.shown[i] += gap * follow; busy = true; }
    }
    const dim = this.resting ? .5 : 1;
    if (this.dim !== dim) {
      this.dirty = true;
      this.dim = Math.abs(this.dim - dim) < .01
        ? dim : this.dim + (dim - this.dim) * follow;
      busy = true;
    }
    if (this.searching && !still.matches) {
      this.shuttle = (this.shuttle + Math.min(dt, .1) / 3.6) % 1;
      this.dirty = busy = true;
    }
    if (this.dirty) this.draw();
    if (busy && this.canvas.clientWidth) requestAnimationFrame(this.beat);
    else this.running = false;
  }

  draw() {
    this.dirty = false;
    const { canvas, ctx, shown } = this;
    const w = canvas.clientWidth, h = canvas.clientHeight;
    if (!w || !h) return;
    const dpr = Math.min(devicePixelRatio || 1, 3);
    const pw = Math.round(w * dpr), ph = Math.round(h * dpr);
    if (canvas.width !== pw || canvas.height !== ph) {
      canvas.width = pw; canvas.height = ph;
    }
    ctx.setTransform(1, 0, 0, 1, 0, 0);
    ctx.clearRect(0, 0, pw, ph);
    const images = weave(this.id), dark = night.matches;
    const strips = 5, gap = 3, per = CELLS / strips;
    const tall = (h - gap * (strips - 1)) / strips, scale = tall / TALL;
    const wide = w / per, repeat = WIDE * scale;
    const cloth = ctx.createPattern(images.cloth, 'repeat');
    const warp = ctx.createPattern(dark ? images.night : images.day, 'repeat');
    for (let s = 0; s < strips; s++) {
      const y = s * (tall + gap), shift = -((s * .37) % 1) * repeat;
      const fill = (pattern, from, to, alpha) => {
        ctx.setTransform(dpr * scale, 0, 0, dpr * scale, dpr * shift, dpr * y);
        ctx.globalAlpha = alpha;
        ctx.fillStyle = pattern;
        ctx.fillRect((from - shift) / scale, 0, (to - from) / scale, TALL);
      };
      const cells = shown.subarray(s * per, (s + 1) * per);
      if (cells.some((c) => c < 1)) fill(warp, 0, w, .45 + .55 * this.dim);
      let start = null;
      for (let c = 0; c < per; c++) {
        const part = cells[c];
        if (part > 0 && start === null) start = c * wide;
        if ((part >= 1 && c < per - 1) || start === null) continue;
        const end = c * wide + wide * part;
        fill(cloth, start, end, this.dim);
        if (part > 0 && part < 1 && this.dim === 1) {
          // Where the reed has just beaten the last thread in.
          ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
          ctx.globalAlpha = .8;
          ctx.fillStyle = '#fff';
          ctx.fillRect(end - 1, y, 1, tall);
        }
        start = null;
      }
    }
    if (this.searching) this.drawShuttle(w, tall, gap, dpr, dark);
  }

  drawShuttle(w, tall, gap, dpr, dark) {
    const { ctx } = this, y = 2 * (tall + gap) + tall / 2, long = 40;
    const t = this.shuttle * 2, going = t < 1;
    const along = inOut(going ? t : t - 1);
    const x = -long + (going ? along : 1 - along) * (w + long * 2);
    const boat = Math.min(tall * .34, 13);
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.globalAlpha = 1;
    ctx.strokeStyle = ctx.fillStyle = dark ? '#F4F5FC' : '#25317A';
    ctx.lineWidth = 1.5;
    ctx.beginPath();
    ctx.moveTo(going ? 0 : w, y); ctx.lineTo(x, y);
    ctx.stroke();
    ctx.beginPath();
    ctx.moveTo(x - long / 2, y);
    ctx.quadraticCurveTo(x, y - boat, x + long / 2, y);
    ctx.quadraticCurveTo(x, y + boat, x - long / 2, y);
    ctx.fill();
  }
}

