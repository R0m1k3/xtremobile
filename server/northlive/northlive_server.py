#!/usr/bin/env python3
"""
NorthLive pour XtremFlow : catalogue des chaînes TV live, jetons frais, flux morts retirés.

En continu (une passe complète dure ~35 min, puis pause jusqu'à REFRESH_MINUTES) :
  1. lit le catalogue webflix.life (/api/tv) ;
  2. pour chaque chaîne, demande à northlive.lol une URL jetonnée par serveur
     et la teste aussitôt (playlist HLS valide) ;
  3. publie sur /channels.json les chaînes et les serveurs qui répondent (sans URL).

Le jeton se prend au moment de regarder : GET /play?id=<id>&server=<slug> renvoie une URL
neuve (~2 s). L'appli la redemande toutes les 27 minutes pendant la lecture, avant
l'échéance du jeton (~1 h). Bibliothèque standard Python uniquement.

Variables d'environnement :
  PORT             port HTTP (8080)
  REFRESH_MINUTES  intervalle entre deux collectes (27)
  ACCESS_KEY       si défini, exigé en ?key=... ou en en-tête X-Access-Key
  DATA_DIR         dossier du dernier catalogue publié (/data)
  WORKERS          chaînes résolues en parallèle (3)
"""
import base64
import gzip
import json
import os
import re
import threading
import time
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

UA = ("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
      "(KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36")
WEBFLIX = "https://webflix.life"
NORTH = "https://northlive.lol"
PAGE = 120
MIN_GAP = 0.35          # secondes entre deux appels northlive.lol
BACKOFF = [4, 9, 18, 30, 45]

PORT = int(os.environ.get("PORT", "8080"))
REFRESH_MINUTES = float(os.environ.get("REFRESH_MINUTES", "27"))
# Un jeton déjà servi est réutilisé tant qu'il lui reste au moins ce temps.
REUSE_MIN_LEFT = 35 * 60
ACCESS_KEY = os.environ.get("ACCESS_KEY", "").strip()
DATA_DIR = os.environ.get("DATA_DIR", "/data")
WORKERS = int(os.environ.get("WORKERS", "3"))


def log(msg):
    print(time.strftime("%Y-%m-%d %H:%M:%S"), msg, flush=True)


# ------------------------------------------------------------------ HTTP sortant
_gate = threading.Lock()
_last = [0.0]


def _throttle():
    with _gate:
        wait = _last[0] + MIN_GAP - time.time()
        if wait > 0:
            time.sleep(wait)
        _last[0] = time.time()


def http(url, data=None, headers=None, timeout=30, retries=5, max_bytes=None, urgent=False):
    """urgent : demande de lecture, passe devant la collecte (pas de file d'attente)."""
    h = {"User-Agent": UA, "Accept": "*/*"}
    if headers:
        h.update(headers)
    body = None
    if data is not None:
        body = json.dumps(data).encode()
        h["Content-Type"] = "application/json"
    last = None
    for i in range(retries):
        if "northlive.lol" in url and not urgent:
            _throttle()
        try:
            req = urllib.request.Request(
                url, data=body, headers=h,
                method="POST" if data is not None else "GET")
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                raw = resp.read(max_bytes) if max_bytes else resp.read()
                return resp.status, raw.decode("utf-8", "replace")
        except urllib.error.HTTPError as e:
            last = "HTTP %s" % e.code
            if e.code in (400, 401, 403, 404, 410):
                return e.code, ""
            if e.code == 429 and i < retries - 1:
                time.sleep(BACKOFF[min(i, len(BACKOFF) - 1)])
                continue
            time.sleep(2 + 3 * i)
        except Exception as e:  # réseau, délai, TLS
            last = str(e)
            if i < retries - 1:
                time.sleep(2 + 3 * i)
    return 0, last or "error"


def fix_pt(url):
    """L'API renvoie '&pt=' même quand l'URL n'a pas de query string."""
    if url and "?" not in url and "&pt=" in url:
        url = url.replace("&pt=", "?pt=", 1)
    if url and url.count("https://") > 1:
        url = url[url.rfind("https://"):]
    return url


def _b64(s):
    try:
        return base64.urlsafe_b64decode(s + "=" * (-len(s) % 4)).decode("utf-8", "replace")
    except Exception:
        return ""


def token_expiry(url):
    """Échéance (epoch) la plus proche parmi les jetons de l'URL, ou None.

    tok = base64("slug:expiration:partner:signature")
    pt  = base64("5|slug|expiration|signature")
    """
    q = parse_qs(urlparse(url).query)
    exps = []
    for t in q.get("tok", []):
        parts = _b64(t).split(":")
        if len(parts) > 1 and parts[1].isdigit():
            exps.append(int(parts[1]))
    for t in q.get("pt", []):
        parts = _b64(t).split("|")
        if len(parts) > 2 and parts[2].isdigit():
            exps.append(int(parts[2]))
    return min(exps) if exps else None


# ------------------------------------------------------------------ collecte
def fetch_catalog():
    out, off = {}, 0
    while True:
        st, txt = http("%s/api/tv?limit=%d&offset=%d" % (WEBFLIX, PAGE, off),
                       headers={"Referer": WEBFLIX + "/tv", "Accept": "application/json"})
        if st != 200:
            raise RuntimeError("catalogue HTTP %s à l'offset %d" % (st, off))
        d = json.loads(txt)
        ch = d.get("channels", [])
        for c in ch:
            out[c["id"]] = c
        total = d.get("total", len(out))
        off += PAGE
        if off >= total or not ch:
            break
    return out


def resolve(cid, meta, only=None, urgent=False):
    """Une chaîne -> ses serveurs avec une URL jetonnée (ceux qui en ont une).

    only : ne demander le jeton que pour ce serveur (slug), s'il existe.
    """
    slug = cid.split(":", 1)[1]
    retries = 3 if urgent else 5
    st, txt = http("%s/api/tv/northlive-player?slug=%s&format=json" % (WEBFLIX, slug),
                   headers={"Referer": WEBFLIX + "/tv", "Accept": "application/json"},
                   retries=retries, urgent=urgent)
    if st != 200:
        return None
    try:
        pu = json.loads(txt).get("playerUrl")
    except Exception:
        return None
    if not pu:
        return None
    m = re.search(r"api_key=([^&]+)", pu)
    key = m.group(1) if m else None
    st, page = http(pu, headers={"Referer": WEBFLIX + "/", "Accept": "text/html"},
                    retries=retries, urgent=urgent)
    if st != 200:
        return None
    variants, tok, prim = [], None, None
    m = re.search(r"VARIANTS\s*=\s*(\[.*?\])\s*;", page, re.S)
    if m:
        try:
            variants = json.loads(m.group(1))
        except Exception:
            variants = []
    m = re.search(r'PLAY_TOKEN\s*=\s*"([^"]+)"', page)
    if m:
        tok = m.group(1)
    m = re.search(r'PRIMARY_SLUG\s*=\s*"([^"]+)"', page)
    if m:
        prim = m.group(1)

    if only and any(v.get("slug") == only for v in variants):
        variants = [v for v in variants if v.get("slug") == only]
    servers = []
    for v in variants:
        body = {"slug": v.get("slug")}
        hdr = {"Referer": NORTH + "/", "Origin": NORTH}
        if key:
            body["api_key"] = key
            hdr["Authorization"] = "Bearer " + key
        if tok:
            body["play_token"] = tok
        st, txt = http("%s/api/v1/index.php?route=play_url" % NORTH, data=body, headers=hdr,
                       retries=retries, urgent=urgent)
        if st != 200:
            continue
        try:
            d = json.loads(txt)
        except Exception:
            continue
        url = fix_pt(d.get("url")) if d.get("success") else None
        if url:
            servers.append({"label": v.get("label") or "Serveur", "slug": v.get("slug"),
                            "primary": v.get("slug") == prim, "url": url})
    # Le serveur principal d'abord.
    servers.sort(key=lambda s: not s["primary"])
    return {
        "id": cid,
        "name": meta.get("name") or slug,
        "country": meta.get("country") or "",
        "categories": meta.get("categories") or [],
        "logo": meta.get("logo") or "",
        "servers": servers,
    }


def probe(url):
    """Vrai si l'URL sert une playlist HLS non vide."""
    st, txt = http(url, headers={"Referer": NORTH + "/"}, timeout=12, retries=2,
                   max_bytes=65536)
    if st != 200 or not txt.lstrip().startswith("#EXTM3U"):
        return False
    return "#EXTINF" in txt or "#EXT-X-STREAM-INF" in txt


def harvest():
    t0 = time.time()
    cat = fetch_catalog()
    log("catalogue : %d chaînes" % len(cat))
    done = [0]

    def one(kv):
        r = _safe(resolve, *kv)
        if r:
            # Testé tout de suite, avec un jeton qui vient d'être émis.
            for srv in r["servers"]:
                srv["alive"] = bool(_safe(probe, srv["url"]))
        done[0] += 1
        if done[0] % 100 == 0:
            log("  jetons : %d/%d chaînes" % (done[0], len(cat)))
        return r

    with ThreadPoolExecutor(max_workers=WORKERS) as ex:
        recs = [r for r in ex.map(one, cat.items()) if r]
    servers = [s for r in recs for s in r["servers"]]
    channels = []
    for r in recs:
        live = [{"label": s["label"], "slug": s["slug"]}
                for s in r["servers"] if s.get("alive")]
        if live:
            channels.append({**r, "servers": live})
    channels.sort(key=lambda c: ((c["country"] or "zz").lower(), c["name"].lower()))
    nlive = sum(len(c["servers"]) for c in channels)
    log("en ligne : %d flux, %d chaînes (morts retirés : %d) en %.0f s"
        % (nlive, len(channels), len(servers) - nlive, time.time() - t0))
    return {
        "generated_at": int(time.time()),
        "refresh_minutes": REFRESH_MINUTES,
        "total_channels": len(channels),
        "total_streams": nlive,
        "channels": channels,
    }


# ------------------------------------------------------------------ lecture
_play_cache = {}
_play_lock = threading.Lock()


def play(cid, server=None):
    """URL jetonnée neuve pour une chaîne (serveur demandé, sinon le premier qui répond)."""
    key = (cid, server or "")
    now = time.time()
    with _play_lock:
        hit = _play_cache.get(key)
    if hit and (hit["expires_at"] or 0) - now > REUSE_MIN_LEFT:
        return hit
    meta = CATALOG.meta(cid)
    if meta is None:
        return None
    r = resolve(cid, meta, only=server, urgent=True)
    if not r or not r["servers"]:
        return None
    srv = next((s for s in r["servers"] if s["slug"] == server), r["servers"][0])
    out = {"id": cid, "label": srv["label"], "slug": srv["slug"], "url": srv["url"],
           "expires_at": token_expiry(srv["url"])}
    with _play_lock:
        _play_cache[key] = out
        for k in [k for k, v in _play_cache.items() if (v["expires_at"] or 0) < now]:
            del _play_cache[k]
    return out


def _safe(fn, *args):
    try:
        return fn(*args)
    except Exception as e:
        log("erreur %s%s : %s" % (fn.__name__, args[:1], e))
        return None


# ------------------------------------------------------------------ publication
class Catalog:
    def __init__(self):
        self.lock = threading.Lock()
        self.raw = b""
        self.gz = b""
        self.by_id = {}
        self.path = os.path.join(DATA_DIR, "channels.json")
        try:
            with open(self.path, "rb") as f:
                self._set(f.read())
            log("catalogue précédent rechargé (%s)" % self.path)
        except FileNotFoundError:
            pass

    def _set(self, raw):
        try:
            by_id = {c["id"]: c for c in json.loads(raw).get("channels", [])}
        except Exception:
            by_id = {}
        with self.lock:
            self.raw = raw
            self.gz = gzip.compress(raw, 6)
            self.by_id = by_id

    def meta(self, cid):
        with self.lock:
            return self.by_id.get(cid)

    def publish(self, data):
        raw = json.dumps(data, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        self._set(raw)
        try:
            os.makedirs(DATA_DIR, exist_ok=True)
            tmp = self.path + ".tmp"
            with open(tmp, "wb") as f:
                f.write(raw)
            os.replace(tmp, self.path)
        except OSError as e:
            log("écriture %s impossible : %s" % (self.path, e))

    def get(self):
        with self.lock:
            return self.raw, self.gz


CATALOG = Catalog()


def refresh_loop():
    period = REFRESH_MINUTES * 60
    while True:
        start = time.time()
        try:
            CATALOG.publish(harvest())
        except Exception as e:
            log("collecte échouée, catalogue précédent conservé : %s" % e)
        time.sleep(max(60, period - (time.time() - start)))


class Handler(BaseHTTPRequestHandler):
    server_version = "northlive/1"

    def log_message(self, fmt, *args):
        pass

    def _send(self, code, body, ctype="application/json", gz=None):
        self.send_response(code)
        self.send_header("Content-Type", ctype + "; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        if gz is not None and "gzip" in self.headers.get("Accept-Encoding", ""):
            body = gz
            self.send_header("Content-Encoding", "gzip")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        u = urlparse(self.path)
        if u.path == "/health":
            raw, _ = CATALOG.get()
            return self._send(200 if raw else 503, b'{"ready":%s}' % (b"true" if raw else b"false"))
        if u.path not in ("/channels.json", "/play"):
            return self._send(404, b'{"error":"not found"}')
        q = parse_qs(u.query)
        if ACCESS_KEY:
            given = q.get("key", [""])[0] or self.headers.get("X-Access-Key", "")
            if given != ACCESS_KEY:
                return self._send(401, b'{"error":"key"}')
        if u.path == "/play":
            cid = q.get("id", [""])[0]
            res = _safe(play, cid, q.get("server", [""])[0] or None)
            if not res:
                return self._send(502, b'{"error":"no stream"}')
            return self._send(200, json.dumps(res).encode())
        raw, gz = CATALOG.get()
        if not raw:
            return self._send(503, b'{"error":"first harvest in progress"}')
        self._send(200, raw, gz=gz)


if __name__ == "__main__":
    log("NorthLive : port %d, collecte toutes les %g min%s"
        % (PORT, REFRESH_MINUTES, ", clé exigée" if ACCESS_KEY else ""))
    threading.Thread(target=refresh_loop, daemon=True).start()
    ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()
