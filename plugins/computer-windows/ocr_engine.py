#!/usr/bin/env python3
"""OCR for the computer-windows plugin: RapidOCR (PP-OCR models on ONNX Runtime).

win_helper.py imports make_handle() and keeps the models loaded in its own
process. handle({"image", "key"}) returns {"phrases": [{"text", "box": [x1,
y1, x2, y2], "score"}], "mode", "ms"} with boxes in image pixels. KEY names
what the image shows (a screen region); while the image for a KEY is
unchanged the last result is returned, and when only part of it changed only
that part is read again.
"""
import time


def make_handle():
    """Load the models; returns handle({"image", "key"}) -> {"phrases", ...}."""
    import cv2
    import numpy as np
    from rapidocr import RapidOCR
    from rapidocr.utils.typings import ModelType, OCRVersion

    engine = RapidOCR(params={
        "Global.log_level": "critical",
        "Global.use_cls": False,           # screen text is upright
        "Global.max_side_len": 8000,       # recognise crops at full resolution
        "Global.return_word_box": True,    # word boxes, to split far-apart words
        "Det.ocr_version": OCRVersion.PPOCRV5,
        "Det.model_type": ModelType.MOBILE,
        "Det.limit_type": "max",           # detect on at most 2560 px...
        "Det.limit_side_len": 2560,        # ...boxes map back to the full image
        "Det.thresh": 0.2,                 # faint grey labels on light backgrounds
        "Det.box_thresh": 0.4,
        "EngineConfig.onnxruntime.intra_op_num_threads": 8,
    })
    cache = {}  # key -> (image, phrases)

    def read(img, ox=0, oy=0):
        r = engine(img)
        out = []
        words = r.word_results if r.word_results else None
        for i, (txt, box, score) in enumerate(zip(r.txts or (), r.boxes if r.boxes is not None else (), r.scores or ())):
            parts = []
            if words and i < len(words) and words[i]:
                for w in words[i]:
                    wt, _, wb = w[0], w[1], w[2]
                    if wt.strip():
                        xs, ys = [p[0] for p in wb], [p[1] for p in wb]
                        parts.append([wt, min(xs), min(ys), max(xs), max(ys)])
            if not parts:
                xs, ys = [p[0] for p in box], [p[1] for p in box]
                parts = [[txt, min(xs), min(ys), max(xs), max(ys)]]
            # Words further apart than about a space are separate phrases
            # (two buttons the detector saw as one line).
            parts.sort(key=lambda p: p[1])
            cur = None
            for wt, x1, y1, x2, y2 in parts:
                h = y2 - y1
                if cur and x1 - cur["box"][2] <= max(h, cur["box"][3] - cur["box"][1]) * 0.9:
                    sep = "" if (wt[:1].isascii() and not wt[:1].isalnum()) else " "
                    cur["text"] += sep + wt
                    b = cur["box"]
                    cur["box"] = [min(b[0], x1), min(b[1], y1), max(b[2], x2), max(b[3], y2)]
                else:
                    cur = {"text": wt, "box": [x1, y1, x2, y2], "score": float(score)}
                    out.append(cur)
        for p in out:
            p["text"] = p["text"].strip()
            p["box"] = [int(p["box"][0] + ox), int(p["box"][1] + oy), int(p["box"][2] + ox), int(p["box"][3] + oy)]
        return [p for p in out if p["text"]]

    def handle(req):
        t = time.perf_counter()
        try:
            img = cv2.imdecode(np.fromfile(req["image"], dtype=np.uint8), cv2.IMREAD_COLOR)
        except OSError:
            img = None
        if img is None:
            return {"error": "cannot read " + req["image"]}
        key = req.get("key") or ""
        prev = cache.get(key)
        mode = "full"
        if prev is not None and prev[0].shape == img.shape:
            diff = np.any(prev[0] != img, axis=2)
            rows, cols = np.flatnonzero(diff.any(axis=1)), np.flatnonzero(diff.any(axis=0))
            if rows.size == 0:
                phrases, mode = prev[1], "unchanged"
            else:
                h, w = diff.shape
                pad = 24
                x1, x2 = max(0, cols[0] - pad), min(w, cols[-1] + 1 + pad)
                y1, y2 = max(0, rows[0] - pad), min(h, rows[-1] + 1 + pad)
                # Grow the region over any old phrase it touches, so a line is
                # never read half in and half out.
                for _ in range(3):
                    grown = False
                    for p in prev[1]:
                        b = p["box"]
                        if b[0] < x2 and x1 < b[2] and b[1] < y2 and y1 < b[3]:
                            nx1, ny1 = min(x1, b[0] - 4), min(y1, b[1] - 4)
                            nx2, ny2 = max(x2, b[2] + 4), max(y2, b[3] + 4)
                            if (nx1, ny1, nx2, ny2) != (x1, y1, x2, y2):
                                x1, y1, x2, y2 = max(0, nx1), max(0, ny1), min(w, nx2), min(h, ny2)
                                grown = True
                    if not grown:
                        break
                if (x2 - x1) * (y2 - y1) < 0.5 * w * h:
                    keep = [p for p in prev[1] if not (p["box"][0] < x2 and x1 < p["box"][2]
                                                      and p["box"][1] < y2 and y1 < p["box"][3])]
                    phrases = keep + read(img[y1:y2, x1:x2], x1, y1)
                    mode = "partial [%d, %d, %d, %d]" % (x1, y1, x2, y2)
                else:
                    phrases = read(img)
        else:
            phrases = read(img)
        cache.pop(key, None)
        cache[key] = (img, phrases)
        if len(cache) > 3:  # a 4K frame is 24 MB
            cache.pop(next(iter(cache)))
        return {"phrases": phrases, "mode": mode, "ms": round((time.perf_counter() - t) * 1000)}

    return handle
