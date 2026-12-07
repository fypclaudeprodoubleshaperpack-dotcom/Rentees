import os
import uuid

from django.conf import settings
from django.core.files.storage import FileSystemStorage
from django.utils.deconstruct import deconstructible

ID_CARD_EXTENSIONS = {".jpg", ".jpeg", ".png", ".webp", ".heic"}


@deconstructible
class PrivateMediaStorage(FileSystemStorage):
    """Files that must never be public, such as identity documents.

    They live in PRIVATE_MEDIA_ROOT, outside MEDIA_ROOT, so the /media/ URL
    cannot reach them. They have no URL: admins fetch them through an
    authenticated API view instead.
    """

    @property
    def base_location(self):
        return str(settings.PRIVATE_MEDIA_ROOT)

    @property
    def location(self):
        return os.path.abspath(self.base_location)

    def url(self, name):
        raise ValueError("Private files have no public URL.")


private_storage = PrivateMediaStorage()


def id_card_path(instance, filename):
    """Random file name: nothing about the person is in the path."""
    ext = os.path.splitext(filename)[1].lower()
    if ext not in ID_CARD_EXTENSIONS:
        ext = ".jpg"
    return f"id_cards/{uuid.uuid4().hex}{ext}"
