"""Токенайзер строковых литералов Swift: находит "…" (с интерполяцией \( … ), вложенными строками) и пропускает комментарии.
Возвращает (start, end, raw_inner, line) для литералов верхнего уровня."""
import re
CYR = re.compile(r'[А-Яа-яЁёІіЇїЄєҐґ]')

def literals(src):
    out = []; i = 0; n = len(src); line = 1
    def skip_string(i):
        # i at opening quote; returns index after closing quote
        if src.startswith('"""', i):
            j = src.index('"""', i + 3)
            return j + 3
        j = i + 1
        while j < n:
            c = src[j]
            if c == '\\':
                if src[j+1] == '(':
                    j = skip_interp(j + 2); continue
                j += 2; continue
            if c == '"': return j + 1
            if c == '\n': raise ValueError('newline in string at %d' % j)
            j += 1
        raise ValueError('eof')
    def skip_interp(j):
        depth = 1
        while depth:
            c = src[j]
            if c == '"': j = skip_string(j); continue
            if c == '(': depth += 1
            elif c == ')': depth -= 1
            j += 1
        return j
    while i < n:
        c = src[i]
        if c == '\n': line += 1; i += 1; continue
        if src.startswith('//', i):
            i = src.index('\n', i); continue
        if src.startswith('/*', i):
            j = src.index('*/', i); line += src.count('\n', i, j); i = j + 2; continue
        if c == '"':
            j = skip_string(i)
            out.append((i, j, src[i:j], line)); line += src.count('\n', i, j); i = j; continue
        i += 1
    return out
