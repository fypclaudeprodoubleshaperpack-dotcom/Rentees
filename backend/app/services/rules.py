"""Prohibited and restricted items (FR-03, FR-04)."""
import re

from sqlalchemy import select

from ..errors import ValidationError
from ..models import ProhibitedItem, RuleType


def _matches(keyword, text):
    return re.search(rf"\b{re.escape(keyword.lower())}s?\b", text) is not None


def check_listing_text(db, category, title, description):
    """Raises ValidationError for a prohibited category or word.
    Returns the restricted words found (the listing is allowed, but the
    admin sees them while reviewing)."""
    if category is not None and category.is_prohibited:
        raise ValidationError({"category": f"Items in '{category.name}' are not allowed on RentEase."})
    text = f"{title} {description}".lower()
    restricted = []
    for rule in db.scalars(select(ProhibitedItem).order_by(ProhibitedItem.keyword)):
        if not _matches(rule.keyword, text):
            continue
        if rule.rule_type == RuleType.PROHIBITED:
            msg = f"'{rule.keyword}' is a prohibited item and cannot be listed."
            if rule.note:
                msg += f" {rule.note}"
            raise ValidationError({"title": msg})
        restricted.append(rule.keyword)
    return restricted
