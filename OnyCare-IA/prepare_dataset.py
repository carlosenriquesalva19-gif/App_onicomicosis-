import hashlib
import random
import shutil
from pathlib import Path


ROOT = Path(__file__).resolve().parent
SOURCE = ROOT / "nail_disease_dataset"
OUTPUT = ROOT / "dataset"
IMAGE_EXTENSIONS = {".bmp", ".jpeg", ".jfif", ".jpg", ".png", ".tif", ".tiff", ".webp"}
VALIDATION_FRACTION = 0.15
SEED = 42


def image_hash(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as image_file:
        for chunk in iter(lambda: image_file.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def images_in(class_dir: Path) -> list[Path]:
    return sorted(
        path
        for path in class_dir.iterdir()
        if path.is_file() and path.suffix.lower() in IMAGE_EXTENSIONS
    )


def copy_image(source: Path, destination_dir: Path) -> None:
    destination_dir.mkdir(parents=True, exist_ok=True)
    suffix = ".jpg" if source.suffix.lower() == ".jfif" else source.suffix.lower()
    destination = destination_dir / f"{source.stem}{suffix}"
    if destination.exists():
        raise FileExistsError(f"El destino ya existe: {destination}")
    shutil.copy2(source, destination)


def main() -> None:
    train_dir = SOURCE / "train"
    test_dir = SOURCE / "test"
    if not train_dir.is_dir() or not test_dir.is_dir():
        raise FileNotFoundError(
            f"Se requieren las carpetas train y test dentro de {SOURCE}"
        )
    if OUTPUT.exists():
        raise FileExistsError(
            f"Ya existe {OUTPUT}; no se sobrescribió para proteger los datos."
        )

    train_classes = {path.name for path in train_dir.iterdir() if path.is_dir()}
    test_classes = {path.name for path in test_dir.iterdir() if path.is_dir()}
    if not train_classes or train_classes != test_classes:
        raise ValueError(
            f"Las clases de train y test deben coincidir. "
            f"train={sorted(train_classes)}, test={sorted(test_classes)}"
        )

    test_hashes: dict[str, tuple[str, Path]] = {}
    test_images: dict[str, list[Path]] = {class_name: [] for class_name in test_classes}
    for class_name in sorted(test_classes):
        for image in images_in(test_dir / class_name):
            digest = image_hash(image)
            previous = test_hashes.get(digest)
            if previous:
                if previous[0] != class_name:
                    raise ValueError(
                        "Una imagen idéntica tiene etiquetas distintas en test:\n"
                        f"  {previous[1]}\n  {image}"
                    )
                print(f"Se omitirá copia duplicada de test: {image}")
                continue
            test_hashes[digest] = (class_name, image)
            test_images[class_name].append(image)

    train_images: dict[str, list[Path]] = {class_name: [] for class_name in train_classes}
    train_hashes: dict[str, tuple[str, Path]] = {}
    excluded_duplicates = 0
    for class_name in sorted(train_classes):
        for image in images_in(train_dir / class_name):
            digest = image_hash(image)
            if digest in test_hashes:
                print(f"Se excluirá del entrenamiento porque también está en test: {image}")
                excluded_duplicates += 1
                continue
            previous = train_hashes.get(digest)
            if previous:
                if previous[0] != class_name:
                    raise ValueError(
                        "Una imagen idéntica tiene etiquetas distintas en train:\n"
                        f"  {previous[1]}\n  {image}"
                    )
                print(f"Se omitirá copia duplicada de train: {image}")
                continue
            train_hashes[digest] = (class_name, image)
            train_images[class_name].append(image)

    for class_name, images in train_images.items():
        if len(images) < 2 or not test_images[class_name]:
            raise ValueError(f"No hay suficientes imágenes para la clase {class_name}.")

    for class_name in sorted(train_classes):
        images = train_images[class_name].copy()
        random.Random(SEED).shuffle(images)
        validation_count = max(1, round(len(images) * VALIDATION_FRACTION))
        validation_images = images[:validation_count]
        remaining_train_images = images[validation_count:]

        for image in remaining_train_images:
            copy_image(image, OUTPUT / "train" / class_name)
        for image in validation_images:
            copy_image(image, OUTPUT / "val" / class_name)
        for image in test_images[class_name]:
            copy_image(image, OUTPUT / "test" / class_name)

    print(f"\nDataset preparado en: {OUTPUT}")
    print(f"Copias exactas de train excluidas por aparecer en test: {excluded_duplicates}")
    for split in ("train", "val", "test"):
        print(f"\n{split}:")
        for class_name in sorted(train_classes):
            count = len(images_in(OUTPUT / split / class_name))
            print(f"  {class_name}: {count}")


if __name__ == "__main__":
    main()
