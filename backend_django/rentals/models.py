"""Bookings, sandbox payments, earnings, condition reports, reviews,
reports, disputes, notifications, audit log and system settings
(data dictionary 3.30-3.38, 3.42, 3.43)."""
import uuid
from decimal import Decimal

from django.conf import settings
from django.core.validators import MaxValueValidator, MinValueValidator
from django.db import models

from catalog.models import Listing

User = settings.AUTH_USER_MODEL
money = dict(max_digits=10, decimal_places=2)


class SystemSetting(models.Model):
    """Values used by business rules, changed by the admin."""

    DEFAULTS = {
        "service_fee_rate": ("0.10", "Platform fee as a share of the rental fee (0.10 = 10%)"),
        "payment_window_hours": ("24", "Hours the renter has to pay after approval"),
        "request_timeout_hours": ("48", "Hours the owner has to answer a request"),
        "dispute_window_hours": ("48", "Hours after return to raise a dispute"),
        "max_booking_days": ("30", "Longest booking in days"),
        "min_booking_hours": ("1", "Shortest booking in hours"),
        "late_cancel_refund_rate": ("0.50", "Share of the rental fee refunded when the renter cancels on or after the start date"),
    }

    key = models.CharField(max_length=40, primary_key=True)
    value = models.CharField(max_length=80)
    updated_by = models.ForeignKey(User, on_delete=models.SET_NULL, null=True, blank=True, related_name="+")
    updated_at = models.DateTimeField(auto_now=True)

    def __str__(self):
        return f"{self.key} = {self.value}"

    @classmethod
    def get(cls, key):
        row = cls.objects.filter(key=key).first()
        return row.value if row else cls.DEFAULTS[key][0]

    @classmethod
    def decimal(cls, key):
        return Decimal(cls.get(key))

    @classmethod
    def int(cls, key):
        return int(Decimal(cls.get(key)))


def new_receipt_no():
    return "RE-" + uuid.uuid4().hex[:10].upper()


class Booking(models.Model):
    class Status(models.TextChoices):
        REQUESTED = "requested", "Requested"
        APPROVED = "approved", "Approved (waiting for payment)"
        CONFIRMED = "confirmed", "Confirmed (paid)"
        ACTIVE = "active", "Active (item with renter)"
        RETURNED = "returned", "Returned"
        DISPUTED = "disputed", "Disputed"
        COMPLETED = "completed", "Completed"
        REJECTED = "rejected", "Rejected"
        CANCELLED = "cancelled", "Cancelled"
        EXPIRED = "expired", "Expired"

    # These hold the item's dates: nobody else can book them.
    BLOCKING = [Status.APPROVED, Status.CONFIRMED, Status.ACTIVE]
    # Not finished yet: the account and the listing cannot be deleted.
    IN_PROGRESS = [Status.REQUESTED, Status.APPROVED, Status.CONFIRMED, Status.ACTIVE,
                   Status.RETURNED, Status.DISPUTED]
    # The exact pickup address and phone numbers are shared.
    CONTACT_SHARED = [Status.CONFIRMED, Status.ACTIVE, Status.RETURNED, Status.DISPUTED, Status.COMPLETED]

    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    listing = models.ForeignKey(Listing, on_delete=models.PROTECT, related_name="bookings")
    renter = models.ForeignKey(User, on_delete=models.PROTECT, related_name="bookings")
    start_time = models.DateTimeField()
    end_time = models.DateTimeField(help_text="Return time (not included in the booking)")
    # billed as `days` whole days plus `hours` hours (see services.price)
    days = models.PositiveSmallIntegerField(default=0)
    hours = models.PositiveSmallIntegerField(default=0)

    # copied from the listing and the settings when the request is made
    hourly_rate = models.DecimalField(**money, default=0)
    daily_rate = models.DecimalField(**money)
    rental_fee = models.DecimalField(**money)
    service_fee = models.DecimalField(**money)
    deposit = models.DecimalField(**money)
    total_amount = models.DecimalField(**money)

    status = models.CharField(max_length=12, choices=Status.choices, default=Status.REQUESTED, db_index=True)
    renter_message = models.TextField(blank=True)
    note = models.TextField(blank=True, help_text="Rejection or cancellation reason")
    cancelled_by = models.ForeignKey(User, on_delete=models.SET_NULL, null=True, blank=True, related_name="+")

    payment_due_at = models.DateTimeField(null=True, blank=True)
    approved_at = models.DateTimeField(null=True, blank=True)
    confirmed_at = models.DateTimeField(null=True, blank=True)
    handed_over_at = models.DateTimeField(null=True, blank=True, help_text="Owner recorded the pickup report")
    picked_up_at = models.DateTimeField(null=True, blank=True)
    returned_at = models.DateTimeField(null=True, blank=True)
    completed_at = models.DateTimeField(null=True, blank=True)
    is_late = models.BooleanField(default=False)
    pickup_reminder_sent = models.BooleanField(default=False)
    return_reminder_sent = models.BooleanField(default=False)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        ordering = ["-created_at"]
        indexes = [models.Index(fields=["listing", "start_time", "end_time"])]

    def __str__(self):
        return f"{self.listing.title}: {self.start_time:%Y-%m-%d %H:%M} to {self.end_time:%Y-%m-%d %H:%M} ({self.status})"

    @property
    def total_hours(self):
        return self.days * 24 + self.hours

    @property
    def owner(self):
        return self.listing.owner

    @property
    def reference(self):
        return "BK-" + self.id.hex[:8].upper()


class Payment(models.Model):
    class Kind(models.TextChoices):
        CHARGE = "charge", "Charge"
        RENTAL_REFUND = "rental_refund", "Rental refund"
        DEPOSIT_REFUND = "deposit_refund", "Deposit refund"

    class Status(models.TextChoices):
        PENDING = "pending", "Pending"
        SUCCEEDED = "succeeded", "Succeeded"
        FAILED = "failed", "Failed"
        EXPIRED = "expired", "Expired"

    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    booking = models.ForeignKey(Booking, on_delete=models.PROTECT, related_name="payments")
    kind = models.CharField(max_length=16, choices=Kind.choices)
    amount = models.DecimalField(**money)
    status = models.CharField(max_length=10, choices=Status.choices, default=Status.PENDING)
    provider_ref = models.CharField(max_length=100, blank=True, db_index=True)
    receipt_no = models.CharField(max_length=30, unique=True, null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        ordering = ["-created_at"]


class PaymentEvent(models.Model):
    """Webhook events from the payment provider. The unique event id
    makes processing safe to repeat."""

    event_id = models.CharField(max_length=100, primary_key=True)
    payment = models.ForeignKey(Payment, on_delete=models.SET_NULL, null=True, blank=True, related_name="events")
    event_type = models.CharField(max_length=40)
    payload = models.JSONField(default=dict)
    received_at = models.DateTimeField(auto_now_add=True)
    processed = models.BooleanField(default=False)

    class Meta:
        ordering = ["-received_at"]


class EarningsEntry(models.Model):
    """Credit to the owner for a completed booking (no payouts in this project)."""

    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    owner = models.ForeignKey(User, on_delete=models.PROTECT, related_name="earnings")
    booking = models.OneToOneField(Booking, on_delete=models.PROTECT, related_name="earning")
    amount = models.DecimalField(**money)
    note = models.CharField(max_length=120, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["-created_at"]
        verbose_name_plural = "earnings ledger"


class ConditionReport(models.Model):
    class Stage(models.TextChoices):
        PICKUP = "pickup", "Pickup"
        RETURN = "return", "Return"

    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    booking = models.ForeignKey(Booking, on_delete=models.CASCADE, related_name="condition_reports")
    stage = models.CharField(max_length=8, choices=Stage.choices)
    notes = models.TextField()
    photo_urls = models.JSONField(default=list, blank=True, help_text="Storage paths of the photos")
    created_by = models.ForeignKey(User, on_delete=models.PROTECT, related_name="+")
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["created_at"]


class Review(models.Model):
    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    booking = models.ForeignKey(Booking, on_delete=models.CASCADE, related_name="reviews")
    reviewer = models.ForeignKey(User, on_delete=models.CASCADE, related_name="reviews_written")
    reviewee = models.ForeignKey(User, on_delete=models.CASCADE, related_name="reviews_received")
    # set when the renter reviews: the rating also counts for the item
    listing = models.ForeignKey(Listing, on_delete=models.CASCADE, null=True, blank=True, related_name="reviews")
    rating = models.PositiveSmallIntegerField(validators=[MinValueValidator(1), MaxValueValidator(5)])
    comment = models.TextField(blank=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["-created_at"]
        constraints = [models.UniqueConstraint(fields=["booking", "reviewer"], name="one_review_per_party")]


class Report(models.Model):
    class TargetType(models.TextChoices):
        LISTING = "listing", "Listing"
        USER = "user", "User"

    class Status(models.TextChoices):
        OPEN = "open", "Open"
        ACTION_TAKEN = "action_taken", "Action taken"
        DISMISSED = "dismissed", "Dismissed"

    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    reporter = models.ForeignKey(User, on_delete=models.CASCADE, related_name="reports_made")
    target_type = models.CharField(max_length=8, choices=TargetType.choices)
    target_id = models.UUIDField()
    reason = models.TextField()
    status = models.CharField(max_length=14, choices=Status.choices, default=Status.OPEN, db_index=True)
    admin_note = models.TextField(blank=True)
    resolved_by = models.ForeignKey(User, on_delete=models.SET_NULL, null=True, blank=True, related_name="+")
    resolved_at = models.DateTimeField(null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["-created_at"]


class Dispute(models.Model):
    class Status(models.TextChoices):
        OPEN = "open", "Open"
        UNDER_REVIEW = "under_review", "Under review"
        RESOLVED = "resolved", "Resolved"

    class Decision(models.TextChoices):
        FULL_REFUND = "full_refund", "Full deposit refund"
        PARTIAL_DEDUCTION = "partial_deduction", "Partial deduction"
        FULL_DEDUCTION = "full_deduction", "Full deduction"

    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    booking = models.OneToOneField(Booking, on_delete=models.CASCADE, related_name="dispute")
    raised_by = models.ForeignKey(User, on_delete=models.PROTECT, related_name="+")
    description = models.TextField()
    evidence_urls = models.JSONField(default=list, blank=True)
    status = models.CharField(max_length=12, choices=Status.choices, default=Status.OPEN, db_index=True)
    decision = models.CharField(max_length=18, choices=Decision.choices, blank=True)
    deduction_amount = models.DecimalField(**money, null=True, blank=True)
    admin_note = models.TextField(blank=True)
    decided_by = models.ForeignKey(User, on_delete=models.SET_NULL, null=True, blank=True, related_name="+")
    decided_at = models.DateTimeField(null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["-created_at"]


class Notification(models.Model):
    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    user = models.ForeignKey(User, on_delete=models.CASCADE, related_name="notifications")
    type = models.CharField(max_length=30)
    title = models.CharField(max_length=120)
    message = models.TextField()
    booking = models.ForeignKey(Booking, on_delete=models.CASCADE, null=True, blank=True, related_name="+")
    is_read = models.BooleanField(default=False)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["-created_at"]


class AuditLog(models.Model):
    """Record of every admin action."""

    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    admin = models.ForeignKey(User, on_delete=models.SET_NULL, null=True, related_name="+")
    action = models.CharField(max_length=40)
    target_type = models.CharField(max_length=12)
    target_id = models.CharField(max_length=40)
    details = models.JSONField(default=dict, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["-created_at"]


def notify(user, type, title, message, booking=None):
    """Store an in-app notification. The same event would be pushed to
    the user's phones through FCM (see push.py)."""
    from .push import send_push

    n = Notification.objects.create(user=user, type=type, title=title, message=message, booking=booking)
    send_push(user, title, message)
    return n


def audit(admin, action, target, details=None):
    target_type = {"Listing": "listing", "User": "user", "Booking": "booking", "Dispute": "dispute",
                   "Category": "category", "ProhibitedItem": "rule", "Report": "report",
                   "SystemSetting": "setting"}.get(type(target).__name__, type(target).__name__.lower())
    return AuditLog.objects.create(
        admin=admin, action=action, target_type=target_type, target_id=str(target.pk), details=details or {}
    )
