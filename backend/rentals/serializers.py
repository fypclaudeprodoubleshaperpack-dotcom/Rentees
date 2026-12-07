from datetime import timedelta

from django.utils import timezone
from rest_framework import serializers

from accounts.serializers import PublicUserSerializer
from catalog import pricing
from catalog.models import Product, RentalPlan

from .models import Notification, Order, Review


class OrderProductSerializer(serializers.ModelSerializer):
    image = serializers.SerializerMethodField()

    class Meta:
        model = Product
        fields = ["id", "title", "city", "image"]

    def get_image(self, obj) -> str | None:
        img = next(iter(obj.images.all()), None)
        if not img:
            return None
        request = self.context.get("request")
        return request.build_absolute_uri(img.image.url) if request else img.image.url


class ReviewSerializer(serializers.ModelSerializer):
    customer = PublicUserSerializer(read_only=True)
    product_title = serializers.CharField(source="product.title", read_only=True)

    class Meta:
        model = Review
        fields = ["id", "order", "product", "product_title", "customer", "rating", "comment", "created_at"]
        read_only_fields = ["id", "order", "product", "customer", "created_at"]


class OrderSerializer(serializers.ModelSerializer):
    product = OrderProductSerializer(read_only=True)
    customer = PublicUserSerializer(read_only=True)
    renter = PublicUserSerializer(read_only=True)
    status_display = serializers.CharField(source="get_status_display", read_only=True)
    plan_display = serializers.CharField(source="get_plan_display", read_only=True)
    review = ReviewSerializer(read_only=True)
    can_cancel = serializers.SerializerMethodField()
    can_review = serializers.SerializerMethodField()

    class Meta:
        model = Order
        fields = [
            "id", "order_number", "product", "customer", "renter",
            "plan", "plan_display", "plan_quantity", "units", "start_time", "end_time",
            "unit_price", "subtotal", "security_deposit", "total_amount",
            "status", "status_display", "payment_method", "payment_status",
            "delivery_address", "contact_phone", "customer_note", "renter_note", "cancel_reason",
            "review", "can_cancel", "can_review",
            "created_at", "updated_at", "accepted_at", "started_at", "completed_at", "cancelled_at",
        ]

    def get_can_cancel(self, obj) -> bool:
        return obj.status in (Order.Status.PENDING, Order.Status.ACCEPTED)

    def get_can_review(self, obj) -> bool:
        return obj.status == Order.Status.COMPLETED and not hasattr(obj, "review")


class OrderCreateSerializer(serializers.Serializer):
    product = serializers.PrimaryKeyRelatedField(queryset=Product.objects.all())
    plan = serializers.ChoiceField(choices=RentalPlan.choices)
    plan_quantity = serializers.IntegerField(min_value=1, default=1)
    units = serializers.IntegerField(min_value=1, default=1)
    start_time = serializers.DateTimeField()
    payment_method = serializers.ChoiceField(choices=Order.PaymentMethod.choices, default=Order.PaymentMethod.CASH)
    delivery_address = serializers.CharField(max_length=255, required=False, allow_blank=True)
    contact_phone = serializers.CharField(max_length=30, required=False, allow_blank=True)
    customer_note = serializers.CharField(required=False, allow_blank=True)

    def validate(self, attrs):
        product = attrs["product"]
        user = self.context["request"].user
        if (
            product.status != Product.Status.APPROVED or not product.is_available
            or not product.renter.is_active or not product.category.is_active
        ):
            raise serializers.ValidationError({"product": "This product is not available for rent."})
        if product.renter_id == user.id:
            raise serializers.ValidationError({"product": "You cannot rent your own product."})
        if attrs["start_time"] < timezone.now() - timedelta(minutes=5):
            raise serializers.ValidationError({"start_time": "Start time cannot be in the past."})

        quote = pricing.calculate(
            product, attrs["plan"], attrs["plan_quantity"], attrs["units"], attrs["start_time"]
        )
        if not quote["is_available"]:
            raise serializers.ValidationError(
                {"start_time": f"Only {quote['available_units']} unit(s) free for that time."}
            )
        attrs["quote"] = quote
        return attrs

    def create(self, validated):
        q = validated.pop("quote")
        product = validated["product"]
        user = self.context["request"].user
        validated.setdefault("contact_phone", user.phone)
        validated.setdefault("delivery_address", user.address)
        return Order.objects.create(
            customer=user,
            renter=product.renter,
            end_time=q["end_time"],
            unit_price=q["unit_price"],
            subtotal=q["subtotal"],
            security_deposit=q["security_deposit"],
            total_amount=q["total_amount"],
            **validated,
        )


class NoteSerializer(serializers.Serializer):
    note = serializers.CharField(required=False, allow_blank=True)


class ReviewCreateSerializer(serializers.Serializer):
    rating = serializers.IntegerField(min_value=1, max_value=5)
    comment = serializers.CharField(required=False, allow_blank=True)


class AdminOrderUpdateSerializer(serializers.ModelSerializer):
    """Admin edits. Status changes still follow the order rules."""

    note = serializers.CharField(write_only=True, required=False, allow_blank=True)

    class Meta:
        model = Order
        fields = ["status", "payment_status", "payment_method", "renter_note",
                  "delivery_address", "contact_phone", "note"]


class NotificationSerializer(serializers.ModelSerializer):
    class Meta:
        model = Notification
        fields = ["id", "title", "body", "order", "is_read", "created_at"]
        read_only_fields = fields
