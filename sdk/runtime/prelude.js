// Dynawall mod runtime (API v4). Runs inside JavaScriptCore, one context per mod instance.
// The host (ScriptedModHost.swift) feeds it state and draws the scene tree it returns.
// This file is embedded into the app by scripts/embed_sdk.py — edit it here, then re-run that script.
(function (G) {
  "use strict";
  var N = G.__native;

  // ---------- plumbing ----------
  var handlers = {}, filters = {}, logged = {}, loggedCount = 0, timers = {}, timerSeq = 1;
  var httpWait = {}, httpSeq = 1, busSubs = {}, store = {}, started = false, lastGood = "null";
  var compiled = null, providers = [], providerTried = "", localOffset = 0, override = null;
  var rawMedia = null, rawPosAt = 0, rawLyrics = null, lyricKey = "none";
  var rawApps = null, sysAt = 0, seriesMap = {};

  function str(a) {
    if (typeof a === "string") return a;
    if (a instanceof Error) return a.stack || a.message;
    try { return JSON.stringify(a); } catch (e) { return String(a); }
  }
  function log(level, args) {
    var p = []; for (var i = 0; i < args.length; i++) p.push(str(args[i]));
    N.log(level, p.join(" "));
  }
  function once(key, msg) {
    if (logged[key]) return;
    if (loggedCount++ > 200) { logged = {}; loggedCount = 0; }
    logged[key] = 1; N.log("error", msg);
  }
  G.console = {
    log: function () { log("info", arguments); }, info: function () { log("info", arguments); },
    warn: function () { log("warn", arguments); }, error: function () { log("error", arguments); },
    debug: function () { log("info", arguments); }
  };

  var dy = {
    apiVersion: 5, modID: "", permissions: [], options: {}, size: { width: 0, height: 0 },
    media: null, lyrics: null, lyricsState: "off", lyricPlaceholder: "", lyric: null,
    audio: null, system: {}, time: new Date(), paused: false, vars: {}
  };
  G.dy = dy;
  function has(p) { return dy.permissions.indexOf(p) >= 0; }

  // ---------- hooks ----------
  function on(name, fn) {
    if (typeof fn !== "function") return function () {};
    (handlers[name] = handlers[name] || []).push(fn);
    return function () { off(name, fn); };
  }
  function off(name, fn) {
    var l = handlers[name]; if (!l) return;
    var i = l.indexOf(fn); if (i >= 0) l.splice(i, 1);
  }
  function emit(name, data) {
    var l = handlers[name]; if (!l) return;
    l = l.slice();
    for (var i = 0; i < l.length; i++) {
      try { l[i](data); } catch (e) { once("h:" + name + ":" + e.message, "error in '" + name + "' handler: " + str(e)); }
    }
  }
  function filter(name, fn) {
    if (typeof fn !== "function") return function () {};
    (filters[name] = filters[name] || []).push(fn);
    return function () { var l = filters[name], i = l.indexOf(fn); if (i >= 0) l.splice(i, 1); };
  }
  function applyFilter(name, v, extra) {
    var l = filters[name]; if (!l) return v;
    for (var i = 0; i < l.length; i++) {
      try { var r = l[i](v, extra); if (r !== undefined) v = r; }
      catch (e) { once("f:" + name + ":" + e.message, "error in '" + name + "' filter: " + str(e)); }
    }
    return v;
  }
  dy.on = on; dy.off = off; dy.emit = emit; dy.filter = filter;
  dy.once = function (name, fn) { var o = on(name, function (d) { o(); fn(d); }); return o; };
  dy.set = function (k, v) { dy.vars[k] = v; };
  dy.requestRender = function () { N.requestRender(); };

  // ---------- helpers usable in scene expressions ----------
  var DAYS = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];
  var MONTHS = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];
  function p2(n) { n = Math.floor(Math.abs(n)); return n < 10 ? "0" + n : "" + n; }
  dy.pad2 = p2;
  dy.clamp = function (v, a, b) { return Math.min(b, Math.max(a, v)); };
  dy.lerp = function (a, b, t) { return a + (b - a) * t; };
  dy.map = function (v, a, b, c, d) { return b === a ? c : c + (d - c) * ((v - a) / (b - a)); };
  dy.fmtTime = function (sec) {
    sec = Math.max(0, Math.floor(+sec || 0));
    var h = Math.floor(sec / 3600), m = Math.floor((sec % 3600) / 60), s = sec % 60;
    return h > 0 ? h + ":" + p2(m) + ":" + p2(s) : m + ":" + p2(s);
  };
  dy.fmt = function (d, f) {
    d = d || dy.time; f = f == null ? "HH:mm" : String(f);
    return f.replace(/'[^']*'|yyyy|yy|MMMM|MMM|MM|M|dd|d|EEEE|EEE|HH|H|hh|h|mm|ss|a/g, function (t) {
      switch (t) {
        case "yyyy": return "" + d.getFullYear();
        case "yy": return p2(d.getFullYear() % 100);
        case "MMMM": return MONTHS[d.getMonth()];
        case "MMM": return MONTHS[d.getMonth()].slice(0, 3);
        case "MM": return p2(d.getMonth() + 1);
        case "M": return "" + (d.getMonth() + 1);
        case "dd": return p2(d.getDate());
        case "d": return "" + d.getDate();
        case "EEEE": return DAYS[d.getDay()];
        case "EEE": return DAYS[d.getDay()].slice(0, 3);
        case "HH": return p2(d.getHours());
        case "H": return "" + d.getHours();
        case "hh": return p2(d.getHours() % 12 || 12);
        case "h": return "" + (d.getHours() % 12 || 12);
        case "mm": return p2(d.getMinutes());
        case "ss": return p2(d.getSeconds());
        case "a": return d.getHours() < 12 ? "AM" : "PM";
        default: return t.slice(1, -1);
      }
    });
  };
  function hex2(n) { n = Math.round(Math.min(255, Math.max(0, n))); return (n < 16 ? "0" : "") + n.toString(16); }
  dy.rgba = function (r, g, b, a) { return "#" + hex2(r) + hex2(g) + hex2(b) + hex2((a == null ? 1 : a) * 255); };
  dy.hsl = function (h, s, l, a) {
    h = ((h % 360) + 360) % 360 / 360; s = Math.min(1, Math.max(0, s)); l = Math.min(1, Math.max(0, l));
    function f(p, q, t) { if (t < 0) t += 1; if (t > 1) t -= 1; if (t < 1 / 6) return p + (q - p) * 6 * t; if (t < 1 / 2) return q; if (t < 2 / 3) return p + (q - p) * (2 / 3 - t) * 6; return p; }
    var q = l < 0.5 ? l * (1 + s) : l + s - l * s, p = 2 * l - q;
    return dy.rgba(f(p, q, h + 1 / 3) * 255, f(p, q, h) * 255, f(p, q, h - 1 / 3) * 255, a);
  };
  dy.mix = function (a, b, t) {
    function parse(c) { c = String(c).replace("#", ""); if (c.length === 3) c = c[0] + c[0] + c[1] + c[1] + c[2] + c[2]; if (c.length === 6) c += "ff"; var v = parseInt(c, 16) >>> 0; return [(v >>> 24) & 255, (v >>> 16) & 255, (v >>> 8) & 255, v & 255]; }
    var x = parse(a), y = parse(b);
    return dy.rgba(x[0] + (y[0] - x[0]) * t, x[1] + (y[1] - x[1]) * t, x[2] + (y[2] - x[2]) * t, (x[3] + (y[3] - x[3]) * t) / 255);
  };

  // ---------- timers ----------
  G.setTimeout = function (fn, ms) { var id = timerSeq++; timers[id] = { fn: fn, repeat: false }; N.setTimer(id, +ms || 0, false); return id; };
  G.setInterval = function (fn, ms) { var id = timerSeq++; timers[id] = { fn: fn, repeat: true }; N.setTimer(id, +ms || 0, true); return id; };
  G.clearTimeout = G.clearInterval = function (id) { if (timers[id]) { delete timers[id]; N.clearTimer(id); } };
  G.__dyTimer = function (id) {
    var t = timers[id]; if (!t) return;
    if (!t.repeat) delete timers[id];
    try { t.fn(); } catch (e) { once("t:" + e.message, "error in timer: " + str(e)); }
  };

  // ---------- storage (per mod, survives restarts) ----------
  function save() { try { N.storageSave(JSON.stringify(store)); } catch (e) {} }
  dy.storage = {
    get: function (k, d) { return Object.prototype.hasOwnProperty.call(store, k) ? store[k] : d; },
    set: function (k, v) { store[k] = v; save(); },
    remove: function (k) { delete store[k]; save(); },
    all: function () { return JSON.parse(JSON.stringify(store)); },
    clear: function () { store = {}; save(); }
  };

  // ---------- network (needs "network") ----------
  function request(method, url, opts) {
    opts = opts || {};
    return new Promise(function (resolve, reject) {
      var id = httpSeq++;
      httpWait[id] = { resolve: resolve, reject: reject };
      var body = opts.body == null ? "" : (typeof opts.body === "string" ? opts.body : JSON.stringify(opts.body));
      N.http(id, String(url), method, JSON.stringify(opts.headers || {}), body);
    });
  }
  dy.http = {
    request: request,
    get: function (url, opts) { return request("GET", url, opts); },
    post: function (url, body, opts) { opts = opts || {}; opts.body = body; return request("POST", url, opts); }
  };
  G.__dyHttp = function (id, status, text) {
    var w = httpWait[id]; if (!w) return;
    delete httpWait[id];
    if (!status) { w.reject(new Error(text)); return; }
    w.resolve({ ok: status >= 200 && status < 300, status: status, text: text, json: function () { return JSON.parse(text); } });
  };

  // ---------- player (needs "media.control") ----------
  function player(cmd) {
    return function (arg) {
      if (!has("media.control")) { once("perm:player", "dy.player needs the 'media.control' permission in manifest.json"); return false; }
      return !!N.player(cmd, arg === undefined ? NaN : +arg);
    };
  }
  dy.player = { toggle: player("toggle"), play: player("play"), pause: player("pause"), next: player("next"), previous: player("previous"), seek: player("seek") };

  // ---------- message bus (needs "bus") ----------
  dy.bus = {
    publish: function (topic, data) {
      if (!has("bus")) { once("perm:bus", "dy.bus needs the 'bus' permission in manifest.json"); return false; }
      var s = JSON.stringify(data === undefined ? null : data);
      if (s.length > 65536) { once("bus:size", "dy.bus.publish: message is bigger than 64 KB"); return false; }
      N.busPublish(String(topic), s); return true;
    },
    subscribe: function (topic, fn) {
      if (!has("bus")) { once("perm:bus", "dy.bus needs the 'bus' permission in manifest.json"); return function () {}; }
      topic = String(topic);
      (busSubs[topic] = busSubs[topic] || []).push(fn);
      return function () { var l = busSubs[topic], i = l ? l.indexOf(fn) : -1; if (i >= 0) l.splice(i, 1); };
    }
  };
  G.__dyBus = function (topic, json, from) {
    var data; try { data = JSON.parse(json); } catch (e) { return; }
    var info = { topic: topic, from: from }, lists = [busSubs[topic], busSubs["*"]];
    for (var k = 0; k < lists.length; k++) {
      var l = lists[k]; if (!l) continue; l = l.slice();
      for (var i = 0; i < l.length; i++) { try { l[i](data, info); } catch (e) { once("b:" + e.message, "error in bus handler: " + str(e)); } }
    }
  };

  // ---------- media ----------
  function posAt(m, now) {
    if (!m) return 0;
    var p = m.position || 0;
    if (m.playing) p += Math.max(0, (now - (m.stamp || now)) / 1000) * (m.rate || 1);
    if (m.duration > 0) p = Math.min(m.duration, p);
    return Math.max(0, p);
  }
  function setMedia(m) {
    var prev = rawMedia, now = Date.now();
    rawMedia = m;
    var changedTrack = (prev ? prev.trackID : null) !== (m ? m.trackID : null);
    var changedPlay = !!(prev && prev.playing) !== !!(m && m.playing);
    rebuildMedia();
    if (started) {
      if (changedTrack) { providerTried = ""; emit("track", dy.media); }
      if (changedPlay && m) emit(m.playing ? "play" : "pause", dy.media);
      if (!changedTrack && prev && m) {
        var a = posAt(prev, now), b = posAt(m, now);
        if (Math.abs(a - b) > 1.0) emit("seek", { from: a, to: b, media: dy.media });
      }
      emit("media", dy.media);
    }
  }
  function rebuildMedia() {
    if (!rawMedia) { dy.media = null; return; }
    var o = {}, k; for (k in rawMedia) o[k] = rawMedia[k];
    var p = applyFilter("position", posAt(rawMedia, Date.now()) + localOffset, o);
    if (o.duration > 0) p = Math.min(o.duration, Math.max(0, p));
    o.position = p; o.progress = o.duration > 0 ? p / o.duration : 0;
    if (override) for (k in override) o[k] = override[k];
    dy.media = applyFilter("media", o);
  }

  // ---------- lyrics ----------
  var PH = { searching: "Searching lyrics…", none: "No lyrics found", instrumental: "♪ Instrumental ♪", plain: "These lyrics have no timing", ad: "Ad", idle: "♪", found: "♪", off: "" };
  function parseLRC(text) {
    var out = [], off = 0;
    String(text).split(/\r?\n/).forEach(function (raw) {
      var line = raw.trim(); if (!line) return;
      var om = /^\[offset:\s*([+-]?\d+)\]$/i.exec(line);
      if (om) { off = parseInt(om[1], 10) / 1000; return; }
      var times = [], re = /\[(\d+):(\d{1,2})(?:[.:](\d{1,3}))?\]/g, m, last = 0;
      while ((m = re.exec(line)) !== null) {
        var frac = m[3] ? parseInt(m[3], 10) / Math.pow(10, m[3].length) : 0;
        times.push(parseInt(m[1], 10) * 60 + parseInt(m[2], 10) + frac); last = re.lastIndex;
      }
      if (!times.length) return;
      var txt = line.slice(last).replace(/<\d+:\d+(?:[.:]\d+)?>/g, "").trim();
      times.forEach(function (t) { out.push({ t: Math.max(0, t - off), text: txt }); });
    });
    out.sort(function (a, b) { return a.t - b.t; });
    return out;
  }
  function normLyrics(x, source) {
    var o = { trackID: dy.media ? dy.media.trackID : "", synced: false, instrumental: false, lines: [], plain: "", source: source || "mod", duration: 0, offset: dy.lyrics ? dy.lyrics.offset || 0 : 0 };
    if (typeof x === "string") { var l = parseLRC(x); if (l.length) { o.lines = l; o.synced = true; } o.plain = l.length ? l.map(function (z) { return z.text; }).join("\n") : x; }
    else if (Array.isArray(x)) { o.lines = x.map(function (z) { return { t: +z.t || 0, text: String(z.text || "") }; }); o.synced = o.lines.length > 0; o.plain = o.lines.map(function (z) { return z.text; }).join("\n"); }
    else if (x && typeof x === "object") { for (var k in x) o[k] = x[k]; if (o.lines && o.lines.length && x.synced === undefined) o.synced = true; }
    return o;
  }
  function provide(x, opts) {
    var o = normLyrics(x, opts && opts.source);
    rawLyrics = o; dy.lyrics = applyFilter("lyrics", o, dy.media); emit("lyrics", dy.lyrics);
    if (has("lyrics.write")) { try { N.lyricsProvide(JSON.stringify(o)); } catch (e) {} }
  }
  function lineAt(t) {
    var L = dy.lyrics; if (!L || !L.synced || !L.lines.length) return { index: -1, t: 0, text: "" };
    var lo = 0, hi = L.lines.length - 1, idx = -1;
    while (lo <= hi) { var mid = (lo + hi) >> 1; if (L.lines[mid].t <= t) { idx = mid; lo = mid + 1; } else hi = mid - 1; }
    return idx < 0 ? { index: -1, t: 0, text: "" } : { index: idx, t: L.lines[idx].t, text: L.lines[idx].text };
  }
  function updateLyric() {
    var L = dy.lyrics, m = dy.media, out = null;
    if (L && m && L.synced && L.lines.length) {
      var p = m.position + (L.offset || 0), lo = 0, hi = L.lines.length - 1, idx = -1;
      while (lo <= hi) { var mid = (lo + hi) >> 1; if (L.lines[mid].t <= p) { idx = mid; lo = mid + 1; } else hi = mid - 1; }
      var cur = idx >= 0 ? L.lines[idx] : null, nxt = L.lines[idx + 1] || null;
      var start = cur ? cur.t : 0, end = nxt ? nxt.t : (m.duration || start + 5);
      out = { synced: true, index: idx, text: cur ? cur.text : "", prev: idx > 0 ? L.lines[idx - 1].text : "", next: nxt ? nxt.text : "",
              start: start, end: end, progress: cur ? Math.min(1, Math.max(0, (p - start) / Math.max(0.001, end - start))) : 0 };
    } else if (L) {
      out = { synced: false, index: -1, text: "", prev: "", next: "", start: 0, end: 0, progress: 0 };
    }
    if (out) out = applyFilter("lyric", out, m);
    var key = m && out ? m.trackID + ":" + out.index : "none";
    dy.lyric = out;
    if (key !== lyricKey) { lyricKey = key; if (started) emit("line", out); }
  }
  function tryProviders() {
    var m = dy.media;
    if (!m || !providers.length || providerTried === m.trackID) return;
    providerTried = m.trackID;
    var snap = m, i = 0;
    (function next() {
      if (i >= providers.length) return;
      var p = providers[i++];
      Promise.resolve().then(function () { return p.fn(snap); }).then(function (r) {
        if (!dy.media || dy.media.trackID !== snap.trackID) return;
        if (r) provide(r, { source: p.name }); else next();
      }).catch(function (e) { once("p:" + p.name, "lyrics provider '" + p.name + "' failed: " + str(e)); next(); });
    })();
  }
  var lyricsPort = {
    get: function () { return dy.lyrics; }, current: function () { return dy.lyric; },
    getOffset: function () { return dy.lyrics ? dy.lyrics.offset || 0 : 0; },
    lineAt: lineAt, parseLRC: parseLRC, onChange: function (fn) { return on("lyrics", fn); }, onLine: function (fn) { return on("line", fn); },
    provide: provide,
    setOffset: function (s) { if (!has("lyrics.write")) { once("perm:lyrics", "ports.lyrics.setOffset needs the 'lyrics.write' permission"); return; } N.lyricsOffset(+s || 0); },
    clear: function () { rawLyrics = null; dy.lyrics = null; if (has("lyrics.write")) N.lyricsClear(); },
    retry: function () { if (has("lyrics.write")) N.lyricsRetry(); },
    registerProvider: function (name, fn) { providers.push({ name: String(name), fn: fn }); }
  };
  Object.defineProperty(lyricsPort, "state", { get: function () { return dy.lyricsState; } });
  dy.ports = {
    media: {
      get: function () { return dy.media; }, onChange: function (fn) { return on("media", fn); },
      setLocalOffset: function (s) { localOffset = +s || 0; },
      override: function (o) { override = o || null; }, player: dy.player
    },
    lyrics: lyricsPort, bus: dy.bus
  };


  // ---------- materials (API 5): high-level liquid-glass helpers ----------
  // Builds a scene node envelope. Does not expose GPU resources.
  // Usage: dy.materials.create({ preset: "crystal", refraction: 0.75 })
  //        or embed as a child container: { type: "material", material: {...}, children: [...] }
  var MATERIAL_PRESETS = {
    frosted:    { preset: "frosted",    optics: { ior: 1.52, refraction: 0.15, dispersion: 0,    fresnel: 0.35, thickness: 0.55 }, surface: { roughness: 0.72, radius: 24 } },
    bright:     { preset: "bright",     optics: { ior: 1.50, refraction: 0.28, dispersion: 0,    fresnel: 0.55, thickness: 0.45 }, surface: { roughness: 0.40, radius: 26 } },
    liquid:     { preset: "liquid",     optics: { ior: 1.40, refraction: 0.70, dispersion: 0,    fresnel: 0.90, thickness: 0.90 }, surface: { roughness: 0.12, radius: 34 }, animation: { enabled: true, speed: 0.45, fluidIntensity: 0.25 } },
    crystal:    { preset: "crystal",    optics: { ior: 1.55, refraction: 0.85, dispersion: 0.12, fresnel: 0.95, thickness: 0.85 }, surface: { roughness: 0.06, radius: 22 } },
    water:      { preset: "water",      optics: { ior: 1.333,refraction: 0.75, dispersion: 0,    fresnel: 0.80, thickness: 1.00 }, surface: { roughness: 0.08, radius: 30 }, animation: { enabled: true, speed: 0.6, fluidIntensity: 0.55 }, lighting: { caustics: true, edgeLight: 0.7 } },
    prismatic:  { preset: "prismatic",  optics: { ior: 1.62, refraction: 0.90, dispersion: 0.35, fresnel: 1.00, thickness: 0.70 }, surface: { roughness: 0.05, radius: 20 } },
    smoked:     { preset: "smoked",     optics: { ior: 1.50, refraction: 0.20, dispersion: 0,    fresnel: 0.40, thickness: 0.90 }, surface: { roughness: 0.45, radius: 26 } },
    iridescent: { preset: "iridescent", optics: { ior: 1.48, refraction: 0.55, dispersion: 0.08, fresnel: 0.90, thickness: 0.60 }, surface: { roughness: 0.10, radius: 28 }, lighting: { edgeLight: 0.9 } }
  };
  function deepMerge(a, b) {
    if (!b) return a;
    var o = {};
    for (var k in a) o[k] = a[k];
    for (var k in b) {
      if (b[k] && typeof b[k] === "object" && !Array.isArray(b[k]) && a[k] && typeof a[k] === "object")
        o[k] = deepMerge(a[k], b[k]);
      else if (b[k] !== undefined) o[k] = b[k];
    }
    return o;
  }
  dy.materials = {
    presets: function () { return Object.keys(MATERIAL_PRESETS); },
    /** Build a material description object (for node.glass or type:"material"). */
    create: function (opts) {
      opts = opts || {};
      var base = MATERIAL_PRESETS[opts.preset || "liquid"] || MATERIAL_PRESETS.liquid;
      var mat = {
        type: "liquidGlass",
        preset: opts.preset || base.preset || "liquid",
        optics: deepMerge(base.optics || {}, opts.optics || {}),
        surface: deepMerge(base.surface || {}, opts.surface || {}),
        lighting: deepMerge(base.lighting || {}, opts.lighting || {}),
        animation: deepMerge(base.animation || {}, opts.animation || {})
      };
      // Flat convenience overrides
      if (opts.ior != null) mat.optics.ior = opts.ior;
      if (opts.refraction != null) mat.optics.refraction = opts.refraction;
      if (opts.dispersion != null) mat.optics.dispersion = opts.dispersion;
      if (opts.fresnel != null) mat.optics.fresnel = opts.fresnel;
      if (opts.thickness != null) mat.optics.thickness = opts.thickness;
      if (opts.roughness != null) mat.surface.roughness = opts.roughness;
      if (opts.radius != null) mat.surface.radius = opts.radius;
      if (opts.fluidIntensity != null) {
        mat.animation = mat.animation || {};
        mat.animation.enabled = true;
        mat.animation.fluidIntensity = opts.fluidIntensity;
      }
      if (opts.speed != null) {
        mat.animation = mat.animation || {};
        mat.animation.speed = opts.speed;
      }
      if (opts.caustics != null) {
        mat.lighting = mat.lighting || {};
        mat.lighting.caustics = !!opts.caustics;
      }
      return mat;
    },
    /** Wrap children in a material container node for dy.render(). */
    container: function (opts, children) {
      return {
        type: "material",
        material: dy.materials.create(opts),
        children: Array.isArray(children) ? children : (children ? [children] : [])
      };
    }
  };

  // ---------- series: rolling history for realtime graphs ----------
  // dy.series("cpu", {size: 120, interval: 1000}) -> a ring buffer. Push samples, hand .values() to a "graph" node.
  // .phase() (0..1) is how far we are into the current sample interval: give it to the graph's "phase" so the line
  // slides smoothly between samples instead of jumping once per sample.
  function Series(name, size, interval) {
    this.name = name; this.size = size; this.interval = interval; this.data = []; this.at = 0;
  }
  Series.prototype.push = function (v) {
    v = +v; if (!isFinite(v)) v = 0;
    this.data.push(v); if (this.data.length > this.size) this.data.splice(0, this.data.length - this.size);
    this.at = Date.now(); return this;
  };
  Series.prototype.values = function () { return this.data.slice(); };
  Series.prototype.padded = function () {   // always `size` values, older slots filled with the first sample
    var d = this.data, out = [], fill = d.length ? d[0] : 0;
    for (var i = d.length; i < this.size; i++) out.push(fill);
    return out.concat(d);
  };
  Series.prototype.last = function () { return this.data.length ? this.data[this.data.length - 1] : 0; };
  Series.prototype.min = function () { return this.data.length ? Math.min.apply(null, this.data) : 0; };
  Series.prototype.max = function () { return this.data.length ? Math.max.apply(null, this.data) : 0; };
  Series.prototype.avg = function () { var n = this.data.length, t = 0; for (var i = 0; i < n; i++) t += this.data[i]; return n ? t / n : 0; };
  Series.prototype.clear = function () { this.data = []; this.at = 0; return this; };
  Series.prototype.phase = function () {
    if (!this.at || !(this.interval > 0)) return 0;
    return Math.min(1, Math.max(0, (Date.now() - this.at) / this.interval));
  };
  Series.prototype.seed = function (arr, at) {
    this.data = (arr || []).map(function (v) { v = +v; return isFinite(v) ? v : 0; }).slice(-this.size);
    this.at = at || Date.now(); return this;
  };
  dy.series = function (name, opts) {
    name = String(name); opts = opts || {};
    var size = Math.max(2, Math.min(1000, Math.floor(opts.size || 120))), interval = +opts.interval || 1000;
    var s = seriesMap[name];
    if (!s) { s = seriesMap[name] = new Series(name, size, interval); }
    else { s.size = size; s.interval = interval; if (s.data.length > size) s.data.splice(0, s.data.length - size); }
    return s;
  };
  dy.series.has = function (name) { return !!seriesMap[String(name)]; };
  dy.series.drop = function (name) { delete seriesMap[String(name)]; };
  /** One-call helper: sample `fn()` into a series every `ms` (default 1000) and return the series. */
  dy.series.sample = function (name, fn, ms, opts) {
    opts = opts || {}; ms = Math.max(50, +ms || 1000); opts.interval = ms;
    var s = dy.series(name, opts);
    G.setInterval(function () { var v; try { v = fn(); } catch (e) { once("sample:" + name, "series sample '" + name + "' failed: " + str(e)); return; } if (v != null) s.push(v); }, ms);
    return s;
  };

  // ---------- system history (the app keeps the last minutes, so graphs are full the moment a mod starts) ----------
  // dy.system.history = {cpu: [...], memory: [...], battery: [...]} (oldest first, one value per second);
  // dy.system.historyPhase = 0..1 progress to the next sample (feed it to a graph's "phase").
  Object.defineProperty(dy, "systemPhase", {
    get: function () { return sysAt ? Math.min(1, Math.max(0, (Date.now() - sysAt) / 1000)) : 0; }
  });

  // ---------- apps: basic info about any app (needs "apps"; open / hide need "apps.control") ----------
  var APP_ALIASES = {
    whatsapp: "net.whatsapp.WhatsApp", discord: "com.hnc.Discord", spotify: "com.spotify.client", telegram: "ru.keepcoder.Telegram",
    slack: "com.tinyspeck.slackmacgap", signal: "org.whispersystems.signal-desktop", messages: "com.apple.MobileSMS", mail: "com.apple.mail",
    music: "com.apple.Music", safari: "com.apple.Safari", chrome: "com.google.Chrome", firefox: "org.mozilla.firefox", brave: "com.brave.Browser",
    arc: "company.thebrowser.Browser", edge: "com.microsoft.edgemac", teams: "com.microsoft.teams2", zoom: "us.zoom.xos", notion: "notion.id",
    obsidian: "md.obsidian", vscode: "com.microsoft.VSCode", xcode: "com.apple.dt.Xcode", terminal: "com.apple.Terminal", finder: "com.apple.finder",
    calendar: "com.apple.iCal", notes: "com.apple.Notes", facetime: "com.apple.FaceTime", steam: "com.valvesoftware.steam", twitter: "com.twitter.twitter-mac",
    x: "com.twitter.twitter-mac", messenger: "com.facebook.archon", instagram: "com.burbn.instagram", line: "jp.naver.line.mac", wechat: "com.tencent.xinWeChat"
  };
  function appKey(q) {
    q = String(q == null ? "" : q).trim(); var low = q.toLowerCase();
    return APP_ALIASES[low] || q;
  }
  function blankApp(q) {
    var id = appKey(q);
    return { id: id, name: String(q || ""), installed: false, running: false, active: false, hidden: false, badge: null, unread: 0, icon: "@app:" + id, nowPlaying: null, details: null, known: false };
  }
  function findApp(q) {
    var id = appKey(q), low = String(q == null ? "" : q).toLowerCase(), list = rawApps ? rawApps.list : [];
    var hit = null;
    for (var i = 0; i < list.length; i++) {
      if (list[i].id === id) { hit = list[i]; break; }
      if (!hit && String(list[i].name).toLowerCase() === low) hit = list[i];
    }
    if (!hit) return blankApp(q);
    var o = {}; for (var k in hit) o[k] = hit[k];
    o.icon = "@app:" + o.id; o.known = true;
    if (o.badge === undefined) o.badge = null;
    if (o.details === undefined) o.details = null;
    var b = o.badge, n = parseInt(b, 10);
    o.unread = isFinite(n) && n > 0 ? n : (b ? 1 : 0);
    var m = dy.media;
    o.nowPlaying = m && (m.app === o.name || (m.bundle && m.bundle === o.id)) ? m : null;
    return o;
  }
  function needApps(fn, fallback) {
    return function () {
      if (!has("apps")) { once("perm:apps", "dy.apps needs the 'apps' permission in manifest.json"); return typeof fallback === "function" ? fallback.apply(null, arguments) : fallback; }
      return fn.apply(null, arguments);
    };
  }
  function appCmd(cmd) {
    return function (q) {
      if (!has("apps.control")) { once("perm:apps.control", "dy.apps." + cmd + " needs the 'apps.control' permission in manifest.json"); return false; }
      return !!N.appControl(cmd, appKey(q));
    };
  }
  dy.apps = {
    /** Everything Dynawall knows about one app. Always returns an object (installed:false when unknown). `q`: bundle id, name or a short name like "discord". */
    get: needApps(findApp, blankApp),
    /** Running apps, plus the well-known apps that are installed (dy.apps.known). */
    list: needApps(function () { return rawApps ? rawApps.list.map(function (a) { return findApp(a.id); }) : []; }, []),
    running: needApps(function () { return (rawApps ? rawApps.list : []).filter(function (a) { return a.running; }).map(function (a) { return findApp(a.id); }); }, []),
    /** The app in front right now, or null. */
    get active() { return has("apps") && rawApps && rawApps.active ? findApp(rawApps.active) : null; },
    /** true when macOS Accessibility is allowed, so Dock badges (unread counts) can be read. */
    get badgeAccess() { return !!(rawApps && rawApps.badgeAccess); },
    /** Short names accepted by get(): {discord: "com.hnc.Discord", ...} */
    known: function () { var o = {}; for (var k in APP_ALIASES) o[k] = APP_ALIASES[k]; return o; },
    onChange: function (fn) { return on("apps", fn); },
    open: appCmd("open"), hide: appCmd("hide")
  };

  // ---------- scene compiler: "=expression" strings, "when", "for" ----------
  var exprCache = {};
  function exprFn(src) {
    if (exprCache[src]) return exprCache[src];
    var fn;
    try { fn = new Function("dy", "scope", "with(dy){with(scope){return (" + src + "\n);}}"); }
    catch (e) { once("syn:" + src, "scene expression has a syntax error: =" + src + "  (" + e.message + ")"); fn = null; }
    var f = function (sc) {
      if (!fn) return undefined;
      try { return fn(dy, sc); }
      catch (e) { once("expr:" + src + e.message, "scene expression failed: =" + src + "  (" + e.message + ")"); return undefined; }
    };
    exprCache[src] = f; return f;
  }
  function constFn(v) { return function () { return v; }; }
  function compileValue(v) {
    if (typeof v === "string") return v.charAt(0) === "=" ? exprFn(v.slice(1)) : constFn(v);
    if (Array.isArray(v)) { var fs = v.map(compileValue); return function (sc) { var o = []; for (var i = 0; i < fs.length; i++) o.push(fs[i](sc)); return o; }; }
    if (v && typeof v === "object") {
      var keys = Object.keys(v), vf = keys.map(function (k) { return compileValue(v[k]); });
      return function (sc) { var o = {}; for (var i = 0; i < keys.length; i++) { var r = vf[i](sc); if (r !== undefined) o[keys[i]] = r; } return o; };
    }
    return constFn(v);
  }
  function compileNode(n) {
    if (n.type === "for") {
      var inF = compileValue(n["in"]), as = n.as || "item", idx = n.index || "i", body = (n.children || []).map(compileNode);
      return function (sc, out) {
        var arr = inF(sc);
        if (typeof arr === "number") { var c = Math.max(0, Math.min(512, Math.floor(arr))); arr = []; for (var q = 0; q < c; q++) arr.push(q); }
        if (!arr || !arr.length) return;
        for (var i = 0; i < arr.length && i < 512; i++) {
          var s2 = Object.create(sc); s2[as] = arr[i]; s2[idx] = i;
          for (var b = 0; b < body.length; b++) body[b](s2, out);
        }
      };
    }
    var whenF = n.when !== undefined ? compileValue(n.when) : null;
    var kids = n.children ? n.children.map(compileNode) : null;
    var rest = {}; for (var k in n) if (k !== "children" && k !== "when") rest[k] = n[k];
    var restF = compileValue(rest);
    return function (sc, out) {
      if (whenF && !whenF(sc)) return;
      var o = restF(sc);
      if (kids) { o.children = []; for (var i = 0; i < kids.length; i++) kids[i](sc, o.children); }
      out.push(o);
    };
  }
  G.__dyLoadScene = function (json) {
    try { var f = compileNode(JSON.parse(json)); compiled = function () { var out = []; f({}, out); return out[0] || null; }; }
    catch (e) { once("scene", "scene.json could not be loaded: " + str(e)); }
  };
  // A tree built in dy.render may use "when" like scene.json does: nodes whose "when" is falsy are dropped.
  function prune(n) {
    if (!n || typeof n !== "object") return n;
    if (Array.isArray(n.children)) {
      var out = [];
      for (var i = 0; i < n.children.length; i++) {
        var c = n.children[i];
        if (c && typeof c === "object" && "when" in c && !c.when) continue;
        out.push(prune(c));
      }
      n.children = out;
    }
    if ("when" in n) delete n.when;
    return n;
  }
  G.__dyNoop = function () {};
  G.__dyInit = function (json) {
    var s = JSON.parse(json);
    dy.modID = s.modID; dy.permissions = s.permissions || [];
    store = s.storage || {};
  };

  // ---------- the one entry point the host calls ----------
  function applyStatic(s) {
    if (s.options) {
      var changed = JSON.stringify(s.options) !== JSON.stringify(dy.options);
      dy.options = s.options; if (changed && started) emit("options", dy.options);
    }
    if (s.size) dy.size = s.size;
    if (s.system) { dy.system = s.system; sysAt = Date.now(); if (started) emit("system", dy.system); }
    if ("apps" in s) { rawApps = s.apps; if (started && has("apps")) emit("apps", dy.apps.list()); }
    if (s.paused !== undefined) { var was = dy.paused; dy.paused = !!s.paused; if (started && was !== dy.paused) emit("paused", dy.paused); }
    if ("media" in s) setMedia(s.media);
    if ("lyrics" in s) { rawLyrics = s.lyrics; dy.lyrics = rawLyrics ? applyFilter("lyrics", rawLyrics, dy.media) : null; if (started) emit("lyrics", dy.lyrics); }
    if ("lyricsState" in s) {
      dy.lyricsState = s.lyricsState; dy.lyricPlaceholder = PH[s.lyricsState] || "♪";
      if (started) emit("lyricsState", s.lyricsState);
      if (s.lyricsState === "none") tryProviders();
    }
  }
  G.__dyStep = function (sJSON, tJSON) {
    try {
      if (sJSON) applyStatic(JSON.parse(sJSON));
      var t = tJSON ? JSON.parse(tJSON) : null;
      dy.time = new Date(t && t.now ? t.now : Date.now());
      if (t) dy.audio = t.audio || null;
      rebuildMedia(); updateLyric();
      if (!started) { started = true; emit("ready"); }
      if (t) emit("tick", { media: dy.media, lyric: dy.lyric, time: dy.time });
      var tree = typeof dy.render === "function" ? dy.render(dy) : (compiled ? compiled() : null);
      if (tree && typeof dy.render === "function") tree = ("when" in tree && !tree.when) ? null : prune(tree);
      var s = JSON.stringify(tree === undefined ? null : tree);
      lastGood = s; return s;
    } catch (e) { once("step:" + (e && e.message), "error: " + str(e)); return lastGood; }
  };
})(this);
