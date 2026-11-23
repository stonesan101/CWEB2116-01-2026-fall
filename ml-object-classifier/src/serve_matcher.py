"""Card-recognition service: serves a trained card matcher over HTTP (Story #53).

auth_server sends each scanned photo here and gets back the best matching
TCGdex card id. The model folder comes from MODEL_DIR; nothing is hard-coded.

  $env:MODEL_DIR = "<MODEL_ARTIFACT_DIR>\\<model version>"
  .\\.venv\\Scripts\\python.exe src\\serve_matcher.py          # http://127.0.0.1:8765

  GET  /health    -> {"status": "ok", "modelVersion": ..., "cards": <cards in the index>}
  POST /identify  body: the raw image bytes, Content-Type image/jpeg, image/png or image/webp
                  -> {"cardId", "name", "score", "known", "modelVersion",
                      "candidates": [{"cardId", "name", "score"} x5]}
                  "known" is false when the score is below the threshold in matcher.json.

MATCHER_HOST (default 127.0.0.1) and MATCHER_PORT (default 8765) choose where it listens.
"""
import io
import json
import logging
import os
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))

log = logging.getLogger("serve_matcher")

REQUIRED_FILES = ("matcher.json", "backbone.pt", "index.npy", "labels.json")
MAX_IMAGE_BYTES = 5 * 1024 * 1024
TOP_K = 5
DEFAULT_HOST, DEFAULT_PORT = "127.0.0.1", 8765


class ModelDirError(Exception):
    """The model folder is not set, missing or incomplete; the service did not start."""


def model_dir_from_env(env=None):
    value = (os.environ if env is None else env).get("MODEL_DIR", "").strip()
    if not value:
        raise ModelDirError("MODEL_DIR is not set. Point it at a trained card-matcher folder, "
                            "e.g. <MODEL_ARTIFACT_DIR>\\<model version>.")
    return Path(value)


def load_model_dir(model_dir):
    """Check the folder has every model file, then load it with CardPredictor."""
    folder = Path(model_dir)
    if not folder.is_dir():
        raise ModelDirError(f"Model folder {folder} does not exist.")
    missing = [name for name in REQUIRED_FILES if not (folder / name).is_file()]
    if missing:
        raise ModelDirError(f"Model folder {folder} is incomplete; missing: {', '.join(missing)}.")
    try:
        meta = json.loads((folder / "matcher.json").read_text(encoding="utf-8"))
        for key in ("model_version", "architecture", "image_size", "threshold"):
            meta[key]
    except (ValueError, KeyError, TypeError) as e:
        raise ModelDirError(f"matcher.json in {folder} is not a valid card-matcher config ({e}).") from e

    from card_matcher import CardPredictor  # imports torch, so only once the folder looks right
    try:
        return CardPredictor.load(folder)
    except Exception as e:  # corrupt weights or index
        raise ModelDirError(f"Could not load the model in {folder}: {type(e).__name__}: {e}") from e


def _image_type(data):
    if data[:3] == b"\xff\xd8\xff":
        return "image/jpeg"
    if data[:8] == b"\x89PNG\r\n\x1a\n":
        return "image/png"
    if data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        return "image/webp"
    return None


def _error(status, code, message):
    return status, {"error": {"code": code, "message": message}}


class MatcherService:
    """The HTTP-independent part of the service, so it can be tested without sockets."""

    def __init__(self, predictor, max_bytes=MAX_IMAGE_BYTES):
        self.predictor = predictor
        self.max_bytes = max_bytes

    def health(self):
        return {"status": "ok", "modelVersion": self.predictor.model_version,
                "cards": len(self.predictor.index.cards)}

    def identify(self, data):
        if not data:
            return _error(400, "IMAGE_REQUIRED", "Send the image as the request body.")
        if len(data) > self.max_bytes:
            return _error(413, "FILE_TOO_LARGE", f"Image must be at most {self.max_bytes} bytes.")
        if _image_type(data) is None:
            return _error(415, "INVALID_FILE", "Only JPEG, PNG and WebP images are supported.")

        from PIL import Image, UnidentifiedImageError
        try:
            with Image.open(io.BytesIO(data)) as im:
                im.load()
        except (UnidentifiedImageError, OSError, ValueError, SyntaxError):
            return _error(400, "INVALID_IMAGE", "The image could not be decoded.")

        result = self.predictor.predict(io.BytesIO(data), k=TOP_K)
        candidates = [{"cardId": c["card_id"], "name": c["name"], "score": c["score"]} for c in result["top"]]
        best = candidates[0]
        return 200, {
            "cardId": best["cardId"],
            "name": best["name"],
            "score": best["score"],
            # Same rule as predict_card.py: below the threshold the answer is "unknown".
            "known": result["card_id"] != "unknown",
            "modelVersion": result["model_version"],
            "candidates": candidates,
        }

    def handle(self, method, path, body, content_type):
        """Route one request; returns (status, JSON-able body)."""
        routes = {"/health": "GET", "/identify": "POST"}
        if path not in routes:
            return _error(404, "NOT_FOUND", "Unknown route.")
        if method != routes[path]:
            return _error(405, "METHOD_NOT_ALLOWED", f"Use {routes[path]} {path}.")
        if path == "/health":
            return 200, self.health()
        return self.identify(body)


def make_server(service, host=DEFAULT_HOST, port=DEFAULT_PORT):
    class Handler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def _respond(self, status, body):
            data = json.dumps(body).encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def _route(self):
            path = self.path.split("?", 1)[0]
            try:
                length = int(self.headers.get("Content-Length") or 0)
            except ValueError:
                return self._respond(*_error(400, "INVALID_UPLOAD", "Bad Content-Length."))
            if length > service.max_bytes:
                # Don't read a huge body; close the connection after answering.
                self.close_connection = True
                return self._respond(*_error(413, "FILE_TOO_LARGE",
                                             f"Image must be at most {service.max_bytes} bytes."))
            body = self.rfile.read(length) if length > 0 else b""
            try:
                status, payload = service.handle(self.command, path, body, self.headers.get("Content-Type"))
            except Exception:  # never crash the server on one bad request
                log.exception("identify failed")
                status, payload = _error(500, "MATCHER_ERROR", "The card matcher failed on this image.")
            self._respond(status, payload)

        do_GET = do_POST = _route

        def log_message(self, fmt, *args):
            log.info("%s %s", self.address_string(), fmt % args)

    return ThreadingHTTPServer((host, port), Handler)


def main(argv=None, env=None):
    env = os.environ if env is None else env
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    try:
        predictor = load_model_dir(model_dir_from_env(env))
    except ModelDirError as e:
        print(f"serve_matcher: {e}", file=sys.stderr)
        return 2
    host = env.get("MATCHER_HOST", DEFAULT_HOST)
    port = int(env.get("MATCHER_PORT", DEFAULT_PORT))
    server = make_server(MatcherService(predictor), host, port)
    print(f"Card matcher {predictor.model_version} listening on http://{host}:{server.server_address[1]}",
          flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
