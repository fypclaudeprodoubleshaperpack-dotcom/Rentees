from datetime import timedelta

from django.conf import settings
from django.core.validators import MinValueValidator
from django.db import models
from django.utils.text import slugify


class RentalPlan(models.TextChoices):
    """The four rental periods a renter can price."""

    HOUR_1 = "hour_1", "1 hour"
    HOURS_5 = "hours_5", "5 hours"
    HOURS_12 = "hours_12", "12 hours"
    DAY_1 = "day_1", "1 day"


PLAN_HOURS = {
    RentalPlan.HOUR_1: 1,
    RentalPlan.HOURS_5: 5,
    RentalPlan.HOURS_12: 12,
    RentalPlan.DAY_1: 24,
}

PLAN_PRICE_FIELD = {
    RentalPlan.HOUR_1: "price_1_hour",
    RentalPlan.HOURS_5: "price_5_hours",
    RentalPlan.HOURS_12: "price_12_hours",
    RentalPlan.DAY_1: "price_1_day",
}


class Category(models.Model):
    name = models.CharField(max_length=100, unique=True)
    slug = models.SlugField(max_length=120, unique=True, blank=True)
    description = models.TextField(blank=True)
    icon = models.ImageField(upload_to="categories/", blank=True, null=True)
    is_active = models.BooleanField(default=True)
    sort_order = models.PositiveIntegerField(default=0)

    class Meta:
        ordering = ["sort_order", "name"]
        verbose_name_plural = "categories"

    def __str__(self):
        return self.name

    def save(self, *args, **kwargs):
        if not self.slug:
            self.slug = slugify(self.name)[:120]
        super().save(*args, **kwargs)


price_field = dict(
    max_digits=10, decimal_places=2, null=True, blank=True,
    validators=[MinValueValidator(0)],
)


class Product(models.Model):
    class Status(models.TextChoices):
        PENDING = "pending", "Pending approval"
        APPROVED = "approved", "Approved"
        REJECTED = "rejected", "Rejected"

    renter = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name="products",
        limit_choices_to={"role": "renter"},
    )
    category = models.ForeignKey(Category, on_delete=models.PROTECT, related_name="products")
    title = models.CharField(max_length=200)
    description = models.TextField(blank=True)
    city = models.CharField(max_length=100, blank=True, db_index=True)
    address = models.CharField(max_length=255, blank=True)
    latitude = models.DecimalField(max_digits=9, decimal_places=6, null=True, blank=True)
    longitude = models.DecimalField(max_digits=9, decimal_places=6, null=True, blank=True)
    # how many identical units the renter has
    stock = models.PositiveIntegerField(default=1, validators=[MinValueValidator(1)])

    # Prices per rental plan. Leave a plan empty if it is not offered.
    price_1_hour = models.DecimalField(**price_field)
    price_5_hours = models.DecimalField(**price_field)
    price_12_hours = models.DecimalField(**price_field)
    price_1_day = models.DecimalField(**price_field)
    security_deposit = models.DecimalField(
        max_digits=10, decimal_places=2, default=0, validators=[MinValueValidator(0)]
    )

    status = models.CharField(max_length=10, choices=Status.choices, default=Status.PENDING, db_index=True)
    rejection_reason = models.CharField(max_length=255, blank=True)
    is_available = models.BooleanField(default=True, help_text="Renter can pause the listing.")
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        ordering = ["-created_at"]

    def __str__(self):
        return self.title

    def price_for(self, plan):
        return getattr(self, PLAN_PRICE_FIELD[plan])

    @property
    def offered_plans(self):
        return [p.value for p in RentalPlan if self.price_for(p) is not None]

    @property
    def min_price(self):
        prices = [self.price_for(p) for p in RentalPlan if self.price_for(p) is not None]
        return min(prices) if prices else None

    def booked_units(self, start, end, exclude_order_id=None):
        """Units already taken by confirmed/running orders that overlap [start, end)."""
        from rentals.models import Order

        qs = self.orders.filter(
            status__in=Order.BLOCKING_STATUSES, start_time__lt=end, end_time__gt=start
        )
        if exclude_order_id:
            qs = qs.exclude(pk=exclude_order_id)
        return qs.aggregate(n=models.Sum("units"))["n"] or 0

    def available_units(self, start, end, exclude_order_id=None):
        return max(self.stock - self.booked_units(start, end, exclude_order_id), 0)

    @staticmethod
    def end_time_for(start, plan, plan_quantity):
        return start + timedelta(hours=PLAN_HOURS[plan] * plan_quantity)


class ProductImage(models.Model):
    product = models.ForeignKey(Product, on_delete=models.CASCADE, related_name="images")
    image = models.ImageField(upload_to="products/%Y/%m/")
    is_primary = models.BooleanField(default=False)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["-is_primary", "id"]

    def __str__(self):
        return f"Image {self.pk} of {self.product_id}"


class Favorite(models.Model):
    user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name="favorites")
    product = models.ForeignKey(Product, on_delete=models.CASCADE, related_name="favorited_by")
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["-created_at"]
        constraints = [models.UniqueConstraint(fields=["user", "product"], name="unique_favorite")]
