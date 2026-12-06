"""Small Google Slides API helper, acting as the Plico service account."""
import json
import subprocess
import urllib.error
import urllib.request
import uuid

SA = "plico-api@dharam-live.iam.gserviceaccount.com"
SCOPES = "https://www.googleapis.com/auth/presentations,https://www.googleapis.com/auth/drive"
EMU = 914400  # per inch


def token():
    return subprocess.run(
        ["gcloud", "--configuration=dharam", "auth", "print-access-token",
         f"--impersonate-service-account={SA}", f"--scopes={SCOPES}"],
        capture_output=True, text=True, check=True).stdout.strip()


class Slides:
    def __init__(self, pres_id):
        self.id = pres_id
        self.tok = token()
        self.reqs = []

    def call(self, method, url, body=None):
        req = urllib.request.Request(url, method=method, data=json.dumps(body).encode() if body is not None else None,
                                     headers={"Authorization": f"Bearer {self.tok}", "Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(req, timeout=120) as r:
                return json.load(r)
        except urllib.error.HTTPError as e:
            raise RuntimeError(f"{e.code}: {e.read().decode()[:600]}")

    def get(self, fields="*"):
        return self.call("GET", f"https://slides.googleapis.com/v1/presentations/{self.id}?fields={fields}")

    def flush(self):
        if not self.reqs:
            return None
        out = []
        for i in range(0, len(self.reqs), 400):
            out.append(self.call("POST", f"https://slides.googleapis.com/v1/presentations/{self.id}:batchUpdate",
                                 {"requests": self.reqs[i:i + 400]}))
        self.reqs = []
        return out

    # ---------------------------------------------------------------- builders
    @staticmethod
    def new_id(prefix="p"):
        return f"{prefix}_{uuid.uuid4().hex[:20]}"

    @staticmethod
    def rgb(hexs):
        h = hexs.lstrip("#")
        return {"red": int(h[0:2], 16) / 255, "green": int(h[2:4], 16) / 255, "blue": int(h[4:6], 16) / 255}

    def props(self, page, x, y, w, h):
        return {"pageObjectId": page,
                "size": {"width": {"magnitude": w * EMU, "unit": "EMU"}, "height": {"magnitude": h * EMU, "unit": "EMU"}},
                "transform": {"scaleX": 1, "scaleY": 1, "translateX": x * EMU, "translateY": y * EMU, "unit": "EMU"}}

    def shape(self, page, kind, x, y, w, h, fill=None, outline=None, radius_hint=None):
        oid = self.new_id("s")
        self.reqs.append({"createShape": {"objectId": oid, "shapeType": kind, "elementProperties": self.props(page, x, y, w, h)}})
        sp = {}
        fields = []
        if fill:
            sp["shapeBackgroundFill"] = {"solidFill": {"color": {"rgbColor": self.rgb(fill)}}}
            fields.append("shapeBackgroundFill.solidFill.color")
        else:
            sp["shapeBackgroundFill"] = {"propertyState": "NOT_RENDERED"}
            fields.append("shapeBackgroundFill.propertyState")
        if outline:
            sp["outline"] = {"outlineFill": {"solidFill": {"color": {"rgbColor": self.rgb(outline)}}}, "weight": {"magnitude": 1, "unit": "PT"}}
            fields += ["outline.outlineFill.solidFill.color", "outline.weight"]
        else:
            sp["outline"] = {"propertyState": "NOT_RENDERED"}
            fields.append("outline.propertyState")
        self.reqs.append({"updateShapeProperties": {"objectId": oid, "shapeProperties": sp, "fields": ",".join(fields)}})
        return oid

    def text(self, page, x, y, w, h, paras, anchor="TOP", oid=None, align="START"):
        """paras: list of dicts {text, size, color, weight(400/500/600), bullet(bool), after(pt)}."""
        if oid is None:
            oid = self.new_id("t")
            self.reqs.append({"createShape": {"objectId": oid, "shapeType": "TEXT_BOX", "elementProperties": self.props(page, x, y, w, h)}})
        full = ""
        spans = []
        for i, p in enumerate(paras):
            t = ("●  " if p.get("bullet") else "") + p["text"]
            start = len(full)
            full += t + ("\n" if i < len(paras) - 1 else "")
            spans.append((start, start + len(t), p))
        self.reqs.append({"insertText": {"objectId": oid, "insertionIndex": 0, "text": full}})
        for start, end, p in spans:
            style = {"fontSize": {"magnitude": p.get("size", 12), "unit": "PT"},
                     "foregroundColor": {"opaqueColor": {"rgbColor": self.rgb(p.get("color", "#202729"))}},
                     "weightedFontFamily": {"fontFamily": "Poppins", "weight": p.get("weight", 400)}}
            self.reqs.append({"updateTextStyle": {"objectId": oid, "textRange": {"type": "FIXED_RANGE", "startIndex": start, "endIndex": end},
                                                  "style": style, "fields": "fontSize,foregroundColor,weightedFontFamily"}})
            if p.get("bullet"):
                self.reqs.append({"updateTextStyle": {"objectId": oid, "textRange": {"type": "FIXED_RANGE", "startIndex": start, "endIndex": start + 1},
                                                      "style": {"foregroundColor": {"opaqueColor": {"rgbColor": self.rgb("#980000")}},
                                                                "fontSize": {"magnitude": max(7, p.get("size", 12) - 4), "unit": "PT"}},
                                                      "fields": "foregroundColor,fontSize"}})
            pstyle = {"alignment": align, "spaceBelow": {"magnitude": p.get("after", 0), "unit": "PT"}, "lineSpacing": 112}
            fields = "alignment,spaceBelow,lineSpacing"
            if p.get("bullet"):  # hanging indent: wrapped lines line up with the text, not the dot
                pstyle["indentFirstLine"] = {"magnitude": 0, "unit": "PT"}
                pstyle["indentStart"] = {"magnitude": round(p.get("size", 12) * p.get("hang", 0.92), 1), "unit": "PT"}
                fields += ",indentFirstLine,indentStart"
            self.reqs.append({"updateParagraphStyle": {"objectId": oid, "textRange": {"type": "FIXED_RANGE", "startIndex": start, "endIndex": end},
                                                       "style": pstyle, "fields": fields}})
        self.reqs.append({"updateShapeProperties": {"objectId": oid, "shapeProperties": {"contentAlignment": anchor},
                                                    "fields": "contentAlignment"}})
        return oid

    def badge(self, page, x, y, d, label, fill="#D91A1F", ink="#FFFFFF", size=11):
        oid = self.shape(page, "ELLIPSE", x, y, d, d, fill=fill)
        self.text(page, 0, 0, 0, 0, [{"text": label, "size": size, "color": ink, "weight": 500}], anchor="MIDDLE", oid=oid, align="CENTER")
        return oid

    def arrow(self, page, x1, y1, x2, y2, color="#D91A1F"):
        oid = self.new_id("l")
        x, y = min(x1, x2), min(y1, y2)
        w, h = max(abs(x2 - x1), 0.001), max(abs(y2 - y1), 0.001)
        props = self.props(page, x, y, w, h)
        if x2 < x1:
            props["transform"]["scaleX"] = -1
            props["transform"]["translateX"] = (x + w) * EMU
        if y2 < y1:
            props["transform"]["scaleY"] = -1
            props["transform"]["translateY"] = (y + h) * EMU
        self.reqs.append({"createLine": {"objectId": oid, "lineCategory": "STRAIGHT", "elementProperties": props}})
        self.reqs.append({"updateLineProperties": {"objectId": oid, "lineProperties": {
            "lineFill": {"solidFill": {"color": {"rgbColor": self.rgb(color)}}}, "weight": {"magnitude": 1.5, "unit": "PT"},
            "endArrow": "FILL_ARROW"}, "fields": "lineFill.solidFill.color,weight,endArrow"}})
        return oid

    def table(self, page, x, y, w, rows, col_w, size=10.5, row_h=0.36, head_fill="#D91A1F", stripe="#F5F5F6"):
        oid = self.new_id("tb")
        self.reqs.append({"createTable": {"objectId": oid, "elementProperties": self.props(page, x, y, w, row_h * len(rows)),
                                          "rows": len(rows), "columns": len(rows[0])}})
        for c, cw in enumerate(col_w):
            self.reqs.append({"updateTableColumnProperties": {"objectId": oid, "columnIndices": [c],
                                                              "tableColumnProperties": {"columnWidth": {"magnitude": cw * EMU, "unit": "EMU"}},
                                                              "fields": "columnWidth"}})
        for r, row in enumerate(rows):
            for c, val in enumerate(row):
                cell = {"rowIndex": r, "columnIndex": c}
                self.reqs.append({"insertText": {"objectId": oid, "cellLocation": cell, "text": val}})
                color = "#FFFFFF" if r == 0 else ("#202729" if c == 0 else "#616161")
                self.reqs.append({"updateTextStyle": {"objectId": oid, "cellLocation": cell, "textRange": {"type": "ALL"},
                                                      "style": {"fontSize": {"magnitude": size, "unit": "PT"},
                                                                "foregroundColor": {"opaqueColor": {"rgbColor": self.rgb(color)}},
                                                                "weightedFontFamily": {"fontFamily": "Poppins", "weight": 500 if (r == 0 or c == 0) else 400}},
                                                      "fields": "fontSize,foregroundColor,weightedFontFamily"}})
                fill = head_fill if r == 0 else (stripe if r % 2 == 0 else "#FFFFFF")
                self.reqs.append({"updateTableCellProperties": {"objectId": oid, "tableRange": {"location": cell, "rowSpan": 1, "columnSpan": 1},
                                                                "tableCellProperties": {"tableCellBackgroundFill": {"solidFill": {"color": {"rgbColor": self.rgb(fill)}}},
                                                                                        "contentAlignment": "MIDDLE"},
                                                                "fields": "tableCellBackgroundFill.solidFill.color,contentAlignment"}})
        self.reqs.append({"updateTableBorderProperties": {"objectId": oid, "borderPosition": "ALL",
                                                          "tableBorderProperties": {"tableBorderFill": {"solidFill": {"color": {"rgbColor": self.rgb("#DDDDE0")}}},
                                                                                    "weight": {"magnitude": 0.75, "unit": "PT"}},
                                                          "fields": "tableBorderFill.solidFill.color,weight"}})
        return oid
