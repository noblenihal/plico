// Plico board tools: Excalidraw (MIT) and draw.io (Apache-2.0) inside the board's
// Sketch tab. The app asks here whether the drawing changed (version) and for a PNG
// of it, which goes to the interviewer the same way the Plico pad's sketch does.
(function () {
  "use strict";
  const DRAWIO =
    "https://embed.diagrams.net/?embed=1&proto=json&ui=dark&spin=1&noSaveBtn=1&noExitBtn=1&saveAndExit=0&autosave=1&libraries=1";
  const board = {
    frame: null,
    tool: "pad",
    version: 0,
    pending: new Map(),
    nextId: 1,
    /** A fresh iframe for one tool; the Flutter view shows it. */
    frameFor(tool) {
      const f = document.createElement("iframe");
      f.style.border = "0";
      f.style.width = "100%";
      f.style.height = "100%";
      f.style.background = "#121826";
      f.allow = "clipboard-read; clipboard-write";
      f.src = tool === "drawio" ? DRAWIO : new URL("excalidraw.html", document.baseURI).toString();
      this.frame = f;
      this.tool = tool;
      this.version = 0;
      return f;
    },
    /** Resolves to base64 PNG of the current drawing, or "" when empty or unavailable. */
    exportPng() {
      if (!this.frame || !this.frame.contentWindow || this.tool === "pad") return Promise.resolve("");
      const id = this.nextId++;
      return new Promise((resolve) => {
        this.pending.set(id, resolve);
        setTimeout(() => this.pending.has(id) && (this.pending.delete(id), resolve("")), 8000);
        if (this.tool === "drawio") {
          this.drawioExport = id;
          this.frame.contentWindow.postMessage(JSON.stringify({ action: "export", format: "png", spin: "Sending to the panel" }), "*");
        } else {
          this.frame.contentWindow.postMessage({ target: "plico-board", type: "export", id }, "*");
        }
      });
    },
  };
  window.addEventListener("message", (e) => {
    if (!board.frame || e.source !== board.frame.contentWindow) return;
    let d = e.data;
    if (typeof d === "string") {
      try {
        d = JSON.parse(d);
      } catch (_) {
        return;
      }
    }
    if (!d) return;
    // Excalidraw
    if (d.source === "plico-board" && d.type === "changed") board.version++;
    if (d.source === "plico-board" && d.type === "png" && board.pending.has(d.id)) {
      board.pending.get(d.id)(d.data || "");
      board.pending.delete(d.id);
    }
    // draw.io
    if (d.event === "init") board.frame.contentWindow.postMessage(JSON.stringify({ action: "load", xml: "", autosave: 1 }), "*");
    if (d.event === "autosave" || d.event === "save") board.version++;
    if (d.event === "export" && board.drawioExport && board.pending.has(board.drawioExport)) {
      board.pending.get(board.drawioExport)(String(d.data || "").split(",")[1] || "");
      board.pending.delete(board.drawioExport);
      board.drawioExport = 0;
    }
  });
  window.plicoBoard = board;
})();
