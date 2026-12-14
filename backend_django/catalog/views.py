from datetime import date, timedelta

from django.conf import settings
from django.db import transaction
from django.db.models import Count, F, Q
from django.shortcuts import get_object_or_404
from django.utils import timezone
from drf_spectacular.utils import OpenApiParameter, extend_schema
from rest_framework import mixins, status, viewsets
from rest_framework.decorators import action
from rest_framework.exceptions import ValidationError
from rest_framework.generics import ListAPIView
from rest_framework.permissions import AllowAny, IsAuthenticated
from rest_framework.response import Response

from config.images import check_upload, resized
from config.permissions import IsAdminRole, IsRegularUser

from . import search
from .availability import available_between, unavailable_ranges
from .models import AvailabilityBlock, Category, Favourite, Listing, ListingImage, ProhibitedItem, RecentView
from .rules import check_listing_text
from .serializers import (
    AdminListingSerializer, BlockSerializer, CategorySerializer, ListingCardSerializer,
    ListingDetailSerializer, ListingWriteSerializer, ProhibitedItemSerializer,
)

A = Listing.Status


def parse_date(value, name):
    if value in (None, ""):
        return None
    try:
        return date.fromisoformat(value)
    except ValueError:
        raise ValidationError({name: "Use the format YYYY-MM-DD."})


def parse_float(value, name):
    if value in (None, ""):
        return None
    try:
        return float(value)
    except ValueError:
        raise ValidationError({name: "Must be a number."})


def favourite_ids(request):
    u = request.user
    if not u.is_authenticated:
        return set()
    return set(Favourite.objects.filter(user=u).values_list("listing_id", flat=True))


def card_qs(qs):
    return qs.select_related("category", "owner").prefetch_related("images")


# ====================================================================== public

class CategoryViewSet(viewsets.ReadOnlyModelViewSet):
    """Active categories, with how many active listings each has."""

    permission_classes = [AllowAny]
    serializer_class = CategorySerializer
    pagination_class = None

    def get_queryset(self):
        return Category.objects.filter(is_active=True).annotate(
            listing_count=Count("listings", filter=Q(listings__status=A.ACTIVE))
        )


class ProhibitedItemListView(ListAPIView):
    """The list of prohibited and restricted items, shown to owners and
    before booking (NFR-08)."""

    permission_classes = [AllowAny]
    serializer_class = ProhibitedItemSerializer
    pagination_class = None
    queryset = ProhibitedItem.objects.all()

    def list(self, request, *args, **kwargs):
        data = self.get_serializer(self.get_queryset(), many=True).data
        cats = Category.objects.filter(is_prohibited=True).values_list("name", flat=True)
        return Response({"rules": data, "prohibited_categories": list(cats)})


SEARCH_PARAMS = [
    OpenApiParameter("q", str, description="Words to search for"),
    OpenApiParameter("mode", str, enum=["keyword", "ai"], description="ai = plain-words AI search"),
    OpenApiParameter("category", int),
    OpenApiParameter("condition", str, enum=["new", "good", "fair"]),
    OpenApiParameter("min_price", float, description="Daily rate from"),
    OpenApiParameter("max_price", float, description="Daily rate up to (budget)"),
    OpenApiParameter("start_date", str, description="Only items free from this day (YYYY-MM-DD)"),
    OpenApiParameter("end_date", str, description="... to this day"),
    OpenApiParameter("lat", float), OpenApiParameter("lng", float),
    OpenApiParameter("radius_km", float, description="Only items within this distance of lat/lng"),
    OpenApiParameter("sort", str, enum=["relevance", "newest", "price_low", "price_high", "rating", "distance"]),
]


class ListingViewSet(viewsets.ReadOnlyModelViewSet):
    """UC-06/07: search and filter active listings, and open one."""

    permission_classes = [AllowAny]

    def public_qs(self):
        """Active listings in active categories, without the user's own."""
        u = self.request.user
        qs = Listing.objects.filter(status=A.ACTIVE, category__is_active=True)
        return qs.exclude(owner=u) if u.is_authenticated else qs

    def get_queryset(self):
        u = self.request.user
        if self.action == "list":
            return self.public_qs()
        qs = Listing.objects.exclude(status=A.DELETED)
        if not u.is_authenticated:
            return qs.filter(status=A.ACTIVE)
        if u.is_admin_role:
            return qs
        return qs.filter(Q(status=A.ACTIVE) | Q(owner=u) | Q(bookings__renter=u)).distinct()

    def get_serializer_class(self):
        return ListingCardSerializer if self.action == "list" else ListingDetailSerializer

    def filtered(self, request, qs):
        """Hard filters, used by keyword search, AI search and recommendations."""
        p = request.query_params
        if p.get("category"):
            qs = qs.filter(category_id=p["category"])
        if p.get("condition"):
            qs = qs.filter(condition=p["condition"])
        lo, hi = parse_float(p.get("min_price"), "min_price"), parse_float(p.get("max_price"), "max_price")
        if lo is not None:
            qs = qs.filter(daily_rate__gte=lo)
        if hi is not None:
            qs = qs.filter(daily_rate__lte=hi)
        start, end = parse_date(p.get("start_date"), "start_date"), parse_date(p.get("end_date"), "end_date")
        if start or end:
            qs = available_between(qs, start or end, end or start)
        return qs

    def near(self, request, items):
        """Distance filter and sort (Python, so no GIS extension is needed)."""
        p = request.query_params
        lat, lng = parse_float(p.get("lat"), "lat"), parse_float(p.get("lng"), "lng")
        radius = parse_float(p.get("radius_km"), "radius_km")
        if lat is None or lng is None:
            return list(items), False
        out = []
        for item in items:
            item.distance_km = None
            if item.latitude is not None:
                item.distance_km = search.distance_km(lat, lng, item.latitude, item.longitude)
            if radius is not None and (item.distance_km is None or item.distance_km > radius):
                continue
            out.append(item)
        return out, True

    @extend_schema(parameters=SEARCH_PARAMS)
    def list(self, request, *args, **kwargs):
        p = request.query_params
        qs = card_qs(self.filtered(request, self.get_queryset()))
        items, mode = search.search(qs, p.get("q", "").strip(), p.get("mode", "keyword"))

        sort = p.get("sort") or ("relevance" if mode == "ai" else "newest")
        if not isinstance(items, list):
            order = {"price_low": "daily_rate", "price_high": "-daily_rate",
                     "rating": F("avg_rating").desc(nulls_last=True)}.get(sort, "-created_at")
            items = items.order_by(order, "-created_at")
        items, has_location = self.near(request, items)
        if sort == "distance" and has_location:
            items.sort(key=lambda i: (i.distance_km is None, i.distance_km or 0))
        elif isinstance(items, list) and mode == "ai" and sort != "relevance":
            key = {"price_low": lambda i: i.daily_rate, "price_high": lambda i: -i.daily_rate,
                   "rating": lambda i: -(i.avg_rating or 0), "newest": lambda i: -i.created_at.timestamp()}
            if sort in key:
                items.sort(key=key[sort])

        page = self.paginate_queryset(items)
        ser = ListingCardSerializer(page, many=True, context={**self.get_serializer_context(),
                                                             "favourite_ids": favourite_ids(request)})
        resp = self.get_paginated_response(ser.data)
        resp.data["search_mode"] = mode
        return resp

    def retrieve(self, request, *args, **kwargs):
        listing = self.get_object()
        u = request.user
        if u.is_authenticated and listing.owner_id != u.pk and not u.is_admin_role:
            RecentView.objects.update_or_create(user=u, listing=listing)
            Listing.objects.filter(pk=listing.pk).update(view_count=F("view_count") + 1)
        return Response(self.get_serializer(listing).data)

    @extend_schema(parameters=[OpenApiParameter("from", str), OpenApiParameter("to", str)])
    @action(detail=True)
    def availability(self, request, pk=None):
        """Times that cannot be booked, for the calendar (default: next 180 days).
        Each range is {start, end, reason}; `end` is not included."""
        listing = self.get_object()
        start = parse_date(request.query_params.get("from"), "from") or timezone.localdate()
        end = parse_date(request.query_params.get("to"), "to") or start + timedelta(days=180)
        return Response({"available_from": listing.available_from, "available_to": listing.available_to,
                         "unavailable": unavailable_ranges(listing, start, end)})

    @action(detail=True)
    def reviews(self, request, pk=None):
        from rentals.serializers import ReviewSerializer

        listing = self.get_object()
        page = self.paginate_queryset(listing.reviews.select_related("reviewer"))
        return self.get_paginated_response(ReviewSerializer(page, many=True, context={"request": request}).data)

    @action(detail=True)
    def similar(self, request, pk=None):
        """Other active items like this one (AI similarity)."""
        listing = self.get_object()
        qs = card_qs(self.public_qs().exclude(pk=listing.pk))
        try:
            ranked = search.semantic_rank(qs, f"{listing.title} {listing.category.name}")[:8]
            items = [i for i, _ in ranked]
        except Exception:
            items = list(qs.filter(category=listing.category)[:8])
        ctx = {**self.get_serializer_context(), "favourite_ids": favourite_ids(request)}
        return Response(ListingCardSerializer(items, many=True, context=ctx).data)

    @extend_schema(parameters=SEARCH_PARAMS[2:7])
    @action(detail=False)
    def recommended(self, request):
        """UC-08: recommendations. Free-today, active listings only, never
        the user's own. New users get popular listings."""
        day = timezone.localdate()
        qs = available_between(self.filtered(request, self.public_qs()), day, day)
        items, kind = search.recommend(request.user, card_qs(qs), limit=int(request.query_params.get("limit", 10)))
        ctx = {**self.get_serializer_context(), "favourite_ids": favourite_ids(request)}
        return Response({"kind": kind, "results": ListingCardSerializer(items, many=True, context=ctx).data})


# ====================================================================== owner

CONTENT_FIELDS = {"category", "title", "description", "condition", "hourly_rate", "daily_rate", "deposit",
                  "pickup_address", "latitude", "longitude", "area_text", "available_from", "available_to"}


def submitted_status():
    return A.PENDING_REVIEW if settings.LISTINGS_REQUIRE_REVIEW else A.ACTIVE


class MyListingViewSet(viewsets.ModelViewSet):
    """UC-05: the owner's listings. Create/update as multipart with
    `photos` files, or JSON without photos."""

    permission_classes = [IsAuthenticated, IsRegularUser]
    serializer_class = ListingDetailSerializer

    def get_queryset(self):
        qs = card_qs(Listing.objects.filter(owner=self.request.user).exclude(status=A.DELETED))
        st = self.request.query_params.get("status")
        return qs.filter(status=st) if st else qs

    def get_serializer_class(self):
        return ListingWriteSerializer if self.action in ("create", "update", "partial_update") else ListingDetailSerializer

    def _photos(self, listing, files):
        if not files:
            return
        existing = listing.images.count()
        if existing + len(files) > settings.MAX_PHOTOS:
            raise ValidationError({"photos": f"At most {settings.MAX_PHOTOS} photos per item."})
        for i, f in enumerate(files):
            check_upload(f)
            ListingImage.objects.create(listing=listing, image=resized(f, f.name), sort_order=existing + i)

    def _detail(self, listing, code=status.HTTP_200_OK):
        listing.refresh_from_db()
        return Response(ListingDetailSerializer(listing, context=self.get_serializer_context()).data, status=code)

    @transaction.atomic
    def create(self, request, *args, **kwargs):
        s = ListingWriteSerializer(data=request.data, context=self.get_serializer_context())
        s.is_valid(raise_exception=True)
        data = dict(s.validated_data)
        submit = data.pop("submit", True)
        flags = check_listing_text(data["category"], data["title"], data["description"])
        listing = Listing.objects.create(owner=request.user, status=submitted_status() if submit else A.DRAFT,
                                         flagged_keywords=", ".join(flags), **data)
        self._photos(listing, request.FILES.getlist("photos"))
        return self._detail(listing, status.HTTP_201_CREATED)

    @transaction.atomic
    def update(self, request, *args, **kwargs):
        listing = self.get_object()
        s = ListingWriteSerializer(listing, data=request.data, partial=kwargs.get("partial", False),
                                   context=self.get_serializer_context())
        s.is_valid(raise_exception=True)
        data = dict(s.validated_data)
        submit = data.pop("submit", None)
        for k, v in data.items():
            setattr(listing, k, v)
        listing.flagged_keywords = ", ".join(check_listing_text(listing.category, listing.title, listing.description))
        changed = bool(CONTENT_FIELDS & set(data)) or bool(request.FILES.getlist("photos"))
        # a changed listing goes back to review (FR-03)
        if listing.status in (A.ACTIVE, A.PAUSED, A.REJECTED) and changed:
            listing.status, listing.reject_reason = submitted_status(), ""
        elif listing.status == A.DRAFT and submit:
            listing.status = submitted_status()
        listing.save()
        self._photos(listing, request.FILES.getlist("photos"))
        return self._detail(listing)

    def destroy(self, request, *args, **kwargs):
        from rentals.models import Booking

        listing = self.get_object()
        if listing.bookings.filter(status__in=Booking.IN_PROGRESS).exists():
            raise ValidationError({"detail": "This item has a booking in progress and cannot be deleted. Pause it instead."})
        listing.status = A.DELETED
        listing.save(update_fields=["status", "updated_at"])
        return Response(status=status.HTTP_204_NO_CONTENT)

    @action(detail=True, methods=["post"])
    def submit(self, request, pk=None):
        """Send a draft or rejected listing for review."""
        listing = self.get_object()
        if listing.status not in (A.DRAFT, A.REJECTED):
            raise ValidationError({"detail": "Only drafts and rejected listings can be submitted."})
        check_listing_text(listing.category, listing.title, listing.description)
        listing.status, listing.reject_reason = submitted_status(), ""
        listing.save(update_fields=["status", "reject_reason", "updated_at"])
        return self._detail(listing)

    @action(detail=True, methods=["post"])
    def pause(self, request, pk=None):
        listing = self.get_object()
        if listing.status != A.ACTIVE:
            raise ValidationError({"detail": "Only active listings can be paused."})
        Listing.objects.filter(pk=listing.pk).update(status=A.PAUSED)
        return self._detail(listing)

    @action(detail=True, methods=["post"])
    def resume(self, request, pk=None):
        listing = self.get_object()
        if listing.status != A.PAUSED:
            raise ValidationError({"detail": "Only paused listings can be resumed."})
        Listing.objects.filter(pk=listing.pk).update(status=A.ACTIVE)
        return self._detail(listing)

    @action(detail=True, methods=["post"], url_path="photos")
    def add_photos(self, request, pk=None):
        listing = self.get_object()
        files = request.FILES.getlist("photos")
        if not files:
            raise ValidationError({"photos": "Choose at least one photo."})
        self._photos(listing, files)
        if listing.status in (A.ACTIVE, A.PAUSED):
            listing.status = submitted_status()
            listing.save(update_fields=["status", "updated_at"])
        return self._detail(listing)

    @action(detail=True, methods=["delete"], url_path=r"photos/(?P<image_id>[^/.]+)")
    def delete_photo(self, request, pk=None, image_id=None):
        listing = self.get_object()
        img = get_object_or_404(ListingImage, pk=image_id, listing=listing)
        img.image.delete(save=False)
        img.delete()
        return self._detail(listing)

    @action(detail=True, methods=["get", "post"], serializer_class=BlockSerializer)
    def blocks(self, request, pk=None):
        """Dates the owner marks as not available."""
        listing = self.get_object()
        if request.method == "POST":
            s = BlockSerializer(data=request.data)
            s.is_valid(raise_exception=True)
            s.save(listing=listing)
        return Response(BlockSerializer(listing.blocks.all(), many=True).data)

    @action(detail=True, methods=["delete"], url_path=r"blocks/(?P<block_id>[^/.]+)")
    def delete_block(self, request, pk=None, block_id=None):
        listing = self.get_object()
        get_object_or_404(AvailabilityBlock, pk=block_id, listing=listing).delete()
        return Response(BlockSerializer(listing.blocks.all(), many=True).data)


# ====================================================================== favourites / recent

class FavouriteViewSet(mixins.ListModelMixin, viewsets.GenericViewSet):
    """UC-09. POST {"listing": id} to save; DELETE /favourites/{listing_id}/ to remove."""

    permission_classes = [IsAuthenticated]
    serializer_class = ListingCardSerializer

    def get_queryset(self):
        return card_qs(Listing.objects.filter(favourited_by__user=self.request.user)
                       .exclude(status=A.DELETED).order_by("-favourited_by__created_at"))

    def get_serializer_context(self):
        return {**super().get_serializer_context(), "favourite_ids": favourite_ids(self.request)}

    def create(self, request):
        listing = get_object_or_404(Listing.objects.exclude(status=A.DELETED), pk=request.data.get("listing"))
        Favourite.objects.get_or_create(user=request.user, listing=listing)
        return Response({"listing": str(listing.pk), "is_favourite": True}, status=status.HTTP_201_CREATED)

    def destroy(self, request, pk=None):
        Favourite.objects.filter(user=request.user, listing_id=pk).delete()
        return Response(status=status.HTTP_204_NO_CONTENT)


class RecentViewList(ListAPIView):
    permission_classes = [IsAuthenticated]
    serializer_class = ListingCardSerializer
    pagination_class = None

    def get_queryset(self):
        return card_qs(Listing.objects.filter(recent_views__user=self.request.user, status=A.ACTIVE)
                       .order_by("-recent_views__viewed_at"))[:20]

    def get_serializer_context(self):
        return {**super().get_serializer_context(), "favourite_ids": favourite_ids(self.request)}


# ====================================================================== admin

class AdminListingViewSet(mixins.ListModelMixin, mixins.RetrieveModelMixin, viewsets.GenericViewSet):
    """UC-21: moderate listings. ?status=pending_review&search=..."""

    permission_classes = [IsAdminRole]
    serializer_class = AdminListingSerializer
    search_fields = ["title", "description", "owner__email", "owner__full_name"]

    def get_queryset(self):
        qs = card_qs(Listing.objects.all()).order_by("-updated_at")
        st = self.request.query_params.get("status")
        return qs.filter(status=st) if st else qs.exclude(status=A.DELETED)

    def _done(self, listing, action_name, type_, title, message, details=None):
        from rentals.models import audit, notify

        notify(listing.owner, type_, title, message)
        audit(self.request.user, action_name, listing, details)
        return Response(self.get_serializer(listing).data)

    @action(detail=True, methods=["post"])
    def approve(self, request, pk=None):
        listing = self.get_object()
        if listing.status != A.PENDING_REVIEW:
            raise ValidationError({"detail": "Only listings pending review can be approved."})
        listing.status, listing.reject_reason = A.ACTIVE, ""
        listing.save(update_fields=["status", "reject_reason", "updated_at"])
        return self._done(listing, "listing_approved", "listing_approved", "Listing approved",
                          f"{listing.title} is now live.")

    @action(detail=True, methods=["post"])
    def reject(self, request, pk=None):
        listing = self.get_object()
        reason = (request.data.get("reason") or "").strip()
        if not reason:
            raise ValidationError({"reason": "Give a reason so the owner can fix it."})
        if listing.status != A.PENDING_REVIEW:
            raise ValidationError({"detail": "Only listings pending review can be rejected."})
        listing.status, listing.reject_reason = A.REJECTED, reason
        listing.save(update_fields=["status", "reject_reason", "updated_at"])
        return self._done(listing, "listing_rejected", "listing_rejected", "Listing rejected",
                          f"{listing.title}: {reason}", {"reason": reason})

    @action(detail=True, methods=["post"])
    def remove(self, request, pk=None):
        """Take a listing down (e.g. after a report)."""
        from rentals.models import Booking

        listing = self.get_object()
        reason = (request.data.get("reason") or "Removed by the admin").strip()
        if listing.bookings.filter(status__in=Booking.BLOCKING).exists():
            raise ValidationError({"detail": "Cancel or finish its approved and active bookings first."})
        listing.status, listing.reject_reason = A.DELETED, reason
        listing.save(update_fields=["status", "reject_reason", "updated_at"])
        return self._done(listing, "listing_removed", "listing_removed", "Listing removed",
                          f"{listing.title} was removed: {reason}", {"reason": reason})


class AdminCategoryViewSet(viewsets.ModelViewSet):
    """UC-24: categories."""

    permission_classes = [IsAdminRole]
    serializer_class = CategorySerializer
    pagination_class = None

    def get_queryset(self):
        return Category.objects.annotate(listing_count=Count("listings", filter=~Q(listings__status=A.DELETED)))

    def perform_create(self, s):
        from rentals.models import audit

        audit(self.request.user, "category_created", s.save(), {"name": s.instance.name})

    def perform_update(self, s):
        from rentals.models import audit

        audit(self.request.user, "category_updated", s.save(), dict(self.request.data.items()))

    def destroy(self, request, *args, **kwargs):
        from rentals.models import audit

        cat = self.get_object()
        if cat.listings.exists():
            raise ValidationError({"detail": "This category has listings. Make it inactive instead."})
        audit(request.user, "category_deleted", cat, {"name": cat.name})
        cat.delete()
        return Response(status=status.HTTP_204_NO_CONTENT)


class AdminProhibitedItemViewSet(viewsets.ModelViewSet):
    """UC-24: prohibited and restricted items."""

    permission_classes = [IsAdminRole]
    serializer_class = ProhibitedItemSerializer
    pagination_class = None
    queryset = ProhibitedItem.objects.all()

    def perform_create(self, s):
        from rentals.models import audit

        audit(self.request.user, "rule_created", s.save(created_by=self.request.user), {"keyword": s.instance.keyword})

    def perform_update(self, s):
        from rentals.models import audit

        audit(self.request.user, "rule_updated", s.save(), dict(self.request.data.items()))

    def perform_destroy(self, instance):
        from rentals.models import audit

        audit(self.request.user, "rule_deleted", instance, {"keyword": instance.keyword})
        instance.delete()
