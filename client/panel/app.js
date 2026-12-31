(function () {
  "use strict";

  var state = {
    view: "none",
    tab: "overview",
    snapshot: null,
    selectedSerial: "",
    plSearch: "",
    loginBusy: false,
    lastNotice: "",
    deskState: null,
    deskData: { items: [], logs: [] }
  };

  function $(id) { return document.getElementById(id); }

  function esc(value) {
    return String(value == null ? "" : value).replace(/[&<>"']/g, function (ch) {
      return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[ch];
    });
  }

  function send(action, payload) {
    try {
      mta.triggerEvent("agcPanelUI", action, JSON.stringify([payload || {}]));
    } catch (err) {
      // bridge unavailable
    }
  }

  function shortSerial(serial) {
    serial = String(serial || "");
    if (serial.length <= 14) return serial;
    return serial.slice(0, 6) + "..." + serial.slice(-4);
  }

  function ago(ts, now) {
    ts = Number(ts) || 0;
    now = Number(now) || 0;
    if (!ts || !now) return "\u2014";
    var diff = Math.max(0, now - ts) / 1000;
    if (diff < 5) return "just now";
    if (diff < 60) return Math.floor(diff) + "s ago";
    if (diff < 3600) return Math.floor(diff / 60) + "m ago";
    if (diff < 86400) return Math.floor(diff / 3600) + "h ago";
    return Math.floor(diff / 86400) + "d ago";
  }

  function initials(name) {
    var parts = String(name || "?").split(/[\s_\-.]+/).filter(Boolean);
    if (!parts.length) return "?";
    return (parts[0].charAt(0) + (parts[1] ? parts[1].charAt(0) : "")).toUpperCase();
  }

  function snap() {
    return state.snapshot || {
      players: [], audit: [], requests: [], reporters: [],
      now: 0, expires: 0, version: "", auditCount: 0
    };
  }

  function players() {
    var s = snap();
    return s.players || [];
  }

  function findPlayer(serial) {
    var list = players();
    for (var i = 0; i < list.length; i++) {
      if (list[i].serial === serial) return list[i];
    }
    return null;
  }

  function ensureSelection() {
    var list = players();
    if (!list.length) { state.selectedSerial = ""; return; }
    var found = null;
    for (var i = 0; i < list.length; i++) {
      if (list[i].serial === state.selectedSerial) { found = list[i]; break; }
    }
    if (!found) state.selectedSerial = list[0].serial;
  }

  function selectedPlayer() {
    ensureSelection();
    return findPlayer(state.selectedSerial);
  }

  function tierClass(tier) {
    tier = Number(tier) || 0;
    if (tier >= 3) return "red";
    if (tier === 2) return "amber";
    if (tier === 1) return "blue";
    return "green";
  }

  function tierPill(player) {
    return '<span class="pill ' + tierClass(player.tier) + '">' + esc(player.tierName || "Clean") + "</span>";
  }

  function statusPill(status) {
    status = String(status || "pending").toLowerCase();
    var cls = "neutral";
    if (status === "pending") cls = "amber";
    else if (status === "approved") cls = "green";
    else if (status === "denied") cls = "red";
    else if (status === "banned") cls = "red";
    else if (status === "kicked") cls = "amber";
    return '<span class="pill ' + cls + '">' + esc(status) + "</span>";
  }

  function confClass(conf) {
    conf = String(conf || "").toLowerCase();
    if (conf.indexOf("confirmed") !== -1) return "red";
    if (conf.indexOf("observed") !== -1) return "amber";
    if (conf.indexOf("heuristic") !== -1) return "blue";
    return "neutral";
  }

  function prettyAction(action) {
    var a = String(action || "").toUpperCase();
    var map = {
      PANEL_LOGIN: "Console authenticated",
      PANEL_OPEN: "Console opened",
      PANEL_CLOSE: "Console closed",
      PANEL_ACK: "Player acknowledged",
      PANEL_BAN_REQUEST: "Ban applied from report",
      PANEL_BAN_REQUEST_FAIL: "Ban request failed",
      PANEL_REPORTER_ADD: "Reporter added",
      PANEL_REPORTER_ADD_FAIL: "Reporter add failed",
      PANEL_REPORTER_REMOVE: "Reporter removed",
      PANEL_REPORTER_REMOVE_FAIL: "Reporter remove failed",
      PANEL_UNKNOWN_ACTION: "Unknown action rejected"
    };
    if (map[a]) return map[a];
    return a ? a.toLowerCase().replace(/_/g, " ").replace(/^\w/, function (c) { return c.toUpperCase(); }) : "Activity";
  }

  function actionIcon(action) {
    var a = String(action || "").toUpperCase();
    if (a.indexOf("BAN") !== -1) return { text: "B", cls: "red" };
    if (a.indexOf("KICK") !== -1) return { text: "K", cls: "amber" };
    if (a.indexOf("DETECT") !== -1 || a.indexOf("CHEAT") !== -1) return { text: "!", cls: "amber" };
    if (a.indexOf("REPORTER") !== -1 || a.indexOf("ACK") !== -1 || a.indexOf("LOGIN") !== -1) return { text: "P", cls: "green" };
    return { text: "P", cls: "" };
  }

  function toast(message) {
    message = String(message || "").trim();
    if (!message) return;
    var el = $("toast");
    el.textContent = message;
    el.classList.remove("hidden");
    if (toast.timer) clearTimeout(toast.timer);
    toast.timer = setTimeout(function () { el.classList.add("hidden"); }, 3600);
  }

  function setView(name) {
    state.view = name;
    $("view-loading").classList.toggle("hidden", name !== "loading");
    $("view-login").classList.toggle("hidden", name !== "login");
    $("view-console").classList.toggle("hidden", name !== "console");
    $("view-desk").classList.toggle("hidden", name !== "desk");
  }

  function setTab(tab) {
    var tabs = document.querySelectorAll(".navtab");
    for (var i = 0; i < tabs.length; i++) {
      var active = tabs[i].getAttribute("data-tab") === tab;
      tabs[i].classList.toggle("active", active);
    }
    var panes = document.querySelectorAll(".tabpane");
    for (var j = 0; j < panes.length; j++) {
      panes[j].classList.toggle("active", panes[j].id === "tab-" + tab);
    }
    state.tab = tab;
    if (state.view === "console") renderConsole();
  }

  /* ---------- Login ---------- */

  function setLoginStatus(text, cls) {
    var el = $("login-status");
    if (!el) return;
    el.textContent = text || "";
    el.className = "login-status" + (cls ? " " + cls : "");
  }

  function resetLoginBusy() {
    state.loginBusy = false;
    var btn = $("login-submit");
    if (btn) btn.disabled = false;
    if (state.loginTimer) { clearTimeout(state.loginTimer); state.loginTimer = null; }
  }

  function submitLogin() {
    if (state.loginBusy) return;
    var user = $("login-user").value.trim();
    var pass = $("login-pass").value;
    if (!user || !pass) {
      setLoginStatus("Enter your username and password.", "error");
      return;
    }
    state.loginBusy = true;
    $("login-submit").disabled = true;
    $("login-pass").value = "";
    setLoginStatus("Verifying credentials\u2026", "");
    send("login", { username: user, password: pass });
    if (state.loginTimer) clearTimeout(state.loginTimer);
    state.loginTimer = setTimeout(function () {
      resetLoginBusy();
      setLoginStatus("No response from server. Please try again.", "error");
    }, 6000);
  }

  function showLogin(message) {
    closeModal();
    resetLoginBusy();
    setView("login");
    $("login-pass").value = "";
    setLoginStatus(message || "", message ? "error" : "");
    try { $("login-user").focus(); } catch (err) {}
  }

  function showConsole() {
    if (state.view !== "console") setTab(state.tab || "overview");
    setView("console");
    resetLoginBusy();
    renderAll();
  }

  /* ---------- Overview ---------- */

  function renderMonitor() {
    var box = $("ov-monitor");
    var p = selectedPlayer();
    if (!p) {
      box.innerHTML = '<div class="monitor-empty">No tracked players yet. Activity will appear here as players join.</div>';
      return;
    }
    var s = snap();
    var score = Number(p.score) || 0;
    var pct = Math.max(4, Math.min(100, Math.round(score * 0.7) || 4));
    var danger = (Number(p.tier) || 0) >= 2;
    var detection = p.lastCheat ? esc(p.lastCheat) : "None";
    var detailLine = p.lastDetail ? '<div class="hint">' + esc(p.lastDetail) + "</div>" : "";
    box.innerHTML =
      '<div class="monitor-top">' +
        '<div class="avatar' + (danger ? " danger" : "") + '">' + esc(initials(p.name)) + "</div>" +
        '<div class="monitor-id">' +
          '<div class="name">' + esc(p.name || "Unknown") + "</div>" +
          '<div class="serial">' + esc(p.serial || "") + "</div>" +
        "</div>" +
        '<div class="monitor-score">' +
          '<div class="num">' + esc(score) + "</div>" +
          '<div class="lbl">Score</div>' +
        "</div>" +
      "</div>" +
      '<div class="score-bar"><span style="width:' + pct + '%"></span></div>' +
      '<div class="monitor-grid">' +
        '<div class="stat"><div class="k">Detection</div><div class="v' + (p.lastCheat ? " red" : "") + '">' + detection + "</div></div>" +
        '<div class="stat"><div class="k">Last signal</div><div class="v">' + esc(ago(p.lastCheatTime, s.now)) + "</div></div>" +
        '<div class="stat"><div class="k">State</div><div class="v' + (p.online ? " green" : "") + '">' + (p.online ? "Online" : "Offline") + "</div></div>" +
      "</div>" + detailLine;
    var pill = $("ov-selected-tier");
    if (pill) pill.innerHTML = tierPill(p);
  }

  function renderFeed() {
    var box = $("ov-feed");
    var s = snap();
    var audit = s.audit || [];
    if (!audit.length) {
      box.innerHTML = '<div class="feed-empty">No security activity recorded yet.</div>';
      return;
    }
    var limit = Math.min(audit.length, 7);
    var html = [];
    for (var i = 0; i < limit; i++) {
      var entry = audit[i] || {};
      var icon = actionIcon(entry.action);
      html.push(
        '<div class="feed-item">' +
          '<div class="feed-icon ' + icon.cls + '">' + icon.text + "</div>" +
          '<div class="feed-main">' +
            '<div class="feed-title">' + esc(prettyAction(entry.action)) + "</div>" +
            '<div class="feed-sub">' + esc(entry.player || "System") + (entry.detail ? " \u2022 " + esc(entry.detail) : "") + "</div>" +
          "</div>" +
          '<div class="feed-time">' + esc(ago(entry.time, s.now)) + "</div>" +
        "</div>"
      );
    }
    box.innerHTML = html.join("");
  }

  function renderReporters() {
    var s = snap();
    var list = s.reporters || [];
    var repPill = $("ov-rep-pill");
    if (repPill) repPill.textContent = list.length + " allowed";
    var body = $("ov-rep-body");
    if (!list.length) {
      body.innerHTML = '<tr class="empty-row"><td colspan="3">No registered reporters.</td></tr>';
      return;
    }
    var rows = [];
    for (var i = 0; i < list.length; i++) {
      var serial = String(list[i] || "");
      rows.push(
        "<tr>" +
          '<td><span class="mono" title="' + esc(serial) + '">' + esc(serial) + "</span></td>" +
          '<td class="dim">Reporter</td>' +
          '<td class="right"><button type="button" class="btn danger-soft tiny" data-action="removeReporter" data-serial="' + esc(serial) + '">Remove</button></td>' +
        "</tr>"
      );
    }
    body.innerHTML = rows.join("");
  }

  function nameFor(serial) {
    var p = findPlayer(serial);
    return p ? p.name : "Unknown";
  }

  function adminRow(serial, name, trusted) {
    return "<tr><td>" + esc(name) + '</td><td><span class="mono">' + esc(serial) + "</span></td>" +
      '<td class="right"><button type="button" class="btn tiny ' + (trusted ? 'danger-soft" data-action="removeTrusted"' : 'ok-soft" data-action="addTrusted"') +
      ' data-serial="' + esc(serial) + '">' + (trusted ? "✖ Remove" : "👮 Make admin") + "</button></td></tr>";
  }

  function emptyRow(cols, text) {
    return '<tr class="empty-row"><td colspan="' + cols + '">' + text + "</td></tr>";
  }

  function renderTrusted() {
    $("adm-body").innerHTML = (snap().trusted || []).map(function (s) { return adminRow(s, nameFor(s), true); }).join("") ||
      emptyRow(3, "No trusted admins yet.");
    renderReporters();
  }

  function modButton(action, key, value, label, cls) {
    return '<button type="button" class="btn tiny ' + cls + '" data-action="' + action + '" data-' + key + '="' + esc(value) + '">' + label + "</button>";
  }

  function bannedWhat(b) {
    return [b.serialBan && "Serial", b.ipBan && "IP", b.nameBan && "Name", b.accountBan && "Account"]
      .filter(Boolean).join(", ");
  }

  function timeLeft(b) {
    var expires = Number(b.expires) || 0;
    if (!expires) return "Permanent";
    var left = Math.max(0, expires - (Number(snap().unix) || 0));
    if (left >= 86400) return Math.ceil(left / 86400) + " days";
    if (left >= 3600) return Math.ceil(left / 3600) + " hours";
    return Math.ceil(left / 60) + " min";
  }

  function dateText(unix) {
    return Number(unix) ? new Date(Number(unix) * 1000).toLocaleString("en-GB") : "\u2014";
  }

  function renderModeration() {
    $("mod-online").innerHTML = (snap().online || []).map(function (p) {
      var buttons = p.admin ? '<span class="pill blue">👮 Admin</span>' :
        modButton("askKick", "serial", p.serial, "👢 Kick", "ghost") + " " +
        modButton("askBan", "serial", p.serial, "🔨 Ban", "danger-soft") + " " +
        modButton("addTrusted", "serial", p.serial, "👮 Make admin", "ok-soft");
      return '<tr><td><span class="cell-name">' + esc(p.name) + '</span><span class="cell-sub">' + esc(p.account || "") + "</span></td>" +
        '<td><span class="mono">' + esc(p.serial) + '</span><span class="cell-sub">' + esc(p.ip) + "</span></td>" +
        '<td class="right">' + buttons + "</td></tr>";
    }).join("") || emptyRow(3, "No players online.");

    var bans = snap().bans || [];
    $("mod-ban-count").textContent = String(bans.length);
    $("mod-bans").innerHTML = bans.map(function (b) {
      return '<tr class="' + (b.id === state.selectedBan ? "selected" : "") + '"><td class="cell-name">' + esc(b.name) + "</td>" +
        "<td>" + esc(bannedWhat(b)) + "</td><td>" + esc(timeLeft(b)) + '</td><td class="right">' +
        modButton("banInfo", "id", b.id, "📄 Info", "ghost") + " " +
        modButton("askUnban", "id", b.id, "✅ Unban", "ok-soft") + "</td></tr>";
    }).join("") || emptyRow(4, "Nobody is banned.");

    var ban = findBan(state.selectedBan);
    if (!ban) {
      $("mod-detail").innerHTML = '<div class="hint">Press "Info" on a banned player.</div>';
      return;
    }
    var rows = [["Name", ban.name], ["Serial", ban.serial], ["IP", ban.ip], ["Account", ban.account],
      ["Banned", bannedWhat(ban)], ["Reason", ban.reason], ["Banned by", ban.by],
      ["Date", dateText(ban.time)], ["Expires", ban.expires ? dateText(ban.expires) : "Never"]];
    $("mod-detail").innerHTML = '<dl class="kv">' + rows.map(function (r) {
      return "<dt>" + r[0] + '</dt><dd class="mono">' + esc(r[1] || "\u2014") + "</dd>";
    }).join("") + '</dl><div class="card-actions">' + modButton("askUnban", "id", ban.id, "✅ Unban", "ok-soft") + "</div>";
  }

  function findBan(id) {
    return (snap().bans || []).filter(function (b) { return b.id === id; })[0] || null;
  }

  /* ---------- Confirm dialog ---------- */

  var pendingModal = null;

  function openModal(kind, data) {
    var name;
    if (kind === "unban") {
      name = (findBan(data.id) || {}).name;
    } else {
      var online = (snap().online || []).filter(function (p) { return p.serial === data.serial; })[0];
      name = (online || findPlayer(data.serial) || {}).name;
    }
    pendingModal = { kind: kind, data: data };
    $("modal-title").textContent = { kick: "👢 Kick ", ban: "🔨 Ban ", unban: "✅ Unban " }[kind] + (name || "player") + "?";
    $("modal-sub").textContent = kind === "unban" ? "Removes every part of this ban." : "";
    $("modal-ban").classList.toggle("hidden", kind !== "ban");
    $("m-reason").classList.toggle("hidden", kind === "unban");
    $("m-reason").value = "";
    $("m-serial").checked = true;
    $("m-ip").checked = true;
    $("m-name").checked = false;
    $("m-account").checked = false;
    document.querySelector('input[name="m-time"][value="0"]').checked = true;
    $("modal").classList.remove("hidden");
  }

  function closeModal() {
    pendingModal = null;
    $("modal").classList.add("hidden");
  }

  function confirmModal() {
    if (!pendingModal) return;
    var data = pendingModal.data;
    data.reason = $("m-reason").value.trim();
    if (pendingModal.kind === "ban") {
      data.serialBan = $("m-serial").checked;
      data.ipBan = $("m-ip").checked;
      data.nameBan = $("m-name").checked;
      data.accountBan = $("m-account").checked;
      data.seconds = Number(document.querySelector('input[name="m-time"]:checked').value);
    }
    send(pendingModal.kind, data);
    closeModal();
  }

  function renderDashboard() {
    var list = players();
    $("t-online").textContent = list.filter(function (p) { return p.online; }).length;
    $("t-sus").textContent = list.filter(function (p) { return Number(p.tier) >= 2; }).length;
    $("t-req").textContent = (snap().requests || []).filter(function (r) { return String(r.status || "pending") === "pending"; }).length;
    $("t-adm").textContent = (snap().trusted || []).length;
    renderMonitor();
    renderFeed();
  }

  /* ---------- Players tab ---------- */

  function renderPlayersTab() {
    var search = state.plSearch.trim().toLowerCase();
    var list = players();
    var filtered = [];
    for (var i = 0; i < list.length; i++) {
      var p = list[i] || {};
      if (!search || String(p.name || "").toLowerCase().indexOf(search) !== -1 || String(p.serial || "").toLowerCase().indexOf(search) !== -1) {
        filtered.push(p);
      }
    }
    var selected = selectedPlayer();
    var selSerial = selected ? selected.serial : "";
    var body = $("pl-body");
    if (!filtered.length) {
      body.innerHTML = '<tr class="empty-row"><td colspan="6">' + (search ? "No players match your search." : "No players tracked.") + "</td></tr>";
    } else {
      var rows = [];
      for (var j = 0; j < filtered.length; j++) {
        var row = filtered[j];
        rows.push(
          '<tr class="' + (row.serial === selSerial ? "selected" : "") + '">' +
            '<td><span class="online-dot' + (row.online ? " on" : "") + '"></span><span class="cell-name">' + esc(row.name || "Unknown") + "</span>" +
              '<span class="cell-sub">' + esc(row.serial || "") + "</span></td>" +
            '<td><span class="mono">' + esc(Number(row.score) || 0) + "</span></td>" +
            "<td>" + tierPill(row) + "</td>" +
            '<td class="dim">' + (row.online ? "Online" : "Offline") + "</td>" +
            '<td class="dim">' + esc(row.lastCheat || "None") + "</td>" +
            '<td class="right"><button type="button" class="btn ghost tiny" data-action="select" data-serial="' + esc(row.serial || "") + '">Inspect</button></td>' +
          "</tr>"
        );
      }
      body.innerHTML = rows.join("");
    }
    renderDetail();
  }

  function eventListHtml(events) {
    if (!events || !events.length) return '<div class="hint">No records yet.</div>';
    var s = snap();
    var html = [];
    for (var i = 0; i < events.length; i++) {
      var ev = events[i] || {};
      var meta = [];
      if (ev.source) meta.push('<span class="tag">' + esc(ev.source) + "</span>");
      if (ev.confidence) meta.push('<span class="tag">' + esc(ev.confidence) + "</span>");
      if (ev.points) meta.push('<span class="tag">+' + esc(ev.points) + " pts</span>");
      if (ev.tierName) meta.push('<span class="tag">' + esc(ev.tierName) + "</span>");
      html.push(
        '<div class="event-item">' +
          '<div class="event-head">' +
            '<span class="event-name">' + esc(ev.cheat || "Detection") + "</span>" +
            '<span class="event-time">' + esc(ago(ev.time, s.now)) + "</span>" +
          "</div>" +
          (ev.detail ? '<div class="event-detail">' + esc(ev.detail) + "</div>" : "") +
          (meta.length ? '<div class="event-meta">' + meta.join("") + "</div>" : "") +
        "</div>"
      );
    }
    return '<div class="event-list">' + html.join("") + "</div>";
  }

  function renderDetail() {
    var box = $("pl-detail");
    var p = selectedPlayer();
    if (!p) {
      box.innerHTML = '<div class="hint">Select a player to inspect their record.</div>';
      return;
    }
    var acked = p.acknowledged ? "Yes" + (p.acknowledgedBy ? " \u2014 " + esc(p.acknowledgedBy) : "") : "No";
    var s = snap();
    box.innerHTML =
      '<div class="selected-top">' +
        '<div class="selected-name">' + esc(p.name || "Unknown") + "<span>" + esc(shortSerial(p.serial)) + "</span></div>" +
        tierPill(p) +
      "</div>" +
      '<div class="detail-body">' +
        '<div class="detail-block">' +
          '<dl class="kv">' +
            "<dt>Serial</dt><dd class=\"mono\">" + esc(p.serial || "") + "</dd>" +
            "<dt>Status</dt><dd>" + (p.online ? "Online" : "Offline") + "</dd>" +
            "<dt>Score</dt><dd>" + esc(Number(p.score) || 0) + "</dd>" +
            "<dt>Last detection</dt><dd>" + (p.lastCheat ? esc(p.lastCheat) : "None") + "</dd>" +
            "<dt>Last signal</dt><dd>" + esc(ago(p.lastCheatTime, s.now)) + "</dd>" +
            "<dt>Acknowledged</dt><dd>" + acked + "</dd>" +
          "</dl>" +
        "</div>" +
        '<div class="selected-actions" style="margin-bottom:14px">' +
          '<button type="button" class="btn ghost tiny" data-action="acknowledge" data-serial="' + esc(p.serial || "") + '"' + (p.acknowledged ? " disabled" : "") + ">Acknowledge</button>" +
          '<button type="button" class="btn ghost tiny" data-action="addReporter" data-serial="' + esc(p.serial || "") + '">📝 Add reporter</button>' +
          '<button type="button" class="btn danger-soft tiny" data-action="removeReporter" data-serial="' + esc(p.serial || "") + '">Remove reporter</button>' +
          '<button type="button" class="btn ok-soft tiny" data-action="addTrusted" data-serial="' + esc(p.serial || "") + '">👮 Make admin</button>' +
          '<button type="button" class="btn ghost tiny" data-action="askKick" data-serial="' + esc(p.serial || "") + '">👢 Kick</button>' +
          '<button type="button" class="btn danger-soft tiny" data-action="askBan" data-serial="' + esc(p.serial || "") + '">🔨 Ban</button>' +
        "</div>" +
        '<div class="detail-block"><h4>Detection events</h4>' + eventListHtml(p.events) + "</div>" +
        '<div class="detail-block"><h4>Evidence</h4>' + eventListHtml(p.evidence) + "</div>" +
      "</div>";
  }

  /* ---------- Detection tab ---------- */

  function renderDetection() {
    var body = $("det-body");
    var list = players();
    var rows = [];
    for (var i = 0; i < list.length; i++) {
      var p = list[i] || {};
      var events = p.events || [];
      for (var j = 0; j < events.length; j++) {
        rows.push({ player: p, event: events[j] || {} });
      }
    }
    rows.sort(function (a, b) { return (Number(b.event.time) || 0) - (Number(a.event.time) || 0); });
    rows = rows.slice(0, 100);
    $("det-count").textContent = String(rows.length);
    if (!rows.length) {
      body.innerHTML = '<tr class="empty-row"><td colspan="6">No detections recorded yet.</td></tr>';
      return;
    }
    var s = snap();
    var html = [];
    for (var k = 0; k < rows.length; k++) {
      var row = rows[k];
      var p2 = row.player;
      var ev = row.event;
      html.push(
        "<tr>" +
          '<td><span class="cell-name">' + esc(p2.name || "Unknown") + '</span><span class="cell-sub">' + esc(shortSerial(p2.serial)) + "</span></td>" +
          "<td>" + esc(ev.cheat || "Detection") + '<span class="cell-sub">' + esc(ev.detail || "") + "</span></td>" +
          '<td class="dim">' + esc(ev.source || "\u2014") + "</td>" +
          '<td><span class="pill ' + confClass(ev.confidence) + '">' + esc(ev.confidence || "unknown") + "</span></td>" +
          '<td class="mono">+' + esc(ev.points || 0) + "</td>" +
          '<td class="dim">' + esc(ago(ev.time, s.now)) + "</td>" +
        "</tr>"
      );
    }
    body.innerHTML = html.join("");
  }

  /* ---------- Logs tab ---------- */

  function renderLogs() {
    var body = $("logs-body");
    var s = snap();
    var audit = s.audit || [];
    $("logs-count").textContent = String((s.auditCount != null ? s.auditCount : audit.length));
    if (!audit.length) {
      body.innerHTML = '<tr class="empty-row"><td colspan="4">No audit entries yet.</td></tr>';
      return;
    }
    var html = [];
    for (var i = 0; i < audit.length; i++) {
      var e = audit[i] || {};
      html.push(
        "<tr>" +
          '<td class="dim">' + esc(ago(e.time, s.now)) + "</td>" +
          '<td><span class="tag">' + esc(e.action || "ACTION") + "</span></td>" +
          "<td>" + esc(e.player || "System") + "</td>" +
          '<td class="dim">' + esc(e.detail || "") + "</td>" +
        "</tr>"
      );
    }
    body.innerHTML = html.join("");
  }

  /* ---------- Security tab ---------- */

  function renderSecurity() {
    var s = snap();
    var body = $("req-body");
    var requests = s.requests || [];
    $("req-count").textContent = String(requests.length);
    if (!requests.length) {
      body.innerHTML = '<tr class="empty-row"><td colspan="7">No ban requests recorded.</td></tr>';
    } else {
      var html = [];
      for (var i = 0; i < requests.length; i++) {
        var r = requests[i] || {};
        var pending = String(r.status || "pending").toLowerCase() === "pending";
        var actionHtml = pending
          ? '<button type="button" class="btn danger-soft tiny" data-action="banRequest" data-id="' + esc(r.id || "") + '">Ban target</button>'
          : '<span class="dim">' + esc(r.decidedBy || "\u2014") + "</span>";
        html.push(
          "<tr>" +
            '<td class="mono">#' + esc(r.id || "") + "</td>" +
            "<td><span class=\"cell-name\">" + esc(r.targetName || "Unknown") + '</span><span class="cell-sub">' + esc(shortSerial(r.targetSerial)) + "</span></td>" +
            '<td class="dim">' + esc(r.requesterName || "\u2014") + "</td>" +
            '<td class="dim">' + esc(r.reason || "\u2014") + (r.evidence ? '<span class="cell-sub">' + esc(r.evidence) + "</span>" : "") + "</td>" +
            "<td>" + statusPill(r.status) + "</td>" +
            '<td class="dim">' + esc(r.time || "\u2014") + "</td>" +
            '<td class="right">' + actionHtml + "</td>" +
          "</tr>"
        );
      }
      body.innerHTML = html.join("");
    }
    var expires = Number(s.expires) || 0;
    var now = Number(s.now) || 0;
    var remaining = expires && now ? Math.max(0, Math.ceil((expires - now) / 1000)) : 0;
    $("sec-info").innerHTML =
      "<li><span>Console session</span><span>Authenticated</span></li>" +
      "<li><span>Session expires</span><span>" + (remaining > 0 ? remaining + "s" : "\u2014") + "</span></li>" +
      "<li><span>Registered reporters</span><span>" + (s.reporters || []).length + "</span></li>" +
      "<li><span>Tracked players</span><span>" + players().length + "</span></li>" +
      "<li><span>Audit entries</span><span>" + (s.auditCount != null ? s.auditCount : (s.audit || []).length) + "</span></li>";
  }

  /* ---------- Settings tab ---------- */

  function renderSettings() {
    var s = snap();
    var list = players();
    var online = 0;
    for (var i = 0; i < list.length; i++) {
      if (list[i].online) online++;
    }
    $("set-info").innerHTML =
      "<li><span>Resource version</span><span>" + esc(s.version || "\u2014") + "</span></li>" +
      "<li><span>Console session</span><span>Authenticated</span></li>" +
      "<li><span>Tracked players</span><span>" + list.length + " (" + online + " online)</span></li>" +
      "<li><span>Registered reporters</span><span>" + (s.reporters || []).length + "</span></li>" +
      "<li><span>Ban requests</span><span>" + (s.requests || []).length + "</span></li>" +
      "<li><span>Audit entries</span><span>" + (s.auditCount != null ? s.auditCount : (s.audit || []).length) + "</span></li>";
  }

  /* ---------- Console render ---------- */

  function renderConsole() {
    var s = snap();
    ensureSelection();
    var version = $("hdr-version");
    if (version) version.textContent = "v" + (s.version || "1.2.2");
    // only draw the visible tab (much faster inside MTA)
    var draw = {
      overview: renderDashboard, players: renderPlayersTab, moderation: renderModeration,
      detection: renderDetection, logs: renderLogs, security: renderSecurity, settings: function () { renderTrusted(); renderSettings(); }
    }[state.tab];
    if (draw) draw();
    var foot = $("foot-session");
    if (foot) {
      foot.textContent = "Sentinel console \u2022 session active \u2022 " + players().length + " tracked";
    }
  }

  function renderAll() {
    if (state.view === "console") renderConsole();
    else if (state.view === "desk") renderDesk();
  }

  /* ---------- Desk view ---------- */

  function renderDesk() {
    var st = state.deskState || {};
    var data = state.deskData || { items: [], logs: [] };
    var role = "Operator";
    if (st.restricted) role = "Reporter \u2022 restricted";
    else if (st.canAdmin) role = "Administrator";
    else if (st.canApprove) role = "Approver";
    var roleEl = $("desk-role");
    if (roleEl) roleEl.textContent = role;
    var reqCount = $("desk-req-count");
    if (reqCount) {
      var reqTotal = (data.items || []).length;
      reqCount.textContent = reqTotal + (reqTotal === 1 ? " request" : " requests");
    }

    var items = data.items || [];
    var body = $("desk-req-body");
    if (!items.length) {
      body.innerHTML = '<tr class="empty-row"><td colspan="6">No ban requests or reports yet.</td></tr>';
    } else {
      var html = [];
      for (var i = 0; i < items.length; i++) {
        var item = items[i] || {};
        var isRequest = item.kind === "request";
        var targetName = isRequest ? (item.targetName || "Unknown") : (item.playerName || item.targetName || "Unknown");
        var targetSerial = isRequest ? (item.targetSerial || "") : (item.playerSerial || item.targetSerial || "");
        var requester = isRequest ? (item.requesterName || "\u2014") : (item.source || "Detection");
        var reason = isRequest ? (item.reason || "") : (item.value || item.detail || "");
        var evidence = isRequest ? (item.evidence || "") : (item.detail || "");
        var status = String(item.status || (isRequest ? "pending" : "open")).toLowerCase();
        var buttons = [];
        if (isRequest && status === "pending" && st.canApprove) {
          buttons.push('<button type="button" class="btn ok-soft tiny" data-action="deskAction" data-verb="approve" data-kind="request" data-id="' + esc(item.id) + '">Approve</button>');
          buttons.push('<button type="button" class="btn danger-soft tiny" data-action="deskAction" data-verb="deny" data-kind="request" data-id="' + esc(item.id) + '">Deny</button>');
        }
        if (st.canAdmin) {
          buttons.push('<button type="button" class="btn ghost tiny" data-action="deskAction" data-verb="kick" data-kind="' + esc(item.kind || "request") + '" data-id="' + esc(item.id) + '">Kick</button>');
          if (!isRequest && status !== "banned") {
            buttons.push('<button type="button" class="btn danger-soft tiny" data-action="deskAction" data-verb="ban" data-kind="report" data-id="' + esc(item.id) + '">Ban</button>');
          }
        }
        var actionHtml = buttons.length ? buttons.join(" ") : '<span class="faint">\u2014</span>';
        html.push(
          "<tr>" +
            '<td><span class="cell-name">#' + esc(item.id) + " " + esc(targetName) + '</span><span class="cell-sub">' + esc(isRequest ? "request" : "report") + " \u2022 " + esc(shortSerial(targetSerial)) + "</span></td>" +
            "<td>" + esc(requester) + "</td>" +
            '<td class="dim">' + esc(reason || "\u2014") + (evidence ? '<span class="cell-sub">' + esc(evidence) + "</span>" : "") + "</td>" +
            "<td>" + statusPill(status) + "</td>" +
            '<td class="dim">' + esc(item.time || "\u2014") + "</td>" +
            '<td class="right"><div class="selected-actions" style="justify-content:flex-end">' + actionHtml + "</div></td>" +
          "</tr>"
        );
      }
      body.innerHTML = html.join("");
    }

    var logs = data.logs || [];
    var logsBox = $("desk-logs");
    if (!logs.length) {
      logsBox.innerHTML = '<div class="feed-empty">No activity logged yet.</div>';
    } else {
      var logHtml = [];
      for (var j = logs.length - 1; j >= 0; j--) {
        var line = String(logs[j] || "");
        var parts = line.split(" | ");
        if (parts.length >= 4) {
          logHtml.push(
            '<div class="event-item">' +
              '<div class="event-head"><span class="event-name">' + esc(parts[1]) + ' \u2022 ' + esc(parts[2]) + '</span><span class="event-time">' + esc(parts[0]) + "</span></div>" +
              '<div class="event-detail">' + esc(parts.slice(3).join(" | ")) + "</div>" +
            "</div>"
          );
        } else {
          logHtml.push('<div class="event-item"><div class="event-detail">' + esc(line) + "</div></div>");
        }
      }
      logsBox.innerHTML = '<div class="event-list">' + logHtml.join("") + "</div>";
    }

    var foot = $("desk-foot");
    if (foot) {
      foot.textContent = (st.level1Enabled ? "Level 1 active" : "Level 1 off") + " \u2022 " + (st.levels2And3Enabled ? "Levels 2-3 active" : "Levels 2-3 off") + (st.behaviorEnabled ? " \u2022 Behavior active" : "");
    }
  }

  function setDeskHint(text, cls) {
    var el = $("desk-form-status");
    if (!el) return;
    el.textContent = text || "";
    el.className = "hint" + (cls ? " " + cls : "");
  }

  function submitDeskRequest() {
    if (submitDeskRequest.busy) return;
    var target = $("desk-target").value.trim();
    var reason = $("desk-reason").value.trim();
    var evidence = $("desk-evidence").value.trim();
    if (!target) { setDeskHint("Enter the player name or serial to report.", "error"); return; }
    if (reason.length < 3) { setDeskHint("Please provide a short reason (at least 3 characters).", "error"); return; }
    submitDeskRequest.busy = true;
    $("desk-submit").disabled = true;
    setDeskHint("Submitting request\u2026", "");
    send("deskSubmit", { target: target, reason: reason, evidence: evidence });
    $("desk-target").value = "";
    $("desk-reason").value = "";
    $("desk-evidence").value = "";
    setTimeout(function () {
      submitDeskRequest.busy = false;
      $("desk-submit").disabled = false;
    }, 1600);
    setTimeout(function () {
      setDeskHint("Request sent. Updates will appear in the list.", "ok");
    }, 600);
  }

  /* ---------- Incoming messages ---------- */

  function handleMessage(msg) {
    // MTA's toJSON wraps the payload in an array: [ { ... } ]
    if (Array.isArray(msg)) msg = msg[0];
    if (!msg || typeof msg !== "object") return;
    var type = msg.type;
    if (type === "login") {
      showLogin(msg.message || "");
      return;
    }
    if (type === "console") {
      showConsole();
      return;
    }
    if (type === "snapshot") {
      if (!msg.snapshot) return;
      state.snapshot = msg.snapshot;
      ensureSelection();
      if (state.view !== "console") showConsole();
      else renderAll();
      var notice = String(msg.snapshot.notice || "");
      if (notice && notice !== state.lastNotice) {
        state.lastNotice = notice;
        toast(notice);
      }
      return;
    }
    if (type === "deskState") {
      state.deskState = msg.state || {};
      state.deskData = { items: (msg.data && msg.data.items) || [], logs: (msg.data && msg.data.logs) || [] };
      if (state.view !== "desk") setView("desk");
      renderDesk();
      return;
    }
    if (type === "deskData") {
      state.deskData = { items: (msg.data && msg.data.items) || [], logs: (msg.data && msg.data.logs) || [] };
      if (state.view === "desk") renderDesk();
      return;
    }
    if (type === "notice") {
      toast(msg.message || "");
      setDeskHint(msg.message || "", "ok");
      return;
    }
    if (type === "close") {
      setView("none");
      resetLoginBusy();
    }
  }

  /* ---------- Actions ---------- */

  function handleAction(action, el) {
    if (action === "login") { submitLogin(); return; }
    if (action === "cancelLogin") { send("cancelLogin", {}); return; }
    if (action === "close") { send("close", {}); return; }
    if (action === "refresh") {
      if (state.view === "desk") send("refresh", {});
      else send("refresh", {});
      return;
    }
    if (action === "select") {
      state.selectedSerial = el.getAttribute("data-serial") || "";
      setTab("players");
      return;
    }
    if (action === "acknowledge") {
      send("acknowledge", { serial: el.getAttribute("data-serial") || state.selectedSerial });
      return;
    }
    if (action === "banRequest") {
      var id = Number(el.getAttribute("data-id"));
      if (!id) return;
      el.disabled = true;
      send("banRequest", { id: id });
      return;
    }
    if (action === "askKick") { openModal("kick", { serial: el.getAttribute("data-serial") }); return; }
    if (action === "askBan") { openModal("ban", { serial: el.getAttribute("data-serial") }); return; }
    if (action === "askUnban") { openModal("unban", { id: el.getAttribute("data-id") }); return; }
    if (action === "banInfo") {
      state.selectedBan = el.getAttribute("data-id");
      renderModeration();
      var box = document.querySelector("#view-console .content");
      box.scrollTop = box.scrollHeight;
      return;
    }
    if (action === "addTrusted" || action === "removeTrusted") {
      var trustSerial = el.getAttribute("data-serial");
      if (!trustSerial) {
        trustSerial = $("adm-input").value.trim();
        if (trustSerial.length !== 32) { toast("Enter a 32-character serial."); return; }
        $("adm-input").value = "";
      }
      send(action, { serial: trustSerial });
      return;
    }
    if (action === "addReporter") {
      var addSerial = el.getAttribute("data-serial");
      if (el.getAttribute("data-selected")) {
        var sel = selectedPlayer();
        if (!sel) {
          var selHint = $("ov-rep-hint");
          if (selHint) { selHint.textContent = "No player selected."; selHint.className = "hint error"; }
          return;
        }
        send("addReporter", { serial: sel.serial });
        var selHint2 = $("ov-rep-hint");
        if (selHint2) { selHint2.textContent = "Request sent for " + (sel.name || sel.serial) + "."; selHint2.className = "hint ok"; }
        return;
      }
      if (addSerial) {
        send("addReporter", { serial: addSerial });
      } else {
        var input = $("ov-rep-input");
        var val = input ? input.value.trim() : "";
        if (!val) {
          var hint = $("ov-rep-hint");
          if (hint) { hint.textContent = "Enter a 32-character player serial."; hint.className = "hint error"; }
          return;
        }
        send("addReporter", { serial: val });
        if (input) input.value = "";
        var hint2 = $("ov-rep-hint");
        if (hint2) { hint2.textContent = "Request sent."; hint2.className = "hint ok"; }
      }
      return;
    }
    if (action === "removeReporter") {
      var remSerial = el.getAttribute("data-serial");
      if (el.getAttribute("data-selected")) {
        var sel2 = selectedPlayer();
        if (!sel2) return;
        remSerial = sel2.serial;
      }
      if (remSerial) send("removeReporter", { serial: remSerial });
      return;
    }
    if (action === "deskAction") {
      var verb = el.getAttribute("data-verb");
      var kind = el.getAttribute("data-kind");
      var itemId = el.getAttribute("data-id");
      if (!verb || !kind || !itemId) return;
      el.disabled = true;
      send("deskAction", { action: verb, kind: kind, id: Number(itemId) });
      return;
    }
    if (action === "deskSubmit") { submitDeskRequest(); return; }
  }

  function findActionElement(node) {
    while (node && node !== document) {
      if (node.getAttribute && node.getAttribute("data-action")) return node;
      node = node.parentNode;
    }
    return null;
  }

  /* ---------- Bindings ---------- */

  function bind() {
    document.addEventListener("click", function (ev) {
      var target = ev.target;
      var tabEl = null;
      var node = target;
      while (node && node !== document) {
        if (node.getAttribute && node.getAttribute("data-tab")) { tabEl = node; break; }
        node = node.parentNode;
      }
      if (tabEl) {
        setTab(tabEl.getAttribute("data-tab"));
        return;
      }
      var actionEl = findActionElement(target);
      if (!actionEl) return;
      ev.preventDefault();
      handleAction(actionEl.getAttribute("data-action"), actionEl);
    });

    $("login-submit").addEventListener("click", submitLogin);
    $("login-cancel").addEventListener("click", function () { send("cancelLogin", {}); });

    $("login-user").addEventListener("keydown", function (ev) {
      if (ev.key === "Enter") { ev.preventDefault(); $("login-pass").focus(); }
    });
    $("login-pass").addEventListener("keydown", function (ev) {
      if (ev.key === "Enter") { ev.preventDefault(); submitLogin(); }
    });

    $("ov-rep-input").addEventListener("keydown", function (ev) {
      if (ev.key === "Enter") {
        ev.preventDefault();
        var btn = document.querySelector('[data-action="addReporter"]:not([data-serial])');
        if (btn) handleAction("addReporter", btn);
      }
    });

    $("pl-search").addEventListener("input", function () {
      state.plSearch = $("pl-search").value || "";
      renderPlayersTab();
    });

    $("win-bar").addEventListener("mousedown", function (ev) {
      if (ev.button !== 0 || ev.target.tagName === "BUTTON") return;
      ev.preventDefault();
      send("dragStart", {});
    });
    $("m-ok").addEventListener("click", confirmModal);
    $("m-cancel").addEventListener("click", closeModal);
    $("resize-grip").addEventListener("mousedown", function (ev) {
      if (ev.button !== 0) return;
      ev.preventDefault();
      send("resizeStart", {});
    });
    Array.prototype.forEach.call(document.querySelectorAll(".win-size"), function (btn) {
      btn.addEventListener("click", function () { send("sizeStep", { dir: Number(btn.getAttribute("data-size")) }); });
    });
    $("win-close").addEventListener("click", function () { send("close", {}); });

    $("btn-signout").addEventListener("click", function () { send("close", {}); });

    $("desk-submit").addEventListener("click", submitDeskRequest);
  }

  window.AGCUI = { receive: handleMessage };

  document.addEventListener("DOMContentLoaded", function () {
    bind();
    setTab("overview");
    setView("loading");
    try { mta.triggerEvent("agcPanelReady"); } catch (err) {}
  });
})();
