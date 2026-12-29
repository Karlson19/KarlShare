import { Hanging, Loom, picture } from './cloth.js';

// The page a phone without KarlShare gets. It asks the other device once a
// second how things stand, and shows that.

const $ = (id) => document.getElementById(id);
const guest = location.pathname.startsWith('/g/');
const agent = navigator.userAgent;
const touch = navigator.maxTouchPoints > 1;
const apple = /iPhone|iPad|iPod/.test(agent) || (/Macintosh/.test(agent) && touch);
const device = /iPhone/.test(agent) ? 'iPhone' : apple ? 'iPad'
  : /Android/.test(agent) ? 'phone' : 'computer';

// ---- words, the same as the app says them ----------------------------------

const grouped = new Intl.NumberFormat('en');

function sizeText(bytes) {
  if (bytes < 1000) return `${Math.round(bytes)}\u00a0B`;
  const units = ['KB', 'MB', 'GB', 'TB'];
  let v = bytes / 1000, u = 0;
  while (v >= 999.5 && u < 3) { v /= 1000; u++; }
  const digits = v >= 100 || u === 0 ? 0 : v >= 10 ? 1 : 2;
  let text = v.toFixed(digits);
  if (digits) text = text.replace(/\.?0+$/, '');
  return `${text}\u00a0${units[u]}`;
}

function partText(done, total) {
  const [a, au] = sizeText(done).split('\u00a0');
  const [b, bu] = sizeText(total).split('\u00a0');
  return au === bu ? `${a} of ${b}\u00a0${bu}`
    : `${a}\u00a0${au} of ${b}\u00a0${bu}`;
}

function speedText(v) {
  const mb = v / 1e6;
  if (mb >= 10) return `${Math.round(mb)}\u00a0MB/s`;
  if (mb >= .1) return `${mb.toFixed(1)}\u00a0MB/s`;
  return `${sizeText(v)}/s`;
}

const count = (n, one, many = one + 's') =>
  `${grouped.format(n)} ${n === 1 ? one : many}`;

function leftText(seconds) {
  if (seconds === null) return 'Working out the time';
  if (seconds < 3) return 'Almost done';
  if (seconds < 60) return `${seconds} seconds left`;
  const m = Math.round(seconds / 60);
  if (m < 60) return `${count(m, 'minute')} left`;
  return m % 60 ? `${Math.floor(m / 60)} h ${m % 60} min left`
    : `${count(m / 60, 'hour')} left`;
}

const end = (name) => name.split('.').pop().toLowerCase();
const videos = new Set(['mp4', 'm4v', 'mov', '3gp', 'webm', 'mkv', 'avi']);
const sounds = new Set(['mp3', 'm4a', 'aac', 'wav', 'ogg', 'opus', 'flac']);
const photos = new Set(
  ['jpg', 'jpeg', 'png', 'gif', 'webp', 'heic', 'heif', 'avif']);
const isPhoto = (name) => photos.has(end(name));
const isVideo = (name) => videos.has(end(name));

/** "3 photos and 2 files" */
function whatText(names) {
  const p = names.filter(isPhoto).length, v = names.filter(isVideo).length;
  const rest = names.length - p - v;
  const parts = [];
  if (p) parts.push(count(p, 'photo'));
  if (v) parts.push(count(v, 'video'));
  if (rest) parts.push(count(rest, 'file'));
  return parts.length < 2 ? parts[0] ?? ''
    : `${parts.slice(0, -1).join(', ')} and ${parts.at(-1)}`;
}

/** How fast, and how long still. Follows a real change, ignores jitter. */
class Pace {
  constructor() { this.speed = 0; this.at = performance.now(); this.done = null; }
  add(done) {
    const now = performance.now(), dt = (now - this.at) / 1000;
    if (this.done === null || done < this.done) {
      this.done = done; this.at = now;
      return;
    }
    if (dt < .4) return;
    const rate = (done - this.done) / dt;
    this.speed = this.speed === 0 ? rate
      : this.speed + (rate - this.speed) * Math.min(1, dt / 1.5);
    this.done = done; this.at = now;
  }
  left(rest) { return this.speed > 1024 ? Math.ceil(rest / this.speed) : null; }
}

// ---- how things stand ------------------------------------------------------

const now = {
  from: '', id: null, me: null, rev: -1, files: [], reading: false,
  taking: null, got: new Map(), have: new Set(), haveCount: 0, sends: {},
  app: null, gift: false, hand: 0,
};
let closed = !guest && location.pathname !== '/';
let missed = 0;

/** What was asked for here, by number. Looking at a photo is not asking. */
const asked = new Set();
/** Whether they took several at once, which arrive as one zip. */
let zipped = false;
/** What was on offer when they last asked. */
let askedRev = -1;
const rest = () => now.files.filter((f) => !asked.has(f.n));
const sends = [];
let taken = new Pace();

const wait = (ms) => new Promise((done) => setTimeout(done, ms));

async function ask(path, options = {}) {
  const stop = new AbortController();
  const timer = setTimeout(() => stop.abort(), 8000);
  try {
    return await fetch(path, { ...options, signal: stop.signal });
  } finally {
    clearTimeout(timer);
  }
}

async function look() {
  let answer;
  try {
    const r = await ask(`now?rev=${now.rev}&have=${now.haveCount}`
      + `&touch=${touch ? 1 : 0}`);
    if (r.status === 410) { closed = true; return; }
    if (!r.ok) throw new Error(r.status);
    answer = await r.json();
  } catch {
    missed++;
    return;
  }
  missed = 0;
  now.from = answer.from;
  now.id = answer.id;
  now.me = answer.me;
  now.reading = answer.reading === true;
  now.sends = answer.sends;
  now.gift = answer.gift === true;
  now.app = answer.app && device === 'phone' && !apple
    ? { n: answer.app[0], name: answer.app[1], size: answer.app[2] } : null;
  if (now.app && now.gift) listen();
  // What it says at once is newer than what was asked for.
  if (ear?.readyState !== 1) now.hand = answer.hand ?? 0;
  if (answer.files) {
    now.files = answer.files.map(([n, name, size, isPicture]) =>
      ({ n, name, size, isPicture: isPicture === 1 }));
    now.rev = answer.rev;
  }
  now.taking = answer.taking ?? null;
  now.got = new Map(answer.got ?? []);
  if (!answer.taking) { now.have = new Set(); now.haveCount = 0; }
  if (answer.have) {
    now.have = new Set(answer.have);
    now.haveCount = answer.haveCount;
  }
}

// ---- from hand to hand -----------------------------------------------------

/**
 * The other person has pulled KarlShare off their screen and has it in their
 * hand. Wherever they touch this one, it falls out of their fingers.
 */
let ear = null;
let landed = false;
let fingers = null;
/** Resolves to whether it was still in their hand when they touched. */
let given = null;
let tookAt = 0;

function listen() {
  if (ear || typeof EventSource === 'undefined') return;
  ear = new EventSource('live');
  ear.onmessage = (e) => {
    const before = now.hand;
    now.hand = Number(e.data);
    if (now.hand > before && !landed) {
      hanging.gust(3); // A breath of air: it is on its way.
      navigator.vibrate?.(12);
    }
    draw();
  };
}

const catcher = $('catch');

catcher.addEventListener('pointerdown', (e) => {
  if (fingers) { fingers.set(e.pointerId, e); return; }
  fingers = new Map([[e.pointerId, e]]);
  catcher.setPointerCapture?.(e.pointerId);
  hanging.fallFrom(e.clientX, e.clientY);
  draw();
  given = ask('touched', { method: 'POST' }).then((r) => r.ok, () => false);
});
catcher.addEventListener('pointermove', (e) => {
  if (!fingers?.has(e.pointerId)) return;
  fingers.set(e.pointerId, e);
  if (fingers.keys().next().value === e.pointerId) {
    hanging.carry(e.clientX, e.clientY);
  }
});
for (const kind of ['pointerup', 'pointercancel']) {
  catcher.addEventListener(kind, async (e) => {
    if (!fingers?.delete(e.pointerId) || fingers.size) return;
    fingers = null;
    hanging.letGo();
    if (await given) take();
    else draw(); // They had put it back. It comes apart again.
  });
}

/** Android hands out no file without a touch. This one has just had it. */
function take() {
  landed = true;
  tookAt = Date.now();
  navigator.vibrate?.([10, 60, 24]);
  const a = make('a');
  a.href = linkTo(now.app);
  a.download = '';
  a.click();
  want([now.app.n]);
}

/** What the wall says while KarlShare itself goes over. */
function handover(from) {
  const { app } = now, got = now.got.get(app.n);
  const has = asked.has(app.n) && now.have.has(app.n);
  const without = act('Save KarlShare', () => {
    landed = true;
    tookAt = Date.now();
    want([app.n]);
  },
    { href: linkTo(app) });
  if (has) {
    return { title: 'KarlShare is here',
      lead: 'It came straight from the other phone and used no data. Now '
        + 'install it.',
      woven: 1, install: true, actions: [{ ...without, label: 'Save it again' }] };
  }
  if (landed) {
    const done = got ?? 0;
    const running = ['active', 'paused'].includes(now.taking);
    return { title: 'Weaving it here', lead: '',
      woven: done / app.size, done, total: app.size,
      pace: now.taking === 'paused' ? null : taken,
      note: 'If your browser asks, tap Download anyway. It asks this about '
        + 'every app.',
      // It may be waiting for an answer in the browser.
      actions: running || Date.now() - tookAt < 6000 ? [] : [{ ...without, label: 'Start again' }] };
  }
  if (fingers) {
    return { title: 'Now let go', lead: 'It flies up and hangs itself here.',
      woven: 0, open: true, actions: [] };
  }
  if (now.hand) {
    return { title: 'Touch this screen',
      lead: 'They have KarlShare in their hand. It drops where they touch.',
      woven: 0, open: true, actions: [] };
  }
  return { title: from,
    lead: `has KarlShare for you. It is ${sizeText(app.size)} and uses no `
      + 'data. Hold this phone out to them.',
    woven: 0, actions: [without] };
}

// ---- sending ---------------------------------------------------------------

/** Some files on their way from here, chosen together. */
class Sending {
  constructor(files) {
    this.files = files;
    this.done = files.map(() => 0);
    this.saved = new Set();
    this.left = new Set();
    this.total = files.reduce((n, f) => n + f.size, 0);
    this.names = files.map((f) => f.name);
    this.pace = new Pace();
    this.next = 0;
    /** starting, active, finding, failed, refused, done, stopped */
    this.state = 'starting';
    this.why = null;
    this.requests = new Set();
  }

  get sum() { return this.done.reduce((n, v) => n + v, 0); }
  get over() { return ['refused', 'done', 'stopped'].includes(this.state); }

  async run() {
    while (!this.over && !this.id) {
      try {
        const r = await ask('send', {
          method: 'POST',
          body: JSON.stringify({
            files: this.files.map((f) => [f.name, f.size, f.lastModified || 0]),
          }),
        });
        if (r.status === 410) { closed = true; return this.stop(false); }
        const j = await r.json().catch(() => ({}));
        if (r.ok) this.id = j.id;
        else { this.state = 'refused'; this.why = j.why ?? 'internal'; }
      } catch {
        await wait(1000);
      }
    }
    if (this.over) return;
    this.state = 'active';
    // Two at a time: a slow start of one is covered by the other.
    await Promise.all([this.work(), this.work()]);
    if (!this.over) this.state = 'done';
  }

  async work() {
    while (this.next < this.files.length && !this.over) {
      await this.one(this.next++);
    }
  }

  async one(i) {
    let at = 0, failures = 0;
    while (!this.over) {
      const r = await this.put(i, at);
      if (this.over) return;
      if (r) {
        this.heard(r);
        if (r.saved) {
          this.done[i] = this.files[i].size;
          this.saved.add(i);
          return;
        }
        if (r.left) { this.done[i] = 0; this.left.add(i); return; }
        if (this.over) return;
      }
      // The connection broke, or they disagree about how far we are.
      const before = at;
      if (this.state === 'active') this.state = r ? 'active' : 'finding';
      let stands = null;
      for (let tries = failures; !stands; tries++) {
        await wait(Math.min(400 * 2 ** tries, 3000));
        while (this.state === 'failed') await wait(300);
        if (this.over) return;
        stands = await this.where(i);
      }
      this.heard(stands);
      if (this.over) return;
      if (stands.saved || stands.left) continue;
      at = this.done[i] = stands.at;
      failures = at > before ? 0 : failures + 1;
      // They can hear us, and still nothing comes: this browser cannot read it.
      if (failures > 5) return this.skip(i);
      if (this.state === 'finding') this.state = 'active';
    }
  }

  heard(r) {
    if (r.state === 'cancelled') this.stop(false);
    else if (r.state === 'failed') { this.state = 'failed'; this.why = r.why; }
  }

  /** Sends what is still missing of file [i]. Null when that did not work. */
  put(i, at) {
    return new Promise((done) => {
      const x = new XMLHttpRequest();
      this.requests.add(x);
      x.open('POST', `send/${this.id}/${i}?at=${at}`);
      x.upload.onprogress = (e) => {
        if (this.over) return;
        this.done[i] = Math.min(at + e.loaded, this.files[i].size);
        if (this.state === 'finding') this.state = 'active';
        soon();
      };
      x.onloadend = () => {
        this.requests.delete(x);
        let j = null;
        if (x.status === 200 || x.status === 409) {
          try { j = JSON.parse(x.responseText); } catch { /* Cut short. */ }
        }
        if (x.status === 410) this.stop(false);
        done(j);
      };
      x.send(at ? this.files[i].slice(at) : this.files[i]);
    });
  }

  async where(i) {
    try {
      const r = await ask(`send/${this.id}/${i}`);
      if (r.status === 410) this.stop(false);
      return r.ok ? await r.json() : null;
    } catch {
      return null;
    }
  }

  async skip(i) {
    this.left.add(i);
    this.done[i] = 0;
    await ask(`send/${this.id}/${i}?skip=1`, { method: 'POST' })
      .catch(() => null);
  }

  /** [here]: by the person looking at this page. */
  stop(here) {
    if (this.over) return;
    this.state = 'stopped';
    this.here = here;
    for (const x of this.requests) x.abort();
    if (here && this.id) {
      ask(`stop/${this.id}`, { method: 'POST' }).catch(() => null);
    }
  }

  async again() {
    if (this.id) await ask(`again/${this.id}`, { method: 'POST' })
      .catch(() => null);
    this.state = 'finding';
    this.why = null;
  }
}

/** Asks before throwing away what has come so far. */
function sure(s) {
  const d = $('sure');
  d.returnValue = '';
  d.onclose = () => {
    if (d.returnValue === 'stop') s.stop(true);
    draw();
  };
  d.about = s;
  if (s.sum > 0 && s.state !== 'starting') d.showModal();
  else { s.stop(true); draw(); }
}

let sendingNow = false;

async function send(list) {
  const files = [...list];
  if (!files.length) return;
  sends.push(new Sending(files));
  loom.clear();
  draw();
  scrollTo({ top: 0 });
  if (sendingNow) return; // It is its turn after this one.
  sendingNow = true;
  for (let s; (s = sends.find((s) => s.state === 'starting'));) {
    await s.run();
    draw();
  }
  sendingNow = false;
}

// ---- drawing ---------------------------------------------------------------

const hanging = new Hanging($('hanging'));
const loom = new Loom($('loom'));

function text(el, value) {
  if (el.textContent !== value) el.textContent = value;
}

/** The largest size at which it fits, without breaking a word in two. */
function headline(value) {
  const h = $('title');
  if (h.textContent === value && h.dataset.wide === String(innerWidth)) return;
  h.textContent = value;
  h.dataset.wide = innerWidth;
  const lines = { '': 2, big: 3, title: 9 };
  for (const [size, most] of Object.entries(lines)) {
    h.className = size;
    h.style.overflowWrap = 'normal';
    const tall = h.offsetHeight / parseFloat(getComputedStyle(h).lineHeight);
    const fits = h.scrollWidth <= h.clientWidth && Math.round(tall) <= most;
    h.style.overflowWrap = '';
    if (fits) break;
  }
}

const icons = {
  file: 'M6 3h8l4 4v14H6zM14 3v4h4',
  video: 'M4 5h16v14H4zM10 9l5 3-5 3z',
  sound: 'M9 18V6l10-2v12M9 18a2.5 2.5 0 11-5 0 2.5 2.5 0 015 0zM19 16a2.5 2.5 0 11-5 0 2.5 2.5 0 015 0z',
  photo: 'M4 5h16v14H4zM4 16l5-5 4 4 3-3 4 4M15 9h.01',
  tick: 'M5 12.5l5 5L19.5 7',
};

function icon(name, className = '') {
  const s = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
  s.setAttribute('viewBox', '0 0 24 24');
  s.setAttribute('aria-hidden', 'true');
  if (className) s.setAttribute('class', className);
  const p = document.createElementNS('http://www.w3.org/2000/svg', 'path');
  p.setAttribute('d', icons[name]);
  s.append(p);
  return s;
}

const glyph = (name) => icon(isPhoto(name) ? 'photo' : isVideo(name) ? 'video'
  : sounds.has(end(name)) ? 'sound' : 'file', 'glyph');

function make(tag, className, words) {
  const el = document.createElement(tag);
  if (className) el.className = className;
  if (words !== undefined) el.textContent = words;
  return el;
}

const last = (path) => path.slice(path.lastIndexOf('/') + 1);
const linkTo = (f) => `file/${f.n}/${encodeURIComponent(last(f.name))}`;
const zipOf = (files) => `all/${encodeURIComponent(`From ${now.from}.zip`)}`
  + (files.length < now.files.length ? `?n=${files.map((f) => f.n)}` : '');

const choose = () => $('picker').click();

/** A button, or with [href] a link, which is what a download has to be. */
const act = (label, does, { main = false, href = null } = {}) =>
  ({ label, does, main, href });

let actionsShown = '';

function actions(list) {
  const key = JSON.stringify(list.map((a) => [a.label, a.main, a.href]));
  const box = $('actions');
  box.does = list.map((a) => a.does);
  if (key === actionsShown) return;
  actionsShown = key;
  const had = box.contains(document.activeElement);
  box.replaceChildren(...list.map((a, i) => {
    const el = make(a.href ? 'a' : 'button',
      a.main ? 'button main' : 'button', a.label);
    if (a.href) { el.href = a.href; el.download = ''; } else el.type = 'button';
    el.onclick = () => box.does[i]?.();
    return el;
  }));
  // What they pressed is gone. Stay where they were.
  if (had) $('title').focus({ preventScroll: true });
}

/** What the wall says and shows. */
function scene() {
  const from = now.from || 'the other device';
  if (closed) {
    return {
      title: 'This page is closed',
      lead: `Ask for the code on ${from} again, then scan it.`,
    };
  }
  const s = [...sends].reverse().find((s) => !s.over && s.state !== 'starting')
    ?? sends.find((s) => s.state === 'starting') ?? sends.at(-1);
  if (s && !s.hidden) {
    const files = whatText(s.names), size = sizeText(s.total);
    const paused = now.sends[s.id]?.state === 'paused';
    const waiting = sends.filter((o) => o !== s && o.state === 'starting').length;
    const more = act('Send more', choose);
    const weaving = {
      loom: { id: now.me, cells: () => s.files.map((f, i) => [f.size, s.done[i]]) },
      done: s.sum, total: s.total, pace: s.pace,
      note: 'Keep this page open and the screen on until it is done.'
        + (waiting ? ` ${count(waiting, 'more lot')} after this.` : ''),
      actions: [act('Stop', () => sure(s))],
    };
    switch (s.state) {
      case 'starting':
        return { ...weaving, title: `Sending to ${from}`, searching: true };
      case 'active':
        return paused
          ? { ...weaving, title: 'Paused', resting: true, pace: null,
            lead: `${from} paused it. It goes on when they say so.` }
          : { ...weaving, title: `Sending to ${from}` };
      case 'finding':
        return { ...weaving, title: `Finding ${from} again`, searching: true,
          pace: null,
          lead: 'What has arrived is kept. Stay on the same Wi-Fi.' };
      case 'failed':
        return { ...weaving, ...trouble(s.why, from, size), pace: null,
          resting: true, note: '',
          actions: [act('Try again', () => { s.again(); draw(); }, { main: true }),
            act('Stop', () => sure(s))] };
      case 'refused':
        return { ...trouble(s.why, from, size),
          actions: [act('Choose again', choose, { main: true }), back(s)] };
      case 'stopped':
        return {
          title: s.here ? 'You stopped it' : `${from} stopped it`,
          lead: s.saved.size
            ? `${count(s.saved.size, 'file')} arrived before that.`
            : 'Nothing was kept.',
          actions: [act('Choose again', choose, { main: true }), back(s)],
        };
      case 'done': {
        const n = s.saved.size;
        if (!n) {
          return { title: 'Nothing arrived',
            lead: `${device === 'computer' ? 'This browser' : `Your ${device}`} `
              + 'could not read what you chose. Choose it again.',
            actions: [act('Choose again', choose, { main: true }), back(s)] };
        }
        return {
          title: 'Sent',
          lead: `${s.left.size ? `${n} of ${count(s.files.length, 'file')}`
            : `${files}, ${size},`} ${n === 1 ? 'is' : 'are'} now on ${from}.`,
          actions: [{ ...more, main: true }, back(s)],
        };
      }
    }
  }
  if (missed > 2) {
    return {
      title: `Cannot reach ${from}`,
      lead: `Check that this ${device} is still on the same Wi-Fi, and that `
        + `KarlShare is open on ${from}. This page goes on by itself.`,
    };
  }
  if (now.gift && now.app) return handover(from);
  const run = [...asked].filter((n) => now.got.has(n));
  const all = now.files.filter((f) => asked.has(f.n));
  if (run.length && ['active', 'paused'].includes(now.taking)) {
    const files = all.map((f) =>
      [f.size, now.have.has(f.n) ? f.size : now.got.get(f.n) ?? 0]);
    const paused = now.taking === 'paused';
    return {
      title: paused ? 'Paused' : `Saving to your ${device}`,
      lead: paused ? `${from} paused it. It goes on when they say so.` : '',
      resting: paused,
      loom: { id: now.id, cells: () => files },
      done: files.reduce((n, [, d]) => n + d, 0),
      total: files.reduce((n, [s]) => n + s, 0),
      pace: paused ? null : taken,
      actions: [act('Send files back', choose)],
    };
  }
  const others = rest();
  if (all.length && all.every((f) => now.have.has(f.n))) {
    if (others.length && now.rev !== askedRev) {
      return {
        title: from,
        lead: `now also has ${whatText(others.map((f) => f.name))} for you, `
          + `${sizeText(others.reduce((n, f) => n + f.size, 0))}.`,
        actions: offers(others),
      };
    }
    return {
      title: 'Saved',
      lead: apple ? 'Look in the Files app, under Downloads.'
        : 'Look in your downloads.',
      actions: others.length ? offers(others, 'Save the other')
        : [act('Send files back', choose, { main: true }),
          { ...offers(now.files)[0], label: 'Save again', main: false }],
      helps: all.some((f) => f.isPicture || isVideo(f.name)),
    };
  }
  if (!now.files.length) {
    return {
      title: from,
      lead: now.reading ? 'is getting its files ready…'
        : now.gift ? 'gives away KarlShare for Android phones. From here you '
          + 'can send photos and files.'
          : 'is ready for your photos and files.',
      actions: [act('Choose photos or files', choose, { main: true })],
    };
  }
  const total = now.files.reduce((n, f) => n + f.size, 0);
  return {
    title: from,
    lead: `has ${whatText(now.files.map((f) => f.name))} for you, `
      + `${sizeText(total)}.`,
    actions: offers(now.files),
  };
}

const back = (s) => act('Close', () => {
  for (const o of sends) if (o.over) o.hidden = true;
  draw();
});

function trouble(why, from, size) {
  switch (why) {
    case 'storageFull':
      return { title: `${from} is full`,
        lead: `This is ${size}. Once there is room for it, try again.` };
    case 'noPermission':
      return { title: `${from} may not save files`,
        lead: 'KarlShare needs to be allowed to save there. Then try again.' };
    default:
      return { title: 'That did not work',
        lead: `Something went wrong on ${from}. Try again.` };
  }
}

/** The buttons for taking [files], and for sending some back. */
function offers(files, words = null) {
  const reply = act('Send files back', choose);
  const all = files.length === now.files.length;
  if (apple && files.length <= 3 && files.every((f) => f.isPicture)) {
    return [act('Save to Photos', () => view(files[0].n), { main: true }), reply];
  }
  if (files.length === 1) {
    const [f] = files;
    const kind = isVideo(f.name) ? 'video' : f.isPicture ? 'photo' : 'file';
    return [act(`${words ?? 'Save the'} ${kind}`, () => want([f.n]),
      { main: true, href: linkTo(f) }), reply];
  }
  const label = words ?? (all ? 'Save all' : 'Save these');
  return [act(`${label} ${grouped.format(files.length)}`, () => {
    zipped = true;
    want(files.map((f) => f.n));
  }, { main: true, href: zipOf(files) }), reply];
}

function want(numbers) {
  if (now.taking !== 'active') { taken = new Pace(); loom.clear(); }
  for (const n of numbers) asked.add(n);
  askedRev = now.rev;
  hurry();
}

let ready = false;

function draw() {
  const v = scene(), first = !ready;
  ready = true;
  $('page').hidden = false; // Nothing can be measured before.
  headline(v.title);
  text($('lead'), v.lead ?? '');
  text($('note'), v.note ?? '');
  $('note').hidden = !v.note;
  actions(v.actions ?? []);
  $('sheet').hidden = closed || !now.id;
  $('stage').hidden = closed;
  help(v.helps);

  const isLoom = Boolean(v.loom), weaving = v.total !== undefined;
  $('loom').hidden = !isLoom;
  $('hanging').classList.toggle('gone', isLoom || closed);
  $('numbers').hidden = !weaving;
  $('page').classList.toggle('gift', v.woven !== undefined);
  $('install').hidden = !v.install;
  // While a finger is down, it stays under it.
  if (!fingers) {
    catcher.hidden = !v.open;
    hanging.weave(v.woven ?? 1);
  }
  if (isLoom) {
    loom.show(v.loom.id, picture(v.loom.cells()),
      { searching: v.searching, resting: v.resting });
  }
  if (weaving) {
    v.pace?.add(v.done);
    const share = v.total ? Math.floor(v.done / v.total * 100) : 0;
    text($('percent'), `${share}%`);
    const speed = v.pace?.speed ?? 0;
    text($('speed'), v.pace && speed > 1024 ? speedText(speed) : '');
    text($('left'), v.pace ? leftText(v.pace.left(v.total - v.done)) : '');
    text($('part'), partText(v.done, v.total));
  }
  if (!isLoom && now.id) hanging.show(now.id);
  document.title = weaving ? `${$('percent').textContent}, ${v.title}`
    : now.from ? `${now.from}, KarlShare` : 'KarlShare';
  drawLists();
  if (first) hanging.fit(true);
  if ($('sure').open && $('sure').about.over) $('sure').close();
}

/** How to get from Files into Photos. Only Apple keeps the two apart. */
function help(needed) {
  const h = $('help');
  const some = (is) => apple && now.files.some(is);
  h.hidden = !(some((f) => isVideo(f.name))
    || (now.files.length > 3 && some((f) => f.isPicture)));
  $('help-zip').hidden = asked.size ? !zipped : now.files.length < 2;
  if (needed && !h.hidden && !h.classList.contains('first')) {
    h.classList.add('first'); // It is the next thing they need.
    h.open = true;
  }
}

let listed = '';

function drawLists() {
  const s = [...sends].reverse().find((s) => !s.hidden);
  $('moving').hidden = !s;
  if (s) drawSending(s);
  const key = `${now.rev}`;
  if (key !== listed) {
    listed = key;
    const pictures = now.files.filter((f) => f.isPicture);
    const rest = now.files.filter((f) => !f.isPicture);
    $('photos').hidden = !pictures.length;
    $('files').hidden = !rest.length;
    text($('photos-title'), count(pictures.length, 'photo'));
    text($('photos-hint'), apple ? 'Tap one to save it to Photos.'
      : 'Tap one to see it large and save it.');
    text($('files-title'), whatText(rest.map((f) => f.name)));
    $('photos-tiles').replaceChildren(...pictures.map(tile));
    $('files-rows').replaceChildren(...rest.map(row));
    text($('help-name'), `From ${now.from}.zip`);
  }
  for (const el of document.querySelectorAll('[data-n]')) {
    const n = Number(el.dataset.n);
    const has = asked.has(n) && now.have.has(n);
    const got = asked.has(n) ? now.got.get(n) : undefined;
    const state = has ? 'saved' : got !== undefined
      ? `${Math.floor(got / Math.max(1, Number(el.dataset.size)) * 100)}%` : '';
    if (el.dataset.state === state) continue;
    el.dataset.state = state;
    el.update(state);
  }
}

function tile(f) {
  const li = make('li'), b = make('button', 'tile');
  b.type = 'button';
  b.setAttribute('aria-label', `Open ${last(f.name)}`);
  const img = new Image(200, 200);
  img.loading = 'lazy';
  img.decoding = 'async';
  img.alt = '';
  img.onload = () => img.classList.add('there');
  img.onerror = () => img.remove();
  img.src = `small/${f.n}`;
  b.append(img, make('span', 'name', last(f.name)));
  b.onclick = () => view(f.n);
  li.append(b);
  li.dataset.n = f.n;
  li.dataset.size = f.size;
  li.update = (state) => {
    b.querySelector('.tick')?.remove();
    if (state === 'saved') b.append(icon('tick', 'tick'));
    b.setAttribute('aria-label',
      `Open ${last(f.name)}${state === 'saved' ? ', saved' : ''}`);
  };
  return li;
}

function about(name, support) {
  const box = make('div', 'about'), b = make('b', '', last(name));
  b.title = last(name);
  box.append(b, make('span', '', support));
  return box;
}

function row(f) {
  const li = make('li'), a = make('a', 'save', 'Save');
  a.href = linkTo(f);
  a.download = '';
  a.setAttribute('aria-label', `Save ${last(f.name)}`);
  a.onclick = () => want([f.n]);
  li.append(glyph(f.name), about(f.name, sizeText(f.size)), a);
  li.dataset.n = f.n;
  li.dataset.size = f.size;
  li.update = (state) => {
    a.classList.toggle('good', state === 'saved');
    a.replaceChildren(state === 'saved' ? icon('tick') : state || 'Save');
    a.setAttribute('aria-label', state === 'saved'
      ? `${last(f.name)} is saved. Save it again`
      : `Save ${last(f.name)}`);
  };
  return li;
}

const MOST = 300;
let sendingShown = null;

function drawSending(s) {
  if (sendingShown !== s) {
    sendingShown = s;
    $('moving-rows').replaceChildren(...s.files.slice(0, MOST).map((f) => {
      const li = make('li');
      li.append(glyph(f.name), about(f.name, sizeText(f.size)),
        make('span', 'state'));
      return li;
    }));
    $('moving-more').hidden = s.files.length <= MOST;
    text($('moving-more'), `And ${count(s.files.length - MOST, 'more file')}.`);
  }
  text($('moving-title'), s.over || !s.saved.size ? whatText(s.names)
    : `${grouped.format(s.saved.size)} of ${count(s.files.length, 'file')}`);
  [...$('moving-rows').children].forEach((li, i) => {
    const state = s.saved.has(i) ? 'saved' : s.left.has(i) ? 'left'
      : s.done[i] > 0 && !s.over
        ? `${Math.floor(s.done[i] / s.files[i].size * 100)}%` : '';
    if (li.dataset.is === state) return;
    li.dataset.is = state;
    const box = li.lastChild;
    box.className = `state${state === 'saved' ? ' good' : state === 'left' ? ' bad' : ''}`;
    if (state === 'saved') {
      const t = icon('tick');
      t.removeAttribute('aria-hidden');
      t.setAttribute('role', 'img');
      t.setAttribute('aria-label', 'Arrived');
      box.replaceChildren(t);
    } else {
      box.textContent = state === 'left' ? 'Left out' : state;
    }
  });
}

// Many things change at once; the screen is drawn once.
let drawing = false;
function soon() {
  if (drawing) return;
  drawing = true;
  setTimeout(() => { drawing = false; draw(); }, 120);
}

// ---- one photo at a time ---------------------------------------------------

const viewer = $('viewer');
let viewing = null;

function view(n) {
  const all = now.files.filter((f) => f.isPicture);
  const i = all.findIndex((f) => f.n === n);
  if (i < 0) return;
  viewing = n;
  const f = all[i];
  text($('viewer-name'), last(f.name));
  $('viewer-before').disabled = i === 0;
  $('viewer-next').disabled = i === all.length - 1;
  $('viewer-before').onclick = () => view(all[i - 1].n);
  $('viewer-next').onclick = () => view(all[i + 1].n);
  const how = $('viewer-how');
  const save = make('a', '', apple ? 'Save it to Files instead' : 'Save this photo');
  save.href = linkTo(f);
  save.download = '';
  save.onclick = () => want([f.n]);
  how.replaceChildren(...(apple
    ? [make('span', '', 'Hold the photo, then tap Save to Photos.'), save]
    : [save]));
  const words = make('p', '', `Loading ${sizeText(f.size)}…`);
  const img = new Image();
  img.alt = last(f.name);
  img.onload = () => words.remove();
  img.onerror = () => {
    img.remove();
    words.textContent = 'This browser cannot show it, but you can save it.';
  };
  img.src = `show/${f.n}`;
  $('viewer-photo').replaceChildren(words, img);
  if (!viewer.open) viewer.showModal();
}

$('viewer-close').onclick = () => viewer.close();
viewer.addEventListener('close', () => {
  $('viewer-photo').replaceChildren(); // Lets go of a large picture.
  document.querySelector(`[data-n="${viewing}"] button`)
    ?.focus({ preventScroll: true });
});
viewer.addEventListener('keydown', (e) => {
  if (e.key === 'ArrowLeft') $('viewer-before').click();
  if (e.key === 'ArrowRight') $('viewer-next').click();
});
// Swiping, for those who expect it. The buttons do the same.
let swipe = null;
$('viewer-photo').addEventListener('touchstart', (e) => {
  swipe = e.touches.length === 1
    ? { x: e.touches[0].clientX, y: e.touches[0].clientY, at: Date.now() } : null;
}, { passive: true });
$('viewer-photo').addEventListener('touchend', (e) => {
  if (!swipe) return;
  const dx = e.changedTouches[0].clientX - swipe.x;
  const dy = e.changedTouches[0].clientY - swipe.y;
  if (Date.now() - swipe.at < 500 && Math.abs(dx) > 50
      && Math.abs(dx) > Math.abs(dy) * 1.5) {
    $(dx > 0 ? 'viewer-before' : 'viewer-next').click();
  }
  swipe = null;
}, { passive: true });

// ---- choosing --------------------------------------------------------------

$('picker').addEventListener('change', (e) => {
  send(e.target.files);
  e.target.value = '';
});

let over = 0;
const drags = (e) => e.dataTransfer?.types.includes('Files') && now.id && !closed;
addEventListener('dragenter', (e) => {
  if (drags(e)) { over++; $('wall').classList.add('over'); }
});
addEventListener('dragleave', (e) => {
  if (drags(e) && --over <= 0) { over = 0; $('wall').classList.remove('over'); }
});
addEventListener('dragover', (e) => e.preventDefault());
addEventListener('drop', (e) => {
  e.preventDefault();
  over = 0;
  $('wall').classList.remove('over');
  if (drags(e)) send(e.dataTransfer.files);
});

addEventListener('beforeunload', (e) => {
  if (sends.some((s) => !s.over)) e.preventDefault();
});
addEventListener('pagehide', () => {
  if (guest && !closed) navigator.sendBeacon('bye');
});
addEventListener('resize', soon);

// ---- typing the digits -----------------------------------------------------

function askDigits() {
  $('page').hidden = false;
  $('digits').hidden = false;
  headline('Type the six digits');
  text($('lead'), 'They are under the code on the other device.');
  $('sheet').hidden = $('stage').hidden = true;
  document.title = 'KarlShare';
  const field = $('digits-in'), no = $('digits-no');
  if (!touch) field.focus();
  field.oninput = () => { no.textContent = ''; field.removeAttribute('aria-invalid'); };
  const wrong = (words) => {
    no.textContent = words;
    field.setAttribute('aria-invalid', 'true');
    field.focus();
    field.select();
  };
  $('digits').onsubmit = async (e) => {
    e.preventDefault();
    const said = field.value.replace(/\D/g, '');
    if (said.length !== 6) return wrong('There are six of them, like 482 913.');
    try {
      const r = await ask('/digits', { method: 'POST', body: said });
      if (r.ok) return location.replace((await r.json()).go);
      if (r.status === 429) {
        const { wait: s } = await r.json();
        return wrong(`Too many tries. Wait ${count(s, 'second')}, then type the `
          + 'new digits.');
      }
      if (r.status === 410) { closed = true; $('digits').hidden = true; return draw(); }
      wrong('Those are not the digits. Look at the other device again.');
    } catch {
      wrong(`The other device does not answer. Is this ${device} on the same `
        + 'Wi-Fi?');
    }
  };
}

// ---- going -----------------------------------------------------------------

let hurried = null;
/** Looks again soon, instead of in a second. */
function hurry() { hurried?.(); soon(); }

async function go() {
  if (document.fonts) {
    await Promise.race([document.fonts.load('800 44px Onest'), wait(700)]);
  }
  if (location.pathname === '/') return askDigits();
  if (closed) return draw();
  for (;;) {
    await look();
    draw();
    if (closed) {
      for (const s of sends) s.stop(false);
      return draw();
    }
    const pause = now.taking === 'active' ? 400 : 1000;
    await Promise.race([wait(pause), new Promise((r) => { hurried = r; })]);
  }
}

addEventListener('visibilitychange', () => {
  if (!document.hidden) hurry();
});
go();
