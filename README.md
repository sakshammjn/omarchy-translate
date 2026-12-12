# Translator for Omarchy

A keyboard-driven translation popup for the [Omarchy](https://omarchy.org) shell. Press a key, type or paste, and the translation appears underneath as you type. Press Enter and it's on your clipboard.

![The translator popup translating an English quote into French, with English → French pinned as the default](docs/screenshot.png)

## What it does

- **Opens from a keybind** (`SUPER + ALT + T`) as an overlay on the focused monitor, drawn with your current Omarchy theme, font and motion settings. It uses the same menu surface colors as the emoji picker and clipboard manager, so it changes along with your theme.
- **Live translation**: the text is translated 400 ms after you stop typing. A translation that no longer matches the text above it dims until the new one arrives.
- **From and to pickers**: Tab chooses the language to translate to, and Shift+Tab the language to translate from. "Detect language" is the first choice in the from picker; when detecting, the header names what it found ("Deutsch detected"). In either picker, type to filter by native name, English name or code, use ↑/↓ to move, and Enter to choose.
- **Swap** (Ctrl+S or the ⇄ button): the two languages trade places, and the translation moves up into the box so it is translated back. When the source is "detect", the detected language is used.
- **A pinned default pair** (Ctrl+P or the pin button): every popup opens with it, whatever you switched to last time. Ctrl+P on the pinned pair unpins it. Without a pin, the popup opens with the pair you used last, or detect → your Omarchy interface language on first run.
- **Pin suggestions**: once you have used a pair that isn't your default in 3 separate sessions, the popup offers to pin it. Ctrl+P pins it, and Ctrl+N stops it asking about that pair.
- **Prefill**: if text is selected (the Wayland primary selection), or else if there is text on the clipboard, the popup opens with it filled in, selected and already translating. Start typing to replace it.
- **Clear error states** for being offline, a backend that isn't installed, and a backend that failed. Each shows the reason, and Ctrl+R retries.
- **Optional bar button** that toggles the popup.

### Keys

| Key | Action |
| --- | --- |
| `SUPER + ALT + T` | Open or close the popup |
| `Enter` | Copy the translation (with `wl-copy`) and close. If the translation is still on its way, it is copied the moment it arrives. |
| `Shift + Enter` | New line |
| `Tab` | Choose the language to translate **to** |
| `Shift + Tab` | Choose the language to translate **from** (or detect it) |
| `Ctrl + S` | Swap the two languages and translate back |
| `Ctrl + P` | Pin this pair as your default, or unpin it |
| `Ctrl + N` | Decline a pin suggestion for this pair |
| `Ctrl + R` | Try again after an error |
| `Esc` | Close (or leave a language picker) |

Pairs, the pin and usage counts are kept in `~/.local/state/omarchy-translator/state.json`. Delete it to start over.

## Dependencies

| Package | Why |
| --- | --- |
| Omarchy 4.6+ (its Quickshell shell) | Runs the plugin |
| `translate-shell` | The translation backend (`trans`) |
| `wl-clipboard` | `wl-copy` / `wl-paste` for copying and prefill (part of Omarchy already) |
| `jq` | Used by `install.sh` (part of Omarchy already) |
| `node` | Only to run the tests |

```bash
omarchy pkg add translate-shell
```

## Install

```bash
git clone https://github.com/sakshammjn/omarchy-translate.git ~/Projects/omarchy-translator
cd ~/Projects/omarchy-translator
./install.sh            # add --deps to install translate-shell too
```

`install.sh` does the following, backing up any file it changes as `<file>.bak.<timestamp>`:

1. Checks the plugin with `omarchy plugin validate`.
2. **Symlinks** this folder to `~/.config/omarchy/plugins/saksham.translator`, so a `git pull` updates the installed plugin. Use `--copy` to copy it instead.
3. Enables it by adding `{ "id": "saksham.translator" }` to `plugins` in `~/.config/omarchy/shell.json`. Nothing is added to your bar unless you pass `--bar`.
4. Adds the keybinding to `~/.config/hypr/bindings.lua` (skip with `--no-bind`), then runs `hyprctl reload` and reports any `hyprctl configerrors`.

`./install.sh --uninstall` reverses all four steps.

### Updating

With the symlinked install, `git pull` updates the files in place. The shell keeps a cached copy of a popup it has already shown, even across a plugin reload, so run `omarchy restart shell` after an update to load the new version.

### Installing by hand

```bash
ln -s "$PWD" ~/.config/omarchy/plugins/saksham.translator   # or: cp -r . ~/.config/omarchy/plugins/saksham.translator
```

Then add `{ "id": "saksham.translator" }` to the `plugins` array in `~/.config/omarchy/shell.json`, or run `omarchy plugin enable saksham.translator` (which also puts the button on the bar). Add this binding to `~/.config/hypr/bindings.lua`:

```lua
o.bind("SUPER + ALT + T", "Translator", { panel = "saksham.translator" })
```

You can also open it from a script with `omarchy-shell shell toggle saksham.translator`.

## Keybind

**`SUPER + ALT + T`** was free in a stock Omarchy (`SUPER + T` toggles floating, `SUPER + CTRL + T` is the theme menu, `SUPER + SHIFT + T` is Activity). To use another key, change the `o.bind` line in `~/.config/hypr/bindings.lua`. Check `omarchy menu keybindings --print` first, and use `o.rebind` if the key is already taken.

## Choosing a backend: translate-shell vs argos-translate

Both are free and need no API key. This plugin uses **translate-shell**.

| | translate-shell | argos-translate |
| --- | --- | --- |
| Works offline | No. It calls Google Translate's public endpoint. | Yes, once the models are downloaded |
| Privacy | Your text goes to Google | Your text stays on your machine |
| Install size | ~200 KB of gawk, in Arch `extra` | Python, CTranslate2 and SentencePiece (AUR or pipx), plus ~100 MB for **each** language pair |
| Languages | 100+, any to any | About 40. Pairs that don't include English go through English, which loses quality. |
| Source detection | Built in | None built in; needs a separate detector |
| Quality | Google's, good for everyday text | Noticeably weaker on idiom and long sentences |
| Latency | A network round trip, ~0.3–1 s | First call loads the model (seconds); later calls are fast on CPU |

translate-shell fits a popup you open dozens of times a day. It's a single small package from the official repos, it handles any pair of languages, and auto-detection, which this popup depends on, works out of the box. The cost is that it needs the network and sends your text to Google. argos-translate is the better choice when privacy or offline use matters more than coverage and quality, and since the backend sits behind one script, switching is a single file.

**Privacy note:** with translate-shell, everything you translate, **including prefilled selection or clipboard text**, is sent to Google as soon as the popup opens. Clipboard entries that password managers mark as secret (`x-kde-passwordManagerHint`) are never prefilled.

### Swapping the backend

The popup only calls `bin/translate <source|auto> <target> <text>`. That wrapper runs `bin/backends/<name>`, which defaults to `translate-shell`, and turns its result into a single `OK`/`ERR` stream for the QML. To add a backend, drop an executable into `bin/backends/` that follows this contract:

- **argv:** `<source-language-code|auto> <target-language-code> <text>`
- **stdout:** line 1 is the source language code (the detected one for `auto`, left empty if unknown), and the rest is the translation
- **exit code:** `0` ok, `3` not installed, `4` offline/unreachable, anything else a failure. Put a short reason on stderr.

Then select it with `OMARCHY_TRANSLATOR_BACKEND=<name>` in the shell's environment (for example a file in `~/.config/uwsm/env.d/`), or change the default in `bin/translate`. Here's a starting point for argos-translate (untested here; Argos uses plain codes like `zh` and can't detect the source on its own, so `auto` falls back to `ARGOS_SOURCE`):

```bash
#!/usr/bin/env bash
# bin/backends/argos: offline, private. pipx install argostranslate, then install language packages.
source=${1%%-*} target=${2%%-*} text=$3
[[ $source == auto ]] && source=${ARGOS_SOURCE:-en}
command -v argos-translate >/dev/null || { echo "argos-translate is not installed" >&2; exit 3; }
printf '%s\n' "$source"
argos-translate --from "$source" --to "$target" "$text" || exit 1
```

## Development

```
manifest.json          plugin manifest: an overlay plus an optional bar widget
Translator.qml         the popup
BarWidget.qml          the bar button
Model.js               language list, picker ranking, result parsing (no QML)
i18n/en.json           strings; add <lang>.json files to translate the popup itself
bin/translate          backend wrapper the popup calls
bin/backends/          one executable per backend
bin/prefill            reads the selection or clipboard
tests/run.sh           all tests; no network, translate-shell, or display needed
```

```bash
tests/run.sh
omarchy plugin validate .
omarchy agent look plugin .    # renders the bar button and lists QML errors
```

With the symlinked install, saving a file reloads the bar button in the running shell, but the popup's QML stays cached once it has been shown: run `omarchy restart shell` to see changes to `Translator.qml` or `Model.js`. Text from the clipboard, the backend and its errors is untrusted, so every text element in the QML is `PlainText`, and `tests/plaintext-test.sh` enforces that.

## License

[MIT](LICENSE)
