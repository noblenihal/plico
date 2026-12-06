"""Extends each square interviewer portrait into a 16:9 webcam frame (same person, more room)."""
import base64, json, subprocess, sys, urllib.request, urllib.error, concurrent.futures as cf
from pathlib import Path
SRC = Path(__file__).resolve().parents[2] / "app/assets/portraits"
OUT = SRC / "wide"; OUT.mkdir(exist_ok=True)
token = subprocess.run(["gcloud", "--configuration=dharam", "auth", "print-access-token"], capture_output=True, text=True, check=True).stdout.strip()
PROMPT = ("Extend this photo into a 16:9 landscape webcam frame for a video call. Keep the person exactly the same: "
          "same face, hair, clothes, expression and lighting, centred, with the full head and shoulders visible and a little "
          "headroom above the hair. Continue the same room naturally to the left and right. Plain, slightly soft laptop-webcam "
          "look, no text, no borders.")
def has_bars(path):
    from PIL import Image
    im = Image.open(path).convert("L"); w, h = im.size
    band = lambda y0, y1: sum(im.crop((0, y0, w, y1)).getdata()) / (w * (y1 - y0))
    edges = [band(0, 6), band(h - 6, h), im.crop((0, 0, 6, h)).resize((1, 1)).getpixel((0, 0)), im.crop((w - 6, 0, w, h)).resize((1, 1)).getpixel((0, 0))]
    return any(e < 14 or e > 242 for e in edges)  # letterbox or a white mat

def widen(name):
    img = base64.b64encode((SRC / f"{name}.jpg").read_bytes()).decode()
    url = "https://aiplatform.googleapis.com/v1/projects/dharam-live/locations/global/publishers/google/models/gemini-2.5-flash-image:generateContent"
    body = {"contents": [{"role": "user", "parts": [{"inlineData": {"mimeType": "image/jpeg", "data": img}}, {"text": PROMPT}]}],
            "generationConfig": {"responseModalities": ["IMAGE"], "imageConfig": {"aspectRatio": "16:9"}}}
    for attempt in range(5):
        req = urllib.request.Request(url, data=json.dumps(body).encode(), headers={"Authorization": f"Bearer {token}", "Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(req, timeout=180) as r: data = json.load(r)
            for c in data.get("candidates", []):
                for p in c.get("content", {}).get("parts", []):
                    if "inlineData" in p:
                        raw = OUT / f"{name}.raw"; raw.write_bytes(base64.b64decode(p["inlineData"]["data"]))
                        subprocess.run(["sips", "-s", "format", "jpeg", "-s", "formatOptions", "86", "--resampleWidth", "960", str(raw), "--out", str(OUT / f"{name}.jpg")], capture_output=True, check=True)
                        raw.unlink()
                        if has_bars(OUT / f"{name}.jpg"):
                            err = "letterboxed"; continue
                        return f"ok {name}"
        except urllib.error.HTTPError as e:
            err = f"HTTP {e.code}"
            if e.code == 429:
                import time; time.sleep(25)
        else:
            err = "no image"
    return f"fail {name}: {err}"
names = sys.argv[1:] or [p.stem for p in SRC.glob("*.jpg")]
with cf.ThreadPoolExecutor(1) as ex:
    for r in ex.map(widen, names): print(r)
