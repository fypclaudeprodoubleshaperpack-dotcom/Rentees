"""API errors in one format the app understands:

* 400: {"field": ["message"]} for form errors, or {"detail": "message"}
* 401 / 403 / 404 / 429: {"detail": "message"}
"""
from fastapi import Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from starlette.exceptions import HTTPException as StarletteHTTPException


class ApiError(Exception):
    status_code = 400
    default = "Invalid request."

    def __init__(self, detail=None, headers=None):
        self.detail = detail if detail is not None else self.default
        self.headers = headers

    def body(self):
        if isinstance(self.detail, dict):
            return {k: v if isinstance(v, (list, dict)) or k == "detail" else [v] for k, v in self.detail.items()}
        if isinstance(self.detail, list):
            return {"non_field_errors": self.detail}
        return {"detail": self.detail}


class ValidationError(ApiError):
    """400. Give a string, or {"field": "message"}."""

    def body(self):
        if isinstance(self.detail, str):
            return {"non_field_errors": [self.detail]}
        return super().body()


class NotAuthenticated(ApiError):
    status_code = 401
    default = "Authentication credentials were not provided."


class PermissionDenied(ApiError):
    status_code = 403
    default = "You do not have permission to perform this action."


class NotFound(ApiError):
    status_code = 404
    default = "Not found."


class Throttled(ApiError):
    status_code = 429
    default = "Too many requests. Try again later."


_MESSAGES = {
    "missing": "This field is required.",
    "string_type": "Not a valid string.",
    "int_parsing": "A valid integer is required.",
    "int_type": "A valid integer is required.",
    "decimal_parsing": "A valid number is required.",
    "float_parsing": "A valid number is required.",
    "bool_parsing": "Must be a valid boolean.",
    "date_from_datetime_parsing": "Date has wrong format. Use YYYY-MM-DD.",
    "date_parsing": "Date has wrong format. Use YYYY-MM-DD.",
    "datetime_parsing": "Datetime has wrong format. Use e.g. 2026-12-15T10:00:00+05:00.",
    "datetime_from_date_parsing": "Datetime has wrong format. Use e.g. 2026-12-15T10:00:00+05:00.",
    "uuid_parsing": "Must be a valid UUID.",
    "enum": "Not a valid choice.",
    "literal_error": "Not a valid choice.",
    "string_too_long": "Too long.",
    "email": "Enter a valid email address.",
    "decimal_max_digits": "Ensure that there are no more than 10 digits in total.",
    "decimal_max_places": "Ensure that there are no more than 2 decimal places.",
    "decimal_whole_digits": "The number is too large.",
    "decimal_type": "A valid number is required.",
    "greater_than_equal": "The value is too small.",
    "less_than_equal": "The value is too large.",
}


def pydantic_errors(errors):
    """Pydantic errors -> {"field": ["message"]}."""
    out = {}
    for e in errors:
        loc = [str(p) for p in e.get("loc", ()) if p not in ("body", "query", "path", "form")]
        field = loc[0] if loc else "non_field_errors"
        msg = _MESSAGES.get(e.get("type"), e.get("msg", "Invalid value."))
        if e.get("input", "") is None and e.get("type") != "missing":
            msg = "This field may not be null."
        if e.get("type") in ("value_error", "assertion_error"):
            msg = str(e.get("ctx", {}).get("error", e.get("msg", ""))) or msg
            msg = msg.removeprefix("Value error, ")
        out.setdefault(field, []).append(msg)
    return out


def install(app):
    @app.exception_handler(ApiError)
    async def _api(request: Request, exc: ApiError):
        return JSONResponse(exc.body(), status_code=exc.status_code, headers=exc.headers)

    @app.exception_handler(RequestValidationError)
    async def _validation(request: Request, exc: RequestValidationError):
        return JSONResponse(pydantic_errors(exc.errors()), status_code=400)

    @app.exception_handler(StarletteHTTPException)
    async def _http(request: Request, exc: StarletteHTTPException):
        detail = exc.detail if isinstance(exc.detail, str) else "Error."
        if exc.status_code == 404 and detail == "Not Found":
            detail = "Not found."
        return JSONResponse({"detail": detail}, status_code=exc.status_code, headers=getattr(exc, "headers", None))
