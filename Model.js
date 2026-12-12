.pragma library

// Pure helpers for the translator popup: the language list, the picker's
// filter, and parsing what bin/translate prints. Nothing here touches QML,
// so tests/model-test.js runs it under node.

// Codes are the ones translate-shell (Google) uses. `native` is what the
// picker shows first, since it reads the same in every interface language;
// `name` is the English name, kept for searching and as a second line.
var languages = [
  { code: "af", name: "Afrikaans", native: "Afrikaans" },
  { code: "sq", name: "Albanian", native: "Shqip" },
  { code: "am", name: "Amharic", native: "አማርኛ" },
  { code: "ar", name: "Arabic", native: "العربية" },
  { code: "hy", name: "Armenian", native: "Հայերեն" },
  { code: "az", name: "Azerbaijani", native: "Azərbaycanca" },
  { code: "eu", name: "Basque", native: "Euskara" },
  { code: "be", name: "Belarusian", native: "Беларуская" },
  { code: "bn", name: "Bengali", native: "বাংলা" },
  { code: "bs", name: "Bosnian", native: "Bosanski" },
  { code: "bg", name: "Bulgarian", native: "Български" },
  { code: "my", name: "Burmese", native: "မြန်မာ" },
  { code: "ca", name: "Catalan", native: "Català" },
  { code: "zh-CN", name: "Chinese (Simplified)", native: "简体中文" },
  { code: "zh-TW", name: "Chinese (Traditional)", native: "繁體中文" },
  { code: "hr", name: "Croatian", native: "Hrvatski" },
  { code: "cs", name: "Czech", native: "Čeština" },
  { code: "da", name: "Danish", native: "Dansk" },
  { code: "nl", name: "Dutch", native: "Nederlands" },
  { code: "en", name: "English", native: "English" },
  { code: "eo", name: "Esperanto", native: "Esperanto" },
  { code: "et", name: "Estonian", native: "Eesti" },
  { code: "tl", name: "Filipino", native: "Filipino" },
  { code: "fi", name: "Finnish", native: "Suomi" },
  { code: "fr", name: "French", native: "Français" },
  { code: "gl", name: "Galician", native: "Galego" },
  { code: "ka", name: "Georgian", native: "ქართული" },
  { code: "de", name: "German", native: "Deutsch" },
  { code: "el", name: "Greek", native: "Ελληνικά" },
  { code: "gu", name: "Gujarati", native: "ગુજરાતી" },
  { code: "ht", name: "Haitian Creole", native: "Kreyòl ayisyen" },
  { code: "ha", name: "Hausa", native: "Hausa" },
  { code: "he", name: "Hebrew", native: "עברית" },
  { code: "hi", name: "Hindi", native: "हिन्दी" },
  { code: "hu", name: "Hungarian", native: "Magyar" },
  { code: "is", name: "Icelandic", native: "Íslenska" },
  { code: "id", name: "Indonesian", native: "Bahasa Indonesia" },
  { code: "ga", name: "Irish", native: "Gaeilge" },
  { code: "it", name: "Italian", native: "Italiano" },
  { code: "ja", name: "Japanese", native: "日本語" },
  { code: "kn", name: "Kannada", native: "ಕನ್ನಡ" },
  { code: "kk", name: "Kazakh", native: "Қазақ тілі" },
  { code: "km", name: "Khmer", native: "ខ្មែរ" },
  { code: "ko", name: "Korean", native: "한국어" },
  { code: "ku", name: "Kurdish", native: "Kurdî" },
  { code: "lo", name: "Lao", native: "ລາວ" },
  { code: "la", name: "Latin", native: "Latina" },
  { code: "lv", name: "Latvian", native: "Latviešu" },
  { code: "lt", name: "Lithuanian", native: "Lietuvių" },
  { code: "mk", name: "Macedonian", native: "Македонски" },
  { code: "ms", name: "Malay", native: "Bahasa Melayu" },
  { code: "ml", name: "Malayalam", native: "മലയാളം" },
  { code: "mt", name: "Maltese", native: "Malti" },
  { code: "mr", name: "Marathi", native: "मराठी" },
  { code: "mn", name: "Mongolian", native: "Монгол" },
  { code: "ne", name: "Nepali", native: "नेपाली" },
  { code: "no", name: "Norwegian", native: "Norsk" },
  { code: "fa", name: "Persian", native: "فارسی" },
  { code: "pl", name: "Polish", native: "Polski" },
  { code: "pt", name: "Portuguese", native: "Português" },
  { code: "pa", name: "Punjabi", native: "ਪੰਜਾਬੀ" },
  { code: "ro", name: "Romanian", native: "Română" },
  { code: "ru", name: "Russian", native: "Русский" },
  { code: "sr", name: "Serbian", native: "Српски" },
  { code: "si", name: "Sinhala", native: "සිංහල" },
  { code: "sk", name: "Slovak", native: "Slovenčina" },
  { code: "sl", name: "Slovenian", native: "Slovenščina" },
  { code: "so", name: "Somali", native: "Soomaali" },
  { code: "es", name: "Spanish", native: "Español" },
  { code: "sw", name: "Swahili", native: "Kiswahili" },
  { code: "sv", name: "Swedish", native: "Svenska" },
  { code: "ta", name: "Tamil", native: "தமிழ்" },
  { code: "te", name: "Telugu", native: "తెలుగు" },
  { code: "th", name: "Thai", native: "ไทย" },
  { code: "tr", name: "Turkish", native: "Türkçe" },
  { code: "uk", name: "Ukrainian", native: "Українська" },
  { code: "ur", name: "Urdu", native: "اردو" },
  { code: "uz", name: "Uzbek", native: "Oʻzbekcha" },
  { code: "vi", name: "Vietnamese", native: "Tiếng Việt" },
  { code: "cy", name: "Welsh", native: "Cymraeg" },
  { code: "yi", name: "Yiddish", native: "ייִדיש" },
  { code: "zu", name: "Zulu", native: "isiZulu" }
]

// Codes other tools (and Omarchy's own locales) use for languages above.
var aliases = { "zh": "zh-CN", "zh-hans": "zh-CN", "zh-hant": "zh-TW", "zh-hk": "zh-TW",
                "nb": "no", "nn": "no", "fil": "tl", "iw": "he", "ji": "yi", "in": "id" }

// Longest text sent to the backend, in characters. Google's endpoint caps a
// request at about 5000; past that translate-shell fails anyway.
var maxInputLength = 5000
// Longest translation or message kept for display.
var maxOutputLength = 20000
var maxMessageLength = 300

function findLanguage(code) {
  var key = String(code || "").trim().toLowerCase()
  if (!key) return null
  if (aliases[key]) key = aliases[key].toLowerCase()
  for (var i = 0; i < languages.length; i++)
    if (languages[i].code.toLowerCase() === key) return languages[i]
  // pt-BR and en-GB are close enough to their base language here.
  var base = key.split(/[-_]/)[0]
  if (base !== key) return findLanguage(base)
  return null
}

function normalizeCode(code) {
  var language = findLanguage(code)
  return language ? language.code : ""
}

function nativeName(code) {
  var language = findLanguage(code)
  return language ? language.native : ""
}

function englishName(code) {
  var language = findLanguage(code)
  return language ? language.name : ""
}

// The first target before the user has picked one: the Omarchy interface
// language, which is the language they most likely want to read.
function defaultTarget(uiLocale) {
  return normalizeCode(uiLocale) || "en"
}

// Ranks matches so typing "fr" or "fran" puts French first: code, then
// name prefixes, then names containing the query anywhere.
function filterLanguages(query) {
  var q = String(query || "").trim().toLowerCase()
  if (!q) return languages.slice()
  var ranked = []
  for (var i = 0; i < languages.length; i++) {
    var l = languages[i]
    var code = l.code.toLowerCase()
    var name = l.name.toLowerCase()
    var native = l.native.toLowerCase()
    var rank = -1
    if (code === q) rank = 0
    else if (name.indexOf(q) === 0 || native.indexOf(q) === 0) rank = 1
    else if (code.indexOf(q) === 0) rank = 2
    else if (name.indexOf(q) !== -1 || native.indexOf(q) !== -1) rank = 3
    if (rank >= 0) ranked.push({ rank: rank, index: i, language: l })
  }
  ranked.sort(function(a, b) { return a.rank - b.rank || a.index - b.index })
  return ranked.map(function(r) { return r.language })
}

function hasText(text) {
  return /\S/.test(String(text || ""))
}

// What gets sent: trimmed, capped, never more than the backend accepts.
function requestText(text) {
  var t = String(text || "").trim()
  return t.length > maxInputLength ? t.slice(0, maxInputLength) : t
}

function clip(text, limit) {
  var t = String(text || "")
  return t.length > limit ? t.slice(0, limit) + "…" : t
}

// Reads bin/translate's output:
//   "OK <code|->\n<translation>"  or  "ERR <offline|missing|failed>\n<message>"
// Anything else, including no output at all, is a failure.
function parseResult(raw) {
  var text = String(raw || "").replace(/\r\n/g, "\n")
  var newline = text.indexOf("\n")
  var header = (newline === -1 ? text : text.slice(0, newline)).trim()
  var body = newline === -1 ? "" : text.slice(newline + 1).replace(/\s+$/, "")
  var parts = header.split(/\s+/)

  if (parts[0] === "OK") {
    return {
      ok: true,
      detected: parts[1] && parts[1] !== "-" ? normalizeCode(parts[1]) : "",
      translation: clip(body, maxOutputLength),
      errorKind: "",
      message: ""
    }
  }
  if (parts[0] === "ERR") {
    var kind = ["offline", "missing", "failed"].indexOf(parts[1]) !== -1 ? parts[1] : "failed"
    return { ok: false, detected: "", translation: "", errorKind: kind, message: clip(body.trim(), maxMessageLength) }
  }
  return { ok: false, detected: "", translation: "", errorKind: "failed",
           message: "The translator script gave no answer." }
}

// ---- Language pairs, swapping, and the pinned default.
//
// A pair is { source, target }: source is "auto" (detect it) or a code.
// The saved state, in ~/.local/state/omarchy-translator/state.json:
//   last       the pair used most recently
//   pinned     the default pair every popup opens with, or null
//   usage      how many popup sessions each pair was used in ("auto>en": 4)
//   dismissed  pairs the user declined to pin, never suggested again

var autoSource = "auto"
// Sessions with a pair before the popup offers to pin it.
var suggestAfter = 3
var maxUsageEntries = 40
var maxDismissed = 40

function normalizeSource(code) {
  return String(code || "").trim().toLowerCase() === autoSource ? autoSource : normalizeCode(code)
}

function pairKey(pair) {
  return pair.source + ">" + pair.target
}

function samePair(a, b) {
  return !!a && !!b && a.source === b.source && a.target === b.target
}

function sanitizePair(value) {
  if (!value || typeof value !== "object") return null
  var source = normalizeSource(value.source)
  var target = normalizeCode(value.target)
  return source && target ? { source: source, target: target } : null
}

function pairFromKey(key) {
  var parts = String(key || "").split(">")
  return parts.length === 2 ? sanitizePair({ source: parts[0], target: parts[1] }) : null
}

function emptyState() {
  return { last: null, pinned: null, usage: {}, dismissed: [] }
}

// Accepts the file's text (or an object) and returns a well-formed state,
// dropping anything unknown, malformed or oversized.
function sanitizeState(raw) {
  var data = raw
  if (typeof raw === "string") {
    try { data = JSON.parse(raw) } catch (e) { data = null }
  }
  var state = emptyState()
  if (!data || typeof data !== "object" || Array.isArray(data)) return state

  state.last = sanitizePair(data.last)
  state.pinned = sanitizePair(data.pinned)

  var counts = []
  if (data.usage && typeof data.usage === "object" && !Array.isArray(data.usage)) {
    for (var key in data.usage) {
      var pair = pairFromKey(key)
      var count = Math.floor(Number(data.usage[key]))
      if (pair && isFinite(count) && count > 0) counts.push({ key: pairKey(pair), count: Math.min(count, 1000000) })
    }
  }
  counts.sort(function(a, b) { return b.count - a.count })
  for (var i = 0; i < counts.length && i < maxUsageEntries; i++) state.usage[counts[i].key] = counts[i].count

  if (Array.isArray(data.dismissed)) {
    for (var j = 0; j < data.dismissed.length && state.dismissed.length < maxDismissed; j++) {
      var dismissed = pairFromKey(data.dismissed[j])
      if (dismissed && state.dismissed.indexOf(pairKey(dismissed)) === -1) state.dismissed.push(pairKey(dismissed))
    }
  }
  return state
}

function copyState(state) {
  return sanitizeState(JSON.parse(JSON.stringify(state || emptyState())))
}

// What a popup opens with: the pinned default, else the last pair used,
// else detect → the interface language.
function initialPair(state, uiLocale) {
  if (state && state.pinned) return { source: state.pinned.source, target: state.pinned.target }
  if (state && state.last) return { source: state.last.source, target: state.last.target }
  return { source: autoSource, target: defaultTarget(uiLocale) }
}

function withLast(state, pair) {
  var next = copyState(state)
  next.last = sanitizePair(pair)
  return next
}

function withPinned(state, pair) {
  var next = copyState(state)
  next.pinned = pair ? sanitizePair(pair) : null
  return next
}

function recordUse(state, pair) {
  var next = copyState(state)
  var clean = sanitizePair(pair)
  if (!clean) return next
  var key = pairKey(clean)
  next.usage[key] = (next.usage[key] || 0) + 1
  return sanitizeState(next)
}

function dismissSuggestion(state, pair) {
  var next = copyState(state)
  var clean = sanitizePair(pair)
  if (clean && next.dismissed.indexOf(pairKey(clean)) === -1) next.dismissed.push(pairKey(clean))
  return sanitizeState(next)
}

// Offer to pin a pair once it has been used in enough sessions, unless it
// already is the default or the user said no to it.
function shouldSuggestPin(state, pair) {
  var clean = sanitizePair(pair)
  if (!state || !clean || samePair(state.pinned, clean)) return false
  var key = pairKey(clean)
  return (state.usage[key] || 0) >= suggestAfter && state.dismissed.indexOf(key) === -1
}

// Swapping turns the target into the source and the source into the
// target. A detected source stands in for "auto"; with nothing detected
// there is nothing to swap to.
function swapPair(pair, detected) {
  var clean = sanitizePair(pair)
  if (!clean) return null
  var from = clean.source === autoSource ? normalizeCode(detected) : clean.source
  if (!from || from === clean.target) return null
  return { source: clean.target, target: from }
}

// The source picker: "detect" first, then the languages.
function sourceOptions(query, autoLabel) {
  var list = filterLanguages(query)
  var q = String(query || "").trim().toLowerCase()
  var label = String(autoLabel || "Detect language")
  if (!q || autoSource.indexOf(q) === 0 || label.toLowerCase().indexOf(q) !== -1)
    list.unshift({ code: autoSource, name: label, native: label })
  return list
}
