// Runs the runtime prelude in Node's vm with a fake __native, the same way JavaScriptCore will host it.
// Usage: node sdk/tests/runtime.test.js
const vm = require("vm"), fs = require("fs"), path = require("path"), assert = require("assert");
const src = fs.readFileSync(path.join(__dirname, "../runtime/prelude.js"), "utf8");

function host(perms) {
  const calls = [], logs = [];
  const native = {
    log: (l, m) => logs.push([l, m]), requestRender() {}, setTimer: (...a) => calls.push(["setTimer", ...a]),
    clearTimer() {}, storageSave: j => calls.push(["storage", j]), http: (...a) => calls.push(["http", ...a]),
    player: (c, a) => { calls.push(["player", c, a]); return true; }, busPublish: (t, j) => calls.push(["bus", t, j]),
    lyricsProvide: j => calls.push(["lyricsProvide", j]), lyricsOffset() {}, lyricsClear() {}, lyricsRetry() {}
  };
  const ctx = vm.createContext({ __native: native, Promise, Date, JSON, Math, Object, Array, String, Error });
  vm.runInContext(src, ctx, { filename: "prelude.js" });
  vm.runInContext(`__dyInit(${JSON.stringify(JSON.stringify({ modID: "t.mod", permissions: perms || [], storage: { a: 1 } }))})`, ctx);
  const step = (s, t) => ctx.__dyStep(s ? JSON.stringify(s) : null, t ? JSON.stringify(t) : null);
  return { ctx, calls, logs, step, run: c => vm.runInContext(c, ctx) };
}

// 1. declarative scene: expressions, when, for, null-safety
{
  const h = host([]);
  h.ctx.__dyLoadScene(JSON.stringify({ type: "vstack", spacing: 4, children: [
    { type: "text", text: "=media?.title ?? 'Nothing playing'", size: "=options.size * 2" },
    { type: "text", text: "=fmtTime(media.position)", when: "=media" },
    { type: "stack", dir: "h", children: [{ type: "for", in: 3, children: [{ type: "shape", w: "=10 + i * 5" }] }] },
    { type: "for", in: "=audio ? audio.bands.slice(0,2) : []", as: "b", children: [{ type: "text", text: "=b" }] }
  ] }));
  let out = JSON.parse(h.step({ options: { size: 10 }, size: { width: 100, height: 50 }, media: null, lyricsState: "off" }, { now: 1000 }));
  assert.strictEqual(out.children[0].text, "Nothing playing");
  assert.strictEqual(out.children[0].size, 20);
  assert.strictEqual(out.children.length, 2, "when:false drops the node, empty for drops its children");
  assert.deepStrictEqual(out.children[1].children.map(c => c.w), [10, 15, 20]);
  const now = Date.now();
  out = JSON.parse(h.step({ media: { title: "Song", artist: "A", playing: true, position: 10, stamp: now, rate: 1, duration: 200, trackID: "x" } }, { now, audio: { bands: [0.5, 0.25, 0.1] } }));
  assert.strictEqual(out.children[0].text, "Song");
  assert.strictEqual(out.children[1].text, "0:10");
  assert.deepStrictEqual(out.children.slice(3).map(c => c.text), [0.5, 0.25]);
  assert.deepStrictEqual(h.logs.filter(l => l[0] === "error"), [], "no errors expected");
}

// 2. script render + hooks + lyrics
{
  const h = host(["media.control", "bus"]);
  h.run(`
    var seen = [];
    dy.on("track", function (m) { seen.push("track:" + m.title); });
    dy.on("line", function (l) { seen.push("line:" + (l ? l.text : "null")); });
    dy.render = function (d) { return { type: "text", text: d.lyric ? d.lyric.text : d.lyricPlaceholder }; };
    var lrc = dy.ports.lyrics.parseLRC("[00:01.00]one\\n[00:02.50] two\\n[00:04.00][00:06.00]three");
  `);
  assert.deepStrictEqual(JSON.parse(h.run("JSON.stringify(lrc)")).map(l => l.t), [1, 2.5, 4, 6]);
  const stamp = Date.now();
  const media = { title: "S", playing: true, position: 2, stamp, rate: 1, duration: 100, trackID: "t1" };
  h.step({ media: null, lyricsState: "searching" }, { now: stamp });          // starts (ready)
  let out = JSON.parse(h.step({ media, lyricsState: "found", lyrics: { trackID: "t1", synced: true, offset: 0, lines: [{ t: 1, text: "one" }, { t: 2.5, text: "two" }, { t: 4, text: "three" }] } }, { now: stamp }));
  assert.strictEqual(out.text, "one");  // position 2 -> line 'one'
  out = JSON.parse(h.step({ media: { ...media, position: 3, stamp } }, { now: stamp }));
  assert.strictEqual(out.text, "two");
  const seen = JSON.parse(h.run("JSON.stringify(seen)"));
  assert.ok(seen.includes("track:S") && seen.includes("line:one") && seen.includes("line:two"), JSON.stringify(seen));
  h.run("dy.player.next(); dy.player.seek(42); dy.bus.publish('x', {a: 1});");
  assert.deepStrictEqual(h.calls.filter(c => c[0] === "player").map(c => c.slice(1)), [["next", NaN], ["seek", 42]]);
  assert.ok(h.calls.some(c => c[0] === "bus" && c[1] === "x" && c[2] === '{"a":1}'));
}

// 3. permissions are enforced, errors are contained
{
  const h = host([]);
  assert.strictEqual(h.run("dy.player.next()"), false);
  assert.strictEqual(h.run("dy.bus.publish('x', 1)"), false);
  assert.ok(h.logs.some(l => /media\.control/.test(l[1])) && h.logs.some(l => /'bus'/.test(l[1])));
  h.run("dy.render = function(){ throw new Error('boom'); }");
  assert.strictEqual(h.step({ size: { width: 1, height: 1 } }, { now: 1 }), "null");  // last good tree, none yet
  assert.ok(h.logs.some(l => /boom/.test(l[1])));
}

// 4. storage, timers, http, bad expressions, date formatting
{
  const h = host([]);
  assert.strictEqual(h.run("dy.storage.get('a')"), 1);
  h.run("dy.storage.set('b', [1,2])");
  assert.ok(h.calls.some(c => c[0] === "storage" && c[1] === '{"a":1,"b":[1,2]}'));
  h.run("var n = 0; var id = setInterval(function(){ n++; }, 100);");
  const timer = h.calls.find(c => c[0] === "setTimer");
  assert.deepStrictEqual(timer.slice(2), [100, true]);
  h.ctx.__dyTimer(timer[1]); h.ctx.__dyTimer(timer[1]);
  assert.strictEqual(h.run("n"), 2);
  h.run("var got = null; dy.http.get('https://example.com').then(function(r){ got = r.json(); });");
  const req = h.calls.find(c => c[0] === "http");
  h.ctx.__dyHttp(req[1], 200, '{"ok":true}');
  return Promise.resolve().then(() => {
    assert.deepStrictEqual(JSON.parse(h.run("JSON.stringify(got)")), { ok: true });
    h.ctx.__dyLoadScene(JSON.stringify({ type: "text", text: "=nope.bad", color: "=(" }));
    const out = JSON.parse(h.step({}, { now: 1 }));
    assert.strictEqual(out.type, "text"); assert.strictEqual(out.text, undefined);
    assert.ok(h.logs.some(l => /syntax error/.test(l[1])) && h.logs.some(l => /failed/.test(l[1])));
    const d = new Date(2026, 11, 6, 15, 4, 9);
    assert.strictEqual(h.run("dy.fmt(new Date(2026,11,6,15,4,9), \"EEEE, d MMMM yyyy · hh:mm:ss a 'at' H\")"), "Sunday, 6 December 2026 · 03:04:09 PM at 15");
    assert.strictEqual(h.run("dy.hsl(0,1,0.5)"), "#ff0000ff");
    assert.strictEqual(h.run("dy.mix('#000000','#ffffff',0.5)"), "#808080ff");
    console.log("all runtime tests passed");
  });
}
