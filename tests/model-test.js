// Unit tests for Model.js. Run with: node tests/model-test.js
const fs = require("fs")
const path = require("path")
const vm = require("vm")
const assert = require("assert")

const source = fs.readFileSync(path.join(__dirname, "..", "Model.js"), "utf8").replace(/^\.pragma library\s*$/m, "")
const Model = {}
vm.runInNewContext(source + "\n;Object.assign(exports, { languages, findLanguage, normalizeCode, nativeName, englishName, defaultTarget, filterLanguages, hasText, requestText, parseResult, maxInputLength, maxOutputLength, maxMessageLength })", { exports: Model })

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

console.log("model: " + passed + " passed" + (process.exitCode ? ", some failed" : ""))
