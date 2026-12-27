#!/usr/bin/env python3
"""Zero-daemon Screen Translator with in-process OpenVINO OCR and chunk streaming.

- Initial run: executes OpenVINO (or ONNX fallback) OCR directly in-process via
  `ocr.run_ocr_screen_direct()` without spawning any background daemon, emits
  `OCR_DONE:` immediately with any LRU-cached translations already filled in,
  then streams `PATCH:` as each parallel translation chunk finishes, and exits
  cleanly on `DONE:`.
- Cache re-translation (`--from-ocr-cache`): runs under pure stdlib `python3 -E -S`
  without importing `ocr`, `cv2`, `numpy`, or `openvino`.
"""

import argparse
import concurrent.futures
import html
import http.client
import json
import os
import re
import socket
import sys
import threading
import time
import unicodedata
import urllib.parse

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
RUNTIME_DIR = os.path.join(os.environ.get('XDG_RUNTIME_DIR') or '/tmp', 'quickshell')
COOLDOWN_PATH = os.path.join(RUNTIME_DIR, 'google-cooldown.json')
TRANSLATE_CACHE_PATH = os.path.join(RUNTIME_DIR, 'translate-cache.json')

_GOOGLE_HOST = 'translate.googleapis.com'
_GOOGLE_PATH = '/translate_a/single'
_CLIENTS5_HOST = 'clients5.google.com'
_CLIENTS5_PATH = '/translate_a/t'
_MYMEMORY_HOST = 'api.mymemory.translated.net'

_GOOGLE_COOLDOWN_SEC = 600.0
_CACHE_MAX_ENTRIES = 1000
_BROWSER_UA = 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
_COOLDOWN_LOCK = threading.Lock()

_MARKER = '\u25c6'
_ALT_MARKER = '\u25c7'
_INVISIBLE = '\u2063'
_BATCH_SEP = f'\n\n{_INVISIBLE}{_MARKER}{_INVISIBLE}\n\n'
_MM_BATCH_SEP = f'\n{_MARKER}\n'
_MAX_CHUNK_ITEMS = 25
_MAX_CHUNK_CHARS = 3000
_MM_MAX_BATCH_ITEMS = 8
_MM_MAX_BATCH_BYTES = 440
_MAX_WORKERS = 6
_MM_MAX_WORKERS = 4

_URL_OR_PATH_RE = re.compile(
    r'^(?:https?://\S+|www\.\S+|\S+@\S+\.\S+|(?:~|\.{1,2})?/\S+)$',
    re.IGNORECASE,
)
_CODE_FILENAME_RE = re.compile(
    r'^(?:\.(?:gitignore|gitattributes|gitmodules|editorconfig|env)|\.?[A-Za-z0-9_.-]+\.(?:qml|py|js|ts|tsx|jsx|json|md|ini|cfg|conf|toml|yaml|yml|sh|bash|css|html|xml|c|cpp|h|hpp|rs|go|java|kt|lua|txt|log|lock|env))$',
    re.IGNORECASE,
)
_BARE_DOMAIN_RE = re.compile(
    r'^(?:[a-z0-9-]+\.)+(?:com|org|net|io|dev|kr|ru|edu|gov|ac\.[a-z]{2}|co\.[a-z]{2})(?:/\S*)?$',
    re.IGNORECASE,
)

_UK_WORDS_RE = re.compile(
    r'(?:\b(?:налаштування|зберегти|зміни|вікно|екран|пошук|скасувати|закрити|обрати|для|від|щоб|або)\b|ння\b)',
    re.IGNORECASE,
)
_RU_COMMON_MORPH_RE = re.compile(
    r'(?:(?:ться|тся|ние|ния|ний|нию|нием|ниях|ция|ции|цию|цией|циях|ость|ости|остью|ский|ская|ское|ские|ского|ской|ских|ого|его|ому|ему|ать|ять|ить|еть)\b'
    r'|\b(?:настройк\w*|интерфейс\w*|перевод\w*|сохран\w*|отмен\w*|закры\w*|откры\w*|поиск\w*|област\w*|файл\w*|правка|окно|окна|экран\w*|привет\w*|работа\w*|загрузк\w*|обработк\w*|показат\w*|меньше|больше|вопрос\w*|действ\w*|разговор\w*|плагин\w*|автоматиз\w*|подключен\w*|интернет\w*|процесс\w*|текст\w*|распозна\w*)\b)',
    re.IGNORECASE,
)
_DE_WORDS_RE = re.compile(
    r'\b(?:und|oder|nicht|mit|für|einstellungen|speichern|öffnen|schließen|fenster|abbrechen|auswahl)\b',
    re.IGNORECASE,
)
_FR_WORDS_RE = re.compile(
    r'\b(?:les|des|une|pour|avec|dans|enregistrer|paramètres|fermer|annuler|écran|modifications)\b',
    re.IGNORECASE,
)
_ES_WORDS_RE = re.compile(
    r'\b(?:los|las|una|del|para|guardar|cambios|configuración|pantalla|cerrar|cancelar)\b',
    re.IGNORECASE,
)
_PT_WORDS_RE = re.compile(
    r'\b(?:não|salvar|alterações|configurações|fechar|ecrã|janela)\b',
    re.IGNORECASE,
)
_IT_WORDS_RE = re.compile(
    r'\b(?:degli|della|delle|impostazioni|salva|modifiche|chiudi|annulla|schermo)\b',
    re.IGNORECASE,
)
_PL_WORDS_RE = re.compile(
    r'\b(?:oraz|ustawienia|zapisz|zmiany|zamknij|anuluj|ekran)\b',
    re.IGNORECASE,
)
_TR_WORDS_RE = re.compile(
    r'\b(?:ayarlar|kaydet|kapat|iptal|ekran|değişiklikleri)\b',
    re.IGNORECASE,
)
_COMMON_EN_WORDS_RE = re.compile(
    r'\b(?:the|and|for|with|from|that|this|are|not|you|your|can|will|all|new|use|open|close|save|cancel|delete|edit|copy|paste|search|settings|system|view|window|screen|file|help|back|next|done|apply|reset|enable|disable|show|hide|select|change|changes|update|install|error|warning|info|loading|please|click|press|here|more|less|default|auto|custom|language|region|mode|color|size|width|height|volume|network|battery)\b',
    re.IGNORECASE,
)

_RU_EXCLUSIVE = frozenset('ыЫъЪэЭёЁ')
_UK_EXCLUSIVE = frozenset('ЇїЄєҐґ')
_UK_CHARS = frozenset('ІіЇїЄєҐґ')
_BE_EXCLUSIVE = frozenset('Ўў')
_DE_DIAC = frozenset('ßäöüÄÖÜ')
_FR_DIAC = frozenset('œæçàèùêîôûëïŒÆÇÀÈÙÊÎÔÛËÏ')
_ES_DIAC = frozenset('ñÑ¿¡')
_PT_DIAC = frozenset('ãõÃÕ')
_PL_DIAC = frozenset('ąćęłńśźżĄĆĘŁŃŚŹŻ')
_TR_DIAC = frozenset('ğıİĞ')
_CS_DIAC = frozenset('áčďěňřšťůžÁČĎĚŇŘŠŤŮŽ')


class _GoogleRateLimited(RuntimeError):
    pass


class _SameLanguageError(RuntimeError):
    pass


class _QuotaExceededError(RuntimeError):
    pass


class IPv4HTTPSConnection(http.client.HTTPSConnection):
    """HTTPSConnection preferring IPv4 to avoid slow IPv6 fallback stalls."""

    def connect(self):
        try:
            infos = socket.getaddrinfo(self.host, self.port, socket.AF_INET, socket.SOCK_STREAM)
        except socket.gaierror:
            infos = socket.getaddrinfo(self.host, self.port, socket.AF_UNSPEC, socket.SOCK_STREAM)

        last_err = None
        for af, socktype, proto, _, sa in infos:
            sock = None
            try:
                sock = socket.socket(af, socktype, proto)
                sock.settimeout(self.timeout)
                if self.source_address:
                    sock.bind(self.source_address)
                sock.connect(sa)
                self.sock = sock
                if self._tunnel_host:
                    self._tunnel()
                self.sock = self._context.wrap_socket(self.sock, server_hostname=self.host)
                return
            except OSError as exc:
                last_err = exc
                if sock is not None:
                    sock.close()

        if last_err is not None:
            raise last_err
        raise OSError(f'Could not resolve {self.host}:{self.port}')


class _ConnectionPool:
    def __init__(self):
        self._local = threading.local()
        self._lock = threading.Lock()
        self._all_conns = []

    def get(self, host, timeout):
        conns = getattr(self._local, 'conns', None)
        if conns is None:
            conns = {}
            self._local.conns = conns
        conn = conns.get(host)
        if conn is None:
            conn = IPv4HTTPSConnection(host, timeout=timeout)
            conns[host] = conn
            with self._lock:
                self._all_conns.append(conn)
        return conn

    def drop(self, host):
        conns = getattr(self._local, 'conns', None)
        if not conns:
            return
        conn = conns.pop(host, None)
        if conn is not None:
            try:
                conn.close()
            except OSError:
                pass

    def close_all(self):
        with self._lock:
            conns = list(self._all_conns)
            self._all_conns.clear()
        for conn in conns:
            try:
                conn.close()
            except OSError:
                pass


def _write_json_atomic(path, obj):
    parent = os.path.dirname(os.path.abspath(path))
    if parent:
        os.makedirs(parent, mode=0o700, exist_ok=True)
    tmp_path = f'{path}.tmp.{os.getpid()}'
    with open(tmp_path, 'w', encoding='utf-8') as f:
        json.dump(obj, f, ensure_ascii=False)
    os.replace(tmp_path, path)


def _load_google_cooldowns():
    now = time.time()
    try:
        with open(COOLDOWN_PATH, 'r', encoding='utf-8') as f:
            data = json.load(f)
        if not isinstance(data, dict):
            return False, False
        gtx_blocked = float(data.get('gtx_until') or 0.0) > now
        clients5_blocked = float(data.get('clients5_until') or 0.0) > now
        return gtx_blocked, clients5_blocked
    except (OSError, ValueError, TypeError):
        return False, False


def _set_endpoint_cooldown(key):
    with _COOLDOWN_LOCK:
        try:
            with open(COOLDOWN_PATH, 'r', encoding='utf-8') as f:
                data = json.load(f)
            if not isinstance(data, dict):
                data = {}
        except (OSError, ValueError, TypeError):
            data = {}
        data.pop('until', None)
        data[key] = time.time() + _GOOGLE_COOLDOWN_SEC
        try:
            _write_json_atomic(COOLDOWN_PATH, data)
        except OSError:
            pass


def _load_translate_cache():
    try:
        with open(TRANSLATE_CACHE_PATH, 'r', encoding='utf-8') as f:
            data = json.load(f)
        if isinstance(data, dict):
            return data
    except (OSError, ValueError):
        pass
    return {}


def _save_translate_cache(cache):
    if len(cache) > _CACHE_MAX_ENTRIES:
        excess = len(cache) - _CACHE_MAX_ENTRIES
        for k in list(cache.keys())[:excess]:
            del cache[k]
    try:
        _write_json_atomic(TRANSLATE_CACHE_PATH, cache)
    except OSError:
        pass


def _normalize_target_lang(raw_target):
    cleaned = str(raw_target or 'ru').strip().replace('-', '_')
    low = cleaned.lower()
    if low in ('zh', 'zh_cn', 'zh_hans', 'zh_sg'):
        return 'zh-CN'
    if low in ('zh_tw', 'zh_hant', 'zh_hk'):
        return 'zh-TW'
    if low in ('he', 'he_he', 'he_il'):
        return 'iw'
    prefix = re.split(r'[_.@-]', low)[0]
    return prefix or 'ru'


def _same_lang(detected, target):
    if not detected or not target:
        return False
    a = detected.strip().lower().replace('_', '-')
    b = target.strip().lower().replace('_', '-')
    if a == 'he':
        a = 'iw'
    if b == 'he':
        b = 'iw'
    if a.startswith('zh') and b.startswith('zh'):
        return a == b
    return a.split('-')[0] == b.split('-')[0]


def _is_kana(ch):
    code = ord(ch)
    return (0x3040 <= code <= 0x30FF) or (0x31F0 <= code <= 0x31FF) or (0xFF65 <= code <= 0xFF9F)


def _is_cjk_ideograph(ch):
    code = ord(ch)
    return (0x3400 <= code <= 0x4DBF) or (0x4E00 <= code <= 0x9FFF) or (0xF900 <= code <= 0xFAFF)


def _is_hangul(ch):
    code = ord(ch)
    return (0xAC00 <= code <= 0xD7AF) or (0x1100 <= code <= 0x11FF) or (0x3130 <= code <= 0x318F)


def _should_skip_translation(text, target_lang):
    stripped = text.strip()
    if not stripped:
        return True
    if ' ' not in stripped and (_URL_OR_PATH_RE.match(stripped) or _CODE_FILENAME_RE.match(stripped) or _BARE_DOMAIN_RE.match(stripped)):
        return True

    letters = [ch for ch in stripped if ch.isalpha()]
    if not letters:
        return True
    if len(letters) == 1 and ord(letters[0]) < 128:
        return True

    if target_lang == 'ru':
        if (
            all(('А' <= ch <= 'я') or ch in 'Ёё' for ch in letters)
            and not _UK_WORDS_RE.search(stripped)
            and (any(ch in _RU_EXCLUSIVE for ch in letters) or _RU_COMMON_MORPH_RE.search(stripped))
        ):
            return True
    elif target_lang == 'uk':
        if all(('А' <= ch <= 'я') or ch in 'ІіЇїЄєҐґ' for ch in letters) and any(ch in _UK_EXCLUSIVE for ch in letters):
            return True
    elif target_lang == 'be':
        if all(('А' <= ch <= 'я') or ch in 'ІіЎў' for ch in letters) and any(ch in _BE_EXCLUSIVE for ch in letters):
            return True
    elif target_lang == 'ko':
        if all(_is_hangul(ch) for ch in letters):
            return True

    return False


def _language_bucket(text):
    has_kana = False
    has_cjk = False
    has_hangul = False
    has_cyr = False
    has_lat = False
    has_non_ascii_lat = False
    has_ar = False
    has_he = False
    has_hi = False
    has_th = False
    has_el = False

    for ch in text:
        if not ch.isalpha():
            continue
        code = ord(ch)
        if _is_kana(ch):
            has_kana = True
        elif _is_cjk_ideograph(ch):
            has_cjk = True
        elif _is_hangul(ch):
            has_hangul = True
        elif ('А' <= ch <= 'я') or ch in 'ЁёІіЇїЄєҐґЎў':
            has_cyr = True
        elif ('A' <= ch <= 'Z') or ('a' <= ch <= 'z'):
            has_lat = True
        elif 0x0600 <= code <= 0x06FF or 0x0750 <= code <= 0x077F or 0x08A0 <= code <= 0x08FF:
            has_ar = True
        elif 0x0590 <= code <= 0x05FF:
            has_he = True
        elif 0x0900 <= code <= 0x097F:
            has_hi = True
        elif 0x0E00 <= code <= 0x0E7F:
            has_th = True
        elif 0x0370 <= code <= 0x03FF:
            has_el = True
        else:
            uname = unicodedata.name(ch, '')
            if uname.startswith('CYRILLIC'):
                has_cyr = True
            elif uname.startswith('LATIN'):
                has_lat = True
                has_non_ascii_lat = True
            elif uname.startswith('GREEK'):
                has_el = True

    if has_hangul:
        return 'hangul'
    if has_kana:
        return 'ja'
    if has_cjk:
        return 'zh'
    if has_ar:
        return 'ar'
    if has_he:
        return 'he'
    if has_hi:
        return 'hi'
    if has_th:
        return 'th'
    if has_el:
        return 'el'

    if has_cyr:
        if any(ch in _UK_CHARS for ch in text) or _UK_WORDS_RE.search(text):
            return 'cyr_uk'
        if any(ch in _BE_EXCLUSIVE for ch in text):
            return 'cyr_be'
        if any(ch in _RU_EXCLUSIVE for ch in text):
            return 'cyr_ru'
        return 'cyr_ambig'

    if has_lat:
        has_de = any(ch in _DE_DIAC for ch in text)
        has_fr = any(ch in _FR_DIAC for ch in text)
        has_es = any(ch in _ES_DIAC for ch in text)
        has_pt = any(ch in _PT_DIAC for ch in text)
        has_pl = any(ch in _PL_DIAC for ch in text)
        has_tr = any(ch in _TR_DIAC for ch in text)
        has_cs = any(ch in _CS_DIAC for ch in text)

        if has_pl:
            return 'lat_pl'
        if has_tr:
            return 'lat_tr'
        if has_cs:
            return 'lat_cs'
        if has_es:
            return 'lat_es'
        if has_pt:
            return 'lat_pt'
        if has_fr:
            return 'lat_fr'
        if has_de and not has_fr and not has_es and not has_pt:
            return 'lat_de'
        if _DE_WORDS_RE.search(text):
            return 'lat_de'
        if _FR_WORDS_RE.search(text):
            return 'lat_fr'
        if _ES_WORDS_RE.search(text):
            return 'lat_es'
        if _PT_WORDS_RE.search(text):
            return 'lat_pt'
        if _IT_WORDS_RE.search(text):
            return 'lat_it'
        if _PL_WORDS_RE.search(text):
            return 'lat_pl'
        if _TR_WORDS_RE.search(text):
            return 'lat_tr'
        if has_non_ascii_lat:
            return 'lat_diacritic'
        return 'lat_ascii'

    return 'other'


def _build_chunks(strings, target_lang, max_items=_MAX_CHUNK_ITEMS, max_chars=_MAX_CHUNK_CHARS, byte_limit=False):
    buckets = {}
    for text in strings:
        b = _language_bucket(text)
        buckets.setdefault(b, []).append(text)

    sep_bytes = len(_MM_BATCH_SEP.encode('utf-8')) if byte_limit else len(_BATCH_SEP)

    def _measure(s):
        return len(s.encode('utf-8')) if byte_limit else len(s)

    def _append_packed(out_chunks, bucket_name, group):
        cur = []
        cur_size = 0
        for text in group:
            t_size = _measure(text)
            add_size = t_size + (sep_bytes if cur else 0)
            if cur and (len(cur) >= max_items or cur_size + add_size > max_chars):
                out_chunks.append((bucket_name, cur))
                cur = []
                cur_size = 0
            cur.append(text)
            cur_size += t_size + (sep_bytes if len(cur) > 1 else 0)
        if cur:
            out_chunks.append((bucket_name, cur))

    chunks = []
    for bucket, items in buckets.items():
        if bucket == 'cyr_ambig':
            for idx, text in enumerate(items):
                chunks.append((f'cyr_ambig_{idx}', [text]))
            continue

        if bucket == 'lat_diacritic':
            if len(items) <= 6:
                for idx, text in enumerate(items):
                    chunks.append((f'lat_diacritic_{idx}', [text]))
            else:
                _append_packed(chunks, 'lat_diacritic', items)
            continue

        if bucket == 'lat_ascii' and target_lang == 'en':
            likely_en = []
            uncertain = []
            for text in items:
                if _COMMON_EN_WORDS_RE.search(text):
                    likely_en.append(text)
                else:
                    uncertain.append(text)
            for idx, text in enumerate(uncertain[:10]):
                chunks.append((f'lat_ascii_u_{idx}', [text]))
            rest = uncertain[10:]
            for group_name, group in (('lat_en_likely', likely_en), ('lat_ascii', rest)):
                if group:
                    _append_packed(chunks, group_name, group)
            continue

        _append_packed(chunks, bucket, items)

    return chunks


def _clients5_request(pool, query_text, target_lang):
    query = urllib.parse.urlencode({
        'client': 'dict-chrome-ex',
        'sl': 'auto',
        'tl': target_lang,
    })
    path = f'{_CLIENTS5_PATH}?{query}'
    body = urllib.parse.urlencode({'q': query_text}).encode('utf-8')
    headers = {
        'User-Agent': _BROWSER_UA,
        'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8',
        'Connection': 'keep-alive',
    }
    last_exc = None
    for attempt in range(2):
        conn = pool.get(_CLIENTS5_HOST, 6.0)
        try:
            conn.request('POST', path, body=body, headers=headers)
            resp = conn.getresponse()
            raw = resp.read()
            if resp.status in (302, 403, 429):
                raise _GoogleRateLimited(f'HTTP {resp.status} from Google clients5')
            if resp.status != 200:
                raise RuntimeError(f'HTTP {resp.status} from Google clients5')
            payload = json.loads(raw.decode('utf-8'))
            translated = ''
            detected = ''
            if isinstance(payload, dict) and 'sentences' in payload:
                sentences = payload.get('sentences') or []
                translated = ''.join(str(seg.get('trans') or '') for seg in sentences if isinstance(seg, dict))
                detected = str(payload.get('src') or '')
            elif isinstance(payload, list):
                parts = []
                for item in payload:
                    if isinstance(item, list) and item:
                        parts.append(str(item[0] or ''))
                        if not detected and len(item) > 1 and isinstance(item[1], str):
                            detected = item[1]
                    elif isinstance(item, str):
                        parts.append(item)
                translated = ''.join(parts)
            else:
                raise ValueError(f'Unexpected clients5 payload type: {type(payload).__name__}')
            return translated, detected
        except _GoogleRateLimited:
            pool.drop(_CLIENTS5_HOST)
            raise
        except (http.client.HTTPException, OSError) as exc:
            last_exc = exc
            pool.drop(_CLIENTS5_HOST)
            if attempt == 1:
                raise RuntimeError(f'Google clients5 request failed: {exc}') from exc
        except (ValueError, KeyError, IndexError, TypeError) as exc:
            raise RuntimeError(f'Invalid Google clients5 response: {exc}') from exc
    raise RuntimeError(f'Google clients5 request failed: {last_exc}')


def _gtx_request(pool, query_text, target_lang):
    body = urllib.parse.urlencode({
        'client': 'gtx',
        'sl': 'auto',
        'tl': target_lang,
        'dt': 't',
        'q': query_text,
    }).encode('utf-8')
    headers = {
        'User-Agent': _BROWSER_UA,
        'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8',
        'Connection': 'keep-alive',
    }
    last_exc = None
    for attempt in range(2):
        conn = pool.get(_GOOGLE_HOST, 6.0)
        try:
            conn.request('POST', _GOOGLE_PATH, body=body, headers=headers)
            resp = conn.getresponse()
            raw = resp.read()
            if resp.status in (302, 403, 429):
                raise _GoogleRateLimited(f'HTTP {resp.status} from Google Translate')
            if resp.status != 200:
                raise RuntimeError(f'HTTP {resp.status} from Google Translate')
            payload = json.loads(raw.decode('utf-8'))
            translated = ''.join(seg[0] for seg in (payload[0] or []) if seg and seg[0])
            detected = payload[2] if len(payload) > 2 and isinstance(payload[2], str) else ''
            return translated, detected
        except _GoogleRateLimited:
            pool.drop(_GOOGLE_HOST)
            raise
        except (http.client.HTTPException, OSError) as exc:
            last_exc = exc
            pool.drop(_GOOGLE_HOST)
            if attempt == 1:
                raise RuntimeError(f'Google Translate request failed: {exc}') from exc
        except (ValueError, KeyError, IndexError, TypeError) as exc:
            raise RuntimeError(f'Invalid Google Translate response: {exc}') from exc
    raise RuntimeError(f'Google Translate request failed: {last_exc}')


def _google_request(pool, query_text, target_lang, state=None):
    gtx_blocked = state['gtx_blocked'] if state is not None else None
    clients5_blocked = state['clients5_blocked'] if state is not None else None

    last_exc = None
    if gtx_blocked is None or not gtx_blocked.is_set():
        try:
            return _gtx_request(pool, query_text, target_lang)
        except _GoogleRateLimited as exc:
            last_exc = exc
            if gtx_blocked is not None:
                gtx_blocked.set()
            _set_endpoint_cooldown('gtx_until')

    if clients5_blocked is None or not clients5_blocked.is_set():
        try:
            return _clients5_request(pool, query_text, target_lang)
        except _GoogleRateLimited as exc:
            last_exc = exc
            if clients5_blocked is not None:
                clients5_blocked.set()
            _set_endpoint_cooldown('clients5_until')
            raise

    if last_exc is not None:
        raise last_exc
    raise _GoogleRateLimited('All Google Translate endpoints are on cooldown')


def _split_utf8_chunks(text, max_bytes=450):
    encoded = text.encode('utf-8')
    if len(encoded) <= max_bytes:
        return [text]
    parts = []
    cur = ''
    for word in text.split(' '):
        candidate = word if not cur else f'{cur} {word}'
        if len(candidate.encode('utf-8')) <= max_bytes:
            cur = candidate
        else:
            if cur:
                parts.append(cur)
            if len(word.encode('utf-8')) <= max_bytes:
                cur = word
            else:
                buf = ''
                for ch in word:
                    if len((buf + ch).encode('utf-8')) > max_bytes:
                        if buf:
                            parts.append(buf)
                        buf = ch
                    else:
                        buf += ch
                cur = buf
    if cur:
        parts.append(cur)
    return parts or [text]


def _mymemory_request(pool, query_text, target_lang):
    mm_target = 'he' if target_lang == 'iw' else target_lang
    query = urllib.parse.urlencode({
        'q': query_text,
        'langpair': f'autodetect|{mm_target}',
    })
    path = f'/get?{query}'
    headers = {'User-Agent': 'Mozilla/5.0', 'Connection': 'keep-alive'}
    last_exc = None
    resp_data = None
    for attempt in range(2):
        conn = pool.get(_MYMEMORY_HOST, 6.0)
        try:
            conn.request('GET', path, headers=headers)
            resp = conn.getresponse()
            raw = resp.read()
            if resp.status == 429:
                raise _QuotaExceededError('HTTP 429 from MyMemory')
            if resp.status != 200:
                raise RuntimeError(f'HTTP {resp.status} from MyMemory')
            resp_data = json.loads(raw.decode('utf-8'))
            break
        except (http.client.HTTPException, OSError) as exc:
            last_exc = exc
            pool.drop(_MYMEMORY_HOST)
            if attempt == 1:
                raise RuntimeError(f'MyMemory request failed: {exc}') from exc
        except (ValueError, KeyError, TypeError) as exc:
            raise RuntimeError(f'Invalid MyMemory response: {exc}') from exc
    if resp_data is None:
        raise RuntimeError(f'MyMemory request failed: {last_exc}')
    status = int(resp_data.get('responseStatus') or 0)
    details = str(resp_data.get('responseDetails') or '')
    details_upper = details.upper()
    if 'TWO DISTINCT LANGUAGES' in details_upper:
        raise _SameLanguageError(details)
    if (
        resp_data.get('quotaFinished')
        or status == 429
        or 'MYMEMORY WARNING' in details_upper
        or 'USED ALL AVAILABLE' in details_upper
    ):
        raise _QuotaExceededError(details or 'MyMemory quota exceeded')
    if status in (400, 403) and ('NO QUERY' in details_upper or 'INVALID' in details_upper):
        return query_text, target_lang
    if status != 200:
        raise RuntimeError(f'MyMemory error: {details or status}')
    rd = resp_data.get('responseData') or {}
    detected = str(rd.get('detectedLanguage') or '')
    tr_text = html.unescape(str(rd.get('translatedText') or '')).strip()
    if 'MYMEMORY WARNING:' in tr_text.upper():
        raise _QuotaExceededError(tr_text)
    if not tr_text:
        raise RuntimeError('MyMemory returned empty translation')
    return tr_text, detected


def _mymemory_fallback_one(pool, text, target_lang):
    segments = _split_utf8_chunks(text, max_bytes=450)
    translated_parts = []
    for seg in segments:
        try:
            tr_text, detected = _mymemory_request(pool, seg, target_lang)
        except _SameLanguageError:
            if len(segments) == 1:
                return text
            translated_parts.append(seg)
            continue
        if len(segments) == 1 and _same_lang(detected, target_lang):
            return text
        translated_parts.append(tr_text)
    result = ' '.join(translated_parts).strip()
    if result.lower() == text.strip().lower():
        return text
    return result or text


def _mymemory_batch_chunk(pool, bucket, chunk, target_lang):
    if len(chunk) == 1:
        return [_mymemory_fallback_one(pool, chunk[0], target_lang)]
    sanitized = [s.replace(_MARKER, _ALT_MARKER) for s in chunk]
    joined = _MM_BATCH_SEP.join(sanitized)
    if len(joined.encode('utf-8')) > 460:
        mid = len(chunk) // 2
        return (
            _mymemory_batch_chunk(pool, bucket, chunk[:mid], target_lang)
            + _mymemory_batch_chunk(pool, bucket, chunk[mid:], target_lang)
        )
    try:
        translated_all, detected = _mymemory_request(pool, joined, target_lang)
    except _SameLanguageError:
        if bucket == 'lat_en_likely' and target_lang == 'en':
            return list(chunk)
        mid = len(chunk) // 2
        return (
            _mymemory_batch_chunk(pool, bucket, chunk[:mid], target_lang)
            + _mymemory_batch_chunk(pool, bucket, chunk[mid:], target_lang)
        )
    parts = [p.strip() for p in translated_all.split(_MARKER)]
    if len(parts) == len(chunk):
        if _same_lang(detected, target_lang) and bucket != 'lat_ascii':
            return list(chunk)
        out = []
        for orig, part in zip(chunk, parts):
            if not part or part.lower() == orig.strip().lower():
                out.append(orig)
            else:
                out.append(part)
        return out

    mid = len(chunk) // 2
    return (
        _mymemory_batch_chunk(pool, bucket, chunk[:mid], target_lang)
        + _mymemory_batch_chunk(pool, bucket, chunk[mid:], target_lang)
    )


def _mymemory_translate_items_parallel(pool, bucket, items, target_lang, on_subchunk=None):
    sub_chunks = _build_chunks(
        items,
        target_lang,
        max_items=_MM_MAX_BATCH_ITEMS,
        max_chars=_MM_MAX_BATCH_BYTES,
        byte_limit=True,
    )
    if len(sub_chunks) == 1:
        b_name, ch = sub_chunks[0]
        res = dict(zip(ch, _mymemory_batch_chunk(pool, b_name, ch, target_lang)))
        if on_subchunk is not None:
            on_subchunk(res)
        return res

    out = {}
    with concurrent.futures.ThreadPoolExecutor(max_workers=min(_MM_MAX_WORKERS, len(sub_chunks))) as mm_ex:
        fut_to_ch = {
            mm_ex.submit(_mymemory_batch_chunk, pool, b_name, ch, target_lang): ch
            for b_name, ch in sub_chunks
        }
        for fut in concurrent.futures.as_completed(fut_to_ch):
            ch = fut_to_ch[fut]
            part = dict(zip(ch, fut.result()))
            out.update(part)
            if on_subchunk is not None:
                on_subchunk(part)
    return out


def _translate_google_chunk(pool, bucket, chunk, target_lang, state=None):
    sanitized = [s.replace(_MARKER, _ALT_MARKER) for s in chunk]
    if len(sanitized) == 1:
        translated, detected = _google_request(pool, sanitized[0], target_lang, state=state)
        if _same_lang(detected, target_lang):
            return [chunk[0]]
        cleaned = translated.replace(_INVISIBLE, '').strip()
        if not cleaned or cleaned.lower() == chunk[0].strip().lower():
            return [chunk[0]]
        return [cleaned]

    joined = _BATCH_SEP.join(sanitized)
    translated_all, detected = _google_request(pool, joined, target_lang, state=state)
    parts = [p.replace(_INVISIBLE, '').strip() for p in translated_all.split(_MARKER)]
    if len(parts) == len(chunk):
        if _same_lang(detected, target_lang) and bucket != 'lat_ascii':
            return list(chunk)
        out = []
        for orig, part in zip(chunk, parts):
            if not part or part.lower() == orig.strip().lower():
                out.append(orig)
            else:
                out.append(part)
        return out

    mid = len(chunk) // 2
    return (
        _translate_google_chunk(pool, bucket, chunk[:mid], target_lang, state=state)
        + _translate_google_chunk(pool, bucket, chunk[mid:], target_lang, state=state)
    )


def _translate_missing(missing, target_lang, on_chunk=None):
    if not missing:
        return {}

    total_missing = len(missing)
    results = {}
    res_lock = threading.Lock()
    done_count = [0]

    def _emit_patch(chunk_dict):
        if not chunk_dict:
            return
        with res_lock:
            results.update(chunk_dict)
            done_count[0] = len(results)
            cur_done = done_count[0]
        if on_chunk is not None:
            on_chunk(chunk_dict, cur_done, total_missing)

    pool = _ConnectionPool()
    gtx_cd, clients5_cd = _load_google_cooldowns()
    google_state = {
        'gtx_blocked': threading.Event(),
        'clients5_blocked': threading.Event(),
    }
    if gtx_cd:
        google_state['gtx_blocked'].set()
    if clients5_cd:
        google_state['clients5_blocked'].set()
    google_blocked = threading.Event()
    if gtx_cd and clients5_cd:
        google_blocked.set()

    succeeded_chunks = 0
    quota_error = None
    last_error = None

    try:
        workers = _MM_MAX_WORKERS if google_blocked.is_set() else _MAX_WORKERS
        with concurrent.futures.ThreadPoolExecutor(max_workers=workers) as ex:
            if google_blocked.is_set():
                mm_chunks = _build_chunks(
                    missing,
                    target_lang,
                    max_items=_MM_MAX_BATCH_ITEMS,
                    max_chars=_MM_MAX_BATCH_BYTES,
                    byte_limit=True,
                )
                fut_to_ch = {
                    ex.submit(_mymemory_batch_chunk, pool, b_name, ch, target_lang): ch
                    for b_name, ch in mm_chunks
                }
                for fut in concurrent.futures.as_completed(fut_to_ch):
                    ch = fut_to_ch[fut]
                    try:
                        chunk_dict = dict(zip(ch, fut.result()))
                        _emit_patch(chunk_dict)
                        succeeded_chunks += 1
                    except _QuotaExceededError as exc:
                        quota_error = exc
                        last_error = exc
                    except Exception as exc:
                        last_error = exc
            else:
                g_chunks = _build_chunks(missing, target_lang)

                def _run_chunk_or_fallback(b_name, ch):
                    if not google_blocked.is_set():
                        try:
                            chunk_dict = dict(zip(ch, _translate_google_chunk(pool, b_name, ch, target_lang, state=google_state)))
                            _emit_patch(chunk_dict)
                            return True
                        except _GoogleRateLimited:
                            if google_state['gtx_blocked'].is_set() and google_state['clients5_blocked'].is_set():
                                google_blocked.set()
                        except Exception:
                            pass
                    _mymemory_translate_items_parallel(pool, b_name, ch, target_lang, on_subchunk=_emit_patch)
                    return True

                if len(g_chunks) == 1:
                    b_name, ch = g_chunks[0]
                    try:
                        _run_chunk_or_fallback(b_name, ch)
                        succeeded_chunks += 1
                    except _QuotaExceededError as exc:
                        quota_error = exc
                        last_error = exc
                    except Exception as exc:
                        last_error = exc
                else:
                    futs = [
                        ex.submit(_run_chunk_or_fallback, b_name, ch)
                        for b_name, ch in g_chunks
                    ]
                    for fut in concurrent.futures.as_completed(futs):
                        try:
                            fut.result()
                            succeeded_chunks += 1
                        except _QuotaExceededError as exc:
                            quota_error = exc
                            last_error = exc
                        except Exception as exc:
                            last_error = exc
    finally:
        pool.close_all()

    if succeeded_chunks == 0 and missing:
        if quota_error is not None:
            raise quota_error
        if last_error is not None:
            raise last_error

    return results


def _emit(line, flush=True):
    sys.stdout.write(line + '\n')
    if flush:
        sys.stdout.flush()


def main():
    parser = argparse.ArgumentParser(description='Zero-daemon Screen Translator with OpenVINO OCR and chunk streaming.')
    parser.add_argument('-i', '--image', default=None, help='Path to full-screen screenshot image (PPM or PNG)')
    parser.add_argument('-l', '--lang', default='auto_screen', help='OCR language spec')
    parser.add_argument('-t', '--target', default='ru', help='Target translation language code (e.g. ru, en, ru_RU)')
    parser.add_argument('--screen-width', type=int, default=0, help='Logical screen width for coordinate scaling')
    parser.add_argument('--screen-height', type=int, default=0, help='Logical screen height for coordinate scaling')
    parser.add_argument('--cache-ocr', default=None, help='Save scaled OCR paragraphs JSON for instant re-translation')
    parser.add_argument('--from-ocr-cache', default=None, help='Reuse cached OCR paragraphs JSON and skip OCR')
    parser.add_argument('--no-translate-cache', action='store_true', help='Bypass persistent LRU translation cache')
    parser.add_argument('--stream-stages', action='store_true', help='Stream STAGE:/OCR_DONE:/PATCH:/DONE: progress lines')
    args = parser.parse_args()

    target_lang = _normalize_target_lang(args.target)
    scaled_paragraphs = None

    if args.from_ocr_cache and os.path.isfile(args.from_ocr_cache):
        try:
            with open(args.from_ocr_cache, 'r', encoding='utf-8') as f:
                cached = json.load(f)
            if isinstance(cached, list):
                scaled_paragraphs = cached
        except (OSError, ValueError):
            scaled_paragraphs = None

    if scaled_paragraphs is None:
        if not args.image:
            parser.error('--image is required unless a valid --from-ocr-cache is provided')
        if args.stream_stages:
            _emit('STAGE:ocr')
        try:
            if SCRIPT_DIR not in sys.path:
                sys.path.insert(0, SCRIPT_DIR)
            import ocr

            ocr_data = ocr.run_ocr_screen_direct(args.image, lang=args.lang)
        except Exception as exc:
            print(f'OCR failed: {exc}', file=sys.stderr)
            sys.exit(1)

        orig_w = float(ocr_data.get('width') or 0)
        orig_h = float(ocr_data.get('height') or 0)
        sx = (args.screen_width / orig_w) if (args.screen_width > 0 and orig_w > 0) else 1.0
        sy = (args.screen_height / orig_h) if (args.screen_height > 0 and orig_h > 0) else 1.0

        scaled_paragraphs = []
        for para in ocr_data.get('paragraphs', []):
            lx0 = round(float(para['x0']) * sx, 1)
            ly0 = round(float(para['y0']) * sy, 1)
            lx1 = round(float(para['x1']) * sx, 1)
            ly1 = round(float(para['y1']) * sy, 1)
            scaled_paragraphs.append({
                'text': para['text'],
                'horizontal': bool(para.get('horizontal', True)),
                'backgroundColor': para.get('backgroundColor', '#202020'),
                'textColor': para.get('textColor', '#ffffff'),
                'bgUniform': bool(para.get('bgUniform', True)),
                'fontSize': round(float(para.get('fontSize', 0.0)) * sy, 1),
                'bold': bool(para.get('bold', False)),
                'align': str(para.get('align', 'left')),
                'maxWidth': round(float(para.get('maxWidth', max(1.0, float(para['x1']) - float(para['x0'])))) * sx, 1),
                'lineCount': int(para.get('lineCount', 1)),
                'boundingBox': {
                    'vertices': [
                        {'x': lx0, 'y': ly0},
                        {'x': lx1, 'y': ly0},
                        {'x': lx1, 'y': ly1},
                        {'x': lx0, 'y': ly1},
                    ],
                },
            })

        if args.cache_ocr:
            try:
                _write_json_atomic(args.cache_ocr, scaled_paragraphs)
            except OSError:
                pass

    use_cache = not args.no_translate_cache
    cache = _load_translate_cache() if use_cache else {}
    translations = {}
    seen = set()
    missing = []
    for para in scaled_paragraphs:
        txt = para['text']
        if txt in seen or _should_skip_translation(txt, target_lang):
            continue
        seen.add(txt)
        ckey = f'{target_lang}\x00{txt}'
        if use_cache and ckey in cache:
            val = cache.pop(ckey)
            cache[ckey] = val
            translations[txt] = val
        else:
            missing.append(txt)

    if args.stream_stages:
        initial_paragraphs = [
            {**para, 'translatedText': translations.get(para['text'], para['text'])}
            for para in scaled_paragraphs
        ]
        _emit('OCR_DONE:' + json.dumps({'paragraphs': initial_paragraphs, 'pending': len(missing)}, ensure_ascii=False))

    if missing:
        if args.stream_stages:
            _emit('STAGE:translate')

        emit_lock = threading.Lock()

        def _on_chunk(chunk_dict, done_cnt, total_cnt):
            if args.stream_stages:
                with emit_lock:
                    _emit('PATCH:' + json.dumps({'translations': chunk_dict, 'done': done_cnt, 'total': total_cnt}, ensure_ascii=False))

        try:
            new_tr = _translate_missing(missing, target_lang, on_chunk=_on_chunk if args.stream_stages else None)
            translations.update(new_tr)
        except _QuotaExceededError as exc:
            print(f'Translation quota reached: {exc}', file=sys.stderr)
            sys.exit(3)
        except Exception as exc:
            print(f'Translation failed: {exc}', file=sys.stderr)
            sys.exit(2)

        if use_cache and new_tr:
            for txt, val in new_tr.items():
                ckey = f'{target_lang}\x00{txt}'
                cache.pop(ckey, None)
                cache[ckey] = val
            _save_translate_cache(cache)

    if args.stream_stages:
        _emit('DONE:{}')
    else:
        output_paragraphs = [
            {**para, 'translatedText': translations.get(para['text'], para['text'])}
            for para in scaled_paragraphs
        ]
        _emit(json.dumps({'paragraphs': output_paragraphs}, ensure_ascii=False))


if __name__ == '__main__':
    main()
