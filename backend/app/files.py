"""Upload checks, photo resizing and photo URLs (NFR-01, NFR-03).

Photos are made smaller before they are stored, so the app downloads
less. Only real images up to MAX_UPLOAD_BYTES are accepted. Files are
kept on disk under MEDIA_ROOT (outside the database) and served at
/media/.
"""
import uuid
from io import BytesIO
from pathlib import Path

from fastapi import Request, UploadFile
from PIL import Image, ImageOps, UnidentifiedImageError

from .config import settings
from .db import now
from .errors import ValidationError

MAX_SIDE = 1280


async def read_upload(f: UploadFile, field="photos"):
    """The bytes of an uploaded image, checked."""
    data = await f.read()
    check_image(data, field)
    return data


def check_image(data: bytes, field="photos"):
    if len(data) > settings.MAX_UPLOAD_BYTES:
        mb = settings.MAX_UPLOAD_BYTES // (1024 * 1024)
        raise ValidationError({field: f"The photo is too large (max {mb} MB)."})
    try:
        Image.open(BytesIO(data)).verify()
    except (UnidentifiedImageError, OSError, SyntaxError, ValueError):
        raise ValidationError({field: "The file is not a valid image."})


def resized(data: bytes) -> bytes:
    """A JPEG copy of the image, at most MAX_SIDE pixels wide or high."""
    img = ImageOps.exif_transpose(Image.open(BytesIO(data)))
    if img.mode not in ("RGB", "L"):
        img = img.convert("RGB")
    img.thumbnail((MAX_SIDE, MAX_SIDE))
    out = BytesIO()
    img.save(out, "JPEG", quality=85, optimize=True)
    return out.getvalue()


def save_image(data: bytes, folder: str) -> str:
    """Resize and store an image. Returns its path under MEDIA_ROOT."""
    rel = Path(folder) / f"{uuid.uuid4().hex[:12]}.jpg"
    path = settings.MEDIA_ROOT / rel
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(resized(data))
    return rel.as_posix()


def save_photos(images: list[bytes], folder: str) -> list[str]:
    return [save_image(d, folder) for d in images[: settings.MAX_PHOTOS]]


def dated_folder(name):
    d = now()
    return f"{name}/{d:%Y}/{d:%m}"


def delete_file(rel: str | None):
    if rel:
        try:
            (settings.MEDIA_ROOT / rel).unlink(missing_ok=True)
        except OSError:
            pass


def media_url(request: Request | None, rel: str | None):
    """Absolute URL of a stored file, like http://127.0.0.1:8000/media/listings/..."""
    if not rel:
        return None
    path = settings.MEDIA_URL + rel
    if request is None:
        return path
    return str(request.base_url).rstrip("/") + path


def media_urls(request, paths):
    return [media_url(request, p) for p in paths or []]
