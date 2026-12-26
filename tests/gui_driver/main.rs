//! bone's desktop app without a window, for the catalog's A/B journeys (tests/ab.py).
//!
//!   catalog-gui-driver SOCKET CONFIG_DIR CWD WIDTH HEIGHT
//!
//! Connects the desktop UI to the core listening at SOCKET, as `bone --gui
//! --connect` does, then reads one JSON command per line on stdin and answers
//! each with one line on stdout: {"reply": ...} or {"reply": null, "error": ...}.
//! build.sh builds it inside a copy of bone3 at the core's own commit.
//!
//! Commands, {"op": ...}:
//!   screen {ms?}   let the core's messages in until it is quiet for ms (20),
//!                  draw a frame and answer {items, errors}: everything the frame
//!                  paints, in paint order, and the desktop Lua's errors
//!   key {key, ctrl?, alt?, shift?, text?}
//!                  a keypress as the window sends it: the key down, the text it
//!                  types (text), the key up. key is Enter, Escape, Tab, Backspace,
//!                  Space, Insert, Delete, Home, End, PageUp, PageDown, Up, Down,
//!                  Left, Right, F1..F24 or one character
//!   text {text}    text from the input method alone
//!   paste {text}
//!   click {x, y} | click {text}   a left click; with text, at the center of
//!                  the first painted text that contains it
//!   right_click, hover, press, release   the same targets: a right click, the
//!                  pointer moved there, the left button down and up there
//!   wheel {dy, dx?, x?, y?}
//!   resize {width, height}
//!   eval {lua}     a Lua expression in the desktop UI; answers {value}
//! Every command but screen and eval draws a frame after it, as the window
//! does after an event.

use std::time::Duration;

use bone_gui::backend::Shape;
use bone_gui::backend::text::Job;
use bone_gui::{GuiOptions, Headless, InputEvent, Key, Modifiers};
use serde_json::{Value, json};
use tokio::io::{AsyncBufReadExt, BufReader};

#[tokio::main(flavor = "multi_thread")]
async fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let [socket, config, cwd, width, height] = args.as_slice() else {
        fail("usage: catalog-gui-driver SOCKET CONFIG_DIR CWD WIDTH HEIGHT");
    };
    let size = |s: &str| {
        s.parse::<f32>()
            .unwrap_or_else(|_| fail(&format!("not a size: {s}")))
    };
    let conn = bone_proto::client::connect(socket)
        .await
        .unwrap_or_else(|e| fail(&format!("{socket}: {e}")));
    let opts = GuiOptions {
        cwd: cwd.clone(),
        reconnect: None,
        config_dir: Some(config.into()),
    };
    let mut ui = Headless::start(conn, opts, size(width), size(height))
        .await
        .unwrap_or_else(|e| fail(&e));
    ui.frame();
    let mut lines = BufReader::new(tokio::io::stdin()).lines();
    while let Ok(Some(line)) = lines.next_line().await {
        let reply = match serde_json::from_str::<Value>(&line) {
            Ok(cmd) => run(&mut ui, &cmd).await,
            Err(e) => Err(format!("not a command: {line:?}: {e}")),
        };
        let out = match reply {
            Ok(v) => json!({ "reply": v }),
            Err(e) => json!({ "reply": null, "error": e }),
        };
        println!("{out}");
    }
}

fn fail(why: &str) -> ! {
    eprintln!("catalog-gui-driver: {why}");
    std::process::exit(1)
}

async fn run(ui: &mut Headless, cmd: &Value) -> Result<Value, String> {
    let s = |k: &str| cmd.get(k).and_then(Value::as_str);
    let f = |k: &str| cmd.get(k).and_then(Value::as_f64).map(|v| v as f32);
    let b = |k: &str| cmd.get(k).and_then(Value::as_bool).unwrap_or(false);
    match s("op").unwrap_or_default() {
        "screen" => {
            let quiet = f("ms").unwrap_or(20.0).max(1.0) as u64;
            ui.settle(Duration::from_millis(quiet)).await;
            return Ok(json!({ "items": items(ui), "errors": ui.gui.lua_errors() }));
        }
        "eval" => {
            let value = ui.gui.eval(s("lua").ok_or("eval: no lua")?)?;
            return Ok(json!({ "value": value }));
        }
        "key" => {
            let name = s("key").ok_or("key: no key")?;
            let key = key(name).ok_or_else(|| format!("no key {name:?}"))?;
            let mods = Modifiers {
                ctrl: b("ctrl"),
                alt: b("alt"),
                shift: b("shift"),
                logo: false,
            };
            let press = |pressed| InputEvent::Key {
                key,
                pressed,
                repeat: false,
                mods,
            };
            ui.event(press(true));
            if let Some(text) = s("text") {
                ui.text(text);
            }
            ui.event(press(false));
        }
        "text" => ui.text(s("text").ok_or("text: no text")?),
        "paste" => ui.paste(s("text").ok_or("paste: no text")?),
        op @ ("click" | "right_click" | "hover" | "press" | "release") => {
            let (x, y) = match s("text") {
                Some(text) => {
                    ui.frame();
                    ui.painted
                        .iter()
                        .find(|(t, _)| t.contains(text))
                        .map(|(_, r)| (r.center().x, r.center().y))
                        .ok_or_else(|| format!("{text:?} is not on screen"))?
                }
                None => (
                    f("x").ok_or_else(|| format!("{op}: no x"))?,
                    f("y").ok_or_else(|| format!("{op}: no y"))?,
                ),
            };
            match op {
                "click" => ui.click_at(x, y),
                "right_click" => ui.right_click_at(x, y),
                "press" | "release" => ui.button_at(x, y, op == "press"),
                _ => ui.hover_at(x, y),
            }
        }
        "wheel" => {
            if let (Some(x), Some(y)) = (f("x"), f("y")) {
                ui.hover_at(x, y);
            }
            ui.wheel(f("dx").unwrap_or(0.0), f("dy").unwrap_or(0.0));
        }
        "resize" => ui.resize(
            f("width").ok_or("resize: no width")?,
            f("height").ok_or("resize: no height")?,
        ),
        op => return Err(format!("no command {op:?}")),
    }
    ui.frame();
    Ok(json!({}))
}

fn key(name: &str) -> Option<Key> {
    Some(match name {
        "Enter" => Key::Enter,
        "Escape" => Key::Escape,
        "Tab" => Key::Tab,
        "Backspace" => Key::Backspace,
        "Space" => Key::Space,
        "Insert" => Key::Insert,
        "Delete" => Key::Delete,
        "Home" => Key::Home,
        "End" => Key::End,
        "PageUp" => Key::PageUp,
        "PageDown" => Key::PageDown,
        "Up" => Key::ArrowUp,
        "Down" => Key::ArrowDown,
        "Left" => Key::ArrowLeft,
        "Right" => Key::ArrowRight,
        _ => {
            let mut chars = name.chars();
            match (chars.next(), chars.next()) {
                (Some(c), None) => Key::Char(c.to_ascii_lowercase()),
                _ => Key::F(name.strip_prefix('F')?.parse().ok()?),
            }
        }
    })
}

/// Rounded to a tenth of a pixel, so a float's last bits never make a diff.
fn n(v: f32) -> f64 {
    (f64::from(v) * 10.0).round() / 10.0
}

macro_rules! hex {
    ($c:expr) => {{
        let c = $c;
        format!("#{:02x}{:02x}{:02x}{:02x}", c.0, c.1, c.2, c.3)
    }};
}

macro_rules! corners {
    ($c:expr) => {{
        let c = $c;
        if c.tl == 0.0 && c.tr == 0.0 && c.br == 0.0 && c.bl == 0.0 {
            String::new()
        } else {
            format!(" r{},{},{},{}", n(c.tl), n(c.tr), n(c.br), n(c.bl))
        }
    }};
}

macro_rules! paint {
    ($p:expr) => {
        match $p {
            Some(c) => hex!(c),
            None => "-".to_owned(),
        }
    };
}

fn bx(x0: f32, y0: f32, x1: f32, y1: f32) -> Value {
    json!([n(x0), n(y0), n(x1), n(y1)])
}

fn fnv(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0xcbf2_9ce4_8422_2325, |h, b| {
        (h ^ u64::from(*b)).wrapping_mul(0x0100_0000_01b3)
    })
}

fn style(s: &bone_gui::backend::RunStyle) -> String {
    let mut out = format!("{:?} {} {}", s.family, n(s.size), hex!(s.color));
    if s.italic {
        out.push_str(" italic");
    }
    if s.underline {
        out.push_str(" underline");
    }
    if s.strike {
        out.push_str(" strike");
    }
    if let Some(bg) = s.background {
        out.push_str(&format!(" bg{}", hex!(bg)));
    }
    if s.pad != 0.0 {
        out.push_str(&format!(" pad{}", n(s.pad)));
    }
    if let Some(h) = s.line_height {
        out.push_str(&format!(" lh{}", n(h)));
    }
    if s.letter_spacing != 0.0 {
        out.push_str(&format!(" ls{}", n(s.letter_spacing)));
    }
    out
}

/// Everything the last frame painted, in paint order: kind (k), bounding box
/// (box), the rest of what it looks like (d), its clip and its opacity (op,
/// when not 1); text also has its whole text and its runs (segs: [style, text]).
fn items(ui: &Headless) -> Vec<Value> {
    ui.draw
        .items
        .iter()
        .map(|item| {
            let mut v = match &item.shape {
                Shape::Text { at, text, color } => {
                    let job = text.handle.downcast_ref::<Job>();
                    let segs: Vec<Value> = match job {
                        Some(job) if !job.runs.is_empty() => job
                            .runs
                            .iter()
                            .map(|(r, st)| json!([style(st), job.text.get(r.clone()).unwrap_or("")]))
                            .collect(),
                        _ => vec![json!(["?", text.text])],
                    };
                    let mut d = paint!(color);
                    if let Some(job) = job {
                        if let Some(w) = job.wrap {
                            d.push_str(&format!(" wrap{}", n(w)));
                        }
                        if job.ellipsis {
                            d.push_str(" ellipsis");
                        }
                        d.push_str(&format!(" {:?}", job.align));
                    }
                    json!({
                        "k": "text",
                        "box": bx(at.x, at.y, at.x + text.size.x, at.y + text.size.y),
                        "d": d,
                        "text": text.text,
                        "segs": segs,
                    })
                }
                Shape::Rect { rect, corners, fill } => json!({
                    "k": "rect",
                    "box": bx(rect.min.x, rect.min.y, rect.max.x, rect.max.y),
                    "d": format!("{}{}", hex!(fill), corners!(corners)),
                }),
                Shape::Stroke { rect, corners, width, color, outside } => json!({
                    "k": "stroke",
                    "box": bx(rect.min.x, rect.min.y, rect.max.x, rect.max.y),
                    "d": format!("{} w{}{}{}", hex!(color), n(*width), corners!(corners),
                                 if *outside { " outside" } else { "" }),
                }),
                Shape::Shadow { rect, corners, offset, blur, spread, color } => json!({
                    "k": "shadow",
                    "box": bx(rect.min.x, rect.min.y, rect.max.x, rect.max.y),
                    "d": format!("{} off{},{} blur{} spread{}{}", hex!(color), n(offset.x), n(offset.y),
                                 n(*blur), n(*spread), corners!(corners)),
                }),
                Shape::Gradient { rect, corners, gradient } => json!({
                    "k": "gradient",
                    "box": bx(rect.min.x, rect.min.y, rect.max.x, rect.max.y),
                    "d": format!("{}deg {}{}", n(gradient.angle),
                                 gradient.stops.iter().map(|(at, c)| format!("{}@{}", hex!(c), n(*at)))
                                     .collect::<Vec<_>>().join(","),
                                 corners!(corners)),
                }),
                Shape::Image { rect, uv, corners, picture } => json!({
                    "k": "image",
                    "box": bx(rect.min.x, rect.min.y, rect.max.x, rect.max.y),
                    "d": format!("{}x{} #{:016x} uv{},{},{},{}{}", picture.width, picture.height,
                                 fnv(&picture.rgba), n(uv.min.x), n(uv.min.y), n(uv.max.x), n(uv.max.y),
                                 corners!(corners)),
                }),
                Shape::Circle { center, radius, fill, stroke } => json!({
                    "k": "circle",
                    "box": bx(center.x - radius, center.y - radius, center.x + radius, center.y + radius),
                    "d": format!("fill{} stroke{}", paint!(fill),
                                 stroke.map(|(w, c)| format!("{} w{}", hex!(c), n(w))).unwrap_or("-".into())),
                }),
                Shape::Path { points, closed, stroke, fill } => {
                    let x0 = points.iter().map(|p| p.x).fold(f32::INFINITY, f32::min);
                    let y0 = points.iter().map(|p| p.y).fold(f32::INFINITY, f32::min);
                    let x1 = points.iter().map(|p| p.x).fold(f32::NEG_INFINITY, f32::max);
                    let y1 = points.iter().map(|p| p.y).fold(f32::NEG_INFINITY, f32::max);
                    let (x0, y0, x1, y1) = if points.is_empty() { (0.0, 0.0, 0.0, 0.0) } else { (x0, y0, x1, y1) };
                    json!({
                        "k": "path",
                        "box": bx(x0, y0, x1, y1),
                        "d": format!("fill{} stroke{}{} [{}]", paint!(fill),
                                     stroke.map(|(w, c)| format!("{} w{}", hex!(c), n(w))).unwrap_or("-".into()),
                                     if *closed { " closed" } else { "" },
                                     points.iter().map(|p| format!("{},{}", n(p.x - x0), n(p.y - y0)))
                                         .collect::<Vec<_>>().join(" ")),
                    })
                }
            };
            v["clip"] = bx(item.clip.min.x, item.clip.min.y, item.clip.max.x, item.clip.max.y);
            if item.opacity != 1.0 {
                v["op"] = json!(n(item.opacity));
            }
            v
        })
        .collect()
}
