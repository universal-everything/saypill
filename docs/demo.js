// The key in the hero. It plays an example and never touches the microphone.
for (const w of document.querySelectorAll('.wave')) w.innerHTML = [30,45,75,95,60,35,50,85,100,70,45,60,40,30].map((h, i) => `<i style="--h:${h}%;animation-delay:-${(i * 0.37) % 1.1}s"></i>`).join('');

const $ = id => document.getElementById(id), demo = $('demo'), key = $('key'), said = $('said'), got = $('got'), app = $('app'), hint = $('hint');
const samples = [
  ['New Message', 'hi Anna um thanks for the draft I like the new structure uh and the second chapter is much clearer now best regards Tom', 'Hi Anna,\n\nThanks for the draft. I like the new structure, and the second chapter is much clearer now.\n\nBest regards,\nTom'],
  ['Notes', 'um idea for the trip we take the night train on Thursday uh and rent bikes when we get there', 'Idea for the trip: we take the night train on Thursday and rent bikes when we get there.'],
  ['Neue Nachricht', 'hallo Jonas kannst du die Rechnung noch heute schicken ich bin ab drei Uhr nicht mehr im Büro viele Grüße Tom', 'Hallo Jonas,\n\nkannst du die Rechnung noch heute schicken? Ich bin ab drei Uhr nicht mehr im Büro.\n\nViele Grüße\nTom'],
];
let next = 0, since = 0, words, wait, auto = [];

// The spoken words stay on one line: when it is full, they glide to the left.
function speak(text) {
  said.textContent = text;
  const over = Math.max(0, Math.ceil(said.offsetWidth - said.parentNode.clientWidth));
  said.style.transform = `translateX(${-over}px)`; said.parentNode.classList.toggle('full', over > 0);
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
  if (Date.now() - since < 400) { demo.dataset.s = 'idle'; hint.textContent = 'Keep holding the key for a moment.'; return; }
  demo.dataset.s = 'busy';
  wait = setTimeout(() => { demo.dataset.s = 'idle'; got.textContent = samples[next][2]; next = (next + 1) % samples.length; hint.textContent = 'Your turn: hold the key.'; }, 450);
}
const mine = () => { auto.forEach(clearTimeout); auto = []; };

key.addEventListener('pointerdown', e => { mine(); key.setPointerCapture(e.pointerId); press(); });
for (const end of ['pointerup', 'pointercancel']) key.addEventListener(end, release);
key.addEventListener('contextmenu', e => e.preventDefault());
key.addEventListener('keydown', e => { if (e.key === ' ' || e.key === 'Enter') { e.preventDefault(); if (!e.repeat) { mine(); press(); } } });
key.addEventListener('keyup', release);
key.addEventListener('blur', release);

if (!matchMedia('(prefers-reduced-motion: reduce)').matches) auto = [setTimeout(press, 1200), setTimeout(release, 4800)];

// The bar at the top turns white once you scroll, and things appear softly.
const bar = $('top'), look = () => bar.classList.toggle('on', scrollY > 12);
addEventListener('scroll', look, { passive: true }); look();
const seen = new IntersectionObserver(all => all.forEach(e => { if (e.isIntersecting) { e.target.classList.add('in'); seen.unobserve(e.target); } }), { rootMargin: '0px 0px -8% 0px' });
document.querySelectorAll('.rise').forEach(e => seen.observe(e));
