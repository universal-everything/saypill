#!/usr/bin/env python3
"""Makes the website in ../docs from page.html and one file with texts per language.

    python3 website/build.py          writes the pages
    python3 website/build.py --check  only says whether they are up to date

In the texts, **bold**, [link](code) and {globe} (the drawing on the Fn key) are the only markup.
"""
import html, json, pathlib, re, sys

here = pathlib.Path(__file__).parent
docs = here.parent / "docs"
site, repo = "https://saypill.com/", "https://github.com/universal-everything/saypill"
links = {
    "code": repo, "issues": repo + "/issues", "company": "https://universaleverything.io", "mail": "mailto:support@universaleverything.io", "legal": "legal.html",
    "apple": "https://www.apple.com/legal/privacy/", "huggingface": "https://huggingface.co/privacy",
    "github": "https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement",
}
names = {
    "ar": "العربية", "bg": "Български", "cs": "Čeština", "da": "Dansk", "de": "Deutsch", "el": "Ελληνικά", "en": "English", "es": "Español",
    "et": "Eesti", "fi": "Suomi", "fr": "Français", "hr": "Hrvatski", "hu": "Magyar", "it": "Italiano", "ja": "日本語", "ko": "한국어",
    "lt": "Lietuvių", "lv": "Latviešu", "mt": "Malti", "nl": "Nederlands", "pl": "Polski", "pt-BR": "Português (Brasil)", "pt-PT": "Português (Portugal)",
    "ro": "Română", "ru": "Русский", "sk": "Slovenčina", "sl": "Slovenščina", "sv": "Svenska", "uk": "Українська", "vi": "Tiếng Việt",
    "zh-Hans": "简体中文", "zh-Hant": "繁體中文",
}
order = "en da de et es fr hr it lv lt hu mt nl pl pt-BR pt-PT ro sk sl fi sv vi cs el bg ru uk ar ja ko zh-Hans zh-Hant".split()
silent = {"zh-Hans", "zh-Hant", "mt"}  # the voices don't speak these, so the page reads its article in English
foreign = ["ko", "ja", "ar", "es", "fr"]  # pages for the translation demo
targets = set("ar da de en es fi fr it ja ko nl pl pt-BR pt-PT ru sv uk vi".split())  # what Apple can translate into and the voices speak. The others hear English.
in_script = [f"demo{n}_{part}" for n in (1, 2) for part in ("app", "said", "text")] + ["hint_short", "hint_turn", "hint_reading", "hint_paused", "hint_end", "hint_error", "translate_hint"]

page = (here / "page.html").read_text()
globe = re.search(r'<svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="9"/>.*?</svg>', page)[0].replace("<svg", '<svg class="globe"', 1)
every = {f.stem: json.loads(f.read_text()) for f in (here / "texts").glob("*.json")}
english = every["en"]


def folder(code): return "" if code == "en" else code.lower() + "/"


def rich(text):
    text = html.escape(text).replace("\n", "<br>").replace("{globe}", globe)
    text = re.sub(r"\*\*(.+?)\*\*", r"<b>\1</b>", text)
    return re.sub(r"\[(.+?)\]\((\w+)\)", lambda m: f'<a href="{links[m[2]]}">{m[1]}</a>', text)


def article(code): return [every[code][f"article_{i}"] for i in range(1, 4)]


def headline(code): return every[code]["news_date"] + " · " + every[code]["article_title"]


def menu(code, ready, page=""):
    """The links to the other languages, for people and for search engines."""
    base = "" if code == "en" else "../"
    choices = "".join(f'<li><a href="{(base + folder(c) + page) or "./"}" lang="{c}" hreflang="{c}"{' aria-current="page"' if c == code else ""}>{names[c]}</a></li>' for c in order if c in ready)
    others = "".join(f'<link rel="alternate" hreflang="{c}" href="{site}{folder(c)}{page}">' for c in order if c in ready) + f'<link rel="alternate" hreflang="x-default" href="{site}{page}">'
    return {"lang": code, "dir": "rtl" if code == "ar" else "ltr", "base": base, "address": site + folder(code) + page, "choices": choices, "others": others}


def fill(template, values, texts): return re.sub(r"\{\{(\w+)\}\}", lambda m: values[m[1]] if m[1] in values else rich(texts[m[1]]), template)


def start_page(code, ready):
    texts, base = every[code], "" if code == "en" else "../"
    script = {k: texts[k] for k in in_script} | {"base": base, "voice": "en" if code in silent else code.lower()}
    pages, target = [c for c in foreign if c != code and c in every][:4], code if code in targets else "en"
    script |= {"target": target.lower(), "meaning": article(target), "foreign": {c: {"title": headline(c), "lines": article(c)} for c in pages}}
    if code != "en": script["demo3"] = [english[k] for k in in_script[:3]]
    values = menu(code, ready) | {
        "demo1_text": html.escape(texts["demo1_text"]),
        "article_lang": ' lang="en" dir="ltr"' if code in silent else "", "script": json.dumps(script, ensure_ascii=False).replace("</", "<\\/"),
        "foreign": pages[0], "foreign_dir": "rtl" if pages[0] == "ar" else "ltr", "foreign_title": html.escape(headline(pages[0])), "target_lang": "" if target == code else ' lang="en" dir="ltr"',
        "foreign_lines": " ".join(f'<span data-n="{i + 1}">{html.escape(line)}</span>' for i, line in enumerate(article(pages[0]))),
        "foreign_choices": "".join(f'<li><button type="button" lang="{c}" aria-pressed="{str(c == pages[0]).lower()}">{names[c]}</button></li>' for c in pages),
        "social": folder(code) + "social.jpg" if (docs / folder(code) / "social.jpg").exists() else "social.jpg",
        "own_language": "" if code != "en" else '<script src="language.js" data-languages="' + " ".join(c for c in order if c in ready) + '"></script>',
    }
    return fill(page, values, texts)


def privacy_page(code, ready):
    values = menu(code, ready, "privacy.html")
    part = lambda tag: fill(re.search(rf"<{tag}.*?</{tag}>", page, re.S)[0].replace('href="#', 'href="./#'), values, every[code])
    values |= {"header": part("header"), "footer": part("footer"), "note": "" if code == "en" else "<p>" + rich(policy[code]["translation_note"]) + "</p>\n"}
    links["legal"] = values["base"] + "legal.html"
    return fill((here / "privacy.html").read_text(), values, policy[code])


policy = {f.stem: json.loads(f.read_text()) for f in (here / "texts/privacy").glob("*.json")}
ready = []
for code in order:
    wrong = {"start page": every.get(code, {}).keys() ^ english.keys(), "privacy policy": policy.get(code, {}).keys() ^ policy["en"].keys()}
    if any(wrong.values()): print(f"{code} left out:", ", ".join(f"{len(w)} texts of the {name} don't match English" for name, w in wrong.items() if w))
    else: ready.append(code)
old = []
for code in ready:
    for name, text in ("index.html", start_page(code, ready)), ("privacy.html", privacy_page(code, ready)):
        target = docs / folder(code) / name
        if not target.exists() or target.read_text() != text: old.append(folder(code) + name)
        if "--check" not in sys.argv: target.parent.mkdir(exist_ok=True); target.write_text(text)
if "--check" in sys.argv: sys.exit(f"Not up to date: {' '.join(old)}. Run python3 website/build.py" if old or len(ready) < len(order) else 0)
print(f"{len(ready)} languages, {len(old)} pages changed")
