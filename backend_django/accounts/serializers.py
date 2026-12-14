from django.contrib.auth import authenticate, password_validation
from rest_framework import serializers
from rest_framework_simplejwt.tokens import RefreshToken

from config.images import check_upload

from .models import Address, DeviceToken, User


class UserSerializer(serializers.ModelSerializer):
    """Your own profile."""

    class Meta:
        model = User
        fields = [
            "id", "email", "full_name", "phone", "role", "status", "photo",
            "avg_rating", "review_count", "date_joined",
        ]
        read_only_fields = fields


class ProfileUpdateSerializer(serializers.ModelSerializer):
    class Meta:
        model = User
        fields = ["full_name", "phone", "photo"]

    def validate_photo(self, f):
        return check_upload(f)


class PublicUserSerializer(serializers.ModelSerializer):
    """What other users may see: no email, no phone."""

    class Meta:
        model = User
        fields = ["id", "full_name", "photo", "avg_rating", "review_count", "date_joined"]


class ContactUserSerializer(serializers.ModelSerializer):
    """The other party of a confirmed booking also sees the phone number."""

    class Meta:
        model = User
        fields = ["id", "full_name", "photo", "avg_rating", "review_count", "phone"]


def tokens_for(user):
    refresh = RefreshToken.for_user(user)
    return {"refresh": str(refresh), "access": str(refresh.access_token)}


class RegisterSerializer(serializers.ModelSerializer):
    """UC-01: anyone registers with name, email, phone and password."""

    password = serializers.CharField(write_only=True, style={"input_type": "password"})

    class Meta:
        model = User
        fields = ["email", "password", "full_name", "phone"]

    def validate_email(self, value):
        value = value.lower().strip()
        if User.objects.filter(email__iexact=value).exists():
            raise serializers.ValidationError("An account with this email already exists.")
        return value

    def validate_phone(self, value):
        value = value.strip()
        digits = [c for c in value if c.isdigit()]
        if len(digits) < 10:
            raise serializers.ValidationError("Enter a valid phone number.")
        return value

    def validate(self, attrs):
        user = User(email=attrs.get("email"), full_name=attrs.get("full_name"))
        password_validation.validate_password(attrs["password"], user)
        return attrs

    def create(self, data):
        return User.objects.create_user(role=User.Role.USER, **data)


class LoginSerializer(serializers.Serializer):
    email = serializers.EmailField()
    password = serializers.CharField(style={"input_type": "password"})

    def validate(self, attrs):
        email = attrs["email"].lower().strip()
        # authenticate() refuses inactive users, so check the status first
        # to give a clear message to suspended accounts.
        existing = User.objects.filter(email=email).first()
        if existing and existing.check_password(attrs["password"]):
            if existing.status == User.Status.SUSPENDED:
                raise serializers.ValidationError("Your account is suspended. Contact support.")
            if existing.status == User.Status.DELETED:
                raise serializers.ValidationError("Invalid email or password.")
        user = authenticate(self.context.get("request"), email=email, password=attrs["password"])
        if not user:
            raise serializers.ValidationError("Invalid email or password.")
        attrs["user"] = user
        return attrs


class RefreshSerializer(serializers.Serializer):
    refresh = serializers.CharField()


class ChangePasswordSerializer(serializers.Serializer):
    old_password = serializers.CharField()
    new_password = serializers.CharField()

    def validate_old_password(self, value):
        if not self.context["request"].user.check_password(value):
            raise serializers.ValidationError("Current password is wrong.")
        return value

    def validate_new_password(self, value):
        password_validation.validate_password(value, self.context["request"].user)
        return value


class DeleteAccountSerializer(serializers.Serializer):
    password = serializers.CharField()

    def validate_password(self, value):
        if not self.context["request"].user.check_password(value):
            raise serializers.ValidationError("Password is wrong.")
        return value


class AddressSerializer(serializers.ModelSerializer):
    class Meta:
        model = Address
        fields = ["id", "label", "address_text", "area_text", "latitude", "longitude", "is_default"]

    def validate(self, attrs):
        lat = attrs.get("latitude", getattr(self.instance, "latitude", None))
        lng = attrs.get("longitude", getattr(self.instance, "longitude", None))
        if (lat is None) != (lng is None):
            raise serializers.ValidationError("Give both latitude and longitude, or neither.")
        if lat is not None and not (-90 <= lat <= 90 and -180 <= lng <= 180):
            raise serializers.ValidationError("Coordinates are out of range.")
        return attrs


class DeviceTokenSerializer(serializers.ModelSerializer):
    class Meta:
        model = DeviceToken
        fields = ["fcm_token"]


class AdminUserSerializer(serializers.ModelSerializer):
    listing_count = serializers.IntegerField(read_only=True)
    booking_count = serializers.IntegerField(read_only=True)

    class Meta:
        model = User
        fields = [
            "id", "email", "full_name", "phone", "role", "status", "photo",
            "avg_rating", "review_count", "date_joined", "last_login",
            "listing_count", "booking_count",
        ]
        read_only_fields = fields
