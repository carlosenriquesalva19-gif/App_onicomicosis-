# OnyCare-IA

Sistema de Inteligencia Artificial para la detección y clasificación de patologías ungueales (uñas) basado en **YOLOv8** (`yolov8n-cls`).

---

## Clases Diagnosticadas

1. **`healthy`**: Uñas sanas sin signos evidentes de afección ungueal.
2. **`onychomycosis`**: Onicomicosis (infección por hongos en la uña).
3. **`psoriasis`**: Psoriasis ungueal (cambios ungueales: fóveas, manchas de aceite, hiperqueratosis subungueal).

---

## Estructura del Proyecto

```text
OnyCare-IA/
│
├── nail_disease_dataset/       # Dataset fuente original (train y test por clases)
├── dataset/                    # Dataset generado automáticamente (train, val, test)
├── runs/                       # Modelos entrenados, métricas y predicciones
│   └── onycare/
│       ├── modelo_nail_3class/ # Pesos (best.pt, best.onnx) y métricas
│       └── predicciones/       # Resultados de inferencias guardadas
│
├── app.py                      # Servidor FastAPI con Dashboard Web interactivo y API REST
├── export.py                   # Exportador a formato ONNX / ligero
├── prepare_dataset.py          # Limpia duplicados y genera particiones train/val/test
├── train.py                    # Valida dataset y entrena el modelo con early stopping
├── annotate_nails.py           # Anota cajas de uñas para detección con YOLO
├── train_nail_detector.py      # Entrena un detector de una clase: nail
├── predict.py                  # CLI para clasificar una imagen o directorio completo
├── requirements.txt            # Dependencias del proyecto
└── README.md                   # Documentación general
```

---

## Guía Rápida de Uso

### 1. Activar el entorno virtual

En PowerShell:
```powershell
.\venv\Scripts\Activate.ps1
```

### 2. Dashboard Web y API REST (Nuevo)

Inicia el servidor local:
```powershell
python app.py
```
- **Dashboard Web**: Abre [http://localhost:8000](http://localhost:8000) en tu navegador para arrastrar fotos y ver el diagnóstico al instante.
- **Documentación Swagger / API REST**: Abre [http://localhost:8000/docs](http://localhost:8000/docs) para probar `POST /api/predict` (clasificación) y `POST /api/detect` (detección de uñas).
- La app usa el detector más reciente ubicado en `runs/detection/<entrenamiento>/weights/best.pt`. La cámara envía cuadros de baja resolución a `/api/detect` mientras está abierta y dibuja las cajas normalizadas en vivo; al elegir desde galería, detecta la imagen seleccionada.

### 3. Predicciones por Consola (CLI)

Para clasificar una imagen individual:
```powershell
python predict.py "dataset/test/healthy/20230609_102353.jpg"
```

Para clasificar una carpeta completa:
```powershell
python predict.py "dataset/test/healthy"
```

### 4. Exportar a ONNX (Para Móvil o Servidores Ligeros)

```powershell
python export.py
```
Genera un archivo `best.onnx` optimizado de ~5.5 MB en la carpeta del modelo.

### 5. Entrenar el Modelo

```powershell
python train.py
```
- Detección automática de GPU (`CUDA`) o CPU.
- Tamaño de imagen optimizado a `imgsz=320`.
- Early stopping automático.

Para continuar el entrenamiento con las imágenes que ya existen en `dataset/`
y comenzar desde el último modelo `best.pt` entrenado:

```powershell
python train.py --continue
```

También puedes cambiar la cantidad de épocas o el nombre de la ejecución:

```powershell
python train.py --continue --epochs 20 --name modelo_nail_3class-continuacion
```

### 6. Preparar detección de la posición de la uña

El dataset de clasificación no incluye coordenadas de la uña. Para entrenar un
detector, primero anota las imágenes existentes con una caja alrededor de la uña
(no de todo el dedo):

```powershell
python annotate_nails.py
```

En cada imagen, arrastra una caja alrededor de cada uña visible. Las cajas se
guardan automáticamente; pulsa **Guardar y siguiente** al terminar la foto.
Usa **Deshacer caja** para quitar la última, **Saltar** para dejar una imagen
para después o **Sin uña** solo en fotos que no muestren ninguna uña. El
anotador conserva las particiones `train`, `val` y `test`, crea
`nail_detection_dataset/` y no modifica las fotos originales.
Puedes anotar una partición por vez con `--split train`, `--split val` o
`--split test`.
Para revisar únicamente imágenes sin etiqueta o con coordenadas inválidas,
usa `python annotate_nails.py --unlabeled-only`. Al abrirse, revisa la caja
existente y pulsa **Guardar y siguiente** para guardar la corrección.

Cuando todas las imágenes de las tres particiones estén anotadas, entrena el
detector:

```powershell
python train_nail_detector.py
```

El entrenamiento requiere descargar los pesos iniciales `yolov8n.pt` si no
están en el equipo. El detector resultante es independiente del clasificador de
enfermedades; son necesarios ambos modelos para localizar la uña y luego
clasificarla.
