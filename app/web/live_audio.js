// Plico live call: the browser side of the audio.
//
// Mic → 16 kHz PCM straight onto the WebSocket (no round trip through Dart).
// Panel audio ← 24 kHz PCM, played in order, flushed at once when the candidate cuts in.
// A small voice detector with an adaptive noise floor tells the server when the
// candidate is speaking, so silence is measured here, not from transcripts.
// Dart sees only JSON events (from the server, plus local_* ones from here).
(function () {
  "use strict";

  const CAPTURE = `
    class PlicoCapture extends AudioWorkletProcessor {
      constructor() {
        super();
        this.step = sampleRate / 16000;
        this.acc = 0; this.count = 0; this.pos = 0;
        this.out = new Int16Array(640); this.n = 0;
      }
      process(inputs) {
        const ch = inputs[0] && inputs[0][0];
        if (!ch) return true;
        for (let i = 0; i < ch.length; i++) {
          // Average the input samples that fall into each 16 kHz sample (a cheap low-pass).
          this.acc += ch[i]; this.count++; this.pos += 1;
          if (this.pos >= this.step) {
            this.pos -= this.step;
            let s = this.acc / this.count; this.acc = 0; this.count = 0;
            s = s < -1 ? -1 : s > 1 ? 1 : s;
            this.out[this.n++] = s < 0 ? s * 0x8000 : s * 0x7fff;
            if (this.n === 640) {
              this.port.postMessage(this.out.buffer, [this.out.buffer]);
              this.out = new Int16Array(640); this.n = 0;
            }
          }
        }
        return true;
      }
    }
    registerProcessor("plico-capture", PlicoCapture);`;

  /* ----------------------------------------------------------- call sound -- */

  // A video call doesn't sound like a studio: a laptop mic's narrower band, a small
  // room, a little compression, and faint room noise that is only there while the
  // person talks (noise suppression gates it in silence). Each person gets their own room.
  function seeded(seed) {
    let a = seed >>> 0;
    return () => {
      a = (a + 0x6d2b79f5) >>> 0;
      let t = Math.imul(a ^ (a >>> 15), 1 | a);
      t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
      return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
    };
  }
  function hash(text) {
    let h = 2166136261;
    for (let i = 0; i < text.length; i++) h = Math.imul(h ^ text.charCodeAt(i), 16777619);
    return h >>> 0;
  }
  function roomImpulse(ctx, seconds, rnd) {
    const n = Math.floor(ctx.sampleRate * seconds);
    const buf = ctx.createBuffer(1, n, ctx.sampleRate);
    const d = buf.getChannelData(0);
    for (let i = 0; i < n; i++) d[i] = (rnd() * 2 - 1) * Math.pow(1 - i / n, 3);
    return buf;
  }
  function pinkNoise(ctx, seconds) {
    const n = Math.floor(ctx.sampleRate * seconds);
    const buf = ctx.createBuffer(1, n, ctx.sampleRate);
    const d = buf.getChannelData(0);
    let b0 = 0, b1 = 0, b2 = 0;
    for (let i = 0; i < n; i++) {
      const w = Math.random() * 2 - 1;
      b0 = 0.99765 * b0 + w * 0.099046;
      b1 = 0.963 * b1 + w * 0.2965164;
      b2 = 0.57 * b2 + w * 1.0526913;
      d[i] = (b0 + b1 + b2 + w * 0.1848) * 0.11;
    }
    return buf;
  }
  // Where this script was loaded from: the room recordings sit next to it in ambience/.
  const BASE = (document.currentScript && document.currentScript.src) || location.href;
  const ROOMS = ["office", "cabin", "home", "cowork"];
  const ambience = new WeakMap(); // AudioContext -> Promise<Map<name, AudioBuffer>>

  /** Background loops for the interviewers' rooms: an open office, a cabin, a home with a fan and traffic, a co-working space. */
  function loadAmbience(ctx) {
    if (!ambience.has(ctx)) {
      ambience.set(
        ctx,
        Promise.all(
          ROOMS.map((name) =>
            fetch(new URL(`ambience/${name}.ogg`, BASE))
              .then((r) => r.arrayBuffer())
              .then((b) => ctx.decodeAudioData(b))
              .then((buf) => [name, buf])
              .catch(() => [name, null]),
          ),
        ).then((pairs) => new Map(pairs.filter(([, b]) => b))),
      );
    }
    return ambience.get(ctx);
  }

  /** One person's "call": connect their voice to .input; set .open(true) while they talk. */
  function callRoom(ctx, who, rooms) {
    const r = seeded(hash(String(who || "panel")));
    // The default and preset interviewers each have their own room; anyone else gets one by name.
    const FIXED = { riya: "office", tanmay: "cabin", iyer: "home", kiara: "cowork", raghavan: "office", kulkarni: "office", dsouza: "cabin", arjun: "cowork", eleanor: "cabin", jordan: "home", sam: "office" };
    const kind = FIXED[String(who).toLowerCase()] || ROOMS[hash(String(who || "panel")) % ROOMS.length];
    const recorded = rooms && rooms.get(kind);
    const input = ctx.createGain();
    const hp = ctx.createBiquadFilter();
    hp.type = "highpass";
    hp.frequency.value = 150 + r() * 90;
    const mid = ctx.createBiquadFilter();
    mid.type = "peaking";
    mid.frequency.value = 1600 + r() * 1600;
    mid.Q.value = 0.9;
    mid.gain.value = 2 + r() * 3;
    const lp = ctx.createBiquadFilter();
    lp.type = "lowpass";
    lp.frequency.value = 5000 + r() * 2200;
    const comp = ctx.createDynamicsCompressor();
    comp.threshold.value = -26;
    comp.ratio.value = 3;
    comp.attack.value = 0.004;
    comp.release.value = 0.18;
    const conv = ctx.createConvolver();
    conv.buffer = roomImpulse(ctx, 0.16 + r() * 0.22, r);
    const wet = ctx.createGain();
    wet.gain.value = 0.07 + r() * 0.08;
    const out = ctx.createGain();
    out.gain.value = 0.95;
    input.connect(hp).connect(mid).connect(lp).connect(comp);
    comp.connect(out);
    comp.connect(conv).connect(wet).connect(out);
    out.connect(ctx.destination);
    // Their room, heard through the same laptop mic: the recorded loop if it loaded, else soft hiss.
    const noise = ctx.createBufferSource();
    noise.buffer = recorded || pinkNoise(ctx, 3);
    noise.loop = true;
    const nf = ctx.createBiquadFilter();
    nf.type = recorded ? "lowpass" : "bandpass";
    nf.frequency.value = recorded ? lp.frequency.value : 900 + r() * 1200;
    nf.Q.value = recorded ? 0.7 : 0.4;
    const gate = ctx.createGain();
    gate.gain.value = 0;
    noise.connect(nf).connect(gate).connect(ctx.destination);
    noise.start(0, recorded ? r() * recorded.duration : 0);
    const level = recorded ? 0.13 + r() * 0.07 : 0.012 + r() * 0.012;
    let scale = 1;
    let isOpen = false;
    const apply = (fast) => {
      const t = ctx.currentTime;
      gate.gain.cancelScheduledValues(t);
      gate.gain.setTargetAtTime(isOpen ? level * scale : 0, t, isOpen || fast ? 0.03 : 0.12);
    };
    return {
      input,
      open(on) {
        isOpen = on;
        apply(false);
      },
      /** 1 = their normal room, 0.3 = quieter, 0 = off: the candidate asked for less noise. */
      setNoise(value) {
        scale = value;
        apply(true);
      },
    };
  }
  window.plicoCallSound = { callRoom, loadAmbience };

  const FRAME_MS = 40;
  const VOICE_ON_FRAMES = 3; // 120 ms of speech starts a turn
  const VOICE_OFF_FRAMES = 15; // 600 ms of quiet ends it
  const SILENT_MIC_FRAMES = 250; // 10 s of exact zeros: the mic isn't delivering

  class PlicoLive {
    constructor() {
      this.reset();
    }

    reset() {
      this.ws = null;
      this.onEvent = null;
      this.ended = false;
      this.interviewId = "";
      this.backoff = 0;
      this.muted = false;
      // On by default: laptop speakers leak the panel's voice into the mic, and the panel then
      // "hears" its own question as the answer. While the panel talks, only clear speech counts.
      this.halfDuplex = true;
      // Voice detection
      this.floor = 0.01;
      this.loud = 0;
      this.quiet = 0;
      this.voice = false;
      this.voiceOffAt = 0;
      this.zeros = 0;
      this.levelSent = 0;
      // Playback
      this.turn = 0;
      this.minTurn = 0;
      this.turnStarted = false;
      this.playhead = 0;
      this.sources = new Set();
      this.held = [];
      this.heldTimer = null;
      this.wasPlaying = false;
      // Call sound: one room per interviewer, chosen by the server's "speaker" event.
      this.callSound = true;
      this.rooms = new Map();
      this.roomByTurn = new Map();
      this.openRoom = null;
    }

    /**
     * Must run inside the tap that starts the interview: browsers only allow audio
     * and the mic prompt from a user gesture. Returns "ok", "denied" or "missing".
     */
    prime() {
      if (this.micPromise) return this.micPromise;
      const AC = window.AudioContext || window.webkitAudioContext;
      // 48 kHz: the noise filter's model runs at that rate.
      try {
        this.ctx = new AC({ sampleRate: 48000 });
      } catch (_) {
        this.ctx = new AC();
      }
      try {
        this.out = new AC({ sampleRate: 24000 });
      } catch (_) {
        this.out = new AC();
      }
      this.ctx.resume();
      this.out.resume();
      loadAmbience(this.out).then((rooms) => (this.ambience = rooms));
      this.micPromise = navigator.mediaDevices
        .getUserMedia({ audio: { echoCancellation: true, noiseSuppression: true, autoGainControl: true, channelCount: 1 } })
        .then(async (stream) => {
          this.stream = stream;
          const url = URL.createObjectURL(new Blob([CAPTURE], { type: "application/javascript" }));
          await this.ctx.audioWorklet.addModule(url);
          const node = new AudioWorkletNode(this.ctx, "plico-capture", { outputChannelCount: [1] });
          const sink = this.ctx.createGain();
          sink.gain.value = 0; // keeps the graph running without playing the mic back
          (await this.noiseFilter(this.ctx.createMediaStreamSource(stream))).connect(node);
          node.connect(sink).connect(this.ctx.destination);
          node.port.onmessage = (e) => this.onFrame(new Int16Array(e.data));
          this.node = node;
          stream.getAudioTracks().forEach((t) => (t.onended = () => this.local({ type: "local_mic", state: "missing" })));
          return "ok";
        })
        .catch((err) => (err && (err.name === "NotAllowedError" || err.name === "SecurityError") ? "denied" : "missing"));
      this.playTimer = setInterval(() => this.watchPlayback(), 100);
      return this.micPromise;
    }

    /**
     * Background noise removal, like a video-call app's: RNNoise (the open-source model Jitsi
     * uses) between the mic and everything else, so the panel, the voice detector and the
     * recording all get the cleaned voice. It keeps speech intact (measured: under 1 dB lost)
     * and takes out steady noise (fan, AC, traffic: 12 to 15 dB) and some chatter. A quiet
     * copy of the original, 23 dB down and lined up with the filter's 21 ms delay, rides
     * underneath, so a soft word the model misjudges is never lost outright. If anything
     * fails, the mic goes straight through, as before.
     */
    async noiseFilter(source) {
      const ctx = this.ctx;
      try {
        let off = false;
        try {
          off = localStorage.getItem("plico-noise-filter") === "off"; // support switch
        } catch (_) {}
        if (off) throw new Error("switched off");
        if (ctx.sampleRate !== 48000) throw new Error(`rate ${ctx.sampleRate}`);
        if (!window.WebAssembly) throw new Error("no wasm");
        const [wasm] = await Promise.all([
          fetch(new URL("ns/rnnoise.wasm", BASE)).then((r) => {
            if (!r.ok) throw new Error(`wasm ${r.status}`);
            return r.arrayBuffer();
          }),
          ctx.audioWorklet.addModule(new URL("ns/rnnoise-worklet.js", BASE).href),
        ]);
        const rn = new AudioWorkletNode(ctx, "@sapphi-red/web-noise-suppressor/rnnoise", {
          processorOptions: { maxChannels: 1, wasmBinary: wasm },
        });
        const out = ctx.createGain();
        out.gain.value = 0.94; // room for the floor on top, so it never adds clipping
        const delay = ctx.createDelay(0.1);
        delay.delayTime.value = 0.0207;
        const floor = ctx.createGain();
        floor.gain.value = 0.07;
        source.connect(rn).connect(out);
        source.connect(delay).connect(floor).connect(out);
        this.denoiser = rn;
        this.noiseState = { on: true };
        return out;
      } catch (err) {
        this.noiseState = { on: false, why: String((err && err.message) || err).slice(0, 120) };
        return source;
      }
    }

    /** Retry the mic after the candidate allowed it in the browser. Needs a tap too. */
    retryMic() {
      this.micPromise = null;
      try {
        this.stream && this.stream.getTracks().forEach((t) => t.stop());
      } catch (_) {}
      const p = this.prime();
      p.then((state) => this.local({ type: "local_mic", state }));
      return p;
    }

    connect(url, hello, onEvent) {
      this.url = url;
      this.hello = JSON.parse(hello);
      this.onEvent = onEvent;
      this.ended = false;
      this.open();
    }

    open() {
      const ws = new WebSocket(this.url);
      ws.binaryType = "arraybuffer";
      this.ws = ws;
      ws.onopen = () => {
        const hello = Object.assign({}, this.hello);
        if (this.interviewId) hello.interviewId = this.interviewId;
        ws.send(JSON.stringify(hello));
        if (this.muted) ws.send(JSON.stringify({ type: "mute", on: true }));
      };
      ws.onmessage = (e) => {
        if (typeof e.data === "string") {
          let m = null;
          try {
            m = JSON.parse(e.data);
          } catch (_) {}
          if (m) this.onServer(m);
          if (this.onEvent) this.onEvent(e.data);
          return;
        }
        const turn = new DataView(e.data).getUint32(0, true);
        this.play(turn, new Int16Array(e.data, 4, (e.data.byteLength - 4) >> 1));
      };
      ws.onclose = (e) => {
        if (this.ws !== ws) return;
        this.ws = null;
        if (this.ended || e.code === 1008) return;
        // Dropped: say so quietly and come back. The server resumes where it left off.
        this.local({ type: "status", status: "reconnecting" });
        const wait = Math.min(8000, 500 * Math.pow(2, this.backoff++));
        setTimeout(() => !this.ended && this.open(), wait);
      };
    }

    onServer(m) {
      switch (m.type) {
        case "ready":
          this.interviewId = m.interviewId;
          if (this.backoff > 0 || m.resumed) this.log("reconnected", { attempts: this.backoff });
          this.backoff = 0;
          this.log("browser", { ua: navigator.userAgent, rate: this.ctx ? this.ctx.sampleRate : null, noiseFilter: this.noiseState || null });
          break;
        case "speaker":
          if (this.out && this.callSound) {
            if (!this.rooms.has(m.panelistId)) {
              const room = callRoom(this.out, m.panelistId, this.ambience);
              if (this.noiseScale !== undefined) room.setNoise(this.noiseScale);
              this.rooms.set(m.panelistId, room);
            }
            this.roomByTurn.set(m.turn, this.rooms.get(m.panelistId));
          }
          break;
        case "ambience":
          this.noiseScale = m.level === "off" ? 0 : m.level === "lower" ? 0.3 : 1;
          for (const room of this.rooms.values()) room.setNoise(this.noiseScale);
          break;
        case "interrupted":
          this.flush(m.turn);
          break;
        case "echo":
          // The panel heard itself through the speakers: the mic only counts clear speech while it plays.
          if (!this.halfDuplex) this.log("half_duplex_on", {});
          this.halfDuplex = true;
          break;
        case "ended":
          this.ended = true;
          break;
      }
    }

    send(json) {
      if (this.ws && this.ws.readyState === 1) this.ws.send(json);
    }

    mute(on) {
      this.muted = !!on;
      this.send(JSON.stringify({ type: "mute", on: this.muted }));
      if (this.muted && this.voice) this.setVoice(false);
    }

    /* ------------------------------------------------------------- mic -- */

    onFrame(pcm) {
      let sum = 0;
      let zero = true;
      for (let i = 0; i < pcm.length; i++) {
        const s = pcm[i];
        if (s !== 0) zero = false;
        sum += s * s;
      }
      const rms = Math.sqrt(sum / pcm.length) / 32768;
      // Noise floor: follows the room down quickly, up slowly, so speech doesn't raise it.
      this.floor = rms < this.floor ? this.floor * 0.8 + rms * 0.2 : this.floor * 0.998 + rms * 0.002;
      const playing = this.isPlaying();
      let threshold = Math.max(0.012, this.floor * 2.5);
      if (this.halfDuplex && playing) threshold *= 2.5;
      const loud = rms > threshold;

      if (loud) {
        this.loud++;
        this.quiet = 0;
      } else {
        this.quiet++;
        this.loud = 0;
      }
      if (!this.muted) {
        if (!this.voice && this.loud >= VOICE_ON_FRAMES) this.setVoice(true);
        else if (this.voice && this.quiet >= VOICE_OFF_FRAMES) this.setVoice(false);
      }

      this.zeros = zero ? this.zeros + 1 : 0;
      if (this.zeros === SILENT_MIC_FRAMES && !this.muted) this.local({ type: "local_mic", state: "silent" });
      if (this.zeros === 0 && this.micSilent) this.local({ type: "local_mic", state: "ok" });
      this.micSilent = this.zeros >= SILENT_MIC_FRAMES;

      const now = performance.now();
      if (now - this.levelSent > 100) {
        this.levelSent = now;
        this.local({ type: "local_level", level: Math.min(1, rms * 12) });
      }

      if (this.muted || !this.ws || this.ws.readyState !== 1) return;
      // Half-duplex while the panel plays: send quiet instead of the panel's own echo.
      if (this.halfDuplex && playing && !loud) this.ws.send(new Int16Array(pcm.length).buffer);
      else this.ws.send(pcm.buffer);
    }

    setVoice(on) {
      this.voice = on;
      // Response time counts from when they actually stopped, not from when the detector was sure.
      if (!on) this.voiceOffAt = performance.now() - VOICE_OFF_FRAMES * FRAME_MS;
      this.send(JSON.stringify({ type: "voice", on }));
      this.local({ type: "local_voice", on });
      if (!on && this.held.length) this.releaseHeld();
    }

    /* -------------------------------------------------------- playback -- */

    play(turn, pcm) {
      if (turn < this.minTurn) return; // a turn the candidate already cut off
      if (turn !== this.turn) {
        this.turn = turn;
        this.turnStarted = false;
        this.held = [];
      }
      const f32 = new Float32Array(pcm.length);
      for (let i = 0; i < pcm.length; i++) f32[i] = pcm[i] / 32768;
      // Jump-in guard: if the candidate is still talking when a new turn arrives, hold it.
      if (!this.turnStarted && (this.voice || this.held.length)) {
        if (!this.held.length) this.log("jump_in_held", { turn });
        this.held.push(f32);
        clearTimeout(this.heldTimer);
        this.heldTimer = setTimeout(() => !this.voice && this.releaseHeld(), 200);
        return;
      }
      this.schedule(f32);
    }

    releaseHeld() {
      const held = this.held;
      this.held = [];
      for (const f of held) this.schedule(f);
    }

    schedule(f32) {
      const ctx = this.out;
      const buf = ctx.createBuffer(1, f32.length, 24000);
      buf.copyToChannel(f32, 0);
      const src = ctx.createBufferSource();
      src.buffer = buf;
      const room = this.callSound ? this.roomByTurn.get(this.turn) : null;
      src.connect(room ? room.input : ctx.destination);
      if (room && this.openRoom !== room) {
        if (this.openRoom) this.openRoom.open(false);
        this.openRoom = room;
        room.open(true);
      }
      const start = Math.max(ctx.currentTime + 0.04, this.playhead);
      src.start(start);
      this.playhead = start + buf.duration;
      this.sources.add(src);
      src.onended = () => this.sources.delete(src);
      if (!this.turnStarted) {
        this.turnStarted = true;
        const startsIn = (start - ctx.currentTime) * 1000;
        const ms = this.voiceOffAt ? Math.round(performance.now() + startsIn - this.voiceOffAt) : null;
        this.voiceOffAt = 0;
        this.local({ type: "local_latency", turn: this.turn, ms });
      }
    }

    flush(turn) {
      for (const s of this.sources) {
        try {
          s.stop();
        } catch (_) {}
      }
      this.sources.clear();
      this.held = [];
      this.playhead = 0;
      if (typeof turn === "number") this.minTurn = Math.max(this.minTurn, turn + 1);
      this.watchPlayback();
    }

    isPlaying() {
      return !!this.out && this.out.currentTime < this.playhead;
    }

    watchPlayback() {
      const p = this.isPlaying();
      if (p !== this.wasPlaying) {
        this.wasPlaying = p;
        if (!p && this.openRoom) {
          this.openRoom.open(false);
          this.openRoom = null;
        }
        this.local({ type: "local_playing", on: p, turn: this.turn });
      }
    }

    /* ----------------------------------------------------------- misc -- */

    local(m) {
      if (this.onEvent) this.onEvent(JSON.stringify(m));
      // The server keeps a log of every call; these are what only the browser knows.
      if (m.type === "local_latency" || m.type === "local_mic") this.log(m.type, m);
    }

    log(event, data) {
      this.send(JSON.stringify(Object.assign({}, data, { type: "log", event })));
    }

    end() {
      this.send(JSON.stringify({ type: "end" }));
    }

    stop() {
      this.ended = true;
      clearInterval(this.playTimer);
      try {
        this.ws && this.ws.close(1000);
      } catch (_) {}
      this.flush();
      try {
        this.stream && this.stream.getTracks().forEach((t) => t.stop());
      } catch (_) {}
      try {
        this.denoiser && this.denoiser.port.postMessage("destroy");
        this.ctx && this.ctx.close();
        this.out && this.out.close();
      } catch (_) {}
      this.micPromise = null;
      this.reset();
    }
  }

  window.plicoLive = new PlicoLive();
})();
