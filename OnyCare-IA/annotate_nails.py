import argparse
import math
from pathlib import Path
import tkinter as tk
from tkinter import ttk

from PIL import Image, ImageOps, ImageTk


ROOT = Path(__file__).resolve().parent
DEFAULT_SOURCE = ROOT / "dataset"
OUTPUT = ROOT / "nail_detection_dataset"
SPLITS = ("train", "val", "test")
IMAGE_EXTENSIONS = {".bmp", ".jpeg", ".jpg", ".png", ".tif", ".tiff", ".webp"}
CANVAS_WIDTH = 1000
CANVAS_HEIGHT = 650


class NailAnnotator:
    def __init__(
        self, source: Path, split: str, unlabeled_only: bool = False
    ) -> None:
        self.source = source.resolve()
        self.output = OUTPUT
        self.entries = self._find_images(split, unlabeled_only)
        if not self.entries:
            message = (
                "No quedan imágenes pendientes de anotación."
                if unlabeled_only
                else f"No se encontraron imágenes en {self.source}"
            )
            raise FileNotFoundError(message)

        self.root = tk.Tk()
        self.root.title("OnyCare-IA · Anotar uñas para YOLO")
        self.root.geometry("1100x790")
        self.root.minsize(800, 620)

        self.index = 0
        self.original: Image.Image | None = None
        self.photo: ImageTk.PhotoImage | None = None
        self.scale = 1.0
        self.image_left = 0.0
        self.image_top = 0.0
        self.boxes: list[tuple[float, float, float, float]] = []
        self.start: tuple[float, float] | None = None
        self.preview_box: int | None = None

        self.instruction = ttk.Label(
            self.root,
            text="Dibuja una caja alrededor de la uña, no de todo el dedo. "
            "Usa «Sin uña» solo si la imagen no contiene ninguna.",
            anchor="center",
            padding=10,
        )
        self.instruction.pack(fill="x")

        self.canvas = tk.Canvas(
            self.root,
            width=CANVAS_WIDTH,
            height=CANVAS_HEIGHT,
            background="#202832",
            highlightthickness=0,
        )
        self.canvas.pack(fill="both", expand=True, padx=10, pady=4)
        self.canvas.bind("<ButtonPress-1>", self._start_box)
        self.canvas.bind("<B1-Motion>", self._drag_box)
        self.canvas.bind("<ButtonRelease-1>", self._finish_box)

        self.path_label = ttk.Label(self.root, anchor="center", padding=5)
        self.path_label.pack(fill="x")
        self.status = ttk.Label(self.root, anchor="center", padding=5)
        self.status.pack(fill="x")

        controls = ttk.Frame(self.root, padding=8)
        controls.pack(fill="x")
        ttk.Button(controls, text="Anterior", command=self.previous).pack(
            side="left", padx=4
        )
        ttk.Button(controls, text="Saltar", command=self.next_image).pack(
            side="left", padx=4
        )
        ttk.Button(
            controls, text="Sin uña", command=self.save_negative
        ).pack(side="left", padx=4)
        ttk.Button(
            controls, text="Deshacer caja", command=self.undo_box
        ).pack(side="left", padx=4)
        ttk.Button(
            controls, text="Guardar y siguiente", command=self.save_and_next
        ).pack(side="right", padx=4)

        self.root.bind("<Left>", lambda _: self.previous())
        self.root.bind("<Right>", lambda _: self.next_image())
        self.root.bind("<Return>", lambda _: self.save_and_next())
        self.root.after_idle(self._show_image)

    def _find_images(self, split: str, unlabeled_only: bool = False) -> list[Path]:
        roots = (
            [self.source / split]
            if split != "all"
            else [self.source / name for name in SPLITS]
        )
        images = sorted(
            [
                path
                for folder in roots
                if folder.is_dir()
                for path in sorted(folder.rglob("*"), key=lambda item: str(item).lower())
                if path.is_file() and path.suffix.lower() in IMAGE_EXTENSIONS
            ],
            key=lambda path: (
                SPLITS.index(path.relative_to(self.source).parts[0]),
                str(path).lower(),
            ),
        )
        if unlabeled_only:
            images = [
                image
                for image in images
                if not self._label_is_valid(self._target_paths(image)[1])
            ]
        return images

    @staticmethod
    def _label_is_valid(label_path: Path) -> bool:
        if not label_path.is_file():
            return False
        for line in label_path.read_text(encoding="utf-8").splitlines():
            values = line.split()
            if len(values) != 5 or values[0] != "0":
                return False
            try:
                center_x, center_y, width, height = map(float, values[1:])
            except ValueError:
                return False
            if not all(
                math.isfinite(value)
                for value in (center_x, center_y, width, height)
            ) or not (
                0 <= center_x <= 1
                and 0 <= center_y <= 1
                and 0 < width <= 1
                and 0 < height <= 1
                and center_x - width / 2 >= 0
                and center_y - height / 2 >= 0
                and center_x + width / 2 <= 1
                and center_y + height / 2 <= 1
            ):
                return False
        return True

    def _target_paths(self, source_image: Path) -> tuple[Path, Path]:
        relative = source_image.relative_to(self.source)
        image_path = self.output / "images" / relative
        label_path = self.output / "labels" / relative.with_suffix(".txt")
        return image_path, label_path

    def _copy_image_if_needed(self, source_image: Path) -> Path:
        image_path, _ = self._target_paths(source_image)
        if not image_path.exists():
            image_path.parent.mkdir(parents=True, exist_ok=True)
            with Image.open(source_image) as original:
                normalized = ImageOps.exif_transpose(original).convert("RGB")
                normalized.save(image_path)
        return image_path

    def _show_image(self) -> None:
        source_image = self.entries[self.index]
        image_path = self._copy_image_if_needed(source_image)
        with Image.open(image_path) as image:
            self.original = image.convert("RGB")
        image_width, image_height = self.original.size
        canvas_width = max(self.canvas.winfo_width(), 1)
        canvas_height = max(self.canvas.winfo_height(), 1)
        self.scale = min(
            canvas_width / image_width,
            canvas_height / image_height,
        )
        display_width = max(1, round(image_width * self.scale))
        display_height = max(1, round(image_height * self.scale))
        self.image_left = (canvas_width - display_width) / 2
        self.image_top = (canvas_height - display_height) / 2
        resized = self.original.resize(
            (display_width, display_height), Image.Resampling.LANCZOS
        )
        self.photo = ImageTk.PhotoImage(resized)
        self.canvas.delete("all")
        self.canvas.create_image(
            self.image_left,
            self.image_top,
            anchor="nw",
            image=self.photo,
        )
        self.boxes = self._load_boxes(source_image)
        for box in self.boxes:
            self._draw_box(box)

        relative = source_image.relative_to(self.source)
        _, label_path = self._target_paths(source_image)
        self.path_label.configure(text=f"{relative}  ·  etiqueta: {label_path}")
        self.status.configure(
            text=f"Imagen {self.index + 1} de {len(self.entries)}"
            f"  |  Dibujadas: {self._labeled_count()}"
            f"  |  Arrastra sobre la uña para crear o reemplazar la caja."
        )

    def _load_boxes(
        self, source_image: Path
    ) -> list[tuple[float, float, float, float]]:
        _, label_path = self._target_paths(source_image)
        if not label_path.is_file():
            return []
        lines = label_path.read_text(encoding="utf-8").strip().splitlines()
        boxes = []
        image_width, image_height = self.original.size
        for line in lines:
            values = line.split()
            if len(values) != 5 or values[0] != "0":
                continue
            center_x, center_y, width, height = (
                float(value) for value in values[1:]
            )
            boxes.append(
                (
                    (center_x - width / 2) * image_width,
                    (center_y - height / 2) * image_height,
                    (center_x + width / 2) * image_width,
                    (center_y + height / 2) * image_height,
                )
            )
        return boxes

    def _draw_box(self, box: tuple[float, float, float, float]) -> None:
        x1, y1, x2, y2 = box
        self.canvas.create_rectangle(
            self.image_left + x1 * self.scale,
            self.image_top + y1 * self.scale,
            self.image_left + x2 * self.scale,
            self.image_top + y2 * self.scale,
            outline="#18d18b",
            width=3,
        )

    def _canvas_point(self, event: tk.Event) -> tuple[float, float] | None:
        image_width, image_height = self.original.size
        x = (event.x - self.image_left) / self.scale
        y = (event.y - self.image_top) / self.scale
        if x < 0 or y < 0 or x > image_width or y > image_height:
            return None
        return x, y

    def _start_box(self, event: tk.Event) -> None:
        point = self._canvas_point(event)
        if point is None:
            return
        self.start = point
        self.box = None
        self.preview_box = self.canvas.create_rectangle(
            self.image_left + point[0] * self.scale,
            self.image_top + point[1] * self.scale,
            self.image_left + point[0] * self.scale,
            self.image_top + point[1] * self.scale,
            outline="#18d18b",
            width=3,
        )

    def _drag_box(self, event: tk.Event) -> None:
        if self.start is None or self.preview_box is None:
            return
        point = self._canvas_point(event)
        if point is None:
            return
        self.canvas.coords(
            self.preview_box,
            self.image_left + self.start[0] * self.scale,
            self.image_top + self.start[1] * self.scale,
            self.image_left + point[0] * self.scale,
            self.image_top + point[1] * self.scale,
        )

    def _finish_box(self, event: tk.Event) -> None:
        if self.start is None:
            return
        point = self._canvas_point(event)
        if point is None:
            point = self.start
        x1, x2 = sorted((self.start[0], point[0]))
        y1, y2 = sorted((self.start[1], point[1]))
        preview_box = self.preview_box
        self.start = None
        self.preview_box = None
        if x2 - x1 < 4 or y2 - y1 < 4:
            if preview_box is not None:
                self.canvas.delete(preview_box)
            return
        self.boxes.append((x1, y1, x2, y2))
        self._write_label(self.boxes)
        self._show_image()

    def _write_label(
        self, boxes: list[tuple[float, float, float, float]]
    ) -> None:
        source_image = self.entries[self.index]
        self._copy_image_if_needed(source_image)
        _, label_path = self._target_paths(source_image)
        label_path.parent.mkdir(parents=True, exist_ok=True)
        image_width, image_height = self.original.size
        lines = []
        for x1, y1, x2, y2 in boxes:
            x1, x2 = sorted(
                (min(max(x1, 0), image_width), min(max(x2, 0), image_width))
            )
            y1, y2 = sorted(
                (min(max(y1, 0), image_height), min(max(y2, 0), image_height))
            )
            center_x = round(((x1 + x2) / 2) / image_width, 6)
            center_y = round(((y1 + y2) / 2) / image_height, 6)
            width = round((x2 - x1) / image_width, 6)
            height = round((y2 - y1) / image_height, 6)
            width = min(
                width,
                math.floor(2 * min(center_x, 1 - center_x) * 1_000_000)
                / 1_000_000,
            )
            height = min(
                height,
                math.floor(2 * min(center_y, 1 - center_y) * 1_000_000)
                / 1_000_000,
            )
            lines.append(
                f"0 {center_x:.6f} {center_y:.6f} {width:.6f} {height:.6f}"
            )
        label_path.write_text("\n".join(lines), encoding="utf-8")
        self._write_dataset_yaml()

    def _write_dataset_yaml(self) -> None:
        yaml_path = self.output / "data.yaml"
        yaml_path.write_text(
            f"path: {self.output.as_posix()}\n"
            "train: images/train\n"
            "val: images/val\n"
            "test: images/test\n"
            "names:\n"
            "  0: nail\n",
            encoding="utf-8",
        )

    def _labeled_count(self) -> int:
        return sum(
            self._target_paths(image)[1].is_file() for image in self.entries
        )

    def save_and_next(self) -> None:
        if not self.boxes:
            self.status.configure(
                text="Dibuja una caja alrededor de cada uña visible, o pulsa «Sin uña»."
            )
            return
        self._write_label(self.boxes)
        self.next_image()

    def save_negative(self) -> None:
        self._write_label([])
        self.next_image()

    def undo_box(self) -> None:
        if not self.boxes:
            return
        self.boxes.pop()
        if self.boxes:
            self._write_label(self.boxes)
        else:
            _, label_path = self._target_paths(self.entries[self.index])
            if label_path.exists():
                label_path.unlink()
        self._show_image()

    def next_image(self) -> None:
        if self.index < len(self.entries) - 1:
            self.index += 1
            self._show_image()

    def previous(self) -> None:
        if self.index > 0:
            self.index -= 1
            self._show_image()

    def run(self) -> None:
        self.root.mainloop()


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Dibuja cajas alrededor de uñas y guarda etiquetas YOLO."
    )
    parser.add_argument(
        "--source",
        type=Path,
        default=DEFAULT_SOURCE,
        help="Dataset de clasificación existente (por defecto: dataset).",
    )
    parser.add_argument(
        "--split",
        choices=(*SPLITS, "all"),
        default="all",
        help="Partición a anotar; all recorre train, val y test.",
    )
    parser.add_argument(
        "--unlabeled-only",
        action="store_true",
        help="Abre imágenes sin etiqueta o con coordenadas YOLO inválidas.",
    )
    args = parser.parse_args()
    NailAnnotator(args.source, args.split, args.unlabeled_only).run()


if __name__ == "__main__":
    main()
