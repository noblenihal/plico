// Plico owner desk: assign voice practice, review results, approve bookings.
// Talks to /api/desk with the x-desk-key header. The key stays in this tab only.
(() => {
  "use strict";
  const KEY = "plico-desk-key";
  const CENTRE = "plico-desk-centre";
  const store = {
    get: (k) => { try { return sessionStorage.getItem(k) || ""; } catch { return ""; } },
    set: (k, v) => { try { v ? sessionStorage.setItem(k, v) : sessionStorage.removeItem(k); } catch { /* private mode */ } },
  };
  let key = store.get(KEY);
  let centre = store.get(CENTRE);
  let summary = null;
  let openId = "";
  let filter = "all";

  const $ = (id) => document.getElementById(id);
  const esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);
  const sampleTag = (p) => (p && p.sample ? '<span class="sample">sample</span>' : "");
  const empty = (cols, text) => `<tr><td colspan="${cols}"><small>${esc(text)}</small></td></tr>`;
  const say = (el, text, kind = "") => { el.textContent = text || ""; el.className = kind; };

  class Locked extends Error {}

  async function api(path, opts = {}) {
    const sep = path.includes("?") ? "&" : "?";
    const url = "/api/desk" + path + (centre ? `${sep}centre=${encodeURIComponent(centre)}` : "");
    let r;
    try {
      r = await fetch(url, { ...opts, headers: { "Content-Type": "application/json", "x-desk-key": key } });
    } catch {
      throw new Error("Couldn't reach Plico. Check your connection and try again.");
    }
    if (r.status === 401) throw new Locked("That key didn't work.");
    const data = await r.json().catch(() => null);
    if (!data) throw new Error(`Plico returned ${r.status}.`);
    if (!r.ok) throw new Error(data.error || `Plico returned ${r.status}.`);
    return data;
  }

  /* --------------------------------------------------------------- gate -- */

  function lock(message = "") {
    key = "";
    store.set(KEY, "");
    summary = null;
    $("app").hidden = true;
    $("gate").hidden = false;
    say($("gateMsg"), message, message ? "error" : "");
    $("key").value = "";
    $("key").focus();
  }

  async function open() {
    if (!key) return lock();
    try {
      await loadCentres();
      $("gate").hidden = true;
      $("app").hidden = false;
      await loadAll();
    } catch (err) {
      if (err instanceof Locked) return lock(err.message);
      $("gate").hidden = true;
      $("app").hidden = false;
      say($("deskMsg"), err.message, "error");
    }
  }

  $("gateForm").addEventListener("submit", (e) => {
    e.preventDefault();
    key = $("key").value.trim();
    store.set(KEY, key);
    say($("gateMsg"), "Opening…");
    open();
  });

  $("lock").addEventListener("click", () => lock());

  /* ------------------------------------------------------------ centres -- */

  async function loadCentres() {
    const saved = centre;
    centre = "";
    const { centres = [] } = await api("/centres");
    const ids = centres.map((c) => c.id);
    centre = ids.includes(saved) ? saved : ids[0] || "";
    store.set(CENTRE, centre);
    $("centre").innerHTML = centres.map((c) =>
      `<option value="${esc(c.id)}"${c.id === centre ? " selected" : ""}>${esc(c.name)}</option>`).join("")
      || '<option value="">No centre yet</option>';
    $("centre").disabled = centres.length < 2;
  }

  $("centre").addEventListener("change", () => {
    centre = $("centre").value;
    store.set(CENTRE, centre);
    closeCohort();
    loadAll();
  });

  /* ------------------------------------------------------------ results -- */

  async function loadAll() {
    say($("deskMsg"), "");
    try {
      await Promise.all([loadSummary(), loadAssignments()]);
      if (openId) await cohort(openId, false);
    } catch (err) {
      if (err instanceof Locked) return lock(err.message);
      say($("deskMsg"), err.message, "error");
    }
  }

  $("refresh").addEventListener("click", async () => {
    const b = $("refresh");
    b.disabled = true;
    await loadAll();
    b.disabled = false;
    if (!$("deskMsg").textContent) say($("deskMsg"), "Up to date.", "success");
  });

  async function loadAssignments() {
    const { assignments = [] } = await api("/assignments");
    $("assignments").innerHTML = assignments.map((a) => {
      const kind = a.customerComplaint ? "Customer call" : "Interview";
      const who = a.audience === "all" ? "everyone" : "selected people";
      const extra = a.customerComplaint ? "" :
        (a.practical === null || a.practical === undefined ? "" : ` · ${a.practical}% practical`) +
        (a.questions && a.questions.length ? ` · ${a.questions.length} set question${a.questions.length === 1 ? "" : "s"}` : "");
      return `<tr data-id="${esc(a.id)}"${a.id === openId ? ' class="selected"' : ""}>
        <td><button class="link" data-open="${esc(a.id)}" aria-label="Open results for ${esc(a.title)}">${esc(a.title)}</button>
          <small>${kind} · ${esc(a.role)} · pass ${esc(a.passScore)}${extra} · ${who}${a.setBy ? " · by " + esc(a.setBy) : ""}</small></td>
        <td class="due">${esc(a.due || "No deadline")}</td>
        <td>${a.assigned}</td><td>${a.pending}</td><td>${a.done}</td>
        <td class="ok">${a.passed}</td><td class="${a.failed ? "warn" : ""}">${a.failed}</td><td class="${a.flagged ? "bad" : ""}">${a.flagged}</td>
      </tr>`;
    }).join("") || empty(8, "No assignments yet. Create one below.");
  }

  function closeCohort() {
    openId = "";
    $("cohort").hidden = true;
    document.querySelectorAll("#assignments tr.selected").forEach((r) => r.classList.remove("selected"));
  }

  let lastCohort = null;

  async function cohort(id, focus = true) {
    let c;
    try {
      c = await api("/assignments/" + encodeURIComponent(id));
    } catch (err) {
      if (err instanceof Locked) return lock(err.message);
      closeCohort();
      return say($("deskMsg"), err.message, "error");
    }
    openId = id;
    lastCohort = c;
    document.querySelectorAll("#assignments tr").forEach((r) => r.classList.toggle("selected", r.dataset.id === id));
    const a = c.assignment;
    const people = c.people || [];
    const done = people.filter((p) => p.status === "done");
    const passed = done.filter((p) => p.passed);
    const below = done.filter((p) => !p.passed);
    const kind = a.customerComplaint ? "Customer call" : "Interview";
    $("cohortTitle").textContent = a.title;
    $("cohortInfo").textContent =
      `${kind} · ${a.role} · pass mark ${a.passScore}/100 · ${a.due ? "due " + a.due : "no deadline"}. ` +
      `${people.length} ${people.length === 1 ? "person" : "people"}: ${done.length} completed (${passed.length} passed, ${below.length} below pass), ${people.length - done.length} pending. ` +
      "Each person is counted once, with their latest attempt.";
    const brief = [];
    if (a.customerComplaint) brief.push(`<p><b>Customer opens with:</b> “${esc(a.customerComplaint)}”</p>`);
    if (a.purpose) brief.push(`<p><b>Objective:</b> ${esc(a.purpose)}</p>`);
    if (a.questions && a.questions.length) {
      brief.push(`<details><summary>${a.questions.length} required question${a.questions.length === 1 ? "" : "s"}</summary><ul>${a.questions.map((q) => `<li>${esc(q)}</li>`).join("")}</ul></details>`);
    }
    if (a.material) brief.push(`<details><summary>Reference material</summary><pre>${esc(a.material)}</pre></details>`);
    $("brief").innerHTML = brief.join("");
    $("cohortRows").innerHTML = people.map((p) => {
      const result = p.status !== "done" ? "<span class=\"pill\">Pending</span>"
        : p.passed ? '<span class="pill ok">Passed</span>' : '<span class="pill warn">Below pass</span>';
      return `<tr><td>${esc(p.name)}${sampleTag(p)}</td><td>${result}</td><td>${p.score ?? "–"}</td>
        <td>${esc((p.needsWork || []).join(", ")) || "–"}</td>
        <td>${p.flagged ? '<span class="pill bad">Flagged</span>' : "–"}</td>
        <td>${esc(p.completedAt || "–")}</td></tr>`;
    }).join("") || empty(6, "Nobody is assigned yet.");
    $("followUp").hidden = below.length === 0;
    $("followUp").textContent = `Assign follow-up to ${below.length} ${below.length === 1 ? "person" : "people"} below pass`;
    $("cohort").hidden = false;
    if (focus) {
      $("cohort").scrollIntoView({ behavior: "smooth", block: "start" });
      $("cohortTitle").focus({ preventScroll: true });
    }
  }

  $("assignments").addEventListener("click", (e) => {
    const b = e.target.closest("[data-open]");
    if (b) cohort(b.dataset.open);
  });
  $("closeCohort").addEventListener("click", closeCohort);

  // Pre-fills the form with the same scenario for everyone below pass. The owner reviews and schedules it.
  $("followUp").addEventListener("click", () => {
    if (!lastCohort) return;
    const a = lastCohort.assignment;
    const below = (lastCohort.people || []).filter((p) => p.status === "done" && !p.passed).map((p) => p.traineeId);
    setMode(a.customerComplaint ? "customer_call" : "interview");
    $("fTitle").value = (a.title + " · follow-up").slice(0, 120);
    $("fRole").value = a.role;
    $("fComplaint").value = a.customerComplaint || "";
    $("fPurpose").value = a.purpose || "";
    $("fQuestions").value = (a.questions || []).join("\n");
    $("fMaterial").value = a.material || "";
    $("fMix").value = a.practical === null || a.practical === undefined || a.customerComplaint ? "" : String(a.practical);
    $("fLang").value = a.language || "hinglish";
    $("fPass").value = a.passScore || 70;
    $("fDue").value = "";
    $("fSetter").value = a.setBy || "";
    setAudience("named");
    document.querySelectorAll("#fNames input").forEach((i) => { i.checked = below.includes(i.value); });
    say($("createMsg"), `Pre-filled for ${below.length} ${below.length === 1 ? "person" : "people"} below pass. Check the details, then schedule it.`);
    $("schedule").scrollIntoView({ behavior: "smooth", block: "start" });
    $("fTitle").focus({ preventScroll: true });
  });

  /* ------------------------------------------------------------- people -- */

  const FILTERS = [
    ["all", "Everyone"],
    ["ready", "Ready"],
    ["notYet", "Not ready yet"],
    ["noMockYet", "No practice yet"],
  ];

  function roster() {
    if (!summary) return [];
    const tag = (list, state) => (summary[list] || []).map((p) => ({ ...p, state }));
    return [...tag("ready", "ready"), ...tag("notYet", "notYet"), ...tag("noMockYet", "noMockYet")];
  }

  function renderFilters() {
    const all = roster();
    $("filters").innerHTML = FILTERS.map(([id, label]) => {
      const n = id === "all" ? all.length : all.filter((p) => p.state === id).length;
      return `<button type="button" data-filter="${id}" aria-pressed="${filter === id}">${label} (${n})</button>`;
    }).join("");
  }

  function renderRoster() {
    const label = { ready: '<span class="pill ok">Ready</span>', notYet: '<span class="pill warn">Not ready yet</span>', noMockYet: '<span class="pill">No practice yet</span>' };
    const rows = roster().filter((p) => filter === "all" || p.state === filter);
    $("roster").innerHTML = rows.map((p) => `<tr>
      <td>${esc(p.name)}${sampleTag(p)}</td>
      <td>${p.lastRole ? esc(p.lastRole) : "–"}${p.lastMock ? `<small>${esc(new Date(p.lastMock).toLocaleDateString("en-IN", { day: "numeric", month: "short" }))}</small>` : ""}</td>
      <td>${label[p.state]}</td>
      <td>${p.score ?? "–"}</td>
      <td>${esc((p.needsWork || []).join(", ")) || "–"}</td>
      <td>${p.mocks ?? 0}</td></tr>`).join("") || empty(6, "Nobody in this group.");
  }

  $("filters").addEventListener("click", (e) => {
    const b = e.target.closest("[data-filter]");
    if (!b) return;
    filter = b.dataset.filter;
    renderFilters();
    renderRoster();
  });

  function renderNames() {
    const checked = new Set([...document.querySelectorAll("#fNames input:checked")].map((i) => i.value));
    const people = roster().slice().sort((a, b) => a.name.localeCompare(b.name));
    $("fNames").innerHTML = people.map((p) =>
      `<label><input type="checkbox" value="${esc(p.traineeId)}"${checked.has(p.traineeId) ? " checked" : ""}> ${esc(p.name)}${sampleTag(p)}</label>`).join("")
      || "<small>Nobody at this centre yet. Link an account below, or choose everyone.</small>";
  }

  async function loadSummary() {
    summary = await api("/summary");
    const s = summary;
    const tag = $("sampleTag");
    tag.hidden = !s.sampleData;
    tag.textContent = s.centre && s.centre.sample
      ? `${s.centre.name} is a demo centre for a fictional company. People marked “sample” are made up. Anyone who tries the demo app is added here too, so their real results appear alongside them.`
      : "Some people here are sample data, marked “sample”.";
    renderFilters();
    renderRoster();
    renderNames();
    $("pending").innerHTML = (s.pendingApprovals || []).map((b) => `<li>
      <b>${esc(b.trainee)}</b><small>${esc(b.what)}${b.when ? " · " + esc(b.when) : ""}${b.note ? " · " + esc(b.note) : ""}</small>
      <div class="actions"><button data-approve="${esc(b.id)}">Approve</button><button data-decline="${esc(b.id)}">Decline</button></div></li>`).join("")
      || "<li><small>Nothing waiting.</small></li>";
    $("flags").innerHTML = (s.behaviourFlags || []).map((f) => `<li>
      <b>${esc(f.name)}</b>${(f.flags || []).map((x) => `<small>${esc(String(x.kind || "").replace(/_/g, " "))}${x.detail ? ": " + esc(x.detail) : ""}</small>`).join("")}</li>`).join("")
      || "<li><small>No flags on anyone’s latest practice.</small></li>";
  }

  $("pending").addEventListener("click", async (e) => {
    const b = e.target.closest("[data-approve],[data-decline]");
    if (!b) return;
    const approve = Boolean(b.dataset.approve);
    const id = b.dataset.approve || b.dataset.decline;
    b.closest("li").querySelectorAll("button").forEach((x) => { x.disabled = true; });
    try {
      await api(`/bookings/${encodeURIComponent(id)}/${approve ? "approve" : "decline"}`, { method: "POST" });
      say($("bookingMsg"), approve ? "Approved." : "Declined.", "success");
    } catch (err) {
      if (err instanceof Locked) return lock(err.message);
      say($("bookingMsg"), err.message, "error");
    }
    await loadSummary().catch(() => {});
  });

  $("linkForm").addEventListener("submit", async (e) => {
    e.preventDefault();
    const msg = $("linkMsg");
    const btn = e.target.querySelector("button");
    btn.disabled = true;
    say(msg, "Linking…");
    try {
      await api("/trainees/link", { method: "POST", body: JSON.stringify({ name: $("linkName").value.trim(), email: $("linkEmail").value.trim(), allowTransfer: false }) });
      say(msg, `${$("linkName").value.trim()} is linked. Their practice results will appear here.`, "success");
      e.target.reset();
      await loadSummary();
    } catch (err) {
      if (err instanceof Locked) return lock(err.message);
      say(msg, err.message, "error");
    } finally {
      btn.disabled = false;
    }
  });

  /* ---------------------------------------------------------- schedule -- */

  const HINTS = {
    interview: "The AI interviewer asks your required questions first, then follow-ups based on the role and material.",
    customer_call: "The participant plays the support agent. The AI plays the customer, opens with this complaint and reacts to what they say.",
  };

  const mode = () => document.querySelector('input[name="mode"]:checked').value;
  function setMode(m) {
    document.querySelector(`input[name="mode"][value="${m}"]`).checked = true;
    const call = m === "customer_call";
    $("callFields").hidden = !call;
    $("interviewFields").hidden = call;
    $("fComplaint").required = call;
    $("modeHint").textContent = HINTS[m];
    $("fTitle").placeholder = call ? "Duplicate charge" : "Graduate interview";
    $("fRole").placeholder = call ? "Customer support agent" : "Operations associate";
  }
  const audience = () => document.querySelector('input[name="audience"]:checked').value;
  function setAudience(v) {
    document.querySelector(`input[name="audience"][value="${v}"]`).checked = true;
    $("fNames").hidden = v === "all";
    $("allHint").hidden = v !== "all";
  }
  document.querySelectorAll('input[name="mode"]').forEach((r) => r.addEventListener("change", () => setMode(mode())));
  document.querySelectorAll('input[name="audience"]').forEach((r) => r.addEventListener("change", () => setAudience(audience())));
  setMode(mode());
  setAudience(audience());

  $("assignmentForm").addEventListener("submit", async (e) => {
    e.preventDefault();
    const msg = $("createMsg");
    const call = mode() === "customer_call";
    const everyone = audience() === "all";
    const traineeIds = [...document.querySelectorAll("#fNames input:checked")].map((i) => i.value);
    const questions = call ? [] : $("fQuestions").value.split("\n").map((q) => q.trim()).filter(Boolean);
    const complaint = $("fComplaint").value.trim();
    const pass = Number($("fPass").value);
    const problems = [];
    if ($("fTitle").value.trim().length < 2) problems.push("add a title");
    if ($("fRole").value.trim().length < 2) problems.push("add the participant’s role");
    if (call && !complaint) problems.push("add the customer’s opening complaint");
    if (questions.some((q) => q.length < 3)) problems.push("make each question at least 3 characters");
    if (questions.length > 12) problems.push("keep it to 12 questions");
    if (!Number.isInteger(pass) || pass < 30 || pass > 100) problems.push("set a pass score from 30 to 100");
    if (!everyone && !traineeIds.length) problems.push("select at least one person, or choose everyone");
    if (problems.length) {
      const text = problems.join(", ");
      return say(msg, text.charAt(0).toUpperCase() + text.slice(1) + ".", "error");
    }
    const body = {
      title: $("fTitle").value.trim(),
      role: $("fRole").value.trim(),
      purpose: $("fPurpose").value.trim(),
      language: $("fLang").value,
      passScore: pass,
      setBy: $("fSetter").value.trim() || "Practice owner",
      everyone,
      ...(everyone ? {} : { traineeIds }),
      ...(call
        ? { customerComplaint: complaint }
        : { questions, material: $("fMaterial").value.trim(), practical: $("fMix").value === "" ? null : Number($("fMix").value) }),
    };
    if ($("fDue").value) {
      const due = new Date($("fDue").value);
      if (Number.isNaN(due.getTime())) return say(msg, "Check the due date.", "error");
      body.dueAt = due.toISOString();
    }
    const btn = $("create");
    btn.disabled = true;
    say(msg, "Scheduling…");
    try {
      const r = await api("/assignments", { method: "POST", body: JSON.stringify(body) });
      const who = (Array.isArray(r.assignedTo) ? r.assignedTo.join(", ") : String(r.assignedTo)).replace(/\.$/, "");
      say(msg, `Scheduled for ${who}. It appears under Assigned practice when they open Plico.`, "success");
      e.target.reset();
      setMode(mode());
      setAudience(audience());
      openId = r.id;
      await loadAll();
      $("results").scrollIntoView({ behavior: "smooth", block: "start" });
    } catch (err) {
      if (err instanceof Locked) return lock(err.message);
      say(msg, err.message, "error");
    } finally {
      btn.disabled = false;
    }
  });

  open();
})();
