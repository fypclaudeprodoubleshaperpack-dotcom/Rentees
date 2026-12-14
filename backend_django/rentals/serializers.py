from rest_framework import serializers

from accounts.serializers import ContactUserSerializer, PublicUserSerializer
from config.images import photo_urls

from . import services
from .models import (
    AuditLog, Booking, ConditionReport, Dispute, EarningsEntry, Notification, Payment, Review, Report,
    SystemSetting,
)


class PhotoListField(serializers.Field):
    """Storage paths -> absolute URLs."""

    def to_representation(self, paths):
        return photo_urls(self.context.get("request"), paths)


class PaymentSerializer(serializers.ModelSerializer):
    booking_reference = serializers.CharField(source="booking.reference", read_only=True)
    listing_title = serializers.CharField(source="booking.listing.title", read_only=True)

    class Meta:
        model = Payment
        fields = ["id", "booking", "booking_reference", "listing_title", "kind", "amount", "status",
                  "provider_ref", "receipt_no", "created_at"]


class ConditionReportSerializer(serializers.ModelSerializer):
    photos = PhotoListField(source="photo_urls", read_only=True)
    created_by_name = serializers.CharField(source="created_by.full_name", read_only=True)
    by_owner = serializers.SerializerMethodField()

    class Meta:
        model = ConditionReport
        fields = ["id", "stage", "notes", "photos", "created_by", "created_by_name", "by_owner", "created_at"]

    def get_by_owner(self, obj):
        return obj.created_by_id == obj.booking.listing.owner_id


class DisputeSerializer(serializers.ModelSerializer):
    evidence = PhotoListField(source="evidence_urls", read_only=True)
    raised_by_name = serializers.CharField(source="raised_by.full_name", read_only=True)
    deposit = serializers.DecimalField(source="booking.deposit", max_digits=10, decimal_places=2, read_only=True)

    class Meta:
        model = Dispute
        fields = ["id", "booking", "raised_by", "raised_by_name", "description", "evidence", "status",
                  "decision", "deduction_amount", "deposit", "admin_note", "decided_at", "created_at"]


class ReviewSerializer(serializers.ModelSerializer):
    reviewer = PublicUserSerializer(read_only=True)
    reviewee_name = serializers.CharField(source="reviewee.full_name", read_only=True)

    class Meta:
        model = Review
        fields = ["id", "booking", "reviewer", "reviewee", "reviewee_name", "listing", "rating", "comment", "created_at"]


class ListingSummary(serializers.Serializer):
    id = serializers.UUIDField()
    title = serializers.CharField()
    area_text = serializers.CharField()
    condition = serializers.CharField()
    cover = serializers.SerializerMethodField()

    def get_cover(self, obj):
        img = obj.images.first()
        if not img:
            return None
        r = self.context.get("request")
        return r.build_absolute_uri(img.image.url) if r else img.image.url


class BookingSerializer(serializers.ModelSerializer):
    listing = ListingSummary(read_only=True)
    renter = serializers.SerializerMethodField()
    owner = serializers.SerializerMethodField()
    my_role = serializers.SerializerMethodField()
    reference = serializers.CharField(read_only=True)
    status_label = serializers.CharField(source="get_status_display", read_only=True)

    class Meta:
        model = Booking
        fields = [
            "id", "reference", "listing", "renter", "owner", "my_role", "start_time", "end_time", "total_hours",
            "days", "hours", "hourly_rate", "daily_rate", "rental_fee", "service_fee", "deposit", "total_amount", "status", "status_label",
            "payment_due_at", "picked_up_at", "returned_at", "completed_at", "is_late", "created_at",
        ]

    def _user(self):
        r = self.context.get("request")
        return r.user if r else None

    def _contact(self, booking):
        user = self._user()
        return booking.status in Booking.CONTACT_SHARED or (user and user.is_admin_role)

    def get_renter(self, b):
        ser = ContactUserSerializer if self._contact(b) else PublicUserSerializer
        return ser(b.renter, context=self.context).data

    def get_owner(self, b):
        ser = ContactUserSerializer if self._contact(b) else PublicUserSerializer
        return ser(b.listing.owner, context=self.context).data

    def get_my_role(self, b):
        user = self._user()
        if not user:
            return None
        if b.renter_id == user.pk:
            return "renter"
        if b.listing.owner_id == user.pk:
            return "owner"
        return "admin" if user.is_admin_role else None


class BookingDetailSerializer(BookingSerializer):
    pickup_address = serializers.SerializerMethodField()
    condition_reports = ConditionReportSerializer(many=True, read_only=True)
    payments = PaymentSerializer(many=True, read_only=True)
    dispute = serializers.SerializerMethodField()
    reviews = ReviewSerializer(many=True, read_only=True)
    actions = serializers.SerializerMethodField()
    dispute_deadline = serializers.SerializerMethodField()
    checkout_session = serializers.SerializerMethodField()
    policy = serializers.SerializerMethodField()

    class Meta(BookingSerializer.Meta):
        fields = BookingSerializer.Meta.fields + [
            "renter_message", "note", "pickup_address", "condition_reports", "payments", "dispute",
            "reviews", "actions", "dispute_deadline", "checkout_session", "handed_over_at", "policy",
        ]

    def get_pickup_address(self, b):
        # hidden until the booking is confirmed (paid)
        if self._contact(b):
            return {"address": b.listing.pickup_address, "latitude": b.listing.latitude, "longitude": b.listing.longitude}
        return None

    def get_dispute(self, b):
        d = getattr(b, "dispute", None)
        return DisputeSerializer(d, context=self.context).data if d else None

    def get_actions(self, b):
        user = self._user()
        return services.available_actions(b, user) if user and not user.is_admin_role else []

    def get_dispute_deadline(self, b):
        return services.dispute_deadline(b)

    def get_checkout_session(self, b):
        p = b.payments.filter(kind=Payment.Kind.CHARGE, status=Payment.Status.PENDING).first()
        return p.provider_ref if p else None

    def get_policy(self, b):
        return services.POLICY


class QuoteSerializer(serializers.Serializer):
    listing = serializers.UUIDField()
    start_time = serializers.DateTimeField(help_text="Pickup time, e.g. 2026-12-15T10:00:00+05:00")
    end_time = serializers.DateTimeField(help_text="Return time")


class BookingRequestSerializer(QuoteSerializer):
    message = serializers.CharField(required=False, allow_blank=True, max_length=1000)


class ReasonSerializer(serializers.Serializer):
    reason = serializers.CharField(required=False, allow_blank=True, max_length=500)


class ConditionSerializer(serializers.Serializer):
    """Send as multipart: notes plus `photos` files."""

    notes = serializers.CharField(required=False, allow_blank=True)


class DisputeCreateSerializer(serializers.Serializer):
    description = serializers.CharField()


class ReviewCreateSerializer(serializers.Serializer):
    rating = serializers.IntegerField(min_value=1, max_value=5)
    comment = serializers.CharField(required=False, allow_blank=True, max_length=2000)


class SandboxCheckoutSerializer(serializers.Serializer):
    outcome = serializers.ChoiceField(choices=["success", "fail"])


class EarningsSerializer(serializers.ModelSerializer):
    booking_reference = serializers.CharField(source="booking.reference", read_only=True)
    listing_title = serializers.CharField(source="booking.listing.title", read_only=True)

    class Meta:
        model = EarningsEntry
        fields = ["id", "booking", "booking_reference", "listing_title", "amount", "note", "created_at"]


class NotificationSerializer(serializers.ModelSerializer):
    class Meta:
        model = Notification
        fields = ["id", "type", "title", "message", "booking", "is_read", "created_at"]
        read_only_fields = fields


class ReportSerializer(serializers.ModelSerializer):
    class Meta:
        model = Report
        fields = ["id", "target_type", "target_id", "reason", "status", "created_at"]
        read_only_fields = ["status", "created_at"]

    def validate(self, attrs):
        from accounts.models import User
        from catalog.models import Listing

        user = self.context["request"].user
        if attrs["target_type"] == Report.TargetType.LISTING:
            target = Listing.objects.filter(pk=attrs["target_id"]).first()
            if target and target.owner_id == user.pk:
                raise serializers.ValidationError("You cannot report your own listing.")
        else:
            target = User.objects.filter(pk=attrs["target_id"]).first()
            if target and target.pk == user.pk:
                raise serializers.ValidationError("You cannot report yourself.")
        if not target:
            raise serializers.ValidationError({"target_id": "Not found."})
        if not attrs["reason"].strip():
            raise serializers.ValidationError({"reason": "Say what is wrong."})
        return attrs


class AdminReportSerializer(serializers.ModelSerializer):
    reporter = PublicUserSerializer(read_only=True)
    target_name = serializers.SerializerMethodField()
    target_status = serializers.SerializerMethodField()

    class Meta:
        model = Report
        fields = ["id", "reporter", "target_type", "target_id", "target_name", "target_status", "reason",
                  "status", "admin_note", "resolved_at", "created_at"]

    def _target(self, obj):
        from accounts.models import User
        from catalog.models import Listing

        model = Listing if obj.target_type == Report.TargetType.LISTING else User
        return model.objects.filter(pk=obj.target_id).first()

    def get_target_name(self, obj):
        t = self._target(obj)
        if not t:
            return "(gone)"
        return t.title if obj.target_type == Report.TargetType.LISTING else f"{t.full_name} <{t.email}>"

    def get_target_status(self, obj):
        t = self._target(obj)
        return t.status if t else None


class AdminDisputeSerializer(DisputeSerializer):
    booking = BookingDetailSerializer(read_only=True)

    class Meta(DisputeSerializer.Meta):
        fields = DisputeSerializer.Meta.fields


class ResolveDisputeSerializer(serializers.Serializer):
    decision = serializers.ChoiceField(choices=Dispute.Decision.choices)
    deduction_amount = serializers.DecimalField(max_digits=10, decimal_places=2, required=False, allow_null=True)
    note = serializers.CharField(required=False, allow_blank=True)


class ResolveReportSerializer(serializers.Serializer):
    status = serializers.ChoiceField(choices=[Report.Status.ACTION_TAKEN, Report.Status.DISMISSED])
    action = serializers.ChoiceField(choices=["none", "remove_listing", "suspend_user"], default="none")
    note = serializers.CharField(required=False, allow_blank=True)


class SystemSettingSerializer(serializers.ModelSerializer):
    description = serializers.SerializerMethodField()

    class Meta:
        model = SystemSetting
        fields = ["key", "value", "description", "updated_at"]

    def get_description(self, obj):
        return SystemSetting.DEFAULTS.get(obj.key, ("", ""))[1]


class AuditLogSerializer(serializers.ModelSerializer):
    admin_name = serializers.CharField(source="admin.full_name", read_only=True, default=None)

    class Meta:
        model = AuditLog
        fields = ["id", "admin", "admin_name", "action", "target_type", "target_id", "details", "created_at"]
