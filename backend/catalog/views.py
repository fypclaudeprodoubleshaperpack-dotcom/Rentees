from django.db.models import Avg, Count, Exists, OuterRef, ProtectedError, Q, Value
from django.db.models.fields import BooleanField
from django.shortcuts import get_object_or_404
from drf_spectacular.utils import extend_schema
from rest_framework import mixins, status, viewsets
from rest_framework.decorators import action
from rest_framework.permissions import AllowAny, IsAuthenticated
from rest_framework.response import Response

from config.permissions import IsAdminRole, IsApprovedRenter, IsRenter

from . import pricing
from .filters import ProductFilter
from .models import Category, Favorite, Product, ProductImage
from .serializers import (
    AdminProductSerializer, CategorySerializer, FavoriteSerializer, ProductImageSerializer,
    ProductSerializer, ProductWriteSerializer, QuoteQuerySerializer, QuoteSerializer,
    RejectSerializer,
)

SEARCH = ["title", "description", "city", "category__name"]
ORDERING = ["created_at", "price_1_hour", "price_5_hours", "price_12_hours", "price_1_day", "avg_rating"]


def annotated_products(request):
    qs = (
        Product.objects.select_related("category", "renter")
        .prefetch_related("images")
        .annotate(avg_rating=Avg("reviews__rating"), review_count=Count("reviews", distinct=True))
        .order_by("-created_at")
    )
    if request.user.is_authenticated:
        qs = qs.annotate(
            is_favorite=Exists(Favorite.objects.filter(user=request.user, product=OuterRef("pk")))
        )
    else:
        qs = qs.annotate(is_favorite=Value(False, output_field=BooleanField()))
    return qs


# ------------------------------------------------------------------ public

class CategoryViewSet(viewsets.ReadOnlyModelViewSet):
    """Active categories (no login needed)."""

    permission_classes = [AllowAny]
    serializer_class = CategorySerializer
    pagination_class = None
    search_fields = ["name"]

    def get_queryset(self):
        return Category.objects.filter(is_active=True).annotate(
            product_count=Count(
                "products",
                filter=Q(products__status=Product.Status.APPROVED, products__is_available=True),
            )
        ).order_by("sort_order", "name")


class ProductViewSet(viewsets.ReadOnlyModelViewSet):
    """Browse approved, available products (no login needed)."""

    permission_classes = [AllowAny]
    serializer_class = ProductSerializer
    filterset_class = ProductFilter
    search_fields = SEARCH
    ordering_fields = ORDERING

    def get_queryset(self):
        return annotated_products(self.request).filter(
            status=Product.Status.APPROVED,
            is_available=True,
            category__is_active=True,
            renter__is_active=True,
            renter__is_approved=True,
        )

    @extend_schema(parameters=[QuoteQuerySerializer], responses=QuoteSerializer)
    @action(detail=True, methods=["get"])
    def quote(self, request, pk=None):
        """Price + availability for ?plan=day_1&plan_quantity=2&units=1&start_time=ISO8601"""
        product = self.get_object()
        q = QuoteQuerySerializer(data=request.query_params)
        q.is_valid(raise_exception=True)
        return Response(QuoteSerializer(pricing.calculate(product, **q.validated_data)).data)

    @action(detail=True, methods=["get"])
    def reviews(self, request, pk=None):
        from rentals.serializers import ReviewSerializer

        product = self.get_object()
        page = self.paginate_queryset(product.reviews.select_related("customer"))
        return self.get_paginated_response(ReviewSerializer(page, many=True, context={"request": request}).data)


# ------------------------------------------------------------------ renter

class RenterProductViewSet(viewsets.ModelViewSet):
    """A renter's own products. Create needs an approved renter account."""

    queryset = Product.objects.none()

    filterset_class = ProductFilter
    search_fields = SEARCH
    ordering_fields = ORDERING

    def get_permissions(self):
        if self.action in ("create",):
            return [IsApprovedRenter()]
        return [IsRenter()]

    def get_queryset(self):
        return annotated_products(self.request).filter(renter=self.request.user)

    def get_serializer_class(self):
        return ProductSerializer if self.action in ("list", "retrieve") else ProductWriteSerializer

    def perform_create(self, serializer):
        serializer.save(renter=self.request.user)

    def destroy(self, request, *args, **kwargs):
        product = self.get_object()
        try:
            product.delete()
        except ProtectedError:
            return Response(
                {"detail": "This product has orders, so it cannot be deleted. Set is_available=false to hide it."},
                status=status.HTTP_400_BAD_REQUEST,
            )
        return Response(status=status.HTTP_204_NO_CONTENT)

    @extend_schema(request={"multipart/form-data": ProductImageSerializer}, responses=ProductImageSerializer)
    @action(detail=True, methods=["post"], url_path="images")
    def add_image(self, request, pk=None):
        """Upload one image (multipart field `image`, optional `is_primary`)."""
        product = self.get_object()
        s = ProductImageSerializer(data=request.data, context={"request": request})
        s.is_valid(raise_exception=True)
        make_primary = s.validated_data.get("is_primary") or not product.images.exists()
        if make_primary:
            product.images.update(is_primary=False)
        s.save(product=product, is_primary=make_primary)
        return Response(s.data, status=status.HTTP_201_CREATED)

    @action(detail=True, methods=["delete"], url_path=r"images/(?P<image_id>\d+)")
    def delete_image(self, request, pk=None, image_id=None):
        product = self.get_object()
        img = get_object_or_404(ProductImage, pk=image_id, product=product)
        was_primary = img.is_primary
        img.image.delete(save=False)
        img.delete()
        if was_primary:
            first = product.images.first()
            if first:
                first.is_primary = True
                first.save(update_fields=["is_primary"])
        return Response(status=status.HTTP_204_NO_CONTENT)

    @action(detail=True, methods=["post"], url_path=r"images/(?P<image_id>\d+)/primary")
    def primary_image(self, request, pk=None, image_id=None):
        product = self.get_object()
        img = get_object_or_404(ProductImage, pk=image_id, product=product)
        product.images.update(is_primary=False)
        img.is_primary = True
        img.save(update_fields=["is_primary"])
        return Response(ProductImageSerializer(img, context={"request": request}).data)


# ------------------------------------------------------------------ customer

class FavoriteViewSet(mixins.ListModelMixin, mixins.CreateModelMixin, viewsets.GenericViewSet):
    """GET list, POST {product: id}, DELETE /favorites/{product_id}/"""

    permission_classes = [IsAuthenticated]
    serializer_class = FavoriteSerializer
    queryset = Favorite.objects.none()

    def get_queryset(self):
        return Favorite.objects.filter(user=self.request.user).select_related(
            "product__category", "product__renter"
        ).prefetch_related("product__images")

    def create(self, request, *args, **kwargs):
        s = self.get_serializer(data=request.data)
        s.is_valid(raise_exception=True)
        fav, _ = Favorite.objects.get_or_create(user=request.user, product=s.validated_data["product"])
        return Response(self.get_serializer(fav).data, status=status.HTTP_201_CREATED)

    @extend_schema(responses={204: None})
    def destroy(self, request, pk=None):
        Favorite.objects.filter(user=request.user, product_id=pk).delete()
        return Response(status=status.HTTP_204_NO_CONTENT)


# -- admin

class AdminCategoryViewSet(viewsets.ModelViewSet):
    permission_classes = [IsAdminRole]
    serializer_class = CategorySerializer
    pagination_class = None
    search_fields = ["name"]

    def get_queryset(self):
        return Category.objects.annotate(product_count=Count("products")).order_by("sort_order", "name")

    def destroy(self, request, *args, **kwargs):
        try:
            return super().destroy(request, *args, **kwargs)
        except ProtectedError:
            return Response(
                {"detail": "Category has products. Move them or set is_active=false instead."},
                status=status.HTTP_400_BAD_REQUEST,
            )


class AdminProductViewSet(viewsets.ModelViewSet):
    """Admin: every product, any status. Approve / reject listings."""

    permission_classes = [IsAdminRole]
    filterset_class = ProductFilter
    search_fields = SEARCH + ["renter__email", "renter__full_name"]
    ordering_fields = ORDERING

    def get_queryset(self):
        return annotated_products(self.request)

    def get_serializer_class(self):
        return ProductSerializer if self.action in ("list", "retrieve") else AdminProductSerializer

    def destroy(self, request, *args, **kwargs):
        try:
            return super().destroy(request, *args, **kwargs)
        except ProtectedError:
            return Response(
                {"detail": "This product has orders. Reject it or set is_available=false instead."},
                status=status.HTTP_400_BAD_REQUEST,
            )

    @extend_schema(request=None, responses=ProductSerializer)
    @action(detail=True, methods=["post"])
    def approve(self, request, pk=None):
        from rentals.models import notify

        product = self.get_object()
        product.status, product.rejection_reason = Product.Status.APPROVED, ""
        product.save(update_fields=["status", "rejection_reason", "updated_at"])
        notify(product.renter, "Product approved", f'"{product.title}" is now live.')
        return Response(ProductSerializer(self.get_queryset().get(pk=product.pk), context={"request": request}).data)

    @extend_schema(request=RejectSerializer, responses=ProductSerializer)
    @action(detail=True, methods=["post"])
    def reject(self, request, pk=None):
        from rentals.models import notify

        product = self.get_object()
        s = RejectSerializer(data=request.data)
        s.is_valid(raise_exception=True)
        product.status = Product.Status.REJECTED
        product.rejection_reason = s.validated_data.get("reason", "")
        product.save(update_fields=["status", "rejection_reason", "updated_at"])
        notify(product.renter, "Product rejected", f'"{product.title}": {product.rejection_reason}')
        return Response(ProductSerializer(self.get_queryset().get(pk=product.pk), context={"request": request}).data)
