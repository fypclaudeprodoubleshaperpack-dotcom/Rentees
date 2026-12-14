from django.contrib.auth.models import update_last_login
from django.db import transaction
from django.db.models import Count, Q
from drf_spectacular.utils import extend_schema
from rest_framework import generics, mixins, status, viewsets
from rest_framework.decorators import action
from rest_framework.exceptions import ValidationError
from rest_framework.permissions import AllowAny, IsAuthenticated
from rest_framework.response import Response
from rest_framework.views import APIView
from rest_framework_simplejwt.exceptions import TokenError
from rest_framework_simplejwt.serializers import TokenRefreshSerializer
from rest_framework_simplejwt.token_blacklist.models import BlacklistedToken, OutstandingToken
from rest_framework_simplejwt.backends import TokenBackend
from rest_framework_simplejwt.settings import api_settings
from rest_framework_simplejwt.tokens import RefreshToken

from config.permissions import IsAdminRole, IsRegularUser

from .models import Address, DeviceToken, User
from .serializers import (
    AddressSerializer, AdminUserSerializer, ChangePasswordSerializer, DeleteAccountSerializer,
    DeviceTokenSerializer, LoginSerializer, ProfileUpdateSerializer, PublicUserSerializer,
    RefreshSerializer, RegisterSerializer, UserSerializer, tokens_for,
)


def revoke_all_tokens(user):
    """Log the user out everywhere."""
    for t in OutstandingToken.objects.filter(user=user):
        BlacklistedToken.objects.get_or_create(token=t)


def _auth_response(request, user, code=status.HTTP_200_OK):
    return Response({"user": UserSerializer(user, context={"request": request}).data, **tokens_for(user)}, status=code)


class RegisterView(generics.GenericAPIView):
    """UC-01. Returns JWT tokens and the new user."""

    permission_classes = [AllowAny]
    serializer_class = RegisterSerializer
    throttle_scope = "auth"

    def post(self, request):
        s = self.get_serializer(data=request.data)
        s.is_valid(raise_exception=True)
        return _auth_response(request, s.save(), status.HTTP_201_CREATED)


class LoginView(generics.GenericAPIView):
    """UC-02. Rate limited. Suspended accounts cannot log in."""

    permission_classes = [AllowAny]
    serializer_class = LoginSerializer
    throttle_scope = "auth"

    def post(self, request):
        s = self.get_serializer(data=request.data)
        s.is_valid(raise_exception=True)
        user = s.validated_data["user"]
        update_last_login(None, user)
        return _auth_response(request, user)


class RefreshView(generics.GenericAPIView):
    """New access token. The refresh token is rotated on every use; using
    an old (already rotated) refresh token again is treated as theft and
    ends every session of that user."""

    permission_classes = [AllowAny]
    serializer_class = RefreshSerializer

    def post(self, request):
        raw = request.data.get("refresh", "")
        s = TokenRefreshSerializer(data={"refresh": raw})
        try:
            s.is_valid(raise_exception=True)
        except TokenError:
            self._revoke_family(raw)
            return Response({"detail": "Session expired. Please log in again."}, status=status.HTTP_401_UNAUTHORIZED)
        return Response(s.validated_data)

    @staticmethod
    def _revoke_family(raw):
        """If a rotated (blacklisted) token is used again, revoke them all."""
        try:
            jti = TokenBackend(api_settings.ALGORITHM, api_settings.SIGNING_KEY).decode(raw, verify=False).get("jti")
        except Exception:
            return
        reused = BlacklistedToken.objects.filter(token__jti=jti).select_related("token__user").first()
        if reused and reused.token.user:
            revoke_all_tokens(reused.token.user)


class LogoutView(generics.GenericAPIView):
    """Cancel the refresh token so it cannot be used again."""

    serializer_class = RefreshSerializer

    def post(self, request):
        s = self.get_serializer(data=request.data)
        s.is_valid(raise_exception=True)
        try:
            RefreshToken(s.validated_data["refresh"]).blacklist()
        except TokenError:
            pass
        return Response(status=status.HTTP_205_RESET_CONTENT)


class MeView(APIView):
    """UC-03 / UC-04: your profile. PATCH (multipart for a photo) to edit,
    DELETE with your password to delete the account."""

    permission_classes = [IsAuthenticated]

    @extend_schema(responses=UserSerializer)
    def get(self, request):
        return Response(UserSerializer(request.user, context={"request": request}).data)

    @extend_schema(request=ProfileUpdateSerializer, responses=UserSerializer)
    def patch(self, request):
        s = ProfileUpdateSerializer(request.user, data=request.data, partial=True)
        s.is_valid(raise_exception=True)
        if "photo" in s.validated_data and s.validated_data["photo"]:
            from config.images import resized

            s.validated_data["photo"] = resized(s.validated_data["photo"], "avatar.jpg")
        s.save()
        return Response(UserSerializer(request.user, context={"request": request}).data)

    @extend_schema(request=DeleteAccountSerializer, responses={204: None})
    @transaction.atomic
    def delete(self, request):
        from catalog.models import Listing
        from rentals.models import Booking

        s = DeleteAccountSerializer(data=request.data, context={"request": request})
        s.is_valid(raise_exception=True)
        u = request.user
        if u.is_admin_role:
            raise ValidationError({"detail": "Admin accounts are removed by another admin."})
        busy = Booking.objects.filter(Q(renter=u) | Q(listing__owner=u), status__in=Booking.IN_PROGRESS)
        if busy.exists():
            raise ValidationError({"detail": "You have a booking in progress. Finish or cancel it first."})
        Listing.objects.filter(owner=u).update(status=Listing.Status.DELETED)
        u.addresses.all().delete()
        u.device_tokens.all().delete()
        u.favourites.all().delete()
        u.recent_views.all().delete()
        # keep the row for bookings and payments history, without personal data
        u.status = User.Status.DELETED
        u.email = f"deleted-{u.pk.hex}@deleted.rentease"
        u.full_name, u.phone = "Deleted user", ""
        if u.photo:
            u.photo.delete(save=False)
        u.set_unusable_password()
        u.save()
        revoke_all_tokens(u)
        return Response(status=status.HTTP_204_NO_CONTENT)


class ChangePasswordView(generics.GenericAPIView):
    serializer_class = ChangePasswordSerializer

    def post(self, request):
        s = self.get_serializer(data=request.data)
        s.is_valid(raise_exception=True)
        request.user.set_password(s.validated_data["new_password"])
        request.user.save()
        revoke_all_tokens(request.user)
        return _auth_response(request, request.user)


class PublicProfileView(generics.RetrieveAPIView):
    """Another user's public profile (name, photo, rating)."""

    permission_classes = [AllowAny]
    serializer_class = PublicUserSerializer
    queryset = User.objects.filter(status=User.Status.ACTIVE)


class AddressViewSet(viewsets.ModelViewSet):
    """UC-03: saved pickup addresses."""

    permission_classes = [IsAuthenticated, IsRegularUser]
    serializer_class = AddressSerializer
    pagination_class = None

    def get_queryset(self):
        return self.request.user.addresses.all()

    def perform_create(self, s):
        s.save(user=self.request.user)


class DeviceTokenView(generics.GenericAPIView):
    """Register the phone's FCM token for push notifications."""

    serializer_class = DeviceTokenSerializer

    def post(self, request):
        s = self.get_serializer(data=request.data)
        s.is_valid(raise_exception=True)
        DeviceToken.objects.update_or_create(fcm_token=s.validated_data["fcm_token"], defaults={"user": request.user})
        return Response(status=status.HTTP_204_NO_CONTENT)


class AdminUserViewSet(mixins.ListModelMixin, mixins.RetrieveModelMixin, viewsets.GenericViewSet):
    """UC-22: view, suspend and reactivate users. ?status=active&search=..."""

    permission_classes = [IsAdminRole]
    serializer_class = AdminUserSerializer
    search_fields = ["email", "full_name", "phone"]
    ordering_fields = ["date_joined", "full_name", "avg_rating"]

    def get_queryset(self):
        qs = User.objects.annotate(
            listing_count=Count("listings", distinct=True), booking_count=Count("bookings", distinct=True)
        )
        st = self.request.query_params.get("status")
        role = self.request.query_params.get("role")
        if st:
            qs = qs.filter(status=st)
        if role:
            qs = qs.filter(role=role)
        return qs

    def _set_status(self, request, new_status, action_name, message):
        from rentals.models import audit, notify

        user = self.get_object()
        if user.pk == request.user.pk:
            raise ValidationError({"detail": "You cannot change your own account here."})
        if user.status == User.Status.DELETED:
            raise ValidationError({"detail": "This account was deleted."})
        reason = (request.data.get("reason") or "").strip()
        user.status = new_status
        user.save()
        if new_status == User.Status.SUSPENDED:
            revoke_all_tokens(user)
        notify(user, action_name, message, reason or message)
        audit(request.user, action_name, user, {"reason": reason})
        return Response(self.get_serializer(self.get_queryset().get(pk=user.pk)).data)

    @action(detail=True, methods=["post"])
    def suspend(self, request, pk=None):
        return self._set_status(request, User.Status.SUSPENDED, "user_suspended", "Your account was suspended")

    @action(detail=True, methods=["post"])
    def reactivate(self, request, pk=None):
        return self._set_status(request, User.Status.ACTIVE, "user_reactivated", "Your account was reactivated")
