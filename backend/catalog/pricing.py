"""Price + availability calculation shared by the quote endpoint and order creation."""
from decimal import Decimal

from django.utils import timezone
from rest_framework.exceptions import ValidationError

from .models import PLAN_HOURS, Product, RentalPlan

MAX_PLAN_QUANTITY = 365


def calculate(product: Product, plan, plan_quantity=1, units=1, start_time=None, exclude_order_id=None):
    if plan not in RentalPlan.values:
        raise ValidationError({"plan": f"Choose one of {RentalPlan.values}."})
    unit_price = product.price_for(plan)
    if unit_price is None:
        raise ValidationError({"plan": "This product is not offered for that rental plan."})
    if not 1 <= plan_quantity <= MAX_PLAN_QUANTITY:
        raise ValidationError({"plan_quantity": f"Must be between 1 and {MAX_PLAN_QUANTITY}."})
    if units < 1:
        raise ValidationError({"units": "Must be at least 1."})
    if units > product.stock:
        raise ValidationError({"units": f"Only {product.stock} unit(s) exist for this product."})

    start_time = start_time or timezone.now()
    end_time = Product.end_time_for(start_time, plan, plan_quantity)
    available = product.available_units(start_time, end_time, exclude_order_id)

    subtotal = Decimal(unit_price) * plan_quantity * units
    deposit = Decimal(product.security_deposit) * units
    return {
        "plan": plan,
        "plan_hours": PLAN_HOURS[plan],
        "plan_quantity": plan_quantity,
        "units": units,
        "unit_price": Decimal(unit_price),
        "subtotal": subtotal,
        "security_deposit": deposit,
        "total_amount": subtotal + deposit,
        "start_time": start_time,
        "end_time": end_time,
        "available_units": available,
        "is_available": available >= units,
    }
