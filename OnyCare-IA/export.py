import os
from pathlib import Path

ROOT = Path(__file__).resolve().parent
os.environ.setdefault("YOLO_CONFIG_DIR", str(ROOT / ".yolo"))

import argparse
from ultralytics import YOLO

RUNS = ROOT / "runs" / "onycare"
RUN_NAME = "modelo_nail_3class"


def latest_model() -> Path:
    candidates = [
        path
        for path in RUNS.glob(f"{RUN_NAME}*/weights/best.pt")
        if path.is_file()
    ]
    if not candidates:
        raise FileNotFoundError(
            "No se encontró un modelo entrenado. Ejecuta primero train.py."
        )
    return max(candidates, key=lambda path: path.stat().st_mtime)


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Exporta el modelo entrenado a formatos ligeros para producción (ONNX, etc.)."
    )
    parser.add_argument(
        "--model",
        default=None,
        help="Ruta al archivo .pt (opcional). Por defecto usa el último mejor modelo.",
    )
    parser.add_argument(
        "--format",
        default="onnx",
        choices=["onnx", "torchscript", "tflite", "engine"],
        help="Formato de exportación (por defecto: onnx).",
    )
    parser.add_argument(
        "--imgsz",
        type=int,
        default=320,
        help="Tamaño de imagen para la exportación (por defecto: 320).",
    )
    args = parser.parse_args()

    model_path = Path(args.model) if args.model else latest_model()
    if not model_path.is_file():
        raise FileNotFoundError(f"No existe el archivo: {model_path}")

    print(f"Cargando modelo: {model_path}")
    model = YOLO(str(model_path))

    print(f"Exportando a formato '{args.format}' con resolución {args.imgsz}x{args.imgsz}...")
    exported_path = model.export(
        format=args.format,
        imgsz=args.imgsz,
        dynamic=False,
        simplify=True,
    )

    exported_file = Path(exported_path)
    if exported_file.is_file():
        size_mb = exported_file.stat().st_size / (1024 * 1024)
        print(f"\n¡Exportación exitosa!")
        print(f"Archivo generado: {exported_file.resolve()}")
        print(f"Tamaño: {size_mb:.2f} MB")
    else:
        print(f"Exportación finalizada en: {exported_path}")


if __name__ == "__main__":
    main()
