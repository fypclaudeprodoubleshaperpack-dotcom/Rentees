"""Categories, prohibited items, listings and what users save or view
(data dictionary 3.24-3.29, 3.40, 3.41)."""
import uuid

from django.conf import settings
from django.core.validators import MinValueValidator
from django.db import models


class Category(models.Model):
    name = models.CharField(max_length=60, unique=True)
    description = models.CharField(max_length=200, blank=True)
    is_prohibited = models.BooleanField(default=False, help_text="Listings in this category are not allowed")
    is_active = models.BooleanField(default=True, help_text="Inactive categories are hidden")
    sort_order = models.PositiveIntegerField(default=0)

    class Meta:
        ordering = ["sort_order", "name"]
        verbose_name_plural = "categories"

    def __str__(self):
        return self.name


class ProhibitedItem(models.Model):
    """A word or item name that owners may not list (prohibited) or that
    the admin should look at closely (restricted)."""

    class RuleType(models.TextChoices):
        PROHIBITED = "prohibited", "Prohibited"
        RESTRICTED = "restricted", "Restricted"

    keyword = models.CharField(max_length=80, unique=True)
    rule_type = models.CharField(max_length=12, choices=RuleType.choices, default=RuleType.PROHIBITED)
    note = models.TextField(blank=True, help_text="Explanation shown to owners")
    created_by = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True, related_name="+"
    )
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["rule_type", "keyword"]

    def __str__(self):
        return f"{self.keyword} ({self.rule_type})"


money = dict(max_digits=10, decimal_places=2, validators=[MinValueValidator(0)])


class Listing(models.Model):
    class Condition(models.TextChoices):
        NEW = "new", "New"
        GOOD = "good", "Good"
        FAIR = "fair", "Fair"

    class Status(models.TextChoices):
        DRAFT = "draft", "Draft"
        PENDING_REVIEW = "pending_review", "Pending review"
        ACTIVE = "active", "Active"
        PAUSED = "paused", "Paused"
        REJECTED = "rejected", "Rejected"
        DELETED = "deleted", "Deleted"

    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    owner = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name="listings")
    category = models.ForeignKey(Category, on_delete=models.PROTECT, related_name="listings")
    title = models.CharField(max_length=120)
    description = models.TextField()
    condition = models.CharField(max_length=10, choices=Condition.choices, default=Condition.GOOD)
    hourly_rate = models.DecimalField(**money, help_text="Price for one hour")
    daily_rate = models.DecimalField(**money, help_text="Price for a whole day (24 hours)")
    deposit = models.DecimalField(**money)

    # Exact pickup point: shown only to the renter of a confirmed booking.
    pickup_address = models.TextField()
    latitude = models.DecimalField(max_digits=9, decimal_places=6, null=True, blank=True)
    longitude = models.DecimalField(max_digits=9, decimal_places=6, null=True, blank=True)
    # Approximate area shown publicly, e.g. "Model Town, Gujrat"
    area_text = models.CharField(max_length=80)

    available_from = models.DateField()
    available_to = models.DateField(null=True, blank=True, help_text="Empty means open-ended")

    status = models.CharField(max_length=16, choices=Status.choices, default=Status.PENDING_REVIEW, db_index=True)
    reject_reason = models.TextField(blank=True)
    # restricted keywords found in the text, for the admin reviewing it
    flagged_keywords = models.CharField(max_length=255, blank=True)
    avg_rating = models.DecimalField(max_digits=3, decimal_places=2, null=True, blank=True)
    review_count = models.PositiveIntegerField(default=0)
    view_count = models.PositiveIntegerField(default=0)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        ordering = ["-created_at"]

    def __str__(self):
        return self.title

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


class ListingImage(models.Model):
    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    listing = models.ForeignKey(Listing, on_delete=models.CASCADE, related_name="images")
    image = models.ImageField(upload_to="listings/%Y/%m/")
    sort_order = models.PositiveSmallIntegerField(default=0)

    class Meta:
        ordering = ["sort_order", "id"]


class AvailabilityBlock(models.Model):
    """Dates the owner marked as not available (both days included)."""

    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    listing = models.ForeignKey(Listing, on_delete=models.CASCADE, related_name="blocks")
    start_date = models.DateField()
    end_date = models.DateField()

    class Meta:
        ordering = ["start_date"]


class ItemEmbedding(models.Model):
    """Text vector of a listing for AI search and recommendations.

    `embedding` holds term weights {word: weight}. It is rebuilt when the
    listing text changes; `model_name` says which method built it so old
    vectors can be rebuilt after a change (see catalog/search.py).
    """

    listing = models.OneToOneField(Listing, on_delete=models.CASCADE, primary_key=True, related_name="embedding")
    embedding = models.JSONField(default=dict)
    model_name = models.CharField(max_length=80)
    updated_at = models.DateTimeField(auto_now=True)


class Favourite(models.Model):
    user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name="favourites")
    listing = models.ForeignKey(Listing, on_delete=models.CASCADE, related_name="favourited_by")
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["-created_at"]
        constraints = [models.UniqueConstraint(fields=["user", "listing"], name="unique_favourite")]


class RecentView(models.Model):
    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name="recent_views")
    listing = models.ForeignKey(Listing, on_delete=models.CASCADE, related_name="recent_views")
    viewed_at = models.DateTimeField(auto_now=True)

    class Meta:
        ordering = ["-viewed_at"]
        constraints = [models.UniqueConstraint(fields=["user", "listing"], name="unique_recent_view")]
