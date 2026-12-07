from datetime import timedelta

from django.db.models import Count, Q, Sum
from django.utils import timezone
from drf_spectacular.utils import extend_schema, inline_serializer
from rest_framework import mixins, serializers, status, viewsets
from rest_framework.decorators import action
from rest_framework.permissions import IsAuthenticated
from rest_framework.response import Response
from rest_framework.views import APIView

from accounts.models import User
from catalog.models import Product
from config.permissions import IsAdminRole, IsApprovedCustomer, IsCustomer, IsRenter

from .models import Notification, Order, Review, notify
from .serializers import (
    AdminOrderUpdateSerializer, NoteSerializer, NotificationSerializer, OrderCreateSerializer,
    OrderSerializer, ReviewCreateSerializer, ReviewSerializer,
)
from .services import transition

S = Order.Status
ORDER_FILTERS = ["status", "payment_status", "plan", "product"]
ORDER_SEARCH = ["order_number", "product__title", "customer__full_name", "renter__full_name"]
ORDER_ORDERING = ["created_at", "start_time", "total_amount"]


def order_qs():
    return Order.objects.select_related("customer", "renter", "product", "review__customer").prefetch_related(
        "product__images"
    )


class _OrderActions:
    """Helpers shared by the three order viewsets."""

    actor_role = None

    def _move(self, request, new_status):
        s = NoteSerializer(data=request.data)
        s.is_valid(raise_exception=True)
        order = transition(self.get_object(), new_status, self.actor_role, s.validated_data.get("note", ""))
        return Response(OrderSerializer(order_qs().get(pk=order.pk), context={"request": request}).data)


# ------------------------------------------------------------------ customer

class CustomerOrderViewSet(_OrderActions, mixins.CreateModelMixin, viewsets.ReadOnlyModelViewSet):
    """Customer: place orders, see own orders, cancel, review."""

    permission_classes = [IsCustomer]
    queryset = Order.objects.none()
    actor_role = "customer"
    filterset_fields = ORDER_FILTERS
    search_fields = ORDER_SEARCH
    ordering_fields = ORDER_ORDERING

    def get_queryset(self):
        return order_qs().filter(customer=self.request.user)

    def get_permissions(self):
        # Browsing your orders is always allowed; placing one needs an
        # approved account with a verified ID card.
        if self.action == "create":
            return [IsApprovedCustomer()]
        return super().get_permissions()

    def get_serializer_class(self):
        return OrderCreateSerializer if self.action == "create" else OrderSerializer

    @extend_schema(request=OrderCreateSerializer, responses={201: OrderSerializer})
    def create(self, request, *args, **kwargs):
        s = OrderCreateSerializer(data=request.data, context={"request": request})
        s.is_valid(raise_exception=True)
        order = s.save()
        notify(order.renter, "New rental request",
               f"{request.user.full_name} wants to rent {order.product.title} ({order.order_number}).", order)
        return Response(OrderSerializer(order_qs().get(pk=order.pk), context={"request": request}).data,
                        status=status.HTTP_201_CREATED)

    @extend_schema(request=NoteSerializer, responses=OrderSerializer)
    @action(detail=True, methods=["post"])
    def cancel(self, request, pk=None):
        """Cancel while pending or accepted. Optional {note: reason}."""
        return self._move(request, S.CANCELLED)

    @extend_schema(request=ReviewCreateSerializer, responses={201: ReviewSerializer})
    @action(detail=True, methods=["post"])
    def review(self, request, pk=None):
        order = self.get_object()
        if order.status != S.COMPLETED:
            return Response({"detail": "You can review only completed rentals."}, status=400)
        if Review.objects.filter(order=order).exists():
            return Response({"detail": "You already reviewed this rental."}, status=400)
        s = ReviewCreateSerializer(data=request.data)
        s.is_valid(raise_exception=True)
        review = Review.objects.create(order=order, product=order.product, customer=request.user, **s.validated_data)
        notify(order.renter, "New review", f"{review.rating}★ for {order.product.title}", order)
        return Response(ReviewSerializer(review, context={"request": request}).data, status=status.HTTP_201_CREATED)


# ------------------------------------------------------------------ renter

class RenterOrderViewSet(_OrderActions, viewsets.ReadOnlyModelViewSet):
    """Renter: orders for my products. accept → start → complete, or reject."""

    permission_classes = [IsRenter]
    serializer_class = OrderSerializer
    queryset = Order.objects.none()
    actor_role = "renter"
    filterset_fields = ORDER_FILTERS
    search_fields = ORDER_SEARCH
    ordering_fields = ORDER_ORDERING

    def get_queryset(self):
        return order_qs().filter(renter=self.request.user)

    @extend_schema(request=NoteSerializer, responses=OrderSerializer)
    @action(detail=True, methods=["post"])
    def accept(self, request, pk=None):
        return self._move(request, S.ACCEPTED)

    @extend_schema(request=NoteSerializer, responses=OrderSerializer)
    @action(detail=True, methods=["post"])
    def reject(self, request, pk=None):
        return self._move(request, S.REJECTED)

    @extend_schema(request=NoteSerializer, responses=OrderSerializer)
    @action(detail=True, methods=["post"])
    def start(self, request, pk=None):
        """Item handed over to the customer."""
        return self._move(request, S.ACTIVE)

    @extend_schema(request=NoteSerializer, responses=OrderSerializer)
    @action(detail=True, methods=["post"])
    def complete(self, request, pk=None):
        """Item returned."""
        return self._move(request, S.COMPLETED)

    @extend_schema(request=NoteSerializer, responses=OrderSerializer)
    @action(detail=True, methods=["post"])
    def cancel(self, request, pk=None):
        return self._move(request, S.CANCELLED)

    @extend_schema(request=None, responses=OrderSerializer)
    @action(detail=True, methods=["post"], url_path="mark-paid")
    def mark_paid(self, request, pk=None):
        order = self.get_object()
        if order.status in (S.REJECTED, S.CANCELLED):
            return Response({"detail": "Order is closed."}, status=400)
        order.payment_status = Order.PaymentStatus.PAID
        order.save(update_fields=["payment_status", "updated_at"])
        return Response(OrderSerializer(order, context={"request": request}).data)


def _status_counts(qs):
    counts = {s: 0 for s in S.values}
    counts.update({r["status"]: r["n"] for r in qs.values("status").annotate(n=Count("id"))})
    return counts


class RenterDashboardView(APIView):
    permission_classes = [IsRenter]

    @extend_schema(responses=inline_serializer("RenterDashboard", {"data": serializers.DictField()}))
    def get(self, request):
        user = request.user
        orders = Order.objects.filter(renter=user)
        products = Product.objects.filter(renter=user)
        month_start = timezone.now().replace(day=1, hour=0, minute=0, second=0, microsecond=0)
        earned = orders.filter(status=S.COMPLETED)
        recent = order_qs().filter(renter=user)[:5]
        return Response({
            "is_approved": user.is_approved,
            "products": {
                "total": products.count(),
                **{r["status"]: r["n"] for r in products.values("status").annotate(n=Count("id"))},
            },
            "orders": _status_counts(orders),
            "earnings_total": earned.aggregate(v=Sum("subtotal"))["v"] or 0,
            "earnings_this_month": earned.filter(completed_at__gte=month_start).aggregate(v=Sum("subtotal"))["v"] or 0,
            "unpaid_amount": orders.filter(
                status__in=[S.ACCEPTED, S.ACTIVE, S.COMPLETED], payment_status=Order.PaymentStatus.UNPAID
            ).aggregate(v=Sum("total_amount"))["v"] or 0,
            "recent_orders": OrderSerializer(recent, many=True, context={"request": request}).data,
        })


# ------------------------------------------------------------------ admin

class AdminOrderViewSet(_OrderActions, mixins.UpdateModelMixin, mixins.DestroyModelMixin,
                        viewsets.ReadOnlyModelViewSet):
    """Admin: every order. PATCH to change status / payment."""

    permission_classes = [IsAdminRole]
    actor_role = "admin"
    filterset_fields = ORDER_FILTERS + ["customer", "renter"]
    search_fields = ORDER_SEARCH + ["customer__email", "renter__email"]
    ordering_fields = ORDER_ORDERING

    def get_queryset(self):
        return order_qs()

    def get_serializer_class(self):
        return AdminOrderUpdateSerializer if self.action in ("update", "partial_update") else OrderSerializer

    @extend_schema(request=AdminOrderUpdateSerializer, responses=OrderSerializer)
    def partial_update(self, request, *args, **kwargs):
        order = self.get_object()
        s = AdminOrderUpdateSerializer(order, data=request.data, partial=True)
        s.is_valid(raise_exception=True)
        data = dict(s.validated_data)
        new_status = data.pop("status", None)
        note = data.pop("note", "")
        for k, v in data.items():
            setattr(order, k, v)
        if data:
            order.save(update_fields=list(data) + ["updated_at"])
        if new_status and new_status != order.status:
            transition(order, new_status, "admin", note)
        return Response(OrderSerializer(order_qs().get(pk=order.pk), context={"request": request}).data)

    @extend_schema(request=AdminOrderUpdateSerializer, responses=OrderSerializer)
    def update(self, request, *args, **kwargs):
        return self.partial_update(request, *args, **kwargs)

    @extend_schema(request=NoteSerializer, responses=OrderSerializer)
    @action(detail=True, methods=["post"])
    def cancel(self, request, pk=None):
        return self._move(request, S.CANCELLED)


class AdminReviewViewSet(mixins.DestroyModelMixin, viewsets.ReadOnlyModelViewSet):
    permission_classes = [IsAdminRole]
    serializer_class = ReviewSerializer
    filterset_fields = ["product", "customer", "rating"]
    search_fields = ["comment", "product__title"]

    def get_queryset(self):
        return Review.objects.select_related("customer", "product")


class AdminDashboardView(APIView):
    permission_classes = [IsAdminRole]

    @extend_schema(responses=inline_serializer("AdminDashboard", {"data": serializers.DictField()}))
    def get(self, request):
        now = timezone.now()
        today = now.replace(hour=0, minute=0, second=0, microsecond=0)
        orders = Order.objects.all()
        completed = orders.filter(status=S.COMPLETED)
        users = User.objects.aggregate(
            total=Count("id"),
            admins=Count("id", filter=Q(role=User.Role.ADMIN)),
            renters=Count("id", filter=Q(role=User.Role.RENTER)),
            customers=Count("id", filter=Q(role=User.Role.CUSTOMER)),
            renters_waiting_approval=Count("id", filter=Q(role=User.Role.RENTER, is_approved=False)),
            customers_waiting_approval=Count("id", filter=Q(role=User.Role.CUSTOMER, is_approved=False)),
            blocked=Count("id", filter=Q(is_active=False)),
            new_last_7_days=Count("id", filter=Q(date_joined__gte=now - timedelta(days=7))),
        )
        products = {s: 0 for s in Product.Status.values}
        products.update({r["status"]: r["n"] for r in Product.objects.values("status").annotate(n=Count("id"))})
        products["total"] = sum(products.values())
        return Response({
            "users": users,
            "products": products,
            "orders": {**_status_counts(orders), "total": orders.count(), "today": orders.filter(created_at__gte=today).count()},
            "revenue_total": completed.aggregate(v=Sum("subtotal"))["v"] or 0,
            "revenue_today": completed.filter(completed_at__gte=today).aggregate(v=Sum("subtotal"))["v"] or 0,
            "recent_orders": OrderSerializer(order_qs()[:10], many=True, context={"request": request}).data,
        })


# ------------------------------------------------------------------ everyone

class NotificationViewSet(viewsets.ReadOnlyModelViewSet):
    permission_classes = [IsAuthenticated]
    serializer_class = NotificationSerializer
    queryset = Notification.objects.none()
    filterset_fields = ["is_read"]

    def get_queryset(self):
        return Notification.objects.filter(user=self.request.user)

    @extend_schema(request=None, responses=NotificationSerializer)
    @action(detail=True, methods=["post"])
    def read(self, request, pk=None):
        n = self.get_object()
        n.is_read = True
        n.save(update_fields=["is_read"])
        return Response(self.get_serializer(n).data)

    @extend_schema(request=None, responses={200: None})
    @action(detail=False, methods=["post"], url_path="read-all")
    def read_all(self, request):
        updated = self.get_queryset().filter(is_read=False).update(is_read=True)
        return Response({"updated": updated})

    @extend_schema(responses=inline_serializer("UnreadCount", {"unread": serializers.IntegerField()}))
    @action(detail=False, methods=["get"], url_path="unread-count")
    def unread_count(self, request):
        return Response({"unread": self.get_queryset().filter(is_read=False).count()})
