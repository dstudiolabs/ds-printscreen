#!/usr/bin/env python3
"""Словари → бандл. tools/strings.py <папка программы> <Contents/Resources> <Info.plist>

Языки = файлы DStudioKit/i18n/<код>.json (их список нигде в коде не зашит). У программы — <программа>/i18n/<код>.json
с тем же набором языков. Проверяет и ОСТАНАВЛИВАЕТ сборку, если:
  · в каком-то языке нет ключа из en.json или есть лишний;
  · не совпадает число аргументов (%@, %1$@ …) или %% с английским;
  · в коде есть L("ключ"), которого нет в словарях;
  · в коде остался литерал с кириллицей (кроме строк с пометкой «i18n-ignore»).
Пишет <код>.lproj/Localizable.strings (основа + программа) и InfoPlist.strings (ключи plist.*),
в Info.plist — CFBundleLocalizations, CFBundleDevelopmentRegion=en и английские plist.* как базовые."""
import sys, os, json, re, glob, plistlib
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE)
from swiftstr import literals, CYR
ROOT = os.path.dirname(HERE)
app, res, info = sys.argv[1], sys.argv[2], sys.argv[3]
errs = []
ARG = re.compile(r'%(?:\d+\$)?@|%(?:\d+\$)?[dlf]')

def load(d):
    out = {}
    for p in sorted(glob.glob(os.path.join(d, '*.json'))):
        code = os.path.basename(p)[:-5]
        try: out[code] = json.load(open(p, encoding='utf-8'))
        except Exception as e: errs.append(f'{p}: не JSON ({e})')
    return out

def check(scope, dicts):
    en = dicts.get('en')
    if en is None: errs.append(f'{scope}: нет en.json'); return
    for code, d in dicts.items():
        miss = [k for k in en if k not in d]; extra = [k for k in d if k not in en]
        if miss: errs.append(f'{scope}/{code}.json: нет перевода для {len(miss)} ключей: {", ".join(miss[:6])}')
        if extra: errs.append(f'{scope}/{code}.json: лишние ключи: {", ".join(extra[:6])}')
        for k, v in d.items():
            if k in en and k != '_name':
                a, b = len(ARG.findall(en[k])), len(ARG.findall(v))
                if a != b or en[k].count('%%') != v.count('%%'):
                    errs.append(f'{scope}/{code}.json «{k}»: аргументов {b}, в en {a}')
                if not v.strip() and en[k].strip(): errs.append(f'{scope}/{code}.json «{k}»: пусто')

kit = load(os.path.join(ROOT, 'DStudioKit', 'i18n'))
own = load(os.path.join(app, 'i18n'))
check('DStudioKit/i18n', kit); check(os.path.basename(app) + '/i18n', own)
langs = sorted(kit)
for c in langs:
    if c not in own: errs.append(f'{os.path.basename(app)}/i18n/{c}.json: нет файла (язык есть в основе)')
for c in own:
    if c not in kit: errs.append(f'DStudioKit/i18n/{c}.json: нет файла (язык есть в программе)')

known = set(kit.get('en', {})) | set(own.get('en', {}))
for f in glob.glob(os.path.join(ROOT, 'DStudioKit', 'Sources', '*.swift')) + glob.glob(os.path.join(app, 'Sources', '*.swift')):
    s = open(f, encoding='utf-8').read(); lines = s.split('\n')
    for m in re.finditer(r'\bL\("([^"\\]+)"', s):
        ls = s.rfind('\n', 0, m.start()) + 1
        if '//' in s[ls:m.start()]: continue      # в комментарии
        if m.group(1) not in known:
            errs.append(f'{os.path.relpath(f, ROOT)}:{s.count(chr(10), 0, m.start()) + 1}: L("{m.group(1)}") — нет в словарях')
    for a, b, raw, ln in literals(s):
        if CYR.search(raw) and 'i18n-ignore' not in lines[ln - 1]:
            errs.append(f'{os.path.relpath(f, ROOT)}:{ln}: строка интерфейса текстом в коде: {raw[:60]}')

if errs:
    print('Словари: ОШИБКИ —', len(errs)); [print('  ✗', e) for e in errs[:60]]; sys.exit(1)

def esc(v): return v.replace('\\', '\\\\').replace('"', '\\"').replace('\n', '\\n')
for c in langs:
    d = os.path.join(res, f'{c}.lproj'); os.makedirs(d, exist_ok=True)
    merged = {**kit[c], **own[c]}
    with open(os.path.join(d, 'Localizable.strings'), 'w', encoding='utf-8') as fh:
        for k in sorted(merged):
            if not k.startswith('plist.'): fh.write(f'"{esc(k)}" = "{esc(merged[k])}";\n')
    with open(os.path.join(d, 'InfoPlist.strings'), 'w', encoding='utf-8') as fh:
        for k in sorted(merged):
            if k.startswith('plist.'): fh.write(f'"{esc(k[6:])}" = "{esc(merged[k])}";\n')
pl = plistlib.load(open(info, 'rb'))
pl['CFBundleLocalizations'] = langs; pl['CFBundleDevelopmentRegion'] = 'en'
for k, v in own.get('en', {}).items():
    if k.startswith('plist.') and k != 'plist.CFBundleDisplayName': pl[k[6:]] = v
plistlib.dump(pl, open(info, 'wb'))
print(f'Словари: {len(langs)} языков ({" ".join(langs)}), ключей {len(known)} — всё переведено')
