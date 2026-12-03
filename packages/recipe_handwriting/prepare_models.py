"""Build-time download of public, pinned PaddleOCR assets; never sees user data."""
import hashlib
import pathlib
import time
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent / "android/src/main/assets/recipe_handwriting/models"
ASSETS = (
    ("det/inference.onnx", "PP-OCRv6_tiny_det_onnx", "2ba1506c0380b8f0b03dd142459aac66d4421f6c",
     "193bab7a04fca699a6c82e6abb5b81bdb28177f0abd4062552b04908dafb19f8"),
    ("rec/inference.onnx", "PP-OCRv6_small_rec_onnx", "b8f84f0b80c529de40b4fbb3544b84fa7233a513",
     "5435fd747c9e0efe15a96d0b378d5bd157e9492ed8fd80edf08f30d02fa24634"),
    ("rec/inference.yml", "PP-OCRv6_small_rec_onnx", "b8f84f0b80c529de40b4fbb3544b84fa7233a513",
     "ab078671bb49f06228eadccd34f1bb501e157f7a047095ffb943ba81512c77d1"),
)

def install(relative, model, revision, expected):
    target = ROOT / relative
    if target.is_file() and hashlib.sha256(target.read_bytes()).hexdigest() == expected:
        return
    target.parent.mkdir(parents=True, exist_ok=True)
    tmp = target.with_suffix(".part")
    url = f"https://huggingface.co/PaddlePaddle/{model}/resolve/{revision}/{target.name}"
    for attempt in range(3):
        try:
            digest = hashlib.sha256()
            size = 0
            with urllib.request.urlopen(url, timeout=35) as response, tmp.open("wb") as out:
                while chunk := response.read(262144):
                    size += len(chunk)
                    if size > 36 * 1024 * 1024:
                        raise ValueError("Unexpected model size")
                    digest.update(chunk)
                    out.write(chunk)
            if digest.hexdigest() != expected:
                raise ValueError(f"Model checksum mismatch: {relative}")
            tmp.replace(target)
            return
        except OSError:
            if attempt == 2:
                raise
            time.sleep(2 + attempt * 3)
        finally:
            tmp.unlink(missing_ok=True)

if __name__ == "__main__":
    for asset in ASSETS:
        install(*asset)
    print("Verified all three offline handwriting assets.")
