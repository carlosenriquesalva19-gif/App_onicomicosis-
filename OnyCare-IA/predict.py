import os
from pathlib import Path

ROOT = Path(__file__).resolve().parent
os.environ.setdefault("YOLO_CONFIG_DIR", str(ROOT / ".yolo"))

import argparse
import torch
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
        description="Clasifica imágenes de uñas como healthy, onychomycosis o psoriasis."
    )
    parser.add_argument("source", help="Ruta a una imagen o carpeta de imágenes.")
    parser.add_argument(
        "--model",
        default=None,
        help="Ruta personalizada a un archivo .pt (opcional). Por defecto usa el último mejor modelo.",
    )
    args = parser.parse_args()

    source = Path(args.source).expanduser()
    if not source.is_absolute():
        source = ROOT / source
    if not source.exists():
        parser.error(f"No existe la ruta de entrada: {source}")

    model_path = Path(args.model) if args.model else latest_model()
    if not model_path.is_file():
        raise FileNotFoundError(f"No se encontró el archivo del modelo: {model_path}")

    device = 0 if torch.cuda.is_available() else "cpu"
    model = YOLO(str(model_path))
    print(f"Modelo cargado: {model_path}")
    print(f"Dispositivo de inferencia: {device}\n")

    results = model.predict(
        source=str(source),
        save=True,
        device=device,
        project=str(RUNS / "predicciones"),
        name="resultado",
    )

    for result in results:
        image_name = Path(result.path).name
        print("=" * 60)
        print(f"Imagen: {image_name}")
        if result.probs is None:
            print("  Error: El modelo no devolvió probabilidades de clasificación.")
            continue

        probs_dict = {
            model.names[i]: float(prob)
            for i, prob in enumerate(result.probs.data)
        }
        sorted_probs = sorted(probs_dict.items(), key=lambda x: x[1], reverse=True)

        top_class, top_conf = sorted_probs[0]
        print(f"Diagnóstico principal: {top_class.upper()} ({top_conf * 100:.2f}%)")
        print("Detalle de probabilidades:")
        for label, prob in sorted_probs:
            bar = "█" * int(prob * 20)
            print(f"  - {label:<16}: {prob * 100:6.2f}%  {bar}")
        print()


if __name__ == "__main__":
    main()
