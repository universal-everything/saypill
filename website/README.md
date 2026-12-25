# Website

`docs/` is what saypill.com shows. The start page and the privacy policy in 32 languages are made from `page.html`, `privacy.html` and one file per language in `texts/` and `texts/privacy/`.

- Change a text: edit `texts/<language>.json` or `texts/privacy/<language>.json`, then run `python3 website/build.py`. Never edit `index.html` or `privacy.html` in `docs/` by hand. A language is left out until it has all the texts that English has.
- Change the page itself: edit `page.html` or `privacy.html` and run the same.
- `python3 website/build.py --check` says whether the pages are up to date.
- `docs/language.js` opens saypill.com in the visitor's language. `docs/menu.js` is the language menu and `docs/demo.js` runs the three demos.
- `docs/sound/<language>/` has the article (`article_1` to `article_3`) and the ten voices, recorded with SayPill's own voices. If you change `article_…`, record it again. It is a short news item, because that is what people have read to them, and it comes from 2050, so that nobody takes it for real (`docs/earth.jpg` is computed, not a photo). Keep it at three short sentences: the boxes show all of it and must not scroll, because a box that scrolls catches your finger on a phone. The voices don't speak Chinese or Maltese, so those pages read the English article.
- Apple can’t translate into every language of the website. `targets` in `build.py` lists the ones it can; the other pages say so and play the translation in English.
- If the English privacy policy changes, change it in every language. Every translation says that the English version applies.
- `docs/<language>/social.jpg` is the picture for shared links.
- `docs/legal.html` is in English only and not made by `build.py`.
