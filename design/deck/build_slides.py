"""Fills the Build 2036 Google Slides template with Plico's submission.

Every slide, its order, background and heading stay as the template has them; only the grey
guidance text is removed. Everything this script adds has an objectId starting with "plico_",
and a rerun deletes those first, so it can be run again safely.
"""
import json
import os
import subprocess
import sys
import uuid

from slides_api import EMU, Slides

PRES = "1ZmaQ7CvQZFtR2SvuSsZH23ml1u2KoGex3na5ukKj2S0"
BUCKET = "gs://dharam-live-plico-deck-tmp"
SA = "plico-api@dharam-live.iam.gserviceaccount.com"

INK, GREY, RED, DEEP_RED = "#202729", "#616161", "#D91A1F", "#980000"
CARD, LINE, BLUSH, WHITE = "#F5F5F6", "#DDDDE0", "#FCEDEE", "#FFFFFF"
R = 0.1  # one corner radius for every card

Slides.new_id = staticmethod(lambda prefix="p": f"plico_{prefix}_{uuid.uuid4().hex[:18]}")
s = Slides(PRES)


# ------------------------------------------------------------------ helpers
def signed(name):
    out = subprocess.run(["gcloud", "--configuration=dharam", "storage", "sign-url", f"{BUCKET}/{name}", "--duration=1h",
                          "--region=asia-southeast1", f"--impersonate-service-account={SA}", "--format=json"],
                         capture_output=True, text=True, check=True).stdout
    d = json.loads(out)
    return (d[0] if isinstance(d, list) else d)["signed_url"]


ASPECT = {"landing.png": 1456 / 825, "logo_scribble.png": 1.0}
URLS = {}


def picture(page, name, x, y, w=None, h=None, outline=True):
    a = ASPECT.get(name, 1512 / 801)
    if w is None:
        w = h * a
    if h is None:
        h = w / a
    if name not in URLS:
        URLS[name] = signed(name)
    oid = s.new_id("img")
    s.reqs.append({"createImage": {"objectId": oid, "url": URLS[name], "elementProperties": s.props(page, x, y, w, h)}})
    if outline:
        s.reqs.append({"updateImageProperties": {"objectId": oid, "imageProperties": {"outline": {
            "outlineFill": {"solidFill": {"color": {"rgbColor": s.rgb(LINE)}}}, "weight": {"magnitude": 0.75, "unit": "PT"}}},
            "fields": "outline.outlineFill.solidFill.color,outline.weight"}})
    return oid, w, h


def card(page, x, y, w, h, fill=CARD, r=R):
    """A rounded card with the same small radius at any size: two rectangles and four corner circles, grouped."""
    ids = [s.shape(page, "RECTANGLE", x + r, y, w - 2 * r, h, fill=fill),
           s.shape(page, "RECTANGLE", x, y + r, w, h - 2 * r, fill=fill)]
    for cx, cy in [(x, y), (x + w - 2 * r, y), (x, y + h - 2 * r), (x + w - 2 * r, y + h - 2 * r)]:
        ids.append(s.shape(page, "ELLIPSE", cx, cy, 2 * r, 2 * r, fill=fill))
    s.reqs.append({"groupObjects": {"groupObjectId": s.new_id("card"), "childrenObjectIds": ids}})


def text(page, x, y, w, h, paras, anchor="TOP", align="START"):
    norm = []
    for p in paras:
        if isinstance(p, tuple):
            t, size, color, weight, after, bullet = (list(p) + [None] * 6)[:6]
            p = {"text": t, "size": size or 12, "color": color or INK, "weight": weight or 400, "after": after or 0, "bullet": bool(bullet)}
        norm.append(p)
    return s.text(page, x, y, w, h, norm, anchor=anchor, align=align)


def badge(page, x, y, label, d=0.42):
    s.badge(page, x, y, d, label, fill=RED, ink=WHITE, size=11)


def arrow(page, x1, y1, x2, y2):
    """Straight red arrow; horizontal or vertical. Points from (x1, y1) to (x2, y2)."""
    oid = s.new_id("ln")
    x, y = min(x1, x2), min(y1, y2)
    w, h = max(abs(x2 - x1), 0.001), max(abs(y2 - y1), 0.001)
    s.reqs.append({"createLine": {"objectId": oid, "lineCategory": "STRAIGHT", "elementProperties": s.props(page, x, y, w, h)}})
    backwards = x2 < x1 or y2 < y1
    s.reqs.append({"updateLineProperties": {"objectId": oid, "lineProperties": {
        "lineFill": {"solidFill": {"color": {"rgbColor": s.rgb(RED)}}}, "weight": {"magnitude": 1.5, "unit": "PT"},
        "startArrow": "FILL_ARROW" if backwards else "NONE", "endArrow": "NONE" if backwards else "FILL_ARROW"},
        "fields": "lineFill.solidFill.color,weight,startArrow,endArrow"}})


def table(page, x, y, rows, col_w, size=10.5, row_h=0.36):
    oid = s.table(page, x, y, sum(col_w), rows, col_w, size=size, row_h=row_h, head_fill=RED, stripe=CARD)
    for r in range(len(rows)):
        s.reqs.append({"updateTableRowProperties": {"objectId": oid, "rowIndices": [r],
                                                    "tableRowProperties": {"minRowHeight": {"magnitude": row_h * EMU, "unit": "EMU"}},
                                                    "fields": "minRowHeight"}})
    return oid


# --------------------------------------------------------- read the template
pres = s.get("slides(objectId,pageElements(objectId,transform,size,shape(text)))")
slides = pres["slides"]


def full_text(el):
    t = el.get("shape", {}).get("text")
    return "".join(te.get("textRun", {}).get("content", "") for te in t["textElements"]) if t else ""


# Rerun safety: remove everything a previous run added.
for sl in slides:
    for el in sl.get("pageElements", []):
        if el["objectId"].startswith("plico_"):
            s.reqs.append({"deleteObject": {"objectId": el["objectId"]}})
s.flush()
pres = s.get("slides(objectId,pageElements(objectId,transform,size,shape(text)))")
slides = pres["slides"]
P = [sl["objectId"] for sl in slides]


def heading(i):
    """Returns the slide's heading box, after dropping the guidance text below its first line."""
    for el in slides[i].get("pageElements", []):
        t = full_text(el)
        if t.strip():
            first = t.index("\n")
            if first < len(t) - 1:
                s.reqs.append({"deleteText": {"objectId": el["objectId"], "textRange": {"type": "FIXED_RANGE", "startIndex": first, "endIndex": len(t) - 1}}})
            return el
    raise SystemExit(f"no heading on slide {i + 1}")


def top_of(i, gap=0.1):
    el = heading(i)
    return el["transform"].get("translateY", 0) / EMU + 0.5 + gap


# ---------------------------------------------------------------- 1. cover
values = {"Team Name :": "Plico", "Team Leader Name :": "Nihal Gupta",
          "Problem Statement :": "Candidates rarely get to practise an interview out loud, for their actual role, with real follow-ups."}
for el in slides[0].get("pageElements", []):
    t = full_text(el)
    label = t.strip().split("  ")[0].strip()
    if label in values and values[label] not in t:
        end = len(t.rstrip("\n"))
        s.reqs.append({"insertText": {"objectId": el["objectId"], "insertionIndex": end, "text": "  " + values[label]}})
    if label in values:
        s.reqs.append({"updateParagraphStyle": {"objectId": el["objectId"], "textRange": {"type": "ALL"},
                                                "style": {"lineSpacing": 115, "spaceAbove": {"magnitude": 0, "unit": "PT"}},
                                                "fields": "lineSpacing,spaceAbove"}})
        s.reqs.append({"updateShapeProperties": {"objectId": el["objectId"], "shapeProperties": {"autofit": {"autofitType": "NONE"}},
                                                 "fields": "autofit.autofitType"}})
    if label == "Problem Statement :":
        tr = dict(el["transform"])
        width = el["size"]["width"]["magnitude"]
        tr["scaleX"] = 7.35 * EMU / width  # stop the long line before the logo
        tr["unit"] = "EMU"
        s.reqs.append({"updatePageElementTransform": {"objectId": el["objectId"], "applyMode": "ABSOLUTE", "transform": tr}})
picture(P[0], "logo_scribble.png", 8.15, 3.72, w=1.42, outline=False)

# ----------------------------------------------------------------- 2. brief
pg, top = P[1], top_of(1, 0.12)
text(pg, 0.5, top, 4.3, 3.4, [
    ("Plico is a mock interview on a voice call, built for Indian job seekers.", 14, INK, 500, 8),
    ("Name the role, add your CV and the job description, pick the round. A panel of AI interviewers introduces "
     "itself, asks first, follows up, reacts and pushes back, in English, Hindi or Hinglish.", 11, GREY, 400, 10),
    ("Live at plico.live", 11, INK, 400, 5, True),
    ("One to eight interviewers, each with their own style", 11, INK, 400, 5, True),
    ("Rounds from DSA and system design to HR and case studies", 11, INK, 400, 5, True),
])
_, w, h = picture(pg, "call.png", 5.05, top + 0.08, w=4.45)
text(pg, 4.95, top + 0.12 + h, 4.6, 0.32, [("A DSA round: the problem written on the shared board", 9.5, GREY)])

# ----------------------------------------------------------- 3. opportunity
pg, top = P[2], top_of(2, 0.1)
qs = [
    ("How different is it from any of the other existing ideas?", [
        "A panel, not a chatbot: several interviewers, each with a role and a style",
        "Questions built from your CV, the job and the round",
        "Blunt, realistic reactions; hints only when you're close"]),
    ("How will it be able to solve the problem?", [
        "Practise out loud, under questioning, whenever you want",
        "Follow-ups expose vague and rehearsed answers",
        "A report tells you exactly what to prepare"]),
    ("USP of the proposed solution", [
        "Your exact interview: role, CV, round and panel",
        "A shared board for code, system design and cases",
        "Built for India: Hinglish, PSU boards, campus rounds, rupee pricing"]),
]
cw, gap = 2.9, 0.2
for i, (q, items) in enumerate(qs):
    x = 0.5 + i * (cw + gap)
    card(pg, x, top, cw, 3.5)
    badge(pg, x + 0.22, top + 0.22, str(i + 1))
    text(pg, x + 0.12, top + 0.72, cw - 0.24, 0.8, [(q, 11.5, DEEP_RED, 500)])
    s.shape(pg, "RECTANGLE", x + 0.22, top + 1.55, 0.5, 0.035, fill=RED)
    text(pg, x + 0.12, top + 1.7, cw - 0.24, 1.75, [(t, 10, INK, 400, 7, True) for t in items])

# -------------------------------------------------------------- 4. features
pg, top = P[3], top_of(3, 0.08)
feats = [
    ("The panel asks first", "Introductions, then “Tell me about yourself”"),
    ("Your CV and the job", "PDF, Word or pasted text shape the questions"),
    ("Interview rounds", "DSA, LLD, system design, machine coding, SQL, cases, puzzles, HR"),
    ("Ready-made panels", "PSU board, IT campus, startup founder, consulting, US big tech, one-on-one"),
    ("Shared board", "Sketch, code and notes; one writer at a time"),
    ("Realistic reactions", "Confused, wants clarity, unconvinced, annoyed; rare hints"),
    ("Hands-free voice", "Pause to send; “Are you there?” when you go quiet"),
    ("Optional report", "Every answer and what to prepare, for about one credit"),
]
for i, (hd, line) in enumerate(feats):
    col, row = i % 2, i // 2
    x, y = 0.5 + col * 4.6, top + row * 0.88
    card(pg, x, y, 4.4, 0.78)
    badge(pg, x + 0.18, y + 0.18, str(i + 1))
    text(pg, x + 0.66, y, 3.7, 0.78, [(hd, 11.5, INK, 500, 1), (line, 9.5, GREY)], anchor="MIDDLE")

# ---------------------------------------------------------- 5. process flow
pg, top = P[4], top_of(4, 0.12)
steps = [
    ("Sign in", "Google, one tap"),
    ("Set up", "Role, CV, job description, round"),
    ("Pick the panel", "Ready-made, one-on-one, or your own"),
    ("Introductions", "The panel greets you; you introduce yourself"),
    ("The interview", "Questions, follow-ups, hand-overs, the board"),
    ("Report", "Only if you ask, for about one credit"),
]
bw, bh, gx, gy = 2.7, 1.45, 3.1, 1.85
for i, (hd, line) in enumerate(steps):
    row = i // 3
    col = i % 3 if row == 0 else 2 - (i % 3)
    x, y = 0.55 + col * gx, top + row * gy
    card(pg, x, y, bw, bh)
    badge(pg, x + 0.2, y + 0.2, str(i + 1))
    text(pg, x + 0.1, y + 0.68, bw - 0.2, 0.7, [(hd, 12, INK, 500, 1), (line, 9.5, GREY)])
for c in range(2):
    x1 = 0.55 + c * gx + bw + 0.06
    arrow(pg, x1, top + bh / 2, 0.55 + (c + 1) * gx - 0.06, top + bh / 2)
arrow(pg, 0.55 + 2 * gx + bw / 2, top + bh + 0.06, 0.55 + 2 * gx + bw / 2, top + gy - 0.06)
for c in (2, 1):
    x1 = 0.55 + c * gx - 0.06
    arrow(pg, x1, top + gy + bh / 2, 0.55 + (c - 1) * gx + bw + 0.06, top + gy + bh / 2)

# ------------------------------------------------------------ 6. wireframes
pg, top = P[5], top_of(5, 0.2)
for x, name, hd, line in [(0.5, "setup.png", "Set up", "Role, CV and job description, and the round"),
                          (5.1, "panel.png", "Panel", "Ready-made panels and your own interviewers")]:
    _, w, h = picture(pg, name, x, top, w=4.4)
    text(pg, x - 0.1, top + h + 0.1, 4.6, 0.6, [(hd, 11.5, INK, 500, 1), (line, 9.5, GREY)])

# ---------------------------------------------------------- 7. architecture
pg, top = P[6], top_of(6, 0.1)


def node(x, y, w, h, hd, lines, fill=CARD, head_color=INK):
    card(pg, x, y, w, h, fill=fill)
    text(pg, x + 0.04, y, w - 0.08, h, [(hd, 10.5, head_color, 500, 3)] + [(l, 8.5, GREY, 400, 2) for l in lines], anchor="MIDDLE")


node(0.45, top + 0.05, 2.5, 1.3, "Client", ["Flutter web app (CanvasKit)", "Static landing page", "Mic audio compressed per answer"])
node(0.45, top + 1.47, 2.5, 1.28, "Identity", ["Google Identity Services ID token,", "verified server-side; HMAC-signed session"])
node(3.25, top + 0.05, 3.1, 2.7, "Plico API on Cloud Run", [
    "Node 22, Hono, TypeScript; stateless, scales from zero",
    "asia-southeast1, next to the database",
    "Session engine: rounds, turn-taking, board lock",
    "Panel orchestrator: plans questions, judges answers, decides follow-ups and hand-overs",
    "Metering: every model call priced in tokens and debited from an append-only credit ledger",
], fill=BLUSH, head_color=DEEP_RED)
node(6.65, top + 0.05, 2.9, 1.3, "Gemini on Vertex AI", [
    "Flash: question planning and judging, schema-constrained JSON",
    "Flash-Lite: speech to text, CV parsing",
    "Flash TTS: voices, prefetched a turn ahead"])
node(6.65, top + 1.47, 2.9, 0.62, "Neon Postgres", ["Users, credit ledger, payments, interview log"])
node(6.65, top + 2.2, 2.9, 0.55, "Razorpay", ["Orders API, HMAC-verified webhooks"])
arrow(pg, 2.99, top + 0.7, 3.21, top + 0.7)
arrow(pg, 2.99, top + 2.11, 3.21, top + 2.11)
arrow(pg, 6.39, top + 0.7, 6.61, top + 0.7)
arrow(pg, 6.39, top + 1.78, 6.61, top + 1.78)
arrow(pg, 6.39, top + 2.475, 6.61, top + 2.475)
text(pg, 0.35, top + 2.95, 9.3, 0.62, [
    ("Secrets live in Secret Manager behind a least-privilege service account. CVs and job descriptions stay on the "
     "device and travel only with the request that needs them; nothing is logged. Audio is transcribed and discarded. "
     "A daily spend cap and a credit check before every model call keep AI cost bounded.", 9, GREY)])

# ---------------------------------------------------------- 8. technologies
pg, top = P[7], top_of(7, 0.1)
table(pg, 0.55, top, [
    ("Layer", "Technology"),
    ("App", "Flutter 3 (Dart), one codebase for web and Android"),
    ("Landing page", "Hand-written HTML and CSS, no framework"),
    ("API", "Node.js 22, Hono, TypeScript, Zod validation"),
    ("AI", "Gemini Flash, Flash-Lite and Flash TTS on Google Vertex AI"),
    ("Database", "Neon serverless Postgres"),
    ("Hosting", "Google Cloud Run, Cloud Build, Secret Manager"),
    ("Sign-in and payments", "Google Identity Services, Razorpay"),
    ("Source", "GitHub, public repository"),
], [2.4, 6.5], size=10.5, row_h=0.36)

# ------------------------------------------------------------------ 9. cost
pg, top = P[8], top_of(8, 0.1)
text(pg, 0.45, top, 4.5, 0.32, [("Unit economics, per interview hour", 11.5, DEEP_RED, 500)])
for i, (big, small) in enumerate([("₹42", "AI cost with spoken voices"), ("₹19", "AI cost with the panel in text"),
                                  ("₹100–163", "revenue per hour across the three credit packs")]):
    y = top + 0.42 + i * 0.82
    card(pg, 0.55, y, 4.3, 0.72)
    text(pg, 0.62, y, 1.85, 0.72, [(big, 20, RED, 500)], anchor="MIDDLE")
    text(pg, 2.4, y, 2.4, 0.72, [(small, 9.5, GREY)], anchor="MIDDLE")
text(pg, 0.45, top + 3.02, 4.5, 0.6, [
    ("Where an hour's AI cost goes: voices about 57%, question planning and judging 25%, speech to text 18%.", 9, GREY)])
text(pg, 5.0, top, 4.6, 0.32, [("Monthly, at 1,000 users practising 2 hours each", 11.5, DEEP_RED, 500)])
table(pg, 5.1, top + 0.42, [
    ("Item", "Per month"),
    ("Gemini on Vertex AI (2,000 hours)", "₹84,000"),
    ("Cloud Run, scales to zero when idle", "₹4,000"),
    ("Neon Postgres", "₹1,700"),
    ("Payment fees, about 2.4%", "₹5,300"),
    ("Revenue at ₹110 per hour", "₹2,20,000"),
    ("Gross margin", "about 57%"),
], [2.95, 1.4], size=9.5, row_h=0.31)
text(pg, 5.0, top + 3.02, 4.6, 0.6, [
    ("Levers: text-only panels cut AI cost by about 55%; fixed lines are cached; CVs are trimmed before every call; "
     "a daily spend cap bounds the worst case.", 9, GREY)])

# ------------------------------------------------------------- 10. snapshots
pg, top = P[9], top_of(9, 0.05)
shots = [("landing.png", "Landing page"), ("setup.png", "Set up: role, CV and round"), ("panel.png", "Ready-made panels"),
         ("call_intro.png", "The panel introduces itself"), ("call.png", "DSA round on the shared board"), ("report.png", "Optional report")]
sw, sgap = 2.75, 0.3
sh = sw / (1512 / 801)
for i, (name, cap) in enumerate(shots):
    col, row = i % 3, i // 3
    x, y = 0.6 + col * (sw + sgap), top + row * (sh + 0.44)
    px = x
    if name == "landing.png":
        px = x + (sw - sh * ASPECT[name]) / 2
        picture(pg, name, px, y, h=sh)
    else:
        picture(pg, name, x, y, w=sw)
    text(pg, px - 0.1, y + sh + 0.03, sw + 0.2, 0.3, [(cap, 9.5, GREY)])

# ----------------------------------------------------------- 11. performance
pg, top = P[10], top_of(10, 0.1)
perf = [
    ("~2.5 s", "for an interviewer to judge an answer and reply, down from ~6 s after tuning the model's reasoning depth"),
    ("~0.6 s", "saved on every spoken line by choosing the faster speech model"),
    ("$0.21", "measured AI cost of a busy 30-minute session with spoken voices"),
    ("25", "automated tests: 16 interview-flow tests and 9 prompt tests, all passing"),
]
for i, (big, small) in enumerate(perf):
    col, row = i % 2, i // 2
    x, y = 0.5 + col * 4.6, top + row * 1.68
    card(pg, x, y, 4.4, 1.5)
    s.shape(pg, "RECTANGLE", x + 0.25, y + 0.2, 0.5, 0.035, fill=RED)
    text(pg, x + 0.15, y + 0.28, 4.1, 0.55, [(big, 24, RED, 500)])
    text(pg, x + 0.15, y + 0.86, 4.1, 0.6, [(small, 10, GREY)])

# --------------------------------------------------------------- 12. future
pg, top = P[11], top_of(11, 0.1)
nexts = [
    ("Interviewers as agents", "They see your board as you write and decide when to wait, hint or step in"),
    ("Run the code", "DSA and machine-coding answers run against test cases"),
    ("More fields", "Rounds for finance, sales, design and government exams"),
    ("Colleges", "Placement cells give every student practice and track progress"),
    ("Android app", "On the Play Store from the same Flutter code"),
    ("Progress over time", "See which answers improve across interviews"),
]
for i, (hd, line) in enumerate(nexts):
    col, row = i % 2, i // 2
    x, y = 0.5 + col * 4.6, top + row * 1.12
    card(pg, x, y, 4.4, 0.98)
    badge(pg, x + 0.2, y + 0.28, str(i + 1))
    text(pg, x + 0.68, y, 3.65, 0.98, [(hd, 11.5, INK, 500, 1), (line, 9.5, GREY)], anchor="MIDDLE")

# ---------------------------------------------------------------- 13. links
pg, top = P[12], top_of(12, 0.18)
for i, (k, v) in enumerate([("Live app", "https://plico.live"), ("GitHub", "https://github.com/noblenihal/plico"), ("Demo video", "To be added")]):
    y = top + 0.1 + i * 1.12
    card(pg, 0.55, y, 8.9, 0.9)
    badge(pg, 0.78, y + 0.24, str(i + 1))
    text(pg, 1.33, y, 2.0, 0.9, [(k, 12.5, DEEP_RED, 500)], anchor="MIDDLE")
    oid = text(pg, 3.2, y, 6.1, 0.9, [(v, 13, INK if v.startswith("http") else GREY)], anchor="MIDDLE")
    if v.startswith("http"):
        s.reqs.append({"updateTextStyle": {"objectId": oid, "textRange": {"type": "ALL"},
                                           "style": {"link": {"url": v}, "foregroundColor": {"opaqueColor": {"rgbColor": s.rgb(INK)}}, "underline": False},
                                           "fields": "link,foregroundColor,underline"}})

# ----------------------------------------------------------- 14. additional
pg, top = P[13], top_of(13, 0.15)
card(pg, 0.5, top, 4.4, 2.49)
text(pg, 0.7, top + 0.15, 4.0, 2.2, [
    ("Team Plico", 15, DEEP_RED, 500, 8),
    ("Nihal Gupta, team leader", 12, INK, 400, 5),
    ("Noble LLM Studio, New Delhi", 11, GREY, 400, 4),
    ("nihalgupta11213@gmail.com", 11, GREY, 400, 4),
    ("plico.live", 11, GREY, 400, 4),
], anchor="MIDDLE")
picture(pg, "landing.png", 5.1, top, w=4.4)

res = s.flush()
print("requests sent in", len(res or []), "batches")
