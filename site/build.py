#!/usr/bin/env python3
"""Собирает лендинг: site/template.html + site/i18n/<lang>.json → docs/index.html (английский)
и docs/<lang>/index.html, плюс docs/sitemap.xml с hreflang.

    python3 site/build.py

Чтобы добавить язык: положите site/i18n/<код>.json (ключи как в en.json) и допишите его в LANGS.
Пропущенные ключи берутся из en.json (с предупреждением)."""
import json, re, sys
from pathlib import Path

SITE = Path(__file__).parent
DOCS = SITE.parent / "docs"
BASE = "https://donsamoylov.github.io/puntolite/"

# код страницы → (hreflang, скриншоты)
LANGS = {
    "en": ("en", "en"), "ru": ("ru", "ru"), "uk": ("uk", "ru"), "es": ("es", "en"),
    "pt": ("pt", "en"), "de": ("de", "en"), "fr": ("fr", "en"), "it": ("it", "en"),
    "pl": ("pl", "en"), "tr": ("tr", "en"), "ja": ("ja", "en"), "ko": ("ko", "en"),
    "zh": ("zh-Hans", "en"),
}
IMG_H = {"en": {"hero_h": "536", "tr_h": "754"}, "ru": {"hero_h": "593", "tr_h": "1196"}}

tpl = (SITE / "template.html").read_text()
css = (SITE / "style.css").read_text()
en = json.loads((SITE / "i18n" / "en.json").read_text())
texts = {c: json.loads((SITE / "i18n" / f"{c}.json").read_text())
         for c in LANGS if (SITE / "i18n" / f"{c}.json").exists()}
langs = [c for c in LANGS if c in texts]

def url(c): return BASE if c == "en" else f"{BASE}{c}/"

alternates = "\n".join([f'<link rel="alternate" hreflang="{LANGS[c][0]}" href="{url(c)}">' for c in langs]
                       + [f'<link rel="alternate" hreflang="x-default" href="{BASE}">'])

# корень: первый визит — на язык браузера (если он есть и язык не выбран вручную); ?lang=xx — старые ссылки
codes = {LANGS[c][0].split("-")[0]: c for c in langs if c != "en"}
# поисковые роботы не переадресуем: каждая языковая версия индексируется по своему адресу
autolang = ("<script>(function(){try{if(/bot|crawl|spider|slurp|yandex|google|bing|baidu|duckduck|lighthouse/i.test(navigator.userAgent))return;var m=" + json.dumps(codes) + ",q=new URLSearchParams(location.search).get('lang'),"
            "s=localStorage.lang,l=q||s;if(!l){var n=navigator.languages||[navigator.language];"
            "for(var i=0;i<n.length;i++){var b=(n[i]||'').toLowerCase().split('-')[0];if(b==='en'||m[b]){l=b;break}}}"
            "if(l&&m[l])location.replace(m[l]+'/')}catch(e){}})()</script>")

# коды подтверждения Google Search Console / Яндекс Вебмастера: site/verify.json {"google": "...", "yandex": "..."}
vf = SITE / "verify.json"
codes_v = json.loads(vf.read_text()) if vf.exists() else {}
verify = "\n".join(f'<meta name="{n}" content="{codes_v[k]}">'
                    for k, n in (("google", "google-site-verification"), ("yandex", "yandex-verification")) if codes_v.get(k))

for c in langs:
    t = dict(en); t.update(texts[c])
    missing = set(en) - set(texts[c])
    if missing: print(f"{c}: нет ключей {sorted(missing)} — взяты из en", file=sys.stderr)
    root = "" if c == "en" else "../"
    menu = "".join(f'<a href="{"" if c == "en" and k == "en" else root}{"" if k == "en" else k + "/"}" hreflang="{LANGS[k][0]}" '
                   f'lang="{LANGS[k][0]}" data-l="{k}"{" class=\"on\"" if k == c else ""}>{texts[k]["lang_name"]}</a>'
                   for k in langs).replace('href=""', 'href="./"')
    img = LANGS[c][1]
    t.update(IMG_H[img])
    t.update(lang=LANGS[c][0], root=root, url=url(c), img=img, css=css, alternates=alternates,
             langmenu=menu, verify=verify, autolang=autolang if c == "en" else "")
    out = re.sub(r"\{\{(\w+)\}\}", lambda m: t[m.group(1)], tpl)
    dst = DOCS / "index.html" if c == "en" else DOCS / c / "index.html"
    dst.parent.mkdir(exist_ok=True)
    dst.write_text(out)

import datetime
today = datetime.date.today().isoformat()
sm = ['<?xml version="1.0" encoding="UTF-8"?>',
      '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9" xmlns:xhtml="http://www.w3.org/1999/xhtml">']
for c in langs:
    sm.append(f"  <url><loc>{url(c)}</loc><lastmod>{today}</lastmod>")
    sm += [f'    <xhtml:link rel="alternate" hreflang="{LANGS[k][0]}" href="{url(k)}"/>' for k in langs]
    sm.append("  </url>")
sm.append("</urlset>")
(DOCS / "sitemap.xml").write_text("\n".join(sm) + "\n")
print("Собрано:", ", ".join(langs))
