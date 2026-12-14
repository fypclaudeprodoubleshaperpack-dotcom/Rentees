"""Shared helpers for the routers: request bodies (JSON or multipart),
pagination and turning values into JSON."""
import json
from datetime import date, datetime
from decimal import Decimal
from uuid import UUID

from fastapi import Request
from typing import Annotated

from pydantic import AfterValidator, BaseModel, Field, StringConstraints
from pydantic import ValidationError as PydanticError
from sqlalchemy import func, select
from starlette.datastructures import UploadFile

from .db import localtime
from .errors import NotFound, ValidationError, pydantic_errors

# ---------------------------------------------------------------- values -> JSON


def money(v):
    """Decimal -> "1500.00" (money is sent as text, never as a float)."""
    if v is None:
        return None
    return str(Decimal(v).quantize(Decimal("0.01")))


def dec(v):
    return None if v is None else str(v)


def ts(v: datetime | None):
    """Aware datetime -> ISO text in the server's time zone."""
    return None if v is None else localtime(v).isoformat()


def day(v: date | None):
    return None if v is None else v.isoformat()


def sid(v: UUID | None):
    return None if v is None else str(v)


# ---------------------------------------------------------------- request bodies


class Body:
    """A request body: `data` (fields) and `files` (uploads by field name)."""

    def __init__(self, data: dict, files: dict):
        self.data = data
        self.files = files

    def photos(self, field="photos") -> list[bytes]:
        """The uploaded images of a field, checked (real images, not too large)."""
        from .files import check_image

        out = self.files.get(field, [])
        for data in out:
            check_image(data, field)
        return out


async def read_body(request: Request) -> Body:
    """Dependency for endpoints that take JSON or multipart (with photos)."""
    ctype = request.headers.get("content-type", "")
    if ctype.startswith("multipart/form-data") or ctype.startswith("application/x-www-form-urlencoded"):
        form = await request.form()
        data, files = {}, {}
        for key, value in form.multi_items():
            if isinstance(value, UploadFile):
                if value.filename:
                    files.setdefault(key, []).append(await value.read())
            else:
                # empty form fields mean "not set" (the app sends null as "")
                data[key] = None if value == "" else value
        return Body(data, files)
    raw = await request.body()
    if not raw.strip():
        return Body({}, {})
    try:
        data = json.loads(raw)
    except ValueError:
        raise ValidationError({"detail": "JSON parse error."})
    if not isinstance(data, dict):
        raise ValidationError({"detail": "Expected a JSON object."})
    return Body(data, {})


def parse(model: type[BaseModel], data: dict):
    """Validate `data` with a pydantic model; errors become 400 {field: [msg]}.
    Returns the model; `obj.model_fields_set` says which fields were sent."""
    try:
        return model.model_validate(data)
    except PydanticError as e:
        raise ValidationError(pydantic_errors(e.errors()))


# ---------------------------------------------------------------- pagination

PAGE_SIZE = 20
MAX_PAGE_SIZE = 100


def _int(v, default):
    try:
        return int(v)
    except (TypeError, ValueError):
        return default


def paginate(request: Request, db, source, to_json, extra=None):
    """`?page=2&page_size=50` -> {count, next, previous, results}.
    `source` is a select() statement or a list."""
    q = request.query_params
    size = min(max(_int(q.get("page_size"), PAGE_SIZE), 1), MAX_PAGE_SIZE)
    page = _int(q.get("page"), 1) if q.get("page") not in (None, "") else 1
    if isinstance(source, list):
        count = len(source)
    else:
        count = db.scalar(select(func.count()).select_from(source.order_by(None).subquery()))
    pages = max(1, -(-count // size))
    if page < 1 or page > pages:
        raise NotFound("Invalid page.")
    start = (page - 1) * size
    if isinstance(source, list):
        items = source[start:start + size]
    else:
        items = list(db.scalars(source.offset(start).limit(size)).unique())

    def link(p):
        if p < 1 or p > pages:
            return None
        url = request.url.include_query_params(page=p)
        return str(url.remove_query_params("page")) if p == 1 else str(url)

    body = {"count": count, "next": link(page + 1), "previous": link(page - 1),
            "results": [to_json(i) for i in items]}
    if extra:
        body.update(extra)
    return body


def get_or_404(db, model, pk, message=None):
    obj = db.get(model, pk) if pk is not None else None
    if obj is None:
        raise NotFound(message or f"No {model.__name__} matches the given query.")
    return obj


# ---------------------------------------------------------------- input types

def _not_blank(v: str) -> str:
    if not v:
        raise ValueError("This field may not be blank.")
    return v


# text that is trimmed and may not be empty (like a required form field)
Text = Annotated[str, StringConstraints(strip_whitespace=True), AfterValidator(_not_blank)]
# text that may be empty
OptText = Annotated[str, StringConstraints(strip_whitespace=True)]
Money = Annotated[Decimal, Field(max_digits=10, decimal_places=2)]
# map coordinates are rounded to 6 decimals (about 10 cm)
Coord = Annotated[Decimal, AfterValidator(lambda v: v.quantize(Decimal("0.000001")))]


def blank_to_none(v):
    return None if v == "" else v


def uuid_or_404(value, message="Not found."):
    """Path ids: anything that is not a UUID is simply not found."""
    try:
        return UUID(str(value))
    except (TypeError, ValueError):
        raise NotFound(message)


def int_or_404(value, message="Not found."):
    try:
        return int(value)
    except (TypeError, ValueError):
        raise NotFound(message)
