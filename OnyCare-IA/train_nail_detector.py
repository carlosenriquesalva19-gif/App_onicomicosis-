import argparse
import os
from pathlib import Path

ROOT = Path(__file__).resolve().parent
os.environ.setdefault("YOLO_CONFIG_DIR", str(ROOT / ".yolo"))

import torch
from ultralytics import YOLO


DATASET = ROOT / "nail_detection_dataset"
RUNS = ROOT / "runs" / "detection"
IMAGE_EXTENSIONS = {".bmp", ".jpeg", ".jpg", ".png", ".tif", ".tiff", ".webp"}
SPLITS = ("train", "val", "test")


def image_files(split: str) -> list[Path]:
    return sorted(
        path
        for path in (DATASET / "images" / split).rglob("*")
        if path.is_file() and path.suffix.lower() in IMAGE_EXTENSIONS
    )


def validate_dataset() -> None:
    for split in SPLITS:
        images = image_files(split)
        if not images:
            raise FileNotFoundError(
                f"Falta preparar la partición «{split}» del detector. "
                "Ejecuta annotate_nails.py y anota todas las fotos de "
                "train, val y test antes de entrenar."
            )

        for image in images:
            relative = image.relative_to(DATASET / "images" / split)
            label = DATASET / "labels" / split / relative.with_suffix(".txt")
            if not label.is_file():
                raise FileNotFoundError(
                    f"Falta anotar {image}. Etiqueta esperada: {label}"
                )
            for line_number, line in enumerate(
                label.read_text(encoding="utf-8").splitlines(), start=1
            ):
                values = line.split()
                if len(values) != 5 or values[0] != "0":
                    raise ValueError(
                        f"Etiqueta YOLO inválida en {label}:{line_number}. "
                        "Usa: 0 centro_x centro_y ancho alto."
                    )
                try:
                    box = [float(value) for value in values[1:]]
                except ValueError as error:
                    raise ValueError(
                        f"Coordenadas no numéricas en {label}:{line_number}."
                    ) from error
                center_x, center_y, width, height = box
                if not (
                    0 <= center_x <= 1
                    and 0 <= center_y <= 1
                    and 0 < width <= 1
                    and 0 < height <= 1
                    and center_x - width / 2 >= 0
                    and center_y - height / 2 >= 0
                    and center_x + width / 2 <= 1
                    and center_y + height / 2 <= 1
                ):
                    raise ValueError(
                        f"Caja fuera de la imagen en {label}:{line_number}."
                    )
        print(f"{split}: {len(images)} imagen(es) anotadas")


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Entrena un detector YOLO de una clase: nail."
    )
    parser.add_argument("--epochs", type=int, default=80)
    parser.add_argument("--imgsz", type=int, default=640)
    parser.add_argument("--batch", type=int, default=8)
    parser.add_argument("--model", default="yolov8n.pt")
    parser.add_argument("--name", default="detector_unas")
    args = parser.parse_args()

    validate_dataset()
    model_path = Path(args.model)
    if not model_path.is_absolute():
        model_path = ROOT / model_path
    model = YOLO(str(model_path) if model_path.is_file() else args.model)
    device = 0 if torch.cuda.is_available() else "cpu"
    print(f"Entrenando detector en {device}; pesos iniciales: {args.model}")
    model.train(
        data=str(DATASET / "data.yaml"),
        epochs=args.epochs,
        imgsz=args.imgsz,
        batch=args.batch,
        patience=15,
        workers=0,
        device=device,
        project=str(RUNS),
        name=args.name,
    )

    best_weights = Path(model.trainer.best)
    if not best_weights.is_file():
        raise FileNotFoundError(
            f"YOLO no generó los mejores pesos esperados: {best_weights}"
        )
    print(f"Evaluando test con {best_weights}")
    YOLO(str(best_weights)).val(
        data=str(DATASET / "data.yaml"),
        split="test",
        imgsz=args.imgsz,
        batch=args.batch,
        workers=0,
        device=device,
        project=str(RUNS),
        name=f"{args.name}_test",
    )
    print(f"Detector entrenado: {best_weights}")


if __name__ == "__main__":
    main()
