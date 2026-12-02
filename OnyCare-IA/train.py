import os
from pathlib import Path
import argparse

ROOT = Path(__file__).resolve().parent
os.environ.setdefault("YOLO_CONFIG_DIR", str(ROOT / ".yolo"))

import hashlib
import torch
from ultralytics import YOLO


DATASET = ROOT / "dataset"
RUNS = ROOT / "runs" / "onycare"
RUN_NAME = "modelo_nail_3class"
SPLITS = ("train", "val", "test")
IMAGE_EXTENSIONS = {".bmp", ".jpeg", ".jpg", ".png", ".tif", ".tiff", ".webp"}


def image_hash(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as image_file:
        for chunk in iter(lambda: image_file.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def validate_dataset() -> None:
    if not DATASET.is_dir():
        raise FileNotFoundError(
            f"No se encontró {DATASET}. Ejecuta primero prepare_dataset.py."
        )

    split_classes: dict[str, set[str]] = {}
    seen_images: dict[str, tuple[str, str, Path]] = {}
    for split in SPLITS:
        split_path = DATASET / split
        if not split_path.is_dir():
            raise FileNotFoundError(f"Falta la carpeta requerida: {split_path}")

        class_dirs = sorted(path for path in split_path.iterdir() if path.is_dir())
        classes = {path.name for path in class_dirs}
        if not classes:
            raise ValueError(f"No hay carpetas de clases en {split_path}")
        split_classes[split] = classes

        for class_dir in class_dirs:
            images = [
                path
                for path in class_dir.iterdir()
                if path.is_file() and path.suffix.lower() in IMAGE_EXTENSIONS
            ]
            if not images:
                raise ValueError(f"No hay imágenes en {class_dir}")

            print(f"{split}/{class_dir.name}: {len(images)} imagen(es)")
            for image in images:
                digest = image_hash(image)
                previous = seen_images.get(digest)
                if previous and (
                    previous[0] != split or previous[1] != class_dir.name
                ):
                    old_split, old_class, old_path = previous
                    raise ValueError(
                        "La misma imagen aparece en más de una clase o división:\n"
                        f"  {old_split}/{old_class}: {old_path}\n"
                        f"  {split}/{class_dir.name}: {image}"
                    )
                seen_images[digest] = (split, class_dir.name, image)

    train_classes = split_classes["train"]
    for split, classes in split_classes.items():
        if classes != train_classes:
            raise ValueError(
                f"Las clases de {split} ({sorted(classes)}) no coinciden con "
                f"train ({sorted(train_classes)})."
            )


def latest_model() -> Path:
    candidates = [
        path
        for path in RUNS.glob(f"{RUN_NAME}*/weights/best.pt")
        if path.is_file()
    ]
    if not candidates:
        raise FileNotFoundError(f"No se encontró ningún best.pt dentro de {RUNS}.")
    return max(candidates, key=lambda path: path.stat().st_mtime)


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Entrena YOLOv8 desde cero o continúa desde el mejor modelo existente."
    )
    parser.add_argument(
        "--continue",
        dest="continue_training",
        action="store_true",
        help="Continúa el entrenamiento con el último best.pt entrenado.",
    )
    parser.add_argument(
        "--epochs",
        type=int,
        default=None,
        help="Cantidad de épocas nuevas (por defecto 20 al continuar).",
    )
    parser.add_argument(
        "--name",
        default="modelo_nail_3class-continuacion",
        help="Nombre de la nueva carpeta de resultados.",
    )
    args = parser.parse_args()

    validate_dataset()
    os.chdir(ROOT)

    device = 0 if torch.cuda.is_available() else "cpu"
    print(f"\nDispositivo seleccionado para entrenamiento: {device}")
    if device == 0:
        print(f"GPU detectada: {torch.cuda.get_device_name(0)}")

    epochs = args.epochs if args.epochs is not None else (20 if args.continue_training else 50)

    if args.continue_training:
        start_weights = latest_model()
        print(f"\nContinuando desde el modelo existente: {start_weights}")
        model = YOLO(str(start_weights))
        run_name = args.name
        learning_rate = 0.0005
    else:
        print("\nIniciando entrenamiento YOLO de clasificación desde cero...")
        model = YOLO("yolov8n-cls.pt")
        run_name = RUN_NAME
        learning_rate = 0.01

    model.train(
        data=str(DATASET),
        epochs=epochs,
        imgsz=320,
        batch=16,
        patience=8 if args.continue_training else 10,
        workers=0,
        device=device,
        project=str(RUNS),
        name=run_name,
        lr0=learning_rate,
    )

    try:
        best_weights = Path(model.trainer.best)
        if not best_weights.is_file():
            best_weights = latest_model()
    except Exception:
        best_weights = latest_model()

    print(f"\nEvaluando el conjunto test con: {best_weights}")
    best_model = YOLO(str(best_weights))
    best_model.val(
        data=str(DATASET),
        split="test",
        imgsz=320,
        batch=16,
        workers=0,
        device=device,
        project=str(RUNS),
        name="evaluacion_test",
    )
    print(f"\nEntrenamiento y evaluación terminados. Pesos óptimos: {best_weights}")


if __name__ == "__main__":
    main()
