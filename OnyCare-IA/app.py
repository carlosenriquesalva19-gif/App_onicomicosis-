import io
import os
import time
from pathlib import Path
from typing import Optional

ROOT = Path(__file__).resolve().parent
os.environ.setdefault("YOLO_CONFIG_DIR", str(ROOT / ".yolo"))

import torch
from fastapi import FastAPI, File, Form, HTTPException, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import HTMLResponse
from PIL import Image
from ultralytics import YOLO

RUNS = ROOT / "runs" / "onycare"
RUN_NAME = "modelo_nail_3class"
DETECTION_RUNS = ROOT / "runs" / "detection"

app = FastAPI(
    title="OnyCare-IA API",
    description="API de Diagnóstico y Clasificación de Patologías Ungueales",
    version="1.0.0",
)

# Permitir CORS para integración con apps móviles o frontends externos
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)


def latest_model() -> Path:
    candidates = [
        path
        for path in RUNS.glob(f"{RUN_NAME}*/weights/best.pt")
        if path.is_file()
    ]
    if not candidates:
        raise FileNotFoundError(
            "No se encontró un modelo entrenado en runs/onycare."
        )
    return max(candidates, key=lambda path: path.stat().st_mtime)


# Cargar modelo en memoria al iniciar
_model_instance: Optional[YOLO] = None
_model_path: Optional[Path] = None
_detector_instance: Optional[YOLO] = None
_detector_path: Optional[Path] = None


def get_model() -> YOLO:
    global _model_instance, _model_path
    target_path = latest_model()
    if _model_instance is None or _model_path != target_path:
        _model_instance = YOLO(str(target_path))
        _model_path = target_path
        print(f"[OnyCare-IA] Modelo cargado: {_model_path}")
    return _model_instance


def latest_detector() -> Path:
    candidates = [
        path
        for path in DETECTION_RUNS.glob("*/weights/best.pt")
        if path.is_file()
    ]
    if not candidates:
        raise FileNotFoundError(
            "No se encontró el detector entrenado en runs/detection."
        )
    return max(candidates, key=lambda path: path.stat().st_mtime)


def get_detector() -> YOLO:
    global _detector_instance, _detector_path
    target_path = latest_detector()
    if _detector_instance is None or _detector_path != target_path:
        _detector_instance = YOLO(str(target_path))
        _detector_path = target_path
        print(f"[OnyCare-IA] Detector cargado: {_detector_path}")
    return _detector_instance


HTML_TEMPLATE = """<!DOCTYPE html>
<html lang="es">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <title>OnyCare-IA | Diagnóstico Ungueal Asistido</title>
  <link rel="preconnect" href="https://fonts.googleapis.com">
  <link href="https://fonts.googleapis.com/css2?family=Inter:wght@400;600;700&display=swap" rel="stylesheet">
  <style>
    :root {
      --primary: #2563eb;
      --bg: #0f172a;
      --card-bg: #1e293b;
      --text: #f8fafc;
      --text-muted: #94a3b8;
      --border: #334155;
      --healthy: #10b981;
      --onychomycosis: #f59e0b;
      --psoriasis: #8b5cf6;
    }
    * { box-sizing: border-box; margin: 0; padding: 0; font-family: 'Inter', sans-serif; }
    body { background-color: var(--bg); color: var(--text); min-height: 100vh; display: flex; flex-direction: column; align-items: center; padding: 2rem 1rem; }
    .container { max-width: 680px; width: 100%; }
    header { text-align: center; margin-bottom: 2rem; }
    header h1 { font-size: 2rem; font-weight: 700; color: #38bdf8; margin-bottom: 0.5rem; }
    header p { color: var(--text-muted); font-size: 0.95rem; }
    .card { background: var(--card-bg); border: 1px solid var(--border); border-radius: 1rem; padding: 1.5rem; box-shadow: 0 10px 25px rgba(0,0,0,0.3); margin-bottom: 1.5rem; }
    .dropzone { border: 2px dashed var(--border); border-radius: 0.75rem; padding: 2.5rem 1rem; text-align: center; cursor: pointer; transition: all 0.2s; background: rgba(255,255,255,0.02); }
    .dropzone:hover, .dropzone.dragover { border-color: var(--primary); background: rgba(37, 99, 235, 0.05); }
    .dropzone svg { width: 48px; height: 48px; fill: none; stroke: var(--text-muted); stroke-width: 2; margin-bottom: 0.75rem; }
    .dropzone p { color: var(--text-muted); font-size: 0.9rem; }
    .dropzone span { color: #38bdf8; font-weight: 600; }
    input[type="file"] { display: none; }
    .preview-box { display: none; text-align: center; margin-top: 1.5rem; }
    .preview-box img { max-width: 100%; max-height: 280px; border-radius: 0.75rem; border: 1px solid var(--border); object-fit: contain; }
    .btn { display: inline-block; width: 100%; margin-top: 1rem; background: var(--primary); color: white; padding: 0.85rem; border: none; border-radius: 0.5rem; font-size: 1rem; font-weight: 600; cursor: pointer; transition: background 0.2s; }
    .btn:hover { background: #1d4ed8; }
    .btn:disabled { background: #475569; cursor: not-allowed; }
    .result-card { display: none; }
    .badge { display: inline-block; padding: 0.35rem 0.85rem; border-radius: 9999px; font-weight: 700; font-size: 0.85rem; text-transform: uppercase; letter-spacing: 0.05em; margin-bottom: 0.75rem; }
    .badge-healthy { background: rgba(16, 185, 129, 0.2); color: var(--healthy); border: 1px solid var(--healthy); }
    .badge-onychomycosis { background: rgba(245, 158, 11, 0.2); color: var(--onychomycosis); border: 1px solid var(--onychomycosis); }
    .badge-psoriasis { background: rgba(139, 92, 246, 0.2); color: var(--psoriasis); border: 1px solid var(--psoriasis); }
    .prob-row { margin-bottom: 0.85rem; }
    .prob-info { display: flex; justify-content: space-between; font-size: 0.9rem; margin-bottom: 0.25rem; font-weight: 600; }
    .progress-bar { background: #334155; height: 10px; border-radius: 9999px; overflow: hidden; }
    .progress-fill { height: 100%; border-radius: 9999px; transition: width 0.5s ease-out; }
    .fill-healthy { background: var(--healthy); }
    .fill-onychomycosis { background: var(--onychomycosis); }
    .fill-psoriasis { background: var(--psoriasis); }
    .spinner { display: none; width: 24px; height: 24px; border: 3px solid rgba(255,255,255,0.3); border-radius: 50%; border-top-color: white; animation: spin 1s linear infinite; margin: 0 auto; }
    @keyframes spin { to { transform: rotate(360deg); } }
    .disclaimer { font-size: 0.75rem; color: #64748b; text-align: center; margin-top: 1rem; }
  </style>
</head>
<body>
  <div class="container">
    <header>
      <h1>OnyCare-IA</h1>
      <p>Clasificación Inteligente de Afecciones Ungueales con YOLOv8</p>
    </header>

    <div class="card">
      <div class="dropzone" id="dropzone" onclick="document.getElementById('fileInput').click()">
        <svg viewBox="0 0 24 24"><path d="M4 16l4.586-4.586a2 2 0 012.828 0L16 16m-2-2l1.586-1.586a2 2 0 012.828 0L20 14m-6-6h.01M6 20h12a2 2 0 002-2V6a2 2 0 00-2-2H6a2 2 0 00-2 2v12a2 2 0 002 2z"/></svg>
        <p>Arrastra y suelta una fotografía de uña aquí, o <span>explora archivos</span></p>
        <p style="font-size: 0.75rem; margin-top: 0.25rem;">Formatos soportados: JPG, PNG, WEBP</p>
      </div>
      <input type="file" id="fileInput" accept="image/*" onchange="handleFile(this.files[0])">

      <div class="preview-box" id="previewBox">
        <img id="previewImg" src="" alt="Vista previa">
      </div>

      <button class="btn" id="analyzeBtn" onclick="analyzeImage()" disabled>
        <span id="btnText">Analizar Diagnóstico</span>
        <div class="spinner" id="spinner"></div>
      </button>
    </div>

    <div class="card result-card" id="resultCard">
      <h3 style="margin-bottom: 1rem; font-size: 1.1rem; color: #cbd5e1;">Resultado del Diagnóstico</h3>
      <div id="badgeContainer"></div>
      <p style="font-size: 1.4rem; font-weight: 700; margin-bottom: 1.25rem;" id="mainDiagnosisText"></p>

      <div id="probabilitiesContainer"></div>

      <p class="disclaimer">
        ⚠️ <strong>Aviso Médico:</strong> OnyCare-IA es un modelo de aprendizaje automático diseñado como apoyo diagnóstico preliminar y no sustituye la valoración clínica de un profesional de la salud o dermatólogo.
      </p>
    </div>
  </div>

  <script>
    let selectedFile = null;
    const dropzone = document.getElementById('dropzone');
    const fileInput = document.getElementById('fileInput');
    const analyzeBtn = document.getElementById('analyzeBtn');
    const previewBox = document.getElementById('previewBox');
    const previewImg = document.getElementById('previewImg');
    const resultCard = document.getElementById('resultCard');

    ['dragenter', 'dragover'].forEach(name => {
      dropzone.addEventListener(name, (e) => { e.preventDefault(); dropzone.classList.add('dragover'); });
    });
    ['dragleave', 'drop'].forEach(name => {
      dropzone.addEventListener(name, (e) => { e.preventDefault(); dropzone.classList.remove('dragover'); });
    });
    dropzone.addEventListener('drop', (e) => {
      if (e.dataTransfer.files.length) handleFile(e.dataTransfer.files[0]);
    });

    function handleFile(file) {
      if (!file || !file.type.startsWith('image/')) return;
      selectedFile = file;
      const reader = new FileReader();
      reader.onload = (e) => {
        previewImg.src = e.target.result;
        previewBox.style.display = 'block';
        analyzeBtn.disabled = false;
        resultCard.style.display = 'none';
      };
      reader.readAsDataURL(file);
    }

    async function analyzeImage() {
      if (!selectedFile) return;
      const btnText = document.getElementById('btnText');
      const spinner = document.getElementById('spinner');
      btnText.style.display = 'none';
      spinner.style.display = 'block';
      analyzeBtn.disabled = true;

      const formData = new FormData();
      formData.append('file', selectedFile);

      try {
        const response = await fetch('/api/predict', { method: 'POST', body: formData });
        if (!response.ok) throw new Error('Error en el servidor al clasificar');
        const data = await response.json();
        showResults(data);
      } catch (err) {
        alert('Error: ' + err.message);
      } finally {
        btnText.style.display = 'block';
        spinner.style.display = 'none';
        analyzeBtn.disabled = false;
      }
    }

    function showResults(data) {
      resultCard.style.display = 'block';
      const mainDiag = data.diagnosis;
      const conf = (data.confidence * 100).toFixed(2);

      const labelsMap = {
        'healthy': 'Sano (Healthy)',
        'onychomycosis': 'Onicomicosis (Hongos)',
        'psoriasis': 'Psoriasis Ungueal'
      };

      document.getElementById('badgeContainer').innerHTML =
        `<span class="badge badge-${mainDiag}">${labelsMap[mainDiag] || mainDiag}</span>`;
      document.getElementById('mainDiagnosisText').innerText =
        `${labelsMap[mainDiag] || mainDiag}: ${conf}%`;

      let html = '';
      const order = ['healthy', 'onychomycosis', 'psoriasis'];
      order.forEach(k => {
        const p = ((data.probabilities[k] || 0) * 100).toFixed(2);
        html += `
          <div class="prob-row">
            <div class="prob-info">
              <span>${labelsMap[k] || k}</span>
              <span>${p}%</span>
            </div>
            <div class="progress-bar">
              <div class="progress-fill fill-${k}" style="width: ${p}%"></div>
            </div>
          </div>
        `;
      });
      document.getElementById('probabilitiesContainer').innerHTML = html;
      resultCard.scrollIntoView({ behavior: 'smooth' });
    }
  </script>
</body>
</html>
"""


@app.get("/", response_class=HTMLResponse)
def index():
    return HTMLResponse(content=HTML_TEMPLATE)


@app.get("/api/health")
def health_check():
    model = get_model()
    device = "cuda" if torch.cuda.is_available() else "cpu"
    return {
        "status": "healthy",
        "model_file": str(_model_path.name if _model_path else "unknown"),
        "classes": model.names,
        "device": device,
    }


@app.post("/api/predict")
async def predict_api(file: UploadFile = File(...)):
    if not file.content_type.startswith("image/"):
        raise HTTPException(
            status_code=400,
            detail="El archivo proporcionado no es una imagen válida.",
        )

    image_bytes = await file.read()
    try:
        image = Image.open(io.BytesIO(image_bytes)).convert("RGB")
    except Exception as e:
        raise HTTPException(
            status_code=400,
            detail=f"No se pudo decodificar la imagen: {str(e)}",
        )

    model = get_model()
    device = 0 if torch.cuda.is_available() else "cpu"

    start_time = time.time()
    results = model.predict(source=image, device=device, verbose=False)
    elapsed_ms = (time.time() - start_time) * 1000

    result = results[0]
    if result.probs is None:
        raise HTTPException(
            status_code=500,
            detail="El modelo no generó probabilidades de clasificación.",
        )

    probs = {
        model.names[i]: float(prob)
        for i, prob in enumerate(result.probs.data)
    }
    sorted_probs = sorted(probs.items(), key=lambda x: x[1], reverse=True)
    top_label, top_confidence = sorted_probs[0]

    return {
        "diagnosis": top_label,
        "confidence": round(top_confidence, 4),
        "probabilities": {k: round(v, 4) for k, v in probs.items()},
        "inference_ms": round(elapsed_ms, 2),
    }


@app.post("/api/detect")
async def detect_api(
    file: UploadFile = File(...),
    imgsz: int = Form(default=640, ge=320, le=640),
):
    if not file.content_type or not file.content_type.startswith("image/"):
        raise HTTPException(
            status_code=400,
            detail="El archivo proporcionado no es una imagen válida.",
        )

    image_bytes = await file.read()
    try:
        image = Image.open(io.BytesIO(image_bytes)).convert("RGB")
    except Exception as error:
        raise HTTPException(
            status_code=400,
            detail=f"No se pudo decodificar la imagen: {error}",
        ) from error

    detector = get_detector()
    device = 0 if torch.cuda.is_available() else "cpu"
    started_at = time.time()
    result = detector.predict(
        source=image,
        device=device,
        imgsz=imgsz,
        conf=0.25,
        verbose=False,
    )[0]
    elapsed_ms = (time.time() - started_at) * 1000
    image_height, image_width = result.orig_shape
    detections = []
    if result.boxes is not None:
        for box in result.boxes:
            x1, y1, x2, y2 = box.xyxy[0].tolist()
            detections.append(
                {
                    "x1": round(float(x1) / image_width, 6),
                    "y1": round(float(y1) / image_height, 6),
                    "x2": round(float(x2) / image_width, 6),
                    "y2": round(float(y2) / image_height, 6),
                    "confidence": round(float(box.conf[0]), 4),
                }
            )

    return {
        "width": image_width,
        "height": image_height,
        "detections": detections,
        "inference_ms": round(elapsed_ms, 2),
        "model_file": str(_detector_path.name if _detector_path else "unknown"),
    }


if __name__ == "__main__":
    import uvicorn
    print("\n" + "=" * 60)
    print("Iniciando Servidor OnyCare-IA...")
    print("Dashboard Web: http://localhost:8000")
    print("Documentación Swagger API: http://localhost:8000/docs")
    print("=" * 60 + "\n")
    uvicorn.run("app:app", host="0.0.0.0", port=8000, reload=False)
