"""All tables of RentEase (data dictionary 3.21-3.43), as SQLAlchemy 2 models.

Money is stored as NUMERIC(10, 2) and handled as Decimal. Times are
stored in UTC. Ids are UUIDs, except categories and prohibited items.
"""
import uuid
from datetime import date, datetime
from decimal import Decimal

from sqlalchemy import (
    JSON, Boolean, Date, ForeignKey, Index, Integer, Numeric, String, Text, UniqueConstraint, Uuid,
)
from sqlalchemy.orm import Mapped, mapped_column, relationship

from .db import Base, UTCDateTime, now

Money = Numeric(10, 2, asdecimal=True)
Coord = Numeric(9, 6, asdecimal=True)
Rating = Numeric(3, 2, asdecimal=True)


def uid():
    return uuid.uuid4()


class Choices:
    """String constants with labels, like an enum that is easy to store."""

    LABELS: dict = {}

    @classmethod
    def values(cls):
        return list(cls.LABELS)

    @classmethod
    def label(cls, value):
        return cls.LABELS.get(value, value)


# ====================================================================== accounts

class Role(Choices):
    USER, ADMIN = "user", "admin"
    LABELS = {USER: "User", ADMIN: "Admin"}


class UserStatus(Choices):
    ACTIVE, SUSPENDED, DELETED = "active", "suspended", "deleted"
    LABELS = {ACTIVE: "Active", SUSPENDED: "Suspended", DELETED: "Deleted"}


class User(Base):
    """One account can both list items (owner) and rent items (renter).
    The only other role is the admin."""

    __tablename__ = "users"

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=uid)
    email: Mapped[str] = mapped_column(String(120), unique=True, index=True)
    password: Mapped[str] = mapped_column(String(200))
    full_name: Mapped[str] = mapped_column(String(100))
    phone: Mapped[str] = mapped_column(String(20), default="")
    role: Mapped[str] = mapped_column(String(10), default=Role.USER, index=True)
    status: Mapped[str] = mapped_column(String(12), default=UserStatus.ACTIVE, index=True)
    photo: Mapped[str | None] = mapped_column(String(255), nullable=True)
    avg_rating: Mapped[Decimal | None] = mapped_column(Rating, nullable=True)
    review_count: Mapped[int] = mapped_column(Integer, default=0)
    date_joined: Mapped[datetime] = mapped_column(UTCDateTime, default=now)
    last_login: Mapped[datetime | None] = mapped_column(UTCDateTime, nullable=True)

    addresses: Mapped[list["Address"]] = relationship(
        back_populates="user", cascade="all, delete-orphan", order_by="(Address.is_default.desc(), Address.label)")
    device_tokens: Mapped[list["DeviceToken"]] = relationship(back_populates="user", cascade="all, delete-orphan")

    @property
    def is_admin(self):
        return self.role == Role.ADMIN

    @property
    def is_active(self):
        return self.status == UserStatus.ACTIVE

    def __repr__(self):
        return f"<User {self.email}>"


class Address(Base):
    """A saved pickup address. Its exact text is never shown publicly."""

    __tablename__ = "addresses"

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=uid)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    label: Mapped[str] = mapped_column(String(40))
    address_text: Mapped[str] = mapped_column(Text)
    area_text: Mapped[str] = mapped_column(String(80), default="")
    latitude: Mapped[Decimal | None] = mapped_column(Coord, nullable=True)
    longitude: Mapped[Decimal | None] = mapped_column(Coord, nullable=True)
    is_default: Mapped[bool] = mapped_column(Boolean, default=False)

    user: Mapped[User] = relationship(back_populates="addresses")


class DeviceToken(Base):
    """FCM registration token of a user's phone or browser (push notifications)."""

    __tablename__ = "device_tokens"

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=uid)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    fcm_token: Mapped[str] = mapped_column(Text, unique=True)
    updated_at: Mapped[datetime] = mapped_column(UTCDateTime, default=now, onupdate=now)

    user: Mapped[User] = relationship(back_populates="device_tokens")


class RefreshToken(Base):
    """Issued refresh tokens. A token is revoked when it is used (rotation),
    on logout, and when the user is suspended or changes the password.
    Using a revoked token again revokes all of that user's tokens."""

    __tablename__ = "refresh_tokens"

    jti: Mapped[str] = mapped_column(String(64), primary_key=True)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    expires_at: Mapped[datetime] = mapped_column(UTCDateTime)
    revoked_at: Mapped[datetime | None] = mapped_column(UTCDateTime, nullable=True)
    created_at: Mapped[datetime] = mapped_column(UTCDateTime, default=now)


# ====================================================================== catalog

class Category(Base):
    __tablename__ = "categories"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    name: Mapped[str] = mapped_column(String(60), unique=True)
    description: Mapped[str] = mapped_column(String(200), default="")
    is_prohibited: Mapped[bool] = mapped_column(Boolean, default=False)
    is_active: Mapped[bool] = mapped_column(Boolean, default=True)
    sort_order: Mapped[int] = mapped_column(Integer, default=0)


class RuleType(Choices):
    PROHIBITED, RESTRICTED = "prohibited", "restricted"
    LABELS = {PROHIBITED: "Prohibited", RESTRICTED: "Restricted"}


class ProhibitedItem(Base):
    """A word that owners may not list (prohibited) or that the admin
    should look at closely (restricted)."""

    __tablename__ = "prohibited_items"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    keyword: Mapped[str] = mapped_column(String(80), unique=True)
    rule_type: Mapped[str] = mapped_column(String(12), default=RuleType.PROHIBITED)
    note: Mapped[str] = mapped_column(Text, default="")
    created_by_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id", ondelete="SET NULL"), nullable=True)
    created_at: Mapped[datetime] = mapped_column(UTCDateTime, default=now)


class Condition(Choices):
    NEW, GOOD, FAIR = "new", "good", "fair"
    LABELS = {NEW: "New", GOOD: "Good", FAIR: "Fair"}


class ListingStatus(Choices):
    DRAFT, PENDING_REVIEW, ACTIVE = "draft", "pending_review", "active"
    PAUSED, REJECTED, DELETED = "paused", "rejected", "deleted"
    LABELS = {DRAFT: "Draft", PENDING_REVIEW: "Pending review", ACTIVE: "Active", PAUSED: "Paused",
              REJECTED: "Rejected", DELETED: "Deleted"}


class Listing(Base):
    __tablename__ = "listings"

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=uid)
    owner_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    category_id: Mapped[int] = mapped_column(ForeignKey("categories.id", ondelete="RESTRICT"), index=True)
    title: Mapped[str] = mapped_column(String(120))
    description: Mapped[str] = mapped_column(Text)
    condition: Mapped[str] = mapped_column(String(10), default=Condition.GOOD)
    hourly_rate: Mapped[Decimal] = mapped_column(Money)
    daily_rate: Mapped[Decimal] = mapped_column(Money)
    deposit: Mapped[Decimal] = mapped_column(Money)

    # exact pickup point: shown only to the renter of a confirmed booking
    pickup_address: Mapped[str] = mapped_column(Text)
    latitude: Mapped[Decimal | None] = mapped_column(Coord, nullable=True)
    longitude: Mapped[Decimal | None] = mapped_column(Coord, nullable=True)
    # approximate area shown publicly, e.g. "Model Town, Gujrat"
    area_text: Mapped[str] = mapped_column(String(80))

    available_from: Mapped[date] = mapped_column(Date)
    available_to: Mapped[date | None] = mapped_column(Date, nullable=True)

    status: Mapped[str] = mapped_column(String(16), default=ListingStatus.PENDING_REVIEW, index=True)
    reject_reason: Mapped[str] = mapped_column(Text, default="")
    # restricted keywords found in the text, for the admin reviewing it
    flagged_keywords: Mapped[str] = mapped_column(String(255), default="")
    avg_rating: Mapped[Decimal | None] = mapped_column(Rating, nullable=True)
    review_count: Mapped[int] = mapped_column(Integer, default=0)
    view_count: Mapped[int] = mapped_column(Integer, default=0)
    created_at: Mapped[datetime] = mapped_column(UTCDateTime, default=now)
    updated_at: Mapped[datetime] = mapped_column(UTCDateTime, default=now, onupdate=now)

    owner: Mapped[User] = relationship(foreign_keys=[owner_id])
    category: Mapped[Category] = relationship()
    images: Mapped[list["ListingImage"]] = relationship(
        back_populates="listing", cascade="all, delete-orphan", order_by="(ListingImage.sort_order, ListingImage.id)")
    blocks: Mapped[list["AvailabilityBlock"]] = relationship(
        back_populates="listing", cascade="all, delete-orphan", order_by="AvailabilityBlock.start_date")
    embedding: Mapped["ItemEmbedding | None"] = relationship(back_populates="listing", cascade="all, delete-orphan")

    @property
    def search_text(self):
        return f"{self.title} {self.title} {self.category.name} {self.description} {self.area_text}"

    @property
    def approx_latitude(self):
        # about 1 km precision: enough for "nearby", not enough to find a house
        return None if self.latitude is None else round(float(self.latitude), 2)

    @property
    def approx_longitude(self):
        return None if self.longitude is None else round(float(self.longitude), 2)


class ListingImage(Base):
    __tablename__ = "listing_images"

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=uid)
    listing_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("listings.id", ondelete="CASCADE"), index=True)
    image: Mapped[str] = mapped_column(String(255))
    sort_order: Mapped[int] = mapped_column(Integer, default=0)

    listing: Mapped[Listing] = relationship(back_populates="images")


class AvailabilityBlock(Base):
    """Dates the owner marked as not available (both days included)."""

    __tablename__ = "availability_blocks"

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=uid)
    listing_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("listings.id", ondelete="CASCADE"), index=True)
    start_date: Mapped[date] = mapped_column(Date)
    end_date: Mapped[date] = mapped_column(Date)

    listing: Mapped[Listing] = relationship(back_populates="blocks")


class ItemEmbedding(Base):
    """Text vector of a listing for AI search and recommendations
    ({word: weight}, see search.py). Rebuilt when the listing changes."""

    __tablename__ = "item_embeddings"

    listing_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("listings.id", ondelete="CASCADE"), primary_key=True)
    embedding: Mapped[dict] = mapped_column(JSON, default=dict)
    model_name: Mapped[str] = mapped_column(String(80))
    updated_at: Mapped[datetime] = mapped_column(UTCDateTime, default=now, onupdate=now)

    listing: Mapped[Listing] = relationship(back_populates="embedding")


class Favourite(Base):
    __tablename__ = "favourites"
    __table_args__ = (UniqueConstraint("user_id", "listing_id", name="unique_favourite"),)

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    listing_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("listings.id", ondelete="CASCADE"), index=True)
    created_at: Mapped[datetime] = mapped_column(UTCDateTime, default=now)


class RecentView(Base):
    __tablename__ = "recent_views"
    __table_args__ = (UniqueConstraint("user_id", "listing_id", name="unique_recent_view"),)

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=uid)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    listing_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("listings.id", ondelete="CASCADE"), index=True)
    viewed_at: Mapped[datetime] = mapped_column(UTCDateTime, default=now)


# ====================================================================== rentals

class SystemSetting(Base):
    """Values used by business rules, changed by the admin."""

    __tablename__ = "system_settings"

    DEFAULTS = {
        "service_fee_rate": ("0.10", "Platform fee as a share of the rental fee (0.10 = 10%)"),
        "payment_window_hours": ("24", "Hours the renter has to pay after approval"),
        "request_timeout_hours": ("48", "Hours the owner has to answer a request"),
        "dispute_window_hours": ("48", "Hours after return to raise a dispute"),
        "max_booking_days": ("30", "Longest booking in days"),
        "min_booking_hours": ("1", "Shortest booking in hours"),
        "late_cancel_refund_rate": ("0.50", "Share of the rental fee refunded when the renter cancels on or after the start date"),
    }

    key: Mapped[str] = mapped_column(String(40), primary_key=True)
    value: Mapped[str] = mapped_column(String(80))
    updated_by_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id", ondelete="SET NULL"), nullable=True)
    updated_at: Mapped[datetime] = mapped_column(UTCDateTime, default=now, onupdate=now)


class BookingStatus(Choices):
    REQUESTED, APPROVED, CONFIRMED, ACTIVE = "requested", "approved", "confirmed", "active"
    RETURNED, DISPUTED, COMPLETED = "returned", "disputed", "completed"
    REJECTED, CANCELLED, EXPIRED = "rejected", "cancelled", "expired"
    LABELS = {
        REQUESTED: "Requested", APPROVED: "Approved (waiting for payment)", CONFIRMED: "Confirmed (paid)",
        ACTIVE: "Active (item with renter)", RETURNED: "Returned", DISPUTED: "Disputed", COMPLETED: "Completed",
        REJECTED: "Rejected", CANCELLED: "Cancelled", EXPIRED: "Expired",
    }
    # these hold the item's time: nobody else can book it
    BLOCKING = [APPROVED, CONFIRMED, ACTIVE]
    # not finished yet: the account and the listing cannot be deleted
    IN_PROGRESS = [REQUESTED, APPROVED, CONFIRMED, ACTIVE, RETURNED, DISPUTED]
    # the exact pickup address and phone numbers are shared
    CONTACT_SHARED = [CONFIRMED, ACTIVE, RETURNED, DISPUTED, COMPLETED]


class Booking(Base):
    __tablename__ = "bookings"
    __table_args__ = (Index("ix_bookings_listing_times", "listing_id", "start_time", "end_time"),)

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=uid)
    listing_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("listings.id", ondelete="RESTRICT"), index=True)
    renter_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="RESTRICT"), index=True)
    start_time: Mapped[datetime] = mapped_column(UTCDateTime)
    # return time (not included in the booking)
    end_time: Mapped[datetime] = mapped_column(UTCDateTime)
    # billed as `days` whole days plus `hours` hours (see bookings.price)
    days: Mapped[int] = mapped_column(Integer, default=0)
    hours: Mapped[int] = mapped_column(Integer, default=0)

    # copied from the listing and the settings when the request is made
    hourly_rate: Mapped[Decimal] = mapped_column(Money, default=Decimal("0"))
    daily_rate: Mapped[Decimal] = mapped_column(Money)
    rental_fee: Mapped[Decimal] = mapped_column(Money)
    service_fee: Mapped[Decimal] = mapped_column(Money)
    deposit: Mapped[Decimal] = mapped_column(Money)
    total_amount: Mapped[Decimal] = mapped_column(Money)

    status: Mapped[str] = mapped_column(String(12), default=BookingStatus.REQUESTED, index=True)
    renter_message: Mapped[str] = mapped_column(Text, default="")
    note: Mapped[str] = mapped_column(Text, default="")  # rejection or cancellation reason
    cancelled_by_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id", ondelete="SET NULL"), nullable=True)

    payment_due_at: Mapped[datetime | None] = mapped_column(UTCDateTime, nullable=True)
    approved_at: Mapped[datetime | None] = mapped_column(UTCDateTime, nullable=True)
    confirmed_at: Mapped[datetime | None] = mapped_column(UTCDateTime, nullable=True)
    handed_over_at: Mapped[datetime | None] = mapped_column(UTCDateTime, nullable=True)
    picked_up_at: Mapped[datetime | None] = mapped_column(UTCDateTime, nullable=True)
    returned_at: Mapped[datetime | None] = mapped_column(UTCDateTime, nullable=True)
    completed_at: Mapped[datetime | None] = mapped_column(UTCDateTime, nullable=True)
    is_late: Mapped[bool] = mapped_column(Boolean, default=False)
    pickup_reminder_sent: Mapped[bool] = mapped_column(Boolean, default=False)
    return_reminder_sent: Mapped[bool] = mapped_column(Boolean, default=False)
    created_at: Mapped[datetime] = mapped_column(UTCDateTime, default=now)
    updated_at: Mapped[datetime] = mapped_column(UTCDateTime, default=now, onupdate=now)

    listing: Mapped[Listing] = relationship()
    renter: Mapped[User] = relationship(foreign_keys=[renter_id])
    payments: Mapped[list["Payment"]] = relationship(back_populates="booking", order_by="Payment.created_at.desc()")
    condition_reports: Mapped[list["ConditionReport"]] = relationship(
        back_populates="booking", cascade="all, delete-orphan", order_by="ConditionReport.created_at")
    reviews: Mapped[list["Review"]] = relationship(
        back_populates="booking", cascade="all, delete-orphan", order_by="Review.created_at.desc()")
    dispute: Mapped["Dispute | None"] = relationship(back_populates="booking", cascade="all, delete-orphan")

    @property
    def owner(self):
        return self.listing.owner

    @property
    def total_hours(self):
        return self.days * 24 + self.hours

    @property
    def reference(self):
        return "BK-" + self.id.hex[:8].upper()

    @property
    def status_label(self):
        return BookingStatus.label(self.status)


class PaymentKind(Choices):
    CHARGE, RENTAL_REFUND, DEPOSIT_REFUND = "charge", "rental_refund", "deposit_refund"
    LABELS = {CHARGE: "Charge", RENTAL_REFUND: "Rental refund", DEPOSIT_REFUND: "Deposit refund"}


class PaymentStatus(Choices):
    PENDING, SUCCEEDED, FAILED, EXPIRED = "pending", "succeeded", "failed", "expired"
    LABELS = {PENDING: "Pending", SUCCEEDED: "Succeeded", FAILED: "Failed", EXPIRED: "Expired"}


def new_receipt_no():
    return "RE-" + uuid.uuid4().hex[:10].upper()


class Payment(Base):
    __tablename__ = "payments"

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=uid)
    booking_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("bookings.id", ondelete="RESTRICT"), index=True)
    kind: Mapped[str] = mapped_column(String(16))
    amount: Mapped[Decimal] = mapped_column(Money)
    status: Mapped[str] = mapped_column(String(10), default=PaymentStatus.PENDING)
    provider_ref: Mapped[str] = mapped_column(String(100), default="", index=True)
    receipt_no: Mapped[str | None] = mapped_column(String(30), unique=True, nullable=True)
    created_at: Mapped[datetime] = mapped_column(UTCDateTime, default=now)
    updated_at: Mapped[datetime] = mapped_column(UTCDateTime, default=now, onupdate=now)

    booking: Mapped[Booking] = relationship(back_populates="payments")


class PaymentEvent(Base):
    """Webhook events from the payment provider. The unique event id makes
    processing safe to repeat."""

    __tablename__ = "payment_events"

    event_id: Mapped[str] = mapped_column(String(100), primary_key=True)
    payment_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("payments.id", ondelete="SET NULL"), nullable=True)
    event_type: Mapped[str] = mapped_column(String(40))
    payload: Mapped[dict] = mapped_column(JSON, default=dict)
    received_at: Mapped[datetime] = mapped_column(UTCDateTime, default=now)
    processed: Mapped[bool] = mapped_column(Boolean, default=False)


class EarningsEntry(Base):
    """Credit to the owner for a completed booking (no payouts in this project)."""

    __tablename__ = "earnings_entries"

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=uid)
    owner_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="RESTRICT"), index=True)
    booking_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("bookings.id", ondelete="RESTRICT"), unique=True)
    amount: Mapped[Decimal] = mapped_column(Money)
    note: Mapped[str] = mapped_column(String(120), default="")
    created_at: Mapped[datetime] = mapped_column(UTCDateTime, default=now)

    booking: Mapped[Booking] = relationship()


class Stage(Choices):
    PICKUP, RETURN = "pickup", "return"
    LABELS = {PICKUP: "Pickup", RETURN: "Return"}


class ConditionReport(Base):
    __tablename__ = "condition_reports"

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=uid)
    booking_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("bookings.id", ondelete="CASCADE"), index=True)
    stage: Mapped[str] = mapped_column(String(8))
    notes: Mapped[str] = mapped_column(Text)
    photo_urls: Mapped[list] = mapped_column(JSON, default=list)  # storage paths of the photos
    created_by_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="RESTRICT"))
    created_at: Mapped[datetime] = mapped_column(UTCDateTime, default=now)

    booking: Mapped[Booking] = relationship(back_populates="condition_reports")
    created_by: Mapped[User] = relationship()


class Review(Base):
    __tablename__ = "reviews"
    __table_args__ = (UniqueConstraint("booking_id", "reviewer_id", name="one_review_per_party"),)

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=uid)
    booking_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("bookings.id", ondelete="CASCADE"), index=True)
    reviewer_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    reviewee_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    # set when the renter reviews: the rating also counts for the item
    listing_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("listings.id", ondelete="CASCADE"), nullable=True)
    rating: Mapped[int] = mapped_column(Integer)
    comment: Mapped[str] = mapped_column(Text, default="")
    created_at: Mapped[datetime] = mapped_column(UTCDateTime, default=now)

    booking: Mapped[Booking] = relationship(back_populates="reviews")
    reviewer: Mapped[User] = relationship(foreign_keys=[reviewer_id])
    reviewee: Mapped[User] = relationship(foreign_keys=[reviewee_id])


class TargetType(Choices):
    LISTING, USER = "listing", "user"
    LABELS = {LISTING: "Listing", USER: "User"}


class ReportStatus(Choices):
    OPEN, ACTION_TAKEN, DISMISSED = "open", "action_taken", "dismissed"
    LABELS = {OPEN: "Open", ACTION_TAKEN: "Action taken", DISMISSED: "Dismissed"}


class Report(Base):
    __tablename__ = "reports"

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=uid)
    reporter_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    target_type: Mapped[str] = mapped_column(String(8))
    target_id: Mapped[uuid.UUID] = mapped_column(Uuid)
    reason: Mapped[str] = mapped_column(Text)
    status: Mapped[str] = mapped_column(String(14), default=ReportStatus.OPEN, index=True)
    admin_note: Mapped[str] = mapped_column(Text, default="")
    resolved_by_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id", ondelete="SET NULL"), nullable=True)
    resolved_at: Mapped[datetime | None] = mapped_column(UTCDateTime, nullable=True)
    created_at: Mapped[datetime] = mapped_column(UTCDateTime, default=now)

    reporter: Mapped[User] = relationship(foreign_keys=[reporter_id])


class DisputeStatus(Choices):
    OPEN, UNDER_REVIEW, RESOLVED = "open", "under_review", "resolved"
    LABELS = {OPEN: "Open", UNDER_REVIEW: "Under review", RESOLVED: "Resolved"}


class Decision(Choices):
    FULL_REFUND, PARTIAL_DEDUCTION, FULL_DEDUCTION = "full_refund", "partial_deduction", "full_deduction"
    LABELS = {FULL_REFUND: "Full deposit refund", PARTIAL_DEDUCTION: "Partial deduction",
              FULL_DEDUCTION: "Full deduction"}


class Dispute(Base):
    __tablename__ = "disputes"

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=uid)
    booking_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("bookings.id", ondelete="CASCADE"), unique=True)
    raised_by_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="RESTRICT"))
    description: Mapped[str] = mapped_column(Text)
    evidence_urls: Mapped[list] = mapped_column(JSON, default=list)
    status: Mapped[str] = mapped_column(String(12), default=DisputeStatus.OPEN, index=True)
    decision: Mapped[str] = mapped_column(String(18), default="")
    deduction_amount: Mapped[Decimal | None] = mapped_column(Money, nullable=True)
    admin_note: Mapped[str] = mapped_column(Text, default="")
    decided_by_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id", ondelete="SET NULL"), nullable=True)
    decided_at: Mapped[datetime | None] = mapped_column(UTCDateTime, nullable=True)
    created_at: Mapped[datetime] = mapped_column(UTCDateTime, default=now)

    booking: Mapped[Booking] = relationship(back_populates="dispute")
    raised_by: Mapped[User] = relationship(foreign_keys=[raised_by_id])


class Notification(Base):
    __tablename__ = "notifications"

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=uid)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    type: Mapped[str] = mapped_column(String(30))
    title: Mapped[str] = mapped_column(String(120))
    message: Mapped[str] = mapped_column(Text)
    booking_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("bookings.id", ondelete="CASCADE"), nullable=True)
    is_read: Mapped[bool] = mapped_column(Boolean, default=False)
    created_at: Mapped[datetime] = mapped_column(UTCDateTime, default=now)


class AuditLog(Base):
    """Record of every admin action."""

    __tablename__ = "audit_logs"

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=uid)
    admin_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.id", ondelete="SET NULL"), nullable=True)
    action: Mapped[str] = mapped_column(String(40))
    target_type: Mapped[str] = mapped_column(String(12))
    target_id: Mapped[str] = mapped_column(String(40))
    details: Mapped[dict] = mapped_column(JSON, default=dict)
    created_at: Mapped[datetime] = mapped_column(UTCDateTime, default=now)

    admin: Mapped[User | None] = relationship()
