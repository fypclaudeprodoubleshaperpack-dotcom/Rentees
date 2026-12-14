from datetime import timedelta
from decimal import Decimal

from django.db import transaction
from django.db.models import Count, Q, Sum
from django.shortcuts import get_object_or_404
from django.utils import timezone
from drf_spectacular.utils import OpenApiParameter, extend_schema
from rest_framework import mixins, status, viewsets
from rest_framework.decorators import action
from rest_framework.exceptions import ValidationError
from rest_framework.permissions import AllowAny, IsAuthenticated
from rest_framework.response import Response
from rest_framework.views import APIView

from accounts.models import User
from catalog.models import Listing
from config.permissions import IsAdminRole, IsRegularUser

from . import services
from .models import (
    AuditLog, Booking, Dispute, EarningsEntry, Notification, Payment, Report, SystemSetting, audit, notify,
)
from .serializers import (
    AdminDisputeSerializer, AdminReportSerializer, AuditLogSerializer, BookingDetailSerializer,
    BookingRequestSerializer, BookingSerializer, ConditionSerializer, DisputeCreateSerializer,
    EarningsSerializer, NotificationSerializer, PaymentSerializer, QuoteSerializer, ReasonSerializer,
    ReportSerializer, ResolveDisputeSerializer, ResolveReportSerializer, ReviewCreateSerializer,
    ReviewSerializer, SandboxCheckoutSerializer, SystemSettingSerializer,
)

S = Booking.Status


def booking_qs():
    return Booking.objects.select_related("listing__owner", "renter").prefetch_related("listing__images")


# ====================================================================== bookings

class BookingViewSet(mixins.ListModelMixin, mixins.RetrieveModelMixin, mixins.CreateModelMixin,
                     viewsets.GenericViewSet):
    """Your bookings as a renter (`?role=renter`) or the requests on your
    items as an owner (`?role=owner`). `?status=requested,approved`."""

    permission_classes = [IsAuthenticated, IsRegularUser]

    def get_queryset(self):
        u = self.request.user
        role = self.request.query_params.get("role")
        if role == "renter":
            qs = booking_qs().filter(renter=u)
        elif role == "owner":
            qs = booking_qs().filter(listing__owner=u)
        else:
            qs = booking_qs().filter(Q(renter=u) | Q(listing__owner=u))
        st = self.request.query_params.get("status")
        if st:
            qs = qs.filter(status__in=st.split(","))
        return qs

    def get_serializer_class(self):
        return BookingSerializer if self.action == "list" else BookingDetailSerializer

    def get_throttles(self):
        self.throttle_scope = "booking" if self.action == "create" else None
        return super().get_throttles()

    def _detail(self, booking, code=status.HTTP_200_OK):
        b = booking_qs().get(pk=booking.pk)
        return Response(BookingDetailSerializer(b, context=self.get_serializer_context()).data, status=code)

    @extend_schema(request=BookingRequestSerializer, responses=BookingDetailSerializer)
    def create(self, request, *args, **kwargs):
        """UC-10: send a booking request."""
        s = BookingRequestSerializer(data=request.data)
        s.is_valid(raise_exception=True)
        d = s.validated_data
        listing = get_object_or_404(Listing, pk=d["listing"])
        b = services.request_booking(request.user, listing, d["start_time"], d["end_time"], d.get("message", ""))
        return self._detail(b, status.HTTP_201_CREATED)

    @extend_schema(request=QuoteSerializer)
    @action(detail=False, methods=["post"], permission_classes=[AllowAny])
    def quote(self, request):
        """Fees, availability and policy for dates, before requesting."""
        s = QuoteSerializer(data=request.data)
        s.is_valid(raise_exception=True)
        d = s.validated_data
        listing = get_object_or_404(Listing, pk=d["listing"], status=Listing.Status.ACTIVE)
        user = request.user if request.user.is_authenticated else None
        return Response(services.quote(listing, d["start_time"], d["end_time"], user))

    @action(detail=True, methods=["post"])
    def approve(self, request, pk=None):
        return self._detail(services.approve(self.get_object(), request.user))

    @extend_schema(request=ReasonSerializer)
    @action(detail=True, methods=["post"])
    def reject(self, request, pk=None):
        reason = request.data.get("reason", "")
        return self._detail(services.reject(self.get_object(), request.user, reason))

    @action(detail=True, methods=["get"], url_path="cancel-preview")
    def cancel_preview(self, request, pk=None):
        """UC-12 step 2: the refund that applies if you cancel now."""
        return Response(services.cancel_preview(self.get_object(), request.user))

    @extend_schema(request=ReasonSerializer)
    @action(detail=True, methods=["post"])
    def cancel(self, request, pk=None):
        return self._detail(services.cancel(self.get_object(), request.user, request.data.get("reason", "")))

    @action(detail=True, methods=["post"])
    def pay(self, request, pk=None):
        """UC-13: starts a sandbox checkout. Open the returned session with
        POST /api/payments/sandbox/{session_id}/."""
        payment = services.start_payment(self.get_object(), request.user)
        return Response({
            "payment": PaymentSerializer(payment).data,
            "checkout_session": payment.provider_ref,
            "amount": payment.amount,
            "checkout_url": request.build_absolute_uri(f"/api/payments/sandbox/{payment.provider_ref}/"),
        }, status=status.HTTP_201_CREATED)

    def _condition(self, request):
        s = ConditionSerializer(data=request.data)
        s.is_valid(raise_exception=True)
        return s.validated_data.get("notes", ""), request.FILES.getlist("photos")

    @extend_schema(request=ConditionSerializer)
    @action(detail=True, methods=["post"], url_path="hand-over")
    def hand_over(self, request, pk=None):
        """UC-14 (owner): pickup condition notes and photos."""
        notes, photos = self._condition(request)
        return self._detail(services.hand_over(self.get_object(), request.user, notes, photos))

    @extend_schema(request=ConditionSerializer)
    @action(detail=True, methods=["post"], url_path="confirm-pickup")
    def confirm_pickup(self, request, pk=None):
        """UC-14 (renter): confirm the pickup, optionally with own notes."""
        notes, photos = self._condition(request)
        return self._detail(services.confirm_pickup(self.get_object(), request.user, notes, photos))

    @extend_schema(request=ConditionSerializer)
    @action(detail=True, methods=["post"], url_path="confirm-return")
    def confirm_return(self, request, pk=None):
        """UC-15 (owner): return condition notes and photos."""
        notes, photos = self._condition(request)
        return self._detail(services.confirm_return(self.get_object(), request.user, notes, photos))

    @extend_schema(request=DisputeCreateSerializer)
    @action(detail=True, methods=["post"])
    def dispute(self, request, pk=None):
        """UC-18: raise a dispute with evidence `photos`."""
        s = DisputeCreateSerializer(data=request.data)
        s.is_valid(raise_exception=True)
        b = self.get_object()
        services.raise_dispute(b, request.user, s.validated_data["description"], request.FILES.getlist("photos"))
        return self._detail(b)

    @extend_schema(request=ReviewCreateSerializer)
    @action(detail=True, methods=["post"])
    def review(self, request, pk=None):
        """UC-16: rate the other party (and, as renter, the item)."""
        s = ReviewCreateSerializer(data=request.data)
        s.is_valid(raise_exception=True)
        b = self.get_object()
        services.write_review(b, request.user, s.validated_data["rating"], s.validated_data.get("comment", ""))
        return self._detail(b)


# ====================================================================== payments

class SandboxCheckoutView(APIView):
    """The sandbox payment provider's checkout page. GET shows the
    session; POST {"outcome": "success" | "fail"} completes the test
    payment. The provider then sends a signed event to the webhook."""

    permission_classes = [IsAuthenticated]

    def _payment(self, request, session_id):
        return get_object_or_404(Payment.objects.select_related("booking__listing"),
                                 provider_ref=session_id, booking__renter=request.user)

    def get(self, request, session_id):
        p = self._payment(request, session_id)
        return Response({"session_id": session_id, "amount": p.amount, "status": p.status,
                         "description": f"RentEase booking {p.booking.reference}: {p.booking.listing.title}",
                         "test_cards": {"success": "4242 4242 4242 4242", "fail": "4000 0000 0000 0002"}})

    @extend_schema(request=SandboxCheckoutSerializer, responses=PaymentSerializer)
    def post(self, request, session_id):
        s = SandboxCheckoutSerializer(data=request.data)
        s.is_valid(raise_exception=True)
        p = services.sandbox_checkout(session_id, request.user, s.validated_data["outcome"])
        return Response(PaymentSerializer(p).data)


class PaymentWebhookView(APIView):
    """Signed events from the payment provider. Safe to repeat: each
    event id is applied once."""

    permission_classes = [AllowAny]
    authentication_classes = []

    @extend_schema(request=None, responses={200: None})
    def post(self, request):
        result = services.handle_webhook(request.body, request.headers.get("X-RentEase-Signature", ""))
        return Response({"result": result})


class PaymentViewSet(viewsets.ReadOnlyModelViewSet):
    """UC-19: your payments and refunds, with receipt numbers."""

    permission_classes = [IsAuthenticated, IsRegularUser]
    serializer_class = PaymentSerializer

    def get_queryset(self):
        return Payment.objects.filter(booking__renter=self.request.user).select_related("booking__listing")


class EarningsView(APIView):
    """UC-19: the owner's earnings ledger."""

    permission_classes = [IsAuthenticated, IsRegularUser]

    def get(self, request):
        entries = EarningsEntry.objects.filter(owner=request.user).select_related("booking__listing")
        upcoming = Booking.objects.filter(
            listing__owner=request.user, status__in=[S.CONFIRMED, S.ACTIVE, S.RETURNED, S.DISPUTED]
        ).aggregate(s=Sum("rental_fee"))["s"] or Decimal("0")
        return Response({
            "total": entries.aggregate(s=Sum("amount"))["s"] or Decimal("0"),
            "upcoming": upcoming,
            "entries": EarningsSerializer(entries[:200], many=True).data,
        })


# ====================================================================== notifications / reports

class NotificationViewSet(mixins.ListModelMixin, viewsets.GenericViewSet):
    """UC-20. ?unread=true"""

    permission_classes = [IsAuthenticated]
    serializer_class = NotificationSerializer

    def get_queryset(self):
        qs = self.request.user.notifications.all()
        if self.request.query_params.get("unread") in ("1", "true"):
            qs = qs.filter(is_read=False)
        return qs

    @action(detail=False, url_path="unread-count")
    def unread_count(self, request):
        return Response({"count": request.user.notifications.filter(is_read=False).count()})

    @action(detail=True, methods=["post"])
    def read(self, request, pk=None):
        n = get_object_or_404(Notification, pk=pk, user=request.user)
        n.is_read = True
        n.save(update_fields=["is_read"])
        return Response(NotificationSerializer(n).data)

    @action(detail=False, methods=["post"], url_path="read-all")
    def read_all(self, request):
        request.user.notifications.filter(is_read=False).update(is_read=True)
        return Response(status=status.HTTP_204_NO_CONTENT)


class ReportViewSet(mixins.CreateModelMixin, mixins.ListModelMixin, viewsets.GenericViewSet):
    """UC-17: report a listing or a user."""

    permission_classes = [IsAuthenticated, IsRegularUser]
    serializer_class = ReportSerializer

    def get_queryset(self):
        return Report.objects.filter(reporter=self.request.user)

    def perform_create(self, s):
        s.save(reporter=self.request.user)


class UserReviewsView(APIView):
    """Reviews a user received."""

    permission_classes = [AllowAny]

    def get(self, request, pk):
        user = get_object_or_404(User, pk=pk)
        qs = user.reviews_received.select_related("reviewer")[:50]
        return Response(ReviewSerializer(qs, many=True, context={"request": request}).data)


# ====================================================================== admin

class AdminBookingViewSet(viewsets.ReadOnlyModelViewSet):
    """UC-25: all bookings. ?status=...&search=..."""

    permission_classes = [IsAdminRole]
    search_fields = ["listing__title", "renter__email", "listing__owner__email"]

    def get_queryset(self):
        qs = booking_qs()
        st = self.request.query_params.get("status")
        return qs.filter(status__in=st.split(",")) if st else qs

    def get_serializer_class(self):
        return BookingSerializer if self.action == "list" else BookingDetailSerializer


class AdminPaymentViewSet(viewsets.ReadOnlyModelViewSet):
    """UC-25: payment records. ?kind=charge&status=succeeded"""

    permission_classes = [IsAdminRole]
    serializer_class = PaymentSerializer
    search_fields = ["receipt_no", "provider_ref", "booking__listing__title", "booking__renter__email"]

    def get_queryset(self):
        qs = Payment.objects.select_related("booking__listing")
        for f in ("kind", "status"):
            v = self.request.query_params.get(f)
            if v:
                qs = qs.filter(**{f: v})
        return qs


class AdminReportViewSet(mixins.ListModelMixin, mixins.RetrieveModelMixin, viewsets.GenericViewSet):
    """UC-23: reports. ?status=open"""

    permission_classes = [IsAdminRole]
    serializer_class = AdminReportSerializer

    def get_queryset(self):
        qs = Report.objects.select_related("reporter")
        st = self.request.query_params.get("status")
        return qs.filter(status=st) if st else qs

    @extend_schema(request=ResolveReportSerializer)
    @action(detail=True, methods=["post"])
    @transaction.atomic
    def resolve(self, request, pk=None):
        from accounts.views import revoke_all_tokens

        report = self.get_object()
        if report.status != Report.Status.OPEN:
            raise ValidationError({"detail": "This report is already closed."})
        s = ResolveReportSerializer(data=request.data)
        s.is_valid(raise_exception=True)
        d = s.validated_data
        act = d["action"] if d["status"] == Report.Status.ACTION_TAKEN else "none"
        if act == "remove_listing":
            if report.target_type != Report.TargetType.LISTING:
                raise ValidationError({"action": "This report is about a user."})
            listing = get_object_or_404(Listing, pk=report.target_id)
            if listing.bookings.filter(status__in=Booking.BLOCKING).exists():
                raise ValidationError({"detail": "The listing has approved or active bookings. Resolve those first."})
            listing.status, listing.reject_reason = Listing.Status.DELETED, d.get("note") or "Removed after a report"
            listing.save(update_fields=["status", "reject_reason", "updated_at"])
            notify(listing.owner, "listing_removed", "Listing removed", f"{listing.title} was removed after a report.")
            audit(request.user, "listing_removed", listing, {"report": str(report.pk)})
        elif act == "suspend_user":
            uid = report.target_id
            if report.target_type == Report.TargetType.LISTING:
                uid = get_object_or_404(Listing, pk=report.target_id).owner_id
            user = get_object_or_404(User, pk=uid)
            if user.is_admin_role:
                raise ValidationError({"detail": "Admins cannot be suspended here."})
            user.status = User.Status.SUSPENDED
            user.save()
            revoke_all_tokens(user)
            audit(request.user, "user_suspended", user, {"report": str(report.pk)})
        report.status, report.admin_note = d["status"], d.get("note", "")
        report.resolved_by, report.resolved_at = request.user, timezone.now()
        report.save()
        audit(request.user, f"report_{d['status']}", report, {"action": act, "note": d.get("note", "")})
        notify(report.reporter, "report_closed", "Your report was reviewed",
               "Thank you. The admin " + ("took action." if d["status"] == Report.Status.ACTION_TAKEN else "dismissed it."))
        return Response(self.get_serializer(report).data)


class AdminDisputeViewSet(mixins.ListModelMixin, mixins.RetrieveModelMixin, viewsets.GenericViewSet):
    """Disputes. ?status=open"""

    permission_classes = [IsAdminRole]
    serializer_class = AdminDisputeSerializer

    def get_queryset(self):
        qs = Dispute.objects.select_related("booking__listing__owner", "booking__renter", "raised_by")
        st = self.request.query_params.get("status")
        return qs.filter(status=st) if st else qs

    @action(detail=True, methods=["post"])
    def review(self, request, pk=None):
        """Mark as under review."""
        d = self.get_object()
        if d.status != Dispute.Status.OPEN:
            raise ValidationError({"detail": "Only open disputes can be put under review."})
        d.status = Dispute.Status.UNDER_REVIEW
        d.save(update_fields=["status"])
        audit(request.user, "dispute_under_review", d)
        return Response(self.get_serializer(d).data)

    @extend_schema(request=ResolveDisputeSerializer)
    @action(detail=True, methods=["post"])
    def resolve(self, request, pk=None):
        s = ResolveDisputeSerializer(data=request.data)
        s.is_valid(raise_exception=True)
        v = s.validated_data
        d = services.resolve_dispute(self.get_object(), request.user, v["decision"],
                                     v.get("deduction_amount"), v.get("note", ""))
        return Response(self.get_serializer(self.get_queryset().get(pk=d.pk)).data)


class AdminStatsView(APIView):
    """UC-25: platform statistics."""

    permission_classes = [IsAdminRole]

    def get(self, request):
        def by_status(qs, choices):
            counts = dict(qs.values_list("status").annotate(n=Count("pk")).order_by())
            return {k: counts.get(k, 0) for k, _ in choices}

        week = timezone.now() - timedelta(days=7)
        paid = Booking.objects.filter(status__in=[S.CONFIRMED, S.ACTIVE, S.RETURNED, S.DISPUTED, S.COMPLETED])
        return Response({
            "users": by_status(User.objects.filter(role=User.Role.USER), User.Status.choices),
            "listings": by_status(Listing.objects.all(), Listing.Status.choices),
            "bookings": by_status(Booking.objects.all(), S.choices),
            "open_reports": Report.objects.filter(status=Report.Status.OPEN).count(),
            "open_disputes": Dispute.objects.exclude(status=Dispute.Status.RESOLVED).count(),
            "new_users_7d": User.objects.filter(date_joined__gte=week).count(),
            "new_bookings_7d": Booking.objects.filter(created_at__gte=week).count(),
            "payments_total": Payment.objects.filter(kind=Payment.Kind.CHARGE, status=Payment.Status.SUCCEEDED)
            .aggregate(s=Sum("amount"))["s"] or 0,
            "refunds_total": Payment.objects.exclude(kind=Payment.Kind.CHARGE).filter(status=Payment.Status.SUCCEEDED)
            .aggregate(s=Sum("amount"))["s"] or 0,
            "service_fees_total": paid.aggregate(s=Sum("service_fee"))["s"] or 0,
            "owner_earnings_total": EarningsEntry.objects.aggregate(s=Sum("amount"))["s"] or 0,
            "top_categories": list(
                Listing.objects.filter(status=Listing.Status.ACTIVE).values("category__name")
                .annotate(n=Count("pk")).order_by("-n")[:5]
            ),
        })


class AdminSettingsView(APIView):
    """System settings. PATCH {"service_fee_rate": "0.12", ...}"""

    permission_classes = [IsAdminRole]

    def _all(self):
        for key, (value, _) in SystemSetting.DEFAULTS.items():
            SystemSetting.objects.get_or_create(key=key, defaults={"value": value})
        return SystemSettingSerializer(SystemSetting.objects.order_by("key"), many=True).data

    def get(self, request):
        return Response(self._all())

    @extend_schema(request=None)
    def patch(self, request):
        self._all()
        errors = {}
        for key, value in request.data.items():
            if key not in SystemSetting.DEFAULTS:
                errors[key] = "Unknown setting."
                continue
            try:
                num = Decimal(str(value))
            except Exception:
                errors[key] = "Must be a number."
                continue
            if num < 0 or (key.endswith("_rate") and num > 1):
                errors[key] = "Rates are from 0 to 1; other values must not be negative."
        if errors:
            raise ValidationError(errors)
        for key, value in request.data.items():
            row = SystemSetting.objects.get(key=key)
            old = row.value
            row.value, row.updated_by = str(value), request.user
            row.save()
            audit(request.user, "setting_changed", row, {"old": old, "new": str(value)})
        return Response(self._all())


class AdminAuditLogViewSet(viewsets.ReadOnlyModelViewSet):
    """Every admin action. ?target_type=listing"""

    permission_classes = [IsAdminRole]
    serializer_class = AuditLogSerializer
    search_fields = ["action", "target_id"]

    def get_queryset(self):
        qs = AuditLog.objects.select_related("admin")
        t = self.request.query_params.get("target_type")
        return qs.filter(target_type=t) if t else qs
