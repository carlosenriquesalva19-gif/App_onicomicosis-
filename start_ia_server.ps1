Write-Host '==================================================' -ForegroundColor Cyan
Write-Host 'Iniciando Servidor de IA (OnyCare-IA YOLOv8)' -ForegroundColor Green
Write-Host '==================================================' -ForegroundColor Cyan
Set-Location -Path "$PSScriptRoot\OnyCare-IA"
if (Test-Path '.\venv\Scripts\python.exe') {
    .\venv\Scripts\python.exe app.py
} else {
    python app.py
}
