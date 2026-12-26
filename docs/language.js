// saypill.com opens in the language chosen in the menu, or else in the first language of this device that the page knows. Nothing is sent anywhere.
(() => {
  const known = document.currentScript.dataset.languages.split(' '), low = known.map(c => c.toLowerCase());
  const find = wish => {
    const w = wish.toLowerCase(), first = w.split('-')[0];
    const c = low.includes(w) ? w : first === 'zh' ? (/hant|tw|hk|mo/.test(w) ? 'zh-hant' : 'zh-hans') : first === 'pt' ? (w === 'pt' || w === 'pt-br' ? 'pt-br' : 'pt-pt') : first;
    return low.includes(c) ? c : null;
  };
  let chosen = null;
  try { chosen = localStorage.getItem('language'); } catch {}
  const language = [chosen, ...navigator.languages].filter(Boolean).map(find).find(Boolean);
  if (language && language !== 'en') location.replace(language + '/' + location.hash);
})();
