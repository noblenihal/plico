"""Fills the Build 2036 template with Plico's submission, in Plico's colours.

Keeps every template slide, its order and its event header image. Adds a navy
background behind each content slide, replaces the instruction text with a
title, and composes the content on top.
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
OUT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "Plico - Build 2036 Prototype Submission.pptx")
MARK = "/Users/admin/Documents/desktop-items/Projects/stat/plico/design/mark-on-dark.png"

NAVY = RGBColor(0x11, 0x18, 0x2B)
PANEL = RGBColor(0x1C, 0x26, 0x40)
PANEL_2 = RGBColor(0x2A, 0x35, 0x52)
CREAM = RGBColor(0xF5, 0xF2, 0xEA)
SUBTLE = RGBColor(0xA9, 0xB0, 0xC2)
AMBER = RGBColor(0xFC, 0xA8, 0x45)
AMBER_INK = RGBColor(0x2B, 0x16, 0x00)
CORAL = RGBColor(0xE6, 0x73, 0x54)
EMERALD = RGBColor(0x3C, 0xCB, 0x9A)
INK_DARK = RGBColor(0x20, 0x27, 0x29)

HEAD = "Lexend"
BODY = "Arial"

prs = Presentation(TEMPLATE)
SW, SH = prs.slide_width, prs.slide_height


def send_to_back(slide, shape):
    tree = slide.shapes._spTree
    tree.remove(shape._element)
    tree.insert(2, shape._element)


def navy_background(slide):
    bg = slide.shapes.add_shape(MSO_SHAPE.RECTANGLE, 0, 0, SW, SH)
    bg.fill.solid()
    bg.fill.fore_color.rgb = NAVY
    bg.line.fill.background()
    bg.name = "Plico background"
    send_to_back(slide, bg)


def text_shapes(slide):
    return [s for s in slide.shapes if s.has_text_frame and s.text_frame.text.strip()]


def style_run(run, size, color=CREAM, bold=False, font=BODY):
    run.font.size = Pt(size)
    run.font.bold = bold
    run.font.name = font
    run.font.color.rgb = color


def set_title(slide, title):
    shapes = text_shapes(slide)
    t = shapes[0]
    for extra in shapes[1:]:
        extra._element.getparent().remove(extra._element)
    t.left, t.top, t.width, t.height = Inches(0.5), Inches(0.62), Inches(9.0), Inches(0.6)
    tf = t.text_frame
    tf.clear()
    tf.word_wrap = True
    tf.margin_left = tf.margin_right = 0
    tf.vertical_anchor = MSO_ANCHOR.TOP
    p = tf.paragraphs[0]
    p.alignment = PP_ALIGN.LEFT
    r = p.add_run()
    r.text = title
    style_run(r, 24, CREAM, True, HEAD)
    t.name = "Title"


def textbox(slide, x, y, w, h, paras, name=None, anchor=MSO_ANCHOR.TOP):
    """paras: list of (text, size, color, bold, font, space_after_pt, bullet)."""
    tb = slide.shapes.add_textbox(Inches(x), Inches(y), Inches(w), Inches(h))
    tf = tb.text_frame
    tf.word_wrap = True
    tf.margin_left = tf.margin_right = Inches(0.02)
    tf.margin_top = tf.margin_bottom = Inches(0.02)
    tf.vertical_anchor = anchor
    first = True
    for para in paras:
        text, size, color, bold, font, after, bullet = (list(para) + [None] * 7)[:7]
        p = tf.paragraphs[0] if first else tf.add_paragraph()
        first = False
        if after:
            p.space_after = Pt(after)
        r = p.add_run()
        r.text = ("•  " + text) if bullet else text
        style_run(r, size or 14, color or CREAM, bool(bold), font or BODY)
    if name:
        tb.name = name
    return tb


def card(slide, x, y, w, h, fill=PANEL, name=None, radius=0.06):
    c = slide.shapes.add_shape(MSO_SHAPE.ROUNDED_RECTANGLE, Inches(x), Inches(y), Inches(w), Inches(h))
    c.adjustments[0] = radius
    c.fill.solid()
    c.fill.fore_color.rgb = fill
    c.line.fill.background()
    c.shadow.inherit = False
    if name:
        c.name = name
    return c


def badge(slide, x, y, d, label, fill=AMBER, ink=AMBER_INK, size=12):
    b = slide.shapes.add_shape(MSO_SHAPE.OVAL, Inches(x), Inches(y), Inches(d), Inches(d))
    b.fill.solid()
    b.fill.fore_color.rgb = fill
    b.line.fill.background()
    tf = b.text_frame
    tf.margin_left = tf.margin_right = tf.margin_top = tf.margin_bottom = 0
    tf.vertical_anchor = MSO_ANCHOR.MIDDLE
    p = tf.paragraphs[0]
    p.alignment = PP_ALIGN.CENTER
    r = p.add_run()
    r.text = label
    style_run(r, size, ink, True, HEAD)
    return b


def picture(slide, name, x, y, w=None, h=None, border=True):
    path = os.path.join(SHOTS, name)
    if not os.path.exists(path):
        ph = card(slide, x, y, w or 4, h or 2.2, fill=PANEL_2, name=f"Missing {name}")
        return ph
    pic = slide.shapes.add_picture(path, Inches(x), Inches(y), Inches(w) if w else None, Inches(h) if h else None)
    if border:
        pic.line.color.rgb = PANEL_2
        pic.line.width = Pt(1)
    pic.name = name
    return pic


def arrow(slide, x1, y1, x2, y2):
    c = slide.shapes.add_connector(MSO_CONNECTOR.STRAIGHT, Inches(x1), Inches(y1), Inches(x2), Inches(y2))
    c.line.color.rgb = AMBER
    c.line.width = Pt(1.75)
    ln = c.line._get_or_add_ln()
    tail = ln.makeelement("{http://schemas.openxmlformats.org/drawingml/2006/main}tailEnd", {"type": "triangle", "w": "med", "len": "med"})
    ln.append(tail)
    return c


slides = prs.slides

# ------------------------------------------------------------------ 1. cover
s = slides[0]
fill = {"Team Name :": "  Plico (Noble LLM Studio)", "Team Leader Name :": "  Nihal Gupta",
        "Problem Statement :": "  Candidates rarely get to practise interviews out loud, for their actual role, with real follow-ups."}
for sh in text_shapes(s):
    label = sh.text_frame.text.strip()
    if label in fill:
        p = sh.text_frame.paragraphs[0]
        r = p.add_run()
        r.text = fill[label]
        style_run(r, 15, INK_DARK, False, BODY)
        sh.text_frame.word_wrap = True
if os.path.exists(MARK):
    m = s.shapes.add_picture(MARK, Inches(8.7), Inches(4.05), height=Inches(0.62))
    m.name = "Plico mark"

# ------------------------------------------------------------------ 2. brief
s = slides[1]
navy_background(s)
set_title(s, "Plico: rehearse your exact interview")
textbox(s, 0.5, 1.4, 4.2, 3.7, [
    ("Plico is a mock interview on a voice call. Name the role, add your CV or the job description, "
     "pick the round, and a panel of AI interviewers asks first, follows up and pushes back, "
     "in English, Hindi or Hinglish.", 14, CREAM, False, BODY, 12),
    ("Live at plico.live, sign in with Google", 13, SUBTLE, False, BODY, 6, True),
    ("1 to 8 interviewers, each with their own style", 13, SUBTLE, False, BODY, 6, True),
    ("100 free credits, about an hour, for the first 100 users", 13, SUBTLE, False, BODY, 6, True),
], name="Brief")
picture(s, "call.png", 4.95, 1.42, w=4.55)

# ------------------------------------------------------------ 3. opportunity
s = slides[2]
navy_background(s)
set_title(s, "Why Plico: a real panel, not a chatbot")
cols = [
    ("How it's different", [
        "A panel of 1 to 8 interviewers, each with a role and a style",
        "Questions from your CV, the job and the round you pick",
        "They react like people: confused, unconvinced, sometimes a hint",
    ]),
    ("How it solves the problem", [
        "Practise out loud, under questioning, any time",
        "Follow-ups catch vague or rehearsed answers",
        "A report shows what to fix before the real one",
    ]),
    ("What makes it stand out", [
        "Your role, your CV, your round, in Hinglish too",
        "A shared board for code, system design and cases",
        "Pay per use: about ₹42 of AI per hour, packs from ₹49",
    ]),
]
for i, (head, items) in enumerate(cols):
    x = 0.5 + i * 3.05
    card(s, x, 1.42, 2.85, 3.75, name=f"Card {head}")
    textbox(s, x + 0.22, 1.6, 2.45, 0.6, [(head, 15, AMBER, True, HEAD)])
    textbox(s, x + 0.22, 2.2, 2.45, 2.8, [(t, 13, CREAM, False, BODY, 10, True) for t in items])

# --------------------------------------------------------------- 4. features
s = slides[3]
navy_background(s)
set_title(s, "What Plico does")
feats = [
    ("Panel asks first", "Introductions, then 'Tell me about yourself'"),
    ("Your CV and the job", "Upload a PDF or Word file, or paste text"),
    ("Interview rounds", "DSA, LLD, system design, machine coding, SQL, cases, puzzles, HR"),
    ("Ready-made panels", "PSU board, IT campus, startup, consulting, US big tech, one-on-one"),
    ("Shared board", "Sketch, code and notes; one writer at a time"),
    ("Realistic reactions", "Confused, wants clarity, annoyed, occasional hints"),
    ("Hands-free voice", "Pause to send; 'Are you there?' if you go quiet"),
    ("Optional report", "Every answer and what to prepare, about 1 credit"),
]
for i, (head, line) in enumerate(feats):
    col, row = i % 2, i // 2
    x, y = 0.5 + col * 4.6, 1.38 + row * 0.98
    card(s, x, y, 4.4, 0.86, name=f"Feature {head}")
    badge(s, x + 0.16, y + 0.2, 0.46, str(i + 1))
    textbox(s, x + 0.78, y + 0.08, 3.5, 0.75, [(head, 14, CREAM, True, HEAD, 2), (line, 11.5, SUBTLE, False, BODY)],
            anchor=MSO_ANCHOR.MIDDLE)

# ------------------------------------------------------------ 5. process flow
s = slides[4]
navy_background(s)
set_title(s, "How an interview flows")
steps = [
    ("1", "Sign in", "with Google"),
    ("2", "Set it up", "Role, CV or job, round"),
    ("3", "Choose the panel", "Ready-made or your own"),
    ("4", "Introductions", "Panel says hello; you introduce yourself"),
    ("5", "The interview", "Questions, follow-ups, reactions, the board"),
    ("6", "Report", "Only if you want it"),
]
bw, bh = 2.75, 1.45
for i, (n, head, line) in enumerate(steps):
    row, col = i // 3, i % 3
    if row == 1:
        col = 2 - col  # the second row runs back, right to left
    x, y = 0.55 + col * 3.15, 1.45 + row * 1.95
    card(s, x, y, bw, bh, name=f"Step {n}")
    badge(s, x + 0.18, y + 0.18, 0.42, n)
    textbox(s, x + 0.18, y + 0.68, bw - 0.36, 0.72, [(head, 14, CREAM, True, HEAD, 2), (line, 11.5, SUBTLE, False, BODY)])
for i in range(5):
    if i == 2:
        arrow(s, 0.55 + 2 * 3.15 + bw / 2, 1.45 + bh + 0.06, 0.55 + 2 * 3.15 + bw / 2, 1.45 + 1.95 - 0.06)
    elif i < 2:
        x1 = 0.55 + i * 3.15 + bw + 0.06
        arrow(s, x1, 1.45 + bh / 2, x1 + 3.15 - bw - 0.12, 1.45 + bh / 2)
    else:
        c = 2 - (i - 3)
        x1 = 0.55 + c * 3.15 - 0.06
        arrow(s, x1, 1.45 + 1.95 + bh / 2, x1 - (3.15 - bw - 0.12), 1.45 + 1.95 + bh / 2)

# ------------------------------------------------------------- 6. wireframes
s = slides[5]
navy_background(s)
set_title(s, "The screens")
picture(s, "setup.png", 0.5, 1.4, w=4.4)
picture(s, "panel.png", 5.1, 1.4, w=4.4)
textbox(s, 0.5, 4.8, 4.4, 0.4, [("Set up: role, CV, job description, round", 12, SUBTLE)])
textbox(s, 5.1, 4.8, 4.4, 0.4, [("Panel: ready-made panels and your own interviewers", 12, SUBTLE)])

# ----------------------------------------------------------- 7. architecture
s = slides[6]
navy_background(s)
set_title(s, "Architecture")


def node(x, y, w, h, head, line, fill=PANEL, head_color=CREAM):
    card(s, x, y, w, h, fill=fill, name=f"Node {head}")
    textbox(s, x + 0.14, y + 0.1, w - 0.28, h - 0.2, [(head, 13, head_color, True, HEAD, 2), (line, 10.5, SUBTLE, False, BODY)],
            anchor=MSO_ANCHOR.MIDDLE)


node(0.5, 1.5, 2.45, 1.2, "Plico app", "Flutter web at plico.live/app; Android-ready")
node(0.5, 3.15, 2.45, 1.2, "Landing page", "Static HTML and CSS at plico.live")
node(3.75, 2.25, 2.5, 1.35, "Plico API", "Node.js, Hono, TypeScript on Google Cloud Run", fill=PANEL_2, head_color=AMBER)
node(7.05, 1.32, 2.45, 1.0, "Gemini on Vertex AI", "Questions, judging, voices, transcription, CV reading")
node(7.05, 2.45, 2.45, 0.8, "Neon Postgres", "Accounts, credits ledger, interview logs")
node(7.05, 3.38, 2.45, 0.7, "Google Sign-In", "Accounts")
node(7.05, 4.2, 2.45, 0.7, "Razorpay", "Credit packs")
arrow(s, 2.99, 2.1, 3.71, 2.6)
arrow(s, 2.99, 3.75, 3.71, 3.25)
for y in (1.82, 2.85, 3.73, 4.55):
    arrow(s, 6.29, 2.92, 7.01, y)

# ----------------------------------------------------------- 8. technologies
s = slides[7]
navy_background(s)
set_title(s, "Technologies")
rows = [
    ("App", "Flutter 3.50 (Dart): web now, Android-ready"),
    ("Landing", "Hand-built HTML and CSS"),
    ("API", "Node.js, Hono, TypeScript, Zod"),
    ("AI", "Gemini 3.7 Flash (questions, judging), 3.5 Flash-Lite (speech to text, CV reading), 3.8 Flash TTS (voices), on Vertex AI"),
    ("Data", "Neon Postgres"),
    ("Hosting", "Google Cloud Run, Cloud Build, Secret Manager, custom domain"),
    ("Sign-in and payments", "Google Sign-In, Razorpay"),
    ("Code", "github.com/noblenihal/plico (public)"),
]
table = s.shapes.add_table(len(rows), 2, Inches(0.5), Inches(1.4), Inches(9.0), Inches(3.8)).table
table.columns[0].width = Inches(2.2)
table.columns[1].width = Inches(6.8)
for r, (k, v) in enumerate(rows):
    for c, val in enumerate((k, v)):
        cell = table.cell(r, c)
        cell.fill.solid()
        cell.fill.fore_color.rgb = PANEL if r % 2 == 0 else NAVY
        cell.margin_left = Inches(0.12)
        tf = cell.text_frame
        tf.word_wrap = True
        p = tf.paragraphs[0]
        p.text = ""
        run = p.add_run()
        run.text = val
        style_run(run, 12, AMBER if c == 0 else CREAM, c == 0, HEAD if c == 0 else BODY)

# ------------------------------------------------------------------ 9. cost
s = slides[8]
navy_background(s)
set_title(s, "What it costs to run")
stats = [("₹42", "AI cost per hour of interview, with voices"), ("₹19", "per hour with the panel in text"), ("₹0", "when nobody is using it (Cloud Run scales to zero)")]
for i, (big, small) in enumerate(stats):
    x = 0.5 + i * 3.05
    card(s, x, 1.42, 2.85, 1.55)
    textbox(s, x + 0.2, 1.5, 2.45, 0.75, [(big, 34, AMBER, True, HEAD)])
    textbox(s, x + 0.2, 2.25, 2.45, 0.65, [(small, 11.5, SUBTLE)])
packs = [("Pack", "Price", "Practice", "Margin"), ("30 credits", "₹49", "about 18 min", "~72%"), ("90 credits", "₹99", "about 54 min", "~59%"), ("200 credits", "₹199", "about 2 hours", "~55%")]
t = s.shapes.add_table(4, 4, Inches(0.5), Inches(3.2), Inches(9.0), Inches(1.6)).table
for r, row in enumerate(packs):
    for c, val in enumerate(row):
        cell = t.cell(r, c)
        cell.fill.solid()
        cell.fill.fore_color.rgb = PANEL_2 if r == 0 else (PANEL if r % 2 else NAVY)
        p = cell.text_frame.paragraphs[0]
        p.text = ""
        run = p.add_run()
        run.text = val
        style_run(run, 12, AMBER if r == 0 else CREAM, r == 0, HEAD if r == 0 else BODY)
textbox(s, 0.5, 4.88, 9.0, 0.4, [("1 credit = $0.005 of real AI cost. About 100 credits an hour with voices. Margins after Razorpay fees. Payments open once Razorpay approves plico.live.", 10.5, SUBTLE)])

# ------------------------------------------------------------- 10. snapshots
s = slides[9]
navy_background(s)
set_title(s, "Snapshots of the prototype")
for i, (name, cap) in enumerate([("landing.png", "Landing page"), ("setup.png", "Set up"), ("call.png", "The interview"), ("report.png", "The report")]):
    col, row = i % 2, i // 2
    x, y = 0.5 + col * 4.6, 1.35 + row * 2.05
    picture(s, name, x, y, h=1.65)
    textbox(s, x, y + 1.68, 4.3, 0.3, [(cap, 11, SUBTLE)])

# ---------------------------------------------------------- 11. performance
s = slides[10]
navy_background(s)
set_title(s, "Performance")
perf = [
    ("~2.5 s", "for an interviewer to judge an answer and reply, down from ~6 s, by lowering the model's thinking level"),
    ("$0.21", "measured AI cost of a busy 30-minute session with spoken voices"),
    ("0.6 s", "saved on every spoken line by the faster TTS model"),
    ("25", "automated tests passing: 16 app flow tests and 9 prompt tests"),
]
for i, (big, small) in enumerate(perf):
    col, row = i % 2, i // 2
    x, y = 0.5 + col * 4.6, 1.42 + row * 1.85
    card(s, x, y, 4.4, 1.65)
    textbox(s, x + 0.25, y + 0.12, 3.9, 0.7, [(big, 30, AMBER, True, HEAD)])
    textbox(s, x + 0.25, y + 0.85, 3.9, 0.75, [(small, 12, CREAM)])
textbox(s, 0.5, 5.05, 9.0, 0.3, [("Measured during development on the live engine.", 10.5, SUBTLE)])

# ----------------------------------------------------------------- 12. future
s = slides[11]
navy_background(s)
set_title(s, "What's next")
nexts = [
    ("Interviewers as agents", "They watch your board as you write, and decide when to wait, hint or step in"),
    ("Run the code", "Execute DSA and machine-coding answers against test cases"),
    ("More fields", "Rounds for finance, sales, design and government exams"),
    ("Colleges", "Placement cells give every student practice and see progress"),
    ("Android app", "On the Play Store, from the same Flutter code"),
    ("Progress over time", "Track which answers improve across interviews"),
]
for i, (head, line) in enumerate(nexts):
    col, row = i % 2, i // 2
    x, y = 0.5 + col * 4.6, 1.38 + row * 1.27
    card(s, x, y, 4.4, 1.12)
    badge(s, x + 0.18, y + 0.33, 0.46, str(i + 1), fill=EMERALD, ink=NAVY)
    textbox(s, x + 0.82, y + 0.1, 3.45, 0.95, [(head, 14, CREAM, True, HEAD, 2), (line, 11.5, SUBTLE)], anchor=MSO_ANCHOR.MIDDLE)

# ------------------------------------------------------------ 13. links
s = slides[12]
navy_background(s)
set_title(s, "GitHub and demo")
links = [("Live app", "https://plico.live"), ("GitHub", "https://github.com/noblenihal/plico"), ("Demo video", "Link to be added")]
for i, (k, v) in enumerate(links):
    y = 1.6 + i * 1.1
    card(s, 0.5, y, 9.0, 0.9)
    textbox(s, 0.8, y + 0.15, 2.4, 0.6, [(k, 15, AMBER, True, HEAD)], anchor=MSO_ANCHOR.MIDDLE)
    tb = textbox(s, 3.2, y + 0.15, 6.0, 0.6, [(v, 16, CREAM, False, BODY)], anchor=MSO_ANCHOR.MIDDLE)
    if v.startswith("http"):
        tb.text_frame.paragraphs[0].runs[0].hyperlink.address = v

# ----------------------------------------------------------- 14. additional
s = slides[13]
navy_background(s)
set_title(s, "Team and contact")
card(s, 0.5, 1.45, 4.4, 2.6)
textbox(s, 0.8, 1.65, 3.8, 2.3, [
    ("Team Plico", 18, AMBER, True, HEAD, 8),
    ("Nihal Gupta, team leader", 14, CREAM, False, BODY, 4),
    ("Noble LLM Studio, New Delhi", 13, SUBTLE, False, BODY, 4),
    ("nihalgupta11213@gmail.com", 13, SUBTLE, False, BODY, 4),
])
picture(s, "landing.png", 5.1, 1.45, w=4.4)

prs.save(OUT)
print("saved", OUT)
