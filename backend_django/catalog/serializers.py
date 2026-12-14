from django.utils import timezone
from rest_framework import serializers

from accounts.serializers import PublicUserSerializer

from .models import AvailabilityBlock, Category, Listing, ListingImage, ProhibitedItem


class CategorySerializer(serializers.ModelSerializer):
    listing_count = serializers.IntegerField(read_only=True, required=False)

    class Meta:
        model = Category
        fields = ["id", "name", "description", "is_prohibited", "is_active", "sort_order", "listing_count"]


class ProhibitedItemSerializer(serializers.ModelSerializer):
    class Meta:
        model = ProhibitedItem
        fields = ["id", "keyword", "rule_type", "note", "created_at"]
        read_only_fields = ["created_at"]

    def validate_keyword(self, v):
        v = v.strip().lower()
        if not v:
            raise serializers.ValidationError("Enter a word.")
        return v


class ListingImageSerializer(serializers.ModelSerializer):
    class Meta:
        model = ListingImage
        fields = ["id", "image", "sort_order"]


class BlockSerializer(serializers.ModelSerializer):
    class Meta:
        model = AvailabilityBlock
        fields = ["id", "start_date", "end_date"]

    def validate(self, attrs):
        if attrs["end_date"] < attrs["start_date"]:
            raise serializers.ValidationError("The last day must be on or after the first day.")
        return attrs


def can_see_exact(listing, user):
    """The exact pickup point: the owner, the admin, and the renter of a
    confirmed (or later) booking."""
    from rentals.models import Booking

    if not user or not user.is_authenticated:
        return False
    if user.is_admin_role or listing.owner_id == user.pk:
        return True
    return listing.bookings.filter(renter=user, status__in=Booking.CONTACT_SHARED).exists()


class ListingCardSerializer(serializers.ModelSerializer):
    """Short form for lists and search results."""

    category_name = serializers.CharField(source="category.name", read_only=True)
    cover = serializers.SerializerMethodField()
    latitude = serializers.FloatField(source="approx_latitude", read_only=True)
    longitude = serializers.FloatField(source="approx_longitude", read_only=True)
    owner = PublicUserSerializer(read_only=True)
    is_favourite = serializers.SerializerMethodField()
    distance_km = serializers.SerializerMethodField()
    match_score = serializers.SerializerMethodField()

    class Meta:
        model = Listing
        fields = [
            "id", "title", "category", "category_name", "condition", "hourly_rate", "daily_rate", "deposit",
            "area_text", "latitude", "longitude", "cover", "avg_rating", "review_count", "status",
            "owner", "is_favourite", "distance_km", "match_score", "created_at",
        ]

    def get_cover(self, obj):
        imgs = list(obj.images.all())
        if not imgs:
            return None
        request = self.context.get("request")
        url = imgs[0].image.url
        return request.build_absolute_uri(url) if request else url

    def get_is_favourite(self, obj):
        favs = self.context.get("favourite_ids")
        if favs is not None:
            return obj.pk in favs
        user = getattr(self.context.get("request"), "user", None)
        return bool(user and user.is_authenticated and obj.favourited_by.filter(user=user).exists())

    def get_distance_km(self, obj):
        d = getattr(obj, "distance_km", None)
        return None if d is None else round(d, 1)

    def get_match_score(self, obj):
        return getattr(obj, "match_score", None)


class ListingDetailSerializer(ListingCardSerializer):
    images = ListingImageSerializer(many=True, read_only=True)
    blocks = BlockSerializer(many=True, read_only=True)
    pickup_address = serializers.SerializerMethodField()
    exact_latitude = serializers.SerializerMethodField()
    exact_longitude = serializers.SerializerMethodField()
    is_own = serializers.SerializerMethodField()

    class Meta(ListingCardSerializer.Meta):
        fields = ListingCardSerializer.Meta.fields + [
            "description", "images", "blocks", "available_from", "available_to",
            "pickup_address", "exact_latitude", "exact_longitude",
            "reject_reason", "flagged_keywords", "is_own", "view_count", "updated_at",
        ]

    def _exact(self, obj):
        return can_see_exact(obj, getattr(self.context.get("request"), "user", None))

    def get_pickup_address(self, obj):
        return obj.pickup_address if self._exact(obj) else None

    def get_exact_latitude(self, obj):
        return float(obj.latitude) if obj.latitude is not None and self._exact(obj) else None

    def get_exact_longitude(self, obj):
        return float(obj.longitude) if obj.longitude is not None and self._exact(obj) else None

    def get_is_own(self, obj):
        user = getattr(self.context.get("request"), "user", None)
        return bool(user and user.is_authenticated and obj.owner_id == user.pk)

    def to_representation(self, obj):
        data = super().to_representation(obj)
        user = getattr(self.context.get("request"), "user", None)
        if not (user and user.is_authenticated and (user.is_admin_role or obj.owner_id == user.pk)):
            data.pop("flagged_keywords")
        return data


class ListingWriteSerializer(serializers.ModelSerializer):
    """UC-05: the owner's form. Photos are sent as `photos` files."""

    submit = serializers.BooleanField(default=True, write_only=True,
                                      help_text="false keeps it as a draft; true sends it for review")

    class Meta:
        model = Listing
        fields = [
            "category", "title", "description", "condition", "hourly_rate", "daily_rate", "deposit",
            "pickup_address", "latitude", "longitude", "area_text", "available_from", "available_to",
            "submit",
        ]
        extra_kwargs = {"available_from": {"required": False, "help_text": "Defaults to today"}}

    def validate_category(self, c):
        if not c.is_active:
            raise serializers.ValidationError("This category is not available.")
        if c.is_prohibited:
            raise serializers.ValidationError(f"Items in '{c.name}' are not allowed on RentEase.")
        return c

    def validate_daily_rate(self, v):
        if v <= 0:
            raise serializers.ValidationError("The daily rate must be more than 0.")
        return v

    def validate_hourly_rate(self, v):
        if v <= 0:
            raise serializers.ValidationError("The hourly rate must be more than 0.")
        return v

    def validate_title(self, v):
        v = v.strip()
        if len(v) < 3:
            raise serializers.ValidationError("Give the item a title of at least 3 characters.")
        return v

    def validate(self, attrs):
        if self.instance is None and not attrs.get("available_from"):
            attrs["available_from"] = timezone.localdate()
        start = attrs.get("available_from", getattr(self.instance, "available_from", None))
        end = attrs.get("available_to", getattr(self.instance, "available_to", None))
        if start and end and end < start:
            raise serializers.ValidationError({"available_to": "Must be on or after the first available date."})
        hourly = attrs.get("hourly_rate", getattr(self.instance, "hourly_rate", None))
        daily = attrs.get("daily_rate", getattr(self.instance, "daily_rate", None))
        if hourly and daily and hourly > daily:
            raise serializers.ValidationError({"hourly_rate": "One hour cannot cost more than a whole day."})
        lat = attrs.get("latitude", getattr(self.instance, "latitude", None))
        lng = attrs.get("longitude", getattr(self.instance, "longitude", None))
        if (lat is None) != (lng is None):
            raise serializers.ValidationError({"latitude": "Give both latitude and longitude, or neither."})
        return attrs


class AdminListingSerializer(ListingDetailSerializer):
    owner_email = serializers.EmailField(source="owner.email", read_only=True)

    class Meta(ListingDetailSerializer.Meta):
        fields = ListingDetailSerializer.Meta.fields + ["owner_email"]
