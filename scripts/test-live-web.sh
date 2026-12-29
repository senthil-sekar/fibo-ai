#!/usr/bin/env bash
set -euo pipefail
# Live smoke check against real public keyless endpoints (Wikipedia, Apple Docs .md, DuckDuckGo).
# Run manually before TestFlight releases; NOT part of offline CI tests.

python3 - <<'EOF'
import urllib.request, urllib.parse, json, re, time, sys

UA = "Fibo/1.0 (https://github.com/senthil-sekar/fibo-ai; local-first iOS assistant)"
PARTY_PREFIX = re.compile(r"^(?:Democrat|Democratic|Republican|Conservative|Labour|Liberal|Independent|Incumbent|Former)\s+", re.I)

def test_incumbent(text, office, title=""):
    roles = [office]
    lt, lx, lo = title.lower(), text.lower(), office.lower()
    if " of " in lo and (lt == lo or lo in lx):
        roles.append(office.split(" of ", 1)[0])
    name = r"([A-Z][A-Za-z’'-]+(?: [A-Z][A-Za-z’'-]+){0,5})"
    ordinal = r"(?:\d+(?:st|nd|rd|th)\s+(?:and\s+)?)?"
    suffix = r"(?=[.,;:]|$| since | serving |,?\s+having taken office)"
    for cr in roles:
        role = re.escape(cr)
        for p in [
            rf"(?i:\b(?:current|incumbent) {role} is ){name}\b",
            rf"(?i:\bcurrent officeholder is ){name}\b",
            rf"\b{name}(?i:(?:, who)? (?:is|is serving as|has served as|has been serving as|has been) (?:the )?{ordinal}(?:current|incumbent) {role}{suffix})",
            rf"\b{name}(?i: (?:has been serving as|has served as|is serving as|has been) (?:the )?(?:\d+(?:st|nd|rd|th) )?{role}(?: since \d+|,?\s+having taken office))",
        ]:
            m = re.search(p, text)
            if m:
                return PARTY_PREFIX.sub("", m.group(1)), m.group(0)
    return None

failures = 0

print("=== 1. Live Wikipedia Officeholder Check ===")
for office in ["president of india", "prime minister of india", "president of the united states", "governor of california"]:
    params = urllib.parse.urlencode({
        "action": "query", "generator": "search", "gsrsearch": office, "gsrlimit": 5,
        "prop": "extracts|info", "exintro": 1, "explaintext": 1, "inprop": "url", "format": "json"
    })
    req = urllib.request.Request(f"https://en.wikipedia.org/w/api.php?{params}", headers={"User-Agent": UA})
    try:
        with urllib.request.urlopen(req, timeout=15) as r:
            pages = sorted(json.loads(r.read().decode()).get("query", {}).get("pages", {}).values(), key=lambda p: p.get("index", 999))
        hit = next((test_incumbent(p.get("extract", ""), office, p.get("title", "")) for p in pages if test_incumbent(p.get("extract", ""), office, p.get("title", ""))), None)
        if hit:
            print(f"  PASS | {office} -> {hit[0]}")
        else:
            failures += 1
            print(f"  FAIL | {office} -> no incumbent match")
    except Exception as e:
        print(f"  WARN | {office} -> {e}")
    time.sleep(0.4)

print("=== 2. Live Apple Developer Docs Markdown Alternate ===")
try:
    req = urllib.request.Request("https://developer.apple.com/documentation/swift.md", headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=15) as r:
        body = r.read().decode("utf-8")
    if "Swift" in body and "requires JavaScript" not in body.lower():
        print(f"  PASS | swift.md ({len(body)} bytes, clean markdown)")
    else:
        failures += 1
        print("  FAIL | swift.md returned JS shell or unexpected content")
except Exception as e:
    failures += 1
    print(f"  FAIL | swift.md -> {e}")

print("=== 3. Live DuckDuckGo Instant Answer ===")
try:
    req = urllib.request.Request("https://api.duckduckgo.com/?q=Swift+programming+language&format=json&no_html=1&skip_disambig=1&t=fibo", headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=15) as r:
        data = json.loads(r.read().decode())
    if data.get("AbstractText"):
        print(f"  PASS | DuckDuckGo returned AbstractText ({len(data['AbstractText'])} chars)")
    else:
        print("  WARN | DuckDuckGo returned empty AbstractText (rate limit or no instant answer)")
except Exception as e:
    failures += 1
    print(f"  FAIL | DuckDuckGo -> {e}")

sys.exit(1 if failures else 0)
EOF
