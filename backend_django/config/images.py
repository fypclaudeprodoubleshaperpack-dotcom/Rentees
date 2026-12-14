"""Upload checks and photo resizing (NFR-01, NFR-03).

Photos are made smaller before they are stored, so the app downloads
less. Only real images up to MAX_UPLOAD_BYTES are accepted.
"""
from io import BytesIO

from django.conf import settings
from django.core.files.base import ContentFile
from django.core.files.storage import default_storage
from PIL import Image, ImageOps, UnidentifiedImageError
from rest_framework import serializers

MAX_SIDE = 1280


def check_upload(f):
    if f is None:
        return f
    if f.size > settings.MAX_UPLOAD_BYTES:
        mb = settings.MAX_UPLOAD_BYTES // (1024 * 1024)
        raise serializers.ValidationError(f"The photo is too large (max {mb} MB).")
    try:
        f.seek(0)
        Image.open(f).verify()
        f.seek(0)
    except (UnidentifiedImageError, OSError):
        raise serializers.ValidationError("The file is not a valid image.")
    return f


def resized(f, name="photo.jpg"):
    """A JPEG copy of the uploaded image, at most MAX_SIDE pixels wide or high."""
    f.seek(0)
    img = ImageOps.exif_transpose(Image.open(f))
    if img.mode not in ("RGB", "L"):
        img = img.convert("RGB")
    img.thumbnail((MAX_SIDE, MAX_SIDE))
    out = BytesIO()
    img.save(out, "JPEG", quality=85, optimize=True)
    stem = name.rsplit(".", 1)[0][:60] or "photo"
    return ContentFile(out.getvalue(), name=f"{stem}.jpg")


def save_photos(files, folder):
    """Check, resize and store uploaded photos. Returns their storage paths."""
    paths = []
    for f in files[: settings.MAX_PHOTOS]:
        check_upload(f)
        small = resized(f, f.name)
        paths.append(default_storage.save(f"{folder}/{small.name}", small))
    return paths


def photo_urls(request, paths):
    urls = []
    for p in paths or []:
        url = default_storage.url(p)
        urls.append(request.build_absolute_uri(url) if request else url)
    return urls
