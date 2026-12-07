// Loads every template exactly as the host does (scene.json / main.js + manifest defaults) and renders it with fake live data.
const vm = require("vm"), fs = require("fs"), path = require("path"), assert = require("assert");
const prelude = fs.readFileSync(path.join(__dirname, "../runtime/prelude.js"), "utf8");
const KNOWN = new Set(["stack", "hstack", "vstack", "zstack", "text", "image", "shape", "bars", "progress", "canvas", "graph", "gauge", "spacer", "material"]);

function run(name, data, tickData) {
  const dir = path.join(__dirname, "../templates", name);
  const m = JSON.parse(fs.readFileSync(path.join(dir, "manifest.json"), "utf8"));
  const logs = [];
  const ctx = vm.createContext({ __native: { log: (l, t) => logs.push([l, t]), setTimer() {}, clearTimer() {}, storageSave() {}, requestRender() {} }, Promise, Date, JSON, Math, Object, Array, String, Error });
  vm.runInContext(prelude, ctx);
  ctx.__dyInit(JSON.stringify({ modID: m.id, permissions: m.permissions || [], storage: {} }));
  const options = {}; (m.options || []).forEach(o => options[o.id] = o.default);
  if (fs.existsSync(path.join(dir, "scene.json"))) ctx.__dyLoadScene(fs.readFileSync(path.join(dir, "scene.json"), "utf8"));
  if (fs.existsSync(path.join(dir, "main.js"))) vm.runInContext(fs.readFileSync(path.join(dir, "main.js"), "utf8"), ctx, { filename: "main.js" });
  const out = ctx.__dyStep(JSON.stringify({ options, size: { width: m.width, height: m.height }, ...data }), JSON.stringify({ now: Date.now(), ...tickData }));
  assert.deepStrictEqual(logs.filter(l => l[0] === "error"), [], name + " logged errors");
  const tree = JSON.parse(out);
  (function check(n) { assert.ok(KNOWN.has(n.type || "stack"), name + ": bad node " + n.type); (n.children || []).forEach(check); })(tree);
  return tree;
}
const find = (n, f) => f(n) ? n : (n.children || []).map(c => find(c, f)).find(Boolean);
const now = Date.now();
const media = { title: "Song", artist: "Band", playing: true, position: 61, stamp: now, rate: 1, duration: 215, trackID: "a", artwork: "@artwork:a" };

let t = run("clock", { media: null }, {});
assert.ok(/^\d\d:\d\d$/.test(t.children[0].text) && t.children[0].size === 72);

t = run("player", { media }, {});
assert.strictEqual(find(t, n => n.type === "text" && n.size === 17).text, "Song");
assert.strictEqual(find(t, n => n.type === "image").src, "@artwork:a");
assert.strictEqual(find(t, n => n.type === "text" && n.text === "1:01") !== undefined, true);
assert.strictEqual(find(t, n => n.type === "progress").style, "line");
t = run("player", { media: null }, {});
assert.strictEqual(find(t, n => n.type === "text" && n.size === 17).text, "Nothing playing");

const lyrics = { trackID: "a", synced: true, offset: 0, lines: [{ t: 0, text: "first" }, { t: 60, text: "second" }, { t: 100, text: "third" }] };
t = run("lyrics", { media, lyrics, lyricsState: "found" }, {});
assert.deepStrictEqual(t.children.map(c => c.text), ["first", "second", "third"]);
t = run("lyrics", { media: null, lyricsState: "searching" }, {});
assert.deepStrictEqual(t.children.map(c => c.text), ["", "Searching lyrics…", ""]);

const bands = Array.from({ length: 64 }, (_, i) => i / 63);
t = run("spectrum", { media: null }, { audio: { bands, level: .5, bass: .2, mid: .3, treble: .4 } });
assert.strictEqual(t.type, "bars"); assert.strictEqual(t.values.length, 32);
assert.ok(t.values[31] > t.values[0]);
// showcase: realtime graph + gauge + app tiles
{
  const hist = { cpu: Array.from({ length: 120 }, (_, i) => 20 + (i % 30)), memory: Array.from({ length: 120 }, () => 60) };
  const apps = { badgeAccess: true, active: "com.hnc.Discord", list: [
    { id: "com.hnc.Discord", name: "Discord", installed: true, running: true, active: true, hidden: false, badge: "4" },
    { id: "net.whatsapp.WhatsApp", name: "WhatsApp", installed: true, running: false, active: false, hidden: false } ] };
  t = run("showcase", { system: { cpu: 42, memory: 61, history: hist }, apps }, {});
  const g = find(t, n => n.type === "graph");
  assert.strictEqual(g.series.length, 2); assert.strictEqual(g.series[0].values.length, 120);
  assert.ok(g.phase >= 0 && g.phase <= 1);
  assert.strictEqual(find(t, n => n.type === "gauge").value, 0.42);
  const tiles = t.children[1].children; assert.strictEqual(tiles.length, 4);
  assert.strictEqual(find(tiles[0], n => n.type === "image").src, "@app:com.hnc.Discord");
  assert.strictEqual(find(tiles[0], n => n.type === "text" && n.text === "4") !== undefined, true, "unread badge shown");
  assert.strictEqual(find(tiles[1], n => n.type === "text" && n.text === "0"), undefined, "no badge bubble at 0");
  t = run("showcase", { media: null }, {});   // before any data: must not throw or log errors
  assert.strictEqual(find(t, n => n.type === "graph").series[0].values.length, 0);
}
console.log("all template tests passed");
