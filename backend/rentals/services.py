"""Order state machine. All status changes go through `transition()`."""
from django.db import transaction
from django.utils import timezone
from rest_framework.exceptions import ValidationError

from catalog.models import Product

from .models import Order, notify

S = Order.Status

# who may move an order from -> to
ALLOWED = {
    "customer": {S.PENDING: {S.CANCELLED}, S.ACCEPTED: {S.CANCELLED}},
    "renter": {
        S.PENDING: {S.ACCEPTED, S.REJECTED},
        S.ACCEPTED: {S.ACTIVE, S.CANCELLED},
        S.ACTIVE: {S.COMPLETED},
    },
    # admin can do anything except leave a final state
    "admin": {
        S.PENDING: {S.ACCEPTED, S.REJECTED, S.CANCELLED},
        S.ACCEPTED: {S.ACTIVE, S.CANCELLED, S.PENDING},
        S.ACTIVE: {S.COMPLETED, S.CANCELLED},
    },
}

TIMESTAMP = {
    S.ACCEPTED: "accepted_at",
    S.ACTIVE: "started_at",
    S.COMPLETED: "completed_at",
    S.CANCELLED: "cancelled_at",
    S.REJECTED: "cancelled_at",
}

MESSAGES = {
    S.ACCEPTED: "Your rental request was accepted",
    S.REJECTED: "Your rental request was rejected",
    S.ACTIVE: "Your rental has started",
    S.COMPLETED: "Your rental is complete",
    S.CANCELLED: "Order cancelled",
}


@transaction.atomic
def transition(order: Order, new_status, actor_role, note=""):
    order = Order.objects.select_for_update().get(pk=order.pk)
    if new_status not in ALLOWED.get(actor_role, {}).get(order.status, set()):
        raise ValidationError(
            {"detail": f"Cannot change order from '{order.status}' to '{new_status}'."}
        )

    if new_status == S.ACCEPTED:
        # lock the product row so two accepts cannot oversell stock
        product = Product.objects.select_for_update().get(pk=order.product_id)
        free = product.available_units(order.start_time, order.end_time, exclude_order_id=order.pk)
        if free < order.units:
            raise ValidationError(
                {"detail": f"Only {free} unit(s) free for that time. Reject or ask the customer to change dates."}
            )

    order.status = new_status
    fields = ["status", "updated_at"]
    if new_status in TIMESTAMP:
        setattr(order, TIMESTAMP[new_status], timezone.now())
        fields.append(TIMESTAMP[new_status])
    if note:
        if new_status in (S.CANCELLED, S.REJECTED):
            order.cancel_reason = note[:255]
            fields.append("cancel_reason")
        elif actor_role in ("renter", "admin"):
            order.renter_note = note
            fields.append("renter_note")
    order.save(update_fields=fields)

    body = f"{order.product.title} — order {order.order_number}"
    if note:
        body += f"\n{note}"
    if actor_role != "customer":
        notify(order.customer, MESSAGES[new_status], body, order)
    if actor_role != "renter":
        notify(order.renter, f"Order {order.order_number}: {order.get_status_display()}", body, order)
    return order
