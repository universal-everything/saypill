// The two demos in the hero, and the voices. The first one never touches the microphone.
// The key on the left. It plays an example and never touches the microphone.
for (const w of document.querySelectorAll('.wave')) w.innerHTML = [30,45,75,95,60,35,50,85,100,70,45,60,40,30].map((h, i) => `<i style="--h:${h}%;animation-delay:-${(i * 0.37) % 1.1}s"></i>`).join('');

const $ = id => document.getElementById(id), demo = $('demo'), key = $('key'), said = $('said'), got = $('got'), app = $('app'), hint = $('hint');
const texts = JSON.parse($('texts').textContent);  // in the language of the page, see website/build.py
const samples = [1, 2].map(n => ['app', 'said', 'text'].map(part => texts[`demo${n}_${part}`]));
if (texts.demo3) samples.push(texts.demo3);
let next = 0, since = 0, words, wait, auto = [];

// The spoken words stay on one line: when it is full, they glide to the left.
function speak(text) {
  said.textContent = text;
  const over = Math.max(0, Math.ceil(said.offsetWidth - said.parentNode.clientWidth));
  said.style.transform = `translateX(${getComputedStyle(said).direction === 'rtl' ? over : -over}px)`; said.parentNode.classList.toggle('full', over > 0);
}

function press() {
  if (demo.dataset.s === 'rec') return;
  clearTimeout(wait); clearInterval(words);
  const [name, speech] = samples[next], all = speech.split(' ');
  let n = 0;
  since = Date.now(); demo.dataset.s = 'rec'; app.textContent = name; got.textContent = ''; speak(''); hint.textContent = '';
  words = setInterval(() => { speak(all.slice(0, ++n).join(' ')); if (n >= all.length) clearInterval(words); }, 130);
}
function release() {
  if (demo.dataset.s !== 'rec') return;
  clearInterval(words); speak('');
  if (Date.now() - since < 400) { demo.dataset.s = 'idle'; hint.textContent = texts.hint_short; return; }
  demo.dataset.s = 'busy';
  wait = setTimeout(() => { demo.dataset.s = 'idle'; got.textContent = samples[next][2]; next = (next + 1) % samples.length; hint.textContent = texts.hint_turn; }, 450);
}
const mine = () => { auto.forEach(clearTimeout); auto = []; };

key.addEventListener('pointerdown', e => { mine(); key.setPointerCapture(e.pointerId); press(); });
for (const end of ['pointerup', 'pointercancel']) key.addEventListener(end, release);
key.addEventListener('contextmenu', e => e.preventDefault());
key.addEventListener('keydown', e => { if (e.key === ' ' || e.key === 'Enter') { e.preventDefault(); if (!e.repeat) { mine(); press(); } } });
key.addEventListener('keyup', release);
key.addEventListener('blur', release);

if (!matchMedia('(prefers-reduced-motion: reduce)').matches) auto = [setTimeout(press, 1200), setTimeout(release, 4800)];

// Everything that makes a sound shares one player, so nothing talks over anything else. These are recordings of the voices in the app.
const player = new Audio();
let after = null, reading = null, failed = null;
function quiet() {
  player.pause(); after = null; reading?.rest(); reading = null;
  document.querySelectorAll('.on[data-play]').forEach(e => e.classList.remove('on'));
}
function sound(name, then) {
  after = then; player.src = `${texts.base}sound/${name}.m4a`;
  player.play().catch(e => { if (e.name !== 'AbortError') { const hint = reading?.hint ?? $('hint2'); quiet(); hint.textContent = texts.hint_error; } });
}
player.addEventListener('ended', () => { const next = after; if (next) next(); });

// Point at a sentence: SayPill starts there. The text is short on purpose: a box that scrolls would catch your finger on a phone. `voice` is the language you hear.
function reader({ root, page, keys, halt, hint, voice, say = () => {} }) {
  let pointed = 0, marks = [], ticking = 0;
  const art = page.querySelector('.art');
  // The line of the app: it runs along under the words, and fades out behind the one you hear.
  function draw() {
    const box = art.getBoundingClientRect(), left = getComputedStyle(art).direction === 'rtl', now = marks.at(-1);
    let begin = 0, head = 0; const parts = [];
    for (const mark of marks) {
      const range = document.createRange(), rows = []; range.selectNodeContents(mark.line);
      for (const r of range.getClientRects()) {
        const row = rows.at(-1);
        if (row && Math.abs(row.bottom - r.bottom) < 6) { row.left = Math.min(row.left, r.left); row.right = Math.max(row.right, r.right); } else rows.push({ left: r.left, right: r.right, bottom: r.bottom });
      }
      const width = rows.reduce((sum, row) => sum + row.right - row.left, 0);
      head = begin + width * (mark === now ? Math.min(1, player.currentTime / (player.duration || 1e9)) : 1);
      for (const row of rows) { parts.push({ ...row, begin }); begin += row.right - row.left; }
    }
    const strength = at => Math.max(0, 1 - (head - at) / 200);
    let used = 0;
    for (const { left: a, right: b, bottom, begin } of parts) {
      const tail = Math.max(begin, head - 200), front = Math.min(begin + b - a, head);
      if (front <= tail) continue;
      const bar = art.querySelectorAll('.run')[used++] ?? art.appendChild(Object.assign(document.createElement('i'), { className: 'run', ariaHidden: 'true' }));
      const from = left ? b - (front - begin) : a + tail - begin;
      bar.style.cssText = `left:${from - box.left}px;top:${bottom - box.top + 1}px;width:${front - tail}px;background:linear-gradient(to ${left ? 'left' : 'right'},rgb(143 153 247/${strength(tail)}),rgb(143 153 247/${strength(front)}))`;
    }
    [...art.querySelectorAll('.run')].slice(used).forEach(e => e.remove());
    ticking = requestAnimationFrame(draw);
  }
  function clear() { cancelAnimationFrame(ticking); marks = []; art.querySelectorAll('.run').forEach(e => e.remove()); }
  const lines = () => [...page.querySelectorAll('[data-n]')];
  const me = {
    hint,
    rest() { root.dataset.s = 'idle'; halt.tabIndex = -1; page.querySelectorAll('.now').forEach(e => e.classList.remove('now')); clear(); },
    read(i, before = []) {
      quiet();
      const line = lines()[i];
      if (!line) { pointed = 0; hint.textContent = texts.hint_end; say(null); return; }
      reading = me; root.dataset.s = 'read'; halt.tabIndex = 0; line.classList.add('now'); pointed = i;
      hint.textContent = texts.hint_reading; say(i);
      marks = [...before, { line }];
      sound(`${voice}/read-${i + 1}`, () => me.read(i + 1, marks));
      draw();
    },
    stop() { quiet(); hint.textContent = texts.hint_paused; },
    start() { pointed = 0; },
  };
  page.addEventListener('click', e => { const i = lines().indexOf(e.target.closest('[data-n]')); if (i >= 0) me.read(i); });
  keys.addEventListener('click', () => reading === me ? me.stop() : me.read(pointed));
  halt.addEventListener('click', () => { me.stop(); keys.focus({ preventScroll: true }); });
  return me;
}
reader({ root: $('reader'), page: $('page'), keys: $('keys'), halt: $('halt'), hint: $('hint2'), voice: texts.voice });
addEventListener('keydown', e => { if (e.key === 'Escape') reading ? reading.stop() : quiet(); });

// The same with a page in another language. You hear, and see here, what it means.
const heard = $('heard'), foreign = $('foreign'), abroad = reader({
  root: $('abroad'), page: foreign, keys: $('keys3'), halt: $('halt3'), hint: $('hint3'), voice: texts.target,
  say: i => { heard.textContent = i === null ? '' : texts.meaning[i]; },
});
document.querySelectorAll('.from button').forEach(b => b.addEventListener('click', () => {
  if (reading === abroad) quiet();
  const { title, lines } = texts.foreign[b.lang], art = foreign.firstElementChild;
  document.querySelectorAll('.from button').forEach(o => o.setAttribute('aria-pressed', o === b));
  $('foreign-title').textContent = title; $('foreign-title').lang = art.lang = b.lang; $('foreign-title').dir = art.dir = b.lang === 'ar' ? 'rtl' : 'ltr';
  art.replaceChildren(...lines.map((line, i) => Object.assign(document.createElement('span'), { textContent: line })).flatMap((e, i) => { e.dataset.n = i + 1; return [e, ' ']; }));
  heard.textContent = ''; $('hint3').textContent = texts.translate_hint; abroad.start();
}));

document.querySelectorAll('button[data-play]').forEach(b => b.addEventListener('click', () => {
  const on = b.classList.contains('on');
  quiet(); if (!on) { b.classList.add('on'); sound(b.dataset.play.replace('voice', texts.voice), quiet); }
}));

// The bar at the top turns white once you scroll, and things appear softly.
const bar = $('top'), look = () => bar.classList.toggle('on', scrollY > 12);
addEventListener('scroll', look, { passive: true }); look();
const seen = new IntersectionObserver(all => all.forEach(e => { if (e.isIntersecting) { e.target.classList.add('in'); seen.unobserve(e.target); } }), { rootMargin: '0px 0px -8% 0px' });
document.querySelectorAll('.rise').forEach(e => seen.observe(e));
