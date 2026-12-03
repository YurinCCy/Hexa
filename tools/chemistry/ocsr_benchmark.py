"""Run a local OCSR model over the same crop manifest used by benchmark.mjs."""

import argparse
import json
import math
import re
import sys
from pathlib import Path
from tempfile import TemporaryDirectory
from time import perf_counter

from PIL import Image, ImageOps


def prepare_crop(image_path, crop, space, output):
    with Image.open(image_path) as original:
        image = ImageOps.exif_transpose(original).convert("RGBA")
        if crop:
            width, height = space
            x0, y0, x1, y1 = crop
            bounds = (
                math.floor(x0 / width * image.width),
                math.floor(y0 / height * image.height),
                math.ceil(x1 / width * image.width),
                math.ceil(y1 / height * image.height),
            )
            image = image.crop(bounds)
        background = Image.new("RGB", image.size, "white")
        background.paste(image, mask=image.getchannel("A"))
        background.save(output)


def load_model(engine, checkpoint):
    if engine == "molparser-mobile-v2":
        import cv2
        import numpy as np
        import onnxruntime as ort

        options = ort.SessionOptions()
        options.intra_op_num_threads = 2
        options.inter_op_num_threads = 1
        encoder = ort.InferenceSession(str(checkpoint / "encoder.onnx"), sess_options=options)
        decoder = ort.InferenceSession(str(checkpoint / "decoder.onnx"), sess_options=options)
        tokens = json.loads((checkpoint / "tokens.json").read_text(encoding="utf-8"))
        mean = np.array([0.485, 0.456, 0.406], dtype=np.float32)
        std = np.array([0.229, 0.224, 0.225], dtype=np.float32)

        def predict(path):
            with Image.open(path) as picture:
                rgb = np.asarray(picture.convert("RGB"))
            rgb = cv2.resize(rgb, (384, 384), interpolation=cv2.INTER_LINEAR).astype(np.float32)
            image = ((rgb / 255 - mean) / std).transpose(2, 0, 1)[None]
            cross, = encoder.run(None, {"image": image})
            past = np.empty((12, 1, 4, 0, 48), dtype=np.float32)
            token = 0
            pieces = []
            for _ in range(383):
                logits, past = decoder.run(None, {
                    "token": np.array([[token]], dtype=np.int64), "past": past, "cross": cross,
                })
                token = int(logits.argmax())
                if token == 2:
                    smiles = "".join(pieces).removesuffix("<sep>")
                    if re.fullmatch(r"[A-Za-z0-9@+\-\[\]()=#$%./\\:]{1,400}", smiles):
                        return smiles
                    return None
                if token < 4:
                    return None
                pieces.append(tokens[token])
                if sum(map(len, pieces)) > 405:
                    return None
            return None
    elif engine == "molscribe":
        import torch
        from molscribe import MolScribe

        model = MolScribe(str(checkpoint), device=torch.device("cpu"))

        def predict(path):
            return model.predict_image_file(str(path))["smiles"]
    else:
        from DECIMER import load_models, predict_SMILES

        hand_drawn = engine == "decimer-hand-drawn"
        load_models(printed=not hand_drawn, hand_drawn=hand_drawn)

        def predict(path):
            return predict_SMILES(str(path), hand_drawn=hand_drawn)
    return predict


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("engine", choices=("decimer", "decimer-hand-drawn", "molscribe", "molparser-mobile-v2"))
    parser.add_argument("output", type=Path)
    parser.add_argument("--manifest", type=Path,
                        default=Path(__file__).parent / "fixtures" / "structures.json")
    parser.add_argument("--checkpoint", type=Path, help="MolScribe checkpoint or MolParser ONNX directory")
    args = parser.parse_args()
    if args.engine == "molscribe" and not (args.checkpoint and args.checkpoint.is_file()):
        parser.error("MolScribe requires an existing --checkpoint file")
    if args.engine == "molparser-mobile-v2" and not (args.checkpoint and args.checkpoint.is_dir()):
        parser.error("MolParser-Mobile V2 requires the exported ONNX directory")
    manifest = json.loads(args.manifest.read_text(encoding="utf-8"))
    args.output.parent.mkdir(parents=True, exist_ok=True)
    try:
        import psutil
        process = psutil.Process()
    except ImportError:
        process = None

    start = perf_counter()
    predict = load_model(args.engine, args.checkpoint)
    init_ms = round((perf_counter() - start) * 1000)
    predictions = {}
    with TemporaryDirectory(dir=args.output.parent) as directory:
        image = Path(directory) / "crop.png"
        for case in manifest["cases"]:
            prepare_crop(args.manifest.parent / case["image"], case.get("crop"),
                         manifest.get("cropSpace"), image)
            started = perf_counter()
            item = {"smiles": None}
            try:
                item["smiles"] = predict(image)
            except Exception as error:
                item["error"] = type(error).__name__
            item["milliseconds"] = round((perf_counter() - started) * 1000)
            if process:
                item["rssBytes"] = process.memory_info().rss
            predictions[case["id"]] = item
            print(f'{args.engine} {case["id"]} {item["milliseconds"]} ms', file=sys.stderr)
    args.output.write_text(json.dumps(predictions, ensure_ascii=False, indent=2) + "\n",
                           encoding="utf-8")
    print(json.dumps({"engine": args.engine, "initializationMilliseconds": init_ms,
                      "images": len(predictions),
                      "wallMilliseconds": round((perf_counter() - start) * 1000)}))


if __name__ == "__main__":
    main()
