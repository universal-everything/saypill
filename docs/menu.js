// The language menu. A choice is remembered in this browser, so that language.js opens it next time.
const menu = document.getElementById('lang');
menu.addEventListener('click', e => { const a = e.target.closest('a'); if (a) { try { localStorage.setItem('language', a.lang); } catch {} a.hash = location.hash; } });
addEventListener('click', e => { if (!menu.contains(e.target)) menu.open = false; });
addEventListener('keydown', e => { if (e.key === 'Escape' && menu.open) { menu.open = false; menu.firstElementChild.focus(); } });
