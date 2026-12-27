#!/usr/bin/env python3

import argparse
import fcntl
import gc
import json
import os
import re
import socket
import subprocess
import sys
import time
import unicodedata

RUNTIME_DIR = os.path.join(os.environ.get('XDG_RUNTIME_DIR') or '/tmp', 'quickshell')
LOCK_PATH = os.path.join(RUNTIME_DIR, 'ocr-daemon.lock')
SOCK_PATH = os.path.join(RUNTIME_DIR, 'ocr-daemon.sock')
DEFAULT_IDLE_TIMEOUT = float(os.environ.get('OCR_IDLE_TIMEOUT', '120'))
DEFAULT_LANG = 'ru,en'
DEFAULT_LANGS = ('ru', 'en')
OPENVINO_CACHE_DIR = os.path.join(
    os.environ.get('XDG_CACHE_HOME') or os.path.expanduser('~/.cache'),
    'quickshell',
    'openvino-cache',
)
_OV_CHECKED = False
_HAS_OPENVINO = False
_OV_CORE = None

_EU_DIACRITICS = {
    'de': 'äöüßÄÖÜ',
    'fr': 'àâæçéèêëîïôœùûüÿÀÂÆÇÉÈÊËÎÏÔŒÙÛÜŸ',
    'es': 'áéíóúüñÁÉÍÓÚÜÑ¿¡',
    'it': 'àèéìíîòóùúÀÈÉÌÍÎÒÓÙÚ',
    'pt': 'àáâãçéêíóôõúÀÁÂÃÇÉÊÍÓÔÕÚ',
    'pl': 'ąćęłńóśźżĄĆĘŁŃÓŚŹŻ',
    'tr': 'çğıİöşüÇĞIİÖŞÜ',
    'cs': 'áčďéěíĺľňóôŕřšťúůýžÁČĎÉĚÍĹĽŇÓÔŔŘŠŤÚŮÝŽ',
}
_EU_KEYS = frozenset(_EU_DIACRITICS)
_UK_EXTRA_CYR = frozenset('ІіЇїЄєҐґ')
_BE_EXTRA_CYR = frozenset('ІіЎў')

_TOKEN_TO_LANGS = {
    'ru': ('ru',),
    'ru_en': ('ru', 'en'),
    'uk': ('uk',),
    'be': ('be',),
    'eslav': ('ru', 'uk', 'be', 'en'),
    'en': ('en',),
    'eng': ('en',),
    'cyr': ('cyrillic',),
    'cyrillic': ('cyrillic',),
    'latin': ('latin',),
    'eu': ('latin',),
    'vi': ('latin',),
    'de': ('de',),
    'fr': ('fr',),
    'es': ('es',),
    'it': ('it',),
    'pt': ('pt',),
    'pl': ('pl',),
    'tr': ('tr',),
    'cs': ('cs',),
    'sk': ('cs',),
    'ch': ('zh',),
    'zh': ('zh',),
    'zh_cn': ('zh',),
    'zh_tw': ('zh',),
    'chinese_cht': ('zh',),
    'ja': ('ja',),
    'jp': ('ja',),
    'japan': ('ja',),
    'ko': ('ko',),
    'korean': ('ko',),
    'el': ('el',),
    'gr': ('el',),
    'greek': ('el',),
    'ar': ('ar',),
    'arabic': ('ar',),
    'hi': ('hi',),
    'devanagari': ('hi',),
    'th': ('th',),
    'thai': ('th',),
}

_HEX_PREFIX_RE = re.compile(r'\b[0ОO][хxXХ](?=[0-9a-fA-F]+\b)')
_DIM_X_RE = re.compile(r'(?<=\d)[хХ](?=\d)')
_CYR_THREE_RE = re.compile(r'(?<=[а-яё])3(?=[а-яё]|\b)|(?<=\b)3(?=[а-яё]{2,})')

_AUTO_CYR_ANCHOR_RE = re.compile(r'[бвгджзйлмпфцчшщъыьэюяёБГДЖЗИЙЛПУФЦЧШЩЪЫЬЭЮЯЁЇїЄєҐґЎў]')
_AUTO_CJK_RE = re.compile(r'[\u3040-\u30ff\u3400-\u9fff\uf900-\ufaff]')
_AUTO_LAT_DIACRITIC_RE = re.compile(r'[À-ÖØ-öø-žİŞĞışğ]')
_AUTO_HANGUL_RE = re.compile(r'[\uac00-\ud7af\u1100-\u11ff\u3130-\u318f]')
_AUTO_ARABIC_RE = re.compile(r'[\u0600-\u06ff\u0750-\u077f\u08a0-\u08ff]')
_AUTO_DEVANAGARI_RE = re.compile(r'[\u0900-\u097f]')
_AUTO_THAI_RE = re.compile(r'[\u0e00-\u0e7f]')
_NO_SPACE_CHAR_RE = re.compile(r'[\u0e00-\u0e7f\u3000-\u9fff\uf900-\ufaff]')

_RU_ANCHOR_CHARS = frozenset('бджзйлмфцчшщъыьэюяёБГДЖЗИЙЛПУФЦЧШЩЪЫЬЭЮЯЁ')
_ESLAV_EXTRA = frozenset('ІіЇїЄєҐґЎў')
_ESLAV_EXTRA_ANCHORS = frozenset('ЇїЄєҐґЎў')
_LAT_ANCHOR_CHARS = frozenset('dfghijlmnqstuvwDFGIJLNQRSUVWZ')
_PURE_TWIN_CHARS = frozenset('ABCEHKMOPTXacekopxyАВСЕНКМОРТХасекорхуІі')
_RU_SHORT_WORDS = frozenset(('к', 'с', 'о', 'а', 'у', 'в', 'по', 'ко', 'со', 'то', 'но', 'не', 'на'))
_ESLAV_SHORT_WORDS = _RU_SHORT_WORDS | frozenset(('і', 'з', 'за', 'та', 'чи'))
_GREEK_TWINS = frozenset('ABEZHIKMNOPTYXiovkΑΒΕΖΗΙΚΜΝΟΡΤΥΧοικν')
_GREEK_SHORT_WORDS = frozenset(('ο', 'η', 'το', 'τα', 'εν', 'εκ', 'κ'))
_FAST_EN_SKIP_RE = re.compile(
    r'\b(?:the|and|for|with|from|that|this|are|not|you|your|can|will|all|new|use|open|close|save|cancel|delete|edit|copy|paste|search|settings|system|view|window|screen|file|help|back|next|done|apply|reset|enable|disable|show|hide|select|change|changes|update|install|error|warning|info|loading|please|click|press|here|more|less|default|auto|custom|language|region|mode|color|size|width|height|volume|network|battery|benchmark|finished|exited|code|ran|class|university|issue|fix|live|wallpaper|blur|personal|skills|rules|free|alternatives|optimization|meaning|touchpad)\b',
    re.IGNORECASE,
)
_SUSPICIOUS_GERMAN_B_RE = re.compile(r'[a-z]B[a-z]')
_ICON_SYMBOLS = frozenset('×÷≈©®™←→↑↓•·')


def _parse_lang_spec(raw_lang):
    if not raw_lang:
        langs = frozenset(DEFAULT_LANGS)
        return ','.join(sorted(langs)), False, langs
    normalized = str(raw_lang).strip().lower().replace('-', '_')
    if not normalized:
        langs = frozenset(DEFAULT_LANGS)
        return ','.join(sorted(langs)), False, langs
    parts = [p.strip() for p in re.split(r'[,+]+', normalized) if p.strip()]
    if not parts:
        langs = frozenset(DEFAULT_LANGS)
        return ','.join(sorted(langs)), False, langs
    if any(p == 'auto_screen' for p in parts):
        dedicated_extras = set()
        for p in parts:
            if p in ('auto_screen', 'auto', 'multi'):
                continue
            mapped = _TOKEN_TO_LANGS.get(p)
            if mapped:
                for code in mapped:
                    if code in ('ko', 'el', 'ar', 'hi', 'th'):
                        dedicated_extras.add(code)
        extras_key = ','.join(sorted(dedicated_extras))
        canon = f'auto_screen,{extras_key}' if extras_key else 'auto_screen'
        return canon, True, frozenset(('_auto_screen',)) | frozenset(dedicated_extras)
    if any(p in ('auto', 'multi') for p in parts):
        return 'auto', True, frozenset()
    collected = set()
    for p in parts:
        mapped = _TOKEN_TO_LANGS.get(p)
        if mapped:
            collected.update(mapped)
    if not collected:
        collected = set(DEFAULT_LANGS)
    langs = frozenset(collected)
    return ','.join(sorted(langs)), False, langs


def _installed_rapidocr_models_dir():
    try:
        import rapidocr
        return os.path.join(os.path.dirname(rapidocr.__file__), 'models')
    except Exception:
        return ''


def _compile_specs(is_auto, lang_set):
    if is_auto:
        specs = [
            {
                'family': 'eslav',
                'ver': 'v5',
                'model': 'mobile',
                'rec_lang': 'eslav',
                'mode': 'dual_script',
                'kind': 'eslav',
                'extra_cyr': _ESLAV_EXTRA,
                'mask_spec': None,
                'cyr_post': True,
                'anchor_kinds': frozenset(('cyr',)),
            },
            {
                'family': 'v6',
                'ver': 'v6',
                'model': 'small',
                'rec_lang': 'en',
                'mode': 'none',
                'kind': 'none',
                'extra_cyr': frozenset(),
                'mask_spec': None,
                'cyr_post': False,
                'anchor_kinds': frozenset(('cjk', 'lat_diacritic')),
            },
        ]
        if '_auto_screen' in lang_set:
            models_dir = _installed_rapidocr_models_dir()
            optional_dedicated = (
                ('ko', 'korean', 'korean_PP-OCRv5_rec_mobile.onnx', 'none', 'none', None, frozenset(('hangul',))),
                ('el', 'el', 'el_PP-OCRv5_rec_mobile.onnx', 'dual_script', 'greek', None, frozenset(('greek',))),
                ('ar', 'arabic', 'arabic_PP-OCRv5_rec_mobile.onnx', 'none', 'none', None, frozenset(('arabic',))),
                ('hi', 'devanagari', 'devanagari_PP-OCRv5_rec_mobile.onnx', 'none', 'none', None, frozenset(('devanagari',))),
                ('th', 'th', 'th_PP-OCRv5_rec_mobile.onnx', 'none', 'none', None, frozenset(('thai',))),
            )
            for code, rec_lang, onnx_name, mode, kind, mask_spec, anchors in optional_dedicated:
                if (code in lang_set) or (models_dir and os.path.isfile(os.path.join(models_dir, onnx_name))):
                    specs.append({
                        'family': code,
                        'ver': 'v5',
                        'model': 'mobile',
                        'rec_lang': rec_lang,
                        'mode': mode,
                        'kind': kind,
                        'extra_cyr': frozenset(),
                        'mask_spec': mask_spec,
                        'cyr_post': False,
                        'anchor_kinds': anchors,
                        'low_conf_only': True,
                    })
        return specs

    specs = []
    has_latin = bool(lang_set & ({'en', 'latin'} | _EU_KEYS))

    if lang_set & {'ru', 'uk', 'be', 'cyrillic'}:
        if 'cyrillic' in lang_set:
            if has_latin:
                mode, kind, mask_spec = 'dual_script', 'cyrillic', None
            else:
                mode, kind, mask_spec = 'vocab_mask', 'none', {'cyr_all': True}
            specs.append({
                'family': 'cyrillic',
                'ver': 'v5',
                'model': 'mobile',
                'rec_lang': 'cyrillic',
                'mode': mode,
                'kind': kind,
                'extra_cyr': frozenset(),
                'mask_spec': mask_spec,
                'cyr_post': True,
                'anchor_kinds': frozenset(('cyr',)),
            })
        else:
            extra_cyr = set()
            if 'uk' in lang_set:
                extra_cyr.update(_UK_EXTRA_CYR)
            if 'be' in lang_set:
                extra_cyr.update(_BE_EXTRA_CYR)
            extra_cyr = frozenset(extra_cyr)
            if has_latin:
                mode = 'dual_script'
                kind = 'ru_en' if not extra_cyr else 'eslav'
                mask_spec = None
            else:
                mode = 'vocab_mask'
                kind = 'none'
                mask_spec = {'cyr_chars': True, 'extra_chars': extra_cyr}
            specs.append({
                'family': 'eslav',
                'ver': 'v5',
                'model': 'mobile',
                'rec_lang': 'eslav',
                'mode': mode,
                'kind': kind,
                'extra_cyr': extra_cyr,
                'mask_spec': mask_spec,
                'cyr_post': True,
                'anchor_kinds': frozenset(('cyr',)),
            })

    if lang_set & ({'latin', 'zh', 'ja'} | _EU_KEYS):
        latin_all = 'latin' in lang_set
        extra_chars = set()
        for code in lang_set & _EU_KEYS:
            extra_chars.update(_EU_DIACRITICS[code])
        cjk = bool(lang_set & {'zh', 'ja'})
        kana = 'ja' in lang_set
        anchors = set()
        if cjk or kana:
            anchors.add('cjk')
        if latin_all or extra_chars:
            anchors.add('lat_diacritic')
        specs.append({
            'family': 'v6',
            'ver': 'v6',
            'model': 'small',
            'rec_lang': 'en',
            'mode': 'vocab_mask',
            'kind': 'none',
            'extra_cyr': frozenset(),
            'mask_spec': {
                'ascii_alpha': True,
                'latin_all': latin_all,
                'extra_chars': frozenset(extra_chars),
                'cjk': cjk,
                'kana': kana,
            },
            'cyr_post': False,
            'anchor_kinds': frozenset(anchors),
        })

    dedicated = (
        ('ko', 'korean', 'none', 'none', None, frozenset(('hangul',))),
        ('el', 'el', 'dual_script' if has_latin else 'vocab_mask', 'greek' if has_latin else 'none', None if has_latin else {'greek_all': True}, frozenset(('greek',))),
        ('ar', 'arabic', 'none', 'none', None, frozenset(('arabic',))),
        ('hi', 'devanagari', 'none', 'none', None, frozenset(('devanagari',))),
        ('th', 'th', 'none', 'none', None, frozenset(('thai',))),
    )
    for code, rec_lang, mode, kind, mask_spec, anchors in dedicated:
        if code in lang_set:
            specs.append({
                'family': code,
                'ver': 'v5',
                'model': 'mobile',
                'rec_lang': rec_lang,
                'mode': mode,
                'kind': kind,
                'extra_cyr': frozenset(),
                'mask_spec': mask_spec,
                'cyr_post': False,
                'anchor_kinds': anchors,
            })

    if not specs:
        specs.append({
            'family': 'en',
            'ver': 'v5',
            'model': 'mobile',
            'rec_lang': 'en',
            'mode': 'none',
            'kind': 'none',
            'extra_cyr': frozenset(),
            'mask_spec': None,
            'cyr_post': False,
            'anchor_kinds': frozenset(),
        })

    return specs


def _postprocess_text(text, cyr_post=False):
    if not text:
        return text
    if cyr_post:
        text = _HEX_PREFIX_RE.sub('0x', text)
        text = _DIM_X_RE.sub('x', text)
        text = _CYR_THREE_RE.sub('з', text)
    return text


def _parse_crop(crop_str):
    parts = [p.strip() for p in crop_str.split(',')]
    if len(parts) != 4:
        raise ValueError(f'Invalid --crop format: {crop_str!r} (expected x,y,w,h)')
    x, y, w, h = (int(round(float(p))) for p in parts)
    return x, y, w, h


def _join_line_chunks(prev_text, curr_text, gap, line_h):
    if gap > 2.5 * line_h:
        return '    '
    if (
        gap < 0.8 * line_h
        and prev_text
        and curr_text
        and _NO_SPACE_CHAR_RE.match(prev_text[-1])
        and _NO_SPACE_CHAR_RE.match(curr_text[0])
    ):
        return ''
    return ' '


def _format_ocr_output(boxes, txts, np_module, cyr_post=False, cyr_post_flags=None):
    if not txts:
        return ''

    if cyr_post_flags is None or len(cyr_post_flags) != len(txts):
        flags = [cyr_post] * len(txts)
    else:
        flags = cyr_post_flags

    if boxes is None or len(boxes) != len(txts):
        cleaned = [_postprocess_text(str(t).strip(), cyr_post=fl) for t, fl in zip(txts, flags) if str(t).strip()]
        return '\n'.join(c for c in cleaned if c)

    items = []
    for box, txt, fl in zip(boxes, txts, flags):
        text = _postprocess_text(str(txt).strip(), cyr_post=fl)
        if not text:
            continue
        arr = np_module.asarray(box, dtype=np_module.float32)
        if arr.ndim != 2 or arr.shape[0] < 4:
            continue
        x0 = float(np_module.min(arr[:, 0]))
        y0 = float(np_module.min(arr[:, 1]))
        x1 = float(np_module.max(arr[:, 0]))
        y1 = float(np_module.max(arr[:, 1]))
        h = max(1.0, y1 - y0)
        yc = 0.5 * (y0 + y1)
        items.append({
            'x0': x0,
            'y0': y0,
            'x1': x1,
            'y1': y1,
            'h': h,
            'yc': yc,
            'text': text,
        })

    if not items:
        return ''

    items.sort(key=lambda it: (it['yc'], it['x0']))

    # Group boxes into visual lines
    lines = []
    for item in items:
        placed = False
        for line in reversed(lines):
            overlap = min(item['y1'], line['y1']) - max(item['y0'], line['y0'])
            if overlap > 0.38 * min(item['h'], line['h']) or abs(item['yc'] - line['yc']) <= 0.5 * line['h']:
                line['items'].append(item)
                n = len(line['items'])
                line['y0'] = min(line['y0'], item['y0'])
                line['y1'] = max(line['y1'], item['y1'])
                line['yc'] = (line['yc'] * (n - 1) + item['yc']) / n
                line['h'] = max(1.0, sum(b['h'] for b in line['items']) / n)
                placed = True
                break
        if not placed:
            lines.append({
                'items': [item],
                'y0': item['y0'],
                'y1': item['y1'],
                'yc': item['yc'],
                'h': item['h'],
            })

    lines.sort(key=lambda ln: ln['yc'])

    out_parts = []
    prev_line = None
    for line in lines:
        line['items'].sort(key=lambda it: it['x0'])
        line_h = line['h']
        row_chunks = [line['items'][0]['text']]
        prev_item = line['items'][0]
        for curr_item in line['items'][1:]:
            gap = curr_item['x0'] - prev_item['x1']
            row_chunks.append(_join_line_chunks(prev_item['text'], curr_item['text'], gap, line_h))
            row_chunks.append(curr_item['text'])
            prev_item = curr_item
        line_text = ''.join(row_chunks)

        if prev_line is not None:
            v_gap = line['y0'] - prev_line['y1']
            if v_gap > 0.85 * min(prev_line['h'], line_h):
                out_parts.append('\n\n')
            else:
                out_parts.append('\n')
        out_parts.append(line_text)
        prev_line = line

    return ''.join(out_parts)


def _is_cjk_ideograph(ch):
    code = ord(ch)
    return (0x3400 <= code <= 0x4DBF) or (0x4E00 <= code <= 0x9FFF) or (0xF900 <= code <= 0xFAFF)


def _is_japanese_kana(ch):
    code = ord(ch)
    return (0x3040 <= code <= 0x30FF) or (0x31F0 <= code <= 0x31FF) or (0xFF65 <= code <= 0xFF9F)


def _attach_vocab_mask(text_rec, np, mask_spec):
    char_list = text_rec.postprocess_op.character
    vocab_size = len(char_list)
    allowed_mask = np.zeros(vocab_size, dtype=bool)
    allowed_mask[0] = True  # CTC blank

    ascii_alpha = bool(mask_spec.get('ascii_alpha', False))
    latin_all = bool(mask_spec.get('latin_all', False))
    extra_chars = mask_spec.get('extra_chars') or frozenset()
    cyr_all = bool(mask_spec.get('cyr_all', False))
    cyr_chars = bool(mask_spec.get('cyr_chars', False))
    cjk = bool(mask_spec.get('cjk', False))
    kana = bool(mask_spec.get('kana', False))
    greek_all = bool(mask_spec.get('greek_all', False))

    for idx, ch in enumerate(char_list):
        if idx == 0 or not ch:
            continue
        if len(ch) == 1:
            code = ord(ch)
            if not ch.isalpha():
                if code < 0x3000 or cjk or kana:
                    allowed_mask[idx] = True
                continue
            if ascii_alpha and (('A' <= ch <= 'Z') or ('a' <= ch <= 'z')):
                allowed_mask[idx] = True
            elif latin_all and unicodedata.name(ch, '').startswith('LATIN'):
                allowed_mask[idx] = True
            elif extra_chars and ch in extra_chars:
                allowed_mask[idx] = True
            elif cyr_all and unicodedata.name(ch, '').startswith('CYRILLIC'):
                allowed_mask[idx] = True
            elif cyr_chars and (('А' <= ch <= 'я') or ch in ('Ё', 'ё')):
                allowed_mask[idx] = True
            elif cjk and _is_cjk_ideograph(ch):
                allowed_mask[idx] = True
            elif kana and _is_japanese_kana(ch):
                allowed_mask[idx] = True
            elif greek_all and unicodedata.name(ch, '').startswith('GREEK'):
                allowed_mask[idx] = True
        elif not any(c.isalpha() for c in ch):
            allowed_mask[idx] = True

    allowed_map = np.where(allowed_mask)[0]
    orig_session = text_rec.session

    def _masked_infer_argmax(batch):
        preds = orig_session(batch)
        sub = preds[:, :, allowed_mask]
        sub_idx = sub.argmax(axis=-1)
        sub_prob = np.take_along_axis(sub, sub_idx[..., None], axis=-1)[..., 0]
        return allowed_map[sub_idx], sub_prob

    text_rec.session.infer_argmax = _masked_infer_argmax
    return True


def _attach_dual_script_decoder(text_rec, np, mask_kind, extra_cyr=frozenset()):
    char_list = text_rec.postprocess_op.character
    vocab_size = len(char_list)

    lat_alpha_mask = np.zeros(vocab_size, dtype=bool)
    lat_alpha_mask[0] = True
    pri_alpha_mask = np.zeros(vocab_size, dtype=bool)
    pri_alpha_mask[0] = True
    is_alpha_tok = np.zeros(vocab_size, dtype=bool)
    is_pri_anchor = np.zeros(vocab_size, dtype=bool)
    is_lat_anchor = np.zeros(vocab_size, dtype=bool)
    is_pure_twin = np.zeros(vocab_size, dtype=bool)

    if mask_kind == 'ru_en':
        twins = _PURE_TWIN_CHARS
        short_words = _RU_SHORT_WORDS
        for idx, ch in enumerate(char_list):
            if idx == 0 or len(ch) != 1:
                continue
            uname = unicodedata.name(ch, '')
            if ch in twins:
                is_pure_twin[idx] = True
            if ('A' <= ch <= 'Z') or ('a' <= ch <= 'z'):
                lat_alpha_mask[idx] = True
                is_alpha_tok[idx] = True
                if ch in _LAT_ANCHOR_CHARS:
                    is_lat_anchor[idx] = True
            elif ('А' <= ch <= 'я') or ch in ('Ё', 'ё'):
                pri_alpha_mask[idx] = True
                is_alpha_tok[idx] = True
                if ch in _RU_ANCHOR_CHARS:
                    is_pri_anchor[idx] = True
            elif uname.startswith('LATIN') or uname.startswith('CYRILLIC'):
                is_alpha_tok[idx] = True
    elif mask_kind == 'eslav':
        twins = _PURE_TWIN_CHARS
        short_words = _ESLAV_SHORT_WORDS
        eslav_extra = extra_cyr if extra_cyr else _ESLAV_EXTRA
        eslav_anchors = _RU_ANCHOR_CHARS | (eslav_extra - frozenset('Іі'))
        eslav_lat_anchors = (_LAT_ANCHOR_CHARS - frozenset('Ii')) if ('І' in eslav_extra or 'і' in eslav_extra) else _LAT_ANCHOR_CHARS
        for idx, ch in enumerate(char_list):
            if idx == 0 or len(ch) != 1:
                continue
            uname = unicodedata.name(ch, '')
            if ch in twins:
                is_pure_twin[idx] = True
            if ('A' <= ch <= 'Z') or ('a' <= ch <= 'z'):
                lat_alpha_mask[idx] = True
                is_alpha_tok[idx] = True
                if ch in eslav_lat_anchors:
                    is_lat_anchor[idx] = True
            elif ('А' <= ch <= 'я') or ch in ('Ё', 'ё') or ch in eslav_extra:
                pri_alpha_mask[idx] = True
                is_alpha_tok[idx] = True
                if ch in eslav_anchors:
                    is_pri_anchor[idx] = True
            elif uname.startswith('LATIN') or uname.startswith('CYRILLIC'):
                is_alpha_tok[idx] = True
    elif mask_kind == 'cyrillic':
        twins = _PURE_TWIN_CHARS | frozenset('ЈјЅѕ')
        short_words = _ESLAV_SHORT_WORDS
        cyr_non_anchors = twins | frozenset('вгинпктВГНП')
        for idx, ch in enumerate(char_list):
            if idx == 0 or len(ch) != 1:
                continue
            uname = unicodedata.name(ch, '')
            if ch in twins:
                is_pure_twin[idx] = True
            if ('A' <= ch <= 'Z') or ('a' <= ch <= 'z'):
                lat_alpha_mask[idx] = True
                is_alpha_tok[idx] = True
                if ch in _LAT_ANCHOR_CHARS:
                    is_lat_anchor[idx] = True
            elif uname.startswith('CYRILLIC'):
                pri_alpha_mask[idx] = True
                is_alpha_tok[idx] = True
                if ch not in cyr_non_anchors:
                    is_pri_anchor[idx] = True
            elif uname.startswith('LATIN'):
                is_alpha_tok[idx] = True
    elif mask_kind == 'greek':
        twins = _GREEK_TWINS
        short_words = _GREEK_SHORT_WORDS
        for idx, ch in enumerate(char_list):
            if idx == 0 or len(ch) != 1:
                continue
            uname = unicodedata.name(ch, '')
            if ch in twins:
                is_pure_twin[idx] = True
            if ('A' <= ch <= 'Z') or ('a' <= ch <= 'z'):
                lat_alpha_mask[idx] = True
                is_alpha_tok[idx] = True
                if ch not in twins:
                    is_lat_anchor[idx] = True
            elif uname.startswith('GREEK'):
                pri_alpha_mask[idx] = True
                is_alpha_tok[idx] = True
                if ch not in twins:
                    is_pri_anchor[idx] = True
            elif uname.startswith('LATIN'):
                is_alpha_tok[idx] = True
    else:
        return False

    lat_map = np.where(lat_alpha_mask)[0]
    pri_map = np.where(pri_alpha_mask)[0]
    if len(lat_map) <= 1 or len(pri_map) <= 1:
        return False

    def _ctc_collapse(indices, probs):
        out_chars = []
        confs = []
        prev = -1
        for idx, pr in zip(indices, probs):
            idx = int(idx)
            if idx != 0 and idx != prev:
                out_chars.append(char_list[idx])
                confs.append(float(pr))
            prev = idx
        return ''.join(out_chars), (float(np.mean(confs)) if confs else 0.0)

    def _dual_script_decode_batch(preds_3d):
        results = []
        for b in range(preds_3d.shape[0]):
            probs = preds_3d[b]
            steps = probs.shape[0]
            top_idx = probs.argmax(axis=1)
            top_prob = probs[np.arange(steps), top_idx]

            p_lat = probs[:, lat_alpha_mask]
            lat_sub = p_lat.argmax(axis=1)
            lat_idx = lat_map[lat_sub]
            lat_prob = p_lat[np.arange(steps), lat_sub]

            p_pri = probs[:, pri_alpha_mask]
            pri_sub = p_pri.argmax(axis=1)
            pri_idx = pri_map[pri_sub]
            pri_prob = p_pri[np.arange(steps), pri_sub]

            segments = []
            t = 0
            while t < steps:
                if not is_alpha_tok[top_idx[t]]:
                    t_start = t
                    while t < steps and not is_alpha_tok[top_idx[t]]:
                        t += 1
                    segments.append(('sep', t_start, t))
                else:
                    t_start = t
                    last_alpha_t = t
                    while t < steps:
                        tok = top_idx[t]
                        if is_alpha_tok[tok]:
                            last_alpha_t = t
                            t += 1
                        elif tok == 0:
                            t += 1
                        else:
                            break
                    segments.append(('word', t_start, last_alpha_t + 1))
                    if last_alpha_t + 1 < t:
                        segments.append(('sep', last_alpha_t + 1, t))

            word_infos = []
            for seg_i, seg in enumerate(segments):
                if seg[0] != 'word':
                    continue
                t0, t1 = seg[1], seg[2]
                sl_top = top_idx[t0:t1]
                sl_prob = top_prob[t0:t1]
                pri_anc = float(np.sum(sl_prob[is_pri_anchor[sl_top] & (sl_prob >= 0.45)]))
                lat_anc = float(np.sum(sl_prob[is_lat_anchor[sl_top] & (sl_prob >= 0.45)]))

                non_blank_top = sl_top[sl_top != 0]
                all_twins = bool(len(non_blank_top) > 0 and np.all(is_pure_twin[non_blank_top]))

                active = (sl_top != 0) | (pri_idx[t0:t1] != 0) | (lat_idx[t0:t1] != 0)
                lp_pri = float(np.sum(np.log(np.maximum(pri_prob[t0:t1][active], 1e-5))))
                lp_lat = float(np.sum(np.log(np.maximum(lat_prob[t0:t1][active], 1e-5))))
                delta = lp_pri - lp_lat
                s_pri, _ = _ctc_collapse(pri_idx[t0:t1], pri_prob[t0:t1])
                s_lat, _ = _ctc_collapse(lat_idx[t0:t1], lat_prob[t0:t1])

                prev_sep_txt = ''
                if seg_i > 0 and segments[seg_i - 1][0] == 'sep':
                    st0, st1 = segments[seg_i - 1][1], segments[seg_i - 1][2]
                    prev_sep_txt, _ = _ctc_collapse(top_idx[st0:st1], top_prob[st0:st1])
                next_sep_txt = ''
                if seg_i + 1 < len(segments) and segments[seg_i + 1][0] == 'sep':
                    st0, st1 = segments[seg_i + 1][1], segments[seg_i + 1][2]
                    next_sep_txt, _ = _ctc_collapse(top_idx[st0:st1], top_prob[st0:st1])

                if pri_anc > 0 and lat_anc == 0:
                    anchor_dir = 1
                elif lat_anc > 0 and pri_anc == 0:
                    anchor_dir = -1
                elif pri_anc > 0 and lat_anc > 0:
                    anchor_dir = 1 if pri_anc >= lat_anc else -1
                elif not all_twins and abs(delta) >= 4.0:
                    anchor_dir = 1 if delta > 0 else -1
                else:
                    anchor_dir = 0

                word_infos.append({
                    't0': t0,
                    't1': t1,
                    'anchor_dir': anchor_dir,
                    'delta': delta,
                    's_pri': s_pri,
                    's_lat': s_lat,
                    'prev_sep': prev_sep_txt,
                    'next_sep': next_sep_txt,
                })

            line_pri_votes = sum(1 for w in word_infos if w['anchor_dir'] > 0)
            line_lat_votes = sum(1 for w in word_infos if w['anchor_dir'] < 0)

            chosen_idx = top_idx.copy()
            chosen_prob = top_prob.copy()
            num_words = len(word_infos)
            for wi, w in enumerate(word_infos):
                t0, t1 = w['t0'], w['t1']
                if w['anchor_dir'] != 0:
                    use_pri = w['anchor_dir'] > 0
                else:
                    prev_dir = word_infos[wi - 1]['anchor_dir'] if wi > 0 else 0
                    next_dir = word_infos[wi + 1]['anchor_dir'] if wi + 1 < num_words else 0
                    psep = w['prev_sep']
                    nsep = w['next_sep']
                    s_lat_low = w['s_lat'].lower()
                    is_cli_flag = (
                        psep.lstrip().startswith('-')
                        and len(w['s_lat']) <= 3
                        and (prev_dir < 0 or (prev_dir == 0 and wi > 1 and word_infos[wi - 2]['anchor_dir'] < 0))
                    )
                    if is_cli_flag:
                        use_pri = False
                    elif s_lat_low == 'x' and psep and psep[-1].isdigit() and nsep and nsep[0].isdigit():
                        use_pri = False
                    elif s_lat_low == 'ox' and nsep and nsep[0] in '0123456789abcdefABCDEF':
                        use_pri = False
                    elif len(w['s_pri']) <= 2 and w['s_pri'].lower() in short_words and (
                        prev_dir > 0 or next_dir > 0 or line_pri_votes > line_lat_votes
                    ):
                        use_pri = True
                    elif len(w['s_lat']) >= 3 and abs(w['delta']) >= 2.0:
                        use_pri = w['delta'] > 0
                    elif prev_dir > 0 and next_dir >= 0:
                        use_pri = True
                    elif next_dir > 0 and prev_dir >= 0:
                        use_pri = True
                    elif prev_dir < 0 and next_dir <= 0:
                        use_pri = False
                    elif next_dir < 0 and prev_dir <= 0:
                        use_pri = False
                    elif line_pri_votes != line_lat_votes:
                        use_pri = line_pri_votes > line_lat_votes
                    else:
                        use_pri = w['delta'] >= 0

                if use_pri:
                    chosen_idx[t0:t1] = pri_idx[t0:t1]
                    chosen_prob[t0:t1] = pri_prob[t0:t1]
                else:
                    chosen_idx[t0:t1] = lat_idx[t0:t1]
                    chosen_prob[t0:t1] = lat_prob[t0:t1]

            results.append(_ctc_collapse(chosen_idx, chosen_prob))
        return results

    orig_session = text_rec.session
    text_rec.session.infer_argmax = lambda batch: orig_session(batch)
    text_rec.postprocess_op = lambda preds, return_word_box=False, **kw: (
        _dual_script_decode_batch(preds),
        [None] * len(preds),
    )
    return True


def _attach_crop_enhancer(engine, cv2, np):
    orig_crop_regions = engine.crop_text_regions
    engine._last_line_crops = []

    def _padded_crop_regions(img, boxes):
        if boxes is not None and len(boxes) > 0:
            img_h, img_w = img.shape[:2]
            boxes = boxes.copy()
            for i in range(len(boxes)):
                b = boxes[i]
                bh = max(float(np.max(b[:, 1]) - np.min(b[:, 1])), 1.0)
                pad_x = max(3.0, bh * 0.16)
                b[0, 0] = max(0.0, b[0, 0] - pad_x)
                b[3, 0] = max(0.0, b[3, 0] - pad_x)
                b[1, 0] = min(float(img_w), b[1, 0] + pad_x)
                b[2, 0] = min(float(img_w), b[2, 0] + pad_x)
        crops = orig_crop_regions(img, boxes)
        out = []
        for c in crops:
            ch, cw = c.shape[:2]
            if 0 < ch < 44:
                nw = max(8, int(round(cw * (48.0 / ch))))
                c = cv2.resize(c, (nw, 48), interpolation=cv2.INTER_CUBIC)
            out.append(c)
        engine._last_line_crops = list(out)
        return out

    engine.crop_text_regions = _padded_crop_regions


def _ensure_no_spin_ort():
    try:
        import rapidocr.inference_engine.onnxruntime.main as _ort_main

        if not getattr(_ort_main.OrtInferSession, '_fqs_no_spin', False):
            _orig_init_opts = _ort_main.OrtInferSession._init_sess_opts

            @staticmethod
            def _no_spin_sess_opts(cfg):
                so = _orig_init_opts(cfg)
                so.add_session_config_entry('session.intra_op.allow_spinning', '0')
                so.add_session_config_entry('session.inter_op.allow_spinning', '0')
                return so

            _ort_main.OrtInferSession._init_sess_opts = _no_spin_sess_opts
            _ort_main.OrtInferSession._fqs_no_spin = True
    except Exception:
        pass


def _patch_recognizer_decoder(engine, np, spec):
    text_rec = getattr(engine, 'text_rec', None)
    if text_rec is None or getattr(text_rec, 'postprocess_op', None) is None:
        return
    if spec['mode'] == 'dual_script':
        _attach_dual_script_decoder(text_rec, np, spec['kind'], extra_cyr=spec.get('extra_cyr', frozenset()))
    elif spec['mode'] == 'vocab_mask' and spec.get('mask_spec'):
        _attach_vocab_mask(text_rec, np, spec['mask_spec'])


def _count_exclusive_anchors(txt, anchor_kinds):
    if not txt or not anchor_kinds:
        return 0
    total = 0
    if 'cyr' in anchor_kinds:
        total += len(_AUTO_CYR_ANCHOR_RE.findall(txt))
    if 'cjk' in anchor_kinds:
        total += len(_AUTO_CJK_RE.findall(txt))
    if 'lat_diacritic' in anchor_kinds:
        total += len(_AUTO_LAT_DIACRITIC_RE.findall(txt))
    if 'hangul' in anchor_kinds:
        total += len(_AUTO_HANGUL_RE.findall(txt))
    if 'greek' in anchor_kinds:
        total += sum(1 for c in txt if unicodedata.name(c, '').startswith('GREEK') and c not in _GREEK_TWINS)
    if 'arabic' in anchor_kinds:
        total += len(_AUTO_ARABIC_RE.findall(txt))
    if 'devanagari' in anchor_kinds:
        total += len(_AUTO_DEVANAGARI_RE.findall(txt))
    if 'thai' in anchor_kinds:
        total += len(_AUTO_THAI_RE.findall(txt))
    return total


def _pick_best_candidate(candidates):
    valid = [c for c in candidates if c['text']]
    if not valid:
        return {'text': '', 'score': 0.0, 'spec': candidates[0]['spec']}

    anchored = []
    for c in valid:
        ac = _count_exclusive_anchors(c['text'], c['spec']['anchor_kinds'])
        if ac > 0 and c['score'] >= 0.68:
            anchored.append((c['score'] + min(0.08, 0.02 * ac), ac, c))
    if anchored:
        anchored.sort(key=lambda item: (item[0], item[1]), reverse=True)
        return anchored[0][2]

    best = max(
        valid,
        key=lambda c: c['score'] + (0.03 if c['spec']['family'] == 'v6' else 0.0),
    )
    return best


def _is_line_confidently_resolved(cands, w=0, h=0):
    pri = cands[0] if cands else None
    v6 = next((c for c in cands if c['spec']['family'] == 'v6'), None)
    for c in cands:
        if c['text'] and c['score'] >= 0.80 and _count_exclusive_anchors(c['text'], frozenset(('cyr',))) >= 1:
            return True
    if pri and v6:
        pri_has_alpha = any(ch.isalpha() for ch in pri['text'])
        v6_has_alpha = any(ch.isalpha() for ch in v6['text'])
        if (
            pri_has_alpha
            and v6_has_alpha
            and min(pri['score'], v6['score']) >= 0.80
            and max(pri['score'], v6['score']) >= 0.90
        ):
            return True
        if (
            v6['score'] >= 0.93
            and sum(1 for ch in v6['text'] if ('A' <= ch <= 'Z') or ('a' <= ch <= 'z')) >= 2
            and any(('A' <= ch <= 'Z') or ('a' <= ch <= 'z') for ch in pri['text'])
        ):
            return True
    if v6 and v6['score'] >= 0.92 and _count_exclusive_anchors(v6['text'], frozenset(('cjk',))) >= 2:
        return True
    if pri and w > 0 and h > 0:
        if pri['text'] and w <= h * 2.2 and not any(ch.isalpha() for ch in pri['text']) and pri['score'] >= 0.78:
            return True
        if w <= h * 1.9 and h <= 56:
            best_c = max(cands, key=lambda c: c['score'])
            bt = best_c['text']
            if bt and len(bt) <= 2 and best_c['score'] >= 0.72 and (all(ord(ch) < 128 for ch in bt) or bt in _ICON_SYMBOLS):
                return True
        if w <= h * 1.35 and h <= 48 and max(c['score'] for c in cands) >= 0.45:
            return True
    return False


def _should_skip_secondary_v6(txt, score, w, h, primary_spec):
    if primary_spec['family'] not in ('eslav', 'cyrillic'):
        return False
    if not txt:
        return False
    if _count_exclusive_anchors(txt, frozenset(('cyr',))) >= 1 and score >= 0.84:
        return True
    has_alpha = any(ch.isalpha() for ch in txt)
    if not has_alpha and w <= h * 2.2 and score >= 0.80:
        return True
    if w <= h * 1.45 and h <= 50 and len(txt) <= 1 and score >= 0.70:
        return True
    if (
        has_alpha
        and all(ord(ch) < 128 for ch in txt)
        and score >= 0.96
        and not _SUSPICIOUS_GERMAN_B_RE.search(txt)
        and _FAST_EN_SKIP_RE.search(txt)
    ):
        return True
    return False


def _rec_width_aware(engine, crops_list, text_rec_input_cls):
    if not crops_list:
        return [], []
    if len(crops_list) == 1:
        r = engine.text_rec(text_rec_input_cls(img=crops_list, return_word_box=False))
        rt = list(getattr(r, 'txts', None) or [])
        rs = list(getattr(r, 'scores', None) or [])
        return [str(rt[0]).strip() if rt else ''], [float(rs[0]) if rs else 0.0]

    narrow_idx = [i for i, c in enumerate(crops_list) if c.shape[1] <= c.shape[0] * 10]
    wide_idx = [i for i, c in enumerate(crops_list) if c.shape[1] > c.shape[0] * 10]
    txts = [''] * len(crops_list)
    scores = [0.0] * len(crops_list)
    orig_batch = getattr(engine.text_rec, 'rec_batch_num', 4)
    try:
        if narrow_idx:
            engine.text_rec.rec_batch_num = 4
            r = engine.text_rec(text_rec_input_cls(img=[crops_list[i] for i in narrow_idx], return_word_box=False))
            rt = list(getattr(r, 'txts', None) or [])
            rs = list(getattr(r, 'scores', None) or [])
            for pos, orig in enumerate(narrow_idx):
                if pos < len(rt):
                    txts[orig] = str(rt[pos]).strip()
                if pos < len(rs):
                    scores[orig] = float(rs[pos])
        if wide_idx:
            engine.text_rec.rec_batch_num = 1
            r = engine.text_rec(text_rec_input_cls(img=[crops_list[i] for i in wide_idx], return_word_box=False))
            rt = list(getattr(r, 'txts', None) or [])
            rs = list(getattr(r, 'scores', None) or [])
            for pos, orig in enumerate(wide_idx):
                if pos < len(rt):
                    txts[orig] = str(rt[pos]).strip()
                if pos < len(rs):
                    scores[orig] = float(rs[pos])
    finally:
        engine.text_rec.rec_batch_num = orig_batch
    return txts, scores


def _setup_openvino():
    global _OV_CHECKED, _HAS_OPENVINO, _OV_CORE
    if _OV_CHECKED:
        return _HAS_OPENVINO
    _OV_CHECKED = True
    try:
        import openvino as ov
        import rapidocr.inference_engine.openvino.main as ov_main

        os.makedirs(OPENVINO_CACHE_DIR, mode=0o700, exist_ok=True)
        core = ov.Core()
        core.set_property({'CACHE_DIR': OPENVINO_CACHE_DIR})
        _OV_CORE = core
        if not getattr(ov_main, '_fqs_ov_patched', False):
            ov_main.Core = lambda: _OV_CORE
            ov_main._fqs_ov_patched = True
        _HAS_OPENVINO = True
    except Exception:
        _HAS_OPENVINO = False
    return _HAS_OPENVINO


def _create_bundle(raw_lang):
    import cv2
    import numpy as np
    from rapidocr import EngineType, ModelType, OCRVersion, RapidOCR

    canon_key, is_auto, lang_set = _parse_lang_spec(raw_lang)
    specs = _compile_specs(is_auto, lang_set)
    is_auto_screen = '_auto_screen' in lang_set
    use_ov = _setup_openvino()
    eng_type = EngineType.OPENVINO if use_ov else EngineType.ONNXRUNTIME
    ov_threads = min(10, max(4, (os.cpu_count() or 6) - 2)) if use_ov else 6

    cv2.setNumThreads(2)
    if not use_ov:
        # Disable ONNX Runtime busy-spin waiting (prevents 600% CPU burn for ~1s after every OCR pass)
        _ensure_no_spin_ort()

    def _build_engine(spec, with_det):
        rec_ver = OCRVersion.PPOCRV6 if spec['ver'] == 'v6' else OCRVersion.PPOCRV5
        rec_model = ModelType.SMALL if spec['model'] == 'small' else ModelType.MOBILE
        params = {
            'Global.use_det': with_det,
            'Global.use_cls': False,
            'Global.use_rec': True,
            'Global.log_level': 'error',
            'Rec.engine_type': eng_type,
            'Rec.ocr_version': rec_ver,
            'Rec.model_type': rec_model,
            'Rec.lang_type': spec['rec_lang'],
            'Rec.rec_batch_num': 8 if use_ov else 4,
        }
        if use_ov:
            params.update({
                'EngineConfig.openvino.performance_hint': 'LATENCY',
                'EngineConfig.openvino.num_streams': 1,
                'EngineConfig.openvino.inference_num_threads': ov_threads,
                'EngineConfig.openvino.inference_precision_hint': 'f32',
            })
        else:
            params.update({
                'EngineConfig.onnxruntime.intra_op_num_threads': 6,
                'EngineConfig.onnxruntime.inter_op_num_threads': 1,
                'EngineConfig.onnxruntime.enable_cpu_mem_arena': True,
            })
        if with_det:
            params.update({
                'Global.text_score': 0.45,
                'Global.min_side_len': 16,
                'Global.max_side_len': 2000,
                'Det.engine_type': eng_type,
                'Det.ocr_version': OCRVersion.PPOCRV5,
                'Det.model_type': ModelType.MOBILE,
                'Det.lang_type': 'ch',
                'Det.limit_type': 'max',
                'Det.limit_side_len': 960 if is_auto_screen else 1280,
                'Det.unclip_ratio': 1.7,
            })
        eng = RapidOCR(params=params)
        # Initialize models directly without wasting time compiling dummy 64x64/48x48 shapes
        eng._load_rec_model()
        if with_det:
            eng._load_det_model()
            _attach_crop_enhancer(eng, cv2, np)
        _patch_recognizer_decoder(eng, np, spec)
        return eng

    primary_spec = specs[0]
    primary_engine = _build_engine(primary_spec, with_det=True)
    secondaries = [
        {'spec': sec_spec, 'engine': None, 'build': lambda s=sec_spec: _build_engine(s, with_det=False)}
        for sec_spec in specs[1:]
    ]

    return {
        'lang': canon_key,
        'engine': primary_engine,
        'primary_spec': primary_spec,
        'secondaries': secondaries,
        'use_ov': use_ov,
        'cv2': cv2,
        'np': np,
    }


def _get_sec_engine(entry):
    if entry['engine'] is None:
        entry['engine'] = entry['build']()
    return entry['engine']


def _run_rec_batch(engine, crops_list, text_rec_input_cls, use_ov):
    if not crops_list:
        return [], []
    if not use_ov:
        return _rec_width_aware(engine, crops_list, text_rec_input_cls)
    r = engine.text_rec(text_rec_input_cls(img=crops_list, return_word_box=False))
    rt = list(getattr(r, 'txts', None) or [])
    rs = list(getattr(r, 'scores', None) or [])
    n = len(crops_list)
    return (
        [str(rt[i]).strip() if i < len(rt) else '' for i in range(n)],
        [float(rs[i]) if i < len(rs) else 0.0 for i in range(n)],
    )


def _run_ocr_raw(bundle, image_path, crop_str=None):
    engine = bundle['engine']
    primary_spec = bundle['primary_spec']
    secondaries = bundle['secondaries']
    use_ov = bool(bundle.get('use_ov', False))
    cv2 = bundle['cv2']
    np_module = bundle['np']

    img = cv2.imread(image_path, cv2.IMREAD_COLOR)
    if img is None:
        raise FileNotFoundError(f'Could not load image {image_path}')

    orig_h, orig_w = img.shape[:2]
    crop_x0 = 0
    crop_y0 = 0
    if crop_str:
        x, y, w, h = _parse_crop(crop_str)
        x0 = max(0, min(orig_w, x))
        y0 = max(0, min(orig_h, y))
        x1 = max(x0, min(orig_w, x + w))
        y1 = max(y0, min(orig_h, y + h))
        if x1 <= x0 or y1 <= y0:
            return {
                'img': img,
                'orig_w': orig_w,
                'orig_h': orig_h,
                'crop_x0': 0,
                'crop_y0': 0,
                'crop_w': 0,
                'crop_h': 0,
                'work_scale_x': 1.0,
                'work_scale_y': 1.0,
                'pad': 16.0,
                'used_det_fallback': False,
                'boxes': None,
                'txts': [],
                'scores': [],
                'cyr_post_flags': [],
            }
        crop = img[y0:y1, x0:x1]
        crop_x0 = x0
        crop_y0 = y0
    else:
        crop = img

    ch, cw = crop.shape[:2]
    if ch < 2 or cw < 2:
        return {
            'img': img,
            'orig_w': orig_w,
            'orig_h': orig_h,
            'crop_x0': crop_x0,
            'crop_y0': crop_y0,
            'crop_w': cw,
            'crop_h': ch,
            'work_scale_x': 1.0,
            'work_scale_y': 1.0,
            'pad': 16.0,
            'used_det_fallback': False,
            'boxes': None,
            'txts': [],
            'scores': [],
            'cyr_post_flags': [],
        }

    # Capped cubic pre-upscale so DBNet never downscales the upscaled line back down
    if (ch < 64 or (ch < 140 and cw < 500)) and max(cw, ch) < 1240:
        scale = min(2.0, 1248.0 / max(cw, ch))
        work = cv2.resize(
            crop,
            (max(2, int(round(cw * scale))), max(2, int(round(ch * scale)))),
            interpolation=cv2.INTER_CUBIC,
        )
    else:
        work = crop

    pad = 16
    work_scale_x = work.shape[1] / float(cw)
    work_scale_y = work.shape[0] / float(ch)
    padded = cv2.copyMakeBorder(work, pad, pad, pad, pad, cv2.BORDER_REPLICATE)

    engine._last_line_crops = []
    used_det_fallback = False

    if not secondaries:
        result = engine(padded, use_det=True, use_cls=False, use_rec=True)
        txts = list(getattr(result, 'txts', None) or [])
        scores = list(getattr(result, 'scores', None) or [1.0] * len(txts))
        boxes = getattr(result, 'boxes', None)
        cyr_post_flags = [primary_spec['cyr_post']] * len(txts)
    else:
        # Run detection only first so primary recognizer doesn't drop non-Cyrillic/non-Latin boxes
        det_out = engine(padded, use_det=True, use_cls=False, use_rec=False)
        det_boxes = getattr(det_out, 'boxes', None)
        crops = list(getattr(engine, '_last_line_crops', []) or [])
        normal_secs = [entry for entry in secondaries if not entry['spec'].get('low_conf_only')]
        low_conf_secs = [entry for entry in secondaries if entry['spec'].get('low_conf_only')]

        if det_boxes is not None and len(det_boxes) > 0 and len(crops) == len(det_boxes):
            from rapidocr.ch_ppocr_rec import TextRecInput

            keep_det = [i for i, c in enumerate(crops) if c.shape[0] >= 10 and c.shape[1] >= 12]
            det_boxes = [det_boxes[i] for i in keep_det]
            crops = [crops[i] for i in keep_det]
            n = len(crops)
            if n == 0:
                boxes = None
                txts = []
                scores = []
                cyr_post_flags = []
            else:
                txts, scores = _run_rec_batch(engine, crops, TextRecInput, use_ov)
                cyr_post_flags = [primary_spec['cyr_post']] * n

                pri_anchors = primary_spec['anchor_kinds']
                idxs = [
                    i for i in range(n)
                    if not (
                        (pri_anchors and txts[i] and _count_exclusive_anchors(txts[i], pri_anchors) >= 1 and scores[i] >= 0.88)
                        or (normal_secs and _should_skip_secondary_v6(txts[i], scores[i], crops[i].shape[1], crops[i].shape[0], primary_spec))
                    )
                ]
                if idxs:
                    per_line_cands = {
                        i: [{'text': txts[i], 'score': scores[i], 'spec': primary_spec}]
                        for i in idxs
                    }
                    if normal_secs:
                        batch_crops = [crops[i] for i in idxs]
                        for sec_entry in normal_secs:
                            sec_engine = _get_sec_engine(sec_entry)
                            sec_spec = sec_entry['spec']
                            t_list, s_list = _run_rec_batch(sec_engine, batch_crops, TextRecInput, use_ov)
                            for pos, orig_idx in enumerate(idxs):
                                if pos < len(t_list):
                                    per_line_cands[orig_idx].append({
                                        'text': t_list[pos],
                                        'score': s_list[pos] if pos < len(s_list) else 0.0,
                                        'spec': sec_spec,
                                    })
                    if low_conf_secs:
                        low_idxs = [
                            i for i in idxs
                            if not _is_line_confidently_resolved(per_line_cands[i], crops[i].shape[1], crops[i].shape[0])
                        ]
                        if low_idxs:
                            low_crops = [crops[i] for i in low_idxs]
                            for sec_entry in low_conf_secs:
                                sec_engine = _get_sec_engine(sec_entry)
                                sec_spec = sec_entry['spec']
                                t_list, s_list = _run_rec_batch(sec_engine, low_crops, TextRecInput, use_ov)
                                for pos, orig_idx in enumerate(low_idxs):
                                    if pos < len(t_list):
                                        per_line_cands[orig_idx].append({
                                            'text': t_list[pos],
                                            'score': s_list[pos] if pos < len(s_list) else 0.0,
                                            'spec': sec_spec,
                                        })
                    for orig_idx in idxs:
                        winner = _pick_best_candidate(per_line_cands[orig_idx])
                        txts[orig_idx] = winner['text']
                        scores[orig_idx] = winner['score']
                        cyr_post_flags[orig_idx] = winner['spec']['cyr_post']

                keep = [i for i in range(n) if txts[i] and scores[i] >= 0.45]
                if keep:
                    boxes = np_module.asarray([det_boxes[i] for i in keep])
                    txts = [txts[i] for i in keep]
                    scores = [scores[i] for i in keep]
                    cyr_post_flags = [cyr_post_flags[i] for i in keep]
                else:
                    boxes = None
                    txts = []
                    scores = []
                    cyr_post_flags = []
        else:
            boxes = None
            txts = []
            scores = []
            cyr_post_flags = []

    # Fallback for tiny single-line words/badges missed by the detector
    if not txts and ch <= 96 and cw >= ch:
        result = engine(padded, use_det=False, use_cls=False, use_rec=True)
        used_det_fallback = True
        txts = list(getattr(result, 'txts', None) or [])
        scores = list(getattr(result, 'scores', None) or [1.0] * len(txts))
        boxes = None
        cyr_post_flags = [primary_spec['cyr_post']] * len(txts)

        if secondaries and txts:
            normal_secs = [entry for entry in secondaries if not entry['spec'].get('low_conf_only')]
            low_conf_secs = [entry for entry in secondaries if entry['spec'].get('low_conf_only')]
            candidates = [{'text': str(txts[0]).strip(), 'score': float(scores[0]), 'spec': primary_spec}]
            for sec_entry in normal_secs:
                sec_engine = _get_sec_engine(sec_entry)
                sec_spec = sec_entry['spec']
                r_sec = sec_engine(padded, use_det=False, use_cls=False, use_rec=True)
                t_sec = list(getattr(r_sec, 'txts', None) or [])
                s_sec = list(getattr(r_sec, 'scores', None) or [0.0] * len(t_sec))
                if t_sec:
                    candidates.append({'text': str(t_sec[0]).strip(), 'score': float(s_sec[0]), 'spec': sec_spec})
            if low_conf_secs and not _is_line_confidently_resolved(candidates):
                for sec_entry in low_conf_secs:
                    sec_engine = _get_sec_engine(sec_entry)
                    sec_spec = sec_entry['spec']
                    r_sec = sec_engine(padded, use_det=False, use_cls=False, use_rec=True)
                    t_sec = list(getattr(r_sec, 'txts', None) or [])
                    s_sec = list(getattr(r_sec, 'scores', None) or [0.0] * len(t_sec))
                    if t_sec:
                        candidates.append({'text': str(t_sec[0]).strip(), 'score': float(s_sec[0]), 'spec': sec_spec})
            winner = _pick_best_candidate(candidates)
            txts[0] = winner['text']
            scores[0] = winner['score']
            cyr_post_flags[0] = winner['spec']['cyr_post']

    return {
        'img': img,
        'orig_w': orig_w,
        'orig_h': orig_h,
        'crop_x0': crop_x0,
        'crop_y0': crop_y0,
        'crop_w': cw,
        'crop_h': ch,
        'work_scale_x': work_scale_x,
        'work_scale_y': work_scale_y,
        'pad': float(pad),
        'used_det_fallback': used_det_fallback,
        'boxes': boxes,
        'txts': txts,
        'scores': scores,
        'cyr_post_flags': cyr_post_flags,
    }


def _run_ocr(bundle, image_path, crop_str=None):
    raw = _run_ocr_raw(bundle, image_path, crop_str)
    if not raw['txts']:
        return ''
    return _format_ocr_output(raw['boxes'], raw['txts'], bundle['np'], cyr_post_flags=raw['cyr_post_flags'])


def _extract_box_items(raw, np_module):
    ow = raw['orig_w']
    oh = raw['orig_h']
    txts = raw['txts']
    if not txts:
        return []

    boxes = raw['boxes']
    scores = raw['scores']
    flags = raw['cyr_post_flags']
    cx0 = raw['crop_x0']
    cy0 = raw['crop_y0']
    wsx = raw['work_scale_x']
    wsy = raw['work_scale_y']
    pad = raw['pad']

    items = []
    if boxes is not None and len(boxes) == len(txts):
        for box, txt, sc, fl in zip(boxes, txts, scores, flags):
            text = _postprocess_text(str(txt).strip(), cyr_post=fl)
            if not text:
                continue
            arr = np_module.asarray(box, dtype=np_module.float32)
            if arr.ndim != 2 or arr.shape[0] < 4:
                continue
            xs = np_module.clip(cx0 + (arr[:, 0] - pad) / wsx, 0.0, float(ow))
            ys = np_module.clip(cy0 + (arr[:, 1] - pad) / wsy, 0.0, float(oh))
            x0 = float(np_module.min(xs))
            y0 = float(np_module.min(ys))
            x1 = float(np_module.max(xs))
            y1 = float(np_module.max(ys))
            if x1 <= x0 or y1 <= y0:
                continue
            items.append({
                'x0': round(x0, 1),
                'y0': round(y0, 1),
                'x1': round(x1, 1),
                'y1': round(y1, 1),
                'text': text,
                'score': round(float(sc), 4),
            })
    elif raw['used_det_fallback'] and len(txts) == 1:
        text = _postprocess_text(str(txts[0]).strip(), cyr_post=flags[0])
        if text and raw['crop_w'] > 0 and raw['crop_h'] > 0:
            items.append({
                'x0': round(float(cx0), 1),
                'y0': round(float(cy0), 1),
                'x1': round(float(min(ow, cx0 + raw['crop_w'])), 1),
                'y1': round(float(min(oh, cy0 + raw['crop_h'])), 1),
                'text': text,
                'score': round(float(scores[0]), 4),
            })
    return items


def _run_ocr_boxes(bundle, image_path, crop_str=None):
    raw = _run_ocr_raw(bundle, image_path, crop_str)
    return {
        'width': raw['orig_w'],
        'height': raw['orig_h'],
        'items': _extract_box_items(raw, bundle['np']),
    }


def _is_cjk_or_kana_char(ch):
    code = ord(ch)
    return (
        (0x3040 <= code <= 0x30FF)
        or (0x31F0 <= code <= 0x31FF)
        or (0x3400 <= code <= 0x4DBF)
        or (0x4E00 <= code <= 0x9FFF)
        or (0xF900 <= code <= 0xFAFF)
        or (0xFF65 <= code <= 0xFF9F)
    )


def _join_paragraph_lines(lines):
    if not lines:
        return ''
    parts = [lines[0]['text']]
    prev_text = lines[0]['text']
    for ln in lines[1:]:
        curr_text = ln['text']
        if prev_text and curr_text and _is_cjk_or_kana_char(prev_text[-1]) and _is_cjk_or_kana_char(curr_text[0]):
            parts.append(curr_text)
        else:
            parts.append(' ')
            parts.append(curr_text)
        prev_text = curr_text
    return ''.join(parts).strip()


def _build_screen_line_segment(items):
    items.sort(key=lambda it: it['x0'])
    x0 = min(it['x0'] for it in items)
    y0 = min(it['y0'] for it in items)
    x1 = max(it['x1'] for it in items)
    y1 = max(it['y1'] for it in items)
    h = max(1.0, y1 - y0)
    chunks = [items[0]['text']]
    prev_item = items[0]
    for curr_item in items[1:]:
        gap = curr_item['x0'] - prev_item['x1']
        chunks.append(_join_line_chunks(prev_item['text'], curr_item['text'], gap, h))
        chunks.append(curr_item['text'])
        prev_item = curr_item
    text = ''.join(chunks).strip()
    return {
        'x0': x0,
        'y0': y0,
        'x1': x1,
        'y1': y1,
        'w': max(1.0, x1 - x0),
        'h': h,
        'cx': 0.5 * (x0 + x1),
        'yc': 0.5 * (y0 + y1),
        'text': text,
    }


def _group_screen_paragraphs(raw_items):
    items = []
    for raw in raw_items:
        text = str(raw.get('text', '')).strip()
        score = float(raw.get('score', 0.0))
        if not text or score < 0.48:
            continue
        x0 = float(raw['x0'])
        y0 = float(raw['y0'])
        x1 = float(raw['x1'])
        y1 = float(raw['y1'])
        if x1 <= x0 or y1 <= y0:
            continue
        items.append({
            'x0': x0,
            'y0': y0,
            'x1': x1,
            'y1': y1,
            'h': max(1.0, y1 - y0),
            'yc': 0.5 * (y0 + y1),
            'text': text,
        })

    if not items:
        return []

    items.sort(key=lambda it: (it['yc'], it['x0']))

    rows = []
    for item in items:
        placed = False
        for row in reversed(rows):
            min_h = min(item['h'], row['h'])
            overlap = min(item['y1'], row['y1']) - max(item['y0'], row['y0'])
            if overlap > 0.45 * min_h or abs(item['yc'] - row['yc']) <= 0.35 * min_h:
                row['items'].append(item)
                n = len(row['items'])
                row['y0'] = min(row['y0'], item['y0'])
                row['y1'] = max(row['y1'], item['y1'])
                row['yc'] = (row['yc'] * (n - 1) + item['yc']) / n
                row['h'] = max(1.0, sum(it['h'] for it in row['items']) / n)
                placed = True
                break
        if not placed:
            rows.append({
                'items': [item],
                'y0': item['y0'],
                'y1': item['y1'],
                'yc': item['yc'],
                'h': item['h'],
            })

    segments = []
    for row in rows:
        row_items = sorted(row['items'], key=lambda it: it['x0'])
        cur = [row_items[0]]
        for item in row_items[1:]:
            prev = cur[-1]
            min_h = min(prev['h'], item['h'])
            max_h = max(prev['h'], item['h'])
            gap = item['x0'] - prev['x1']
            if (max_h / min_h <= 1.35) and (-0.25 * min_h <= gap <= 1.35 * min_h):
                cur.append(item)
            else:
                seg = _build_screen_line_segment(cur)
                if seg['text']:
                    segments.append(seg)
                cur = [item]
        seg = _build_screen_line_segment(cur)
        if seg['text']:
            segments.append(seg)

    segments.sort(key=lambda s: (s['y0'], s['x0']))

    paragraphs = []
    for seg in segments:
        seg_horiz = seg['w'] >= seg['h'] * 0.85
        merged = False
        if seg_horiz:
            for para in reversed(paragraphs):
                if not para['horizontal']:
                    continue
                last = para['last_line']
                min_h = min(last['h'], seg['h'])
                max_h = max(last['h'], seg['h'])
                if max_h > 1.30 * min_h:
                    continue
                v_gap = seg['y0'] - last['y1']
                if not (-0.25 * min_h <= v_gap <= 0.42 * min_h):
                    continue
                h_overlap = min(last['x1'], seg['x1']) - max(last['x0'], seg['x0'])
                if h_overlap <= 0.25 * min(last['w'], seg['w']):
                    continue
                if not (abs(seg['x0'] - last['x0']) <= 1.6 * min_h or abs(seg['cx'] - last['cx']) <= 1.2 * min_h):
                    continue
                last_prose = (' ' in last['text']) or (len(last['text']) >= 16)
                seg_prose = (' ' in seg['text']) or (len(seg['text']) >= 16)
                if not (last_prose or seg_prose):
                    continue

                para['lines'].append(seg)
                para['last_line'] = seg
                para['x0'] = min(para['x0'], seg['x0'])
                para['y0'] = min(para['y0'], seg['y0'])
                para['x1'] = max(para['x1'], seg['x1'])
                para['y1'] = max(para['y1'], seg['y1'])
                merged = True
                break

        if not merged:
            paragraphs.append({
                'lines': [seg],
                'last_line': seg,
                'x0': seg['x0'],
                'y0': seg['y0'],
                'x1': seg['x1'],
                'y1': seg['y1'],
                'horizontal': seg_horiz,
            })

    out = []
    for para in paragraphs:
        text = _join_paragraph_lines(para['lines'])
        if not text:
            continue
        is_horiz = (len(para['lines']) > 1) or ((para['x1'] - para['x0']) >= (para['y1'] - para['y0']) * 0.75)
        out.append({
            'x0': para['x0'],
            'y0': para['y0'],
            'x1': para['x1'],
            'y1': para['y1'],
            'text': text,
            'horizontal': bool(is_horiz),
        })
    return out


def _to_hex_rgb(rgb):
    r, g, b = (max(0, min(255, int(v))) for v in rgb)
    return f'#{r:02x}{g:02x}{b:02x}'


def _sample_box_colors(img_bgr, x0, y0, x1, y1, np_module):
    if img_bgr is None:
        return '#202020', '#ffffff'
    h, w = img_bgr.shape[:2]
    ix0 = max(0, min(w - 1, int(round(x0))))
    iy0 = max(0, min(h - 1, int(round(y0))))
    ix1 = max(ix0 + 1, min(w, int(round(x1))))
    iy1 = max(iy0 + 1, min(h, int(round(y1))))

    crop_rgb = img_bgr[iy0:iy1, ix0:ix1, ::-1]
    ch, cw = crop_rgb.shape[:2]
    if ch == 0 or cw == 0:
        return '#202020', '#ffffff'

    border = np_module.concatenate(
        (crop_rgb[0, :], crop_rgb[ch - 1, :], crop_rgb[:, 0], crop_rgb[:, cw - 1]),
        axis=0,
    )
    bg_i = np_module.median(border, axis=0).astype(np_module.int32)

    sample = crop_rgb[::2, ::2] if (ch * cw > 2500) else crop_rgb
    pixels = sample.reshape(-1, 3).astype(np_module.int32)
    diff = pixels - bg_i
    dist2 = (diff * diff).sum(axis=1)
    thr = np_module.percentile(dist2, 94)
    fg_pixels = pixels[dist2 >= thr]
    if len(fg_pixels) == 0:
        fg_i = np_module.array([255, 255, 255], dtype=np_module.int32)
    else:
        fg_i = np_module.median(fg_pixels, axis=0).astype(np_module.int32)

    cd = fg_i - bg_i
    if int((cd * cd).sum()) < 75 * 75:
        lum = 0.299 * bg_i[0] + 0.587 * bg_i[1] + 0.114 * bg_i[2]
        fg_i = np_module.array([255, 255, 255] if lum < 135 else [18, 18, 18], dtype=np_module.int32)

    return _to_hex_rgb(bg_i), _to_hex_rgb(fg_i)


def _run_ocr_screen(bundle, image_path, crop_str=None):
    raw = _run_ocr_raw(bundle, image_path, crop_str)
    np_module = bundle['np']
    items = _extract_box_items(raw, np_module)
    paragraphs = _group_screen_paragraphs(items)
    img_bgr = raw['img']
    for para in paragraphs:
        bg_hex, fg_hex = _sample_box_colors(img_bgr, para['x0'], para['y0'], para['x1'], para['y1'], np_module)
        para['x0'] = round(para['x0'], 1)
        para['y0'] = round(para['y0'], 1)
        para['x1'] = round(para['x1'], 1)
        para['y1'] = round(para['y1'], 1)
        para['backgroundColor'] = bg_hex
        para['textColor'] = fg_hex
    return {'ver': 5, 'width': raw['orig_w'], 'height': raw['orig_h'], 'paragraphs': paragraphs}


def run_ocr_screen_direct(image_path, lang='auto_screen'):
    canon_lang, _, _ = _parse_lang_spec(lang)
    bundle = _create_bundle(canon_lang)
    return _run_ocr_screen(bundle, os.path.abspath(image_path))


def _send_request(payload, timeout=45.0):
    sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    sock.settimeout(timeout)
    try:
        sock.connect(SOCK_PATH)
        sock.sendall((json.dumps(payload) + '\n').encode('utf-8'))
        chunks = []
        while True:
            data = sock.recv(65536)
            if not data:
                break
            chunks.append(data)
            if b'\n' in data:
                break
        raw = b''.join(chunks).split(b'\n', 1)[0]
        if not raw:
            return None
        return json.loads(raw.decode('utf-8'))
    finally:
        sock.close()


def _spawn_daemon(idle_timeout, lang):
    os.makedirs(RUNTIME_DIR, mode=0o700, exist_ok=True)
    subprocess.Popen(
        [
            sys.executable,
            '-E',
            os.path.abspath(__file__),
            '--serve',
            '--idle-timeout',
            str(idle_timeout),
            '--lang',
            lang,
        ],
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
        close_fds=True,
    )


def _serve(idle_timeout, initial_lang):
    os.makedirs(RUNTIME_DIR, mode=0o700, exist_ok=True)
    lock_fd = os.open(LOCK_PATH, os.O_CREAT | os.O_RDWR, 0o600)
    try:
        fcntl.flock(lock_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        os.close(lock_fd)
        return

    srv = None
    try:
        try:
            os.unlink(SOCK_PATH)
        except FileNotFoundError:
            pass

        # Bind listening socket BEFORE heavy imports so early clients queue cleanly in the kernel
        old_umask = os.umask(0o077)
        try:
            srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            srv.bind(SOCK_PATH)
            srv.listen(8)
        finally:
            os.umask(old_umask)

        current_lang, _, _ = _parse_lang_spec(initial_lang)
        bundle = _create_bundle(current_lang)

        while True:
            srv.settimeout(idle_timeout)
            try:
                conn, _ = srv.accept()
            except socket.timeout:
                break
            except OSError:
                break

            stop_requested = False
            switch_lang_after_reply = None
            try:
                conn.settimeout(10.0)
                buf = b''
                while b'\n' not in buf and len(buf) < 65536:
                    data = conn.recv(65536)
                    if not data:
                        break
                    buf += data
                if not buf:
                    continue

                req = json.loads(buf.split(b'\n', 1)[0].decode('utf-8'))
                cmd = req.get('cmd')
                if cmd == 'ping':
                    req_lang, _, _ = _parse_lang_spec(req.get('lang') or current_lang)
                    if req_lang != current_lang:
                        switch_lang_after_reply = req_lang
                    resp = {'ok': True}
                elif cmd == 'stop':
                    resp = {'ok': True}
                    stop_requested = True
                elif cmd == 'ocr':
                    try:
                        req_lang, _, _ = _parse_lang_spec(req.get('lang') or current_lang)
                        if req_lang != current_lang:
                            bundle = None
                            gc.collect()
                            bundle = _create_bundle(req_lang)
                            current_lang = req_lang
                        text = _run_ocr(bundle, req['image'], req.get('crop'))
                        resp = {'ok': True, 'text': text}
                    except Exception as exc:
                        resp = {'ok': False, 'error': str(exc)}
                elif cmd == 'ocr_boxes':
                    try:
                        req_lang, _, _ = _parse_lang_spec(req.get('lang') or current_lang)
                        if req_lang != current_lang:
                            bundle = None
                            gc.collect()
                            bundle = _create_bundle(req_lang)
                            current_lang = req_lang
                        box_data = _run_ocr_boxes(bundle, req['image'], req.get('crop'))
                        resp = {'ok': True, **box_data}
                    except Exception as exc:
                        resp = {'ok': False, 'error': str(exc)}
                elif cmd == 'ocr_screen':
                    try:
                        req_lang, _, _ = _parse_lang_spec(req.get('lang') or current_lang)
                        if req_lang != current_lang:
                            bundle = None
                            gc.collect()
                            bundle = _create_bundle(req_lang)
                            current_lang = req_lang
                        screen_data = _run_ocr_screen(bundle, req['image'], req.get('crop'))
                        resp = {'ok': True, **screen_data}
                    except Exception as exc:
                        resp = {'ok': False, 'error': str(exc)}
                else:
                    resp = {'ok': False, 'error': f'Unknown command: {cmd!r}'}

                conn.sendall((json.dumps(resp) + '\n').encode('utf-8'))
            except Exception:
                pass
            finally:
                try:
                    conn.close()
                except OSError:
                    pass

            if stop_requested:
                break

            if switch_lang_after_reply is not None and switch_lang_after_reply != current_lang:
                try:
                    bundle = None
                    gc.collect()
                    bundle = _create_bundle(switch_lang_after_reply)
                    current_lang = switch_lang_after_reply
                except Exception:
                    bundle = _create_bundle(current_lang)
    finally:
        if srv is not None:
            try:
                srv.close()
            except OSError:
                pass
        try:
            os.unlink(SOCK_PATH)
        except OSError:
            pass
        os.close(lock_fd)


def _sync(lang):
    if not os.path.exists(SOCK_PATH):
        return
    try:
        _send_request({'cmd': 'ping', 'lang': lang}, timeout=1.0)
    except (OSError, ValueError):
        pass


def _prewarm(idle_timeout, lang):
    try:
        resp = _send_request({'cmd': 'ping', 'lang': lang}, timeout=1.5)
        if resp and resp.get('ok'):
            return
    except (OSError, ValueError):
        pass
    _spawn_daemon(idle_timeout, lang)


def _ocr_via_daemon_or_fallback(image_path, crop_str, idle_timeout, lang, cmd='ocr'):
    abs_image = os.path.abspath(image_path)
    payload = {'cmd': cmd, 'image': abs_image, 'crop': crop_str, 'lang': lang}

    # First attempt: talk directly to warm or currently-starting worker
    try:
        resp = _send_request(payload, timeout=45.0)
        if resp is not None and not resp.get('ok') and 'Unknown command' in str(resp.get('error', '')):
            # Older worker daemon doesn't support this command yet; restart it
            try:
                _send_request({'cmd': 'stop'}, timeout=1.5)
            except (OSError, ValueError):
                pass
            stop_deadline = time.monotonic() + 0.5
            while time.monotonic() < stop_deadline and os.path.exists(SOCK_PATH):
                time.sleep(0.02)
        else:
            return resp
    except (FileNotFoundError, ConnectionRefusedError):
        pass
    except (OSError, ValueError):
        return None

    # Worker is asleep: wake it up and wait briefly for its socket to bind
    _spawn_daemon(idle_timeout, lang)
    deadline = time.monotonic() + 1.5
    while time.monotonic() < deadline:
        if os.path.exists(SOCK_PATH):
            try:
                return _send_request(payload, timeout=45.0)
            except (FileNotFoundError, ConnectionRefusedError):
                pass
            except (OSError, ValueError):
                return None
        time.sleep(0.02)
    return None


def ocr_boxes(image_path, crop_str=None, idle_timeout=DEFAULT_IDLE_TIMEOUT, lang=DEFAULT_LANG):
    canon_lang, _, _ = _parse_lang_spec(lang)
    resp = _ocr_via_daemon_or_fallback(image_path, crop_str, idle_timeout, canon_lang, cmd='ocr_boxes')
    if resp is not None:
        if resp.get('ok'):
            return {
                'width': resp.get('width', 0),
                'height': resp.get('height', 0),
                'items': resp.get('items', []),
            }
        raise RuntimeError(resp.get('error', 'OCR failed'))

    bundle = _create_bundle(canon_lang)
    return _run_ocr_boxes(bundle, os.path.abspath(image_path), crop_str)


def main():
    parser = argparse.ArgumentParser(description='Local multilingual OCR using RapidOCR (ONNX Runtime).')
    parser.add_argument('-i', '--image', default=None, help='Path to input image')
    parser.add_argument('-c', '--crop', default=None, help='Optional crop box as x,y,w,h in physical pixels')
    parser.add_argument('-l', '--lang', default=DEFAULT_LANG, help='Language spec: auto or comma-separated codes (e.g. ru,en, uk,en, de,fr,pl,en, ru,de,ja,en)')
    parser.add_argument('--boxes-json', action='store_true', help='Output JSON with detected bounding boxes and text')
    parser.add_argument('--prewarm', action='store_true', help='Start or keep warm the background OCR worker')
    parser.add_argument('--sync', action='store_true', help='Switch language on running OCR worker without spawning one')
    parser.add_argument('--serve', action='store_true', help='Run the idle-timeout OCR worker daemon')
    parser.add_argument('--stop', action='store_true', help='Stop the running OCR worker daemon')
    parser.add_argument('--idle-timeout', type=float, default=DEFAULT_IDLE_TIMEOUT, help='Seconds of idle time before worker exits')
    args = parser.parse_args()

    lang, _, _ = _parse_lang_spec(args.lang)

    if args.serve:
        _serve(args.idle_timeout, lang)
        return

    if args.stop:
        try:
            _send_request({'cmd': 'stop'}, timeout=1.5)
        except (OSError, ValueError):
            pass
        return

    if args.sync:
        _sync(lang)
        return

    if args.prewarm:
        _prewarm(args.idle_timeout, lang)
        return

    if not args.image:
        parser.error('--image is required unless --prewarm, --serve, or --stop is given')

    if args.boxes_json:
        try:
            data = ocr_boxes(args.image, args.crop, args.idle_timeout, lang)
            sys.stdout.write(json.dumps(data, ensure_ascii=False))
            return
        except Exception as exc:
            print(f'Error: {exc}', file=sys.stderr)
            sys.exit(1)

    resp = _ocr_via_daemon_or_fallback(args.image, args.crop, args.idle_timeout, lang)
    if resp is not None:
        if resp.get('ok'):
            text = resp.get('text', '')
            if text:
                sys.stdout.write(text)
            return
        print(f"Error: {resp.get('error', 'OCR failed')}", file=sys.stderr)
        sys.exit(1)

    # Direct in-process fallback if daemon socket could not be reached
    try:
        bundle = _create_bundle(lang)
        text = _run_ocr(bundle, os.path.abspath(args.image), args.crop)
        if text:
            sys.stdout.write(text)
    except Exception as exc:
        print(f'Error: {exc}', file=sys.stderr)
        sys.exit(1)


if __name__ == '__main__':
    main()
