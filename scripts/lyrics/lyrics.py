#!/usr/bin/env python3
import hashlib
import json
import os
import re
import sys
import urllib.parse
from pathlib import Path

from mornye_lookup import (
    decode_local_url,
    format_quality,
    lookup_mornye_by_path,
    lookup_mornye_track_quality,
    norm_text as _norm_text,
    probe_file_quality,
)

CACHE_DIR = Path.home() / ".cache" / "quickshell" / "lyrics"
CACHE_VERSION = 9
CACHE_MAX_FILES = 300
BOIDU_BASES = ("https://api.betterlyrics.org", "https://lyrics-api.boidu.dev")
BOIDU_TIMEOUT = 2.5
LRCLIB_TIMEOUT = 4.0
USER_AGENT = "Mozilla/5.0"

_SKIP_ROLES = {"x-roman"}
_TIME_TAG_RE = re.compile(r"\[(\d+):(\d+(?:\.\d+)?)\]")
_WORD_TAG_RE = re.compile(r"<(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?>")
_VOICE_PREFIX_RE = re.compile(
    r"^(\s*(?:<\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?>\s*)*)(v[1-9]\d*):[ \t]*",
    re.IGNORECASE,
)
_BG_LINE_RE = re.compile(r"^\[bg:(.*)\]$", re.IGNORECASE)
_TR_LINE_RE = re.compile(r"^\[(?:tr|tl|trans):((?:\[\d+:\d+(?:\.\d+)?\]|[^\]])*)\]$", re.IGNORECASE)
_OFFSET_TAG_RE = re.compile(r"^\[offset\s*:\s*([+-]?\d+)\s*\]$", re.IGNORECASE)
_LRC_META_TAG_RE = re.compile(r"^\[[a-zA-Z][a-zA-Z0-9_-]*:.*\]$")
_INSTRUMENTAL_TAG_RE = re.compile(r"\[instrumental\s*:\s*(true|1|yes)\]", re.IGNORECASE)
_INSTRUMENTAL_EXACT_VALUES = {"instrumental", "[instrumental]", "(instrumental)", "♪ instrumental ♪"}
_INSTRUMENTAL_BOOL_VALUES = {"1", "true", "yes", "y", "instrumental"}


def _is_cjk_char(ch: str) -> bool:
    if not ch:
        return False
    cp = ord(ch)
    return (
        0x3040 <= cp <= 0x30FF
        or 0x3400 <= cp <= 0x4DBF
        or 0x4E00 <= cp <= 0x9FFF
        or 0xAC00 <= cp <= 0xD7AF
        or 0xF900 <= cp <= 0xFAFF
    )


def _cache_key(title: str, artist: str, duration: float) -> str:
    dur_bucket = int(round(max(0.0, duration) / 5.0))
    raw = f"{_norm_text(artist)}|{_norm_text(title)}|{dur_bucket}"
    return hashlib.md5(raw.encode("utf-8")).hexdigest()


def _read_cache(key: str, file_sig: str = ""):
    path = CACHE_DIR / f"{key}.json"
    if not path.is_file():
        return None
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
        if (
            isinstance(data, dict)
            and data.get("v") == CACHE_VERSION
            and data.get("status") in ("ok", "not_found", "instrumental")
            and data.get("file_sig", "") == file_sig
        ):
            try:
                os.utime(path, None)
            except OSError:
                pass
            return data
    except Exception:
        return None
    return None


def _write_cache(key: str, payload: dict, file_sig: str = "") -> None:
    try:
        CACHE_DIR.mkdir(parents=True, exist_ok=True)
        path = CACHE_DIR / f"{key}.json"
        to_store = dict(payload)
        to_store["v"] = CACHE_VERSION
        to_store["file_sig"] = file_sig
        tmp_path = path.with_suffix(".json.tmp")
        tmp_path.write_text(json.dumps(to_store, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
        os.replace(tmp_path, path)
        _prune_cache()
    except Exception:
        pass


def _prune_cache() -> None:
    try:
        files = [p for p in CACHE_DIR.iterdir() if p.is_file() and p.suffix == ".json"]
        if len(files) <= CACHE_MAX_FILES:
            return
        files.sort(key=lambda p: p.stat().st_mtime)
        for old in files[: len(files) - CACHE_MAX_FILES]:
            try:
                old.unlink()
            except OSError:
                pass
    except Exception:
        pass


def _ttml_seconds(value: str) -> float:
    s = (value or "").strip()
    if s.endswith("ms"):
        return float(s[:-2]) / 1000.0
    s = s.rstrip("s")
    total = 0.0
    for part in s.split(":"):
        total = total * 60.0 + float(part)
    return total


def _attr_value(elem, suffix: str) -> str:
    for k, v in elem.attrib.items():
        if k == suffix or k.endswith("}" + suffix) or k.endswith(":" + suffix):
            return v
    return ""


def _ts_from_groups(m_str: str, s_str: str, frac_str: str | None) -> float:
    base = int(m_str) * 60 + int(s_str)
    if frac_str:
        base += float("0." + frac_str)
    return base


def _vocal_text(content: str) -> tuple[str, str | None]:
    m = _VOICE_PREFIX_RE.match(content or "")
    if not m:
        return content, None
    prefix = re.sub(r"\s+", "", m.group(1) or "")
    voice_id = m.group(2).lower()
    return prefix + content[m.end():], voice_id


def _merge_words(built_words: list) -> list:
    if not built_words:
        return []
    merged = []
    for bw in built_words:
        if merged and not merged[-1]["sp"]:
            prev_w = merged[-1]["w"]
            curr_w = bw["w"]
            if prev_w and curr_w and not _is_cjk_char(prev_w[-1]) and not _is_cjk_char(curr_w[0]):
                merged[-1]["w"] = prev_w + curr_w
                pe = merged[-1]["e"]
                ce = bw["e"]
                if pe is not None and ce is not None:
                    merged[-1]["e"] = round(max(pe, ce), 3)
                elif ce is not None:
                    merged[-1]["e"] = round(ce, 3)
                merged[-1]["sp"] = bw["sp"]
                continue
        merged.append({
            "w": bw["w"],
            "t": round(bw["t"], 3),
            "e": round(bw["e"], 3) if bw["e"] is not None else None,
            "sp": bw["sp"],
        })
    if merged:
        merged[-1]["sp"] = False
    return merged


def _parse_lrc_words(content: str) -> list:
    matches = list(_WORD_TAG_RE.finditer(content or ""))
    if not matches:
        return []
    built_words = []
    for i, m in enumerate(matches):
        try:
            wt = _ts_from_groups(m.group(1), m.group(2), m.group(3))
        except ValueError:
            continue
        start = m.end()
        end = matches[i + 1].start() if i + 1 < len(matches) else len(content)
        seg = content[start:end]
        if seg.strip() == "":
            # Closing timestamp or standalone whitespace tag
            if built_words:
                prev = built_words[-1]
                if prev["e"] is None and wt >= prev["t"]:
                    prev["e"] = round(wt, 3)
                if any(ch.isspace() for ch in seg):
                    prev["sp"] = True
            continue
        sp = seg.endswith((" ", "\t"))
        built_words.append({"w": seg.strip(), "t": round(wt, 3), "e": None, "sp": sp})

    for i in range(len(built_words) - 1):
        if built_words[i]["e"] is None and built_words[i + 1]["t"] > built_words[i]["t"]:
            built_words[i]["e"] = built_words[i + 1]["t"]

    return _merge_words(built_words)


def _append_translation(entry: dict, text: str) -> None:
    cleaned = re.sub(r"\s+", " ", (text or "")).strip()
    if not cleaned:
        return
    existing = (entry.get("translation") or "").strip()
    if not existing:
        entry["translation"] = cleaned
    elif cleaned not in existing.splitlines():
        entry["translation"] = existing + "\n" + cleaned


def _primary_script(text: str) -> str:
    counts = {}
    for ch in text or "":
        if not ch.isalpha():
            continue
        cp = ord(ch)
        if 0x0400 <= cp <= 0x052F:
            sc = "cyrillic"
        elif 0x0041 <= cp <= 0x024F or 0x1E00 <= cp <= 0x1EFF:
            sc = "latin"
        elif 0x3040 <= cp <= 0x30FF:
            sc = "kana"
        elif 0x3400 <= cp <= 0x4DBF or 0x4E00 <= cp <= 0x9FFF or 0xF900 <= cp <= 0xFAFF:
            sc = "cjk"
        elif 0xAC00 <= cp <= 0xD7AF:
            sc = "hangul"
        elif 0x0600 <= cp <= 0x06FF:
            sc = "arabic"
        elif 0x0370 <= cp <= 0x03FF:
            sc = "greek"
        else:
            sc = "other"
        counts[sc] = counts.get(sc, 0) + 1
    if not counts:
        return ""
    if counts.get("kana", 0) > 0:
        return "kana"
    return max(counts.items(), key=lambda kv: kv[1])[0]


def _merge_same_timestamp_translations(lines: list) -> list:
    if len(lines) < 2:
        return lines

    # Build consecutive groups while preserving empty/gap/bg rows in place.
    items = []
    total_groups = 0
    multi_groups = 0
    i = 0
    n = len(lines)
    while i < n:
        ln = lines[i]
        txt = (ln.get("text") or "").strip()
        if ln.get("gap") or ln.get("bg") or not txt or float(ln.get("time", -1)) < 0:
            items.append(("raw", ln))
            i += 1
            continue
        group = [ln]
        j = i + 1
        while j < n:
            cand = lines[j]
            ctxt = (cand.get("text") or "").strip()
            if cand.get("gap") or cand.get("bg") or not ctxt or float(cand.get("time", -1)) < 0:
                break
            if abs(float(cand["time"]) - float(group[0]["time"])) > 0.005:
                break
            if (
                group[0].get("hasVoice")
                and cand.get("hasVoice")
                and group[0].get("v2") != cand.get("v2")
            ):
                break
            group.append(cand)
            j += 1
        total_groups += 1
        distinct = {g["text"].strip() for g in group if (g.get("text") or "").strip()}
        if len(distinct) >= 2:
            multi_groups += 1
        items.append(("group", group))
        i = j

    bilingual_track = (multi_groups >= 2 and total_groups > 0 and (multi_groups / total_groups) >= 0.30)
    out = []
    vgroup_remap = {}
    for kind, val in items:
        if kind == "raw":
            out.append(val)
            continue
        group = val
        if len(group) == 1:
            out.append(group[0])
            continue
        primary = group[0]
        p_txt = (primary.get("text") or "").strip()
        p_script = _primary_script(p_txt)
        sec_scripts = {_primary_script(g.get("text") or "") for g in group[1:]}
        cross_script = bool(p_script and any(s and s != p_script for s in sec_scripts))
        if not (bilingual_track or cross_script):
            out.extend(group)
            continue

        merged_primary = dict(primary)
        p_vg = merged_primary.get("vocalGroup")
        for g in group[1:]:
            g_txt = (g.get("text") or "").strip()
            if g_txt and g_txt != p_txt:
                _append_translation(merged_primary, g_txt)
            if g.get("translation"):
                for sub_tr in str(g["translation"]).splitlines():
                    _append_translation(merged_primary, sub_tr)
            g_vg = g.get("vocalGroup")
            if p_vg is not None and g_vg is not None and g_vg != p_vg:
                vgroup_remap[g_vg] = p_vg
        out.append(merged_primary)

    if vgroup_remap:
        for ln in out:
            if ln.get("bg") and ln.get("vocalGroup") in vgroup_remap:
                ln["vocalGroup"] = vgroup_remap[ln["vocalGroup"]]
    return out


def _parse_ttml(ttml: str):
    if not ttml or "<" not in ttml:
        return [], False
    import xml.etree.ElementTree as ET
    try:
        root = ET.fromstring(ttml)
    except ET.ParseError:
        return [], False

    head_translations = {}
    for elem in root.iter():
        local = elem.tag.split("}")[-1].split(":")[-1].lower()
        if local != "translation":
            continue
        for child in elem:
            clocal = child.tag.split("}")[-1].split(":")[-1].lower()
            if clocal != "text":
                continue
            ref = (child.get("for") or "").strip()
            if not ref:
                continue
            t_txt = re.sub(r"\s+", " ", "".join(child.itertext())).strip()
            if t_txt:
                bucket = head_translations.setdefault(ref, [])
                if t_txt not in bucket:
                    bucket.append(t_txt)

    lines = []
    any_word_synced = False
    next_vocal_group = 0

    for p in root.iter():
        if not (p.tag.endswith("}p") or p.tag == "p"):
            continue
        begin_attr = p.get("begin")
        if begin_attr is None:
            continue
        try:
            p_begin = _ttml_seconds(begin_attr)
        except ValueError:
            continue
        end_attr = p.get("end")
        p_end = None
        if end_attr is not None:
            try:
                p_end = _ttml_seconds(end_attr)
            except ValueError:
                p_end = None

        inherited_voice = _attr_value(p, "agent").lower()
        p_key = (_attr_value(p, "key") or _attr_value(p, "id")).strip()
        p_translations = list(head_translations.get(p_key, [])) if p_key else []
        # Ordered runs: list of {"voice": str, "bg": bool, "frags": [(text, t, e)]}
        runs = []

        def add_fragment(raw_text, voice, is_bg, f_begin, f_end):
            if not raw_text:
                return
            txt = re.sub(r"\s+", " ", raw_text)
            run = None
            for cand in runs:
                if cand["voice"] == voice and cand["bg"] == is_bg:
                    run = cand
                    break
            if run is None or not run["frags"] or run["frags"][-1][0].endswith(" "):
                txt = txt.lstrip()
            if not txt:
                return
            if run is None:
                if txt.strip() == "":
                    return
                run = {"voice": voice, "bg": is_bg, "frags": []}
                runs.append(run)
            frags = run["frags"]
            if frags and (txt.strip() == "" or (f_begin == frags[-1][1] and f_end == frags[-1][2])):
                prev_txt, prev_b, prev_e = frags[-1]
                frags[-1] = (prev_txt + txt, prev_b, prev_e)
            else:
                frags.append((txt, f_begin, f_end))

        def visit(elem, voice, is_bg, w_begin, w_end):
            is_p = elem is p
            if not is_p:
                role = _attr_value(elem, "role").lower()
                if role in _SKIP_ROLES:
                    return
                if role == "x-translation":
                    t_txt = re.sub(r"\s+", " ", "".join(elem.itertext())).strip()
                    if t_txt and t_txt not in p_translations:
                        p_translations.append(t_txt)
                    return
                next_bg = is_bg or (role == "x-bg")
                el_voice = _attr_value(elem, "agent").lower() or voice
                b_attr = elem.get("begin")
                e_attr = elem.get("end")
                try:
                    cur_b = _ttml_seconds(b_attr) if b_attr is not None else w_begin
                except ValueError:
                    cur_b = w_begin
                try:
                    cur_e = _ttml_seconds(e_attr) if e_attr is not None else w_end
                except ValueError:
                    cur_e = w_end
            else:
                next_bg = is_bg
                el_voice = voice
                cur_b = w_begin
                cur_e = w_end

            if elem.text:
                add_fragment(elem.text, el_voice, next_bg, cur_b, cur_e)
            for child in elem:
                visit(child, el_voice, next_bg, cur_b, cur_e)
                if child.tail:
                    add_fragment(child.tail, el_voice, next_bg, cur_b, cur_e)

        visit(p, inherited_voice, False, None, None)

        non_empty_runs = []
        for r in runs:
            r_text = "".join(f[0] for f in r["frags"]).strip()
            if r_text:
                r["text"] = r_text
                non_empty_runs.append(r)

        if not non_empty_runs:
            lines.append({
                "time": round(p_begin, 3),
                "end": round(p_begin, 3),
                "text": "",
                "v2": inherited_voice == "v2",
                "hasVoice": bool(inherited_voice),
                "bg": False,
                "vocalGroup": None,
                "gap": False,
                "_known_end": None,
            })
            continue

        lead_groups = {}
        first_lead_run = None
        for r in non_empty_runs:
            if not r["bg"]:
                gid = next_vocal_group
                next_vocal_group += 1
                lead_groups[id(r)] = gid
                if first_lead_run is None:
                    first_lead_run = r

        has_lead_run = any(not r["bg"] for r in non_empty_runs)
        tr_attached = False
        for r in non_empty_runs:
            frags = r["frags"]
            words = []
            if all(f[1] is not None for f in frags):
                built = []
                for idx, (ftxt, fb, fe) in enumerate(frags):
                    sp = ftxt.endswith((" ", "\t"))
                    stripped = ftxt.strip()
                    if not stripped:
                        if built:
                            built[-1]["sp"] = True
                        continue
                    we = round(fe, 3) if (fe is not None and fe >= fb) else None
                    built.append({"w": stripped, "t": round(fb, 3), "e": we, "sp": sp})
                words = _merge_words(built)

            if words:
                any_word_synced = True

            line_begin = p_begin if len(non_empty_runs) == 1 else (words[0]["t"] if words else p_begin)
            if len(non_empty_runs) == 1:
                line_end = p_end
            else:
                last_w_end = words[-1]["e"] if words else None
                line_end = last_w_end if last_w_end is not None else p_end

            if r["bg"]:
                matched_lead = None
                for cand in non_empty_runs:
                    if not cand["bg"] and cand["voice"] == r["voice"]:
                        matched_lead = cand
                        break
                if matched_lead is None:
                    matched_lead = first_lead_run
                if matched_lead is not None:
                    vgroup = lead_groups[id(matched_lead)]
                else:
                    vgroup = lines[-1].get("vocalGroup") if lines else None
            else:
                vgroup = lead_groups[id(r)]

            entry = {
                "time": round(line_begin, 3),
                "end": round(line_end, 3) if line_end is not None else round(line_begin + 3.0, 3),
                "text": r["text"],
                "v2": r["voice"] == "v2",
                "hasVoice": bool(r["voice"]),
                "bg": r["bg"],
                "vocalGroup": vgroup,
                "gap": False,
                "_known_end": round(line_end, 3) if line_end is not None else None,
            }
            if p_translations and not tr_attached and (not r["bg"] or not has_lead_run):
                for tr_txt in p_translations:
                    _append_translation(entry, tr_txt)
                tr_attached = True
            if words:
                entry["words"] = words
            lines.append(entry)

    lines.sort(key=lambda x: x["time"])
    lines = _merge_same_timestamp_translations(lines)
    return lines, any_word_synced


def _parse_lrc(lrc_text: str):
    lines = []
    any_word_synced = False
    offset_ms = 0
    next_vocal_group = 0

    for raw in (lrc_text or "").splitlines():
        raw = raw.strip()
        if not raw:
            continue
        off_m = _OFFSET_TAG_RE.match(raw)
        if off_m:
            try:
                offset_ms = int(off_m.group(1))
            except ValueError:
                pass
            continue

        tr_m = _TR_LINE_RE.match(raw)
        if tr_m:
            tr_work = tr_m.group(1).strip()
            tr_work = _TIME_TAG_RE.sub("", tr_work)
            tr_work = _WORD_TAG_RE.sub("", tr_work).strip()
            if tr_work and lines:
                _append_translation(lines[-1], tr_work)
            continue

        bg_m = _BG_LINE_RE.match(raw)
        if bg_m:
            is_bg = True
            work = bg_m.group(1).strip()
        else:
            is_bg = False
            work = raw

        if not is_bg and _LRC_META_TAG_RE.match(work) and not _TIME_TAG_RE.search(work):
            continue

        matches = list(_TIME_TAG_RE.finditer(work))
        if not matches:
            if is_bg and lines:
                content, voice_id = _vocal_text(work)
                words = _parse_lrc_words(content)
                clean_text = _WORD_TAG_RE.sub("", content).strip()
                if clean_text:
                    if words:
                        any_word_synced = True
                    prev = lines[-1]
                    bg_t = words[0]["t"] if words else prev["time"]
                    bg_known_end = (
                        words[-1]["e"]
                        if (words and words[-1]["e"] is not None)
                        else prev.get("_known_end")
                    )
                    entry = {
                        "time": round(bg_t, 3),
                        "end": round(bg_known_end, 3) if bg_known_end is not None else round(bg_t + 3.0, 3),
                        "text": clean_text,
                        "v2": (voice_id == "v2") if voice_id else prev.get("v2", False),
                        "hasVoice": bool(voice_id) or prev.get("hasVoice", False),
                        "bg": True,
                        "vocalGroup": prev.get("vocalGroup"),
                        "gap": False,
                        "_known_end": round(bg_known_end, 3) if bg_known_end is not None else None,
                    }
                    if words:
                        entry["words"] = words
                    lines.append(entry)
            continue

        body = work[matches[-1].end():].strip()
        content, voice_id = _vocal_text(body)
        words = _parse_lrc_words(content)
        if words:
            any_word_synced = True
        clean_text = _WORD_TAG_RE.sub("", content).strip()
        known_end = words[-1]["e"] if (words and words[-1]["e"] is not None) else None

        for m in matches:
            try:
                ts = int(m.group(1)) * 60 + float(m.group(2))
            except ValueError:
                continue
            prev_group = lines[-1].get("vocalGroup") if lines else None
            prev_v2 = lines[-1].get("v2", False) if lines else False
            prev_has_voice = lines[-1].get("hasVoice", False) if lines else False
            if is_bg:
                vgroup = prev_group
            else:
                vgroup = next_vocal_group
                next_vocal_group += 1
            entry = {
                "time": round(ts, 3),
                "end": round(known_end, 3) if known_end is not None else (round(ts + 3.0, 3) if clean_text else round(ts, 3)),
                "text": clean_text,
                "v2": (voice_id == "v2") if voice_id else (prev_v2 if is_bg else False),
                "hasVoice": bool(voice_id) or (prev_has_voice if is_bg else False),
                "bg": is_bg,
                "vocalGroup": vgroup,
                "gap": False,
                "_known_end": round(known_end, 3) if known_end is not None else None,
            }
            if words:
                entry["words"] = [dict(w) for w in words] if len(matches) > 1 else words
            lines.append(entry)

    if offset_ms != 0:
        shift = -offset_ms / 1000.0
        for line in lines:
            line["time"] = round(max(0.0, line["time"] + shift), 3)
            line["end"] = round(max(0.0, line["end"] + shift), 3)
            if line.get("_known_end") is not None:
                line["_known_end"] = round(max(0.0, line["_known_end"] + shift), 3)
            if line.get("words"):
                for w in line["words"]:
                    w["t"] = round(max(0.0, w["t"] + shift), 3)
                    if w["e"] is not None:
                        w["e"] = round(max(0.0, w["e"] + shift), 3)

    lines.sort(key=lambda x: x["time"])
    lines = _merge_same_timestamp_translations(lines)
    return lines, any_word_synced


def _parse_plain(plain_text: str):
    lines = []
    for raw in (plain_text or "").splitlines():
        txt = raw.strip()
        if not txt:
            continue
        lines.append({
            "time": -1,
            "end": -1,
            "text": txt,
            "v2": False,
            "hasVoice": False,
            "bg": False,
            "knownEnd": False,
            "gap": False,
        })
    return lines


def _next_lead_boundary(timeline: list, idx: int):
    start = timeline[idx]["time"]
    for j in range(idx + 1, len(timeline)):
        cand = timeline[j]
        if not cand.get("bg") and cand["time"] > start:
            return cand["time"]
    return None


def _estimated_final_word_end(words: list, next_t, near_gap: float = 4.0) -> float:
    start = words[-1]["t"]
    paces = []
    for i in range(len(words) - 1):
        we = words[i]["e"] if words[i]["e"] is not None else words[i + 1]["t"]
        diff = we - words[i]["t"]
        if diff > 0:
            paces.append(diff)
    paces.sort()
    pace = paces[len(paces) // 2] if paces else 0.6
    estimate = start + max(0.7, min(3.0, pace * 2.5))
    if next_t is None:
        return estimate
    if next_t <= start:
        return start + max(0.15, min(0.4, pace))
    if (next_t - start) <= near_gap:
        return next_t
    return estimate


def _insert_gaps(lines: list) -> list:
    if not lines:
        return []
    minimum_gap = 3.0
    timeline = []
    gap_start = None
    latest_vocal_end = None

    for line in lines:
        txt = (line.get("text") or "").strip()
        t = float(line.get("time", 0.0))
        if not txt:
            if gap_start is None:
                gap_start = t
            continue

        start = 0.0 if not timeline else gap_start
        if start is not None and latest_vocal_end is not None and start < latest_vocal_end:
            start = latest_vocal_end
        if start is not None and (t - start) >= minimum_gap:
            timeline.append({
                "time": round(start, 3),
                "end": round(t, 3),
                "text": "",
                "v2": False,
                "hasVoice": False,
                "bg": False,
                "vocalGroup": None,
                "knownEnd": True,
                "gap": True,
                "_known_end": round(t, 3),
            })

        timeline.append(dict(line))

        known_end = line.get("_known_end")
        words = line.get("words") or []
        if words:
            last_w = words[-1]
            we = last_w.get("e")
            wt = last_w.get("t", t)
            if we is not None and (known_end is None or we > known_end):
                known_end = we
            if known_end is not None and known_end < wt:
                known_end = None
        if known_end is not None and known_end < t:
            known_end = None
        gap_start = known_end
        if known_end is not None and (latest_vocal_end is None or known_end > latest_vocal_end):
            latest_vocal_end = known_end

    return timeline


def _apply_display_ends(timeline: list) -> list:
    if not timeline:
        return []
    for i, line in enumerate(timeline):
        if line.get("gap"):
            line.pop("_known_end", None)
            line["knownEnd"] = True
            continue
        known_end = line.pop("_known_end", None)
        words = line.get("words")
        if words:
            wn = len(words)
            for j in range(wn - 1):
                w = words[j]
                nxt_t = words[j + 1]["t"]
                if w["e"] is None:
                    w["e"] = round(max(w["t"], nxt_t), 3)
                elif w["e"] - w["t"] < 0.14:
                    w["e"] = round(max(w["e"], min(nxt_t, w["t"] + 0.25)), 3)
            last = words[-1]
            if last["e"] is None or last["e"] <= last["t"]:
                if known_end is not None and known_end > last["t"]:
                    last["e"] = round(known_end, 3)
                else:
                    nxt = _next_lead_boundary(timeline, i)
                    last["e"] = round(_estimated_final_word_end(words, nxt), 3)
            last["e"] = round(max(last["e"], last["t"] + 0.16), 3)
            line["end"] = round(max(known_end or 0.0, last["e"]), 3)
            line["knownEnd"] = True
        else:
            if known_end is not None and known_end > line["time"]:
                line["end"] = round(known_end, 3)
                line["knownEnd"] = True
            else:
                nxt = _next_lead_boundary(timeline, i)
                line["end"] = (
                    round(min(nxt, line["time"] + 5.0), 3)
                    if nxt is not None
                    else round(line["time"] + 3.0, 3)
                )
                line["knownEnd"] = False
    return timeline


def _is_instrumental_text(raw_text: str) -> bool:
    txt = (raw_text or "").strip()
    if not txt:
        return False
    has_marker = bool(_INSTRUMENTAL_TAG_RE.search(txt))
    cleaned_lines = []
    for raw_line in txt.splitlines():
        line = raw_line.strip()
        if not line:
            continue
        if _LRC_META_TAG_RE.match(line):
            continue
        line = _TIME_TAG_RE.sub("", line).strip()
        if line:
            cleaned_lines.append(line)
    if has_marker and not cleaned_lines:
        return True
    if cleaned_lines:
        joined = re.sub(r"\s+", " ", " ".join(cleaned_lines)).strip().lower()
        if joined in _INSTRUMENTAL_EXACT_VALUES:
            return True
    return False


def _is_instrumental_tag_map(tag_dicts: list) -> bool:
    for td in tag_dicts:
        for k, v in td.items():
            kl = k.lower()
            vl = str(v).strip().lower()
            if kl == "instrumental" and vl in _INSTRUMENTAL_BOOL_VALUES:
                return True
            if kl == "genre" and vl == "instrumental":
                return True
    return False


def _parse_any_lyrics(raw_text: str):
    txt = (raw_text or "").strip()
    if not txt:
        return None
    if _is_instrumental_text(txt):
        return {"status": "instrumental", "synced": False, "wordSynced": False, "lines": []}
    if "<tt" in txt[:400].lower() and "</tt>" in txt.lower():
        lines, word_synced = _parse_ttml(txt)
        if lines:
            return {"status": "ok", "synced": True, "wordSynced": word_synced, "lines": _apply_display_ends(_insert_gaps(lines))}
    if _TIME_TAG_RE.search(txt):
        lines, word_synced = _parse_lrc(txt)
        if lines:
            return {"status": "ok", "synced": True, "wordSynced": word_synced, "lines": _apply_display_ends(_insert_gaps(lines))}
    plain = _parse_plain(txt)
    if plain:
        return {"status": "ok", "synced": False, "wordSynced": False, "lines": plain}
    return None


def _read_local_lyrics(file_path: str):
    if not file_path:
        return None
    p = Path(file_path)
    if not p.is_file():
        return None

    for ext in (".mlrc", ".ttml", ".lrc"):
        sidecar = p.with_suffix(ext)
        if sidecar.is_file():
            try:
                content = sidecar.read_text(encoding="utf-8", errors="ignore")
                parsed = _parse_any_lyrics(content)
                if parsed:
                    return parsed
            except Exception:
                pass

    try:
        import subprocess

        proc = subprocess.run(
            [
                "ffprobe",
                "-v",
                "quiet",
                "-show_entries",
                "format_tags:stream_tags",
                "-of",
                "json",
                str(p),
            ],
            capture_output=True,
            text=True,
            timeout=2.0,
            check=False,
        )
        if proc.returncode == 0 and proc.stdout:
            data = json.loads(proc.stdout)
            tag_dicts = []
            fmt_tags = (data.get("format") or {}).get("tags")
            if isinstance(fmt_tags, dict):
                tag_dicts.append(fmt_tags)
            for st in data.get("streams") or []:
                st_tags = st.get("tags") if isinstance(st, dict) else None
                if isinstance(st_tags, dict):
                    tag_dicts.append(st_tags)
            instrumental_hit = False
            for td in tag_dicts:
                for key_target in ("syncedlyrics", "lyrics", "uslt", "unsyncedlyrics"):
                    for k, v in td.items():
                        kl = k.lower()
                        if kl == key_target or kl.startswith(key_target + "-") or kl.endswith("_" + key_target):
                            parsed = _parse_any_lyrics(str(v))
                            if parsed:
                                if parsed.get("status") == "instrumental":
                                    instrumental_hit = True
                                else:
                                    return parsed
            if instrumental_hit or _is_instrumental_tag_map(tag_dicts):
                return {"status": "instrumental", "synced": False, "wordSynced": False, "lines": []}
    except Exception:
        pass
    return None


def _is_match(d: dict, title: str, artist: str, require_synced: bool = True, allow_instrumental: bool = False) -> bool:
    if allow_instrumental and d.get("instrumental") is True:
        pass
    elif require_synced and not d.get("syncedLyrics"):
        return False
    elif not require_synced and not d.get("syncedLyrics") and not d.get("plainLyrics"):
        return False
    r_title = (d.get("trackName") or "").lower()
    r_artist = (d.get("artistName") or "").lower()
    t = title.lower()
    a = artist.lower()
    title_match = (
        t in r_title
        or r_title in t
        or any(word in r_title for word in t.split() if len(word) > 3)
    )
    artist_match = (
        a in r_artist
        or r_artist in a
        or any(word in r_artist for word in a.split() if len(word) > 3)
    )
    return title_match and artist_match


_IPV4_PATCHED = False


def _prefer_ipv4() -> None:
    global _IPV4_PATCHED
    if _IPV4_PATCHED:
        return
    _IPV4_PATCHED = True
    import socket

    orig_getaddrinfo = socket.getaddrinfo

    def _ipv4_first(host, port, family=0, type=0, proto=0, flags=0):
        res = orig_getaddrinfo(host, port, family, type, proto, flags)
        if family == 0:
            res.sort(key=lambda r: 0 if r[0] == socket.AF_INET else 1)
        return res

    socket.getaddrinfo = _ipv4_first


def _fetch_boidu(title: str, artist: str, duration: float):
    import urllib.error
    import urllib.request
    query = f"/getLyrics?s={urllib.parse.quote(title)}&a={urllib.parse.quote(artist)}"
    if duration > 0:
        query += f"&d={int(duration)}"
    for base in BOIDU_BASES:
        try:
            req = urllib.request.Request(base + query, headers={"User-Agent": USER_AGENT})
            with urllib.request.urlopen(req, timeout=BOIDU_TIMEOUT) as r:
                data = json.loads(r.read().decode("utf-8"))
            ttml = data.get("ttml") or ""
            lines, word_synced = _parse_ttml(ttml)
            if len(lines) >= 2:
                return {
                    "status": "ok",
                    "synced": True,
                    "wordSynced": word_synced,
                    "lines": _apply_display_ends(_insert_gaps(lines)),
                }
        except urllib.error.HTTPError as e:
            if e.code in (401, 403, 404):
                break
            continue
        except Exception:
            continue
    return None


def _fetch_lrclib(title: str, artist: str, duration: float):
    import urllib.request
    urls = [
        f"https://lrclib.net/api/get?track_name={urllib.parse.quote(title)}&artist_name={urllib.parse.quote(artist)}&duration={int(duration)}",
        f"https://lrclib.net/api/search?track_name={urllib.parse.quote(title)}&artist_name={urllib.parse.quote(artist)}",
        f"https://lrclib.net/api/search?q={urllib.parse.quote(title + ' ' + artist)}",
    ]
    plain_candidate = None
    instrumental_hit = False
    for url in urls:
        try:
            req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
            with urllib.request.urlopen(req, timeout=LRCLIB_TIMEOUT) as r:
                data = json.loads(r.read().decode("utf-8"))
            items = data if isinstance(data, list) else [data]
            for d in items:
                if not isinstance(d, dict):
                    continue
                if _is_match(d, title, artist, require_synced=True):
                    lines, word_synced = _parse_lrc(d["syncedLyrics"])
                    if lines:
                        return {
                            "status": "ok",
                            "synced": True,
                            "wordSynced": word_synced,
                            "lines": _apply_display_ends(_insert_gaps(lines)),
                        }
                elif d.get("instrumental") is True and _is_match(d, title, artist, require_synced=False, allow_instrumental=True):
                    instrumental_hit = True
                elif plain_candidate is None and _is_match(d, title, artist, require_synced=False):
                    plain = _parse_plain(d.get("plainLyrics") or "")
                    if plain:
                        plain_candidate = {
                            "status": "ok",
                            "synced": False,
                            "wordSynced": False,
                            "lines": plain,
                        }
        except Exception:
            continue
    if plain_candidate is not None:
        return plain_candidate
    if instrumental_hit:
        return {"status": "instrumental", "synced": False, "wordSynced": False, "lines": []}
    return None


def _fetch_online(title: str, artist: str, duration: float):
    _prefer_ipv4()
    import threading

    boidu_res = [None]
    lrclib_res = [None]

    def run_boidu():
        boidu_res[0] = _fetch_boidu(title, artist, duration)

    def run_lrclib():
        lrclib_res[0] = _fetch_lrclib(title, artist, duration)

    t_boidu = threading.Thread(target=run_boidu, daemon=True)
    t_lrclib = threading.Thread(target=run_lrclib, daemon=True)
    t_boidu.start()
    t_lrclib.start()

    t_boidu.join()
    if boidu_res[0] is not None:
        return boidu_res[0]
    t_lrclib.join()
    return lrclib_res[0]


def _file_signature(file_path: str) -> str:
    if not file_path:
        return ""
    try:
        st = Path(file_path).stat()
        return f"{st.st_mtime_ns}:{st.st_size}"
    except OSError:
        return ""


def _emit(payload: dict) -> None:
    print(json.dumps(payload, ensure_ascii=False, separators=(",", ":")), flush=True)


def _parse_args(argv: list[str]):
    no_cache = False
    allow_mornye = True
    with_quality = False
    raw_url = ""
    album = ""
    pos_args = []
    i = 0
    while i < len(argv):
        arg = argv[i]
        if arg == "--no-cache":
            no_cache = True
        elif arg == "--no-mornye":
            allow_mornye = False
        elif arg == "--with-quality":
            with_quality = True
        elif arg == "--url" and i + 1 < len(argv):
            raw_url = argv[i + 1]
            i += 1
        elif arg.startswith("--url="):
            raw_url = arg[6:]
        elif arg == "--album" and i + 1 < len(argv):
            album = argv[i + 1]
            i += 1
        elif arg.startswith("--album="):
            album = arg[8:]
        else:
            pos_args.append(arg)
        i += 1
    return pos_args, no_cache, allow_mornye, raw_url, album, with_quality


def main():
    pos_args, no_cache, allow_mornye, raw_url, album, with_quality = _parse_args(sys.argv[1:])
    if len(pos_args) < 3:
        _emit({"status": "no_info", "synced": False, "wordSynced": False, "lines": []})
        return

    title = pos_args[0].strip()
    artist = pos_args[1].strip()
    try:
        duration = float(pos_args[2])
    except ValueError:
        duration = 0.0

    if not title or not artist:
        _emit({"status": "no_info", "synced": False, "wordSynced": False, "lines": []})
        return

    url_path = decode_local_url(raw_url)
    if url_path is not None and url_path.is_file():
        local_path = str(url_path)
        quality_meta = lookup_mornye_by_path(url_path) if allow_mornye else None
    elif allow_mornye:
        quality_meta, local_path = lookup_mornye_track_quality(title, artist, album)
    else:
        quality_meta, local_path = None, ""

    quality_str = format_quality(*quality_meta) if (with_quality and quality_meta) else ""
    file_sig = _file_signature(local_path)
    key = _cache_key(title, artist, duration)
    if not no_cache:
        cached = _read_cache(key, file_sig)
        if cached is not None:
            if with_quality:
                if not quality_str:
                    quality_str = str(cached.get("quality") or "")
                    if not quality_str and local_path:
                        quality_str = probe_file_quality(Path(local_path))
                        if quality_str:
                            cached["quality"] = quality_str
                            _write_cache(key, cached, file_sig)
                elif cached.get("quality") != quality_str:
                    cached["quality"] = quality_str
                    _write_cache(key, cached, file_sig)
            _emit(cached)
            return

    if with_quality and not quality_str and local_path:
        quality_str = probe_file_quality(Path(local_path))

    result = _read_local_lyrics(local_path)
    if result is None:
        if with_quality and quality_str:
            _emit({"type": "quality", "quality": quality_str})
        result = _fetch_online(title, artist, duration)

    if result is None:
        payload = {
            "status": "not_found",
            "synced": False,
            "wordSynced": False,
            "lines": [],
        }
        if with_quality:
            payload["quality"] = quality_str
        _write_cache(key, payload, file_sig)
        _emit(payload)
        return

    if with_quality:
        result["quality"] = quality_str
    _write_cache(key, result, file_sig)
    _emit(result)


if __name__ == "__main__":
    main()
