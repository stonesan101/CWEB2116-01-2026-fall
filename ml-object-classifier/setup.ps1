# One-command setup for Windows (PowerShell). Run from the ml-object-classifier folder:
#   .\setup.ps1
# Optional: .\setup.ps1 -Gpu     (CUDA build of PyTorch, for an NVIDIA GPU; about 3 GB)
# Optional: .\setup.ps1 -Train   (also runs training if data is present)
param([switch]$Train, [switch]$Gpu)
$ErrorActionPreference = "Stop"

# Keep artifacts out of OneDrive-synced folders (approved local location)
if (-not $env:MODEL_ARTIFACT_DIR) { $env:MODEL_ARTIFACT_DIR = "C:\ml-artifacts\models" }
if (-not $env:RESULTS_DIR)        { $env:RESULTS_DIR        = "C:\ml-artifacts\results" }

Write-Host "Creating virtual environment..." -ForegroundColor Cyan
python -m venv .venv
& .\.venv\Scripts\python.exe -m pip install --upgrade pip
Write-Host "Installing dependencies (PyTorch is large, this can take several minutes)..." -ForegroundColor Cyan
& .\.venv\Scripts\python.exe -m pip install -r requirements.txt
if ($Gpu) {
    # Replaces the CPU-only build. Without -Gpu, or without an NVIDIA GPU, everything runs on the CPU.
    & .\.venv\Scripts\python.exe -m pip install --force-reinstall --no-deps torch torchvision --index-url https://download.pytorch.org/whl/cu132
}
& .\.venv\Scripts\python.exe -c "import torch, torchvision, sklearn; print('torch', torch.__version__, '| CUDA:', torch.cuda.is_available())"

$hasData = (Get-ChildItem data\train -Directory -ErrorAction SilentlyContinue).Count -ge 2
if ($Train -and $hasData) {
    & .\.venv\Scripts\python.exe src\dataset.py --config config\training.yaml
    & .\.venv\Scripts\python.exe src\train.py --config config\training.yaml
} elseif ($Train) {
    Write-Warning "No class folders in data\train yet. Add images (data\train\<class>\*.jpg and data\val\<class>\*.jpg), then rerun: .\setup.ps1 -Train"
} else {
    Write-Host "Setup done. Add your dataset, then: .\.venv\Scripts\python.exe src\train.py --config config\training.yaml" -ForegroundColor Green
}
