"""
Database tables (Chapter 3, section 3.9.4 Data Dictionary).

Every class here is one table. The column names are the same as in the
data dictionary so it is easy to match the code with the report.
"""
import uuid
from datetime import date, datetime
from decimal import Decimal

from sqlalchemy import (JSON, Boolean, Date, DateTime, Float, ForeignKey, Integer,
                        Numeric, String, Text, UniqueConstraint, Uuid)
from sqlalchemy.orm import Mapped, mapped_column, relationship

from database import Base

Money = Numeric(10, 2)


def new_id():
    return uuid.uuid4()


# ---------------- accounts ----------------

class User(Base):
    __tablename__ = "users"
    user_id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=new_id)
    full_name: Mapped[str] = mapped_column(String(100))
    email: Mapped[str] = mapped_column(String(120), unique=True)
    phone: Mapped[str] = mapped_column(String(20))
    password_hash: Mapped[str] = mapped_column(String(255))
    role: Mapped[str] = mapped_column(String(10), default="user")        # user or admin
    status: Mapped[str] = mapped_column(String(12), default="active")    # active, suspended, deleted
    photo_url: Mapped[str | None] = mapped_column(Text)
    avg_rating: Mapped[Decimal | None] = mapped_column(Numeric(3, 2))
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.now)


class Address(Base):
    __tablename__ = "addresses"
    address_id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=new_id)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.user_id"))
    label: Mapped[str] = mapped_column(String(40))
    address_text: Mapped[str] = mapped_column(Text)
    lat: Mapped[float] = mapped_column(Float)
    lng: Mapped[float] = mapped_column(Float)
    is_default: Mapped[bool] = mapped_column(Boolean, default=False)


class RefreshToken(Base):
    __tablename__ = "refresh_tokens"
    token_id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=new_id)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.user_id"))
    token_hash: Mapped[str] = mapped_column(String(255), unique=True)
    family_id: Mapped[uuid.UUID] = mapped_column(Uuid)
    expires_at: Mapped[datetime] = mapped_column(DateTime)
    used_at: Mapped[datetime | None] = mapped_column(DateTime)
    revoked: Mapped[bool] = mapped_column(Boolean, default=False)


# ---------------- catalogue ----------------

class Category(Base):
    __tablename__ = "categories"
    category_id: Mapped[int] = mapped_column(Integer, primary_key=True)
    name: Mapped[str] = mapped_column(String(60), unique=True)
    is_prohibited: Mapped[bool] = mapped_column(Boolean, default=False)
    is_active: Mapped[bool] = mapped_column(Boolean, default=True)


class ProhibitedItem(Base):
    __tablename__ = "prohibited_items"
    rule_id: Mapped[int] = mapped_column(Integer, primary_key=True)
    keyword: Mapped[str] = mapped_column(String(80))
    rule_type: Mapped[str] = mapped_column(String(12), default="prohibited")  # prohibited or restricted
    note: Mapped[str | None] = mapped_column(Text)
    created_by: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.user_id"))


class Listing(Base):
    __tablename__ = "listings"
    listing_id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=new_id)
    owner_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.user_id"))
    category_id: Mapped[int] = mapped_column(ForeignKey("categories.category_id"))
    title: Mapped[str] = mapped_column(String(120))
    description: Mapped[str] = mapped_column(Text)
    condition: Mapped[str] = mapped_column(String(10))                    # new, good, fair
    daily_rate: Mapped[Decimal] = mapped_column(Money)
    deposit: Mapped[Decimal] = mapped_column(Money)
    pickup_lat: Mapped[float] = mapped_column(Float)
    pickup_lng: Mapped[float] = mapped_column(Float)
    area_text: Mapped[str] = mapped_column(String(80))
    available_from: Mapped[date] = mapped_column(Date)
    available_to: Mapped[date | None] = mapped_column(Date)
    # draft, pending_review, active, paused, rejected, deleted
    status: Mapped[str] = mapped_column(String(16), default="pending_review")
    reject_reason: Mapped[str | None] = mapped_column(Text)
    avg_rating: Mapped[Decimal | None] = mapped_column(Numeric(3, 2))
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.now)

    owner: Mapped[User] = relationship()
    category: Mapped[Category] = relationship()
    images: Mapped[list["ListingImage"]] = relationship(order_by="ListingImage.sort_order")


class ListingImage(Base):
    __tablename__ = "listing_images"
    image_id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=new_id)
    listing_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("listings.listing_id"))
    url: Mapped[str] = mapped_column(Text)
    sort_order: Mapped[int] = mapped_column(Integer, default=0)


class AvailabilityBlock(Base):
    __tablename__ = "availability_blocks"
    block_id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=new_id)
    listing_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("listings.listing_id"))
    start_date: Mapped[date] = mapped_column(Date)
    end_date: Mapped[date] = mapped_column(Date)


class ItemEmbedding(Base):
    __tablename__ = "item_embeddings"
    listing_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("listings.listing_id"), primary_key=True)
    embedding: Mapped[list] = mapped_column(JSON)       # list of numbers from the AI model
    model_name: Mapped[str] = mapped_column(String(80))
    updated_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.now)


# ---------------- bookings and money ----------------

class Booking(Base):
    __tablename__ = "bookings"
    booking_id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=new_id)
    listing_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("listings.listing_id"))
    renter_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.user_id"))
    start_date: Mapped[date] = mapped_column(Date)
    end_date: Mapped[date] = mapped_column(Date)
    days: Mapped[int] = mapped_column(Integer)
    daily_rate: Mapped[Decimal] = mapped_column(Money)
    rental_fee: Mapped[Decimal] = mapped_column(Money)
    service_fee: Mapped[Decimal] = mapped_column(Money)
    deposit: Mapped[Decimal] = mapped_column(Money)
    total_amount: Mapped[Decimal] = mapped_column(Money)
    # requested, approved, confirmed, active, returned, disputed,
    # completed, rejected, cancelled, expired
    status: Mapped[str] = mapped_column(String(12), default="requested")
    payment_due_at: Mapped[datetime | None] = mapped_column(DateTime)
    picked_up_at: Mapped[datetime | None] = mapped_column(DateTime)
    returned_at: Mapped[datetime | None] = mapped_column(DateTime)
    is_late: Mapped[bool] = mapped_column(Boolean, default=False)
    note: Mapped[str | None] = mapped_column(Text)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.now)

    listing: Mapped[Listing] = relationship()
    renter: Mapped[User] = relationship()


class Payment(Base):
    __tablename__ = "payments"
    payment_id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=new_id)
    booking_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("bookings.booking_id"))
    kind: Mapped[str] = mapped_column(String(16))          # charge, rental_refund, deposit_refund
    amount: Mapped[Decimal] = mapped_column(Money)
    status: Mapped[str] = mapped_column(String(10), default="pending")  # pending, succeeded, failed, expired
    provider_ref: Mapped[str | None] = mapped_column(String(100))
    receipt_no: Mapped[str | None] = mapped_column(String(30), unique=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.now)


class PaymentEvent(Base):
    __tablename__ = "payment_events"
    event_id: Mapped[str] = mapped_column(String(100), primary_key=True)  # same event can never be saved twice
    payment_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("payments.payment_id"))
    event_type: Mapped[str] = mapped_column(String(40))
    received_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.now)
    processed: Mapped[bool] = mapped_column(Boolean, default=False)


class EarningsEntry(Base):
    __tablename__ = "earnings_ledger"
    entry_id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=new_id)
    owner_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.user_id"))
    booking_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("bookings.booking_id"), unique=True)
    amount: Mapped[Decimal] = mapped_column(Money)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.now)


class ConditionReport(Base):
    __tablename__ = "condition_reports"
    report_id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=new_id)
    booking_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("bookings.booking_id"))
    stage: Mapped[str] = mapped_column(String(8))           # pickup or return
    notes: Mapped[str] = mapped_column(Text)
    photo_urls: Mapped[list] = mapped_column(JSON, default=list)
    created_by: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.user_id"))
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.now)


# ---------------- trust ----------------

class Review(Base):
    __tablename__ = "reviews"
    __table_args__ = (UniqueConstraint("booking_id", "reviewer_id"),)   # one review per person per booking
    review_id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=new_id)
    booking_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("bookings.booking_id"))
    reviewer_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.user_id"))
    reviewee_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.user_id"))
    rating: Mapped[int] = mapped_column(Integer)
    comment: Mapped[str | None] = mapped_column(Text)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.now)


class Report(Base):
    __tablename__ = "reports"
    report_id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=new_id)
    reporter_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.user_id"))
    target_type: Mapped[str] = mapped_column(String(8))     # listing or user
    target_id: Mapped[uuid.UUID] = mapped_column(Uuid)
    reason: Mapped[str] = mapped_column(Text)
    status: Mapped[str] = mapped_column(String(14), default="open")  # open, action_taken, dismissed
    resolved_by: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.user_id"))
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.now)


class Dispute(Base):
    __tablename__ = "disputes"
    dispute_id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=new_id)
    booking_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("bookings.booking_id"), unique=True)
    raised_by: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.user_id"))
    description: Mapped[str] = mapped_column(Text)
    evidence_urls: Mapped[list] = mapped_column(JSON, default=list)
    status: Mapped[str] = mapped_column(String(12), default="open")  # open, under_review, resolved
    decision: Mapped[str | None] = mapped_column(String(18))         # full_refund, partial_deduction, full_deduction
    deduction_amount: Mapped[Decimal | None] = mapped_column(Money)
    decided_by: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.user_id"))
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.now)


# ---------------- notifications and activity ----------------

class Notification(Base):
    __tablename__ = "notifications"
    notification_id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=new_id)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.user_id"))
    type: Mapped[str] = mapped_column(String(30))
    message: Mapped[str] = mapped_column(Text)
    is_read: Mapped[bool] = mapped_column(Boolean, default=False)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.now)


class DeviceToken(Base):
    __tablename__ = "device_tokens"
    token_id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=new_id)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.user_id"))
    fcm_token: Mapped[str] = mapped_column(Text, unique=True)
    updated_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.now)


class Favourite(Base):
    __tablename__ = "favourites"
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.user_id"), primary_key=True)
    listing_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("listings.listing_id"), primary_key=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.now)


class RecentView(Base):
    __tablename__ = "recent_views"
    view_id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=new_id)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.user_id"))
    listing_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("listings.listing_id"))
    viewed_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.now)


# ---------------- administration ----------------

class AuditLog(Base):
    __tablename__ = "audit_logs"
    log_id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=new_id)
    admin_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.user_id"))
    action: Mapped[str] = mapped_column(String(40))
    target_type: Mapped[str] = mapped_column(String(12))
    target_id: Mapped[str] = mapped_column(String(40))
    details: Mapped[dict | None] = mapped_column(JSON)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.now)


class SystemSetting(Base):
    __tablename__ = "system_settings"
    key: Mapped[str] = mapped_column(String(40), primary_key=True)
    value: Mapped[str] = mapped_column(String(80))
    updated_by: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.user_id"))
