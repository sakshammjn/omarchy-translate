// Unit tests for Model.js. Run with: node tests/model-test.js
const fs = require("fs")
const path = require("path")
const vm = require("vm")
const assert = require("assert")

const source = fs.readFileSync(path.join(__dirname, "..", "Model.js"), "utf8").replace(/^\.pragma library\s*$/m, "")
const Model = {}
const names = [...source.matchAll(/^(?:function|var) ([A-Za-z_]\w*)/gm)].map(m => m[1])
vm.runInNewContext(source + "\n;Object.assign(exports, { " + names.join(", ") + " })", { exports: Model })

let passed = 0
function test(name, fn) {
  try { fn(); passed++ } catch (e) { console.error("FAIL " + name + "\n  " + e.message); process.exitCode = 1 }
}

test("codes are unique", () => {
  const codes = Model.languages.map(l => l.code)
  assert.strictEqual(new Set(codes).size, codes.length)
})

test("finds languages by code, case and region insensitively", () => {
  assert.strictEqual(Model.normalizeCode("FR"), "fr")
  assert.strictEqual(Model.normalizeCode("pt-BR"), "pt")
  assert.strictEqual(Model.normalizeCode("zh-cn"), "zh-CN")
  assert.strictEqual(Model.normalizeCode("en_US"), "en")
})

test("maps aliases Omarchy and other tools use", () => {
  assert.strictEqual(Model.normalizeCode("nb"), "no")
  assert.strictEqual(Model.normalizeCode("zh"), "zh-CN")
  assert.strictEqual(Model.normalizeCode("iw"), "he")
  assert.strictEqual(Model.normalizeCode("fil"), "tl")
})

test("unknown codes give nothing", () => {
  assert.strictEqual(Model.normalizeCode("xx"), "")
  assert.strictEqual(Model.normalizeCode(""), "")
  assert.strictEqual(Model.normalizeCode(null), "")
  assert.strictEqual(Model.nativeName("xx"), "")
})

test("default target follows the interface language, else English", () => {
  assert.strictEqual(Model.defaultTarget("de-DE"), "de")
  assert.strictEqual(Model.defaultTarget("tlh"), "en")
  assert.strictEqual(Model.defaultTarget(""), "en")
})

test("filter puts the exact code and name prefixes first", () => {
  assert.strictEqual(Model.filterLanguages("fr")[0].code, "fr")
  assert.strictEqual(Model.filterLanguages("fran")[0].code, "fr")
  assert.strictEqual(Model.filterLanguages("deu")[0].code, "de")
  assert.strictEqual(Model.filterLanguages("chinese").length, 2)
  assert.strictEqual(Model.filterLanguages("").length, Model.languages.length)
  assert.strictEqual(Model.filterLanguages("zzzz").length, 0)
})

test("filter treats regex-shaped input as text", () => {
  assert.doesNotThrow(() => Model.filterLanguages("(.*["))
  assert.strictEqual(Model.filterLanguages("(.*[").length, 0)
})

test("parses a translation with a detected language", () => {
  const r = Model.parseResult("OK de\nGood day\nsecond line\n")
  assert.deepStrictEqual(JSON.parse(JSON.stringify(r)), { ok: true, detected: "de", translation: "Good day\nsecond line", errorKind: "", message: "" })
})

test("an unknown detection is empty, not shown raw", () => {
  assert.strictEqual(Model.parseResult("OK -\nhi").detected, "")
  assert.strictEqual(Model.parseResult("OK <b>\nhi").detected, "")
})

test("markup in a translation is kept as text for a PlainText sink", () => {
  const r = Model.parseResult('OK en\n<img src="https://example.invalid/t">')
  assert.strictEqual(r.translation, '<img src="https://example.invalid/t">')
})

test("parses each error kind, and unknown kinds become failed", () => {
  assert.strictEqual(Model.parseResult("ERR offline\nno network").errorKind, "offline")
  assert.strictEqual(Model.parseResult("ERR missing\nnot installed").errorKind, "missing")
  assert.strictEqual(Model.parseResult("ERR weird\nmsg").errorKind, "failed")
  assert.strictEqual(Model.parseResult("ERR offline\nno network").message, "no network")
})

test("garbage or no output is a failure", () => {
  assert.strictEqual(Model.parseResult("").ok, false)
  assert.strictEqual(Model.parseResult("").errorKind, "failed")
  assert.strictEqual(Model.parseResult("Segmentation fault").errorKind, "failed")
})

test("output and messages are bounded", () => {
  const huge = "x".repeat(Model.maxOutputLength + 50)
  assert.ok(Model.parseResult("OK en\n" + huge).translation.length <= Model.maxOutputLength + 1)
  assert.ok(Model.parseResult("ERR failed\n" + huge).message.length <= Model.maxMessageLength + 1)
})

test("request text is trimmed and capped", () => {
  assert.strictEqual(Model.requestText("  hi \n"), "hi")
  assert.strictEqual(Model.requestText("a".repeat(9000)).length, Model.maxInputLength)
  assert.strictEqual(Model.hasText(" \n\t"), false)
})


// ---- Pairs, swapping, pinning.
const plain = v => JSON.parse(JSON.stringify(v))
const P = (source, target) => ({ source, target })

test("first run opens detect → interface language", () => {
  assert.deepStrictEqual(plain(Model.initialPair(Model.emptyState(), "de-DE")), P("auto", "de"))
})

test("the pinned default wins over the last pair", () => {
  let state = Model.withLast(Model.emptyState(), P("de", "en"))
  assert.deepStrictEqual(plain(Model.initialPair(state, "en")), P("de", "en"))
  state = Model.withPinned(state, P("en", "fr"))
  assert.deepStrictEqual(plain(Model.initialPair(state, "en")), P("en", "fr"))
  state = Model.withPinned(state, null)
  assert.deepStrictEqual(plain(Model.initialPair(state, "en")), P("de", "en"))
})

test("swap exchanges a fixed source and target", () => {
  assert.deepStrictEqual(plain(Model.swapPair(P("en", "fr"), "")), P("fr", "en"))
})

test("swap uses the detected language for auto, and refuses without one", () => {
  assert.deepStrictEqual(plain(Model.swapPair(P("auto", "en"), "de")), P("en", "de"))
  assert.strictEqual(Model.swapPair(P("auto", "en"), ""), null)
  assert.strictEqual(Model.swapPair(P("auto", "en"), "en"), null)
})

test("a pair is suggested for pinning after enough sessions", () => {
  let state = Model.emptyState()
  for (let i = 0; i < Model.suggestAfter - 1; i++) state = Model.recordUse(state, P("auto", "en"))
  assert.strictEqual(Model.shouldSuggestPin(state, P("auto", "en")), false)
  state = Model.recordUse(state, P("auto", "en"))
  assert.strictEqual(Model.shouldSuggestPin(state, P("auto", "en")), true)
})

test("no suggestion for the pinned pair or a declined one", () => {
  let state = Model.emptyState()
  for (let i = 0; i < 5; i++) state = Model.recordUse(state, P("de", "en"))
  assert.strictEqual(Model.shouldSuggestPin(Model.withPinned(state, P("de", "en")), P("de", "en")), false)
  assert.strictEqual(Model.shouldSuggestPin(Model.dismissSuggestion(state, P("de", "en")), P("de", "en")), false)
})

test("saved state is validated: junk, bad codes and oversized maps are dropped", () => {
  assert.deepStrictEqual(plain(Model.sanitizeState("not json")), plain(Model.emptyState()))
  assert.deepStrictEqual(plain(Model.sanitizeState("[1,2]")), plain(Model.emptyState()))
  const usage = {}
  for (let i = 0; i < 100; i++) usage["auto>" + Model.languages[i % Model.languages.length].code] = i + 1
  usage["xx>yy"] = 50; usage["auto>en"] = "lots"; usage["<b>>fr"] = 9
  const state = Model.sanitizeState(JSON.stringify({ last: P("EN", "fr"), pinned: P("zz", "fr"), usage, dismissed: ["auto>en", "auto>en", "x>y", 7] }))
  assert.deepStrictEqual(plain(state.last), P("en", "fr"))
  assert.strictEqual(state.pinned, null)
  assert.ok(Object.keys(state.usage).length <= Model.maxUsageEntries)
  assert.ok(!("xx>yy" in state.usage) && !("<b>>fr" in state.usage))
  assert.deepStrictEqual(plain(state.dismissed), ["auto>en"])
})

test("state round-trips through JSON", () => {
  let state = Model.withPinned(Model.withLast(Model.emptyState(), P("auto", "ja")), P("en", "fr"))
  state = Model.recordUse(state, P("auto", "ja"))
  assert.deepStrictEqual(plain(Model.sanitizeState(JSON.stringify(state))), plain(state))
})

test("the source picker offers detection first, and filters it like a language", () => {
  assert.strictEqual(Model.sourceOptions("", "Detect language")[0].code, "auto")
  assert.strictEqual(Model.sourceOptions("det", "Detect language")[0].code, "auto")
  assert.strictEqual(Model.sourceOptions("fr", "Detect language")[0].code, "fr")
  assert.strictEqual(Model.sourceOptions("", "Detect language").length, Model.languages.length + 1)
})

console.log("model: " + passed + " passed" + (process.exitCode ? ", some failed" : ""))
