import base64, json, subprocess, sys, urllib.request, urllib.error
token = subprocess.run(["gcloud", "--configuration=dharam", "auth", "print-access-token"], capture_output=True, text=True, check=True).stdout.strip()
def gen(model, prompt, out):
    url = f"https://aiplatform.googleapis.com/v1/projects/dharam-live/locations/global/publishers/google/models/{model}:generateContent"
    body = {"contents": [{"role": "user", "parts": [{"text": prompt}]}],
            "generationConfig": {"responseModalities": ["IMAGE"], "imageConfig": {"aspectRatio": "1:1"}}}
    req = urllib.request.Request(url, data=json.dumps(body).encode(), headers={"Authorization": f"Bearer {token}", "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=180) as r: data = json.load(r)
    except urllib.error.HTTPError as e:
        return f"HTTP {e.code}: {e.read().decode()[:300]}"
    for c in data.get("candidates", []):
        for p in c.get("content", {}).get("parts", []):
            if "inlineData" in p:
                open(out, "wb").write(base64.b64decode(p["inlineData"]["data"])); return f"ok {out}"
    return "no image: " + json.dumps(data)[:300]
if __name__ == "__main__":
    print(gen(sys.argv[1], sys.argv[2], sys.argv[3]))
