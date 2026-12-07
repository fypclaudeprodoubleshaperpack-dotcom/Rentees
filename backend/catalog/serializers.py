from django.conf import settings
from rest_framework import serializers

from accounts.serializers import PublicUserSerializer

from .models import PLAN_PRICE_FIELD, Category, Favorite, Product, ProductImage, RentalPlan


class CategorySerializer(serializers.ModelSerializer):
    product_count = serializers.IntegerField(read_only=True)

    class Meta:
        model = Category
        fields = ["id", "name", "slug", "description", "icon", "is_active", "sort_order", "product_count"]
        read_only_fields = ["id", "product_count"]
        extra_kwargs = {"slug": {"required": False}, "is_active": {"default": True}}


class ProductImageSerializer(serializers.ModelSerializer):
    class Meta:
        model = ProductImage
        fields = ["id", "image", "is_primary", "created_at"]
        read_only_fields = ["id", "created_at"]


class ProductSerializer(serializers.ModelSerializer):
    """Read shape used everywhere a product is shown."""

    category_name = serializers.CharField(source="category.name", read_only=True)
    renter = PublicUserSerializer(read_only=True)
    images = ProductImageSerializer(many=True, read_only=True)
    offered_plans = serializers.ListField(child=serializers.CharField(), read_only=True)
    min_price = serializers.DecimalField(max_digits=10, decimal_places=2, read_only=True)
    avg_rating = serializers.FloatField(read_only=True, default=None)
    review_count = serializers.IntegerField(read_only=True, default=0)
    is_favorite = serializers.BooleanField(read_only=True, default=False)

    class Meta:
        model = Product
        fields = [
            "id", "title", "description", "category", "category_name", "city", "address",
            "latitude", "longitude", "stock",
            "price_1_hour", "price_5_hours", "price_12_hours", "price_1_day",
            "offered_plans", "min_price", "security_deposit",
            "status", "rejection_reason", "is_available",
            "images", "renter", "avg_rating", "review_count", "is_favorite",
            "created_at", "updated_at",
        ]


class ProductWriteSerializer(serializers.ModelSerializer):
    """Renter create/update. Send multipart with `uploaded_images` to attach photos."""

    uploaded_images = serializers.ListField(
        child=serializers.ImageField(), write_only=True, required=False, max_length=10,
    )

    # fields a renter can change without sending the product back for review
    NO_REVIEW_FIELDS = {"is_available", "stock", "uploaded_images"}

    class Meta:
        model = Product
        fields = [
            "id", "title", "description", "category", "city", "address", "latitude", "longitude",
            "stock", "price_1_hour", "price_5_hours", "price_12_hours", "price_1_day",
            "security_deposit", "is_available", "uploaded_images",
        ]
        read_only_fields = ["id"]
        # multipart forms omit unchecked booleans; without a default DRF reads that as False
        extra_kwargs = {"is_available": {"default": True}}

    def validate_category(self, value):
        if not value.is_active:
            raise serializers.ValidationError("This category is not active.")
        return value

    def validate(self, attrs):
        price_fields = PLAN_PRICE_FIELD.values()
        merged = {f: attrs.get(f, getattr(self.instance, f, None)) for f in price_fields}
        if all(v is None for v in merged.values()):
            raise serializers.ValidationError(
                "Set a price for at least one plan: 1 hour, 5 hours, 12 hours or 1 day."
            )
        return attrs

    def _save_images(self, product, images):
        has_primary = product.images.filter(is_primary=True).exists()
        for i, img in enumerate(images):
            ProductImage.objects.create(product=product, image=img, is_primary=not has_primary and i == 0)

    def create(self, validated):
        images = validated.pop("uploaded_images", [])
        validated["status"] = (
            Product.Status.PENDING if settings.PRODUCTS_REQUIRE_APPROVAL else Product.Status.APPROVED
        )
        product = Product.objects.create(**validated)
        self._save_images(product, images)
        return product

    def update(self, instance, validated):
        images = validated.pop("uploaded_images", [])
        needs_review = any(
            k not in self.NO_REVIEW_FIELDS and getattr(instance, k) != v for k, v in validated.items()
        )
        if needs_review and settings.PRODUCTS_REQUIRE_APPROVAL:
            instance.status = Product.Status.PENDING
            instance.rejection_reason = ""
        product = super().update(instance, validated)
        self._save_images(product, images)
        return product

    def to_representation(self, instance):
        return ProductSerializer(instance, context=self.context).data


class AdminProductSerializer(ProductWriteSerializer):
    """Admin may also change status and owner."""

    class Meta(ProductWriteSerializer.Meta):
        fields = ProductWriteSerializer.Meta.fields + ["status", "rejection_reason", "renter"]

    def update(self, instance, validated):
        images = validated.pop("uploaded_images", [])
        product = serializers.ModelSerializer.update(self, instance, validated)
        self._save_images(product, images)
        return product


class RejectSerializer(serializers.Serializer):
    reason = serializers.CharField(max_length=255, required=False, allow_blank=True)


class QuoteQuerySerializer(serializers.Serializer):
    plan = serializers.ChoiceField(choices=RentalPlan.choices)
    plan_quantity = serializers.IntegerField(min_value=1, default=1)
    units = serializers.IntegerField(min_value=1, default=1)
    start_time = serializers.DateTimeField(required=False)


class QuoteSerializer(serializers.Serializer):
    plan = serializers.CharField()
    plan_hours = serializers.IntegerField()
    plan_quantity = serializers.IntegerField()
    units = serializers.IntegerField()
    unit_price = serializers.DecimalField(max_digits=10, decimal_places=2)
    subtotal = serializers.DecimalField(max_digits=12, decimal_places=2)
    security_deposit = serializers.DecimalField(max_digits=12, decimal_places=2)
    total_amount = serializers.DecimalField(max_digits=12, decimal_places=2)
    start_time = serializers.DateTimeField()
    end_time = serializers.DateTimeField()
    available_units = serializers.IntegerField()
    is_available = serializers.BooleanField()


class FavoriteSerializer(serializers.ModelSerializer):
    product_detail = ProductSerializer(source="product", read_only=True)

    class Meta:
        model = Favorite
        fields = ["id", "product", "product_detail", "created_at"]
        read_only_fields = ["id", "created_at"]
