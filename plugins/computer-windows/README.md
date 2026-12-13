# Computer Use for Windows

A `windows_computer` tool that lets the model use a Windows desktop like a person: take screenshots, click, drag, scroll, type, press keys, list, focus and launch windows, find text on screen with OCR, and drive apps through their accessibility tree.

It runs only when bone itself runs on Windows. On other systems the plugin loads and does nothing. The Hyprland `computer` plugin is a separate package, and the two never clash.

## How it works

- `core.lua` holds the tool. It keeps each chat's screenshot frame and coordinates, waits for the screen to settle after an action, works out what changed, and handles OCR marks, batches and the accessibility tree.
- `win_helper.py` is a small Python process that talks to Windows through ctypes:
  - It captures the screen with GDI, including the pointer.
  - It sends input with `SendInput`.
  - It lists and focuses windows, and handles the clipboard.
  - It scales and encodes images with Pillow.
  - It runs RapidOCR through `ocr_engine.py`.
- The helper listens on `127.0.0.1` on a random port and checks a random token on every request. It writes both to `%LOCALAPPDATA%\bone-computer\helper.json`, and logs to `helper.log` in that folder.
- The first action starts the helper. It quits after 30 idle minutes.
- The helper is DPI-aware per monitor, so every coordinate is a physical pixel and mixed-DPI setups line up.

## Setup

1. Install the plugin: `/catalog` → Plugins → Computer Use for Windows.
2. Make the helper's Python environment. In PowerShell, with [uv](https://docs.astral.sh/uv/) (`winget install astral-sh.uv`):

   ```powershell
   uv venv --python 3.13 "$env:LOCALAPPDATA\bone-computer\venv"
   uv pip install --python "$env:LOCALAPPDATA\bone-computer\venv\Scripts\python.exe" pillow rapidocr onnxruntime
   ```

   Pillow alone is enough for screenshots and input. `rapidocr onnxruntime` adds `find_text` and `marks`. Keep the `--python 3.13` pin (3.11 to 3.14 work): a plain `uv venv` may pick a newer Python that onnxruntime has no wheels for yet.

   To use another Python instead, set **Helper Python** (`computer-windows.windows_python`) in `/config` to its `pythonw.exe`.
3. Optional: for the `tree_*` actions, install agent-desktop with `npm install -g agent-desktop`. On a fresh Windows, PowerShell's execution policy blocks `npm.ps1`; run `npm.cmd install -g agent-desktop` instead, or allow local scripts once with `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned`. The plugin looks for it on `PATH` and in `%APPDATA%\npm`. If it lives elsewhere, set **agent-desktop** (`computer-windows.agent_desktop_binary`). The plugin checks for it when it loads, so restart bone after installing it.
4. Run `/health`. The `computer-windows` line names the Python, Pillow, RapidOCR and agent-desktop it found.

## Actions

| Action | What it does |
|---|---|
| `screenshot {screen?}` | The focused screen, a monitor (`DISPLAY1`, …), or `all` |
| `marks` | A screenshot with every piece of text boxed and numbered. Then use `click {mark: N}` |
| `click`, `move`, `drag`, `scroll` | A coordinate of the last screenshot, or a mark. Accepts `modifiers` such as `ctrl+shift` |
| `type {text}` | Any Unicode. `\n` presses Enter |
| `key {keys}` | A chord (`ctrl+l`) or a list of chords, with `repeat` |
| `batch {steps}` | Up to 20 steps, with one screenshot at the end |
| `zoom {region}` | A sharper view of part of the screen |
| `find_text {text, region?}` | OCR. Gives click coordinates for the text |
| `windows` | Top-level windows: id, program, title, screen and box |
| `dispatch {dispatcher}` | `focus`, `close`, `minimize`, `maximize`, `restore` followed by an id, or part of a title or program name; `exec PROGRAM\|FILE\|URL` |
| `cursor_position`, `wait` | |
| `tree_*` | Accessibility tree through agent-desktop |

After an action the tool returns one of three things: the settled screen, only the part that changed, or "No visible change".

## Settings

| Setting | What it controls | Default |
|---|---|---|
| `max_width` | Screenshot width | 1280 |
| `screenshot_after` | Screenshot after each action | on |
| `changed_region_only` | Show only what changed | on |
| `settle_ms` | How long the screen must stay still before it counts as settled | 250 |
| `show_cursor` | Draw the pointer in screenshots | on |
| `paste_min_chars` | Paste single-line text at least this long instead of typing it. 0 always types | 0 |
| `windows_python` | The Python that runs the helper | |
| `agent_desktop_binary` | Where agent-desktop is | |

## Limits

- **The lock screen and UAC prompts** are on the secure desktop. They can't be captured or controlled.
- **Administrator windows:** Windows drops input from a normal process to an elevated window (UIPI). `windows` and the click report mark such windows. To drive them, run bone as administrator.
- **Keys** are named by US-layout virtual keys. `type` sends text as Unicode, so text in any layout or language types correctly.
- **Focus:** Windows sometimes refuses to bring a window to the front. `dispatch focus` then says so; click the window or its taskbar button instead.
- **agent-desktop arguments:** when agent-desktop is an npm `.cmd` shim, its arguments go through `cmd.exe`. Text for `tree_type` and `tree_set_value` that contains `"`, `%`, `^`, `&` or `|` may arrive changed.
