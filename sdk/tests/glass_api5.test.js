// API 5 glass / materials regression tests (Node + prelude vm).
// Usage: node sdk/tests/glass_api5.test.js
const vm = require("vm"), fs = require("fs"), path = require("path"), assert = require("assert");
const src = fs.readFileSync(path.join(__dirname, "../runtime/prelude.js"), "utf8");
const schema = JSON.parse(fs.readFileSync(path.join(__dirname, "../manifest.schema.json"), "utf8"));

function host(perms) {
  const logs = [];
  const native = {
    log: (l, m) => logs.push([l, m]), requestRender() {}, setTimer() {}, clearTimer() {},
    storageSave() {}, http() {}, player() { return true; }, busPublish() {},
    lyricsProvide() {}, lyricsOffset() {}, lyricsClear() {}, lyricsRetry() {}, appControl() { return 1; }
  };
  const ctx = vm.createContext({ __native: native, Promise, Date, JSON, Math, Object, Array, String, Error });
  vm.runInContext(src, ctx, { filename: "prelude.js" });
  vm.runInContext(`__dyInit(${JSON.stringify(JSON.stringify({ modID: "t.glass", permissions: perms || [], storage: {} }))})`, ctx);
  return { ctx, logs, run: c => vm.runInContext(c, ctx), step: (s, t) => ctx.__dyStep(s ? JSON.stringify(s) : null, t ? JSON.stringify(t) : null) };
}

// --- apiVersion ---
{
  const h = host([]);
  assert.strictEqual(h.run("dy.apiVersion"), 5, "apiVersion must be 5");
}

// --- dy.materials.presets ---
{
  const h = host([]);
  const presets = h.run("dy.materials.presets()");
  for (const p of ["frosted", "bright", "liquid", "crystal", "water", "prismatic", "smoked", "iridescent"]) {
    assert.ok(presets.includes(p), "missing preset " + p);
  }
}

// --- dy.materials.create defaults + overrides ---
{
  const h = host([]);
  const mat = h.run(`dy.materials.create({ preset: "crystal", refraction: 0.8, dispersion: 0.2 })`);
  assert.strictEqual(mat.type, "liquidGlass");
  assert.strictEqual(mat.preset, "crystal");
  assert.ok(mat.optics && mat.optics.ior > 1);
  assert.strictEqual(mat.optics.refraction, 0.8);
  assert.strictEqual(mat.optics.dispersion, 0.2);
  assert.ok(mat.surface && typeof mat.surface.roughness === "number");
}

// --- dy.materials.container wraps children ---
{
  const h = host([]);
  const node = h.run(`dy.materials.container({ preset: "water", fluidIntensity: 0.4, caustics: true }, [
    { type: "text", text: "Hi", size: 20, color: "#fff" }
  ])`);
  assert.strictEqual(node.type, "material");
  assert.ok(node.material && node.material.preset === "water");
  assert.strictEqual(node.children.length, 1);
  assert.strictEqual(node.children[0].type, "text");
  assert.ok(node.material.animation && node.material.animation.fluidIntensity === 0.4);
  assert.ok(node.material.lighting && node.material.lighting.caustics === true);
}

// --- render path returns material container ---
{
  const h = host([]);
  h.run(`
    dy.render = function () {
      return dy.materials.container({ preset: "liquid" }, [
        { type: "text", text: "DYNAWALL", size: 24, color: "#FFFFFF" }
      ]);
    };
  `);
  const tree = JSON.parse(h.step({ options: {}, size: { width: 200, height: 80 } }, { now: Date.now() }));
  assert.strictEqual(tree.type, "material");
  assert.ok(tree.material && tree.material.type === "liquidGlass");
  assert.strictEqual(tree.children[0].text, "DYNAWALL");
}

// --- schema: glass styles + glassRenderer ---
{
  const glass = schema.properties.glass;
  assert.ok(glass, "schema.glass");
  const enums = [];
  (function walk(n) {
    if (!n || typeof n !== "object") return;
    if (Array.isArray(n.enum)) enums.push(...n.enum);
    for (const k of Object.keys(n)) walk(n[k]);
  })(glass);
  for (const s of ["crystal", "water", "prismatic", "smoked", "iridescent", "liquid"]) {
    assert.ok(enums.includes(s), "schema missing glass style " + s);
  }
  assert.ok(schema.properties.glassRenderer, "schema.glassRenderer");
  assert.deepStrictEqual(
    schema.properties.glassRenderer.enum.slice().sort(),
    ["inherit", "liquid", "none", "system"].sort()
  );
  const apiDesc = String(schema.properties.api.description || "");
  assert.ok(apiDesc.includes("5"), "api description should mention level 5");
}

// --- API 4 glass:true still works in declarative scenes ---
{
  const h = host([]);
  h.ctx.__dyLoadScene(JSON.stringify({
    type: "vstack", pad: 12, radius: 20, glass: true,
    children: [{ type: "text", text: "Legacy", size: 16 }]
  }));
  const out = JSON.parse(h.step({ options: {}, size: { width: 100, height: 40 } }, { now: Date.now() }));
  assert.strictEqual(out.glass, true);
  assert.strictEqual(out.children[0].text, "Legacy");
}

// --- water / prismatic style strings on nodes ---
{
  const h = host([]);
  h.ctx.__dyLoadScene(JSON.stringify({
    type: "zstack", glass: "prismatic", radius: 18,
    children: [{ type: "text", text: "Prism", size: 14 }]
  }));
  const out = JSON.parse(h.step({ options: {}, size: { width: 120, height: 40 } }, { now: Date.now() }));
  assert.strictEqual(out.glass, "prismatic");
}

console.log("glass_api5.test.js: all passed");
