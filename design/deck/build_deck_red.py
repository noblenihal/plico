"""Fills the Build 2036 template with Plico's submission, in the template's own style.

Every slide, its order and its heading stay exactly as the template has them. Only the
grey "what to put here" guidance is removed. Content uses the template's fonts (Poppins),
its grey body text and its reds, on its white background.
"""
import os
import sys

from pptx import Presentation
from pptx.dml.color import RGBColor
from pptx.enum.shapes import MSO_CONNECTOR, MSO_SHAPE
from pptx.enum.text import MSO_ANCHOR, PP_ALIGN
from pptx.util import Emu, Inches, Pt

HERE = os.path.dirname(os.path.abspath(__file__))
SHOTS = os.path.join(HERE, "shots")
TEMPLATE = os.path.join(HERE, "template.pptx")
OUT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "Plico - Build 2036.pptx")
MARK = os.path.join(HERE, "logo_scribble.png")  # the mark on a blue marker scribble, for contrast on white

INK = RGBColor(0x20, 0x27, 0x29)      # template's dark text
GREY = RGBColor(0x61, 0x61, 0x61)     # template's body grey
RED = RGBColor(0xD9, 0x1A, 0x1F)      # the "2036" red
DEEP_RED = RGBColor(0x98, 0x00, 0x00)  # template's bullet red
CARD = RGBColor(0xF5, 0xF5, 0xF6)
LINE = RGBColor(0xDD, 0xDD, 0xE0)
WHITE = RGBColor(0xFF, 0xFF, 0xFF)

HEAD = "Poppins Medium"
BODY = "Poppins"

prs = Presentation(TEMPLATE)


def text_shapes(slide):
    return [s for s in slide.shapes if s.has_text_frame and s.text_frame.text.strip()]


def keep_heading_only(slide):
    """Keeps the template heading untouched; drops the guidance text under it. Returns the heading's bottom."""
    shapes = text_shapes(slide)
    head = shapes[0]
    for extra in shapes[1:]:
        extra._element.getparent().remove(extra._element)
    paras = head.text_frame.paragraphs
    for p in paras[1:]:
        p._p.getparent().remove(p._p)
    # the box was sized for the guidance text too; size it to the heading line
    head.height = Inches(0.5)
    return Emu(head.top + head.height).inches


def style_run(run, size, color=INK, bold=False, font=BODY):
    run.font.size = Pt(size)
    run.font.bold = bold
    run.font.name = font
    run.font.color.rgb = color


def textbox(slide, x, y, w, h, paras, anchor=MSO_ANCHOR.TOP, align=PP_ALIGN.LEFT):
    """paras: (text, size, color, font, space_after, bullet)."""
    tb = slide.shapes.add_textbox(Inches(x), Inches(y), Inches(w), Inches(h))
    tf = tb.text_frame
    tf.word_wrap = True
    tf.margin_left = tf.margin_right = Inches(0.02)
    tf.margin_top = tf.margin_bottom = Inches(0.02)
    tf.vertical_anchor = anchor
    for i, para in enumerate(paras):
        text, size, color, font, after, bullet = (list(para) + [None] * 6)[:6]
        p = tf.paragraphs[0] if i == 0 else tf.add_paragraph()
        p.alignment = align
        if after:
            p.space_after = Pt(after)
        if bullet:
            b = p.add_run()
            b.text = "●  "
            style_run(b, (size or 12) - 3, DEEP_RED, False, BODY)
        r = p.add_run()
        r.text = text
        style_run(r, size or 12, color or INK, False, font or BODY)
    return tb


def card(slide, x, y, w, h, fill=CARD, line=None):
    c = slide.shapes.add_shape(MSO_SHAPE.ROUNDED_RECTANGLE, Inches(x), Inches(y), Inches(w), Inches(h))
    c.adjustments[0] = 0.07
    c.fill.solid()
    c.fill.fore_color.rgb = fill
    if line:
        c.line.color.rgb = line
        c.line.width = Pt(1)
    else:
        c.line.fill.background()
    c.shadow.inherit = False
    return c


def badge(slide, x, y, d, label, fill=RED, ink=WHITE, size=11):
    b = slide.shapes.add_shape(MSO_SHAPE.OVAL, Inches(x), Inches(y), Inches(d), Inches(d))
    b.fill.solid()
    b.fill.fore_color.rgb = fill
    b.line.fill.background()
    b.shadow.inherit = False
    tf = b.text_frame
    tf.margin_left = tf.margin_right = tf.margin_top = tf.margin_bottom = 0
    tf.vertical_anchor = MSO_ANCHOR.MIDDLE
    p = tf.paragraphs[0]
    p.alignment = PP_ALIGN.CENTER
    r = p.add_run()
    r.text = label
    style_run(r, size, ink, False, HEAD)


def picture(slide, name, x, y, w=None, h=None):
    pic = slide.shapes.add_picture(os.path.join(SHOTS, name), Inches(x), Inches(y),
                                   Inches(w) if w else None, Inches(h) if h else None)
    pic.line.color.rgb = LINE
    pic.line.width = Pt(0.75)
    return pic


def arrow(slide, x1, y1, x2, y2, color=RED):
    c = slide.shapes.add_connector(MSO_CONNECTOR.STRAIGHT, Inches(x1), Inches(y1), Inches(x2), Inches(y2))
    c.line.color.rgb = color
    c.line.width = Pt(1.5)
    ln = c.line._get_or_add_ln()
    ln.append(ln.makeelement("{http://schemas.openxmlformats.org/drawingml/2006/main}tailEnd",
                             {"type": "triangle", "w": "med", "len": "med"}))


def table(slide, x, y, w, rows, col_w, size=10.5, row_h=0.36):
    t = slide.shapes.add_table(len(rows), len(rows[0]), Inches(x), Inches(y), Inches(w), Inches(row_h * len(rows))).table
    for i, cw in enumerate(col_w):
        t.columns[i].width = Inches(cw)
    for r, row in enumerate(rows):
        t.rows[r].height = Inches(row_h)
        for c, val in enumerate(row):
            cell = t.cell(r, c)
            cell.fill.solid()
            cell.fill.fore_color.rgb = RED if r == 0 else (CARD if r % 2 == 0 else WHITE)
            cell.margin_left = Inches(0.1)
            cell.margin_top = cell.margin_bottom = Inches(0.03)
            cell.vertical_anchor = MSO_ANCHOR.MIDDLE
            p = cell.text_frame.paragraphs[0]
            p.text = ""
            cell.text_frame.word_wrap = True
            run = p.add_run()
            run.text = val
            style_run(run, size, WHITE if r == 0 else (INK if c == 0 else GREY), False, HEAD if (r == 0 or c == 0) else BODY)
    return t


S = prs.slides

# ------------------------------------------------------------------ 1. cover
s = S[0]
values = {
    "Team Name :": "Plico",
    "Team Leader Name :": "Nihal Gupta",
    "Problem Statement :": "Candidates rarely get to practise an interview out loud, for their actual role, with real follow-ups.",
}
for sh in text_shapes(s):
    label = sh.text_frame.text.strip()
    if label in values:
        r = sh.text_frame.paragraphs[0].add_run()
        r.text = "  " + values[label]
        style_run(r, 15, INK, False, BODY)
        sh.text_frame.word_wrap = True
        if label == "Problem Statement :":
            sh.width = Inches(7.35)  # stop before the logo
            sh.height = Inches(0.7)  # two lines
if os.path.exists(MARK):
    s.shapes.add_picture(MARK, Inches(8.15), Inches(3.72), height=Inches(1.42))

# ------------------------------------------------------- 2. brief (verbatim heading)
s = S[1]
top = keep_heading_only(s) + 0.1
textbox(s, 0.7, top, 4.1, 3.6, [
    ("Plico is a mock interview on a voice call, built for Indian job seekers.", 13.5, INK, HEAD, 10),
    ("Name the role, add your CV and the job description, pick the round. A panel of AI interviewers "
     "introduces itself, asks first, follows up, reacts and pushes back, in English, Hindi or Hinglish.", 11.5, GREY, BODY, 10),
    ("Live at plico.live", 11.5, INK, BODY, 4, True),
    ("1 to 8 interviewers, each with their own style", 11.5, INK, BODY, 4, True),
    ("Rounds from DSA and system design to HR and case studies", 11.5, INK, BODY, 4, True),
])
picture(s, "call.png", 5.0, top + 0.05, w=4.4)

# --------------------------------------------------- 3. opportunity (verbatim)
s = S[2]
top = keep_heading_only(s) + 0.08
qs = [
    ("How different is it from any of the other existing ideas?", [
        "A panel, not a chatbot: several interviewers, each with a role and a style",
        "Questions built from your CV, the job and the round",
        "Blunt, realistic reactions; hints only when you're close",
    ]),
    ("How will it be able to solve the problem?", [
        "Practise out loud, under questioning, whenever you want",
        "Follow-ups expose vague and rehearsed answers",
        "A report tells you exactly what to prepare",
    ]),
    ("USP of the proposed solution", [
        "Your exact interview: role, CV, round, panel",
        "A shared board for code, system design and cases",
        "Built for India: Hinglish, PSU boards, campus rounds, rupee pricing",
    ]),
]
for i, (q, items) in enumerate(qs):
    x = 0.55 + i * 3.02
    card(s, x, top, 2.85, 3.55)
    textbox(s, x + 0.18, top + 0.15, 2.5, 0.85, [(q, 12, DEEP_RED, HEAD)])
    textbox(s, x + 0.18, top + 1.0, 2.5, 2.45, [(t, 10.5, INK, BODY, 8, True) for t in items])

# ------------------------------------------------------ 4. features (verbatim)
s = S[3]
top = keep_heading_only(s) + 0.08
feats = [
    ("The panel asks first", "Introductions, then “Tell me about yourself”"),
    ("Your CV and the job", "PDF, Word or pasted text shape the questions"),
    ("Interview rounds", "DSA, LLD, system design, machine coding, SQL, cases, puzzles, HR"),
    ("Ready-made panels", "PSU board, IT campus, startup founder, consulting, US big tech, one-on-one"),
    ("Shared board", "Sketch, code and notes; one writer at a time"),
    ("Realistic reactions", "Confused, wants clarity, unconvinced, annoyed; rare hints"),
    ("Hands-free voice", "Pause to send; “Are you there?” when you go quiet"),
    ("Optional report", "Every answer and what to prepare, about one credit"),
]
for i, (head, line) in enumerate(feats):
    col, row = i % 2, i // 2
    x, y = 0.55 + col * 4.5, top + row * 0.88
    card(s, x, y, 4.35, 0.78)
    badge(s, x + 0.14, y + 0.17, 0.44, str(i + 1))
    textbox(s, x + 0.72, y + 0.06, 3.5, 0.68, [(head, 11.5, INK, HEAD, 1), (line, 9.5, GREY, BODY)], anchor=MSO_ANCHOR.MIDDLE)

# --------------------------------------------------- 5. process flow (verbatim)
s = S[4]
top = keep_heading_only(s) + 0.1
steps = [
    ("Sign in", "Google, one tap"),
    ("Set up", "Role, CV, job description, round"),
    ("Pick the panel", "Ready-made, one-on-one, or your own"),
    ("Introductions", "Panel greets you; you introduce yourself"),
    ("The interview", "Questions, follow-ups, hand-overs, the board"),
    ("Report", "Only if you ask, about one credit"),
]
bw, bh, gap_x, gap_y = 2.7, 1.25, 3.1, 1.75
for i, (head, line) in enumerate(steps):
    row = i // 3
    col = i % 3 if row == 0 else 2 - (i % 3)
    x, y = 0.6 + col * gap_x, top + row * gap_y
    card(s, x, y, bw, bh, fill=WHITE, line=LINE)
    badge(s, x + 0.16, y + 0.16, 0.4, str(i + 1))
    textbox(s, x + 0.16, y + 0.62, bw - 0.32, 0.6, [(head, 12, INK, HEAD, 1), (line, 9.5, GREY, BODY)])
for i in range(2):
    x1 = 0.6 + i * gap_x + bw + 0.05
    arrow(s, x1, top + bh / 2, x1 + gap_x - bw - 0.1, top + bh / 2)
arrow(s, 0.6 + 2 * gap_x + bw / 2, top + bh + 0.05, 0.6 + 2 * gap_x + bw / 2, top + gap_y - 0.05)
for c in (2, 1):
    x1 = 0.6 + c * gap_x - 0.05
    arrow(s, x1, top + gap_y + bh / 2, x1 - (gap_x - bw - 0.1), top + gap_y + bh / 2)

# ---------------------------------------------------- 6. wireframes (verbatim)
s = S[5]
top = keep_heading_only(s) + 0.1
picture(s, "setup.png", 0.55, top, w=4.35)
picture(s, "panel.png", 5.1, top, w=4.35)
textbox(s, 0.55, top + 2.38, 4.35, 0.5, [("Set up: role, CV and job description, the round", 10.5, GREY)])
textbox(s, 5.1, top + 2.38, 4.35, 0.5, [("Panel: ready-made panels and custom interviewers", 10.5, GREY)])

# -------------------------------------------------- 7. architecture (verbatim)
s = S[6]
top = keep_heading_only(s) + 0.08


def node(x, y, w, h, head, lines, fill=CARD, head_color=INK, line=None):
    card(s, x, y, w, h, fill=fill, line=line)
    textbox(s, x + 0.12, y + 0.08, w - 0.24, h - 0.16,
            [(head, 10.5, head_color, HEAD, 2)] + [(l, 8.5, GREY, BODY, 1) for l in lines], anchor=MSO_ANCHOR.MIDDLE)


node(0.5, top + 0.05, 2.3, 1.25, "Client", ["Flutter web app (CanvasKit) at /app", "Static landing page at /", "Mic audio compressed per answer"])
node(0.5, top + 1.5, 2.3, 1.05, "Identity", ["Google Identity Services ID token", "verified server-side, HMAC session"])
node(3.25, top + 0.05, 3.15, 2.5, "Plico API on Cloud Run", [
    "Node 22, Hono, TypeScript; stateless, scales 0 to N",
    "asia-southeast1, close to the database",
    "Session engine: rounds, turn-taking, board lock",
    "Panel orchestrator: plans questions, judges answers, follow-ups and hand-overs",
    "Metering: every model call priced in tokens, debited from an append-only credit ledger",
], fill=WHITE, head_color=DEEP_RED, line=RED)
node(6.85, top + 0.05, 2.65, 1.3, "Gemini on Vertex AI", [
    "Flash: question planning and judging, JSON-schema outputs",
    "Flash-Lite: speech to text, CV parsing",
    "Flash TTS: voices, prefetched a turn ahead",
])
node(6.85, top + 1.48, 2.65, 0.7, "Neon Postgres", ["Users, credit ledger, payments, interview log"])
node(6.85, top + 2.25, 2.65, 0.55, "Razorpay", ["Orders API, HMAC-verified webhooks"])
arrow(s, 2.84, top + 0.67, 3.21, top + 0.9)
arrow(s, 2.84, top + 2.0, 3.21, top + 1.8)
arrow(s, 6.44, top + 0.9, 6.81, top + 0.7)
arrow(s, 6.44, top + 1.6, 6.81, top + 1.8)
arrow(s, 6.44, top + 2.25, 6.81, top + 2.52)
textbox(s, 0.5, top + 2.92, 9.0, 0.7, [
    ("Secrets live in Secret Manager behind a least-privilege service account. CVs and job descriptions stay on the "
     "device and travel only with the request that needs them; nothing is logged. Audio is transcribed and discarded. "
     "A daily spend cap and a credit check before every model call keep AI cost bounded.", 9, GREY),
])

# --------------------------------------------------- 8. technologies (verbatim)
s = S[7]
top = keep_heading_only(s) + 0.08
table(s, 0.55, top, 8.9, [
    ("Layer", "Technology"),
    ("App", "Flutter 3 (Dart), one codebase for web and Android"),
    ("Landing page", "Hand-written HTML and CSS, no framework"),
    ("API", "Node.js 22, Hono, TypeScript, Zod validation"),
    ("AI", "Gemini Flash, Flash-Lite and Flash TTS on Google Vertex AI"),
    ("Database", "Neon serverless Postgres"),
    ("Hosting", "Google Cloud Run, Cloud Build, Secret Manager"),
    ("Sign-in and payments", "Google Identity Services, Razorpay"),
    ("Source", "GitHub, public repository"),
], [2.4, 6.5], size=10.5, row_h=0.37)

# ----------------------------------------------------------- 9. cost (verbatim)
s = S[8]
top = keep_heading_only(s) + 0.08
textbox(s, 0.55, top, 4.3, 0.3, [("Unit economics, per interview hour", 11.5, DEEP_RED, HEAD)])
stats = [("₹42", "AI cost with spoken voices"), ("₹19", "AI cost with the panel in text"), ("₹100–163", "revenue per hour across the three packs")]
for i, (big, small) in enumerate(stats):
    y = top + 0.38 + i * 0.82
    card(s, 0.55, y, 4.3, 0.72)
    textbox(s, 0.72, y + 0.06, 1.75, 0.6, [(big, 20, RED, HEAD)], anchor=MSO_ANCHOR.MIDDLE)
    textbox(s, 2.45, y + 0.06, 2.3, 0.6, [(small, 9.5, GREY)], anchor=MSO_ANCHOR.MIDDLE)
textbox(s, 0.55, top + 2.88, 4.3, 0.7, [
    ("Where the hour goes: voices about 57%, question planning and judging 25%, speech to text 18%.", 9.5, GREY),
])
textbox(s, 5.1, top, 4.4, 0.3, [("Monthly, at 1,000 users practising 2 hours each", 11.5, DEEP_RED, HEAD)])
table(s, 5.1, top + 0.38, 4.4, [
    ("Item", "Per month"),
    ("Gemini on Vertex AI (2,000 hours)", "₹84,000"),
    ("Cloud Run, scales to zero when idle", "₹4,000"),
    ("Neon Postgres", "₹1,700"),
    ("Payment fees, about 2.4%", "₹5,300"),
    ("Revenue at ₹110 per hour", "₹2,20,000"),
    ("Gross margin", "about 57%"),
], [2.95, 1.45], size=9.5, row_h=0.33)
textbox(s, 5.1, top + 2.82, 4.4, 0.75, [
    ("Levers: text-only panels cut AI cost by about 55%; fixed lines are cached; CVs are trimmed before "
     "every call; a daily spend cap bounds the worst case.", 9.5, GREY),
])

# ------------------------------------------------------ 10. snapshots (verbatim)
s = S[9]
top = keep_heading_only(s) + 0.05
for i, (name, cap) in enumerate([("landing.png", "Landing page"), ("setup.png", "Set up"), ("call.png", "Interview with the shared board"), ("report.png", "Report")]):
    col, row = i % 2, i // 2
    x, y = 0.55 + col * 4.5, top + row * 1.82
    picture(s, name, x, y, h=1.5)
    textbox(s, x, y + 1.52, 4.2, 0.26, [(cap, 9.5, GREY)])

# ---------------------------------------------------- 11. performance (verbatim)
s = S[10]
top = keep_heading_only(s) + 0.08
perf = [
    ("~2.5 s", "for an interviewer to judge an answer and reply, down from ~6 s after tuning the model's reasoning depth"),
    ("~0.6 s", "saved on every spoken line by choosing the faster speech model"),
    ("$0.21", "measured AI cost of a busy 30-minute session with spoken voices"),
    ("25", "automated tests: 16 interview-flow tests and 9 prompt tests, all passing"),
]
for i, (big, small) in enumerate(perf):
    col, row = i % 2, i // 2
    x, y = 0.55 + col * 4.5, top + row * 1.68
    card(s, x, y, 4.35, 1.5)
    textbox(s, x + 0.25, y + 0.12, 3.9, 0.6, [(big, 24, RED, HEAD)])
    textbox(s, x + 0.25, y + 0.78, 3.9, 0.66, [(small, 10, GREY)])

# --------------------------------------------------------- 12. future (verbatim)
s = S[11]
top = keep_heading_only(s) + 0.08
nexts = [
    ("Interviewers as agents", "They see your board as you write and decide when to wait, hint or step in"),
    ("Run the code", "DSA and machine-coding answers run against test cases"),
    ("More fields", "Rounds for finance, sales, design and government exams"),
    ("Colleges", "Placement cells give every student practice and track progress"),
    ("Android app", "On the Play Store from the same Flutter code"),
    ("Progress over time", "See which answers improve across interviews"),
]
for i, (head, line) in enumerate(nexts):
    col, row = i % 2, i // 2
    x, y = 0.55 + col * 4.5, top + row * 1.15
    card(s, x, y, 4.35, 1.0)
    badge(s, x + 0.16, y + 0.28, 0.44, str(i + 1))
    textbox(s, x + 0.76, y + 0.08, 3.45, 0.86, [(head, 11.5, INK, HEAD, 1), (line, 9.5, GREY)], anchor=MSO_ANCHOR.MIDDLE)

# ------------------------------------------------------ 13. links (verbatim)
s = S[12]
top = keep_heading_only(s) + 0.12
for i, (k, v) in enumerate([("Live app", "https://plico.live"), ("GitHub", "https://github.com/noblenihal/plico"), ("Demo video", "To be added")]):
    y = top + i * 0.95
    card(s, 0.55, y, 8.9, 0.78)
    textbox(s, 0.8, y + 0.1, 2.2, 0.58, [(k, 12.5, DEEP_RED, HEAD)], anchor=MSO_ANCHOR.MIDDLE)
    tb = textbox(s, 3.0, y + 0.1, 6.3, 0.58, [(v, 13, INK)], anchor=MSO_ANCHOR.MIDDLE)
    if v.startswith("http"):
        tb.text_frame.paragraphs[0].runs[0].hyperlink.address = v

# ------------------------------------------------- 14. additional (verbatim)
s = S[13]
top = keep_heading_only(s) + 0.12
card(s, 0.55, top, 4.35, 2.4)
textbox(s, 0.8, top + 0.2, 3.9, 2.1, [
    ("Team Plico", 15, DEEP_RED, HEAD, 8),
    ("Nihal Gupta, team leader", 12, INK, BODY, 4),
    ("Noble LLM Studio, New Delhi", 11, GREY, BODY, 4),
    ("nihalgupta11213@gmail.com", 11, GREY, BODY, 4),
    ("plico.live", 11, GREY, BODY, 4),
])
picture(s, "landing.png", 5.1, top, w=4.35)

prs.save(OUT)
print("saved", OUT)
