from django.conf import settings
from django.contrib.auth import authenticate, password_validation
from rest_framework import serializers
from rest_framework_simplejwt.tokens import RefreshToken

from .models import User


class UserSerializer(serializers.ModelSerializer):
    class Meta:
        model = User
        fields = [
            "id", "email", "full_name", "phone", "role", "avatar", "address", "city",
            "is_approved", "is_active", "date_joined", "has_id_card",
        ]
        read_only_fields = ["id", "email", "role", "is_approved", "is_active", "date_joined"]


class ProfileUpdateSerializer(serializers.ModelSerializer):
    class Meta:
        model = User
        fields = ["full_name", "phone", "avatar", "address", "city", "fcm_token"]


class PublicUserSerializer(serializers.ModelSerializer):
    """What other users may see (e.g. a customer viewing a renter)."""

    class Meta:
        model = User
        fields = ["id", "full_name", "phone", "avatar", "city"]


def tokens_for(user):
    refresh = RefreshToken.for_user(user)
    return {"refresh": str(refresh), "access": str(refresh.access_token)}


def _id_card_field(side):
    return serializers.ImageField(
        write_only=True,
        error_messages={
            "required": f"A photo of the {side} of your government-issued ID card is required.",
            "null": f"A photo of the {side} of your government-issued ID card is required.",
            "empty": f"The {side} ID card photo is empty. Please take it again.",
            "invalid_image": f"The {side} ID card photo is not a valid image.",
        },
    )


def _check_id_size(f):
    if f.size > settings.ID_CARD_MAX_BYTES:
        mb = settings.ID_CARD_MAX_BYTES // (1024 * 1024)
        raise serializers.ValidationError(f"The photo is too large (max {mb} MB).")
    return f


class RegisterSerializer(serializers.ModelSerializer):
    """Sign-up. Send as multipart: both ID card photos are mandatory."""

    password = serializers.CharField(write_only=True, style={"input_type": "password"})
    role = serializers.ChoiceField(choices=[User.Role.RENTER, User.Role.CUSTOMER])
    id_card_front = _id_card_field("front")
    id_card_back = _id_card_field("back")

    class Meta:
        model = User
        fields = [
            "email", "password", "full_name", "phone", "role", "address", "city",
            "id_card_front", "id_card_back",
        ]

    def validate_id_card_front(self, f):
        return _check_id_size(f)

    def validate_id_card_back(self, f):
        return _check_id_size(f)

    def validate_email(self, value):
        value = value.lower()
        if User.objects.filter(email__iexact=value).exists():
            raise serializers.ValidationError("An account with this email already exists.")
        return value

    def validate(self, attrs):
        password_validation.validate_password(attrs["password"], User(email=attrs["email"]))
        return attrs

    def create(self, validated):
        return User.objects.create_user(
            is_approved=not needs_approval(validated["role"]), **validated,
        )


def needs_approval(role):
    if role == User.Role.RENTER:
        return settings.RENTERS_REQUIRE_APPROVAL
    if role == User.Role.CUSTOMER:
        return settings.CUSTOMERS_REQUIRE_APPROVAL
    return False


class IdCardUploadSerializer(serializers.Serializer):
    """For accounts made before ID cards were required, or to send clearer photos."""

    id_card_front = _id_card_field("front")
    id_card_back = _id_card_field("back")

    def validate_id_card_front(self, f):
        return _check_id_size(f)

    def validate_id_card_back(self, f):
        return _check_id_size(f)


class LoginSerializer(serializers.Serializer):
    email = serializers.EmailField()
    password = serializers.CharField(write_only=True, style={"input_type": "password"})

    def validate(self, attrs):
        user = authenticate(
            request=self.context.get("request"),
            email=attrs["email"].lower(),
            password=attrs["password"],
        )
        if not user:
            # inactive (blocked) users also fail authenticate()
            blocked = User.objects.filter(email__iexact=attrs["email"], is_active=False).exists()
            raise serializers.ValidationError(
                "Your account has been blocked. Contact support." if blocked
                else "Invalid email or password."
            )
        attrs["user"] = user
        return attrs


class ChangePasswordSerializer(serializers.Serializer):
    old_password = serializers.CharField(write_only=True)
    new_password = serializers.CharField(write_only=True)

    def validate(self, attrs):
        user = self.context["request"].user
        if not user.check_password(attrs["old_password"]):
            raise serializers.ValidationError({"old_password": "Wrong password."})
        password_validation.validate_password(attrs["new_password"], user)
        return attrs


class LogoutSerializer(serializers.Serializer):
    refresh = serializers.CharField()


class AdminUserSerializer(serializers.ModelSerializer):
    password = serializers.CharField(write_only=True, required=False)
    product_count = serializers.IntegerField(read_only=True)
    order_count = serializers.IntegerField(read_only=True)
    has_id_card = serializers.BooleanField(read_only=True)

    class Meta:
        model = User
        fields = [
            "id", "email", "password", "full_name", "phone", "role", "avatar", "address",
            "city", "is_approved", "is_active", "date_joined", "last_login",
            "product_count", "order_count", "has_id_card",
        ]
        read_only_fields = ["id", "date_joined", "last_login"]

    def create(self, validated):
        password = validated.pop("password", None)
        if not password:
            raise serializers.ValidationError({"password": "This field is required."})
        return User.objects.create_user(password=password, **validated)

    def update(self, instance, validated):
        password = validated.pop("password", None)
        user = super().update(instance, validated)
        if password:
            user.set_password(password)
            user.save(update_fields=["password"])
        return user
