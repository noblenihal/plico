import concurrent.futures as cf, sys
sys.path.insert(0, ".")
from genimg import gen
TAIL = (" Looking at the camera. Natural unretouched skin with pores and slight unevenness, ordinary webcam colour, "
        "mild sensor noise, soft slightly uneven light, no beauty filter, no glossy look, no dramatic grading, no bokeh orbs. "
        "Head and shoulders, centred, eye level.")
HEAD = "Candid still from a real laptop webcam video call, not a studio portrait. "
people = {
 "kulkarni": "A 55-year-old Maharashtrian woman, HR and administration member of a government interview board: hair in a low bun, thin spectacles, a plain cotton saree, composed and kind but formal expression. A modest government office behind her: a steel almirah, stacked files, a wall calendar, a tube light, slightly out of focus.",
 "arjun": "A 32-year-old Indian startup founder in Bengaluru: short messy hair, light stubble, a plain grey t-shirt under an open overshirt, energetic half-smile. A small startup office at night behind him: a whiteboard with sticky notes, a beanbag, a monitor glow, slightly out of focus.",
 "eleanor": "A 52-year-old British woman, partner at a management consulting firm in London: short greying blonde hair, a navy blazer over a cream top, small earrings, attentive and polite but probing expression. A home study behind her: bookshelves, a rainy window with grey daylight, slightly out of focus.",
 "jordan": "A 44-year-old Black American man, engineering manager at a large tech company in Seattle: close-cropped hair with a little grey, a navy quarter-zip pullover, relaxed confident expression. A home office behind him: a potted plant, a framed print, a second monitor, evening light, slightly out of focus.",
 "sam": "A 36-year-old Latina American woman, senior software engineer who acts as the bar raiser in interviews: dark hair tied back, round glasses, a simple olive sweater, focused curious expression. An apartment workspace behind her: a bookshelf, a desk lamp, a window at dusk, slightly out of focus.",
 "dsouza": "A 45-year-old Indian man from Goa, technical lead at a large Indian IT services company: neatly combed hair, a light blue formal shirt, an ID lanyard, a calm methodical expression. An open-plan office behind him: cubicle partitions, a whiteboard, fluorescent light, slightly out of focus.",
}
with cf.ThreadPoolExecutor(6) as ex:
    futs = {ex.submit(gen, "gemini-2.5-flash-image", HEAD + d + TAIL, f"portraits/{k}.png"): k for k, d in people.items()}
    for f in cf.as_completed(futs): print(futs[f], f.result())
